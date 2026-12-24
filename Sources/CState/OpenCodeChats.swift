import Foundation
import SQLite3

/// Reads the chats of OpenCode from its own database. It never writes there: OpenCode itself does that.
/// Titles and messages stay in memory, like the ones of Codex.
final class OpenCodeChats: @unchecked Sendable {
    static let shared = OpenCodeChats()

    /// OpenCode keeps everything in one folder. A person can move it with this variable.
    static let database: URL = {
        let moved = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
        return (moved ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share", isDirectory: true)).appendingPathComponent("opencode/opencode.db")
    }()

    private let lock = NSLock()
    private var stamps: [LocalFileStamp?] = [], last: (at: Date, snapshot: CodexMirrorSnapshot)?
    private var models: (at: Date, list: [AgentModelChoice])?

    // MARK: The list

    /// The newest chats. A chat that another agent started, and one in a temporary folder, is not a chat of the person.
    func snapshot(now: Date = Date()) -> CodexMirrorSnapshot {
        lock.lock(); defer { lock.unlock() }
        let url = Self.database
        guard FileManager.default.fileExists(atPath: url.path) else { return .unavailable }
        let stamps = [url, URL(fileURLWithPath: url.path + "-wal")].map(LocalFileStamp.of)
        // A turn that broke off writes nothing more, so a chat that runs is read again.
        if let last, stamps == self.stamps, !last.snapshot.threads.contains(where: { $0.status == .running }) || now.timeIntervalSince(last.at) < 20 { return last.snapshot }
        guard let database = Reader(url) else { return CodexMirrorSnapshot(isAvailable: false, threads: [], issue: "The chats of OpenCode are unavailable.") }
        let rows = database.rows("""
        SELECT s.id, s.title, s.directory, s.time_created, s.time_updated, s.time_archived, json_extract(s.revert, '$.messageID') FROM session s
        WHERE s.parent_id IS NULL AND s.directory NOT LIKE '/private/tmp/%' AND s.directory NOT LIKE '/tmp/%' AND s.directory NOT LIKE '/private/var/folders/%' AND s.directory NOT LIKE '/var/folders/%'
        ORDER BY s.time_updated DESC LIMIT 120;
        """)
        guard let rows else { return CodexMirrorSnapshot(isAvailable: false, threads: [], issue: "The format of the OpenCode chats changed.") }
        let threads = rows.compactMap { row -> CodexThreadMirror? in
            guard let id = row[0], let folder = row[2] else { return nil }
            let messages = recent(id, before: row[6], database), updated = Self.date(row[4]) ?? .distantPast
            // A chat that holds nothing yet is not worth a card.
            guard !messages.isEmpty else { return nil }
            let end = end(of: id, database), state = Self.status(end, updated: updated, now: now)
            let title = row[1] ?? "", first = messages.first { $0.role == .user }?.text ?? ""
            return CodexThreadMirror(
                id: id, title: title.isEmpty || title.hasPrefix("New session - ") ? (first.isEmpty ? "Untitled chat" : String(first.prefix(80))) : title,
                preview: messages.last { $0.role == .agent }?.text ?? first, cwd: folder, projectName: nil, sectionID: nil, sectionName: nil, sectionPosition: nil,
                isPinned: false, isArchived: row[5] != nil, status: state, latestTurnErrorCode: state == .stopped ? end.error : nil, updatedAt: updated,
                startedAt: end.startedAt ?? Self.date(row[3]), completedAt: state == .running ? nil : end.completedAt ?? updated, messages: messages, source: .openCode)
        }
        let snapshot = CodexMirrorSnapshot(isAvailable: true, threads: threads, issue: nil)
        self.stamps = stamps; last = (now, snapshot)
        return snapshot
    }

    private struct End { var isOpen = false; var error: String?; var startedAt: Date?; var completedAt: Date? }
    /// How the last message of a chat stands. OpenCode writes one message for each step of a turn.
    private func end(of id: String, _ database: Reader) -> End {
        guard let row = database.rows("""
        SELECT json_extract(data, '$.role'), json_extract(data, '$.time.completed'), json_extract(data, '$.finish'), json_extract(data, '$.error.name'), time_created
        FROM message WHERE session_id = ? ORDER BY time_created DESC, id DESC LIMIT 1;
        """, id)?.first else { return End() }
        let completed = Self.date(row[1])
        return End(isOpen: row[0] == "user" || row[3] == nil && (completed == nil || row[2] == "tool-calls"), error: row[3] == "MessageAbortedError" ? nil : row[3], startedAt: Self.date(row[4]), completedAt: completed)
    }
    private static func status(_ end: End, updated: Date, now: Date) -> CodexThreadStatus {
        // OpenCode writes at each step. After ten quiet minutes the program is gone.
        if end.isOpen { return now.timeIntervalSince(updated) < 600 ? .running : .stopped }
        return end.error == nil ? .finished : .stopped
    }
    /// OpenCode still works on a turn of this chat.
    func isBusy(_ id: String) -> Bool {
        guard let database = Reader(Self.database), let updated = Self.date(database.rows("SELECT time_updated FROM session WHERE id = ?;", id)?.first?[0]) else { return false }
        return Self.status(end(of: id, database), updated: updated, now: Date()) == .running
    }

    private func recent(_ id: String, before cut: String?, _ database: Reader) -> [CodexThreadMessage] {
        let rows = database.rows("""
        SELECT m.id, json_extract(m.data, '$.role'), m.time_created,
            (SELECT group_concat(json_extract(p.data, '$.text'), ' ') FROM part p WHERE p.message_id = m.id AND json_extract(p.data, '$.type') = 'text' AND coalesce(json_extract(p.data, '$.synthetic'), 0) = 0)
        FROM message m WHERE m.session_id = ? ORDER BY m.time_created DESC, m.id DESC LIMIT 12;
        """, id) ?? []
        let messages = rows.compactMap { row -> CodexThreadMessage? in
            guard let message = row[0], cut.map({ message < $0 }) ?? true, let role = row[1] else { return nil }
            let text = String((row[3] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(360))
            return text.isEmpty ? nil : CodexThreadMessage(id: message, role: role == "user" ? .user : .agent, text: text, createdAt: Self.date(row[2]) ?? .distantPast)
        }
        return messages.prefix(4).reversed()
    }

    // MARK: One chat

    /// The newest messages with the steps between them, oldest first.
    func chat(_ id: String, limit: Int) -> AgentChatPage? {
        guard let database = Reader(Self.database) else { return nil }
        // One answer can hold many steps, and each step is a message of its own.
        let most = limit * 8
        guard let session = database.rows("SELECT json_extract(revert, '$.messageID') FROM session WHERE id = ?;", id)?.first,
              let rows = database.rows("SELECT id, json_extract(data, '$.role'), time_created FROM message WHERE session_id = ? ORDER BY time_created DESC, id DESC LIMIT \(most + 1);", id) else { return nil }
        // A person can go back inside OpenCode too. What comes after that point is hidden there, and goes with the next message.
        let shown = rows.prefix(most).filter { row in session[0].map { cut in (row[0] ?? "") < cut } ?? true }.reversed()
        // The output of a tool can be very large, so it stays in the database.
        let parts = database.rows("""
        SELECT p.message_id, p.id, json_extract(p.data, '$.type'), CASE json_extract(p.data, '$.type')
            WHEN 'tool' THEN json_object('tool', json_extract(p.data, '$.tool'), 'status', json_extract(p.data, '$.state.status'), 'input', json(coalesce(json_extract(p.data, '$.state.input'), '{}')))
            WHEN 'file' THEN json_object('mime', json_extract(p.data, '$.mime'))
            ELSE json_object('text', json_extract(p.data, '$.text')) END, p.time_created
        FROM part p WHERE p.session_id = ? AND json_extract(p.data, '$.type') IN ('text', 'tool', 'file') AND coalesce(json_extract(p.data, '$.synthetic'), 0) = 0
        ORDER BY p.message_id, p.id;
        """, id) ?? []
        let byMessage = Dictionary(grouping: parts) { $0[0] ?? "" }
        var entries: [AgentChatEntry] = []
        for row in shown {
            guard let message = row[0] else { continue }
            let at = Self.date(row[2]) ?? .distantPast, found = byMessage[message] ?? []
            func object(_ part: [String?]) -> [String: Any] { (part[3]?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
            if row[1] == "user" {
                let text = AgentChatText.person(found.filter { $0[2] == "text" }.compactMap { object($0)["text"] as? String }.joined(separator: "\n\n"))
                let images = found.filter { $0[2] == "file" && (object($0)["mime"] as? String ?? "").hasPrefix("image/") }.count
                // The id of the message, because a person can go back to it.
                if !text.isEmpty || images > 0 { entries.append(.message(CodexThreadMessage(id: message, role: .user, text: text, createdAt: at), images: images)) }
                continue
            }
            for part in found {
                guard let id = part[1] else { continue }
                let data = object(part), when = Self.date(part[4]) ?? at
                if part[2] == "text", let text = (data["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    entries.append(.message(CodexThreadMessage(id: id, role: .agent, text: text, createdAt: when)))
                } else if part[2] == "tool", var step = Self.step(id, data, at: when) {
                    step.failed = data["status"] as? String == "error"
                    entries.append(.step(step))
                }
            }
        }
        let page = AgentChatPage(newest: limit, of: entries)
        return AgentChatPage(entries: page.entries, hasEarlier: page.hasEarlier || rows.count > most)
    }

    /// The tools of OpenCode do the same as the ones of Claude Code, under other names.
    private static func step(_ id: String, _ data: [String: Any], at: Date) -> AgentChatStep? {
        guard let tool = data["tool"] as? String, !tool.hasPrefix("todo") else { return nil }
        let names = ["bash": "Bash", "read": "Read", "edit": "Edit", "write": "Write", "grep": "Grep", "glob": "Glob", "list": "Glob", "webfetch": "WebFetch", "websearch": "WebSearch", "task": "Task", "skill": "Skill"]
        let keys = ["filePath": "file_path", "oldString": "old_string", "newString": "new_string", "name": "skill"]
        var input: [String: Any] = [:]
        for (key, value) in data["input"] as? [String: Any] ?? [:] { input[keys[key] ?? key] = value }
        if tool == "question", let first = (input["questions"] as? [[String: Any]])?.first, let text = first["question"] as? String { return AgentChatStep(id: id, kind: .question, title: text, createdAt: at) }
        return ClaudeTranscript.step(id, name: names[tool] ?? tool, input: input, at: at)
    }

    // MARK: The next turn

    /// The model that the chat used last.
    func settings(_ id: String) -> AgentTurnSettings {
        guard let database = Reader(Self.database) else { return AgentTurnSettings() }
        let row = database.rows("SELECT json_extract(model, '$.providerID'), json_extract(model, '$.id'), json_extract(model, '$.variant') FROM session WHERE id = ?;", id)?.first
            ?? database.rows("SELECT json_extract(data, '$.providerID'), json_extract(data, '$.modelID'), NULL FROM message WHERE session_id = ? AND json_extract(data, '$.role') = 'assistant' ORDER BY time_created DESC LIMIT 1;", id)?.first
        guard let row, let provider = row[0], let model = row[1] else { return AgentTurnSettings() }
        return AgentTurnSettings(model: provider + "/" + model, effort: row[2].flatMap { $0 == "default" ? nil : $0 })
    }
    /// The models that work on this Mac. OpenCode has no file with them, so it is asked, at most every ten minutes.
    func modelChoices() -> [AgentModelChoice] {
        lock.lock(); let known = models; lock.unlock()
        if let known, Date().timeIntervalSince(known.at) < 600 { return known.list }
        guard let program = CStateAgentLauncher.executable("opencode"),
              let helper = try? AgentHelper(program, ["models"], folder: FileManager.default.temporaryDirectory) else { return known?.list ?? [] }
        let list = helper.all(within: 15).filter(Self.isModel).map { AgentModelChoice(id: $0, name: Self.modelName($0), efforts: []) }
        lock.lock(); models = (Date(), list); lock.unlock()
        return list
    }
    /// A provider, a slash and a model, such as "opencode/big-pickle". A model can hold more slashes.
    static func isModel(_ id: String) -> Bool {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return parts.count > 1 && parts.allSatisfy { AgentTurnSettings.isSafe($0) || $0.hasPrefix("@") && AgentTurnSettings.isSafe(String($0.dropFirst())) }
    }
    static func modelName(_ id: String) -> String {
        let parts = id.split(separator: "/")
        return parts.count > 1 ? parts.dropFirst().joined(separator: "/") + (parts[0] == "opencode" ? "" : " (\(parts[0]))") : id
    }
    static func isSession(_ id: String) -> Bool { id.hasPrefix("ses_") && AgentTurnSettings.isSafe(id) }

    private static func date(_ text: String?) -> Date? { text.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1_000) } }

    /// One read-only connection. It closes with the object.
    private final class Reader {
        private let database: OpaquePointer
        init?(_ url: URL) {
            func open(_ name: String, _ flags: Int32) -> OpaquePointer? {
                var database: OpaquePointer?
                guard sqlite3_open_v2(name, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | flags, nil) == SQLITE_OK, let database else { sqlite3_close(database); return nil }
                sqlite3_busy_timeout(database, 700)
                if sqlite3_exec(database, "SELECT 1 FROM sqlite_master LIMIT 1;", nil, nil, nil) == SQLITE_OK { return database }
                sqlite3_close(database)
                return nil
            }
            // With no `-wal` file nobody writes, and a read-only connection cannot make one. The database file then holds everything.
            if let found = open(url.path, 0) { database = found }
            else if !FileManager.default.fileExists(atPath: url.path + "-wal"), let found = open(url.absoluteString + "?immutable=1", SQLITE_OPEN_URI) { database = found }
            else { return nil }
        }
        deinit { sqlite3_close(database) }
        /// Nil when the question does not fit the database.
        func rows(_ sql: String, _ value: String? = nil) -> [[String?]]? {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
            defer { sqlite3_finalize(statement) }
            if let value { sqlite3_bind_text(statement, 1, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            var rows: [[String?]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                rows.append((0..<sqlite3_column_count(statement)).map { index in sqlite3_column_text(statement, index).map { String(cString: $0) } })
            }
            return rows
        }
    }
}
