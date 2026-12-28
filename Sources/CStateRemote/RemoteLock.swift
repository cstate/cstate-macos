import AppKit
import SystemConfiguration
import notify

/// Whether a person has unlocked this Mac. A locked Mac shows only its lock screen, and what is not known counts as locked.
/// Three witnesses must agree: the lock state of the session agent, the user of the console and the session of the window server.
/// One that says locked is enough. An unlock counts after all of them agreed for two seconds.
final class RemoteLock: @unchecked Sendable {
    static let shared = RemoteLock()
    enum State: Equatable {
        case unlocked
        /// The lock screen of this user is up.
        case locked
        /// The witnesses say unlocked, but not for long enough. Nothing goes out in this time.
        case opening
        /// Another user has the screen, or nobody is logged in.
        case away
    }
    private let queue = DispatchQueue(label: "app.cstate.remote.lock", qos: .userInitiated)
    private let lock = NSLock()
    private var value = State.away
    private var openSince: TimeInterval?
    private var token: Int32 = 0
    private var hasToken = false
    private var timer: DispatchSourceTimer?
    private var listeners: [UUID: (State) -> Void] = [:]
    private static let settle: TimeInterval = 2

    var state: State { lock.withLock { value } }

    func start() {
        queue.sync { [self] in
            hasToken = notify_register_dispatch("com.apple.sessionagent.screenIsLocked", &token, queue) { [weak self] _ in self?.look() } == NOTIFY_STATUS_OK
            var second: Int32 = 0
            _ = notify_register_dispatch("com.apple.sessionagent.screenIsUnlocked", &second, queue) { [weak self] _ in self?.look() }
            // An unlock from before this start needs no wait.
            if read() == .unlocked { openSince = ProcessInfo.processInfo.systemUptime - Self.settle }
            look()
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.queue.async { self?.look() } }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: nil) { [weak self] _ in self?.queue.async { self?.look() } }
    }
    /// Calls back on the queue of the lock, and looks each half second while somebody listens.
    func listen(_ id: UUID, _ body: ((State) -> Void)?) {
        queue.async { [self] in
            listeners[id] = body
            if listeners.isEmpty { timer?.cancel(); timer = nil } else if timer == nil {
                let new = DispatchSource.makeTimerSource(queue: queue)
                new.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(50))
                new.setEventHandler { [weak self] in self?.look() }
                new.resume()
                timer = new
            }
        }
    }

    private func look() {
        let now = ProcessInfo.processInfo.systemUptime
        var new = read()
        if new == .unlocked {
            let since = openSince ?? now
            openSince = since
            if now - since < Self.settle { new = .opening; queue.asyncAfter(deadline: .now() + Self.settle - (now - since) + 0.01) { [weak self] in self?.look() } }
        } else { openSince = nil }
        let changed = lock.withLock { () -> Bool in defer { value = new }; return value != new }
        if changed { listeners.values.forEach { $0(new) } }
    }
    private func read() -> State {
        #if REMOTE_TESTS
        if let file = ProcessInfo.processInfo.environment["CSTATE_REMOTE_TEST_LOCK"] {
            return (try? String(contentsOfFile: file, encoding: .utf8))?.hasPrefix("locked") == true ? .locked : .unlocked
        }
        #endif
        var user: uid_t = 0
        guard SCDynamicStoreCopyConsoleUser(nil, &user, nil) != nil, user == getuid() else { return .away }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["kCGSSessionOnConsoleKey"] as? Bool == true, session["kCGSessionLoginDoneKey"] as? Bool == true else { return .away }
        var flag: UInt64 = 1
        guard hasToken, notify_get_state(token, &flag) == NOTIFY_STATUS_OK, flag == 0, session["CGSSessionScreenIsLocked"] as? Bool != true else { return .locked }
        return .unlocked
    }
}
