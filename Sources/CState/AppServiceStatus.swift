import Foundation
import ServiceManagement

/// The last known status of a login item or a helper.
///
/// `SMAppService.status` asks a system daemon and waits for the answer. One read can take 200 ms, so the main
/// thread must not read it on each refresh. This type answers at once with the last value and reads a new one
/// in the background when the value is old.
final class AppServiceStatus: @unchecked Sendable {
    /// Posted on the main thread after a background read finds a different status.
    static let changed = Notification.Name("cstateServiceStatusChanged")
    static let mainApp = AppServiceStatus(.mainApp)

    /// The menu and the windows ask for a new value themselves when they open.
    private static let maxAge: TimeInterval = 300
    private let service: SMAppService
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var value: SMAppService.Status?
    private var readAt = Date.distantPast
    private var reading = false

    init(_ service: SMAppService) {
        self.service = service
        queue = DispatchQueue(label: "com.uncascade.cstate.macos.service-status", qos: .userInitiated)
    }

    /// Returns at once, except for the first read when `recheck` did not run before it.
    var status: SMAppService.Status {
        lock.lock()
        let known = value, old = Date().timeIntervalSince(readAt) > Self.maxAge
        lock.unlock()
        guard let known else { return queue.sync { lastValue ?? read() } }
        if old { recheck() }
        return known
    }

    /// Reads the status in the background. Call it when the person may have changed it in System Settings.
    func recheck() {
        lock.lock()
        let busy = reading
        reading = true
        lock.unlock()
        guard !busy else { return }
        queue.async { [self] in
            let before = lastValue, after = read()
            lock.lock()
            reading = false
            lock.unlock()
            guard let before, before != after else { return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
    }

    /// Reads the status now and waits for it. Only for an action the person started.
    @discardableResult func reload() -> SMAppService.Status { queue.sync { read() } }

    func register() throws {
        defer { reload() }
        try service.register()
    }

    func unregister() throws {
        defer { reload() }
        try service.unregister()
    }

    private var lastValue: SMAppService.Status? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    /// Runs on `queue`.
    private func read() -> SMAppService.Status {
        let status = service.status
        lock.lock()
        value = status
        readAt = Date()
        lock.unlock()
        return status
    }
}
