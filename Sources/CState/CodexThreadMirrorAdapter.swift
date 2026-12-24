import Foundation
import SQLite3

/// Mirrors the Codex desktop catalog from its own local databases. This is a
/// read-only presentation adapter: titles, previews, sections and a few local
/// message excerpts stay in memory. Nothing here is written to Operator.sqlite.
/// CompanionOperatorProjection sends bounded excerpts only after the user
/// enables private sharing and opens a chat on the companion.
/// Kept by the coordinator between two refreshes. Only its queue uses it.
final class CodexMirrorCache {
    struct Messages {
        let end: Int64
        let completedAt: Date?
        let messages: [CodexThreadMessage]
    }
    fileprivate var stamps: [LocalFileStamp?] = []
    fileprivate var last: CodexMirrorSnapshot?
    fileprivate var messages: [String: Messages] = [:]
}

struct CodexThreadMirrorAdapter {
    let stateDatabaseURL: URL
    let historyDatabaseURL: URL
    let maximumThreads: Int
    /// What the last refresh read. The history can hold many gigabytes, and most chats do not change between two refreshes.
    var cache: CodexMirrorCache?

    init(
        stateDatabaseURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/state_5.sqlite"),
        historyDatabaseURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/thread_history_1.sqlite"),
        maximumThreads: Int = 180
    ) {
        self.stateDatabaseURL = stateDatabaseURL
        self.historyDatabaseURL = historyDatabaseURL
        self.maximumThreads = max(1, maximumThreads)
    }

    func snapshot() -> CodexMirrorSnapshot {
        guard FileManager.default.fileExists(atPath: stateDatabaseURL.path) else {
            return .unavailable
        }
        // Every write changes the database or its `-wal` file.
        let stamps = [stateDatabaseURL, historyDatabaseURL].flatMap { [$0, URL(fileURLWithPath: $0.path + "-wal")] }.map(LocalFileStamp.of)
        if let cache, let last = cache.last, cache.stamps == stamps { return last }
        guard let state = openReadOnly(stateDatabaseURL) else {
            return CodexMirrorSnapshot(isAvailable: false, threads: [], issue: "Codex catalog is unavailable.")
        }
        defer { sqlite3_close(state) }
        let history = openReadOnly(historyDatabaseURL)
        defer { if let history { sqlite3_close(history) } }

        let sql = """
        SELECT t.id, COALESCE(NULLIF(TRIM(t.name), ''), t.title), t.preview, t.first_user_message, t.cwd,
               t.archived, t.is_pinned, t.thread_section_id, s.name,
               t.section_position, p.name, t.recency_at_ms, t.rollout_path
        FROM threads t
        LEFT JOIN thread_sections s ON s.id = t.thread_section_id
        LEFT JOIN projects p ON p.id = t.project_id
        WHERE t.preview <> ''
        ORDER BY t.archived ASC, t.is_pinned DESC, t.recency_at_ms DESC
        LIMIT ?;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(state, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            return CodexMirrorSnapshot(isAvailable: false, threads: [], issue: "Codex catalog format changed.")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(maximumThreads))

        // One statement for all chats, so SQLite does not read the question again for each one.
        let turns = history.flatMap { prepare(Self.turnQuestion, $0) }, items = history.flatMap { prepare(Self.messageQuestion, $0) }
        let ends = history.flatMap { prepare("SELECT MAX(rollout_ordinal) FROM thread_items WHERE thread_id = ? AND rollout_ordinal < ?;", $0) }
        defer { for statement in [turns, items, ends] { sqlite3_finalize(statement) } }

        var threads: [CodexThreadMirror] = []
        var kept: [String: CodexMirrorCache.Messages] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = text(statement, 0)
            guard !id.isEmpty else { continue }
            let pieces = pieces(of: id, path: text(statement, 12), history: history)
            let latestTurn = turns.flatMap { statement in pieces.lazy.compactMap { self.latestTurn(for: $0, statement: statement) }.first }
            let completedAt = latestTurn?.completedAt
            let threadStatus = status(latestTurn?.status, completedAt: completedAt)
            // The messages stay the same while the chat has no new item and no turn runs.
            let end = ends.flatMap { statement in pieces.lazy.compactMap { self.lastItem(of: $0, statement: statement) }.first }
            let messages: [CodexThreadMessage]
            if threadStatus != .running, let end, let old = cache?.messages[id], old.end == end, old.completedAt == completedAt {
                messages = old.messages
            } else {
                messages = items.map { statement in autoreleasepool { recentMessages(for: pieces, statement: statement) } } ?? []
            }
            if threadStatus != .running, let end { kept[id] = CodexMirrorCache.Messages(end: end, completedAt: completedAt, messages: messages) }
            let recentActivity: CompanionWorkActivity? = threadStatus == .running
                ? history.flatMap { self.recentActivity(for: pieces[0].id, database: $0) }
                : nil
            threads.append(CodexThreadMirror(
                id: id,
                title: nonEmpty(text(statement, 1), fallback: nonEmpty(text(statement, 3), fallback: "Untitled chat")),
                preview: nonEmpty(text(statement, 2), fallback: text(statement, 3)),
                cwd: text(statement, 4),
                projectName: optionalText(statement, 10),
                sectionID: optionalText(statement, 7),
                sectionName: optionalText(statement, 8),
                sectionPosition: optionalInt(statement, 9),
                isPinned: sqlite3_column_int(statement, 6) != 0,
                isArchived: sqlite3_column_int(statement, 5) != 0,
                status: threadStatus,
                latestTurnErrorCode: latestTurn.flatMap(errorCode),
                updatedAt: date(statement, 11) ?? Date.distantPast,
                startedAt: latestTurn?.startedAt,
                completedAt: completedAt,
                messages: messages,
                recentActivity: recentActivity
            ))
        }
        let snapshot = CodexMirrorSnapshot(isAvailable: true, threads: threads, issue: nil)
        cache?.messages = kept
        // Without the history, the next refresh tries again.
        cache?.stamps = stamps
        cache?.last = history == nil ? nil : snapshot
        return snapshot
    }

    private static let messageQuestion = """
        SELECT item_id, item_type, item_json, created_at_ms
        FROM thread_items
        WHERE thread_id = ? AND rollout_ordinal < ? AND item_type IN ('userMessage', 'agentMessage')
        ORDER BY rollout_ordinal DESC LIMIT 4;
        """
    private static let turnQuestion = """
        SELECT status, error_json, started_at, completed_at
        FROM thread_turns
        WHERE thread_id = ? AND rollout_ordinal < ?
        ORDER BY rollout_ordinal DESC LIMIT 1;
        """

    private func prepare(_ sql: String, _ database: OpaquePointer) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        return statement
    }

    /// The place of the newest item of a chat. The index holds it, so SQLite reads no item for it.
    private func lastItem(of piece: Piece, statement: OpaquePointer) -> Int64? {
        sqlite3_reset(statement)
        bind(statement, 1, piece.id); sqlite3_bind_int64(statement, 2, piece.end)
        guard sqlite3_step(statement) == SQLITE_ROW, sqlite3_column_type(statement, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(statement, 0)
    }

    private func recentMessages(for pieces: [Piece], statement: OpaquePointer) -> [CodexThreadMessage] {
        var messages: [CodexThreadMessage] = []
        for piece in pieces where messages.count < 4 {
            sqlite3_reset(statement)
            bind(statement, 1, piece.id); sqlite3_bind_int64(statement, 2, piece.end)
            while messages.count < 4, sqlite3_step(statement) == SQLITE_ROW {
                let kind = text(statement, 1)
                let role: CodexThreadMessage.Role
                switch kind {
                case "userMessage": role = .user
                case "agentMessage": role = .agent
                default: continue
                }
                guard let body = messageText(text(statement, 2)), !body.isEmpty else { continue }
                messages.append(CodexThreadMessage(
                    id: text(statement, 0),
                    role: role,
                    text: body,
                    createdAt: date(statement, 3) ?? Date.distantPast
                ))
            }
        }
        return messages.reversed()
    }

    // MARK: Pieces

    /// One file of a chat. A chat that went back to an earlier message, or that came from another chat, goes on in a new file.
    /// The history has the items of each file under the id of that file, so a chat is read piece by piece, the newest first.
    struct Piece: Equatable {
        let id: String
        /// The items from this place on are not in the chat any more.
        var end = Int64.max
    }
    /// What the first line of a file says about the file before it. That line never changes.
    private static var bases: [String: Piece?] = [:]
    private static let basesLock = NSLock()

    private func pieces(of threadID: String, path: String, history: OpaquePointer?) -> [Piece] {
        // "rollout-<date>-<chat>.jsonl", or "rollout-<date>-<chat>_<file>.jsonl" after the chat went back.
        let name = (path as NSString).lastPathComponent, own = name.components(separatedBy: "_").dropFirst().last.map { String($0.prefix(36)) }
        var pieces = [Piece(id: own ?? threadID)], file: String? = path
        while pieces.count < 24, let next = file {
            guard FileManager.default.fileExists(atPath: next) else {
                // Codex packs old files. The items themselves then tell where the new file starts.
                if pieces.count == 1, own != nil, let history, let first = prepare("SELECT MIN(rollout_ordinal) FROM thread_items WHERE thread_id = ?;", history) {
                    bind(first, 1, pieces[0].id)
                    if sqlite3_step(first) == SQLITE_ROW, sqlite3_column_type(first, 0) != SQLITE_NULL { pieces.append(Piece(id: threadID, end: sqlite3_column_int64(first, 0))) }
                    sqlite3_finalize(first)
                }
                break
            }
            guard let base = Self.base(of: next), !pieces.contains(where: { $0.id == base.id }) else { break }
            pieces.append(base)
            file = Self.file(of: base.id, beside: path)
        }
        return pieces
    }
    private static func base(of path: String) -> Piece? {
        basesLock.lock(); defer { basesLock.unlock() }
        if let known = bases[path] { return known }
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var line = Data()
        while line.count < 4 << 20, let more = try? handle.read(upToCount: 64 << 10), !more.isEmpty {
            line.append(more)
            if let end = more.firstIndex(of: 0x0A) { line.removeLast(more.endIndex - end); break }
        }
        // A file that is new can still wait for its first line.
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        let base = (object["payload"] as? [String: Any])?["history_base"] as? [String: Any]
        let found = (base?["thread_id"] as? String).flatMap { id in (base?["end_ordinal_exclusive"] as? NSNumber).map { Piece(id: id, end: $0.int64Value) } }
        bases[path] = .some(found)
        return found
    }
    /// The file with this id. The id starts with the time it was made, and Codex keeps the files in a folder for each day.
    private static func file(of id: String, beside path: String) -> String? {
        guard UUID(uuidString: id) != nil, let time = UInt64(id.replacingOccurrences(of: "-", with: "").prefix(12), radix: 16), let sessions = path.range(of: "/sessions/") else { return nil }
        let day = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(time) / 1_000))
        let folder = String(path[..<sessions.upperBound]) + String(format: "%04d/%02d/%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.first { $0.hasSuffix("-\(id).jsonl") && !$0.contains("_") || $0.hasSuffix("_\(id).jsonl") }.map { folder + "/" + $0 }
    }

    /// The newest messages of one chat with their whole text and the steps between them, oldest first, for the chat view.
    func chat(_ threadID: String, limit: Int) -> AgentChatPage? {
        guard let database = openReadOnly(historyDatabaseURL) else { return nil }
        defer { sqlite3_close(database) }
        // The message just before the page. With none, the page holds the whole piece.
        guard let edge = prepare("""
        SELECT rollout_ordinal FROM thread_items
        WHERE thread_id = ? AND rollout_ordinal < ? AND item_type IN ('userMessage', 'agentMessage')
        ORDER BY rollout_ordinal DESC LIMIT 1 OFFSET ?;
        """, database) else { return nil }
        defer { sqlite3_finalize(edge) }

        // The output of a command and the bytes of a picture can be very large, so they stay in the database.
        let sql = """
        SELECT item_id, item_type, CASE
            WHEN NOT json_valid(item_json) THEN '{}'
            WHEN item_type = 'commandExecution' THEN json_object('command', json_extract(item_json, '$.command'), 'actions', json(coalesce(json_extract(item_json, '$.commandActions'), '[]')),
                'status', json_extract(item_json, '$.status'), 'exitCode', json_extract(item_json, '$.exitCode'))
            WHEN item_type IN ('mcpToolCall', 'dynamicToolCall', 'collabAgentToolCall') THEN json_object('tool', json_extract(item_json, '$.tool'), 'server', json_extract(item_json, '$.server'),
                'app', json_extract(item_json, '$.appContext.appName'), 'prompt', json_extract(item_json, '$.prompt'), 'status', json_extract(item_json, '$.status'))
            WHEN item_type = 'webSearch' THEN json_object('query', json_extract(item_json, '$.query'))
            WHEN item_type = 'imageGeneration' THEN json_object('status', json_extract(item_json, '$.status'))
            ELSE item_json END, created_at_ms
        FROM thread_items
        WHERE thread_id = ? AND rollout_ordinal > ? AND rollout_ordinal < ? AND item_type IN ('userMessage', 'agentMessage', 'plan', 'commandExecution', 'fileChange', 'mcpToolCall', 'dynamicToolCall', 'collabAgentToolCall', 'webSearch', 'imageView', 'imageGeneration')
        ORDER BY rollout_ordinal DESC LIMIT 4000;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        var entries: [AgentChatEntry] = [], left = limit, hasEarlier = false
        let pieces = pieces(of: threadID, path: rolloutPath(threadID) ?? "", history: database)
        for (index, piece) in pieces.enumerated() {
            sqlite3_reset(edge)
            bind(edge, 1, piece.id); sqlite3_bind_int64(edge, 2, piece.end); sqlite3_bind_int(edge, 3, Int32(left))
            let isCut = sqlite3_step(edge) == SQLITE_ROW
            sqlite3_reset(statement)
            bind(statement, 1, piece.id); sqlite3_bind_int64(statement, 2, isCut ? sqlite3_column_int64(edge, 0) : -1); sqlite3_bind_int64(statement, 3, piece.end)
            while sqlite3_step(statement) == SQLITE_ROW {
                let type = text(statement, 1)
                if type == "userMessage" || type == "agentMessage" { left -= 1 }
                guard let object = try? JSONSerialization.jsonObject(with: Data(text(statement, 2).utf8)) as? [String: Any] else { continue }
                if let entry = Self.entry(text(statement, 0), type: type, object: object, at: date(statement, 3) ?? .distantPast) { entries.append(entry) }
            }
            if isCut || left <= 0 { hasEarlier = isCut || index + 1 < pieces.count; break }
        }
        return AgentChatPage(entries: entries.reversed(), hasEarlier: hasEarlier)
    }

    private static func entry(_ id: String, type: String, object: [String: Any], at: Date) -> AgentChatEntry? {
        func make(_ kind: AgentChatStep.Kind, _ title: String, _ detail: String? = nil, added: Int = 0, removed: Int = 0, diff: String? = nil) -> AgentChatEntry {
            let failed = ["failed", "declined"].contains(object["status"] as? String ?? "") || (object["exitCode"] as? Int).map { $0 != 0 } == true
            return .step(AgentChatStep(id: id, kind: kind, title: AgentChatStep.firstLine(title), detail: detail.map { String($0.prefix(4_000)) }, added: added, removed: removed, failed: failed, diff: diff, createdAt: at))
        }
        switch type {
        case "userMessage", "agentMessage", "plan":
            let content = object["content"] as? [[String: Any]]
            let raw = object["text"] as? String ?? content?.compactMap { $0["text"] as? String }.joined(separator: "\n\n") ?? ""
            let isPerson = type == "userMessage"
            let body = isPerson ? AgentChatText.person(raw) : raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let images = isPerson ? content?.filter { ($0["type"] as? String ?? "").lowercased().contains("image") }.count ?? 0 : 0
            return body.isEmpty && images == 0 ? nil : .message(CodexThreadMessage(id: id, role: isPerson ? .user : .agent, text: body, createdAt: at), images: images)
        case "commandExecution":
            let actions = object["actions"] as? [[String: Any]] ?? [], whole = object["command"] as? String ?? ""
            // Codex says what a simple command does. Its own text leaves out the shell around it.
            guard actions.count == 1, let action = actions.first else { return make(.command, AgentChatStep.command(actions.first?["command"] as? String ?? whole), whole) }
            let command = action["command"] as? String ?? whole
            switch action["type"] as? String {
            case "read": return make(.read, action["name"] as? String ?? command, action["path"] as? String ?? command)
            case "search": return make(.search, action["query"] as? String ?? command, command)
            default: return make(.command, AgentChatStep.command(command), command)
            }
        case "fileChange":
            let changes = object["changes"] as? [[String: Any]] ?? []
            guard let path = changes.first?["path"] as? String else { return nil }
            var added = 0, removed = 0, diffs: [String] = []
            for change in changes {
                let lines = (change["diff"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false)
                switch (change["kind"] as? [String: Any])?["type"] as? String {
                case "add": added += lines.count; diffs.append(lines.map { "+" + $0 }.joined(separator: "\n"))
                case "delete": removed += lines.count; diffs.append(lines.map { "-" + $0 }.joined(separator: "\n"))
                default:
                    diffs.append(lines.joined(separator: "\n"))
                    added += lines.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
                    removed += lines.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count
                }
            }
            let name = (path as NSString).lastPathComponent
            return make(.edit, changes.count > 1 ? "\(name) and \(changes.count - 1) more" : name, changes.compactMap { $0["path"] as? String }.joined(separator: "\n"), added: added, removed: removed, diff: String(diffs.joined(separator: "\n@@\n").prefix(20_000)))
        case "webSearch": return make(.web, (object["query"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Web search")
        case "imageView": let path = object["path"] as? String ?? ""; return make(.image, (path as NSString).lastPathComponent, path)
        case "imageGeneration": return make(.image, "Made a picture")
        case "collabAgentToolCall":
            // The other calls only wait for an agent or close it.
            guard let prompt = object["prompt"] as? String, !prompt.isEmpty else { return nil }
            return make(.agent, prompt, prompt)
        default:
            guard let tool = object["tool"] as? String else { return nil }
            let server = object["app"] as? String ?? object["server"] as? String
            return make(.tool, AgentChatStep.words(tool.components(separatedBy: ".").last ?? tool), server)
        }
    }

    /// The turn that a message of the person belongs to, and whether it started the turn.
    func turn(of itemID: String, in threadID: String) -> (id: String, isFirst: Bool)? {
        guard let database = openReadOnly(historyDatabaseURL) else { return nil }
        defer { sqlite3_close(database) }
        guard let statement = prepare("""
        SELECT i.turn_id, t.first_user_item_id FROM thread_items i JOIN thread_turns t ON t.thread_id = i.thread_id AND t.turn_id = i.turn_id
        WHERE i.thread_id = ? AND i.rollout_ordinal < ? AND i.item_id = ? AND i.item_type = 'userMessage';
        """, database) else { return nil }
        defer { sqlite3_finalize(statement) }
        for piece in pieces(of: threadID, path: rolloutPath(threadID) ?? "", history: database) {
            sqlite3_reset(statement)
            bind(statement, 1, piece.id); sqlite3_bind_int64(statement, 2, piece.end); bind(statement, 3, itemID)
            if sqlite3_step(statement) == SQLITE_ROW { return (text(statement, 0), optionalText(statement, 1).map { $0 == itemID } ?? true) }
        }
        return nil
    }

    /// The model and the effort the chat uses.
    func settings(_ threadID: String) -> AgentTurnSettings {
        guard let database = openReadOnly(stateDatabaseURL) else { return AgentTurnSettings() }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT model, reasoning_effort FROM threads WHERE id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return AgentTurnSettings() }
        defer { sqlite3_finalize(statement) }
        bind(statement, 1, threadID)
        return sqlite3_step(statement) == SQLITE_ROW ? AgentTurnSettings(model: optionalText(statement, 0), effort: optionalText(statement, 1)) : AgentTurnSettings()
    }

    /// The file Codex writes the chat to. A process that has the chat open holds this file.
    func rolloutPath(_ threadID: String) -> String? {
        guard let database = openReadOnly(stateDatabaseURL) else { return nil }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT rollout_path FROM threads WHERE id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        bind(statement, 1, threadID)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return optionalText(statement, 0)
    }

    private func latestTurn(
        for piece: Piece,
        statement: OpaquePointer
    ) -> (status: String?, errorJSON: String?, startedAt: Date?, completedAt: Date?)? {
        sqlite3_reset(statement)
        bind(statement, 1, piece.id); sqlite3_bind_int64(statement, 2, piece.end)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return (
            optionalText(statement, 0),
            optionalText(statement, 1),
            optionalDate(statement, 2),
            optionalDate(statement, 3)
        )
    }

    /// Reads only stable item type/status metadata for an in-progress turn.
    /// The command/tool body, output, file path, and message content are never
    /// decoded into this activity category.
    private func recentActivity(
        for threadID: String,
        database: OpaquePointer
    ) -> CompanionWorkActivity? {
        let sql = """
        SELECT item_type, item_json
        FROM thread_items
        WHERE thread_id = ?
          AND item_type IN ('reasoning', 'commandExecution', 'fileChange', 'mcpToolCall', 'dynamicToolCall', 'webSearch')
        ORDER BY rollout_ordinal DESC LIMIT 8;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        bind(statement, 1, threadID)

        var fallback: CompanionWorkActivity?
        while sqlite3_step(statement) == SQLITE_ROW {
            let type = text(statement, 0)
            switch type {
            case "commandExecution":
                if commandIsRunning(text(statement, 1)) { return .commandRunning }
                fallback = fallback ?? .commandFinished
            case "fileChange":
                fallback = fallback ?? .editingFiles
            case "mcpToolCall", "dynamicToolCall":
                fallback = fallback ?? .usingTool
            case "webSearch":
                fallback = fallback ?? .webSearch
            case "reasoning":
                fallback = fallback ?? .reasoning
            default:
                continue
            }
        }
        return fallback
    }

    private func commandIsRunning(_ raw: String) -> Bool {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let status = dictionary["status"] as? String else {
            return false
        }
        let normalized = status.lowercased()
        return normalized.contains("progress") || normalized.contains("running")
    }

    private func errorCode(from latestTurn: (
        status: String?,
        errorJSON: String?,
        startedAt: Date?,
        completedAt: Date?
    )) -> String? {
        guard let raw = latestTurn.errorJSON,
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        if let text = dictionary["codexErrorInfo"] as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return nil
    }

    private func messageText(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return nil }
        let candidate = textValue(dictionary["text"])
            ?? textValue(dictionary["content"])
            ?? textValue(dictionary["message"])
        guard let candidate else { return nil }
        let compact = candidate
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return String(compact.prefix(360))
    }

    private func textValue(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let values = value as? [Any] {
            return values.compactMap(textValue).joined(separator: " ")
        }
        if let dictionary = value as? [String: Any] {
            return textValue(dictionary["text"]) ?? textValue(dictionary["content"])
        }
        return nil
    }

    private func status(_ raw: String?, completedAt: Date?) -> CodexThreadStatus {
        let value = raw?.lowercased() ?? ""
        if value.contains("running") || value.contains("progress") || value.contains("active") { return .running }
        if value.contains("abort") || value.contains("cancel") || value.contains("stop") || value.contains("fail") || value.contains("interrupt") || value.contains("error") { return .stopped }
        if value.contains("complete") || value.contains("finish") || completedAt != nil { return .finished }
        if value.contains("wait") || value.contains("queue") { return .waiting }
        return .unknown
    }

    /// Codex keeps its databases in WAL mode and deletes the `-wal` and `-shm` files when it quits. A read-only
    /// connection cannot make them again, so every read then fails. With no `-wal` file nobody writes, and the
    /// database file holds everything: it is then opened as immutable, which needs no extra files.
    private func openReadOnly(_ url: URL) -> OpaquePointer? {
        if let database = open(url.path, flags: 0), canRead(database) { return database }
        guard !FileManager.default.fileExists(atPath: url.path + "-wal"),
              let database = open(url.absoluteString + "?immutable=1", flags: SQLITE_OPEN_URI), canRead(database) else { return nil }
        return database
    }

    private func open(_ name: String, flags: Int32) -> OpaquePointer? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(name, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | flags, nil) == SQLITE_OK,
              let database else {
            if let database { sqlite3_close(database) }
            return nil
        }
        sqlite3_busy_timeout(database, 700)
        return database
    }

    /// Opening does not touch the file. The first read shows whether it works. Closes the connection when it does not.
    private func canRead(_ database: OpaquePointer) -> Bool {
        if sqlite3_exec(database, "SELECT 1 FROM sqlite_master LIMIT 1;", nil, nil, nil) == SQLITE_OK { return true }
        sqlite3_close(database)
        return false
    }

    private func text(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let value = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: value)
    }

    private func optionalText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : text(statement, index)
    }

    private func optionalInt(_ statement: OpaquePointer, _ index: Int32) -> Int? {
        sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, index))
    }

    private func date(_ statement: OpaquePointer, _ index: Int32) -> Date? {
        sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : date(from: sqlite3_column_int64(statement, index))
    }

    private func optionalDate(_ statement: OpaquePointer, _ index: Int32) -> Date? { date(statement, index) }

    private func date(from value: Int64) -> Date {
        let seconds = value > 100_000_000_000 ? Double(value) / 1_000 : Double(value)
        return Date(timeIntervalSince1970: seconds)
    }

    private func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func nonEmpty(_ value: String, fallback: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : value
    }
}
