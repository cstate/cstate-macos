import AppKit
import Carbon.HIToolbox
import SwiftUI

/// One key that works in every app. It needs no permission, because macOS only reports this key.
@MainActor final class CSHotKey {
    var action: () -> Void = {}
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var current: CSPanelLayout.Shortcut?
    /// macOS refused the last key, because another app has it.
    private(set) static var isRefused = false

    func set(_ shortcut: CSPanelLayout.Shortcut?) {
        guard shortcut != current else { return }
        current = shortcut
        if let key { UnregisterEventHotKey(key); self.key = nil }
        Self.isRefused = false
        guard let shortcut else { return }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, owner in
                guard let owner else { return noErr }
                let hotKey = Unmanaged<CSHotKey>.fromOpaque(owner).takeUnretainedValue()
                MainActor.assumeIsolated { hotKey.action() }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        Self.isRefused = RegisterEventHotKey(shortcut.keyCode, UInt32(modifiers), EventHotKeyID(signature: 0x6353_5450, id: 1), GetApplicationEventTarget(), 0, &key) != noErr
    }
}

/// Records a key. Escape stops, and a key without Command, Option or Control does not count.
struct CSShortcutButton: View {
    @Binding var shortcut: CSPanelLayout.Shortcut?
    @State private var monitor: Any?
    var body: some View {
        HStack(spacing: 4) {
            Button { monitor == nil ? listen() : stop() } label: { Text(monitor != nil ? "Press keys…" : shortcut?.label ?? "Set shortcut").lineLimit(1).fixedSize() }.csButton()
                .help(monitor != nil ? "Press a key with Command, Option or Control. Esc stops." : "Record a new shortcut")
            if shortcut != nil, monitor == nil {
                Button { shortcut = nil } label: { CSIcon("x", .bold, size: 13) }.buttonStyle(CSMacIconButtonStyle()).help("Remove the shortcut").accessibilityLabel("Remove the shortcut")
            }
        }
        .onDisappear(perform: stop)
    }
    private func listen() {
        NSApp.currentEvent?.window?.makeKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == UInt16(kVK_Escape), flags.isEmpty { stop(); return nil }
            guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
            shortcut = .init(keyCode: UInt32(event.keyCode), modifiers: flags.rawValue, label: Self.label(event, flags))
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    private static func label(_ event: NSEvent, _ flags: NSEvent.ModifierFlags) -> String {
        let names: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                                    kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        let key = names[Int(event.keyCode)] ?? (event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? "?").uppercased()
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key
    }
}
