import AppKit
import AudioToolbox
import CoreAudio
import CryptoKit

// What the person's iPhone asks this Mac to do: shortcuts, apps, sound and the clipboard. ../../../monitorbot/docs/live.md has the
// fields. The program `cstate-monitor` lets an action through only when the person allowed the device in Settings, Remote control.

#if !APP_STORE
@MainActor enum CStateRemoteWork {
    struct Problem: LocalizedError { let text: String; init(_ text: String) { self.text = text }; var errorDescription: String? { text } }
    /// The program forgets a question after two minutes.
    nonisolated private static let longest: TimeInterval = 105
    nonisolated private static let mostText = 1_000_000

    static func run(_ fields: [String: Any]) async -> Data {
        let answer: [String: Any]
        do { answer = try await act(fields) } catch { answer = ["error": error.localizedDescription] }
        return (try? JSONSerialization.data(withJSONObject: answer)) ?? Data("{}".utf8)
    }

    private static func act(_ fields: [String: Any]) async throws -> [String: Any] {
        switch fields["do"] as? String {
        // `runs` tells the phone that this version knows `startShortcut`, `shortcutRun`, `stopShortcut`, `shortcutLooks` and `shortcutIcons`.
        case "shortcuts": return ["shortcuts": try await shortcuts(), "runs": true]
        case "startShortcut": return ["run": try startShortcut(fields)]
        case "shortcutRun": return try await news(of: fields["run"] as? String ?? "", seen: fields["seen"] as? String)
        case "stopShortcut": runs[fields["run"] as? String ?? ""]?.process.terminate(); return [:]
        case "shortcutLooks": return await looks()
        case "shortcutIcons": return ["icons": Dictionary((fields["ids"] as? [String] ?? []).prefix(24).map { ($0, pictures[$0]?.base64EncodedString() ?? "") }) { a, _ in a }]
        case "runShortcut": return ["output": try await runShortcut(fields)]
        case "apps":
            // `icons` tells the phone that this version knows `icons` and `sound`, and `force` that it can end an app that does not quit.
            let report: [String: Any] = ["running": running(), "all": await Task.detached { installed() }.value, "icons": true, "force": true]
            return report.merging(soundNow()) { a, _ in a }
        case "icons":
            let ids = (fields["ids"] as? [String] ?? []).prefix(24)
            let paths = ids.map { ($0, NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path) }
            return ["icons": await Task.detached { Dictionary(paths.map { id, path in (id, path.flatMap(icon)?.base64EncodedString() ?? "") }) { a, _ in a } }.value]
        case "sound": return soundNow()
        case "openApp":
            guard let id = fields["id"] as? String, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw Problem("This app is not on the Mac.") }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return [:]
        case "quitApp":
            // The app itself carries this question, and Finder does not end.
            guard let id = fields["id"] as? String, id != Bundle.main.bundleIdentifier, id != "com.apple.finder" else { throw Problem("This app stays open.") }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            guard !apps.isEmpty else { throw Problem("This app is not open.") }
            // Force quit only when the person asked for it. An app with unsaved work asks on the Mac otherwise.
            let force = fields["force"] as? Bool == true
            guard apps.map({ force ? $0.forceTerminate() : $0.terminate() }).contains(true) else { throw Problem("The app did not take the request.") }
            let end = Date().addingTimeInterval(4)
            while apps.contains(where: { !$0.isTerminated }), Date() < end { try? await Task.sleep(nanoseconds: 200_000_000) }
            return ["open": apps.contains { !$0.isTerminated }]
        case "setVolume":
            if let value = fields["value"] as? Double { try setVolume(value) }
            if let muted = fields["muted"] as? Bool { try setMuted(muted) }
            return try sound()
        case "media": try media(fields["key"] as? String ?? ""); return [:]
        case "readClipboard":
            // A password manager marks what it copies. That never leaves the Mac.
            let board = NSPasteboard.general, secret: [NSPasteboard.PasteboardType] = [.init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")]
            guard board.availableType(from: secret) == nil else { throw Problem("The clipboard has a password. cState does not send it.") }
            return ["text": String((board.string(forType: .string) ?? "").prefix(mostText))]
        case "writeClipboard":
            guard let text = fields["text"] as? String, text.utf8.count <= mostText else { throw Problem("This text is too long.") }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return [:]
        default: throw Problem("The Mac needs a newer cState for this.")
        }
    }

    // MARK: shortcuts

    private static func shortcuts() async throws -> [[String: String]] {
        let text = try await command(["list", "--show-identifiers"], limit: 20)
        // Name (UUID)
        return text.split(separator: "\n").compactMap { line in
            guard line.hasSuffix(")"), let open = line.lastIndex(of: "(") else { return nil }
            let id = line[line.index(after: open)...].dropLast()
            guard UUID(uuidString: String(id)) != nil else { return nil }
            return ["id": String(id), "name": line[..<open].trimmingCharacters(in: .whitespaces)]
        }
    }
    /// A shortcut that a phone started. It goes on without the phone, for as long as it needs.
    private final class ShortcutRun {
        let process = Process()
        var state = "running", output = "", problem: String?, endedAt: Date?
    }
    private static var runs: [String: ShortcutRun] = [:]

    private static func startShortcut(_ fields: [String: Any]) throws -> String {
        guard let id = (fields["id"] as? String).flatMap(UUID.init(uuidString:)) else { throw Problem("This shortcut does not exist.") }
        runs = runs.filter { $0.value.endedAt.map { Date().timeIntervalSince($0) < 600 } ?? true }
        guard runs.values.filter({ $0.endedAt == nil }).count < 8 else { throw Problem("Many shortcuts run on this Mac now. Wait until one ends.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-shortcut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let output = folder.appendingPathComponent("output.txt"), wrong = folder.appendingPathComponent("problem.txt")
        let run = ShortcutRun(), token = UUID().uuidString
        do {
            var arguments = ["run", id.uuidString, "--output-path", output.path, "--output-type", "public.plain-text"]
            if let input = fields["input"] as? String, !input.isEmpty {
                let file = folder.appendingPathComponent("input.txt")
                try Data(input.utf8).write(to: file)
                arguments += ["--input-path", file.path]
            }
            FileManager.default.createFile(atPath: wrong.path, contents: nil)
            run.process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            run.process.arguments = arguments
            run.process.standardInput = FileHandle.nullDevice
            run.process.standardOutput = FileHandle.nullDevice
            run.process.standardError = try FileHandle(forWritingTo: wrong)
            run.process.terminationHandler = { process in
                // A shortcut without a result writes no file.
                let text = String(decoding: ((try? Data(contentsOf: output)) ?? Data()).prefix(mostText), as: UTF8.self)
                let said = String(decoding: (try? Data(contentsOf: wrong)) ?? Data(), as: UTF8.self)
                let problem = process.terminationReason == .uncaughtSignal ? "The shortcut was stopped." : process.terminationStatus == 0 ? nil : shortcutProblem(said)
                try? FileManager.default.removeItem(at: folder)
                Task { @MainActor in run.output = text; run.problem = problem; run.state = problem == nil ? "done" : "failed"; run.endedAt = Date() }
            }
            try run.process.run()
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
        runs[token] = run
        return token
    }
    nonisolated private static func shortcutProblem(_ said: String) -> String {
        let said = said.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "Error: ", with: "")
        if said.isEmpty { return "The shortcut did not work." }
        if said.contains("find shortcut") { return "This shortcut does not exist any more." }
        return said.contains("was cancelled") ? "The shortcut was cancelled on the Mac." : said
    }
    /// What a shortcut does now. It waits some seconds for a change from `seen`, so the phone hears about a question at once.
    private static func news(of token: String, seen: String?) async throws -> [String: Any] {
        let end = Date().addingTimeInterval(8)
        while true {
            guard let run = runs[token] else { throw Problem("cState started again on the Mac, so it does not know this shortcut any more.") }
            let window = run.endedAt == nil ? question() : nil, mark = window.map { "asks \($0)" } ?? run.state
            if mark != seen || Date() >= end {
                var now: [String: Any] = ["state": window == nil ? run.state : "asks", "mark": mark]
                if let window { now["window"] = window; now["locked"] = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }
                if run.state == "done" { now["output"] = run.output }
                if let problem = run.problem { now["problem"] = problem }
                return now
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }
    /// The window in which a shortcut asks something: a menu, a text or a file. One program of macOS shows it for all shortcuts, and does not say for which one.
    private static func question() -> Int? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        for info in list {
            guard let pid = (info[kCGWindowOwnerPID] as? NSNumber)?.int32Value, let id = info[kCGWindowNumber] as? NSNumber, info[kCGWindowAlpha] as? Double ?? 1 > 0.05,
                  let box = info[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: box), frame.width >= 160, frame.height >= 80 else { continue }
            var path = [CChar](repeating: 0, count: 4096)
            if proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(cString: path).hasSuffix("/ShortcutsViewService") { return id.intValue }
        }
        return nil
    }
    /// For Siri, and for a phone with an older cState: they wait for the end and cannot show a question.
    private static func runShortcut(_ fields: [String: Any]) async throws -> String {
        let token = try startShortcut(fields), end = Date().addingTimeInterval(longest)
        var seen: String?
        while Date() < end {
            let now = try await news(of: token, seen: seen)
            seen = now["mark"] as? String
            switch now["state"] as? String {
            case "done": return now["output"] as? String ?? ""
            case "failed": throw Problem(now["problem"] as? String ?? "The shortcut did not work.")
            case "asks": throw Problem("The shortcut asks something. Answer it on the Mac.")
            default: break
            }
        }
        throw Problem("The shortcut still runs on the Mac.")
    }

    // MARK: the icons of shortcuts

    /// The pictures by their hash. Shortcuts with the same icon and color share one.
    private static var pictures: [String: Data] = [:]
    private static var known: [String: String] = [:], readAt = Date.distantPast
    /// `yes`, `ask` while macOS waits for the person, `reading`, `no` or `failed`.
    private static var access = "yes"
    private static var reading: Task<Void, Never>?

    /// Which picture belongs to which shortcut. macOS asks the person one time if cState may read this from Shortcuts.
    /// That question can wait for hours, so the phone hears after some seconds that it is there.
    private static func looks() async -> [String: Any] {
        if reading == nil, access != "yes" || Date().timeIntervalSince(readAt) > 30 {
            access = "ask"
            reading = Task {
                do {
                    let found = try await CStateShortcutLooks.read { access = "reading" }
                    pictures.merge(found.map { ($0.value.mark, $0.value.picture) }) { _, new in new }
                    known = found.mapValues(\.mark); readAt = Date(); access = "yes"
                } catch { access = (error as NSError).code == Int(errAEEventNotPermitted) ? "no" : "failed" }
                reading = nil
            }
        }
        let end = Date().addingTimeInterval(15)
        while reading != nil, Date() < end { try? await Task.sleep(nanoseconds: 200_000_000) }
        return ["looks": known, "access": access]
    }

    /// Asks `shortcuts` something that ends by itself.
    nonisolated private static func command(_ arguments: [String], limit: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), out = Pipe(), wrong = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = out
                process.standardError = wrong
                do { try process.run() } catch { done.resume(throwing: error); return }
                let late = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: late)
                let text = out.fileHandleForReading.readDataToEndOfFile(), problem = wrong.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                late.cancel()
                if process.terminationReason == .uncaughtSignal { done.resume(throwing: Problem("Shortcuts did not answer in time.")) }
                else if process.terminationStatus != 0 { done.resume(throwing: Problem(shortcutProblem(String(decoding: problem, as: UTF8.self)))) }
                else { done.resume(returning: String(decoding: text, as: UTF8.self)) }
            }
        }
    }

    // MARK: apps

    private static func running() -> [[String: Any]] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { app in
            app.bundleIdentifier.map { ["id": $0, "name": app.localizedName ?? $0, "active": app.isActive] }
        }.sorted { ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending }
    }
    nonisolated private static func installed() -> [[String: String]] {
        let files = FileManager.default
        var found: [String: String] = [:]
        for place in ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
            for name in (try? files.contentsOfDirectory(atPath: place)) ?? [] where name.hasSuffix(".app") {
                let path = place + "/" + name
                guard let id = Bundle(path: path)?.bundleIdentifier, found[id] == nil else { continue }
                found[id] = files.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            }
        }
        return found.map { ["id": $0.key, "name": $0.value] }.sorted { ($0["name"] ?? "").localizedStandardCompare($1["name"] ?? "") == .orderedAscending }
    }

    /// The icon of an app as macOS draws it, large enough for the row of a phone.
    nonisolated private static func icon(_ path: String) -> Data? {
        autoreleasepool {
            let side = 96
            guard let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: picture) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            NSWorkspace.shared.icon(forFile: path).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
            return picture.representation(using: .png, properties: [:])
        }
    }

    // MARK: sound

    /// The volume when this output has one, and the apps that use the output.
    private static func soundNow() -> [String: Any] {
        var now = (try? sound()) ?? [:]
        if #available(macOS 14.2, *) { now["playing"] = playing() }
        return now
    }
    /// macOS does not tell an app if a song plays or is paused. It tells which programs use the sound output now.
    @available(macOS 14.2, *) private static func playing() -> [String] {
        func value<Value>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: Value) -> Value {
            var value = start, size = UInt32(MemoryLayout<Value>.size), place = address(selector, kAudioObjectPropertyScopeGlobal)
            return AudioObjectGetPropertyData(object, &place, 0, nil, &size, &value) == noErr ? value : start
        }
        var size = UInt32(0), place = address(kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &place, 0, nil, &size) == noErr, size > 0 else { return [] }
        var programs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &place, 0, nil, &size, &programs) == noErr else { return [] }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let names = programs.filter { value($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 }.compactMap { program -> String? in
            // The sound of a browser comes from a helper inside of the app.
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(value(program, kAudioProcessPropertyPID, pid_t(0)), &path, UInt32(path.count)) > 0 else { return nil }
            let file = String(cString: path)
            return apps.first { app in app.bundleURL.map { file.hasPrefix($0.path + "/") } ?? false }?.localizedName
        }
        return Set(names).sorted()
    }
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func output() throws -> AudioDeviceID {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size), place = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, &size, &device) == noErr, device != 0 else { throw Problem("The Mac has no sound output.") }
        return device
    }
    private static func sound() throws -> [String: Any] {
        let device = try output()
        var volume = Float32(0), muted = UInt32(0), size = UInt32(MemoryLayout<Float32>.size), place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectGetPropertyData(device, &place, 0, nil, &size, &volume) == noErr else { throw noVolume }
        place = address(kAudioDevicePropertyMute); size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &place, 0, nil, &size, &muted)
        return ["volume": (Double(volume) * 100).rounded() / 100, "muted": muted != 0]
    }
    private static let noVolume = Problem("This sound output has no volume control. Change it on the display or the speaker.")
    private static func setVolume(_ value: Double) throws {
        var volume = Float32(min(max(value, 0), 1)), place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectSetPropertyData(try output(), &place, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume) == noErr else { throw noVolume }
    }
    private static func setMuted(_ on: Bool) throws {
        var muted = UInt32(on ? 1 : 0), place = address(kAudioDevicePropertyMute)
        guard AudioObjectSetPropertyData(try output(), &place, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted) == noErr else { throw Problem("This sound output has no mute.") }
    }
    /// The media keys of the keyboard. macOS lets an app press them only with the Accessibility permission.
    private static func media(_ name: String) throws {
        let keys = ["play": 16, "next": 17, "previous": 18]
        guard let key = keys[name] else { throw Problem("The Mac does not know this key.") }
        guard CGPreflightPostEventAccess() else { throw Problem("macOS does not let cState press media keys yet. On the Mac: System Settings, Privacy & Security, Accessibility.") }
        for (state, flags) in [(0xa, 0xa00), (0xb, 0xb00)] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(flags)), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

/// The icons of the shortcuts. Shortcuts gives them only to scripts, so cState asks as a script does, and macOS asks the person one time.
enum CStateShortcutLooks {
    struct Look { var mark: String, picture: Data }
    private struct Failed: Error {}
    private static let events = "com.apple.shortcuts.events"
    private static let queue = DispatchQueue(label: "app.cstate.shortcut-looks", qos: .userInitiated)

    /// `allowed` comes after the first answer: from then on macOS asks nothing.
    static func read(allowed: @escaping @MainActor () -> Void) async throws -> [String: Look] {
        // An event does not start this program of macOS. It has no window.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: events) else { throw Failed() }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false; configuration.addsToRecentItems = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return try await withCheckedThrowingContinuation { done in queue.async { done.resume(with: Result { try all(allowed) }) } }
    }
    private static func all(_ allowed: @escaping @MainActor () -> Void) throws -> [String: Look] {
        let ids = try get("ID  ")
        Task { @MainActor in allowed() }
        let colors = try get("colr"), icons = try get("sico")
        guard ids.numberOfItems == icons.numberOfItems, ids.numberOfItems > 0 else { return [:] }
        var found: [String: Look] = [:]
        for i in 1...ids.numberOfItems {
            guard let id = ids.atIndex(i)?.stringValue, let data = icons.atIndex(i)?.data, let picture = draw(data, on: colors.numberOfItems == ids.numberOfItems ? colors.atIndex(i)?.data : nil) else { continue }
            found[id] = Look(mark: SHA256.hash(data: picture).prefix(12).map { String(format: "%02x", $0) }.joined(), picture: picture)
        }
        return found
    }
    /// One property of every shortcut, as `get icon of every shortcut` in a script.
    private static func get(_ property: String) throws -> NSAppleEventDescriptor {
        var every = code("all ")
        let all = NSAppleEventDescriptor(descriptorType: code("abso"), bytes: &every, length: 4)!
        let shortcuts = object("srct", of: .null(), by: "indx", all)
        let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("getd"), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: events), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(object("prop", of: shortcuts, by: "prop", NSAppleEventDescriptor(typeCode: code(property))), forKeyword: keyDirectObject)
        let answer = try event.sendEvent(options: .waitForReply, timeout: 3600)
        if let problem = answer.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, problem != 0 { throw NSError(domain: NSOSStatusErrorDomain, code: Int(problem)) }
        guard let list = answer.paramDescriptor(forKeyword: keyDirectObject) else { throw Failed() }
        return list
    }
    private static func object(_ kind: String, of parent: NSAppleEventDescriptor, by form: String, _ which: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(kind)), forKeyword: code("want"))
        record.setDescriptor(parent, forKeyword: code("from"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(which, forKeyword: code("seld"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }
    private static func code(_ text: String) -> OSType { text.utf8.reduce(0) { $0 << 8 | OSType($1) } }

    /// Red, green and blue as three numbers of 16 bits.
    private static func tint(_ color: Data?) -> NSColor {
        guard let color, color.count == 6 else { return .systemIndigo }
        let bytes = [UInt8](color)
        func part(_ at: Int) -> CGFloat { CGFloat(UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8) / 65_535 }
        return NSColor(srgbRed: part(0), green: part(2), blue: part(4), alpha: 1)
    }
    /// A picture of 96 pixels. A symbol without its own background gets the color of the shortcut.
    private static func draw(_ data: Data, on color: Data?) -> Data? {
        autoreleasepool {
            let side = 96
            guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0,
                  let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: picture) else { return nil }
            let all = NSRect(x: 0, y: 0, width: side, height: side)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            image.draw(in: all)
            // A full icon has color in the middle of its edges. Only its corners are round.
            let isFull = [(side / 2, 5), (5, side / 2), (side - 6, side / 2)].allSatisfy { (picture.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 0) > 0.5 }
            if !isFull {
                context.cgContext.clear(all)
                tint(color).setFill()
                NSBezierPath(roundedRect: all, xRadius: 26, yRadius: 26).fill()
                let fit = 56 / max(image.size.width, image.size.height), size = NSSize(width: image.size.width * fit, height: image.size.height * fit)
                image.draw(in: NSRect(x: (96 - size.width) / 2, y: (96 - size.height) / 2, width: size.width, height: size.height))
            }
            return picture.representation(using: .png, properties: [:])
        }
    }
}
#endif
