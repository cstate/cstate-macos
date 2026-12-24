import CryptoKit
import Foundation
import SQLite3

// The history of AI use on this Mac: tokens for each hour, limits, credits and skills.
// It never has prompts, answers or chat titles. It does have the folder of each project, so the page can name it.

/// Tokens that belong together: one chat, model and skill.
struct UsageRow: Equatable {
    var agent: String, chat: String, model: String
    /// See `ModelPrices.Tier`.
    var tier: Int
    var effort: String, skill: String, mcp: String, subagent: String
    var tokens: UsageTokens

    /// At the prices of the API. Nil: the model has no listed price.
    var dollars: Double? { ModelPrices.price(model, tier: tier)?.dollars(tokens) }
    /// What Codex takes for it when it runs on credits.
    var credits: Double? { ModelPrices.creditRate(model)?.dollars(tokens) }
}

struct UsageHour: Equatable { let hour: Date, agent: String, model: String, tier: Int, tokens: UsageTokens }

struct UsageChat: Equatable {
    let id: String, agent: String
    /// The folder of the project. Empty when the log does not say.
    var project: String
    var parent: String?
    var started: Date, last: Date
}

/// One reading of one limit.
struct QuotaSample: Equatable {
    var at: Date, agent: String, account: String
    /// The name that the vendor gives the limit, for example "weekly_all" or "codex.primary".
    var limit: String
    /// What the page calls it when the limit is about one model.
    var scope: String
    /// Zero: the vendor does not say how long it is.
    var minutes: Int
    var used: Double
    var resets: Date?
    var plan: String
}

struct CreditSample: Equatable { let at: Date, agent: String, balance: Double }
struct SkillUse: Equatable { let at: Date, agent: String, chat: String, skill: String, called: Bool }

/// Work that the person wrote down for later.
struct PlannedWork: Codable, Equatable, Identifiable {
    enum Size: String, Codable, CaseIterable, Identifiable {
        case small, medium, large
        var id: String { rawValue }
        var title: String { switch self { case .small: "Small"; case .medium: "Medium"; case .large: "Large" } }
    }
    var id = UUID().uuidString
    var text: String
    var project = ""
    /// "claude-code" or "codex".
    var agent: String
    var size = Size.medium
    /// Starts by itself when the limit is new again.
    var startsAlone = false
    var added = Date()
    var started: Date? = nil
}

/// What one file gave since the last visit. All of it goes into the database together with the new place in the file.
struct UsageBatch {
    struct Answer { let at: Date, row: UsageRow, key: Int64; var hour: Int { UsageStore.hour(at) } }
    var answers: [Answer] = []
    var skills: [(use: SkillUse, key: Int64)] = []
    var quotas: [QuotaSample] = []
    var credits: [CreditSample] = []
    var chats: [String: UsageChat] = [:]
    var isEmpty: Bool { answers.isEmpty && skills.isEmpty && quotas.isEmpty && credits.isEmpty && chats.isEmpty }
}

/// Where the reading of a log stopped.
struct UsageFile: Equatable {
    var inode: Int64 = 0, size: Int64 = 0, offset: Int64 = 0
    /// What the next lines need from the lines before: the model, the chat, the skill.
    var state = Data()
    /// Lines with usage, and the ones that did not have the fields cState needs.
    var lines = 0, unread = 0
}

final class UsageStore {
    let url: URL
    private var database: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private let lock = NSRecursiveLock()
    /// The new answers of the last minutes, to see a chat that suddenly uses far more than usual.
    private var latest: [(at: Date, chat: String, dollars: Double)] = []
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static var defaultURL: URL { OperatorStore.defaultDatabaseURL.deletingLastPathComponent().appendingPathComponent("Usage.sqlite") }

    init(url: URL = UsageStore.defaultURL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let text = message
            sqlite3_close(database); database = nil
            throw OperatorStoreError.couldNotOpen(url, text)
        }
        sqlite3_busy_timeout(database, 2_000)
        try createSchema()
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(database)
    }

    private func createSchema() throws {
        for sql in [
            "PRAGMA journal_mode = WAL;", "PRAGMA synchronous = NORMAL;",
            """
            CREATE TABLE IF NOT EXISTS usage_hours (
                hour INTEGER NOT NULL, agent TEXT NOT NULL, chat TEXT NOT NULL, model TEXT NOT NULL, tier INTEGER NOT NULL, effort TEXT NOT NULL,
                skill TEXT NOT NULL, mcp TEXT NOT NULL, subagent TEXT NOT NULL, requests INTEGER NOT NULL, input INTEGER NOT NULL, cached INTEGER NOT NULL,
                write INTEGER NOT NULL, write_long INTEGER NOT NULL, output INTEGER NOT NULL, reasoning INTEGER NOT NULL,
                PRIMARY KEY (hour, chat, model, tier, effort, skill, mcp, subagent)) WITHOUT ROWID;
            """,
            "CREATE TABLE IF NOT EXISTS chats (id TEXT PRIMARY KEY, agent TEXT NOT NULL, project INTEGER, parent TEXT, started INTEGER NOT NULL, last INTEGER NOT NULL) WITHOUT ROWID;",
            "CREATE TABLE IF NOT EXISTS projects (id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE);",
            """
            CREATE TABLE IF NOT EXISTS quota_samples (at INTEGER NOT NULL, agent TEXT NOT NULL, account TEXT NOT NULL, limit_id TEXT NOT NULL, scope TEXT NOT NULL,
                minutes INTEGER NOT NULL, used REAL NOT NULL, resets INTEGER, plan TEXT NOT NULL, PRIMARY KEY (agent, limit_id, account, at)) WITHOUT ROWID;
            """,
            "CREATE TABLE IF NOT EXISTS credit_samples (agent TEXT NOT NULL, slot INTEGER NOT NULL, at INTEGER NOT NULL, balance REAL NOT NULL, PRIMARY KEY (agent, slot)) WITHOUT ROWID;",
            "CREATE TABLE IF NOT EXISTS skill_uses (key INTEGER PRIMARY KEY, at INTEGER NOT NULL, agent TEXT NOT NULL, chat TEXT NOT NULL, skill TEXT NOT NULL, called INTEGER NOT NULL);",
            "CREATE INDEX IF NOT EXISTS skill_uses_at ON skill_uses(at);",
            "CREATE TABLE IF NOT EXISTS planned_work (id TEXT PRIMARY KEY, data BLOB NOT NULL) WITHOUT ROWID;",
            "CREATE TABLE IF NOT EXISTS files (path INTEGER PRIMARY KEY, inode INTEGER NOT NULL, size INTEGER NOT NULL, offset INTEGER NOT NULL, state BLOB NOT NULL, lines INTEGER NOT NULL, unread INTEGER NOT NULL, agent TEXT NOT NULL);",
            "CREATE TABLE IF NOT EXISTS seen (key INTEGER PRIMARY KEY, day INTEGER NOT NULL);",
        ] { try run(sql) }
    }

    // MARK: Writing

    /// Counts the answers that are new and moves the place in the file, all or nothing. Returns how many answers were new.
    @discardableResult func add(_ batch: UsageBatch, path: String, agent: String, file: UsageFile) throws -> Int {
        try locked {
            var added = 0
            try transaction {
                for answer in batch.answers where try isNew(answer.key, hour: answer.hour) {
                    added += 1
                    let r = answer.row, t = r.tokens
                    if answer.at.timeIntervalSinceNow > -900, let dollars = r.dollars { latest.append((answer.at, r.chat, dollars)) }
                    try run("""
                    INSERT INTO usage_hours VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    ON CONFLICT DO UPDATE SET requests = requests + excluded.requests, input = input + excluded.input, cached = cached + excluded.cached, write = write + excluded.write,
                        write_long = write_long + excluded.write_long, output = output + excluded.output, reasoning = reasoning + excluded.reasoning;
                    """, answer.hour, r.agent, r.chat, r.model, r.tier, r.effort, r.skill, r.mcp, r.subagent, t.requests, t.input, t.cached, t.write, t.writeLong, t.output, t.reasoning)
                }
                for chat in batch.chats.values { try save(chat) }
                for (use, key) in batch.skills {
                    try run("INSERT OR IGNORE INTO skill_uses VALUES (?,?,?,?,?,?);", key, Self.seconds(use.at), use.agent, use.chat, use.skill, use.called ? 1 : 0)
                }
                for sample in batch.quotas { try save(sample) }
                for sample in batch.credits { try save(sample) }
                try run("INSERT OR REPLACE INTO files VALUES (?,?,?,?,?,?,?,?);", Self.hash(path), file.inode, file.size, file.offset, file.state, file.lines, file.unread, agent)
            }
            return added
        }
    }

    private func isNew(_ key: Int64, hour: Int) throws -> Bool {
        try run("INSERT OR IGNORE INTO seen VALUES (?,?);", key, hour / 24)
        return sqlite3_changes(database) > 0
    }

    private func save(_ chat: UsageChat) throws {
        if !chat.project.isEmpty { try run("INSERT OR IGNORE INTO projects (path) VALUES (?);", chat.project) }
        // The first folder of a chat is its project. A chat can go to other folders later.
        try run("""
        INSERT INTO chats VALUES (?, ?, (SELECT id FROM projects WHERE path = ?), ?, ?, ?)
        ON CONFLICT DO UPDATE SET project = CASE WHEN excluded.project IS NOT NULL AND (project IS NULL OR excluded.started < started) THEN excluded.project ELSE project END,
            parent = COALESCE(parent, excluded.parent), started = MIN(started, excluded.started), last = MAX(last, excluded.last);
        """, chat.id, chat.agent, chat.project, chat.parent, Self.seconds(chat.started), Self.seconds(chat.last))
    }

    /// Keeps a reading only when it says something new.
    func save(_ s: QuotaSample) throws {
        try locked {
            let before = try query("SELECT used, resets, plan, minutes FROM quota_samples WHERE agent = ? AND limit_id = ? AND account = ? AND at <= ? ORDER BY at DESC LIMIT 1;", s.agent, s.limit, s.account, Self.seconds(s.at)) {
                (double($0, 0), optionalDate($0, 1), text($0, 2), int($0, 3))
            }.first
            if let before, before.0 == s.used, before.2 == s.plan, before.3 == s.minutes, abs((before.1 ?? .distantPast).timeIntervalSince(s.resets ?? .distantPast)) < 120 { return }
            try run("INSERT OR REPLACE INTO quota_samples VALUES (?,?,?,?,?,?,?,?,?);", Self.seconds(s.at), s.agent, s.account, s.limit, s.scope, s.minutes, s.used, s.resets.map(Self.seconds), s.plan)
        }
    }

    /// One balance for each quarter of an hour, the last one in it. Codex writes a new balance after each answer.
    func save(_ s: CreditSample) throws {
        try locked {
            let at = Self.seconds(s.at)
            try run("INSERT INTO credit_samples VALUES (?,?,?,?) ON CONFLICT DO UPDATE SET at = excluded.at, balance = excluded.balance WHERE excluded.at >= at;", s.agent, at / 900, at, s.balance)
        }
    }

    /// The new answers since a time. Older ones are dropped.
    func latest(since: Date) -> [(at: Date, chat: String, dollars: Double)] { locked { latest.removeAll { $0.at < since }; return latest } }

    /// Drops what is too old. Skill uses and hours stay for 13 months.
    func clean(now: Date = Date()) throws {
        try locked {
            let year = Self.seconds(now) - 396 * 86_400
            try run("DELETE FROM seen WHERE day < ?;", Self.seconds(now) / 86_400 - 35)
            try run("DELETE FROM usage_hours WHERE hour < ?;", year / 3_600)
            try run("DELETE FROM skill_uses WHERE at < ?;", year)
            try run("DELETE FROM quota_samples WHERE at < ?;", year)
            try run("DELETE FROM credit_samples WHERE at < ?;", year)
            try run("DELETE FROM chats WHERE last < ?;", year)
        }
    }

    /// Deletes the history. The places in the logs stay, so the next reading does not bring it back.
    func deleteHistory() throws {
        try locked {
            try transaction { for table in ["usage_hours", "chats", "projects", "quota_samples", "credit_samples", "skill_uses"] { try run("DELETE FROM \(table);") } }
            try run("VACUUM;")
        }
    }

    // MARK: Reading

    func file(_ path: String) throws -> UsageFile? {
        try locked { try query("SELECT inode, size, offset, state, lines, unread FROM files WHERE path = ?;", Self.hash(path)) {
            UsageFile(inode: sqlite3_column_int64($0, 0), size: sqlite3_column_int64($0, 1), offset: sqlite3_column_int64($0, 2), state: data($0, 3), lines: int($0, 4), unread: int($0, 5))
        }.first }
    }
    /// Every file that was read, by the hash of its path.
    func files() throws -> [Int64: (inode: Int64, size: Int64)] {
        try locked { Dictionary(uniqueKeysWithValues: try query("SELECT path, inode, size FROM files;") { (sqlite3_column_int64($0, 0), (inode: sqlite3_column_int64($0, 1), size: sqlite3_column_int64($0, 2))) }) }
    }
    /// How many of the lines with usage cState could not read, for each agent.
    func unreadShare() throws -> [String: Double] {
        try locked { Dictionary(uniqueKeysWithValues: try query("SELECT agent, SUM(lines), SUM(unread) FROM files GROUP BY agent;") { (text($0, 0), Double(int($0, 2)) / Double(max(1, int($0, 1)))) }) }
    }

    func usage(from: Date, to: Date = .distantFuture) throws -> [UsageRow] {
        try locked { try query("""
        SELECT agent, chat, model, tier, effort, skill, mcp, subagent, SUM(requests), SUM(input), SUM(cached), SUM(write), SUM(write_long), SUM(output), SUM(reasoning)
        FROM usage_hours WHERE hour >= ? AND hour < ? GROUP BY agent, chat, model, tier, effort, skill, mcp, subagent;
        """, Self.hour(from), Self.hour(to)) {
            UsageRow(agent: text($0, 0), chat: text($0, 1), model: text($0, 2), tier: int($0, 3), effort: text($0, 4), skill: text($0, 5), mcp: text($0, 6), subagent: text($0, 7), tokens: tokens($0, 8))
        } }
    }
    func hours(from: Date, to: Date = .distantFuture) throws -> [UsageHour] {
        try locked { try query("""
        SELECT hour, agent, model, tier, SUM(requests), SUM(input), SUM(cached), SUM(write), SUM(write_long), SUM(output), SUM(reasoning)
        FROM usage_hours WHERE hour >= ? AND hour < ? GROUP BY hour, agent, model, tier ORDER BY hour;
        """, Self.hour(from), Self.hour(to)) {
            UsageHour(hour: Date(timeIntervalSince1970: Double(int($0, 0)) * 3_600), agent: text($0, 1), model: text($0, 2), tier: int($0, 3), tokens: tokens($0, 4))
        } }
    }
    /// What each chat cost in each hour.
    func chatHours(from: Date) throws -> [String: [Int: Double]] {
        try locked {
            var found: [String: [Int: Double]] = [:]
            for (chat, hour, model, tier, tokens) in try query("SELECT chat, hour, model, tier, SUM(requests), SUM(input), SUM(cached), SUM(write), SUM(write_long), SUM(output), SUM(reasoning) FROM usage_hours WHERE hour >= ? GROUP BY chat, hour, model, tier;", Self.hour(from), map: {
                (text($0, 0), int($0, 1), text($0, 2), int($0, 3), tokens($0, 4))
            }) { found[chat, default: [:]][hour, default: 0] += ModelPrices.price(model, tier: tier)?.dollars(tokens) ?? 0 }
            return found
        }
    }
    /// The tokens of each chat since the start, by the name that its agent gives it.
    func totals(agent: String) throws -> [String: UsageTokens] {
        try locked { Dictionary(uniqueKeysWithValues: try query("""
        SELECT chat, SUM(requests), SUM(input), SUM(cached), SUM(write), SUM(write_long), SUM(output), SUM(reasoning) FROM usage_hours WHERE agent = ? GROUP BY chat;
        """, agent) { (text($0, 0), tokens($0, 1)) }) }
    }
    func chats() throws -> [String: UsageChat] {
        try locked { Dictionary(uniqueKeysWithValues: try query("SELECT c.id, c.agent, p.path, c.parent, c.started, c.last FROM chats c LEFT JOIN projects p ON p.id = c.project;") {
            let parent = text($0, 3)
            return (text($0, 0), UsageChat(id: text($0, 0), agent: text($0, 1), project: text($0, 2), parent: parent.isEmpty ? nil : parent, started: optionalDate($0, 4) ?? .distantPast, last: optionalDate($0, 5) ?? .distantPast))
        }) }
    }
    func quotas(from: Date) throws -> [QuotaSample] {
        try locked { try query("SELECT at, agent, account, limit_id, scope, minutes, used, resets, plan FROM quota_samples WHERE at >= ? ORDER BY at;", Self.seconds(from)) {
            QuotaSample(at: optionalDate($0, 0) ?? .distantPast, agent: text($0, 1), account: text($0, 2), limit: text($0, 3), scope: text($0, 4), minutes: int($0, 5), used: double($0, 6), resets: optionalDate($0, 7), plan: text($0, 8))
        } }
    }
    func credits(from: Date) throws -> [CreditSample] {
        try locked { try query("SELECT at, agent, balance FROM credit_samples WHERE at >= ? ORDER BY at;", Self.seconds(from)) { CreditSample(at: optionalDate($0, 0) ?? .distantPast, agent: text($0, 1), balance: double($0, 2)) } }
    }
    func skillUses(from: Date) throws -> [SkillUse] {
        try locked { try query("SELECT at, agent, chat, skill, called FROM skill_uses WHERE at >= ?;", Self.seconds(from)) {
            SkillUse(at: optionalDate($0, 0) ?? .distantPast, agent: text($0, 1), chat: text($0, 2), skill: text($0, 3), called: int($0, 4) == 1)
        } }
    }
    /// The first hour that cState counted.
    func start() throws -> Date? {
        try locked { try query("SELECT MIN(hour) FROM usage_hours;") { sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: Double(int($0, 0)) * 3_600) }.first ?? nil }
    }

    // MARK: Planned work

    func planned() throws -> [PlannedWork] {
        try locked { try query("SELECT data FROM planned_work;") { try? JSONDecoder().decode(PlannedWork.self, from: data($0, 0)) }.compactMap { $0 }.sorted { $0.added < $1.added } }
    }
    func save(_ work: PlannedWork) throws { try locked { try run("INSERT OR REPLACE INTO planned_work VALUES (?,?);", work.id, try JSONEncoder().encode(work)) } }
    func remove(_ work: PlannedWork) throws { try locked { try run("DELETE FROM planned_work WHERE id = ?;", work.id) } }

    // MARK: SQLite

    static func hour(_ date: Date) -> Int { date == .distantFuture ? Int(Int32.max) : seconds(date) / 3_600 }
    static func seconds(_ date: Date) -> Int { Int(max(-1e11, min(1e11, date.timeIntervalSince1970.rounded(.down)))) }
    /// The first eight bytes of the SHA-256 of a text.
    static func hash(_ text: String) -> Int64 {
        SHA256.hash(data: Data(text.utf8)).withUnsafeBytes { $0.loadUnaligned(as: Int64.self) }
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try work() }
    private var message: String { database.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "SQLite could not open the database." }

    private func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE;")
        do { try work(); try run("COMMIT;") } catch { try? run("ROLLBACK;"); throw error }
    }
    /// The same text gives the same prepared statement, because the first reading runs some of them a million times.
    private func prepare(_ sql: String, _ values: [Any?]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let known = statements[sql] { statement = known; sqlite3_reset(known); sqlite3_clear_bindings(known) } else {
            var made: OpaquePointer?
            guard let database, sqlite3_prepare_v2(database, sql, -1, &made, nil) == SQLITE_OK, let made else { throw OperatorStoreError.statementFailed(sql, message) }
            statement = made; statements[sql] = made
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Int64: sqlite3_bind_int64(statement, index, value)
            case let value as Double: sqlite3_bind_double(statement, index, value)
            case let value as String: sqlite3_bind_text(statement, index, value, -1, transient)
            case let value as Data: _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient) }
            default: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }
    private func run(_ sql: String, _ values: Any?...) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_reset(statement) }
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW { step = sqlite3_step(statement) }
        guard step == SQLITE_DONE else { throw OperatorStoreError.statementFailed(sql, message) }
    }
    private func query<T>(_ sql: String, _ values: Any?..., map: (OpaquePointer) -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_reset(statement) }
        var rows: [T] = [], step = sqlite3_step(statement)
        while step == SQLITE_ROW { rows.append(map(statement)); step = sqlite3_step(statement) }
        guard step == SQLITE_DONE else { throw OperatorStoreError.statementFailed(sql, message) }
        return rows
    }
    private func text(_ s: OpaquePointer, _ column: Int32) -> String { sqlite3_column_text(s, column).map { String(cString: $0) } ?? "" }
    private func int(_ s: OpaquePointer, _ column: Int32) -> Int { Int(sqlite3_column_int64(s, column)) }
    private func double(_ s: OpaquePointer, _ column: Int32) -> Double { sqlite3_column_double(s, column) }
    private func data(_ s: OpaquePointer, _ column: Int32) -> Data { sqlite3_column_blob(s, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(s, column))) } ?? Data() }
    private func optionalDate(_ s: OpaquePointer, _ column: Int32) -> Date? { sqlite3_column_type(s, column) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: double(s, column)) }
    private func tokens(_ s: OpaquePointer, _ c: Int32) -> UsageTokens {
        UsageTokens(requests: int(s, c), input: int(s, c + 1), cached: int(s, c + 2), write: int(s, c + 3), writeLong: int(s, c + 4), output: int(s, c + 5), reasoning: int(s, c + 6))
    }
}
