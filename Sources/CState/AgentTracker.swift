import Darwin
import Foundation

struct AgentDefinition: Hashable {
    let id: String
    let name: String
    let executableNames: Set<String>
    let commandMarkers: [String]
    let excludedMarkers: [String]

    func matches(commandLine: String) -> Bool {
        guard let executableName = Self.executableName(in: commandLine) else {
            return false
        }
        return matches(
            executableName: executableName,
            normalizedCommand: commandLine.lowercased()
        )
    }

    func matches(executableName: String, normalizedCommand: String) -> Bool {
        guard !excludedMarkers.contains(where: normalizedCommand.contains) else {
            return false
        }

        if executableNames.contains(executableName) {
            return true
        }

        guard Self.markerLaunchers.contains(executableName.lowercased()) else {
            return false
        }

        return commandMarkers.contains(where: normalizedCommand.contains)
    }

    private static let markerLaunchers: Set<String> = ["agent", "bun", "deno", "node", "python", "python3"]

    static func executableName(in commandLine: String) -> String? {
        if let marker = commandLine.range(
            of: "/Contents/MacOS/",
            options: [.backwards, .caseInsensitive]
        ) {
            let executable = commandLine[marker.upperBound...]
                .prefix(while: { !$0.isWhitespace })
            return executable.isEmpty ? nil : String(executable).lowercased()
        }

        guard let executable = commandLine.split(whereSeparator: \.isWhitespace).first else {
            return nil
        }
        return URL(fileURLWithPath: String(executable))
            .lastPathComponent
            .lowercased()
    }
}

struct DetectedAgent: Equatable {
    let definition: AgentDefinition
    let processCount: Int
}

/// The answer for each command of the last scan. The answer depends only on the command, and most commands
/// still run at the next scan, so a scan tests only the new ones.
private final class AgentMatchCache {
    private let lock = NSLock()
    private var known: [Substring: Int?] = [:]
    func update(_ change: (inout [Substring: Int?]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        change(&known)
    }
}

#if !APP_STORE
/// The processes of this Mac and the agent that each one belongs to. The list comes from the kernel in one call.
/// The command of a process is read when the process is new, so a scan does not start `ps` and read every command again.
final class AgentProcessWatch {
    private struct Known { let start: Int64, name: (UInt64, UInt64); var reads: Int; var match: Int? }
    private let lock = NSLock()
    private var known: [pid_t: Known] = [:]
    private lazy var buffer: [UInt8] = {
        var size: Int32 = 0, length = MemoryLayout<Int32>.size
        let isKnown = sysctlbyname("kern.argmax", &size, &length, nil, 0) == 0
        return [UInt8](repeating: 0, count: isKnown && size > 0 ? Int(size) : 1_048_576)
    }()

    /// The number of processes for each agent. Nil when macOS gives no list.
    func counts(_ total: Int, excluding own: pid_t, match: (String) -> Int?) -> [Int]? {
        lock.lock()
        defer { lock.unlock() }
        guard let list = Self.list() else { return nil }
        var counts = [Int](repeating: 0, count: total), now: [pid_t: Known] = [:]
        now.reserveCapacity(list.count)
        for var process in list {
            let pid = process.kp_proc.p_pid
            guard pid > 0, pid != own else { continue }
            let time = process.kp_proc.p_un.__p_starttime
            let start = Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec)
            let name = withUnsafeBytes(of: &process.kp_proc.p_comm) { ($0.loadUnaligned(as: UInt64.self), $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
            var entry: Known
            // A process can become another program under the same number. Then its name changes. A new one is read twice,
            // because a launcher can still be on its way to the real program.
            if let old = known[pid], old.start == start, old.name == name {
                entry = old
                if old.reads < 2 { entry.reads += 1; entry.match = command(of: pid).flatMap { match("\(pid) \($0)") } }
            } else {
                entry = Known(start: start, name: name, reads: 1, match: command(of: pid).flatMap { match("\(pid) \($0)") })
            }
            now[pid] = entry
            if let match = entry.match { counts[match] += 1 }
        }
        known = now
        return counts
    }

    private static func list() -> [kinfo_proc]? {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        for _ in 0..<3 {
            var length = 0
            guard sysctl(&name, 3, nil, &length, nil, 0) == 0 else { return nil }
            let room = length / MemoryLayout<kinfo_proc>.stride + 32
            var list = [kinfo_proc](repeating: kinfo_proc(), count: room)
            length = room * MemoryLayout<kinfo_proc>.stride
            // More processes can start between the two calls.
            guard sysctl(&name, 3, &list, &length, nil, 0) == 0 else { if errno == ENOMEM { continue }; return nil }
            return Array(list.prefix(length / MemoryLayout<kinfo_proc>.stride))
        }
        return nil
    }

    /// The command with its arguments. macOS gives them only for the processes of this person, so others have only their path.
    private func command(of pid: pid_t) -> String? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], length = buffer.count
        if sysctl(&name, 3, &buffer, &length, nil, 0) == 0, length > 4 {
            let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
            // The path of the program comes first, then zeros, then each argument with a zero after it.
            var at = 4
            while at < length, buffer[at] != 0 { at += 1 }
            while at < length, buffer[at] == 0 { at += 1 }
            var parts: [String] = []
            while at < length, parts.count < count {
                let from = at
                while at < length, buffer[at] != 0 { at += 1 }
                parts.append(String(decoding: buffer[from..<at], as: UTF8.self))
                at += 1
            }
            if !parts.isEmpty { return parts.joined(separator: " ") }
        }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : nil
    }
}
#endif

struct AgentTracker {
    static let supportedAgents: [AgentDefinition] = [
        AgentDefinition(
            id: "codex",
            name: "Codex",
            executableNames: ["codex"],
            commandMarkers: [
                "/@openai/codex/",
                "/.codex/packages/standalone/"
            ],
            excludedMarkers: [
                "/.codex/computer-use/",
                "/frameworks/codex framework.framework/",
                "features.code_mode_host=true app-server",
                "codex-code-mode-host",
                " mcp-server",
                " completion "
            ]
        ),
        AgentDefinition(
            id: "claude-code",
            name: "Claude Code",
            executableNames: ["claude"],
            commandMarkers: [
                "/@anthropic-ai/claude-code/",
                "/.local/share/claude/versions/"
            ],
            excludedMarkers: [
                "/applications/claude.app/",
                " mcp serve"
            ]
        ),
        AgentDefinition(
            id: "hermes-agent",
            name: "Hermes",
            executableNames: ["hermes"],
            commandMarkers: [
                "/.hermes/",
                "/hermes_cli/"
            ],
            excludedMarkers: [
                " completion ",
                ".app/contents/macos/hermes",
                "hermes_cli.main serve"
            ]
        ),
        AgentDefinition(
            id: "opencode",
            name: "OpenCode",
            executableNames: ["opencode"],
            commandMarkers: [
                "/.opencode/bin/opencode",
                "/opencode-ai/"
            ],
            excludedMarkers: [
                ".app/contents/macos/opencode"
            ]
        ),
        AgentDefinition(
            id: "antigravity-cli",
            name: "Antigravity CLI",
            executableNames: ["agy"],
            commandMarkers: [
                "/.gemini/antigravity-cli/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "github-copilot",
            name: "GitHub Copilot",
            executableNames: ["copilot"],
            commandMarkers: [
                "/@github/copilot-cli/",
                "/@github/copilot/cli/"
            ],
            excludedMarkers: [
                " completion "
            ]
        ),
        AgentDefinition(
            id: "aider",
            name: "Aider",
            executableNames: ["aider", "aider-chat"],
            commandMarkers: [
                "/site-packages/aider/",
                "/aider/__main__.py"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "goose",
            name: "Goose",
            executableNames: ["goose"],
            commandMarkers: [
                "/aaif-goose/",
                "/block/goose/"
            ],
            excludedMarkers: [
                ".app/contents/macos/goose"
            ]
        ),
        AgentDefinition(
            id: "cursor-agent",
            name: "Cursor Agent",
            executableNames: ["cursor-agent"],
            commandMarkers: [
                "/cursor-agent/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "grok-cli",
            name: "Grok CLI",
            executableNames: ["grok"],
            commandMarkers: [
                "/grok-cli/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "amp",
            name: "Amp",
            executableNames: ["amp"],
            commandMarkers: [
                "/@sourcegraph/amp/",
                "/amp-cli/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "factory-droid",
            name: "Factory Droid",
            executableNames: ["droid"],
            commandMarkers: [
                "/@factory-ai/droid/",
                "/factory-droid/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "augment-code",
            name: "Augment Code",
            executableNames: ["auggie"],
            commandMarkers: [
                "/@augmentcode/auggie/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "qwen-code",
            name: "Qwen Code",
            executableNames: ["qwen"],
            commandMarkers: [
                "/@qwen-code/qwen-code/",
                "/qwen-code/"
            ],
            excludedMarkers: []
        ),
        AgentDefinition(
            id: "pi-coding-agent",
            name: "Pi",
            executableNames: ["pi"],
            commandMarkers: [
                "/@mariozechner/pi-coding-agent/"
            ],
            excludedMarkers: []
        )
    ]

    let definitions: [AgentDefinition]
    let codexSessionTracker: CodexSessionTracker
    let hermesSessionTracker: HermesSessionTracker
    let claudeSessionTracker: ClaudeSessionTracker
    let codexSessionsDirectory: (() -> URL?)?
    private let matches = AgentMatchCache()
#if !APP_STORE
    private let processes = AgentProcessWatch()
#endif

    init(
        definitions: [AgentDefinition] = AgentTracker.supportedAgents,
        codexSessionTracker: CodexSessionTracker = CodexSessionTracker(),
        hermesSessionTracker: HermesSessionTracker = HermesSessionTracker(),
        claudeSessionTracker: ClaudeSessionTracker = ClaudeSessionTracker(),
        codexSessionsDirectory: (() -> URL?)? = nil
    ) {
        self.definitions = definitions
        self.codexSessionTracker = codexSessionTracker
        self.hermesSessionTracker = hermesSessionTracker
        self.claudeSessionTracker = claudeSessionTracker
        self.codexSessionsDirectory = codexSessionsDirectory
    }

    /// `codexSessionCount` and `claudeWork` are answers that the caller already has. Without them, the scan reads the files itself.
    func scan(codexSessionCount: Int?? = nil, claudeWork: ClaudeSessionTracker.Work?? = nil) -> [DetectedAgent]? {
#if APP_STORE
        // App Sandbox blocks launching `/bin/ps`, but libproc still provides a
        // read-only view of executable paths. This keeps direct agent CLIs
        // such as OpenCode discoverable without asking for broad file access.
        let processAgents = NativeProcessSnapshotProvider().processList()
            .map {
                detect(
                    in: $0,
                    excludingPID: ProcessInfo.processInfo.processIdentifier
                )
            } ?? []

        guard let sessionsDirectory = codexSessionsDirectory?() else {
            return applyingHermesSessionActivity(
                to: applyingClaudeSessionActivity(to: normalizedDesktopCodexFallback(processAgents), work: claudeWork),
                preserveProcessFallback: false
            )
        }

        let codexResolvedAgents = applyingCodexSessionActivity(
            to: processAgents,
            tracker: CodexSessionTracker(sessionsDirectory: sessionsDirectory),
            preserveProcessFallback: true
        )
        return applyingHermesSessionActivity(
            to: applyingClaudeSessionActivity(to: codexResolvedAgents, work: claudeWork),
            preserveProcessFallback: false
        )
#else
        guard let processAgents = runningAgents() else { return nil }
        let codexResolvedAgents = applyingCodexSessionActivity(
            to: processAgents,
            sessionCount: codexSessionCount
        )
        return applyingHermesSessionActivity(to: applyingClaudeSessionActivity(to: codexResolvedAgents, work: claudeWork))
#endif
    }

#if !APP_STORE
    /// The agents by their processes, without the session logs.
    func runningAgents() -> [DetectedAgent]? {
        processes.counts(definitions.count, excluding: ProcessInfo.processInfo.processIdentifier) { firstMatch(for: Substring($0)) }
            .map(agents)
    }
#endif

    func detect(in processList: String, excludingPID: Int32? = nil) -> [DetectedAgent] {
        var counts = [Int](repeating: 0, count: definitions.count)
        var list = processList
        list.makeContiguousUTF8()
        let excluded = excludingPID.map(String.init)

        matches.update { known in
            // Only the commands of this list stay, so the memory follows the running processes.
            var seen: [Substring: Int?] = [:]
            seen.reserveCapacity(known.count)
            for line in list.utf8.split(separator: UInt8(ascii: "\n")) {
                let start = line.drop { $0 == UInt8(ascii: " ") }
                guard let end = start.firstIndex(of: UInt8(ascii: " ")) else { continue }
                let pid = start[..<end], command = Substring(start[end...])
                if let excluded, pid.elementsEqual(excluded.utf8) { continue }
                let match: Int?
                if let old = seen[command] ?? known[command] {
                    match = old
                } else {
                    match = firstMatch(for: Substring(line))
                }
                seen[command] = .some(match)
                if let match { counts[match] += 1 }
            }
            known = seen
        }
        return agents(counts)
    }

    private func agents(_ counts: [Int]) -> [DetectedAgent] {
        zip(definitions, counts).compactMap { definition, count in
            count > 0 ? DetectedAgent(definition: definition, processCount: count) : nil
        }
    }

    /// The place in `definitions` of the agent that this line of the process list belongs to.
    private func firstMatch(for line: Substring) -> Int? {
        guard let process = parse(line: String(line)),
              let executableName = AgentDefinition.executableName(in: process.commandLine) else {
            return nil
        }
        let normalizedCommand = process.commandLine.lowercased()
        return definitions.firstIndex {
            $0.matches(executableName: executableName, normalizedCommand: normalizedCommand)
        }
    }

    func applyingCodexSessionActivity(
        to processAgents: [DetectedAgent],
        tracker: CodexSessionTracker? = nil,
        sessionCount: Int?? = nil,
        preserveProcessFallback: Bool = false
    ) -> [DetectedAgent] {
        // Codex Desktop keeps its task work in the session log while its
        // long-lived `app-server` process is deliberately excluded from the
        // generic process detector. Do not require a separate `codex` CLI
        // process before consulting the session tracker, or Desktop tasks
        // will always appear idle.
        guard let activeSessionCount = sessionCount ?? (tracker ?? codexSessionTracker).scan() else {
            return processAgents
        }

        return definitions.compactMap { definition in
            if definition.id == "codex" {
                if activeSessionCount == 0, preserveProcessFallback {
                    return normalizedDesktopCodexFallback(processAgents).first {
                        $0.definition.id == definition.id
                    }
                }
                guard activeSessionCount > 0 else { return nil }
                return DetectedAgent(
                    definition: definition,
                    processCount: activeSessionCount
                )
            }

            return processAgents.first {
                $0.definition.id == definition.id
            }
        }
    }

    /// The chats that work now, for the agents whose end cState can see. The others do not hold back "all agents finished".
    static func working(_ agents: [DetectedAgent], codex: Set<String>?, claude: ClaudeSessionTracker.Work?) -> [String: Set<String>] {
        var working: [String: Set<String>] = ["codex": codex ?? [], "claude-code": claude?.working ?? []]
        if let hermes = agents.first(where: { $0.definition.id == "hermes-agent" }) { working["hermes-agent"] = Set((0..<hermes.processCount).map { "hermes-\($0)" }) }
        return working
    }

    /// An open Claude chat is not work. Claude Code writes for each chat if it is busy.
    func applyingClaudeSessionActivity(to processAgents: [DetectedAgent], work: ClaudeSessionTracker.Work?? = nil) -> [DetectedAgent] {
        guard let work = work ?? claudeSessionTracker.scan() else { return processAgents }
        return definitions.compactMap { definition in
            guard definition.id == "claude-code" else { return processAgents.first { $0.definition.id == definition.id } }
            return work.working.isEmpty ? nil : DetectedAgent(definition: definition, processCount: work.working.count)
        }
    }

    func applyingHermesSessionActivity(
        to processAgents: [DetectedAgent],
        tracker: HermesSessionTracker? = nil,
        preserveProcessFallback: Bool = true
    ) -> [DetectedAgent] {
        // Hermes records active leases separately from its long-lived gateway.
        // When its runtime file is present, it is the source of truth for
        // whether a Hermes task is actually working. If it is unavailable,
        // preserve ordinary process detection as a safe fallback.
        guard let activeSessionCount = (tracker ?? hermesSessionTracker).scan() else {
            return preserveProcessFallback
                ? processAgents
                : processAgents.filter { $0.definition.id != "hermes-agent" }
        }

        return definitions.compactMap { definition in
            if definition.id == "hermes-agent" {
                guard activeSessionCount > 0 else { return nil }
                return DetectedAgent(
                    definition: definition,
                    processCount: activeSessionCount
                )
            }

            return processAgents.first {
                $0.definition.id == definition.id
            }
        }
    }

    private func normalizedDesktopCodexFallback(
        _ processAgents: [DetectedAgent]
    ) -> [DetectedAgent] {
        processAgents.map { agent in
            guard agent.definition.id == "codex" else { return agent }
            // ChatGPT can own several persistent app-server helpers. Without
            // access to its session folder, represent the desktop app as one
            // active Codex source instead of claiming every helper is a task.
            return DetectedAgent(definition: agent.definition, processCount: 1)
        }
    }

    private func parse(line: String) -> (pid: Int32, commandLine: String)? {
        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        guard let separator = trimmedLine.firstIndex(where: \.isWhitespace) else {
            return nil
        }

        let pidText = trimmedLine[..<separator]
        let commandLine = trimmedLine[separator...]
            .trimmingCharacters(in: .whitespaces)

        guard let pid = Int32(pidText), !commandLine.isEmpty else {
            return nil
        }

        return (pid, commandLine)
    }
}

private struct NativeProcessSnapshotProvider {
    func processList() -> String? {
        var capacity = 1_024

        while capacity <= 65_536 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let byteCount = Int32(MemoryLayout<pid_t>.stride * pids.count)
            let count = proc_listallpids(&pids, byteCount)
            guard count >= 0 else { return nil }

            if count < capacity {
                let lines = pids.prefix(Int(count)).compactMap { pid -> String? in
                    guard pid > 0, let path = executablePath(for: pid) else {
                        return nil
                    }
                    return "\(pid) \(path)"
                }
                return lines.isEmpty ? nil : lines.joined(separator: "\n")
            }
            capacity *= 2
        }

        return nil
    }

    private func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN * 4))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}

/// The agents installed on this Mac, found by their command. A command in the usual folders is found at once.
/// The others are looked up in one login shell, for tools that a version manager put on its path.
/// The App Store build is sandboxed and sees no command, so it shows only agents that run.
enum AgentInstallScan {
    @MainActor private(set) static var cached: Set<String> = []

    @MainActor static func installedIDs() async -> Set<String> {
        let found = await Task.detached(priority: .utility) { scan() }.value
        cached = found
        return found
    }

    private static func scan() -> Set<String> {
        var found = Set<String>()
        var missing: [String: String] = [:]
        for agent in AgentTracker.supportedAgents {
            for command in agent.executableNames {
                if CStateAgentLauncher.folders.contains(where: { FileManager.default.isExecutableFile(atPath: $0 + "/" + command) }) {
                    found.insert(agent.id)
                } else if missing[command] == nil {
                    missing[command] = agent.id
                }
            }
        }
        missing = missing.filter { !found.contains($0.value) }
        guard !missing.isEmpty else { return found }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "whence -p -- " + missing.keys.sorted().map(CStateAgentLauncher.quote).joined(separator: " ")]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return found }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("/") {
            if let id = missing[(String(line) as NSString).lastPathComponent] { found.insert(id) }
        }
        return found
    }
}
