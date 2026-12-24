import AppKit

// When cState shows in the Dock. The menu bar item stays in every mode.
enum CStateDockMode: String, CaseIterable, Identifiable {
    case always, whileOpen, never
    static let key = "dockModeV1"
    var id: String { rawValue }
    var label: String {
        switch self { case .always: "Always"; case .whileOpen: "While a window is open"; case .never: "Never" }
    }
    static var current: CStateDockMode {
        if let stored = UserDefaults.standard.string(forKey: key), let mode = CStateDockMode(rawValue: stored) { return mode }
        // Before this setting there was one switch. On means always.
        return UserDefaults.standard.bool(forKey: "showsDockIcon") ? .always : .whileOpen
    }
}

@MainActor enum CStateDock {
    private static var observers: [NSObjectProtocol] = []

    /// Call once at launch. The Dock icon then follows the windows.
    static func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let closing = note.name == NSWindow.willCloseNotification ? note.object as? NSWindow : nil
                Task { @MainActor in apply(closing: closing) }
            })
        }
        apply()
    }

    static func apply(closing: NSWindow? = nil) {
        let mode = CStateDockMode.current
        // A window in the Dock counts too. Without the Dock icon nobody could get it back.
        let open = NSApp.windows.contains { $0 !== closing && ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.titled) && !($0 is NSPanel) && $0.level == .normal }
        let policy: NSApplication.ActivationPolicy = mode == .always || (mode == .whileOpen && open) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy, NSApp.activationPolicy() != .prohibited else { return }
        NSApp.setActivationPolicy(policy)
        // A change to regular while a window is open must keep that window in front.
        if policy == .regular, open { NSApp.activate(ignoringOtherApps: true) }
    }
}
