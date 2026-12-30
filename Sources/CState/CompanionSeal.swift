import CryptoKit
import Foundation
import Security

// End-to-end encryption for everything that cState puts into the person's iCloud.
// Each device locks its data before the upload. The key is in iCloud Keychain, which Apple cannot read, also without
// Advanced Data Protection. So iCloud holds only locked data, the names of records, and times.

/// The keys that lock the data. There is normally one. Two devices that start at the same moment can each make one:
/// both keys reach every device, all of them write with the older one, and each item names the key that opens it.
final class CompanionKeyring {
    struct Key: Equatable {
        let made: Int, secret: Data
        var id: Data { Data(SHA256.hash(data: secret).prefix(8)) }
        var account: String { "\(made)-" + id.map { String(format: "%02x", $0) }.joined() }
        init(made: Int, secret: Data) { self.made = made; self.secret = secret }
        init?(account: String, secret: Data) {
            guard secret.count == 32, let made = account.split(separator: "-").first.flatMap({ Int($0) }) else { return nil }
            self.init(made: made, secret: secret)
            guard self.account == account else { return nil }
        }
    }

    static let shared = CompanionKeyring(load: CompanionKeychain.load, add: CompanionKeychain.add)

    private let load: () throws -> [Key], add: (Key) throws -> Void
    private let lock = NSLock()
    private var keys: [Key] = [], looked = Date.distantPast

    init(load: @escaping () throws -> [Key], add: @escaping (Key) throws -> Void) { self.load = load; self.add = add }

    private func look() throws {
        keys = try load().sorted { ($0.made, $0.account) < ($1.made, $1.account) }
        looked = Date()
    }
    /// The oldest key. Without any key this device makes one.
    func forWriting() throws -> Key {
        lock.lock(); defer { lock.unlock() }
        if keys.isEmpty || Date().timeIntervalSince(looked) > 60 { try look() }
        if let key = keys.first { return key }
        let new = Key(made: Int(Date().timeIntervalSince1970 * 1000), secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
        try add(new)
        try look()
        guard let key = keys.first else { throw CompanionSeal.Problem.keychain(errSecItemNotFound) }
        return key
    }
    func find(_ id: Data) throws -> Key? {
        lock.lock(); defer { lock.unlock() }
        if let key = keys.first(where: { $0.id == id }) { return key }
        try look()
        return keys.first { $0.id == id }
    }
}

/// The keys in iCloud Keychain. The Mac app and the iPhone app have different names, so they share this access group.
private enum CompanionKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.cstate.icloud",
        kSecAttrAccessGroup as String: "C43F5MKJF2.com.uncascade.cstate.sync",
        kSecAttrSynchronizable as String: true, kSecUseDataProtectionKeychain as String: true,
    ]
    static func load() throws -> [CompanionKeyring.Key] {
        var q = query
        q[kSecReturnData as String] = true; q[kSecReturnAttributes as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return [] }
        // A locked iPhone gives an error here, not an empty list. Then no new key is made.
        guard status == errSecSuccess, let items = out as? [[String: Any]] else { throw CompanionSeal.Problem.keychain(status) }
        return items.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String, let secret = item[kSecValueData as String] as? Data else { return nil }
            return CompanionKeyring.Key(account: account, secret: secret)
        }
    }
    static func add(_ key: CompanionKeyring.Key) throws {
        var q = query
        q[kSecAttrAccount as String] = key.account; q[kSecValueData as String] = key.secret
        q[kSecAttrLabel as String] = "cState iCloud key"; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw CompanionSeal.Problem.keychain(status) }
    }
}

struct CompanionSeal {
    enum Problem: LocalizedError, Equatable {
        /// Another device locked it, and its key is not on this device.
        case noKey
        case notSealed
        case changed
        case keychain(OSStatus)
        var errorDescription: String? {
            switch self {
            case .noKey: "cState cannot open your iCloud data on this device yet. The key comes with iCloud Keychain. Turn on Passwords in the iCloud settings of each of your devices."
            case .notSealed: "This came from an older version of cState. Update cState on your other devices."
            case .changed: "cState could not open this item from iCloud."
            case .keychain(let status): "cState could not get your iCloud key from the keychain (\(status))."
            }
        }
    }

    static let shared = CompanionSeal(keys: .shared)
    let keys: CompanionKeyring
    private static let mark = Data("CSK1".utf8), headCount = 12

    static func isSealed(_ data: Data) -> Bool { data.count > headCount && data.prefix(mark.count) == mark }

    /// `name` says what the item is, such as its record. An item that is moved to another record does not open.
    func seal(_ plain: Data, as name: String) throws -> Data {
        let key = try keys.forWriting()
        return try Self.mark + key.id + ChaChaPoly.seal(plain, using: SymmetricKey(data: key.secret), authenticating: Data(name.utf8)).combined
    }
    func open(_ data: Data, as name: String) throws -> Data {
        guard Self.isSealed(data) else { throw Problem.notSealed }
        let data = Data(data)
        guard let key = try keys.find(data[Self.mark.count..<Self.headCount]) else { throw Problem.noKey }
        guard let box = try? ChaChaPoly.SealedBox(combined: data[Self.headCount...]),
              let plain = try? ChaChaPoly.open(box, using: SymmetricKey(data: key.secret), authenticating: Data(name.utf8)) else { throw Problem.changed }
        return plain
    }
    /// For items that older versions wrote unlocked and that this version replaces soon. Never for something that starts an action.
    func openOrOld(_ data: Data, as name: String) throws -> Data { Self.isSealed(data) ? try open(data, as: name) : data }

    func seal(text: String, as name: String) throws -> String { try seal(Data(text.utf8), as: name).base64EncodedString() }
    /// Text that is not locked stays as it is.
    func open(text: String, as name: String) throws -> String {
        guard let data = Data(base64Encoded: text), Self.isSealed(data) else { return text }
        return String(decoding: try open(data, as: name), as: UTF8.self)
    }

    // MARK: Files

    private static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("cstate-sealed", isDirectory: true) }
    private static func write(_ data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .atomic)
        return file
    }
    /// A locked copy for the upload. The caller removes it with `discard`.
    func seal(file: URL, as name: String) throws -> URL { try Self.write(seal(Data(contentsOf: file), as: name)) }
    /// An opened copy. The caller removes it with `discard`.
    func open(file: URL, as name: String, oldToo: Bool = false) throws -> URL {
        let data = try Data(contentsOf: file)
        return try Self.write(oldToo ? openOrOld(data, as: name) : open(data, as: name))
    }
    /// Removes a copy that this type made, and leaves every other file alone.
    static func discard(_ file: URL?) {
        guard let file, file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: file)
    }
}

/// A message of a Mac on its way to the iPhone. The notification extension opens it.
struct CompanionNotice: Codable, Equatable {
    var title: String, message: String
    /// Set for an alert of a monitor: its id, how loud it is, and the computer that keeps it.
    var alert: String? = nil, level: String? = nil, source: String? = nil
    static func sealName(_ recordName: String) -> String { "MacNotice/\(recordName)/message" }
    static func open(_ text: String, recordName: String, with seal: CompanionSeal = .shared) throws -> CompanionNotice {
        guard let data = Data(base64Encoded: text) else { throw CompanionSeal.Problem.notSealed }
        return try JSONDecoder().decode(Self.self, from: seal.open(data, as: sealName(recordName)))
    }
}
