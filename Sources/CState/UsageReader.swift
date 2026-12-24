import Darwin
import Foundation

// Counts the tokens in the logs that Claude Code and Codex keep on this Mac. The logs stay as they are.

/// The `.claude` folder of the person. The App Store build reads it only after the person picks it once.
final class ClaudeCodeFolder {
    static let shared = ClaudeCodeFolder()
    private static let key = "claudeCodeDirectoryBookmarkV1"
    private let lock = NSLock()
    private var granted: URL?, restored = false

    static var standard: URL { ClaudeTranscriptFiles.home.appendingPathComponent(".claude", isDirectory: true) }
    var root: URL? {
        guard ClaudeAppDirectoryAccess.isSandboxed else { return Self.standard }
        lock.lock(); defer { lock.unlock() }
        if !restored {
            restored = true
            var stale = false
            if let bookmark = UserDefaults.standard.data(forKey: Self.key),
               let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale), url.startAccessingSecurityScopedResource() {
                granted = url
                if stale { Self.keep(url) }
            }
        }
        return granted
    }
    var needsAccess: Bool { ClaudeAppDirectoryAccess.isSandboxed && root == nil }

    private static func keep(_ url: URL) {
        if let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil) { UserDefaults.standard.set(data, forKey: key) }
    }
    func allow(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("projects").path) else { return false }
        Self.keep(url)
        lock.lock(); defer { lock.unlock() }
        granted?.stopAccessingSecurityScopedResource()
        granted = url.startAccessingSecurityScopedResource() ? url : nil
        restored = true
        return granted != nil
    }
}

/// Turns the lines of one log into a batch. It keeps what later lines need between two visits.
protocol UsageLogParser {
    static var agent: String { get }
    init(state: Data, url: URL)
    var state: Data { get }
    /// Lines with usage, and the ones without the fields that cState needs.
    var lines: Int { get }
    var unread: Int { get }
    mutating func read(_ line: UnsafeRawBufferPointer, into batch: inout UsageBatch)
}

extension UnsafeRawBufferPointer {
    /// True when the bytes have this text, at most `limit` bytes from the start.
    func has(_ text: StaticString, within limit: Int = .max) -> Bool {
        guard let base = baseAddress else { return false }
        return memmem(base, Swift.min(count, limit), text.utf8Start, text.utf8CodeUnitCount) != nil
    }
    func object() -> [String: Any]? {
        guard let base = baseAddress else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: count, deallocator: .none)) as? [String: Any]
    }
}

enum UsageLogs {
    private static let fraction: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain = ISO8601DateFormatter()
    static func date(_ value: Any?) -> Date? { (value as? String).flatMap { fraction.date(from: $0) ?? plain.date(from: $0) } }

    /// The folder of the project. A worktree belongs to the project it came from.
    static func project(_ path: String) -> String {
        if let range = path.range(of: "/.claude/worktrees/") { return String(path[..<range.lowerBound]) }
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
    static func int(_ value: Any?) -> Int { max(0, (value as? NSNumber)?.intValue ?? 0) }
}

/// `~/.claude/projects/<folder>/<chat>.jsonl`, and `<chat>/subagents/*.jsonl` for the helpers of the chat.
struct ClaudeUsageParser: UsageLogParser {
    static let agent = "claude-code"
    private struct State: Codable { var answer = "", skills: Set<String> = [] }
    private var kept: State
    private(set) var lines = 0, unread = 0
    private let fileChat: String

    init(state: Data, url: URL) {
        kept = (try? JSONDecoder().decode(State.self, from: state)) ?? State()
        let parent = url.deletingLastPathComponent()
        fileChat = parent.lastPathComponent == "subagents" ? parent.deletingLastPathComponent().lastPathComponent : url.deletingPathExtension().lastPathComponent
    }
    var state: Data { (try? JSONEncoder().encode(kept)) ?? Data() }

    mutating func read(_ line: UnsafeRawBufferPointer, into batch: inout UsageBatch) {
        // A question or the result of a tool can have many megabytes. It says so at the start.
        guard !line.has("\"message\":{\"role\":\"user\"", within: 1_200), line.has("\"type\":\"assistant\""), line.has("\"usage\":{") else { return }
        guard let object = line.object(), object["type"] as? String == "assistant" else { return }
        guard let message = object["message"] as? [String: Any], let usage = message["usage"] as? [String: Any], let model = message["model"] as? String, let at = UsageLogs.date(object["timestamp"]) else {
            lines += 1; unread += 1; return
        }
        guard model != "<synthetic>" else { return }
        let chat = object["sessionId"] as? String ?? fileChat
        // Every part of an answer is a line of its own, and a call of a skill is one of the parts.
        for part in message["content"] as? [[String: Any]] ?? [] where part["type"] as? String == "tool_use" && part["name"] as? String == "Skill" {
            guard let skill = (part["input"] as? [String: Any])?["skill"] as? String, let id = part["id"] as? String else { continue }
            batch.skills.append((SkillUse(at: at, agent: Self.agent, chat: chat, skill: skill, called: true), UsageStore.hash("skill|" + id)))
        }
        // Each line of an answer has the usage of the whole answer.
        let key = (message["id"] as? String ?? "") + "|" + (object["requestId"] as? String ?? "")
        guard key != kept.answer || key == "|" else { return }
        kept.answer = key
        lines += 1
        guard usage["output_tokens"] is NSNumber, key != "|" else { unread += 1; return }

        let created = UsageLogs.int(usage["cache_creation_input_tokens"]), split = usage["cache_creation"] as? [String: Any]
        let long = min(created, UsageLogs.int(split?["ephemeral_1h_input_tokens"]))
        let tokens = UsageTokens(requests: 1, input: UsageLogs.int(usage["input_tokens"]), cached: UsageLogs.int(usage["cache_read_input_tokens"]), write: created - long, writeLong: long,
                                 output: UsageLogs.int(usage["output_tokens"]), reasoning: UsageLogs.int((usage["output_tokens_details"] as? [String: Any])?["thinking_tokens"]))
        let skill = object["attributionSkill"] as? String ?? "", isHelper = object["isSidechain"] as? Bool ?? false
        let row = UsageRow(agent: Self.agent, chat: chat, model: ModelPrices.base(model), tier: ModelPrices.tier(model, prompt: tokens.prompt, fast: usage["speed"] as? String == "fast"),
                           effort: object["effort"] as? String ?? "", skill: skill, mcp: object["attributionMcpServer"] as? String ?? "",
                           subagent: isHelper ? object["attributionAgent"] as? String ?? "agent" : "", tokens: tokens)
        batch.answers.append(.init(at: at, row: row, key: UsageStore.hash(key)))
        // A skill that the person starts with a slash has no call.
        if !skill.isEmpty, kept.skills.insert(skill).inserted {
            batch.skills.append((SkillUse(at: at, agent: Self.agent, chat: chat, skill: skill, called: false), UsageStore.hash("named|\(chat)|\(skill)")))
        }
        note(chat, folder: isHelper ? "" : object["cwd"] as? String ?? "", at: at, into: &batch)
    }

    private func note(_ chat: String, folder: String, at: Date, into batch: inout UsageBatch) {
        var known = batch.chats[chat] ?? UsageChat(id: chat, agent: Self.agent, project: UsageLogs.project(folder), parent: nil, started: at, last: at)
        if known.project.isEmpty { known.project = UsageLogs.project(folder) }
        known.started = min(known.started, at); known.last = max(known.last, at)
        batch.chats[chat] = known
    }
}

/// `~/.codex/sessions/<date>/rollout-*.jsonl`.
struct CodexUsageParser: UsageLogParser {
    static let agent = "codex"
    private struct State: Codable {
        var chat = "", project = "", parent: String?, account = "", model = "", effort = "", fast = false, turn = ""
        /// The skill whose file this turn opened. The rest of the turn counts for it.
        var skill = "", skills: Set<String> = []
        var limits: [String: [Double]] = [:], balance = -1.0
    }
    private var kept: State
    private(set) var lines = 0, unread = 0
    private let fileChat: String

    init(state: Data, url: URL) {
        kept = (try? JSONDecoder().decode(State.self, from: state)) ?? State()
        fileChat = CodexSessionTracker.sessionID(url)
    }
    var state: Data { (try? JSONEncoder().encode(kept)) ?? Data() }

    mutating func read(_ line: UnsafeRawBufferPointer, into batch: inout UsageBatch) {
        // The kind of a line is at its start.
        if line.has("\"type\":\"token_usage_record\"", within: 200) { answer(line, into: &batch); return }
        if line.has("\"type\":\"token_count\"", within: 200) { limits(line, into: &batch); return }
        if line.has("\"type\":\"turn_context\"", within: 200) {
            guard let p = payload(line) else { return }
            kept.model = p["model"] as? String ?? kept.model
            kept.effort = p["effort"] as? String ?? ""
        } else if line.has("\"type\":\"task_started\"", within: 200) {
            kept.turn = payload(line)?["turn_id"] as? String ?? UUID().uuidString
            kept.skill = ""; kept.skills = []
        } else if line.has("\"type\":\"thread_settings_applied\"", within: 200) {
            guard let settings = payload(line)?["thread_settings"] as? [String: Any] else { return }
            // Codex names its quick tier "priority" or "fast".
            kept.fast = ["priority", "fast"].contains(settings["service_tier"] as? String ?? "")
            if kept.model.isEmpty { kept.model = settings["model"] as? String ?? "" }
        } else if line.has("\"type\":\"session_meta\"", within: 200) {
            // A chat that continues another one copies the first line of that chat too.
            guard kept.chat.isEmpty, let p = payload(line) else { return }
            kept.chat = p["id"] as? String ?? fileChat
            kept.parent = p["parent_thread_id"] as? String
            kept.project = Self.project(p["cwd"] as? String ?? "")
            kept.account = Self.account(p["creator_account_id"] as? String)
        } else if line.has("_call\"", within: 200), line.has("SKILL.md") {
            guard let p = payload(line), let text = (p["arguments"] ?? p["input"]) as? String, let at = UsageLogs.date(line.object()?["timestamp"]) else { return }
            for skill in Self.skills(in: text) {
                kept.skill = skill
                guard kept.skills.insert(skill).inserted else { continue }
                let chat = kept.chat.isEmpty ? fileChat : kept.chat
                batch.skills.append((SkillUse(at: at, agent: Self.agent, chat: chat, skill: skill, called: true), UsageStore.hash("codex-skill|\(chat)|\(kept.turn)|\(skill)")))
            }
        }
    }

    private func payload(_ line: UnsafeRawBufferPointer) -> [String: Any]? { line.object()?["payload"] as? [String: Any] }

    private mutating func answer(_ line: UnsafeRawBufferPointer, into batch: inout UsageBatch) {
        lines += 1
        guard let object = line.object(), let p = object["payload"] as? [String: Any], let usage = p["usage"] as? [String: Any], let at = UsageLogs.date(object["timestamp"]),
              usage["input_tokens"] is NSNumber, usage["output_tokens"] is NSNumber, let id = p["response_id"] as? String else { unread += 1; return }
        let model = p["model"] as? String ?? kept.model
        let all = UsageLogs.int(usage["input_tokens"]), cached = min(all, UsageLogs.int(usage["cached_input_tokens"])), write = min(all - cached, UsageLogs.int(usage["cache_write_input_tokens"]))
        let tokens = UsageTokens(requests: 1, input: all - cached - write, cached: cached, write: write, writeLong: 0, output: UsageLogs.int(usage["output_tokens"]), reasoning: UsageLogs.int(usage["reasoning_output_tokens"]))
        let chat = p["thread_id"] as? String ?? (kept.chat.isEmpty ? fileChat : kept.chat)
        let row = UsageRow(agent: Self.agent, chat: chat, model: ModelPrices.base(model), tier: ModelPrices.tier(model, prompt: tokens.prompt, fast: kept.fast), effort: kept.effort,
                           skill: kept.skill, mcp: "", subagent: kept.parent == nil ? "" : "agent", tokens: tokens)
        batch.answers.append(.init(at: at, row: row, key: UsageStore.hash(id)))
        var known = batch.chats[chat] ?? UsageChat(id: chat, agent: Self.agent, project: chat == kept.chat ? kept.project : "", parent: chat == kept.chat ? kept.parent : nil, started: at, last: at)
        known.started = min(known.started, at); known.last = max(known.last, at)
        batch.chats[chat] = known
    }

    private mutating func limits(_ line: UnsafeRawBufferPointer, into batch: inout UsageBatch) {
        guard line.has("\"rate_limits\":{"), let object = line.object(), let limits = (object["payload"] as? [String: Any])?["rate_limits"] as? [String: Any], let at = UsageLogs.date(object["timestamp"]) else { return }
        let id = limits["limit_id"] as? String ?? "codex", name = limits["limit_name"] as? String ?? "", plan = limits["plan_type"] as? String ?? ""
        for part in ["primary", "secondary"] {
            guard let window = limits[part] as? [String: Any], let used = (window["used_percent"] as? NSNumber)?.doubleValue else { continue }
            let minutes = UsageLogs.int(window["window_minutes"]), resets = (window["resets_at"] as? NSNumber)?.doubleValue
            let now = [used, Double(minutes), ((resets ?? 0) / 120).rounded()], key = id + "." + part
            guard kept.limits[key] != now else { continue }
            kept.limits[key] = now
            batch.quotas.append(QuotaSample(at: at, agent: Self.agent, account: kept.account, limit: Self.limit(id, minutes: minutes), scope: name, minutes: minutes, used: used, resets: resets.map(Date.init(timeIntervalSince1970:)), plan: plan))
        }
        if let text = (limits["credits"] as? [String: Any])?["balance"], let balance = Double("\(text)"), balance != kept.balance {
            kept.balance = balance
            batch.credits.append(CreditSample(at: at, agent: Self.agent, balance: balance))
        }
    }

    /// The length is in the name, because Codex moves a window between its two places.
    static func limit(_ id: String, minutes: Int) -> String { "\(id).\(minutes)" }
    /// Tells two accounts apart without keeping the id.
    static func account(_ id: String?) -> String { id.map { String(UInt64(bitPattern: UsageStore.hash("account|" + $0)), radix: 16) } ?? "" }
    /// Codex keeps its worktrees in `~/.codex/worktrees/<id>/<project>`. The project itself is not named, so the name of the folder has to do.
    static func project(_ path: String) -> String {
        guard let range = path.range(of: "/.codex/worktrees/") else { return UsageLogs.project(path) }
        let parts = path[range.upperBound...].split(separator: "/")
        return parts.count > 1 ? "worktree:" + parts[1] : UsageLogs.project(path)
    }
    /// The names of the skills whose file a command opens.
    static func skills(in text: String) -> [String] {
        var names: [String] = [], rest = text[...]
        while let end = rest.range(of: "/SKILL.md") {
            let name = rest[..<end.lowerBound].reversed().prefix { $0.isLetter || $0.isNumber || "-_.".contains($0) }
            let before = rest[..<end.lowerBound].dropLast(name.count)
            if !name.isEmpty, before.suffix(120).contains("skills/"), !names.contains(String(name.reversed())) { names.append(String(name.reversed())) }
            rest = rest[end.upperBound...]
        }
        return names
    }
}

/// Reads what is new in the logs, and nothing twice.
final class UsageReader {
    struct Report: Equatable { var files = 0, bytes: Int64 = 0, answers = 0, isComplete = true }

    let store: UsageStore
    private let claude: () -> URL?, codex: () -> URL?
    /// The reading stops between two files when it says true.
    private let pause: () -> Bool
    private static let chunk = 4 << 20

    init(store: UsageStore, claude: @escaping () -> URL?, codex: @escaping () -> URL?, pause: @escaping () -> Bool = { false }) {
        self.store = store; self.claude = claude; self.codex = codex; self.pause = pause
    }

    private struct Log { let url: URL, path: String, isClaude: Bool, inode: Int64, size: Int64, modified: Int }

    /// `progress` gets the share of the bytes that is done, while there is a lot to read.
    func run(progress: ((Double) -> Void)? = nil) throws -> Report {
        let known = try store.files()
        var waiting = (logs(claude()?.appendingPathComponent("projects"), isClaude: true) + logs(codex()?.appendingPathComponent("sessions"), isClaude: false) + logs(codex()?.appendingPathComponent("archived_sessions"), isClaude: false))
            .filter { log in known[UsageStore.hash(log.path)].map { $0.size != log.size || $0.inode != log.inode } ?? true }
        // The newest first, so today is right after a moment.
        waiting.sort { $0.modified > $1.modified }
        let total = max(1, waiting.reduce(0) { $0 + $1.size })
        var report = Report(), done: Int64 = 0
        for log in waiting {
            if pause() { report.isComplete = false; break }
            try autoreleasepool {
                let answers = try log.isClaude ? read(log, ClaudeUsageParser.self, &report) : read(log, CodexUsageParser.self, &report)
                report.answers += answers
            }
            report.files += 1; done += log.size
            progress?(Double(done) / Double(total))
        }
        return report
    }

    private func logs(_ folder: URL?, isClaude: Bool) -> [Log] {
        guard let folder else { return [] }
        var found: [Log] = []
        // `fts` is several times quicker than FileManager here, and this runs every minute while agents work.
        guard let path = strdup(folder.path) else { return [] }
        defer { free(path) }
        var paths: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return [] }
        defer { fts_close(tree) }
        while let entry = fts_read(tree) {
            guard entry.pointee.fts_info == UInt16(FTS_F), let info = entry.pointee.fts_statp?.pointee else { continue }
            let path = String(cString: entry.pointee.fts_path)
            guard path.hasSuffix(".jsonl") else { continue }
            found.append(Log(url: URL(fileURLWithPath: path), path: path, isClaude: isClaude, inode: Int64(bitPattern: UInt64(info.st_ino)), size: Int64(info.st_size), modified: info.st_mtimespec.tv_sec))
        }
        return found
    }

    private func read<P: UsageLogParser>(_ log: Log, _ type: P.Type, _ report: inout Report) throws -> Int {
        let file = open(log.path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { return 0 }
        defer { close(file) }
        var place = try store.file(log.path) ?? UsageFile()
        // A file that is new under the same name, or got shorter, starts again. `seen` keeps its old answers from counting twice.
        if place.inode != log.inode || log.size < place.offset { place = UsageFile() }
        var parser = P(state: place.state, url: log.url), batch = UsageBatch(), added = 0
        let before = (place.lines, place.unread)
        var capacity = Self.chunk, buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16), held = 0
        defer { buffer.deallocate() }
        var position = place.offset
        func save() throws {
            place.inode = log.inode; place.offset = position; place.state = parser.state
            place.lines = before.0 + parser.lines; place.unread = before.1 + parser.unread
            added += try store.add(batch, path: log.path, agent: P.agent, file: place)
            batch = UsageBatch()
        }
        while true {
            if held == capacity {
                // One line is longer than the buffer.
                let larger = UnsafeMutableRawPointer.allocate(byteCount: capacity * 2, alignment: 16)
                larger.copyMemory(from: buffer, byteCount: held)
                buffer.deallocate(); buffer = larger; capacity *= 2
            }
            let count = pread(file, buffer + held, capacity - held, off_t(position) + off_t(held))
            guard count > 0 else { break }
            report.bytes += Int64(count)
            held += count
            var start = 0
            autoreleasepool {
                while start < held, let end = memchr(buffer + start, 0x0A, held - start) {
                    let next = UnsafeRawPointer(end) - UnsafeRawPointer(buffer)
                    if next > start { parser.read(UnsafeRawBufferPointer(start: buffer + start, count: next - start), into: &batch) }
                    start = next + 1
                }
            }
            if start > 0 { memmove(buffer, buffer + start, held - start); held -= start; position += Int64(start) }
            if batch.answers.count > 2_000 { try save() }
        }
        // A line without an end is still being written. The next visit starts there.
        place.size = log.size
        try save()
        return added
    }
}
