import AppKit
import CoreServices

// Restart and shut down, when another device asks. macOS stops both when one app refuses to quit, and tells nobody but the
// person at the Mac. So cState closes the apps itself first, and says which ones stay open. `shutdown` needs an administrator,
// so the Mac goes off the way the Apple menu does it: with an event to loginwindow, which macOS lets the person allow once.

#if !APP_STORE
@MainActor final class CStatePowerDown: ObservableObject {
    static let shared = CStatePowerDown()
    enum Permission { case allowed, notAsked, refused, unknown }

    /// The last restart or shutdown that did not happen. The status carries it, so a phone also sees it when it missed the answer.
    @Published private(set) var report: CompanionPowerReport? { didSet { if report != oldValue { changed?() } } }
    @Published private(set) var permission = Permission.unknown
    var changed: (() -> Void)?
    private var isClosing = false
    /// The apps are closed and macOS has the word. cState must not hold it up with a question of its own.
    private(set) var isLeaving = false

    nonisolated private static let loginWindow = "com.apple.loginwindow"

    // MARK: permission

    /// Never on the main thread: macOS can take a moment, and with `ask` it waits for the person.
    nonisolated private static func check(_ action: CompanionRemoteAction, ask: Bool) -> Permission {
        let target = NSAppleEventDescriptor(bundleIdentifier: loginWindow)
        guard let address = target.aeDesc else { return .unknown }
        switch AEDeterminePermissionToAutomateTarget(address, AEEventClass(kCoreEventClass), event(action), ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(errAEEventNotPermitted): return .refused
        default: return .unknown
        }
    }
    nonisolated private static func event(_ action: CompanionRemoteAction) -> AEEventID { AEEventID(action == .restartMac ? kAERestart : kAEShutDown) }

    func loadPermission() async { permission = await Task.detached { Self.check(.shutdownMac, ask: false) }.value }
    /// macOS shows its question on this Mac.
    func askPermission() async { permission = await Task.detached { Self.check(.shutdownMac, ask: true) }.value }

    // MARK: closing the apps

    /// Nil when nothing holds the Mac any more. Otherwise why it stays on, and nothing else happens.
    func closeApps(for action: CompanionRemoteAction, force: Bool, forceQuit: Set<String>) async -> CompanionPowerReport? {
        guard !isClosing, !isLeaving else { return CompanionPowerReport(action: action, at: Date(), openApps: [], message: "The Mac is already restarting or shutting down. Wait a minute, then try again.") }
        isClosing = true
        defer { isClosing = false }
        report = nil
        permission = await Task.detached { Self.check(action, ask: false) }.value
        switch permission {
        case .allowed: break
        case .refused:
            return fail(action, "macOS does not let cState do this. On the Mac, open System Settings, Privacy & Security, Automation, cState. Turn on loginwindow.", needsPermission: true)
        case .notAsked, .unknown:
            // The question shows on the Mac now, and the phone says so.
            Task { await askPermission() }
            return fail(action, "macOS asks on the Mac if cState may control loginwindow. Click Allow there once, then try again.", needsPermission: true)
        }
        let open = await Self.close(Self.apps(.regular), force: force, forceQuit: forceQuit, patience: 15)
        if !open.isEmpty { return fail(action, open: open) }
        // The apps in the menu bar can hold the Mac too. They go last, so a shutdown that stops leaves them alone.
        let quiet = await Self.close(Self.apps(.accessory), force: force, forceQuit: forceQuit, patience: 6)
        if !quiet.isEmpty { return fail(action, open: quiet) }
        // Finder stays open while it copies files.
        let last = await Self.close(NSRunningApplication.runningApplications(withBundleIdentifier: Self.finder), force: force, forceQuit: forceQuit, patience: 5)
        return last.isEmpty ? nil : fail(action, open: last)
    }

    private static let finder = "com.apple.finder"
    private static func apps(_ policy: NSApplication.ActivationPolicy) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == policy, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
            let id = app.bundleIdentifier ?? ""
            if id == finder || id.hasPrefix("com.uncascade.cstate") { return false }
            // The menu bar, the Dock and the like are parts of macOS and close with it.
            return policy == .regular || !(id.hasPrefix("com.apple.") || app.bundleURL?.path.hasPrefix("/System/") == true)
        }
    }

    /// Asks every app to quit and gives back the ones that stay. `force` asks too, and ends what is left after 5 seconds.
    /// An app in `forceQuit` said no before, so it ends at once.
    static func close(_ apps: [NSRunningApplication], force: Bool, forceQuit: Set<String>, patience: TimeInterval) async -> [NSRunningApplication] {
        for app in apps { if forceQuit.contains(id(app)) { app.forceTerminate() } else { app.terminate() } }
        var open = await wait(for: apps, seconds: force ? min(5, patience) : patience)
        if force, !open.isEmpty {
            open.forEach { $0.forceTerminate() }
            open = await wait(for: open, seconds: 5)
        }
        return open
    }
    private static func wait(for apps: [NSRunningApplication], seconds: TimeInterval) async -> [NSRunningApplication] {
        let end = Date().addingTimeInterval(seconds)
        var open = apps.filter(isOpen)
        while !open.isEmpty, Date() < end {
            try? await Task.sleep(nanoseconds: 200_000_000)
            open = open.filter(isOpen)
        }
        return open
    }
    private static func isOpen(_ app: NSRunningApplication) -> Bool {
        guard !app.isTerminated, app.processIdentifier > 0 else { return false }
        return kill(app.processIdentifier, 0) == 0 || errno == EPERM
    }
    private static func id(_ app: NSRunningApplication) -> String { app.bundleIdentifier ?? "pid:\(app.processIdentifier)" }

    private func fail(_ action: CompanionRemoteAction, open: [NSRunningApplication]) -> CompanionPowerReport {
        var seen = Set<String>()
        let list = open.map { CompanionOpenApp(id: Self.id($0), name: $0.localizedName ?? "An app") }.filter { seen.insert($0.id).inserted }
        return fail(action, "\(action == .restartMac ? "The restart" : "The shutdown") stopped. \(CompanionPowerReport.names(list)) did not quit.", open: list)
    }
    @discardableResult private func fail(_ action: CompanionRemoteAction, _ message: String, open: [CompanionOpenApp] = [], needsPermission: Bool = false) -> CompanionPowerReport {
        let new = CompanionPowerReport(action: action, at: Date(), openApps: open, message: message, needsPermission: needsPermission)
        report = new
        return new
    }

    // MARK: off

    /// Hands the Mac to macOS. The answer to the phone goes out before this, because nothing can after it.
    func leave(_ action: CompanionRemoteAction) {
        guard !isLeaving else { return }
        isLeaving = true
        Task {
            let problem = await Task.detached { Self.send(action) }.value
            // cState ends with the Mac. When it still runs after a minute, something else held the Mac.
            if problem == nil { try? await Task.sleep(nanoseconds: 60_000_000_000) }
            isLeaving = false
            let open = Self.apps(.regular) + Self.apps(.accessory)
            if let problem { fail(action, "macOS refused it: \(problem) Use the Apple menu on the Mac.") }
            else if !open.isEmpty { _ = fail(action, open: open) }
            else { fail(action, "macOS did not finish it. Check the screen of the Mac, then try again.") }
        }
    }
    nonisolated private static func send(_ action: CompanionRemoteAction) -> String? {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: event(action),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: loginWindow),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do { _ = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 15); return nil }
        catch let error as NSError {
            // loginwindow is busy with the shutdown and answers late, or not at all.
            return error.code == Int(errAETimeout) ? nil : error.localizedDescription
        }
    }
}
#endif
