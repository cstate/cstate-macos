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
    /// Input this soon after Blackout is the click or trackpad glide that chose it.
    static let settleSeconds: TimeInterval = 1
#endif

    private var userActivityAssertionID = IOPMAssertionID()

    /// The screen is black, but macOS sees the display as on: the Mac does not lock.
    private(set) var isDark = false
    /// Called when a person uses the mouse, trackpad or keyboard while the screen is dark.
    var onUserReturn: (() -> Void)?
#if !APP_STORE
    private var darkSince = Date.distantPast
    private var inputMonitors: [Any] = []
    private var keyboardCheck: Timer?
    private var brightnessDisplays: [CGDirectDisplayID] = []
    private var lastHold = Date.distantPast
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
    /// sleeps, and a locked Mac stops agents that use Chrome or other apps. Here the
    /// displays stay on: their colour output goes to black and their brightness to zero.
    /// Screen captures still show the real picture, so agents can still see the apps.
    /// The caller must hold a display-sleep assertion while the screen is dark.
    func darkenDisplays() throws {
#if APP_STORE
        throw DisplayPowerError.displaySleepUnavailable
#else
        guard !isDark else { return }
        var saved: [String: Double] = [:]
        for display in Self.onlineDisplays() {
            if let level = DisplayBrightness.level(of: display) { saved[String(display)] = Double(level) }
        }
        UserDefaults.standard.set(saved, forKey: Self.savedBrightnessKey)
        brightnessDisplays = saved.keys.compactMap { CGDirectDisplayID($0) }

        guard applyDark() else {
            CGDisplayRestoreColorSyncSettings()
            Self.restoreSavedBrightness()
            brightnessDisplays = []
            throw DisplayPowerError.darkenFailed
        }

        isDark = true
        darkSince = Date()
        watchForUser()
#endif
    }

    /// Puts colour and brightness back. Safe to call when the screen is not dark.
    func restoreDisplays() {
#if !APP_STORE
        guard isDark else { return }
        isDark = false
        stopWatchingForUser()
        brightnessDisplays = []
        CGDisplayRestoreColorSyncSettings()
        Self.restoreSavedBrightness()
#endif
    }

    /// cState quit or crashed while the screen was dark. macOS resets the colour by itself,
    /// but not the brightness.
    static func restoreBrightnessLeftFromLastRun() {
#if !APP_STORE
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

    /// Black colour output on every display, and zero brightness where cState can set it.
    /// Run again while dark: automatic brightness raises the level, and a display that
    /// reconnects gets its colour back.
    @discardableResult
    private func applyDark() -> Bool {
        var darkened = false
        let black: [CGGammaValue] = [0, 0]
        for display in Self.onlineDisplays() where CGSetDisplayTransferByTable(display, 2, black, black, black) == .success {
            darkened = true
        }
        for display in brightnessDisplays {
            if (DisplayBrightness.level(of: display) ?? 1) <= 0.001 || DisplayBrightness.set(0, on: display) {
                darkened = true
            }
        }
        lastHold = Date()
        return darkened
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

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkWhileDark() }
        RunLoop.main.add(timer, forMode: .common)
        keyboardCheck = timer
    }

    private func stopWatchingForUser() {
        inputMonitors.forEach(NSEvent.removeMonitor)
        inputMonitors = []
        keyboardCheck?.invalidate()
        keyboardCheck = nil
    }

    private func notice(_ event: NSEvent) {
        guard isDark, Date().timeIntervalSince(darkSince) > Self.settleSeconds else { return }
        // Of the system events, only brightness, volume and media keys (subtype 8) are a person.
        if event.type == .systemDefined, event.subtype.rawValue != 8 { return }
        // A real keyboard or trackpad posts with no source process. Agents that move the
        // pointer or type post from their own process, and the screen stays dark for them.
        if let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID), source != 0 { return }
        userReturned()
    }

    private func checkWhileDark() {
        guard isDark else { return }
        let darkFor = Date().timeIntervalSince(darkSince)
        guard darkFor > Self.settleSeconds else { return }
        let sinceKey = min(
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown),
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .flagsChanged)
        )
        if sinceKey < darkFor - Self.settleSeconds {
            userReturned()
        } else if Date().timeIntervalSince(lastHold) >= 2 {
            applyDark()
        }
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
