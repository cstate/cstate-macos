import Foundation

// The Inbox of this Mac: which chats and files show, in which group, and what the person did with them.
// It holds no views, so the rules can run in a test.

/// Why an item is in the Inbox. The order is the order of the groups on screen.
enum InboxKind: Int, CaseIterable {
    case question, failed, file, review, notice

    var title: String {
        switch self {
        case .question: "Questions"
        case .failed: "Stopped with a problem"
        case .file: "Sent to this Mac"
        case .review: "Ready to review"
        case .notice: "Good to know"
        }
    }
    /// A finished chat and a note can wait. The others need the person, so they count in the badge.
    var needsYou: Bool { self != .review && self != .notice }
}

struct InboxItem: Identifiable, Equatable {
    enum Content: Equatable { case chat(CodexThreadMirror), file(RemoteContextInboxItem), notice(AgentNotice) }
    let id: String
    let kind: InboxKind
    let content: Content
    let project: String?
    let date: Date
    /// The question, or what went wrong.
    let note: String
    /// The end of the turn this item is about. A later turn makes it a new item.
    let version: Date
    var isUnread: Bool
    var isDone: Bool
    var snoozedUntil: Date?

    var isActive: Bool { !isDone && snoozedUntil == nil }
}

/// What the person did with one item. It holds times only: no title and no text of a chat is saved.
struct InboxMark: Codable, Equatable {
    var version: Date
    /// Nil until the person opens or marks the item here. The app's own record counts then.
    var read: Bool?
    var done = false
    var until: Date?
}

/// The saved marks and the apps that are turned off.
struct InboxMarks: Equatable {
    private static let marksKey = "csInboxMarksV1"
    private static let hiddenKey = "csInboxHiddenAppsV1"
    private(set) var marks: [String: InboxMark] = [:]
    private(set) var hidden: Set<String> = []

    init() {}
    init(defaults: UserDefaults) {
        if let data = defaults.data(forKey: Self.marksKey), let saved = try? JSONDecoder().decode([String: InboxMark].self, from: data) { marks = saved }
        hidden = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
    }
    /// Marks of items that did not change for 60 days are dropped, except the ones still in the Inbox.
    func save(to defaults: UserDefaults, keeping ids: Set<String>, now: Date = Date()) {
        let kept = marks.filter { ids.contains($0.key) || now.timeIntervalSince($0.value.version) < 60 * 86_400 }
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: Self.marksKey) }
        defaults.set(hidden.sorted(), forKey: Self.hiddenKey)
    }

    /// The mark of this turn. A mark of an earlier turn does not count.
    func mark(_ id: String, version: Date) -> InboxMark? {
        guard let mark = marks[id], abs(mark.version.timeIntervalSince(version)) < 1 else { return nil }
        return mark
    }
    mutating func edit(_ item: InboxItem, _ change: (inout InboxMark) -> Void) {
        var mark = mark(item.id, version: item.version) ?? InboxMark(version: item.version)
        change(&mark)
        marks[item.id] = mark
    }
    mutating func toggle(app: String) { if hidden.remove(app) == nil { hidden.insert(app) } }
}

enum InboxRules {
    /// A chat that stopped longer ago than this is history. An open question stays until it is answered or marked as done.
    static let recent: TimeInterval = 3 * 86_400

    static func items(threads: [CodexThreadMirror], files: [RemoteContextInboxItem], notices: [AgentNotice] = [], marks: InboxMarks, project: (CodexThreadMirror) -> String, now: Date) -> [InboxItem] {
        let chats = threads.compactMap { thread -> InboxItem? in
            guard !thread.isArchived, !marks.hidden.contains(thread.source.rawValue), let kind = kind(of: thread, now: now) else { return nil }
            let version = thread.completedAt ?? thread.updatedAt
            // Claude saves when a chat was last on screen. Codex saves no such time.
            let seen = thread.seenAt.map { $0 >= version } ?? false
            return item(thread.source.rawValue + ":" + thread.id, kind, .chat(thread), project: project(thread), date: version, note: note(of: thread, kind: kind), seen: seen, marks: marks, now: now)
        }
        let received = files.map { file in
            item("file:" + file.id.uuidString, .file, .file(file), project: nil, date: file.receivedAt, note: ByteCountFormatter.string(fromByteCount: file.byteCount, countStyle: .file), seen: false, marks: marks, now: now)
        }
        let told = notices.filter { now.timeIntervalSince($0.date) < recent }.map { notice in
            item("notice:" + notice.id, .notice, .notice(notice), project: nil, date: notice.date, note: notice.message, seen: false, marks: marks, now: now)
        }
        return (chats + received + told).sorted { $0.kind == $1.kind ? $0.date > $1.date : $0.kind.rawValue < $1.kind.rawValue }
    }

    static func kind(of thread: CodexThreadMirror, now: Date) -> InboxKind? {
        if thread.question != nil { return .question }
        guard now.timeIntervalSince(thread.updatedAt) < recent else { return nil }
        switch thread.remoteWorkState(now: now) {
        case .failed, .rateLimited: return .failed
        // Codex reports a busy provider as waiting, with an error code. That is a problem, not a question.
        case .waiting, .blocked: return thread.latestTurnErrorCode == nil ? .question : .failed
        case .reviewReady: return .review
        case .active, .stalled, .stopped, .finished, .unknown: return nil
        }
    }

    static func note(of thread: CodexThreadMirror, kind: InboxKind) -> String { plain(rawNote(of: thread, kind: kind)) }

    private static let marks = [(#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"(?m)^\s*(#{1,6}|>|[-*+])\s+"#, ""), (#"\*\*|`"#, "")]
        .compactMap { rule in (try? NSRegularExpression(pattern: rule.0)).map { ($0, rule.1) } }
    /// The words without Markdown marks, on one line.
    static func plain(_ text: String) -> String {
        var text = text
        for (mark, plain) in marks { text = mark.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: plain) }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func rawNote(of thread: CodexThreadMirror, kind: InboxKind) -> String {
        if let asked = thread.question?.summary ?? thread.needsAction { return asked }
        if let problem = thread.remoteWorkNote { return problem }
        switch kind {
        case .question: return "\(thread.source.appName) waits for you"
        case .failed: return "The last turn failed"
        case .review, .file, .notice: return thread.source == .claudeApp && !thread.preview.isEmpty ? thread.preview : "Finished"
        }
    }

    private static func item(_ id: String, _ kind: InboxKind, _ content: InboxItem.Content, project: String?, date: Date, note: String, seen: Bool, marks: InboxMarks, now: Date) -> InboxItem {
        let mark = marks.mark(id, version: date)
        let until = mark?.until
        // A snooze that ended brings the item back as unread.
        let woke = until.map { $0 <= now } ?? false
        return InboxItem(id: id, kind: kind, content: content, project: project, date: date, note: note, version: date,
                         isUnread: woke || !(mark?.read ?? seen), isDone: mark?.done ?? false, snoozedUntil: woke ? nil : until)
    }

    /// The items of one view. A done or snoozed item shows in All only.
    static func shown(_ items: [InboxItem], view: CSInboxView, project: String?) -> [InboxItem] {
        items.filter { item in
            guard project == nil || item.project == project else { return false }
            switch view {
            case .needsYou: return item.isActive && item.kind.needsYou
            case .unread: return item.isActive && item.isUnread
            case .all: return true
            }
        }
    }
    /// The items of the floating panel. Its tab and its pill count these rows.
    static func panel(_ items: [InboxItem], _ show: CSPanelLayout.InboxShow) -> [InboxItem] {
        items.filter { item in
            guard item.isActive else { return false }
            switch show {
            case .unreadNeedsYou: return item.isUnread && item.kind.needsYou
            case .needsYou: return item.kind.needsYou
            case .unread: return item.isUnread
            }
        }
    }
    /// The number in the sidebar: unread items that need the person.
    static func badge(_ items: [InboxItem]) -> Int { items.filter { $0.isActive && $0.isUnread && $0.kind.needsYou }.count }
}
