import Foundation

struct OperatorRefreshResult: Equatable {
    let refreshedAt: Date
    let adapters: [OperatorAdapterSnapshot]
    let codexMirror: CodexMirrorSnapshot
    /// The sessions of the Claude desktop app, read-only.
    var claudeAppMirror: CodexMirrorSnapshot = .unavailable
    /// The chats of OpenCode, read-only.
    var openCodeMirror: CodexMirrorSnapshot = .unavailable
    let indexedSkillCount: Int
    let persistenceError: String?

    /// Every chat of the board: Codex threads first, then Claude app sessions, then OpenCode.
    var boardThreads: [CodexThreadMirror] { codexMirror.threads + claudeAppMirror.threads + openCodeMirror.threads }
}

/// Serial, local-only ingestion boundary for the menu-bar app. Call this from
/// a background queue; it deliberately performs no CloudKit work and never
/// gives raw harness records to the UI layer.
final class OperatorCoordinator {
    private let store: OperatorStore?
    private let codexSessionsDirectory: () -> URL?
    private let codexRootDirectory: () -> URL?
    private let hermesDatabaseURL: () -> URL
    private let skillSources: () -> [OperatorSkillIndexer.Source]
    private let now: () -> Date
    /// Keeps parsed Claude app sessions between refreshes, keyed by file date.
    private let claudeAppSessions: ClaudeAppSessionMirrorAdapter
    /// These also stay between refreshes, so a refresh reads only what changed.
    private let codexSessions = LocalFileCache<CodexOperatorAdapter.Parsed>()
    private let codexThreads = CodexMirrorCache()
    private let skillFiles = LocalFileCache<OperatorSkill?>()
    private var hermesSessions: (stamps: [LocalFileStamp?], snapshot: OperatorAdapterSnapshot)?
    private var skillIndex: (at: Date, count: Int)?

    /// The rows of the store, kept until something changes them. The menu, the pages and the iPhone ask for them many times.
    private let lock = NSLock()
    private var changes = 0
    private var rows: (sessions: [Int: [OperatorSession]], skills: [OperatorSkillRecord]?, lanes: [String: String]?) = ([:], nil, nil)

    /// Goes up with each change of the store.
    var revision: Int {
        lock.lock()
        defer { lock.unlock() }
        return changes
    }

    private func changed() {
        lock.lock()
        defer { lock.unlock() }
        changes += 1
        rows = ([:], nil, nil)
    }

    private func kept<Value>(_ place: WritableKeyPath<(sessions: [Int: [OperatorSession]], skills: [OperatorSkillRecord]?, lanes: [String: String]?), Value?>, read: () throws -> Value?) -> Value? {
        lock.lock()
        let old = rows[keyPath: place], before = changes
        lock.unlock()
        if let old { return old }
        guard let value = try? read() else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if changes == before { rows[keyPath: place] = value }
        return value
    }

    init(
        store: OperatorStore? = try? OperatorStore(),
        codexSessionsDirectory: @escaping () -> URL? = {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex/sessions", isDirectory: true)
        },
        codexRootDirectory: @escaping () -> URL? = {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex", isDirectory: true)
        },
        hermesDatabaseURL: @escaping () -> URL = {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".hermes/state.db")
        },
        skillSources: @escaping () -> [OperatorSkillIndexer.Source] = {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return [
                .init(url: home.appendingPathComponent(".codex/skills", isDirectory: true), label: "Codex"),
                .init(url: home.appendingPathComponent(".agents/skills", isDirectory: true), label: "Agents")
            ]
        },
        now: @escaping () -> Date = Date.init,
        claudeAppRootDirectory: @escaping () -> URL? = { ClaudeAppDirectoryAccess.shared.rootDirectory }
    ) {
        self.store = store
        self.codexSessionsDirectory = codexSessionsDirectory
        self.codexRootDirectory = codexRootDirectory
        self.hermesDatabaseURL = hermesDatabaseURL
        self.skillSources = skillSources
        self.now = now
        self.claudeAppSessions = ClaudeAppSessionMirrorAdapter(rootDirectory: claudeAppRootDirectory)
    }

    /// `force` also reads the skill folders. Without it, they are read every 5 minutes.
    /// `early` gets the Codex chats as soon as they are read. The chats of the Claude app take longer.
    func refresh(force: Bool = true, early: (([CodexThreadMirror]) -> Void)? = nil) -> OperatorRefreshResult {
        let refreshedAt = now()
        guard let store else {
            return OperatorRefreshResult(
                refreshedAt: refreshedAt,
                adapters: [],
                codexMirror: .unavailable,
                indexedSkillCount: 0,
                persistenceError: "The database of agent sessions is unavailable."
            )
        }

        let codex = codexSessionsDirectory().map {
            var adapter = CodexOperatorAdapter(sessionsDirectory: $0, now: now)
            adapter.cache = codexSessions
            return adapter.snapshot()
        } ?? OperatorAdapterSnapshot(
            harnessID: "codex",
            harnessName: "Codex",
            availability: .permissionRequired,
            refreshedAt: refreshedAt,
            capabilities: [
                HarnessCapability(harnessID: "codex", kind: .sessions, isSupported: true),
                HarnessCapability(harnessID: "codex", kind: .sessionHistory, isSupported: true),
                HarnessCapability(harnessID: "codex", kind: .tokenUsage, isSupported: true)
            ],
            sessions: [],
            events: []
        )
        let hermes = hermesSnapshot(at: refreshedAt)
        let adapterSnapshots = [codex, hermes]
        let codexRoot = codexRootDirectory()
        let codexMirror = codexRoot.map {
            var adapter = CodexThreadMirrorAdapter(
                stateDatabaseURL: $0.appendingPathComponent("state_5.sqlite"),
                historyDatabaseURL: $0.appendingPathComponent("thread_history_1.sqlite")
            )
            adapter.cache = codexThreads
            return adapter.snapshot()
        } ?? .unavailable
        if let early, !codexMirror.threads.isEmpty { early(codexMirror.threads) }
        let claudeAppMirror = claudeAppSessions.snapshot()
        let openCodeMirror = OpenCodeChats.shared.snapshot(now: refreshedAt)

        do {
            var isNew = false
            for snapshot in adapterSnapshots { if try store.ingest(snapshot) { isNew = true } }
            if force || skillIndex.map({ !(0..<300).contains(refreshedAt.timeIntervalSince($0.at)) }) ?? true {
                var indexer = OperatorSkillIndexer(sources: skillSources())
                indexer.cache = skillFiles
                let skills = indexer.index()
                skillIndex = (refreshedAt, skills.count)
                if try store.upsertSkills(skills) { isNew = true }
            }
            if isNew { changed() }
            return OperatorRefreshResult(
                refreshedAt: refreshedAt,
                adapters: adapterSnapshots,
                codexMirror: codexMirror,
                claudeAppMirror: claudeAppMirror,
                openCodeMirror: openCodeMirror,
                indexedSkillCount: skillIndex?.count ?? 0,
                persistenceError: nil
            )
        } catch {
            changed()
            return OperatorRefreshResult(
                refreshedAt: refreshedAt,
                adapters: adapterSnapshots,
                codexMirror: codexMirror,
                claudeAppMirror: claudeAppMirror,
                openCodeMirror: openCodeMirror,
                indexedSkillCount: skillIndex?.count ?? 0,
                persistenceError: error.localizedDescription
            )
        }
    }

    /// The Hermes database, or the last answer while it did not change. A session that ran can end without a write, so it is read again.
    private func hermesSnapshot(at date: Date) -> OperatorAdapterSnapshot {
        let url = hermesDatabaseURL()
        let stamps = [url, URL(fileURLWithPath: url.path + "-wal")].map(LocalFileStamp.of)
        if let last = hermesSessions, last.stamps == stamps {
            let old = last.snapshot
            return OperatorAdapterSnapshot(harnessID: old.harnessID, harnessName: old.harnessName, availability: old.availability, refreshedAt: date,
                                           capabilities: old.capabilities, sessions: old.sessions, events: old.events, issue: old.issue, diagnostic: old.diagnostic)
        }
        let snapshot = HermesOperatorAdapter(databaseURL: url, now: now).snapshot()
        let isSettled = snapshot.availability == .available && !snapshot.sessions.contains { $0.state == .running }
        hermesSessions = isSettled ? (stamps, snapshot) : nil
        return snapshot
    }

    func sessions(limit: Int = 200) -> [OperatorSession] {
        let date = now()
        return (kept(\.sessions[limit]) { try store?.sessions(limit: limit) } ?? []).map { $0.current(at: date).counted }
    }

    func skills() -> [OperatorSkillRecord] {
        kept(\.skills) { try store?.skillRecords() } ?? []
    }

    func setFavourite(_ favourite: Bool, skillID: String) throws {
        defer { changed() }
        try store?.setFavourite(favourite, for: skillID)
    }

    func replaceTags(_ tags: [String], skillID: String) throws {
        defer { changed() }
        try store?.replaceTags(tags, for: skillID)
    }

    func recordSkillUse(_ event: SkillUseEvent) throws {
        defer { changed() }
        try store?.recordSkillUse(event)
    }

    func threadWorkflowLanes() -> [String: String] {
        kept(\.lanes) { try store?.threadWorkflowLanes() } ?? [:]
    }

    func setThreadWorkflowLane(_ lane: String, threadID: String) throws {
        defer { changed() }
        try store?.setThreadWorkflowLane(lane, threadID: threadID)
    }

    func moveCodexThread(_ threadID: String, toSectionID sectionID: String?) throws {
        let root = codexRootDirectory() ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
        defer { changed() }
        try CodexThreadSectionController(
            stateDatabaseURL: root.appendingPathComponent("state_5.sqlite")
        ).move(threadID: threadID, toSectionID: sectionID)
    }

    func companionSummary(
        finishAction: CompanionRemoteAction?,
        alerts: [String] = []
    ) -> CompanionOperatorSummary {
        let running = sessions().filter { $0.state == .running }
        let grouped = Dictionary(grouping: running, by: \ .harnessID)
        let harnesses = grouped.compactMap { harnessID, sessions -> CompanionOperatorHarnessSummary? in
            guard let first = sessions.first else { return nil }
            return CompanionOperatorHarnessSummary(
                harnessID: harnessID,
                harnessName: first.harnessName,
                liveSessionCount: sessions.count,
                tokenDelta: sessions.reduce(0) { $0 + $1.totalTokens },
                durationDeltaSeconds: sessions.reduce(0) { $0 + $1.durationSeconds }
            )
        }
        .sorted { $0.harnessName.localizedCaseInsensitiveCompare($1.harnessName) == .orderedAscending }
        return CompanionOperatorSummary(
            updatedAt: now(),
            harnesses: harnesses,
            activeSessionCount: running.count,
            tokenDelta: harnesses.reduce(0) { $0 + $1.tokenDelta },
            durationDeltaSeconds: harnesses.reduce(0) { $0 + $1.durationDeltaSeconds },
            finishAction: finishAction?.rawValue,
            alertCodes: Array(Set(alerts)).sorted()
        )
    }
}
