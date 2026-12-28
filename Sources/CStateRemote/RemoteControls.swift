import AppKit
import ApplicationServices

/// The menus and controls of the front window, for a phone where a pointer is too small. All calls come on one queue.
final class RemoteControls {
    private var ids: [Element: String] = [:]
    private var elements: [String: AXUIElement] = [:]
    private var next = 1

    private struct Element: Hashable {
        let ref: AXUIElement
        static func == (a: Self, b: Self) -> Bool { CFEqual(a.ref, b.ref) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(ref)) }
    }
    /// The same control keeps its id for the whole session.
    private func id(_ element: AXUIElement) -> String {
        if let id = ids[Element(ref: element)] { return id }
        if elements.count > 20_000 { ids = [:]; elements = [:] }
        let id = String(next)
        next += 1
        ids[Element(ref: element)] = id; elements[id] = element
        return id
    }

    func answer(_ question: [String: Any], window: CGWindowID?, area: CGRect) throws -> [String: Any] {
        if let text = question["clipboard"] as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return ["ok": true]
        }
        switch question["ask"] as? String {
        case "clipboard": return ["text": String((NSPasteboard.general.string(forType: .string) ?? "").prefix(1_000_000))]
        case "menus": return try menus(window)
        case "controls": return try controls(window, area)
        default: break
        }
        if let id = question["press"] as? String { try press(element(id)); return ["ok": true] }
        if let id = question["set"] as? String {
            let element = try element(id), text = question["value"].map { "\($0)" } ?? ""
            let value: CFTypeRef = AX.value(element, kAXValueAttribute) is NSNumber ? (Double(text) ?? 0) as CFNumber : text as CFString
            guard AX.canSet(element, kAXValueAttribute), AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value) == .success else { throw RemoteProblem("failed", "This field takes no text from the phone. Tap it and type.") }
            return ["ok": true]
        }
        throw RemoteProblem("failed", "This version of cState on the Mac does not know this question.")
    }
    private func element(_ id: String) throws -> AXUIElement {
        guard let element = elements[id], AX.text(element, kAXRoleAttribute) != nil else { throw RemoteProblem("gone", "This control does not exist any more.") }
        return element
    }
    private func press(_ element: AXUIElement) throws {
        guard AX.value(element, kAXEnabledAttribute) as? Bool != false else { throw RemoteProblem("failed", "This control is off now.") }
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        let known = names as? [String] ?? []
        guard let action = [kAXPressAction, kAXPickAction, kAXConfirmAction, kAXShowMenuAction].first(where: known.contains) else {
            guard AX.canSet(element, kAXFocusedAttribute), AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw RemoteProblem("failed", "This control has no action.") }
            return
        }
        // An action that opens a dialog answers late. That is not a failure.
        let status = AXUIElementPerformAction(element, action as CFString)
        guard status == .success || status == .cannotComplete else { throw RemoteProblem("failed", "The app refused this action.") }
    }

    private func app(_ window: CGWindowID?) throws -> (AXUIElement, NSRunningApplication?) {
        let pid = window.flatMap { RemoteList.window($0)?.pid } ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let pid else { throw RemoteProblem("gone", "No app is in front.") }
        return (AX.app(pid), NSRunningApplication(processIdentifier: pid))
    }

    // MARK: Menus

    private func menus(_ window: CGWindowID?) throws -> [String: Any] {
        let (app, running) = try app(window)
        guard let bar = AX.element(app, kAXMenuBarAttribute) else { throw RemoteProblem("failed", "This app shows no menus.") }
        var left = 3000
        // The first menu is the one of Apple, with Restart and Log Out. The phone has other ways for these.
        let menus = AX.children(bar).dropFirst().compactMap { item($0, depth: 0, &left) }
        return ["app": running?.localizedName ?? "", "menus": menus]
    }
    private func item(_ element: AXUIElement, depth: Int, _ left: inout Int) -> [String: Any]? {
        guard left > 0, depth < 6 else { return nil }
        left -= 1
        let v = AX.values(element, [kAXTitleAttribute, kAXEnabledAttribute, kAXMenuItemMarkCharAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXChildrenAttribute])
        let title = v[0] as? String ?? ""
        // A line between two groups has no title.
        guard !title.isEmpty else { return depth == 0 ? nil : ["line": true] }
        var out: [String: Any] = ["id": id(element), "title": title, "enabled": v[1] as? Bool ?? true]
        if let mark = v[2] as? String, !mark.isEmpty { out["checked"] = true }
        if let key = v[3] as? String, !key.isEmpty {
            let bits = (v[4] as? NSNumber)?.intValue ?? 0
            out["shortcut"] = (bits & 4 != 0 ? "⌃" : "") + (bits & 2 != 0 ? "⌥" : "") + (bits & 1 != 0 ? "⇧" : "") + (bits & 8 == 0 ? "⌘" : "") + key
        }
        if let menu = (v[5] as? [AXUIElement])?.first {
            var items = AX.children(menu).compactMap { item($0, depth: depth + 1, &left) }
            while items.last?["line"] != nil { items.removeLast() }
            out["items"] = items
        }
        return out
    }

    // MARK: Controls

    private static let roles: [String: String] = [
        kAXButtonRole: "button", kAXCheckBoxRole: "checkbox", kAXRadioButtonRole: "radio", kAXPopUpButtonRole: "menu", kAXMenuButtonRole: "menu", kAXComboBoxRole: "field",
        kAXTextFieldRole: "field", kAXTextAreaRole: "text", kAXSliderRole: "slider", kAXIncrementorRole: "stepper", kAXDisclosureTriangleRole: "disclosure", "AXLink": "link", "AXSwitch": "switch",
    ]
    private func controls(_ window: CGWindowID?, _ area: CGRect) throws -> [String: Any] {
        let (app, running) = try app(window)
        let all = AX.children(app, kAXWindowsAttribute)
        guard let front = window.flatMap({ id in all.first { AX.windowID($0) == id } }) ?? AX.element(app, kAXFocusedWindowAttribute) ?? all.first else { throw RemoteProblem("gone", "This app has no window.") }
        var found: [[String: Any]] = [], left = 4000
        let end = ProcessInfo.processInfo.systemUptime + 2
        walk(front, area, 0, &left, end, &found)
        return ["app": running?.localizedName ?? "", "window": AX.text(front, kAXTitleAttribute) ?? "", "controls": found, "complete": left > 0 && ProcessInfo.processInfo.systemUptime < end]
    }
    private func walk(_ element: AXUIElement, _ area: CGRect, _ depth: Int, _ left: inout Int, _ end: TimeInterval, _ found: inout [[String: Any]]) {
        guard left > 0, depth < 40, found.count < 400, ProcessInfo.processInfo.systemUptime < end else { return }
        left -= 1
        let v = AX.values(element, [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXVisibleChildrenAttribute, kAXChildrenAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute])
        let role = v[0] as? String ?? "", subrole = v[1] as? String
        let frame = AX.frame(v[6], v[7])
        if let frame, depth > 0, !frame.intersects(area) { return }
        if let kind = subrole == "AXSwitch" ? "switch" : Self.roles[role], let frame, frame.width > 1, frame.height > 1 {
            let isSecret = subrole == kAXSecureTextFieldSubrole
            var out: [String: Any] = [
                "id": id(element), "role": isSecret ? "password" : kind, "enabled": v[5] as? Bool ?? true,
                "title": [v[2], v[3], v[11], v[10]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? "",
                "x": (frame.minX - area.minX) / area.width, "y": (frame.minY - area.minY) / area.height, "width": frame.width / area.width, "height": frame.height / area.height,
            ]
            // The content of a password field never leaves the Mac.
            if !isSecret { if let text = v[4] as? String { out["value"] = String(text.prefix(2000)) } else if let number = v[4] as? NSNumber { out["value"] = number } }
            if ["field", "text", "slider"].contains(kind) { out["editable"] = AX.canSet(element, kAXValueAttribute) }
            found.append(out)
            if kind != "text" { return }
        }
        for child in v[8] as? [AXUIElement] ?? v[9] as? [AXUIElement] ?? [] { walk(child, area, depth + 1, &left, end, &found) }
    }
}

/// Short calls of the Accessibility API.
enum AX {
    static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        return app
    }
    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
    }
    /// Many values with one question to the app. A value that is missing is nil.
    static func values(_ element: AXUIElement, _ names: [String]) -> [Any?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &out) == .success, let list = out as? [AnyObject], list.count == names.count else { return names.map { _ in nil } }
        return list.map { value in
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { return nil }
            return value is NSNull ? nil : value
        }
    }
    static func text(_ element: AXUIElement, _ name: String) -> String? { value(element, name) as? String }
    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        value(element, name).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }
    static func children(_ element: AXUIElement, _ name: String = kAXChildrenAttribute) -> [AXUIElement] { value(element, name) as? [AXUIElement] ?? [] }
    static func canSet(_ element: AXUIElement, _ name: String) -> Bool {
        var can = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &can) == .success && can.boolValue
    }
    static func frame(_ position: Any?, _ size: Any?) -> CGRect? {
        guard let position = position as AnyObject?, let size = size as AnyObject?, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
    /// macOS has no public way from a window of this API to its number.
    private static let number = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self) }
    static func windowID(_ window: AXUIElement) -> CGWindowID? {
        var id = CGWindowID(0)
        return number?(window, &id) == .success ? id : nil
    }
    static func window(_ id: CGWindowID, of pid: pid_t) -> AXUIElement? { children(app(pid), kAXWindowsAttribute).first { windowID($0) == id } }
    static func move(_ window: AXUIElement, to frame: CGRect) {
        var origin = frame.origin, size = frame.size
        // A smaller display limits the size, so the place goes first and again at the end.
        for _ in 0..<2 {
            if let value = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) }
            if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
        }
    }
    /// Puts a window in front, so clicks and keys arrive in it.
    static func raise(_ id: CGWindowID, of pid: pid_t) {
        if let window = window(id, of: pid) {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        AXUIElementSetAttributeValue(app(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
}
