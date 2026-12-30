import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

// cState Remote shows this Mac on the phone and posts its clicks and keys. It is a program of its own, so the two large
// permissions of macOS belong to a small program. `cstate-monitor` starts it when a phone needs it.
@main enum RemoteMain {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--permissions") {
            FileHandle.standardOutput.write((try? JSONSerialization.data(withJSONObject: RemotePermission.all)) ?? Data())
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = RemoteApp.shared
        app.run()
    }
}

final class RemoteApp: NSObject, NSApplicationDelegate, @unchecked Sendable {
    static let shared = RemoteApp()
    private let lock = NSLock()
    private var sessions: [RemoteSession] = []
    private var lastUse = ProcessInfo.processInfo.systemUptime
    private var fresh: (at: TimeInterval, look: Bool)?
    private var server: RemoteServer?
    private let panel = RemotePanel(), hotKey = RemoteHotKey()
    private var window: NSWindow?
    private var signals: DispatchSourceSignal?
    private static let most = 4

    func applicationDidFinishLaunching(_ note: Notification) {
        let arguments = CommandLine.arguments
        let given = arguments.firstIndex(of: "--socket").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let path = given ?? NSHomeDirectory() + "/Library/Application Support/cState/Monitor/remote.sock"
        RemoteLock.shared.start()
        let server = RemoteServer(path: path)
        switch server.start({ [weak self] in self?.take($0) }) {
        case .started: self.server = server
        case .runsAlready: exit(0)
        case .failed(let why):
            NSLog("cState Remote: %@", why)
            exit(1)
        }
        RemoteDesk.shared.start(folder: URL(fileURLWithPath: path).deletingLastPathComponent())
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.quitWhenIdle() }
        // A plain end from outside also closes the sessions and puts the windows back.
        signal(SIGTERM, SIG_IGN)
        let signals = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        signals.setEventHandler { NSApp.terminate(nil) }
        signals.resume()
        self.signals = signals
        if given == nil { showWindow() }
    }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return false }
    func applicationWillTerminate(_ note: Notification) {
        server?.stop()
        let open = lock.withLock { sessions }
        stopAll()
        open.forEach { $0.settle() }
        RemoteDesk.shared.leaveNow()
    }
    private func quitWhenIdle() {
        let idle = lock.withLock { sessions.isEmpty ? ProcessInfo.processInfo.systemUptime - lastUse : 0 }
        if idle > 600, window?.isVisible != true { NSApp.terminate(nil) }
    }

    // MARK: Requests of cstate-monitor

    private func take(_ channel: RemoteChannel) {
        guard RemoteCaller.isAllowed(channel) else { return channel.end(RemoteProblem("failed", "Only cState on this Mac may use cState Remote.")) }
        guard let frame = channel.read(within: 10), frame.kind == "H", let hello = (try? JSONSerialization.jsonObject(with: frame.data)) as? [String: Any] else { return channel.close() }
        use()
        defer { use() }
        do {
            switch hello["kind"] as? String {
            case "screen": try RemoteSession(hello, channel).run(); return
            case "status": break
            case "grant":
                guard let device = hello["device"] as? [String: Any], let id = device["id"] as? String, !id.isEmpty else { throw RemoteProblem("failed", "This request is not complete.") }
                let key = (device["key"] as? String).flatMap { Data(base64Encoded: $0) }
                try wait { RemoteRights.shared.grant(id: id, name: device["name"] as? String ?? "", key: key, levels: hello["levels"] as? [String] ?? [], done: $0) }
            case "unlock":
                guard let on = hello["on"] as? Bool else { throw RemoteProblem("failed", "This request is not complete.") }
                try wait { RemoteRights.shared.setUnlock(on, done: $0) }
            case "permission": DispatchQueue.main.async { [self] in askPermission(hello["level"] as? String ?? "look") }
            case "stop": stopAll()
            default: throw RemoteProblem("failed", "This version of cState Remote does not know this request.")
            }
            channel.send("R", json: status)
            channel.finish()
            if lock.withLock({ fresh?.look == true }), !CGPreflightScreenCaptureAccess() { startAgain() }
        } catch { channel.end(error as? RemoteProblem ?? RemoteProblem("failed", "This did not work.")) }
    }
    private func use() { lock.withLock { lastUse = ProcessInfo.processInfo.systemUptime } }
    private func wait(_ body: (@escaping @Sendable (RemoteProblem?) -> Void) -> Void) throws {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var problem: RemoteProblem?
        body { problem = $0; done.signal() }
        done.wait()
        if let problem { throw problem }
    }
    private var status: [String: Any] {
        let now = lock.withLock { sessions }
        return [
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", "permissions": permissions, "unlock": RemoteRights.shared.unlock,
            "devices": RemoteRights.shared.devices.map { ["id": $0.id, "levels": $0.levels] as [String: Any] }, "sessions": now.map(\.name),
        ]
    }

    // MARK: Permissions of macOS

    /// macOS tells a running program an old answer about the screen until it starts again. A second copy gets the new answer.
    var permissions: [String: Any] {
        var look = CGPreflightScreenCaptureAccess()
        if !look {
            let now = ProcessInfo.processInfo.systemUptime
            if let fresh = lock.withLock({ fresh }), now - fresh.at < 2 { look = fresh.look } else {
                let copy = Process(), output = Pipe()
                copy.executableURL = Bundle.main.executableURL
                copy.arguments = ["--permissions"]
                copy.standardOutput = output; copy.standardError = FileHandle.nullDevice
                if (try? copy.run()) != nil {
                    look = ((try? JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile())) as? [String: Any])?["look"] as? Bool ?? false
                    copy.waitUntilExit()
                }
                lock.withLock { fresh = (now, look) }
            }
        }
        return ["look": look, "control": RemotePermission.control]
    }
    func checkLook() throws {
        #if REMOTE_TESTS
        if CommandLine.arguments.contains("--test-pattern") { return }
        #endif
        guard !CGPreflightScreenCaptureAccess() else { return }
        guard permissions["look"] as? Bool == true else { throw RemoteProblem("permission", "Allow cState to see the screen in System Settings on the Mac.") }
        startAgain()
        throw RemoteProblem("app", "cState Remote starts again, because its rights changed. Try again.")
    }
    /// The next request of cState starts this program again, with the new rights.
    private func startAgain() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in if lock.withLock({ sessions.isEmpty }) { NSApp.terminate(nil) } }
    }
    func askPermission(_ level: String) {
        showWindow(level)
        // Somebody can ask for a right that is there already. The window then says so.
        if !(level == "control" ? RemotePermission.control : permissions["look"] as? Bool ?? false) { openPage(level) }
    }
    /// macOS lists this program only for a few minutes after it asked, so each way to the page asks again.
    func openPage(_ level: String) {
        let isControl = level == "control"
        if isControl { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) } else { _ = CGRequestScreenCaptureAccess() }
        let page = "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (isControl ? "Accessibility" : "ScreenCapture")
        if let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }
    func closeWindow() { window?.close() }
    /// The name of the page in System Settings, which changed twice in macOS 27.
    static var controlPage: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    // MARK: Sessions

    func add(_ session: RemoteSession) throws {
        try lock.withLock {
            guard sessions.count < Self.most else { throw RemoteProblem("limit", "Four devices see this Mac already. End one of them first.") }
            sessions.append(session)
        }
        // The panel is there before the first picture, and the pictures leave it out.
        DispatchQueue.main.sync { show() }
    }
    func remove(_ session: RemoteSession) {
        lock.withLock { sessions.removeAll { $0.id == session.id }; lastUse = ProcessInfo.processInfo.systemUptime }
        DispatchQueue.main.async { [self] in show() }
    }
    func stopAll() { lock.withLock { sessions }.forEach { $0.stop(RemoteProblem("stopped", "Somebody ended this on the Mac.")) } }
    func rightsChanged() {
        for session in lock.withLock({ sessions }) where !RemoteRights.shared.allows(session.phone, session.wantsControl ? "control" : "look") {
            session.stop(RemoteProblem("grant", "The Mac took this right away."))
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { RemoteState.shared.objectWillChange.send() } }
    }
    private func show() {
        let now = lock.withLock { sessions }
        panel.show(now.map { RemotePanel.Row(id: $0.id, name: $0.phoneName, controls: $0.wantsControl) }) { [weak self] in self?.stopAll() }
        hotKey.set(now.isEmpty ? nil : { [weak self] in self?.stopAll() })
    }

    /// With a level it is the guide to that permission, over System Settings. Without one it says what this program is.
    private func showWindow(_ level: String? = nil) {
        let new = window ?? {
            let new = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            new.title = "cState Remote"
            new.titleVisibility = .hidden
            new.titlebarAppearsTransparent = true
            new.isReleasedWhenClosed = false
            // The window takes the size of its page, and grows from its top edge.
            let view = NSHostingController(rootView: RemoteWindow())
            view.sizingOptions = .preferredContentSize
            new.contentViewController = view
            window = new
            return new
        }()
        let wasVisible = new.isVisible
        MainActor.assumeIsolated { RemoteState.shared.level = level }
        new.level = level == nil ? .normal : .floating
        new.layoutIfNeeded()
        if !wasVisible {
            // System Settings opens in the middle, so the guide stands at the side.
            if level != nil, let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame { new.setFrameTopLeftPoint(CGPoint(x: screen.maxX - new.frame.width - 24, y: screen.maxY - 24)) } else { new.center() }
            NSApp.activate(ignoringOtherApps: true)
        }
        new.makeKeyAndOrderFront(nil)
    }
}

/// Control-Option-Command-Period ends all sessions, in every app. It needs no permission.
final class RemoteHotKey {
    static let name = "⌃⌥⌘."
    private var key: EventHotKeyRef?, handler: EventHandlerRef?
    private var action: () -> Void = {}
    func set(_ action: (() -> Void)?) {
        guard let action else { if let key { UnregisterEventHotKey(key) }; key = nil; return }
        self.action = action
        guard key == nil else { return }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, owner in
                if let owner { Unmanaged<RemoteHotKey>.fromOpaque(owner).takeUnretainedValue().action() }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        RegisterEventHotKey(UInt32(kVK_ANSI_Period), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x6353_524D, id: 1), GetApplicationEventTarget(), 0, &key)
    }
}

// MARK: Views

enum RemoteColor {
    static let orange = Color(.sRGB, red: 243 / 255, green: 107 / 255, blue: 50 / 255)
    static let ink = Color(.sRGB, red: 20 / 255, green: 21 / 255, blue: 21 / 255)
}
struct RemoteButton: ButtonStyle {
    var isQuiet = false
    func makeBody(configuration: Configuration) -> some View { Face(isQuiet: isQuiet, configuration: configuration) }
    private struct Face: View {
        let isQuiet: Bool, configuration: Configuration
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            let isDown = configuration.isPressed
            configuration.label.font(.system(size: 13, weight: isQuiet ? .medium : .semibold)).foregroundStyle(isQuiet ? Color.primary : RemoteColor.ink)
                .padding(.horizontal, 12).frame(minHeight: 28)
                .background(isQuiet ? Color.primary.opacity(isDown ? 0.16 : hover ? 0.12 : 0.08) : RemoteColor.orange.opacity(isDown ? 0.8 : hover ? 0.9 : 1), in: Capsule())
                .scaleEffect(isDown && !reduceMotion ? 0.97 : 1)
                .contentShape(Capsule())
                .onHover { hover = $0 }
                .animation(RemoteMotion.ease(0.14), value: isDown).animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// Stays on top of all apps while a phone sees this Mac.
final class RemotePanel {
    struct Row: Identifiable, Equatable { var id: UUID, name: String, controls: Bool }
    private var panel: NSPanel?
    private struct Content: View {
        let rows: [Row], stop: () -> Void
        var body: some View {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            Circle().fill(RemoteColor.orange).frame(width: 8, height: 8)
                            Text("\(Text(row.name).fontWeight(.semibold)) \(row.controls ? "controls" : "sees") this Mac").lineLimit(1)
                        }
                    }
                }
                .font(.system(size: 13)).foregroundStyle(.white)
                Button("Stop", action: stop).buttonStyle(RemoteButton()).help("Stop (\(RemoteHotKey.name))")
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
            .background(RemoteColor.ink, in: RoundedRectangle(cornerRadius: 12))
            .fixedSize()
        }
    }
    func show(_ rows: [Row], stop: @escaping () -> Void) {
        guard !rows.isEmpty else { panel?.orderOut(nil); return }
        let isNew = panel?.isVisible != true
        let panel = self.panel ?? {
            let new = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            new.level = .statusBar
            new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            new.isOpaque = false; new.backgroundColor = .clear; new.hasShadow = false
            new.hidesOnDeactivate = false; new.isMovableByWindowBackground = true
            // The capture leaves this program out. This is the second lock for the same door.
            new.sharingType = .none
            self.panel = new
            return new
        }()
        let view = NSHostingView(rootView: Content(rows: rows, stop: stop))
        panel.contentView = view
        let size = view.fittingSize
        let top = CGPoint(x: panel.frame.midX, y: panel.frame.maxY)
        panel.setContentSize(size)
        if isNew, let screen = NSScreen.screens.first?.visibleFrame { panel.setFrameOrigin(CGPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 8)) } else { panel.setFrameOrigin(CGPoint(x: top.x - size.width / 2, y: top.y - size.height)) }
        panel.orderFrontRegardless()
    }
}

/// The guide to a permission, or what this program is, what macOS allows it and who may use it.
struct RemoteWindow: View {
    @ObservedObject private var state = RemoteState.shared
    var body: some View {
        Group { if let level = state.level { RemoteGuideView(level: level).id(level) } else { overview } }
            .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            .padding(24).padding(.top, 14).frame(width: 400, alignment: .leading)
            .task { while !Task.isCancelled { await state.check(); try? await Task.sleep(nanoseconds: 1_000_000_000) } }
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("cState Remote").font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("Your phone can see and control this Mac. cState starts this program when your phone needs it.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                permission("See the screen", "look")
                permission("Click and type", "control")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Devices").fontWeight(.semibold)
                let devices = RemoteRights.shared.devices
                if devices.isEmpty { Text("No device may see this Mac. Allow one in cState: Settings, Remote control.").foregroundStyle(.secondary) }
                ForEach(devices, id: \.id) { device in Text("\(device.name) \(device.levels.contains("control") ? "can see and control" : "can see") this Mac.") }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("While a phone is connected, a panel shows its name. Press \(RemoteHotKey.name) to stop at any time.").foregroundStyle(.secondary)
                if RemoteCaller.team == nil { Text("This is a test build without a signature. It takes requests from other unsigned programs, and forgets all devices when it quits.") }
            }
        }
    }
    private func permission(_ title: String, _ level: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(state.has(level) ? "macOS allows it" : "macOS blocks it").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !state.has(level) { Button("Set up…") { RemoteApp.shared.askPermission(level) }.buttonStyle(RemoteButton()) }
        }
    }
}
