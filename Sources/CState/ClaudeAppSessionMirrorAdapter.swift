import AppKit
import Foundation

/// Mirrors the session list of the Claude desktop app (the sessions of its
/// Code tab) from the app's own files. It only reads. The app keeps:
///
/// - one JSON record per session in
///   `claude-code-sessions/<account>/<organization>/local_<id>.json`
///   (title, folder, pin as `isStarred`, `isArchived`, times, turn state);
/// - the ids of archived sessions in `archived-sessions.idx` next to them;
/// - its sidebar sections in `claude_desktop_config.json`, under
///   `preferences.epitaxyPrefs`: `dframe-code-sections` (order and name) and
///   `dframe-group-scopes` (which section holds which session).
///
/// The sections are a copy of the app's browser storage, which the running
/// app holds open and rewrites. cState never writes any of these files, so
/// Claude cards do not move between sections on the board.
///
/// Session records are large (prompt and tool snapshots), so each file is
/// parsed once and kept until its modification date or size changes. Like the
/// Codex mirror, titles and folders stay in memory and are never persisted.
///
/// A session that waits for an answer holds `standingAsk` (the id of the
/// message that asks). Only for those sessions the adapter reads that one
/// message from the session's transcript in `~/.claude/projects`, from the
/// end of the file, and keeps it until the question changes.
final class ClaudeAppSessionMirrorAdapter {
    static let bundleIdentifier = "com.anthropic.claudefordesktop"

    private let rootDirectory: () -> URL?
    private let maximumSessions: Int
    private let maximumArchivedSessions: Int
    private let isAppRunning: () -> Bool
    /// The ids of the chats that a running program holds open. Nil when nothing shows it.
    private let openChats: () -> Set<String>?
    private let lock = NSLock()
    private var records: [String: Cached<SessionRecord?>] = [:]
    private var archive: Cached<Set<String>>?
    private var sidebars: Cached<[String: Sidebar]>?
    private let questions = ClaudeTranscriptQuestions()

    init(
        rootDirectory: @escaping () -> URL?,
        maximumSessions: Int = 400,
        maximumArchivedSessions: Int = 60,
        isAppRunning: @escaping () -> Bool = {
            !NSRunningApplication.runningApplications(withBundleIdentifier: ClaudeAppSessionMirrorAdapter.bundleIdentifier).isEmpty
        },
        openChats: @escaping () -> Set<String>? = ClaudeSessionTracker().openChats
    ) {
        self.rootDirectory = rootDirectory
        self.maximumSessions = max(1, maximumSessions)
        self.maximumArchivedSessions = max(0, maximumArchivedSessions)
        self.isAppRunning = isAppRunning
        self.openChats = openChats
    }

    func snapshot() -> CodexMirrorSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        guard let root = rootDirectory(), manager.fileExists(atPath: root.path) else { return .unavailable }
        let sessionsRoot = root.appendingPathComponent("claude-code-sessions", isDirectory: true)
        guard manager.fileExists(atPath: sessionsRoot.path) else { return .unavailable }
        guard let scope = newestScope(in: sessionsRoot) else {
            return CodexMirrorSnapshot(isAvailable: false, threads: [], issue: "cState cannot read the chat list of the Claude app.")
        }
        guard !scope.files.isEmpty else { return CodexMirrorSnapshot(isAvailable: true, threads: [], issue: nil) }

        let archived = archivedIDs(in: scope.directory)
        let byDate = scope.files.sorted { $0.stamp.modified > $1.stamp.modified }
        let open = openChats(), current = byDate.filter { !archived.contains($0.sessionID) }
        // A chat with a running agent is never too old to read.
        let selected = current.prefix(maximumSessions) + current.dropFirst(maximumSessions).filter { open?.contains($0.sessionID) == true }
            + byDate.filter { archived.contains($0.sessionID) }.prefix(maximumArchivedSessions)

        let fresh = Self.read(selected.filter { records[$0.url.path]?.stamp != $0.stamp })
        var parsed: [SessionRecord] = []
        var keep: [String: Cached<SessionRecord?>] = [:]
        for file in selected {
            let key = file.url.path
            if let cached = records[key], cached.stamp == file.stamp {
                keep[key] = cached
                if let record = cached.value { parsed.append(record) }
                continue
            }
            if let record = fresh[key] {
                keep[key] = Cached(stamp: file.stamp, value: record)
                parsed.append(record)
            } else if let old = records[key]?.value {
                // The app may be mid-write. Keep the last good copy and read again next time.
                keep[key] = Cached(stamp: FileStamp(modified: .distantPast, size: -1), value: old)
                parsed.append(old)
            } else {
                keep[key] = Cached(stamp: file.stamp, value: nil)
            }
        }
        records = keep
        guard !parsed.isEmpty else {
            return CodexMirrorSnapshot(isAvailable: false, threads: [], issue: "The chat list of the Claude app changed its format.")
        }

        let allSidebars = sidebars(in: root)
        let sidebar = allSidebars?[scope.key] ?? (allSidebars?.count == 1 ? allSidebars?.values.first : nil)
        let asked = questions.read(parsed.filter { $0.ask != nil })
        let threads = mirrors(parsed, sidebar: sidebar ?? Sidebar(), archived: archived, appRunning: isAppRunning(), questions: asked, open: open)
        return CodexMirrorSnapshot(
            isAvailable: true,
            threads: threads,
            issue: sidebar == nil ? "The sections of the Claude app are unavailable." : nil
        )
    }

    /// Opens one session in the Claude app. The app answers `claude://` links;
    /// its own session tools hand out `claude://claude.ai/epitaxy/<session id>`.
    /// Without the link, the app is only brought forward.
    @MainActor
    static func open(sessionID: String) {
        if let url = sessionURL(sessionID) { open(url); return }
        bringAppForward()
    }

    /// `claude://claude.ai/epitaxy/local_<uuid>`, and only that form. Nil for any other id.
    static func sessionURL(_ sessionID: String) -> URL? {
        guard sessionID.hasPrefix("local_"), UUID(uuidString: String(sessionID.dropFirst(6))) != nil else { return nil }
        let url = URL(string: "claude://claude.ai/epitaxy/" + sessionID)
        guard let url, url.scheme == "claude", url.host == "claude.ai", url.path == "/epitaxy/" + sessionID,
              url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    /// Opens a link from `sessionURL(_:)`. When the link does not open, the app comes forward.
    @MainActor
    static func open(_ url: URL) {
        guard let sessionID = url.pathComponents.last, sessionURL(sessionID) == url else { return }
        if NSWorkspace.shared.open(url) { return }
        bringAppForward()
    }

    @MainActor
    private static func bringAppForward() {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            return
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return }
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Board cards

    private func mirrors(_ records: [SessionRecord], sidebar: Sidebar, archived: Set<String>, appRunning: Bool, questions: [String: BoardQuestion], open: Set<String>?) -> [CodexThreadMirror] {
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return records.compactMap { record -> CodexThreadMirror? in
            // A side chat (/btw) sits inside its session in the app's sidebar, not as a row of its own.
            guard !record.isSideChat else { return nil }
            let isArchived = record.isArchived || archived.contains(record.id)
            let sectionID = section(for: record, isArchived: isArchived, sidebar: sidebar, records: byID)
            let section = sectionID.flatMap { sidebar.sections[$0] }
            // Pinned cards come first in their section, then the order the person dragged, then the most recent.
            let rank: Int? = record.isPinned ? 0 : section.flatMap { $0.userOrder[record.id] }.map { $0 + 1 }
            let running = record.isTurnOpen && appRunning
            let (state, status) = workState(record, running: running)
            let updatedAt = record.lastActivityAt ?? record.createdAt ?? Date.distantPast
            return CodexThreadMirror(
                id: record.id,
                title: record.title,
                preview: record.summary ?? "",
                cwd: record.folder,
                projectName: nil,
                sectionID: section == nil ? nil : sectionID,
                sectionName: section?.name,
                sectionPosition: rank,
                isPinned: record.isPinned,
                isArchived: isArchived,
                status: status,
                latestTurnErrorCode: nil,
                updatedAt: updatedAt,
                startedAt: running ? record.turnOpenAt : record.createdAt,
                completedAt: running ? nil : record.lastTurnEdgeAt,
                messages: [],
                recentActivity: nil,
                source: .claudeApp,
                sectionOrder: section?.order,
                reportedWorkState: state,
                question: questions[record.id],
                needsAction: record.needsAction,
                seenAt: record.lastFocusedAt,
                isLive: open.map { $0.contains(record.id) || !$0.isDisjoint(with: record.programIDs) }
            )
        }
        .sorted {
            if $0.isArchived != $1.isArchived { return !$0.isArchived }
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.updatedAt > $1.updatedAt
        }
    }

    /// The app files a session in a section of its own choice. A session it
    /// started from another one (a fork or a linked session) shows in the
    /// section of that session until the person files it apart.
    private func section(for record: SessionRecord, isArchived: Bool, sidebar: Sidebar, records: [String: SessionRecord]) -> String? {
        if let own = sidebar.assignments[record.id] { return own }
        guard !isArchived else { return nil }
        var current = record
        for _ in 0..<5 {
            guard !sidebar.filedApart.contains(current.id), let parentID = current.parentID else { return nil }
            if let inherited = sidebar.assignments[parentID] { return inherited }
            guard let parent = records[parentID] else { return nil }
            current = parent
        }
        return nil
    }

    /// The app's own marks: a question or an approval waits, a turn runs, or
    /// the summary the app wrote after the last turn.
    private func workState(_ record: SessionRecord, running: Bool) -> (CompanionWorkState, CodexThreadStatus) {
        if record.needsPerson { return (.blocked, .waiting) }
        if running { return (.active, .running) }
        if record.wasStopped { return (.stopped, .stopped) }
        switch record.summaryCategory {
        case "blocked": return (.waiting, .waiting)
        case "review_ready": return (.reviewReady, .finished)
        case "completed": return (.finished, .finished)
        default: return record.completedTurns > 0 ? (.finished, .finished) : (.unknown, .unknown)
        }
    }

    // MARK: Files

    private func newestScope(in sessionsRoot: URL) -> Scope? {
        let manager = FileManager.default
        guard let accounts = try? manager.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }
        var best: Scope?
        for account in accounts {
            for organization in (try? manager.contentsOfDirectory(at: account, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                guard let entries = try? manager.contentsOfDirectory(
                    at: organization,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                let files = entries.compactMap { url -> SessionFile? in
                    let name = url.lastPathComponent
                    guard name.hasPrefix("local_"), name.hasSuffix(".json"),
                          let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                          values.isRegularFile == true else { return nil }
                    return SessionFile(
                        url: url,
                        sessionID: String(name.dropLast(5)),
                        stamp: FileStamp(modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0)
                    )
                }
                let scope = Scope(directory: organization, key: account.lastPathComponent + "/" + organization.lastPathComponent, files: files)
                if best == nil || scope.newest > best!.newest { best = scope }
            }
        }
        return best
    }

    private func archivedIDs(in directory: URL) -> Set<String> {
        let url = directory.appendingPathComponent("archived-sessions.idx")
        guard let stamp = Self.stamp(of: url) else { archive = nil; return [] }
        if let archive, archive.stamp == stamp { return archive.value }
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ids = object["archived"] as? [String] else {
            return archive?.value ?? []
        }
        let value = Set(ids)
        archive = Cached(stamp: stamp, value: value)
        return value
    }

    /// Reads only `preferences.epitaxyPrefs` of the app's settings file. Every
    /// other value in that file is dropped right after parsing.
    private func sidebars(in root: URL) -> [String: Sidebar]? {
        let url = root.appendingPathComponent("claude_desktop_config.json")
        guard let stamp = Self.stamp(of: url) else { sidebars = nil; return nil }
        if let sidebars, sidebars.stamp == stamp { return sidebars.value }
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let preferences = (object["preferences"] as? [String: Any])?["epitaxyPrefs"] as? [String: Any] else {
            return sidebars?.value
        }
        let sectionScopes = preferences["dframe-code-sections"] as? [String: Any] ?? [:]
        let groupScopes = preferences["dframe-group-scopes"] as? [String: Any] ?? [:]
        var value: [String: Sidebar] = [:]
        for key in Set(sectionScopes.keys).union(groupScopes.keys) {
            value[key] = Sidebar(sections: sectionScopes[key] as? [String: Any], groups: groupScopes[key] as? [String: Any])
        }
        sidebars = Cached(stamp: stamp, value: value)
        return value
    }

    /// Reads the records on a few cores. The first read after launch has hundreds of megabytes, and the board waits for it.
    private static func read(_ files: [SessionFile]) -> [String: SessionRecord] {
        let workers = min(files.count, max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
        guard workers > 0 else { return [:] }
        let lock = NSLock()
        var next = 0, found: [String: SessionRecord] = [:]
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                lock.lock()
                let index = next
                next += 1
                lock.unlock()
                guard index < files.count else { return }
                // A record can be megabytes of JSON, so its objects go before the next one.
                guard let record = autoreleasepool(invoking: { record(at: files[index].url) }) else { continue }
                lock.lock()
                found[files[index].url.path] = record
                lock.unlock()
            }
        }
        return found
    }

    private static func record(at url: URL) -> SessionRecord? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return SessionRecord(object)
    }

    private static func stamp(of url: URL) -> FileStamp? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
        return FileStamp(modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0)
    }
}

// MARK: Parsed values

private struct FileStamp: Equatable {
    let modified: Date
    let size: Int
}

private struct Cached<Value> {
    let stamp: FileStamp
    let value: Value
}

private struct SessionFile {
    let url: URL
    let sessionID: String
    let stamp: FileStamp
}

private struct Scope {
    let directory: URL
    /// `<account>/<organization>`, the key of the app's sidebar settings.
    let key: String
    let files: [SessionFile]
    var newest: Date { files.map(\.stamp.modified).max() ?? .distantPast }
}

/// The fields of one session record that the board uses. Message text,
/// prompts and tool data in the record are not kept.
private struct SessionRecord {
    let id: String
    let title: String
    let folder: String
    let isPinned: Bool
    let isArchived: Bool
    let isSideChat: Bool
    let parentID: String?
    let createdAt: Date?
    let lastActivityAt: Date?
    let turnOpenAt: Date?
    let lastTurnEdgeAt: Date?
    let isTurnOpen: Bool
    let needsPerson: Bool
    let wasStopped: Bool
    let summaryCategory: String?
    let summary: String?
    /// What the app's summary asks of the person, while the last turn is blocked.
    let needsAction: String?
    let lastFocusedAt: Date?
    let completedTurns: Int
    /// The ids that Claude Code gives this chat.
    let programIDs: Set<String>
    /// The open question, while `standingAsk` is set.
    let ask: Ask?

    struct Ask: Equatable {
        /// The id of the assistant message that asks, in the transcript.
        let messageID: String?
        /// The app's one-line question, when its summary belongs to that message.
        let summary: String?
        /// Transcript ids to try: the last one the app answered from first.
        let transcriptIDs: [String]
        /// The folder the transcript is filed under.
        let cwd: String
    }

    init?(_ object: [String: Any]) {
        guard let id = object["sessionId"] as? String, !id.isEmpty else { return nil }
        self.id = id
        let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.title = title.isEmpty ? "Untitled chat" : title
        // The folder the person chose. `cwd` can be a worktree inside it.
        self.folder = (object["originCwd"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (object["cwd"] as? String) ?? ""
        isPinned = object["isStarred"] as? Bool ?? false
        isArchived = object["isArchived"] as? Bool ?? false
        let spawnedFrom = object["spawnedFrom"] as? [String: Any]
        isSideChat = (spawnedFrom?["btw"] as? Bool ?? false) && !(object["lineageDetached"] as? Bool ?? false)
        parentID = (object["forkedFromSessionId"] as? String) ?? (spawnedFrom?["sessionId"] as? String)
        createdAt = Self.date(object["createdAt"])
        lastActivityAt = Self.date(object["lastActivityAt"])
        let openedAt = Self.date(object["turnOpenAt"])
        let edgeAt = Self.date(object["lastTurnEdgeAt"])
        turnOpenAt = openedAt
        lastTurnEdgeAt = edgeAt
        // A turn is open while `turnOpenAt` is newer than the last turn edge, or while the app names what it is open for.
        if let openedAt {
            isTurnOpen = object["turnOpenFor"] is String || openedAt > (edgeAt ?? .distantPast)
        } else {
            isTurnOpen = false
        }
        needsPerson = object["standingAsk"] is [String: Any] || (object["interruptedAwaitingPerson"] as? Bool ?? false)
        wasStopped = object["lastTurnStopped"] as? Bool ?? false
        // The app's summary of the last turn counts only while it belongs to the latest reply.
        let turnSummary = object["postTurnSummary"] as? [String: Any]
        let isCurrent = (object["postTurnSummaryFor"] as? String) == (object["lastAssistantUuid"] as? String)
        summaryCategory = isCurrent ? turnSummary?["status_category"] as? String : nil
        let detail = (turnSummary?["status_detail"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        summary = isCurrent && !detail.isEmpty ? String(detail.prefix(360)) : nil
        let action = BoardQuestionText.line(turnSummary?["needs_action"] as? String ?? "")
        needsAction = summaryCategory == "blocked" && !action.isEmpty ? action : nil
        lastFocusedAt = Self.date(object["lastFocusedAt"])
        completedTurns = (object["completedTurns"] as? NSNumber)?.intValue ?? 0
        programIDs = Set(["lastAssistantCliSessionId", "cliSessionId"].compactMap { object[$0] as? String })
        ask = Self.ask(object, turnSummary: turnSummary)
    }

    private static func ask(_ object: [String: Any], turnSummary: [String: Any]?) -> Ask? {
        guard let standing = object["standingAsk"] as? [String: Any] else { return nil }
        func text(_ value: Any?) -> String? {
            guard let value = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        // An ask without an id belongs to the latest reply, which the app's summary names.
        let messageID = text(standing["id"]) ?? text(object["postTurnSummaryFor"]) ?? text(object["lastAssistantUuid"])
        let summarized = text(turnSummary?["summarizes_uuid"])
        var summary: String?
        if summarized == nil || summarized == messageID, let line = text(turnSummary?["needs_action"]) {
            summary = BoardQuestionText.line(line)
        }
        var ids: [String] = []
        for key in ["lastAssistantCliSessionId", "cliSessionId"] {
            if let id = text(object[key]), !ids.contains(id) { ids.append(id) }
        }
        return Ask(messageID: messageID, summary: summary, transcriptIDs: ids, cwd: text(object["cwd"]) ?? text(object["originCwd"]) ?? "")
    }

    private static func date(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber else { return nil }
        let raw = number.doubleValue
        guard raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1_000 : raw)
    }
}

/// The sidebar of one account and organization: its own sections, in order,
/// and which section holds which session.
private struct Sidebar {
    struct Section {
        let name: String
        let order: Int
        /// The order the person dragged the sessions into, when they did.
        let userOrder: [String: Int]
    }

    var sections: [String: Section] = [:]
    var assignments: [String: String] = [:]
    var filedApart: Set<String> = []

    init() {}

    init(sections sectionScope: [String: Any]?, groups groupScope: [String: Any]?) {
        let listed = (sectionScope?["sections"] as? [[String: Any]]) ?? []
        let groups = (groupScope?["groups"] as? [[String: Any]]) ?? []
        let orders = (groupScope?["order"] as? [String: Any]) ?? [:]
        var names: [String: String] = [:]
        for group in groups {
            guard let id = group["id"] as? String else { continue }
            names[id] = group["name"] as? String
        }
        var placed: [String: Int] = [:]
        for section in listed {
            guard let id = section["id"] as? String, (section["kind"] as? String) == "manual" else { continue }
            placed[id] = (section["order"] as? NSNumber)?.intValue ?? Int.max
            if names[id] == nil { names[id] = section["name"] as? String }
        }
        // A section the app has not placed yet goes after the placed ones, in the order of its list.
        let lastPlaced = placed.values.filter { $0 != Int.max }.max() ?? 0
        for (index, group) in groups.enumerated() {
            guard let id = group["id"] as? String, placed[id] == nil else { continue }
            placed[id] = lastPlaced + 1 + index
        }
        for (id, order) in placed {
            let name = (names[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let keys = (orders[id] as? [String]) ?? []
            var userOrder: [String: Int] = [:]
            for (index, key) in keys.enumerated() { userOrder[Self.sessionID(key)] = index }
            sections[id] = Section(name: name.isEmpty ? "Untitled section" : name, order: order, userOrder: userOrder)
        }
        for (key, value) in (groupScope?["assignments"] as? [String: Any]) ?? [:] {
            guard let sectionID = value as? String, sections[sectionID] != nil else { continue }
            assignments[Self.sessionID(key)] = sectionID
        }
        filedApart = Set(((groupScope?["filedApart"] as? [String]) ?? []).map(Self.sessionID))
    }

    /// The app keys sessions as `code:<session id>`.
    private static func sessionID(_ key: String) -> String {
        key.hasPrefix("code:") ? String(key.dropFirst(5)) : key
    }
}

// MARK: Open questions

/// Reads the question of a waiting Claude app session from the session's
/// transcript, `~/.claude/projects/<folder>/<transcript id>.jsonl`. A
/// transcript can hold hundreds of megabytes, so only the end of the file is
/// read, and only again when the question changes. The text is kept in memory
/// as data: it is shown, never run.
private final class ClaudeTranscriptQuestions {
    private struct Entry {
        let messageID: String
        let stamp: FileStamp?
        let text: String?
    }

    private var entries: [String: Entry] = [:]
    private var files: [String: URL] = [:]
    private var misses: [String: Date] = [:]

    /// Runs on the refresh queue, under the adapter's lock.
    func read(_ records: [SessionRecord]) -> [String: BoardQuestion] {
        var result: [String: BoardQuestion] = [:]
        var keep: [String: Entry] = [:]
        for record in records {
            guard let ask = record.ask else { continue }
            let text = fullText(record.id, ask: ask, keep: &keep)
            let summary = ask.summary ?? text.flatMap { BoardQuestionText.question(in: $0) } ?? "Claude asks you a question."
            result[record.id] = BoardQuestion(summary: summary, text: text ?? ask.summary ?? summary)
        }
        entries = keep
        return result
    }

    private func fullText(_ sessionID: String, ask: SessionRecord.Ask, keep: inout [String: Entry]) -> String? {
        guard let messageID = ask.messageID else { return nil }
        if let entry = entries[sessionID], entry.messageID == messageID, entry.text != nil {
            keep[sessionID] = entry
            return entry.text
        }
        guard let url = transcript(ask) else { return nil }
        let stamp = Self.stamp(of: url)
        // The message was not in the file yet. Read again only after the file changes.
        if let entry = entries[sessionID], entry.messageID == messageID, entry.stamp == stamp {
            keep[sessionID] = entry
            return nil
        }
        let text = Self.message(messageID, in: url)
        keep[sessionID] = Entry(messageID: messageID, stamp: stamp, text: text)
        return text
    }

    private func transcript(_ ask: SessionRecord.Ask) -> URL? {
        let manager = FileManager.default
        let root = ClaudeTranscriptFiles.home.appendingPathComponent(".claude/projects", isDirectory: true)
        for id in ask.transcriptIDs where UUID(uuidString: id) != nil {
            let name = id + ".jsonl"
            if let known = files[id], manager.fileExists(atPath: known.path) { return known }
            if !ask.cwd.isEmpty {
                let url = root.appendingPathComponent(ClaudeTranscriptFiles.folderName(ask.cwd), isDirectory: true).appendingPathComponent(name)
                if manager.fileExists(atPath: url.path) { files[id] = url; return url }
            }
            // A long folder gets a shortened name. Look through the folders, at most every five minutes.
            if let missed = misses[id], Date().timeIntervalSince(missed) < 300 { continue }
            let folders = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            if let url = folders.lazy.map({ $0.appendingPathComponent(name) }).first(where: { manager.fileExists(atPath: $0.path) }) {
                files[id] = url
                misses[id] = nil
                return url
            }
            misses[id] = Date()
        }
        return nil
    }

    private static func stamp(of url: URL) -> FileStamp? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
        return FileStamp(modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0)
    }

    /// The text of one message, found by its id from the end of the file. The
    /// window grows until it holds the whole line or reaches 8 MB.
    static func message(_ id: String, in url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }
        let needle = Data("\"uuid\":\"\(id)\"".utf8)
        for window: UInt64 in [256 << 10, 2 << 20, 8 << 20] {
            let start = size > window ? size - window : 0
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: Int(size - start)), !data.isEmpty else { return nil }
            var end = data.endIndex
            while let match = data.range(of: needle, options: .backwards, in: data.startIndex..<end) {
                let newline = data[data.startIndex..<match.lowerBound].lastIndex(of: 0x0A)
                // The line starts before this window. Read a larger one.
                if newline == nil && start > 0 { break }
                let lineStart = newline.map { $0 + 1 } ?? data.startIndex
                let lineEnd = data[match.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
                if let text = text(ofLine: data.subdata(in: lineStart..<lineEnd), id: id) { return text }
                end = match.lowerBound
            }
            if start == 0 { return nil }
        }
        return nil
    }

    private static func text(ofLine line: Data, id: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["uuid"] as? String == id,
              let message = object["message"] as? [String: Any] else { return nil }
        var parts: [String] = []
        if let content = message["content"] as? String {
            parts = [content]
        } else if let blocks = message["content"] as? [[String: Any]] {
            parts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        }
        let text = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return text.isEmpty ? nil : String(text.prefix(24_000))
    }
}

/// Short lines for an open question.
enum BoardQuestionText {
    /// One line, without a list mark in front, at most 300 characters.
    static func line(_ text: String) -> String {
        var line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for mark in ["- ", "* ", "• "] where line.hasPrefix(mark) { line.removeFirst(mark.count) }
        return String(line.prefix(300))
    }

    /// The last line of a message that asks something, else its first line.
    static func question(in text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map { raw -> String in
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "#>-*• ".contains(first) { line.removeFirst() }
            return line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        return (lines.last { $0.contains("?") } ?? lines.first).map { Self.line($0) }
    }
}

/// Where cState reads the Claude app's files. The direct build reads the
/// folder in place. The sandboxed App Store build reads it only after the
/// person picks it once; the read-only bookmark is kept between launches.
final class ClaudeAppDirectoryAccess {
    static let shared = ClaudeAppDirectoryAccess()

    private let bookmarkKey = "claudeAppDirectoryBookmarkV1"
    private let lock = NSLock()
    private var granted: URL?
    private var restored = false

    static var isSandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }

    /// `~/Library/Application Support/Claude` of the person, outside any sandbox container.
    static var defaultDirectory: URL {
        var home = FileManager.default.homeDirectoryForCurrentUser.path
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir { home = String(cString: directory) }
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    }

    static var isAppInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClaudeAppSessionMirrorAdapter.bundleIdentifier) != nil
    }

    var rootDirectory: URL? {
        guard Self.isSandboxed else { return Self.defaultDirectory }
        lock.lock()
        defer { lock.unlock() }
        restoreIfNeeded()
        return granted
    }

    /// True when this build cannot read the Claude app until the person allows it.
    var needsAccess: Bool { Self.isSandboxed && rootDirectory == nil }

    @MainActor
    func requestAccess() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Show Claude app chats"
        panel.message = "Choose the Claude folder. cState only reads the chat list in it."
        panel.prompt = "Allow"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = Self.defaultDirectory
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let directory = panel.url,
              FileManager.default.fileExists(atPath: directory.appendingPathComponent("claude-code-sessions").path) else {
            return false
        }
        if let bookmark = try? directory.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        }
        lock.lock()
        defer { lock.unlock() }
        granted?.stopAccessingSecurityScopedResource()
        granted = directory.startAccessingSecurityScopedResource() ? directory : nil
        restored = true
        return granted != nil
    }

    private func restoreIfNeeded() {
        guard !restored else { return }
        restored = true
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var isStale = false
        guard let directory = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale),
              directory.startAccessingSecurityScopedResource() else {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            return
        }
        granted = directory
        if isStale, let fresh = try? directory.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
    }
}
