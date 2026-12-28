import AppKit
import Carbon.HIToolbox
import IOKit.pwr_mgt

/// Posts the clicks and keys of one phone. All calls come on one queue.
final class RemoteInput {
    /// Where a place from 0 to 1 is on this Mac, in points.
    var area = CGRect.zero
    private let source = CGEventSource(stateID: .privateState)
    private let queue: DispatchQueue
    private var buttons: Set<CGMouseButton> = []
    private var keys: [CGKeyCode: CGEventFlags] = [:]
    private var held: [CGKeyCode] = []
    private var clicks: Int64 = 1
    private var scrolls = false, scrollRest = CGVector.zero, scrollEnd: DispatchWorkItem?
    private var repeats: DispatchSourceTimer?
    #if REMOTE_TESTS
    /// A test reads the events in this file. They do not go to the Mac.
    static let log = ProcessInfo.processInfo.environment["CSTATE_REMOTE_TEST_INPUT"].flatMap { FileHandle(forWritingAtPath: $0) }
    private static func write(_ event: CGEvent, to file: FileHandle) {
        var count = 0, units = [UniChar](repeating: 0, count: 20)
        event.keyboardGetUnicodeString(maxStringLength: 20, actualStringLength: &count, unicodeString: &units)
        let isKey = [.keyDown, .keyUp, .flagsChanged].contains(event.type), isScroll = event.type == .scrollWheel
        let text = isKey ? "key \(event.getIntegerValueField(.keyboardEventKeycode)) repeat \(event.getIntegerValueField(.keyboardEventAutorepeat)) \(String(utf16CodeUnits: units, count: count).debugDescription)"
            : isScroll ? "by \(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)) \(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) phase \(event.getIntegerValueField(.scrollWheelEventScrollPhase))"
            : "at \(event.location.x) \(event.location.y) clicks \(event.getIntegerValueField(.mouseEventClickState))"
        file.write(Data("\(event.type.rawValue) flags \(String(event.flags.rawValue, radix: 16)) \(text)\n".utf8))
    }
    #endif

    init(queue: DispatchQueue) { self.queue = queue }

    /// Returns a sentence when the event could not do its work.
    func take(_ event: [String: Any]) -> String? {
        func number(_ key: String) -> CGFloat { let n = (event[key] as? NSNumber)?.doubleValue ?? 0; return n.isFinite ? min(max(n, -100_000), 100_000) : 0 }
        switch event["t"] as? String {
        case "move": move(to: CGPoint(x: area.minX + number("x") * area.width, y: area.minY + number("y") * area.height))
        case "by": let now = pointer; move(to: CGPoint(x: now.x + number("dx"), y: now.y + number("dy")))
        case "down": if let button = button(event) { press(button, clicks: (event["n"] as? NSNumber)?.intValue ?? 1) }
        case "up": if let button = button(event) { release(button) }
        case "scroll": scroll(number("dx"), number("dy"), event["phase"] as? String)
        case "key":
            guard let code = (event["code"] as? NSNumber).flatMap({ CGKeyCode(exactly: $0.intValue) }), code < 256 else { return nil }
            key(code, down: event["down"] as? Bool ?? false, flags(event["mods"] as? [String] ?? []))
        case "text": if let text = event["s"] as? String { type(String(text.prefix(20_000))) }
        case "do": return perform(event["name"] as? String ?? "")
        default: break
        }
        return nil
    }

    /// Lets go of everything that this phone holds.
    func releaseAll() {
        stopRepeat()
        endScroll()
        buttons.forEach(release)
        for code in held.reversed() { modifier(code, down: false) }
        for (code, flags) in keys { keys[code] = nil; post(code, down: false, flags) }
    }

    // MARK: Pointer

    /// Where the last event of the phone put the pointer. macOS moves it a moment later, so a click right after a move would
    /// land in the old place. After that moment the real place counts, because the person at the Mac moves the pointer too.
    private var sent: (place: CGPoint, at: DispatchTime)?
    private var pointer: CGPoint {
        if let sent, DispatchTime.now() < sent.at + 0.25 { return sent.place }
        return CGEvent(source: nil)?.location ?? CGPoint(x: area.midX, y: area.midY)
    }
    /// The last row and column of a display are still inside of it.
    private func inside(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, area.minX), max(area.minX, area.maxX - 1)), y: min(max(point.y, area.minY), max(area.minY, area.maxY - 1)))
    }
    private var modifiers: CGEventFlags { held.reduce(into: []) { $0.formUnion(Self.modifierKeys[$1] ?? []) } }
    private func button(_ event: [String: Any]) -> CGMouseButton? { ["left": .left, "right": .right, "middle": .center][event["b"] as? String ?? "left"] }
    private func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.flags = modifiers
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: clicks) }
        post(event)
    }
    private func move(to point: CGPoint) {
        guard !area.isEmpty else { return }
        let old = pointer, new = inside(point)
        let (type, button): (CGEventType, CGMouseButton) = buttons.contains(.left) ? (.leftMouseDragged, .left) : buttons.contains(.right) ? (.rightMouseDragged, .right) : buttons.contains(.center) ? (.otherMouseDragged, .center) : (.mouseMoved, .left)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: new, mouseButton: button) else { return }
        event.flags = modifiers
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(new.x - old.x))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(new.y - old.y))
        post(event)
        sent = (new, .now())
    }
    private func press(_ button: CGMouseButton, clicks: Int) {
        guard !area.isEmpty, buttons.insert(button).inserted else { return }
        self.clicks = Int64(min(max(clicks, 1), 3))
        mouse(button == .left ? .leftMouseDown : button == .right ? .rightMouseDown : .otherMouseDown, inside(pointer), button)
    }
    private func release(_ button: CGMouseButton) {
        guard buttons.remove(button) != nil else { return }
        mouse(button == .left ? .leftMouseUp : button == .right ? .rightMouseUp : .otherMouseUp, inside(pointer), button)
    }

    /// Apps bounce at an edge and coast only when a scroll has a start and an end, like on a trackpad.
    private func scroll(_ dx: CGFloat, _ dy: CGFloat, _ phase: String?) {
        if phase == "began" { endScroll() }
        let x = dx + scrollRest.dx, y = dy + scrollRest.dy
        let whole = CGVector(dx: x.rounded(), dy: y.rounded())
        scrollRest = CGVector(dx: x - whole.dx, dy: y - whole.dy)
        if whole != .zero {
            postScroll(whole, phase == nil ? nil : scrolls ? .changed : .began)
            if phase != nil { scrolls = true }
        }
        scrollEnd?.cancel()
        if phase == "ended" { endScroll() } else if scrolls {
            // The end can get lost with the phone.
            let work = DispatchWorkItem { [weak self] in self?.endScroll() }
            scrollEnd = work
            queue.asyncAfter(deadline: .now() + 2, execute: work)
        }
    }
    private func endScroll() {
        scrollEnd?.cancel(); scrollEnd = nil
        if scrolls { scrolls = false; postScroll(.zero, .ended) }
        scrollRest = .zero
    }
    private func postScroll(_ by: CGVector, _ phase: CGScrollPhase?) {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(by.dy), wheel2: Int32(by.dx), wheel3: 0) else { return }
        event.location = pointer
        event.flags = modifiers
        if let phase {
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        }
        post(event)
    }

    // MARK: Keys

    private static let modifierKeys: [CGKeyCode: CGEventFlags] = [54: .maskCommand, 55: .maskCommand, 56: .maskShift, 60: .maskShift, 58: .maskAlternate, 61: .maskAlternate, 59: .maskControl, 62: .maskControl, 63: .maskSecondaryFn]
    /// A keyboard marks the arrows and the F keys by itself, and shortcuts look for that.
    private static func marks(_ code: CGKeyCode) -> CGEventFlags {
        switch code {
        case 123...126: return [.maskSecondaryFn, .maskNumericPad]
        case 96...101, 103, 105, 106, 107, 109, 111, 113, 114...122, 160: return .maskSecondaryFn
        default: return []
        }
    }
    private func flags(_ names: [String]) -> CGEventFlags {
        names.reduce(into: []) { $0.formUnion(["cmd": .maskCommand, "opt": .maskAlternate, "ctrl": .maskControl, "shift": .maskShift, "fn": .maskSecondaryFn][$1] ?? []) }
    }
    private func key(_ code: CGKeyCode, down: Bool, _ flags: CGEventFlags) {
        if Self.modifierKeys[code] != nil {
            if down != held.contains(code) { modifier(code, down: down) }
            return
        }
        if down {
            let all = flags.union(modifiers).union(Self.marks(code))
            keys[code] = all
            post(code, down: true, all)
            startRepeat(code, all)
        } else if let all = keys.removeValue(forKey: code) {
            stopRepeat()
            post(code, down: false, all)
        }
    }
    private func modifier(_ code: CGKeyCode, down: Bool) {
        if down { held.append(code) } else { held.removeAll { $0 == code } }
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.type = .flagsChanged
        event.flags = modifiers
        post(event)
    }
    private func post(_ code: CGKeyCode, down: Bool, _ flags: CGEventFlags, text: [UInt16] = [], again: Bool = false) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
        if again { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        // Always all flags, so nothing stays from the event before.
        event.flags = flags
        post(event)
    }
    /// A posted key does not repeat by itself.
    private func startRepeat(_ code: CGKeyCode, _ flags: CGEventFlags) {
        stopRepeat()
        guard !flags.contains(.maskCommand) else { return }
        let new = DispatchSource.makeTimerSource(queue: queue)
        new.schedule(deadline: .now() + max(0.4, NSEvent.keyRepeatDelay), repeating: max(0.03, NSEvent.keyRepeatInterval))
        new.setEventHandler { [weak self] in self?.post(code, down: true, flags, again: true) }
        new.resume()
        repeats = new
    }
    private func stopRepeat() { repeats?.cancel(); repeats = nil }

    /// Types with the keys of the keyboard layout where it has them. The lock screen and virtual machines look at the key.
    /// All other characters go as text, and also everything while an input method for Chinese or Japanese is on.
    private func type(_ text: String) {
        stopRepeat()
        let layout = DispatchQueue.main.sync { RemoteLayout.current() }
        for character in text.replacingOccurrences(of: "\r\n", with: "\n") {
            if let code: CGKeyCode = ["\n": 36, "\r": 36, "\t": 48][character] { post(code, down: true, []); post(code, down: false, []) } else {
                let units = Array(String(character).utf16)
                let press = layout[character]
                let flags: CGEventFlags = press?.shift == true ? .maskShift : []
                if press?.shift == true { modifier(56, down: true) }
                post(press?.code ?? 0, down: true, flags, text: units)
                post(press?.code ?? 0, down: false, flags, text: units)
                if press?.shift == true { modifier(56, down: false) }
            }
            usleep(1000)
        }
    }

    // MARK: Actions of the Mac

    /// The shortcuts of System Settings, by their number there. The first one that is on counts.
    private static let shortcuts: [String: [(id: Int, code: CGKeyCode, flags: UInt64)]] = [
        "missionControl": [(108, 160, 0x800000), (32, 126, 0x840000)], "appWindows": [(115, 160, 0x840000), (33, 125, 0x840000)],
        "spaceLeft": [(79, 123, 0x840000)], "spaceRight": [(81, 124, 0x840000)],
        "showDesktop": [(36, 103, 0x800000), (110, 160, 0x900000)], "spotlight": [(64, 49, 0x100000)],
    ]
    private func perform(_ name: String) -> String? {
        if name == "wake" { Self.wake(); return nil }
        if name == "appSwitcher" { chord(48, .maskCommand); return nil }
        guard let list = Self.shortcuts[name] else { return nil }
        CFPreferencesAppSynchronize("com.apple.symbolichotkeys" as CFString)
        let own = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: [String: Any]] ?? [:]
        for shortcut in list {
            let set = own[String(shortcut.id)]
            if let on = set?["enabled"] as? NSNumber, !on.boolValue { continue }
            var code = shortcut.code, flags = shortcut.flags
            if let keys = (set?["value"] as? [String: Any])?["parameters"] as? [NSNumber], keys.count == 3 {
                guard let new = CGKeyCode(exactly: keys[1].intValue), new != 0xFFFF else { continue }
                code = new; flags = keys[2].uint64Value
            }
            chord(code, CGEventFlags(rawValue: flags))
            return nil
        }
        return "This shortcut is off on the Mac. Turn it on in System Settings, Keyboard, Keyboard Shortcuts."
    }
    /// Presses the modifiers for real, because macOS looks at them for its own shortcuts. A key that the phone holds and the
    /// shortcut does not have goes up for this time, or it would be another shortcut.
    private func chord(_ code: CGKeyCode, _ flags: CGEventFlags) {
        let codes: [CGKeyCode] = [(.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55)].compactMap { (flag: CGEventFlags, code: CGKeyCode) in flags.contains(flag) && !held.contains(code) ? code : nil }
        let extra = held.filter { !flags.contains(Self.modifierKeys[$0] ?? []) }
        extra.forEach { modifier($0, down: false) }
        codes.forEach { modifier($0, down: true) }
        let all = flags.union(modifiers).union(Self.marks(code))
        post(code, down: true, all)
        post(code, down: false, all)
        usleep(30_000)
        codes.reversed().forEach { modifier($0, down: false) }
        extra.forEach { modifier($0, down: true) }
    }
    static func wake() {
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("cState remote control" as CFString, kIOPMUserActiveLocal, &id)
    }
    /// macOS adds and removes no display while its screens sleep.
    static func wakeScreens() {
        wake()
        for _ in 0..<60 where CGDisplayIsAsleep(CGMainDisplayID()) != 0 { usleep(50_000) }
    }

    private func post(_ event: CGEvent) {
        #if REMOTE_TESTS
        if let file = Self.log { return Self.write(event, to: file) }
        #endif
        event.post(tap: .cghidEventTap)
    }
}

/// Which key makes which character in the keyboard layout of the person.
enum RemoteLayout {
    struct Press { var code: CGKeyCode, shift: Bool }
    /// On the main thread. Empty while an input method is on.
    static func current() -> [Character: Press] {
        guard let input = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), let type = TISGetInputSourceProperty(input, kTISPropertyInputSourceType),
              CFEqual(Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue(), kTISTypeKeyboardLayout), let raw = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var table: [Character: Press] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for shift in [false, true] {
                // The keys of the main block. 10 is the extra key of an ISO keyboard.
                for code in CGKeyCode(0)..<51 where code != 36 && code != 48 {
                    var dead: UInt32 = 0, count = 0, units = [UniChar](repeating: 0, count: 4)
                    guard UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) : 0, UInt32(LMGetKbdType()), 0, &dead, 4, &count, &units) == noErr, dead == 0, count > 0 else { continue }
                    let text = String(utf16CodeUnits: units, count: count)
                    if text.count == 1, let character = text.first, table[character] == nil { table[character] = Press(code: code, shift: shift) }
                }
            }
        }
        return table
    }
}
