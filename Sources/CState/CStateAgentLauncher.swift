import AppKit
import Foundation

/// Starts a coding agent on this Mac with a message already typed, such as the hand-off text of a security finding.
/// It opens the agent in a Terminal window with the agent's own approval prompts. It passes no flag that skips them.
enum CStateAgentLauncher {
    struct Agent: Identifiable, Equatable {
        let id: String
        let name: String
        let executable: URL
        /// The name of its logo.
        var logo = ""
        /// What comes before the first message. Without it, some agents answer once and close.
        var opening: [String] = []
    }
    enum Failure: LocalizedError {
        case unavailable, folder, script
        var errorDescription: String? {
            switch self {
            case .unavailable: "This version of cState cannot start another program. Copy the prompt and paste it into your agent."
            case .folder: "The folder of the repository was not found on this Mac."
            case .script: "cState could not open Terminal. Copy the prompt and paste it into your agent."
            }
        }
    }

    /// The App Store build is sandboxed. It cannot start another program.
    static var canStart: Bool {
        #if APP_STORE
        false
        #else
        true
        #endif
    }

    struct Known { let id: String, name: String, command: String, logo: String; var opening: [String] = [] }
    /// The agents that take a first message and then stay open. The order is the one a new person gets.
    static let known = [
        Known(id: "claude", name: "Claude Code", command: "claude", logo: "claude-code"),
        Known(id: "codex", name: "Codex", command: "codex", logo: "codex"),
        Known(id: "opencode", name: "OpenCode", command: "opencode", logo: "opencode", opening: ["--prompt"]),
        Known(id: "antigravity", name: "Antigravity", command: "agy", logo: "antigravity-cli", opening: ["--prompt-interactive"]),
        Known(id: "gemini", name: "Gemini CLI", command: "gemini", logo: "gemini-cli", opening: ["--prompt-interactive"]),
        Known(id: "hermes", name: "Hermes Agent", command: "hermes", logo: "hermes-agent", opening: ["chat", "--query"]),
    ]
    static let folders: [String] = {
        let home = NSHomeDirectory()
        return [home + "/.local/bin", home + "/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", home + "/.npm-global/bin", home + "/.bun/bin", home + "/.volta/bin", home + "/.cargo/bin", "/usr/bin"]
    }()

    /// The agents installed on this Mac, in the order of the person. A tool in the usual folders is found at once. Others are looked up in a login shell.
    static func installed(for area: AgentArea? = nil) async -> [Agent] {
        guard canStart else { return [] }
        let found = await Task.detached(priority: .userInitiated) {
            known.compactMap { entry in
                executable(entry.command).map { Agent(id: entry.id, name: entry.name, executable: $0, logo: entry.logo, opening: entry.opening) }
            }
        }.value
        return AgentPreference.sort(found, for: area)
    }

    /// Where a command is. The login shell is asked at most once for each command.
    static func executable(_ command: String) -> URL? {
        found.lock(); defer { found.unlock() }
        if let known = places[command], FileManager.default.isExecutableFile(atPath: known.path) { return known }
        guard !missing.contains(command) else { return nil }
        let url = locate(command)
        if let url { places[command] = url } else { missing.insert(command) }
        return url
    }
    private static let found = NSLock()
    private static var places: [String: URL] = [:]
    private static var missing: Set<String> = []

    private static func locate(_ command: String) -> URL? {
        for folder in folders {
            let path = folder + "/" + command
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        // A tool that a version manager put on the path of the login shell only.
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v -- " + quote(command)]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let path = text.split(separator: "\n").last.map(String.init) ?? ""
        return path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    /// Single quotes make a shell word that holds any text. A quote inside the text closes and reopens the word.
    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The text of the script that starts the agent. The prompt is read from a file, so it never passes through a command line.
    static func script(agent: URL, opening: [String] = [], directory: URL?, promptFile: URL, folder: URL) -> String {
        var lines = ["#!/bin/zsh", "rm -f -- \"$0\""]
        if let directory { lines.append("cd -- \(quote(directory.path)) || exit 1") }
        lines += ["prompt=\"$(cat -- \(quote(promptFile.path)))\"", "rm -f -- \(quote(promptFile.path))", "rmdir -- \(quote(folder.path)) 2>/dev/null",
                  "exec " + ([quote(agent.path)] + opening + ["\"$prompt\""]).joined(separator: " ")]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Opens Terminal with a chat that is there already, such as one of OpenCode.
    @MainActor static func open(_ program: URL, _ arguments: [String], directory: URL) throws {
        guard canStart else { throw Failure.unavailable }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { throw Failure.script }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-open-" + UUID().uuidString + ".command")
        let lines = ["#!/bin/zsh", "rm -f -- \"$0\"", "cd -- \(quote(directory.path)) || exit 1", "exec " + ([program.path] + arguments).map(quote).joined(separator: " ")]
        guard FileManager.default.createFile(atPath: file.path, contents: Data((lines.joined(separator: "\n") + "\n").utf8), attributes: [.posixPermissions: 0o700]) else { throw Failure.script }
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Opens Terminal with the agent in `directory`. The agent asks before it changes anything, as it does when a person starts it.
    @MainActor static func start(_ agent: Agent, prompt: String, directory: URL?) throws {
        guard canStart else { throw Failure.unavailable }
        if let directory { var isFolder: ObjCBool = false; guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isFolder), isFolder.boolValue else { throw Failure.folder } }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-agent-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let promptFile = folder.appendingPathComponent("prompt.txt"), scriptFile = folder.appendingPathComponent("start.command")
        do {
            // A message that starts with a dash would be read as an option of the agent.
            try Data((prompt.hasPrefix("-") ? "\n" + prompt : prompt).utf8).write(to: promptFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: promptFile.path)
            try Data(script(agent: agent.executable, opening: agent.opening, directory: directory, promptFile: promptFile, folder: folder).utf8).write(to: scriptFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptFile.path)
        } catch { try? FileManager.default.removeItem(at: folder); throw Failure.script }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { try? FileManager.default.removeItem(at: folder); throw Failure.script }
        NSWorkspace.shared.open([scriptFile], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { try? FileManager.default.removeItem(at: folder) }
        }
    }
}
