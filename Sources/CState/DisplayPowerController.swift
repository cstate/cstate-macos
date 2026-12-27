import AppKit
import CoreGraphics
import Foundation
import IOKit.pwr_mgt

enum DisplayPowerError: Error, LocalizedError {
#if APP_STORE
    case displaySleepUnavailable
#else
    case couldNotLaunch(Error)
    case sleepCommandFailed(Int32, String)
    case darkenFailed
#endif
    case wakeFailed(IOReturn)

    var errorDescription: String? {
        switch self {
#if APP_STORE
        case .displaySleepUnavailable:
            return "The Mac App Store build cannot blackout the display."
#else
        case .couldNotLaunch(let error):
            return "macOS could not blackout the display. \(error.localizedDescription)"
        case .sleepCommandFailed(let status, let message):
            let detail = message.isEmpty ? "" : " \(message)"
            return "macOS could not blackout the display (status \(status)).\(detail)"
        case .darkenFailed:
            return "macOS did not let cState turn the screen black."
#endif
        case .wakeFailed(let code):
            return "macOS could not wake the display (error \(code))."
        }
    }
}

final class DisplayPowerController {
#if !APP_STORE
    static let sleepCommand = URL(fileURLWithPath: "/usr/bin/pmset")
    static let sleepArguments = ["displaysleepnow"]
    /// Brightness levels from before a dark screen, kept so a crash cannot leave the screen dark.
    static let savedBrightnessKey = "darkScreenSavedBrightness"
    /// External displays that a dark screen disconnected, kept so a crash cannot leave them off.
    static let disconnectedDisplaysKey = "darkScreenDisconnectedDisplays"
    /// Input this soon after Blackout is the click or trackpad glide that chose it.
    static let settleSeconds: TimeInterval = 1
    /// After the displays change, the pointer jumps to another display. Input is ignored this long.
    static let reconfigureQuietSeconds: TimeInterval = 3
#endif

    private var userActivityAssertionID = IOPMAssertionID()

    /// The screen is black, but macOS sees the display as on: the Mac does not lock.
    private(set) var isDark = false
    /// Called when a person uses the mouse, trackpad or keyboard while the screen is dark.
    var onUserReturn: (() -> Void)?
#if !APP_STORE
    /// Input before this time does not end the dark screen.
    private var quietUntil = Date.distantPast
    private var inputMonitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var darkCheck: Timer?
    private var brightnessDisplays: [CGDirectDisplayID] = []
    private var disconnectedDisplays: [CGDirectDisplayID] = []
    private var lastColourHold = Date.distantPast
#endif

    func sleepDisplay() throws {
#if APP_STORE
        throw DisplayPowerError.displaySleepUnavailable
#else
        let process = Process()
        let standardError = Pipe()
        process.executableURL = Self.sleepCommand
        process.arguments = Self.sleepArguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = standardError

        do {
            try process.run()
        } catch {
            throw DisplayPowerError.couldNotLaunch(error)
        }

        let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw DisplayPowerError.sleepCommandFailed(process.terminationStatus, message)
        }
#endif
    }

    /// Blackout without display sleep. macOS locks the Mac some time after the display
    /// sleeps, and a locked Mac stops agents that use Chrome or other apps. Here macOS
    /// keeps one display on, so it does not lock:
    /// - External displays are disconnected. They get no signal and go to standby.
    /// - The built-in display goes to zero brightness, which turns its backlight off,
    ///   and its colour output goes to black.
    /// Screen captures still show the real picture, so agents can still see the apps.
    /// The caller must hold a display-sleep assertion while the screen is dark.
    func darkenDisplays() throws {
#if APP_STORE
        throw DisplayPowerError.displaySleepUnavailable
#else
        guard !isDark else { return }
        quietUntil = Date().addingTimeInterval(Self.settleSeconds)
        disconnectedDisplays = Self.disconnectExternalDisplays()
        if !disconnectedDisplays.isEmpty {
            quietUntil = Date().addingTimeInterval(Self.reconfigureQuietSeconds)
        }

        var saved: [String: Double] = [:]
        for display in Self.onlineDisplays() {
            if let level = DisplayBrightness.level(of: display) { saved[String(display)] = Double(level) }
        }
        UserDefaults.standard.set(saved, forKey: Self.savedBrightnessKey)
        brightnessDisplays = saved.keys.compactMap { CGDirectDisplayID($0) }

        guard applyDark(colour: true) || !disconnectedDisplays.isEmpty else {
            CGDisplayRestoreColorSyncSettings()
            Self.restoreSavedBrightness()
            brightnessDisplays = []
            throw DisplayPowerError.darkenFailed
        }

        isDark = true
        watchForUser()
#endif
    }

    /// Reconnects the displays and puts colour and brightness back. Safe to call when
    /// the screen is not dark.
    func restoreDisplays() {
#if !APP_STORE
        guard isDark else { return }
        isDark = false
        stopWatchingForUser()
        brightnessDisplays = []
        disconnectedDisplays = []
        Self.reconnectSavedDisplays()
        CGDisplayRestoreColorSyncSettings()
        Self.restoreSavedBrightness()
#endif
    }

    /// cState quit or crashed while the screen was dark. macOS resets the colour by itself,
    /// and usually reconnects the displays, but it does not reset the brightness.
    static func restoreLeftFromLastRun() {
#if !APP_STORE
        reconnectSavedDisplays()
        restoreSavedBrightness()
#endif
    }

    func wakeDisplay() throws {
        restoreDisplays()
        let result = IOPMAssertionDeclareUserActivity(
            "cState: agent sessions finished" as CFString,
            kIOPMUserActiveLocal,
            &userActivityAssertionID
        )

        guard result == kIOReturnSuccess else {
            throw DisplayPowerError.wakeFailed(result)
        }
    }

#if !APP_STORE
    private static func restoreSavedBrightness() {
        let defaults = UserDefaults.standard
        guard let saved = defaults.dictionary(forKey: savedBrightnessKey) else { return }
        for (key, value) in saved {
            guard let display = CGDirectDisplayID(key), let level = (value as? NSNumber)?.floatValue else { continue }
            _ = DisplayBrightness.set(level, on: display)
        }
        defaults.removeObject(forKey: savedBrightnessKey)
    }

    /// Zero brightness where cState can set it, and with `colour`, black colour output on
    /// every connected display. Run again while dark: automatic brightness raises the
    /// level, and a change of displays resets the colour.
    @discardableResult
    private func applyDark(colour: Bool) -> Bool {
        var darkened = false
        for display in brightnessDisplays {
            if (DisplayBrightness.level(of: display) ?? 1) <= 0.001 || DisplayBrightness.set(0, on: display) {
                darkened = true
            }
        }
        guard colour else { return darkened }
        let black: [CGGammaValue] = [0, 0]
        for display in Self.onlineDisplays() where CGSetDisplayTransferByTable(display, 2, black, black, black) == .success {
            darkened = true
        }
        lastColourHold = Date()
        return darkened
    }

    /// External displays get no signal and go to standby. The built-in display stays
    /// connected: macOS needs one display, and that display keeps the Mac unlocked.
    /// With the lid closed there is no built-in display, so nothing is disconnected.
    private static func disconnectExternalDisplays() -> [CGDirectDisplayID] {
        let online = onlineDisplays()
        let builtInIsOn = online.contains { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0 }
        let external = online.filter { CGDisplayIsBuiltin($0) == 0 }
        guard builtInIsOn, !external.isEmpty, DisplayConnection.isAvailable else { return [] }
        // Saved first, so a crash in between still reconnects them.
        UserDefaults.standard.set(external.map { Int($0) }, forKey: disconnectedDisplaysKey)
        guard DisplayConnection.set(external, enabled: false) else {
            UserDefaults.standard.removeObject(forKey: disconnectedDisplaysKey)
            return []
        }
        return external
    }

    private static func reconnectSavedDisplays() {
        let defaults = UserDefaults.standard
        guard let saved = defaults.array(forKey: disconnectedDisplaysKey) as? [Int] else { return }
        defaults.removeObject(forKey: disconnectedDisplaysKey)
        let displays = saved.compactMap { CGDirectDisplayID(exactly: $0) }
        guard !displays.isEmpty else { return }
        if !DisplayConnection.set(displays, enabled: true) {
            // A display that was unplugged meanwhile fails the whole change; try one by one.
            displays.forEach { _ = DisplayConnection.set([$0], enabled: true) }
        }
    }

    private static func onlineDisplays() -> [CGDirectDisplayID] {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }

    /// Mouse, trackpad, scroll and brightness-key events reach the monitors without extra
    /// permission. Keys reach them only with Accessibility access, so the HID system is
    /// also asked when a key was last pressed.
    private func watchForUser() {
        stopWatchingForUser()
        let events: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .scrollWheel, .keyDown, .flagsChanged, .systemDefined
        ]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.notice(event)
        }) { inputMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.notice(event)
            return event
        }) { inputMonitors.append(monitor) }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.quietUntil = max(self.quietUntil, Date().addingTimeInterval(Self.reconfigureQuietSeconds))
            self.lastColourHold = .distantPast
        }

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkWhileDark() }
        RunLoop.main.add(timer, forMode: .common)
        darkCheck = timer
    }

    private func stopWatchingForUser() {
        inputMonitors.forEach(NSEvent.removeMonitor)
        inputMonitors = []
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        darkCheck?.invalidate()
        darkCheck = nil
    }

    private func notice(_ event: NSEvent) {
        guard isDark, Date() > quietUntil else { return }
        // Of the system events, only brightness, volume and media keys (subtype 8) are a person.
        if event.type == .systemDefined, event.subtype.rawValue != 8 { return }
        // A real keyboard or trackpad posts with no source process. Agents that move the
        // pointer or type post from their own process, and the screen stays dark for them.
        if let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID), source != 0 { return }
        userReturned()
    }

    private func checkWhileDark() {
        guard isDark else { return }
        let sinceQuiet = Date().timeIntervalSince(quietUntil)
        let sinceKey = min(
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown),
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .flagsChanged)
        )
        if sinceQuiet > 0, sinceKey < sinceQuiet {
            userReturned()
            return
        }
        applyDark(colour: Date().timeIntervalSince(lastColourHold) >= 2)
    }

    private func userReturned() {
        restoreDisplays()
        onUserReturn?()
    }
#endif

    deinit {
        restoreDisplays()
        if userActivityAssertionID != 0 {
            IOPMAssertionRelease(userActivityAssertionID)
        }
    }
}

#if !APP_STORE
/// Connects and disconnects displays through a private CoreGraphics call, as display
/// tools do. A disconnected display gets no signal and goes to standby.
private enum DisplayConnection {
    private typealias ConfigureEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

    private static let configureEnabled: ConfigureEnabled? = {
        guard let library = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let pointer = dlsym(library, "CGSConfigureDisplayEnabled") else { return nil }
        return unsafeBitCast(pointer, to: ConfigureEnabled.self)
    }()

    static var isAvailable: Bool { configureEnabled != nil }

    /// A disconnect lasts only while cState runs, so macOS reconnects the displays if
    /// cState quits or crashes. A reconnect lasts for the session. Each falls back to
    /// the other if macOS refuses it.
    static func set(_ displays: [CGDirectDisplayID], enabled: Bool) -> Bool {
        guard let configureEnabled, !displays.isEmpty else { return false }
        let options: [CGConfigureOption] = enabled ? [.forSession, .forAppOnly] : [.forAppOnly, .forSession]
        for option in options {
            var config: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&config) == .success, let config else { continue }
            guard displays.allSatisfy({ configureEnabled(config, $0, enabled) == .success }) else {
                CGCancelDisplayConfiguration(config)
                continue
            }
            if CGCompleteDisplayConfiguration(config, option) == .success { return true }
        }
        return false
    }
}

/// Brightness of the built-in display and Apple displays, through the system's private
/// DisplayServices framework. Other displays return nil and keep their brightness.
private enum DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetLevel = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool

    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getLevel: Get? = symbol("DisplayServicesGetBrightness")
    private static let setLevel: SetLevel? = symbol("DisplayServicesSetBrightness")
    private static let canChange: CanChange? = symbol("DisplayServicesCanChangeBrightness")

    private static func symbol<T>(_ name: String) -> T? {
        guard let library, let pointer = dlsym(library, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    static func level(of display: CGDirectDisplayID) -> Float? {
        guard let getLevel, canChange?(display) == true else { return nil }
        var level: Float = 0
        guard getLevel(display, &level) == 0, level.isFinite else { return nil }
        return level
    }

    static func set(_ level: Float, on display: CGDirectDisplayID) -> Bool {
        guard let setLevel else { return false }
        return setLevel(display, min(max(level, 0), 1)) == 0
    }
}
#endif
