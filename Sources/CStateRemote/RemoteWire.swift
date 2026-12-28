import Foundation
import Security

// The socket of cState Remote. The contract is in ../monitorbot/docs/live.md. Every message is a frame:
// kind (one letter), length (u32, big-endian), bytes.

struct RemoteProblem: Error {
    var code: String, text: String
    init(_ code: String, _ text: String) { self.code = code; self.text = text }
}

/// One connection of `cstate-monitor`. A thread reads it, and a queue writes to it.
final class RemoteChannel: @unchecked Sendable {
    static let largest = 16 * 1024 * 1024
    private let fd: Int32
    private let writes = DispatchQueue(label: "app.cstate.remote.write", qos: .userInteractive)
    private let lock = NSLock()
    private var isClosed = false

    init(_ fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var size: Int32 = 1 << 20
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
    }
    deinit { Darwin.close(fd) }

    /// Waits for the next frame. Nil when the other side is gone, or after `seconds` without a frame.
    func read(within seconds: Int = 0) -> (kind: Character, data: Data)? {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard let head = bytes(5) else { return nil }
        let length = head[1...4].reduce(0) { $0 << 8 | Int($1) }
        guard length <= Self.largest, let data = length == 0 ? Data() : bytes(length) else { return nil }
        return (Character(UnicodeScalar(head[0])), data)
    }
    private func bytes(_ count: Int) -> Data? {
        var data = Data(count: count), done = 0
        while done < count {
            let got = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + done, count - done) }
            if got > 0 { done += got } else if got < 0, errno == EINTR { continue } else { return nil }
        }
        return data
    }

    func send(_ kind: Character, _ data: Data = Data()) {
        writes.async { [self] in
            guard !lock.withLock({ isClosed }) else { return }
            var frame = Data([kind.asciiValue ?? 0])
            withUnsafeBytes(of: UInt32(data.count).bigEndian) { frame.append(contentsOf: $0) }
            frame.append(data)
            var done = 0
            while done < frame.count {
                let put = frame.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + done, frame.count - done) }
                if put > 0 { done += put } else if put < 0, errno == EINTR { continue } else { close(); return }
            }
        }
    }
    func send(_ kind: Character, json: [String: Any]) { send(kind, (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)) }
    /// Says why, and closes when that is out.
    func end(_ problem: RemoteProblem) {
        send("E", json: ["code": problem.code, "error": problem.text])
        finish()
    }
    func afterwards(_ body: @escaping @Sendable () -> Void) { writes.async(execute: body) }
    func finish() { writes.async { [self] in close() } }
    /// Wakes the reader. The file closes when nobody uses the channel any more.
    func close() {
        lock.withLock { if !isClosed { isClosed = true; shutdown(fd, SHUT_RDWR) } }
    }

    /// The program on the other side, proven by macOS.
    var caller: audit_token_t? {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        // SOL_LOCAL and LOCAL_PEERTOKEN of <sys/un.h>.
        return getsockopt(fd, 0, 0x006, &token, &size) == 0 ? token : nil
    }
}

/// Who may talk to this program: only the cState Monitor of the same team.
enum RemoteCaller {
    /// The team that signed this copy. A local build without a team has none.
    static let team: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        return signer(of: code)
    }()
    private static func signer(of code: SecCode) -> String? {
        var file: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
    static func isAllowed(_ channel: RemoteChannel) -> Bool {
        guard var token = channel.caller else { return false }
        let data = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: data] as CFDictionary, [], &code) == errSecSuccess, let code else { return false }
        // Without a team, any program can call itself like this. Then the check only keeps other programs out by accident.
        if team == nil, signer(of: code) != nil { return false }
        var rule: SecRequirement?
        // `cstate_monitor` is the name that cargo gives a local build of the engine.
        let text = team.map { "identifier \"app.cstate.monitor\" and anchor apple generic and certificate leaf[subject.OU] = \"\($0)\"" } ?? "identifier \"app.cstate.monitor\" or identifier \"cstate_monitor\""
        guard SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }
}

/// Listens on a Unix socket that only this user can open.
final class RemoteServer: @unchecked Sendable {
    private let path: String
    private var fd: Int32 = -1
    init(path: String) { self.path = path }

    private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let text = Array(path.utf8CString)
        guard text.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { place in text.withUnsafeBytes { place.copyMemory(from: $0) } }
        return address
    }
    private static func with<Result>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) -> Result {
        withUnsafePointer(to: address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    enum Start { case started, runsAlready, failed(String) }
    func start(_ take: @escaping @Sendable (RemoteChannel) -> Void) -> Start {
        guard let address = Self.address(path) else { return .failed("The path of the socket is too long.") }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        let answers = Self.with(address) { connect(probe, $0, $1) } == 0
        close(probe)
        if answers { return .runsAlready }
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        // The socket is private from its first moment.
        let mask = umask(0o177)
        let bound = Self.with(address) { bind(fd, $0, $1) }
        umask(mask)
        guard fd >= 0, bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else { return .failed(String(cString: strerror(errno))) }
        let listener = fd
        Thread.detachNewThread {
            while true {
                let peer = accept(listener, nil, nil)
                if peer < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                let channel = RemoteChannel(peer)
                let thread = Thread { take(channel) }
                thread.qualityOfService = .userInteractive
                thread.start()
            }
        }
        return .started
    }
    func stop() { if fd >= 0 { unlink(path); close(fd); fd = -1 } }
}
