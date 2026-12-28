import AppKit
import AudioToolbox
import CoreAudio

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
        case "shortcuts": return ["shortcuts": try await shortcuts()]
        case "runShortcut":
            guard let id = (fields["id"] as? String).flatMap(UUID.init(uuidString:)) else { throw Problem("This shortcut does not exist.") }
            return ["output": try await runShortcut(id, input: fields["input"] as? String)]
        case "apps":
            var report: [String: Any] = ["running": running(), "all": await Task.detached { installed() }.value]
            if let sound = try? sound() { report.merge(sound) { a, _ in a } }
            return report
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
            // Quit, never force quit. An app with unsaved work asks on the Mac.
            guard apps.map({ $0.terminate() }).contains(true) else { throw Problem("The app did not take the request.") }
            return [:]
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
    private static func runShortcut(_ id: UUID, input: String?) async throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-shortcut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appendingPathComponent("output.txt")
        var arguments = ["run", id.uuidString, "--output-path", output.path, "--output-type", "public.plain-text"]
        if let input, !input.isEmpty {
            let file = folder.appendingPathComponent("input.txt")
            try Data(input.utf8).write(to: file)
            arguments += ["--input-path", file.path]
        }
        _ = try await command(arguments, limit: longest)
        // A shortcut without a result writes no file.
        return String(decoding: ((try? Data(contentsOf: output)) ?? Data()).prefix(mostText), as: UTF8.self)
    }
    /// Runs `shortcuts`. The person can also stop a shortcut on the Mac.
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
                if process.terminationReason == .uncaughtSignal { done.resume(throwing: Problem("The shortcut did not end in time. cState stopped it.")) }
                else if process.terminationStatus != 0 {
                    let said = String(decoding: problem, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    done.resume(throwing: Problem(said.isEmpty ? "The shortcut did not work." : said.contains("find shortcut") ? "This shortcut does not exist any more." : said.replacingOccurrences(of: "Error: ", with: "")))
                } else { done.resume(returning: String(decoding: text, as: UTF8.self)) }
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

    // MARK: sound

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
#endif
