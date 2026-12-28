import AppKit
import CryptoKit
import LocalAuthentication
import Security

/// The devices that may see or control this Mac. Only this program keeps the list, so nobody else on the Mac can add a device.
struct RemoteDevice: Codable, Equatable {
    var id: String, name: String
    /// The public key of the phone, X9.63.
    var key: Data
    /// `look`, `control`. Control includes look.
    var levels: [String]
}

final class RemoteRights: @unchecked Sendable {
    static let shared = RemoteRights()
    private struct Kept: Codable { var devices: [RemoteDevice] = []; var unlock = false }
    private let lock = NSLock()
    private var kept: Kept
    private var isAsking = false

    private init() { kept = Self.load() ?? Kept() }

    var devices: [RemoteDevice] { lock.withLock { kept.devices } }
    /// The person may type the password of a locked Mac from the phone.
    var unlock: Bool { lock.withLock { kept.unlock } }
    func allows(_ id: String, _ level: String) -> Bool { devices.contains { $0.id == id && $0.levels.contains(level) } }

    /// Changes the levels of a device. More rights and a new key need Touch ID or the password. Fewer rights do not.
    func grant(id: String, name: String, key: Data?, levels: [String], done: @escaping @Sendable (RemoteProblem?) -> Void) {
        var new = Set(levels).intersection(["look", "control"])
        if new.contains("control") { new.insert("look") }
        let old = devices.first { $0.id == id }
        let list = ["look", "control"].filter(new.contains)
        guard !list.isEmpty else { return done(change { $0.devices.removeAll { $0.id == id } }) }
        guard let key = key ?? old?.key, (try? P256.Signing.PublicKey(x963Representation: key)) != nil else {
            return done(RemoteProblem("key", "Open this Mac in cState on the phone first. The Mac needs the key of the phone."))
        }
        let device = RemoteDevice(id: id, name: Self.clean(name), key: key, levels: list)
        let save: @Sendable () -> Void = { [self] in done(change { $0.devices.removeAll { $0.id == id }; $0.devices.append(device) }) }
        if let old, old.key == key, new.isSubset(of: old.levels) { return save() }
        ask("let \(device.name) \(new.contains("control") ? "see and control" : "see") this Mac", done: done, then: save)
    }
    func setUnlock(_ on: Bool, done: @escaping @Sendable (RemoteProblem?) -> Void) {
        guard on != unlock else { return done(nil) }
        let save: @Sendable () -> Void = { [self] in done(change { $0.unlock = on }) }
        on ? ask("let your phones unlock this Mac with its password", done: done, then: save) : save()
    }

    /// The name comes from another device, so it stays short and on one line.
    static func clean(_ name: String) -> String {
        let text = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }.prefix(40).map(Character.init)).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "a device" : text
    }

    private func ask(_ reason: String, done: @escaping @Sendable (RemoteProblem?) -> Void, then: @escaping @Sendable () -> Void) {
        guard lock.withLock({ isAsking ? false : { isAsking = true; return true }() }) else { return done(RemoteProblem("busy", "cState Remote already asks for Touch ID or the password.")) }
        #if REMOTE_TESTS
        if let answer = ProcessInfo.processInfo.environment["CSTATE_REMOTE_TEST_ANSWER"] {
            lock.withLock { isAsking = false }
            return answer == "yes" ? then() : done(RemoteProblem("grant", "The change was not confirmed on the Mac."))
        }
        #endif
        DispatchQueue.main.async { [self] in
            let context = LAContext()
            NSApp.activate(ignoringOtherApps: true)
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [self] ok, error in
                lock.withLock { isAsking = false }
                if ok { return then() }
                let none = (error as? LAError)?.code == .passcodeNotSet
                done(RemoteProblem("grant", none ? "This Mac has no password. Set one first." : "The change was not confirmed on the Mac."))
            }
        }
    }
    private func change(_ body: (inout Kept) -> Void) -> RemoteProblem? {
        lock.lock()
        var new = kept
        body(&new)
        guard Self.save(new) else { lock.unlock(); return RemoteProblem("failed", "The Keychain did not keep this change. Unlock the login keychain and try again.") }
        kept = new
        lock.unlock()
        DispatchQueue.main.async { RemoteApp.shared.rightsChanged() }
        return nil
    }

    // The Keychain gives the item back only to this program. A copy without a team keeps the list in memory until it quits,
    // because macOS would ask for the password of the keychain after each build.
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.cstate.remote", kSecAttrAccount as String: "devices"]
    private static let noDialogs: Void = {
        // By its name, because the header marks it as old and there is no other way.
        typealias Allow = @convention(c) (DarwinBoolean) -> OSStatus
        if let raw = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainSetUserInteractionAllowed") { _ = unsafeBitCast(raw, to: Allow.self)(false) }
    }()
    private static func load() -> Kept? {
        guard RemoteCaller.team != nil else { return nil }
        _ = noDialogs
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Kept.self, from: data)
    }
    private static func save(_ kept: Kept) -> Bool {
        guard RemoteCaller.team != nil else { return true }
        _ = noDialogs
        guard let data = try? JSONEncoder().encode(kept) else { return false }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var q = query; q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

/// The question that the phone signs with Face ID.
enum RemoteProof {
    static func text(level: String, mac: String, phone: String) -> String? {
        var raw = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, raw.count, &raw) == errSecSuccess else { return nil }
        return ["cstate-live/1", level, mac, phone, raw.map { String(format: "%02x", $0) }.joined()].joined(separator: "\n")
    }
    static func isValid(_ signature: Data, of text: String, key: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: key), let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature) else { return false }
        return key.isValidSignature(signature, for: Data(text.utf8))
    }
}

/// What macOS allows this program.
enum RemotePermission {
    static var look: Bool { CGPreflightScreenCaptureAccess() }
    static var control: Bool {
        #if REMOTE_TESTS
        if RemoteInput.log != nil { return true }
        #endif
        // The first answer is always new. The second one is for a right that somebody gave without the first.
        return AXIsProcessTrusted() || CGPreflightPostEventAccess()
    }
    static var all: [String: Any] { ["look": look, "control": control] }
}
