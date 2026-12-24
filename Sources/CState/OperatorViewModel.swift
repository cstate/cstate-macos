import AppKit
import SwiftUI

// What the panes of this Mac read: the machine, its agents, their chats and skills, and the actions on them.
// The AI pane, the Inbox, This Mac and the floating panel share one `OperatorViewModel`.

struct OperatorMachineSnapshot: Equatable {
    let name: String
    let batteryPercent: Double?
    let powerSource: String
    let estimatedWatts: Double?
    let isCharging: Bool
    let chargingWatts: Double?
    let thermalState: String
    let temperatureCelsius: Double?
    let isKeepingAwake: Bool
    let keepsDisplayAwake: Bool
    let keepDisplayAwakePreference: Bool
    let awakeMode: String
    let awakeModeRaw: String
    let displayAsleep: Bool
    let coolingProfile: String?
    let availableCoolingProfiles: [String]
    let coolingState: String?
    let coolingMessage: String?
    let fanCount: Int
    let activeFanRPM: Int?
    let lidSafetyMessage: String
    let manualSessionEndsAt: Date?
    var awake = AwakeStatus()
}

struct OperatorAutomationSnapshot: Equatable {
    let keepsAwakeForAgents: Bool
    let wakeDisplayWhenFinished: Bool
    let finishAction: String?
    let activeAgentCount: Int
    let activeSessionCount: Int
    let agentNames: [String]
    let triggersEnabled: Bool
    let historyEnabled: Bool
}

struct OperatorActionHandlers {
    let connectCodex: () -> Void
    let toggleManualAwake: () -> Void
    let chooseAwake: (AwakeChoice) -> Void
    let sleepDisplay: () -> Void
    let toggleAgentAwake: () -> Void
    let toggleWakeWhenFinished: () -> Void
    let toggleSleepWhenFinished: () -> Void
    let toggleShutdownWhenFinished: () -> Void
    let toggleKeepDisplayAwake: () -> Void
    let setAwakeMode: (String) -> Void
    let setCoolingProfile: (String) -> Void
    let toggleAgentTriggers: () -> Void
    let toggleHistory: () -> Void
    let showSettings: () -> Void
}

struct OperatorWindowSnapshot: Equatable {
    let refreshedAt: Date?
    let adapterSnapshots: [OperatorAdapterSnapshot]
    let sessions: [OperatorSession]
    let codexThreads: [CodexThreadMirror]
    let threadWorkflowLanes: [String: String]
    let skills: [OperatorSkillRecord]
    let machine: OperatorMachineSnapshot
    let automations: OperatorAutomationSnapshot
    let persistenceError: String?

    static let empty = OperatorWindowSnapshot(
        refreshedAt: nil,
        adapterSnapshots: [],
        sessions: [],
        codexThreads: [],
        threadWorkflowLanes: [:],
        skills: [],
        machine: OperatorMachineSnapshot(
            name: "This Mac",
            batteryPercent: nil,
            powerSource: "Unknown",
            estimatedWatts: nil,
            isCharging: false,
            chargingWatts: nil,
            thermalState: "unknown",
            temperatureCelsius: nil,
            isKeepingAwake: false,
            keepsDisplayAwake: false,
            keepDisplayAwakePreference: false,
            awakeMode: "Prevent sleep",
            awakeModeRaw: "preventSleep",
            displayAsleep: false,
            coolingProfile: nil,
            availableCoolingProfiles: [],
            coolingState: nil,
            coolingMessage: nil,
            fanCount: 0,
            activeFanRPM: nil,
            lidSafetyMessage: "Checking safety",
            manualSessionEndsAt: nil
        ),
        automations: OperatorAutomationSnapshot(
            keepsAwakeForAgents: false,
            wakeDisplayWhenFinished: false,
            finishAction: nil,
            activeAgentCount: 0,
            activeSessionCount: 0,
            agentNames: [],
            triggersEnabled: false,
            historyEnabled: false
        ),
        persistenceError: nil
    )
}

@MainActor
final class OperatorViewModel: ObservableObject {
    enum SessionScope: String, CaseIterable, Identifiable {
        case live = "Live"
        case recent = "Recent"

        var id: String { rawValue }
    }

    enum BoardGrouping: String, CaseIterable, Identifiable {
        case status = "Status"
        /// The sidebar sections of each app: Codex sections, then Claude app sections.
        case codexSection = "Sections"
        case workflow = "Workflow"

        var id: String { rawValue }
    }

    @Published private(set) var snapshot: OperatorWindowSnapshot
    @Published var search = ""
    @Published var favouritesOnly = false
    @Published var selectedSourceGroup = "All sources"
    @Published var selectedTag = "All tags"
    @Published var selectedSkillID: String?
    @Published var tagDraft = ""
    @Published var sessionScope: SessionScope = .live
    @Published var selectedHarness = "All harnesses"
    @Published var selectedProject = "All projects"
    @Published var selectedDirectory = "All folders"
    @Published var selectedBoardStatus = "All statuses"
    @Published var pinnedThreadsOnly = false
    @Published var includesArchivedThreads = false
    @Published var selectedCodexThread: CodexThreadMirror?
    /// Codex sidebar sections are the default board because they are the
    /// user's intentional organization. Lifecycle status remains an optional
    /// operational view rather than replacing that structure.
    @Published var boardGrouping: BoardGrouping = UserDefaults.standard.string(forKey: "csBoardGroupingV1").flatMap(BoardGrouping.init) ?? .codexSection {
        didSet { UserDefaults.standard.set(boardGrouping.rawValue, forKey: "csBoardGroupingV1") }
    }
    @Published var collapsedBoardLanes: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "csBoardCollapsedV1") ?? []) {
        didSet { UserDefaults.standard.set(collapsedBoardLanes.sorted(), forKey: "csBoardCollapsedV1") }
    }
    @Published private(set) var boardMoveIssue: String?
    private var pendingSectionLanes: [String: String] = [:]

    private let snapshotProvider: () -> OperatorWindowSnapshot
    private let refreshAction: () -> Void
    private let setFavourite: (Bool, String) throws -> Void
    private let replaceTags: ([String], String) throws -> Void
    private let recordUse: (SkillUseEvent) throws -> Void
    private let setThreadWorkflowLane: (String, String) throws -> Void
    private let moveCodexThread: (String, String?) throws -> Void
    let actions: OperatorActionHandlers

    init(
        snapshotProvider: @escaping () -> OperatorWindowSnapshot,
        refreshAction: @escaping () -> Void,
        setFavourite: @escaping (Bool, String) throws -> Void,
        replaceTags: @escaping ([String], String) throws -> Void,
        recordUse: @escaping (SkillUseEvent) throws -> Void,
        setThreadWorkflowLane: @escaping (String, String) throws -> Void,
        moveCodexThread: @escaping (String, String?) throws -> Void,
        actions: OperatorActionHandlers
    ) {
        self.snapshotProvider = snapshotProvider
        self.refreshAction = refreshAction
        self.setFavourite = setFavourite
        self.replaceTags = replaceTags
        self.recordUse = recordUse
        self.setThreadWorkflowLane = setThreadWorkflowLane
        self.moveCodexThread = moveCodexThread
        self.actions = actions
        snapshot = snapshotProvider()
    }

    var activeSessions: [OperatorSession] {
        snapshot.sessions.filter { $0.state == .running }
    }

    var recentSessions: [OperatorSession] {
        snapshot.sessions.sorted {
            ($0.lastActivityAt ?? $0.startedAt) > ($1.lastActivityAt ?? $1.startedAt)
        }
    }

    var displayedSessions: [OperatorSession] {
        sessionScope == .live ? activeSessions : recentSessions
    }

    func codexThread(for session: OperatorSession) -> CodexThreadMirror? {
        guard session.harnessID == "codex" else { return nil }
        return snapshot.codexThreads.first { $0.id == session.id }
    }

    var boardHarnesses: [String] {
        let others = [BoardChatSource.claudeApp, .openCode].filter { source in snapshot.codexThreads.contains { $0.source == source } }
        return ["All harnesses", BoardChatSource.codex.appName] + others.map(\.appName)
    }

    var boardProjects: [String] {
        ["All projects"] + Array(Set(snapshot.codexThreads.map(boardProjectName))).sorted()
    }

    var boardDirectories: [String] {
        ["All folders"] + Array(Set(snapshot.codexThreads.map(boardDirectoryName))).sorted()
    }

    private var boardStatusCandidates: [CodexThreadMirror] {
        snapshot.codexThreads
            .filter { includesArchivedThreads || !$0.isArchived }
            .filter { selectedHarness == "All harnesses" || selectedHarness == $0.source.appName }
            .filter { selectedProject == "All projects" || boardProjectName($0) == selectedProject }
            .filter { selectedDirectory == "All folders" || boardDirectoryName($0) == selectedDirectory }
            .filter { !pinnedThreadsOnly || $0.isPinned }
    }

    var boardStatuses: [String] {
        ["All statuses"] + boardStateOrder.map(\.title)
            .filter { title in boardStatusCandidates.contains { workState(for: $0).title == title } }
    }

    var boardThreads: [CodexThreadMirror] {
        boardStatusCandidates
            .filter { selectedBoardStatus == "All statuses" || workState(for: $0).title == selectedBoardStatus }
            .sorted {
                if $0.boardLane != $1.boardLane { return $0.boardLane == "No section" }
                if $0.sectionPosition != $1.sectionPosition { return ($0.sectionPosition ?? Int.max) < ($1.sectionPosition ?? Int.max) }
                return $0.updatedAt > $1.updatedAt
            }
    }

    var boardLanes: [String] {
        switch boardGrouping {
        case .status:
            let used = Set(boardThreads.map { boardLane(for: $0) })
            return boardStateOrder.map(\.title).filter(used.contains)
        case .workflow:
            // Empty lanes stay, so a chat can be dropped on them.
            return workflowLanes
        case .codexSection:
            return lanesForCodexSections
        }
    }

    /// Codex sections keep their order. Claude app sections follow, in the
    /// order of the Claude app's sidebar. "No section" stays last.
    private var lanesForCodexSections: [String] {
        let threads = boardThreads
        let lanes = Array(Set(threads.map { boardLane(for: $0) }))
        // The first chat of each section says where it stands.
        var codex: [String: Int] = [:], other: [String: Int] = [:]
        for thread in threads {
            if thread.source == .codex, codex[thread.boardLane] == nil { codex[thread.boardLane] = thread.sectionPosition ?? Int.max }
            if other[thread.boardLane] == nil { other[thread.boardLane] = thread.sectionOrder ?? Int.max }
        }
        func place(_ lane: String) -> (Int, Int) { codex[lane].map { (0, $0) } ?? (1, other[lane] ?? Int.max) }
        return lanes.sorted { leftLane, rightLane in
            if leftLane == "No section" { return false }
            if rightLane == "No section" { return true }
            let left = place(leftLane), right = place(rightLane)
            if left != right { return left < right }
            return leftLane.localizedCaseInsensitiveCompare(rightLane) == .orderedAscending
        }
    }

    var workflowLanes: [String] {
        ["Inbox", "Planned", "Doing", "Waiting", "Done"]
    }

    var boardStateOrder: [CompanionWorkState] {
        [.active, .waiting, .rateLimited, .failed, .stopped, .finished, .unknown]
    }

    func workState(for thread: CodexThreadMirror) -> CompanionWorkState {
        thread.remoteWorkState(now: snapshot.refreshedAt ?? Date())
    }

    func workState(for session: OperatorSession) -> CompanionWorkState {
        session.remoteWorkState(now: snapshot.refreshedAt ?? Date())
    }

    func boardLane(for thread: CodexThreadMirror) -> String {
        switch boardGrouping {
        case .status: workState(for: thread).title
        case .codexSection: pendingSectionLanes[thread.id] ?? thread.boardLane
        case .workflow: snapshot.threadWorkflowLanes[thread.id] ?? "Inbox"
        }
    }

    /// The Codex section behind a lane. Claude app sections never qualify.
    func sectionID(for lane: String) -> String? {
        boardThreads.first { $0.source == .codex && boardLane(for: $0) == lane }?.sectionID
    }

    func moveToCodexSection(_ lane: String, thread: CodexThreadMirror) {
        guard boardGrouping == .codexSection else { return }
        // The Claude app keeps its sections in storage it holds open, so cState only reads them.
        guard thread.source.allowsSectionMoves else {
            if boardLane(for: thread) != lane {
                boardMoveIssue = "Claude app chats move only in the Claude app. cState shows its sections but cannot change them."
            }
            return
        }
        guard lane == "No section" || boardThreads.contains(where: { $0.source == .codex && boardLane(for: $0) == lane }) else {
            boardMoveIssue = "\(lane) is a section of the Claude app. Codex chats move only between Codex sections."
            return
        }
        let targetSectionID = sectionID(for: lane)
        do {
            try moveCodexThread(thread.id, targetSectionID)
            pendingSectionLanes[thread.id] = lane
            boardMoveIssue = nil
            refreshAction()
        } catch {
            boardMoveIssue = error.localizedDescription
        }
    }

    func moveDroppedThread(_ threadID: String, toCodexSectionLane lane: String) {
        guard let thread = snapshot.codexThreads.first(where: { $0.id == threadID }) else { return }
        moveToCodexSection(lane, thread: thread)
    }

    /// A card was dropped on a column of the board.
    func dropThread(_ threadID: String, onLane lane: String) {
        guard boardGrouping == .workflow else { moveDroppedThread(threadID, toCodexSectionLane: lane); return }
        guard workflowLanes.contains(lane), let thread = snapshot.codexThreads.first(where: { $0.id == threadID }) else { return }
        moveToWorkflowLane(lane, thread: thread)
    }

    func toggleCollapsedBoardLane(_ lane: String) {
        if collapsedBoardLanes.contains(lane) {
            collapsedBoardLanes.remove(lane)
        } else {
            collapsedBoardLanes.insert(lane)
        }
    }

    /// Opens a chat in the app that keeps it. The Claude app opens the session
    /// itself through its `claude://` link.
    func openInApp(_ thread: CodexThreadMirror) {
        switch thread.source {
        case .codex: openInCodex(thread)
        case .claudeApp: ClaudeAppSessionMirrorAdapter.open(sessionID: thread.id)
        case .openCode:
            guard OpenCodeChats.isSession(thread.id), let program = CStateAgentLauncher.executable("opencode") else { return }
            try? CStateAgentLauncher.open(program, ["--session", thread.id], directory: URL(fileURLWithPath: thread.cwd, isDirectory: true))
        }
    }

    /// The board can read Claude app chats only after the person allows it in
    /// the sandboxed build. The direct build reads them in place.
    var claudeAppNeedsAccess: Bool {
        ClaudeAppDirectoryAccess.shared.needsAccess && ClaudeAppDirectoryAccess.isAppInstalled
    }

    func allowClaudeApp() {
        guard ClaudeAppDirectoryAccess.shared.requestAccess() else { return }
        refresh()
    }

    /// Opens one chat through the link the Codex app itself uses. Without the link its app only comes forward.
    private func openInCodex(_ thread: CodexThreadMirror) {
        let bundle = "com.openai.codex"
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        if UUID(uuidString: thread.id) != nil, let url = URL(string: "codex://threads/" + thread.id) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func moveToWorkflowLane(_ lane: String, thread: CodexThreadMirror) {
        try? setThreadWorkflowLane(lane, thread.id)
        snapshot = snapshotProvider()
    }

    func boardProjectName(_ thread: CodexThreadMirror) -> String {
        if let projectName = thread.projectName, !projectName.isEmpty { return projectName }
        let path = thread.cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return "No project" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    func boardDirectoryName(_ thread: CodexThreadMirror) -> String {
        let path = thread.cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return "No folder" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    var displayedSkills: [OperatorSkillRecord] {
        snapshot.skills.filter { record in
            (!favouritesOnly || record.metadata.isFavourite)
                && (selectedSourceGroup == "All sources" || record.skill.sourceGroup == selectedSourceGroup)
                && (selectedTag == "All tags" || record.metadata.tags.contains(selectedTag))
                && (search.isEmpty || record.skill.name.localizedCaseInsensitiveContains(search)
                    || record.metadata.tags.contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    var sourceGroups: [String] {
        ["All sources"] + Array(Set(snapshot.skills.map(\.skill.sourceGroup))).sorted()
    }

    var tags: [String] {
        ["All tags"] + Array(Set(snapshot.skills.flatMap(\.metadata.tags))).sorted()
    }

    var selectedSkill: OperatorSkillRecord? {
        snapshot.skills.first { $0.id == selectedSkillID }
    }

    func refresh() {
        refreshAction()
        snapshot = snapshotProvider()
        if selectedSkillID != nil, selectedSkill == nil { selectedSkillID = nil }
    }

    func perform(_ action: () -> Void) {
        action()
        snapshot = snapshotProvider()
    }

    func reloadAfterBackgroundRefresh() {
        snapshot = snapshotProvider()
        pendingSectionLanes = pendingSectionLanes.filter { threadID, lane in
            snapshot.codexThreads.first { $0.id == threadID }?.boardLane != lane
        }
    }

    func toggleFavourite(_ record: OperatorSkillRecord) {
        try? setFavourite(!record.metadata.isFavourite, record.id)
        snapshot = snapshotProvider()
    }

    func saveTags(for record: OperatorSkillRecord) {
        let tags = tagDraft.split(separator: ",").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try? replaceTags(tags, record.id)
        snapshot = snapshotProvider()
        tagDraft = selectedSkill?.metadata.tags.joined(separator: ", ") ?? ""
    }

    func select(_ record: OperatorSkillRecord) {
        selectedSkillID = record.id
        tagDraft = record.metadata.tags.joined(separator: ", ")
    }

    func copy(_ record: OperatorSkillRecord) {
        guard let text = try? String(contentsOf: record.skill.sourceURL, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        recordUse(for: record)
    }

    func reveal(_ record: OperatorSkillRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([record.skill.sourceURL])
        recordUse(for: record)
    }

    func export(_ record: OperatorSkillRecord) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = record.skill.sourceURL.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try FileManager.default.copyItem(at: record.skill.sourceURL, to: destination)
            recordUse(for: record)
        } catch {
            NSSound.beep()
        }
    }

    func share(_ record: OperatorSkillRecord) {
        guard let window = NSApp.keyWindow else { return }
        let picker = NSSharingServicePicker(items: [record.skill.sourceURL])
        picker.show(relativeTo: .zero, of: window.contentView ?? NSView(), preferredEdge: .minY)
        recordUse(for: record)
    }

    private func recordUse(for record: OperatorSkillRecord) {
        try? recordUse(SkillUseEvent(
            id: UUID().uuidString,
            skillID: record.id,
            sessionID: activeSessions.first?.id,
            harnessID: activeSessions.first?.harnessID,
            occurredAt: Date()
        ))
        snapshot = snapshotProvider()
    }
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    return total >= 3_600 ? "\(total / 3_600)h \((total % 3_600) / 60)m" : "\(total / 60)m"
}

func lastActivityText(_ session: OperatorSession) -> String {
    let date = session.lastActivityAt ?? session.endedAt ?? session.startedAt
    let seconds = max(0, Date().timeIntervalSince(date))
    if seconds < 60 { return "now" }
    if seconds < 3_600 { return "\(Int(seconds / 60))m ago" }
    if seconds < 86_400 { return "\(Int(seconds / 3_600))h ago" }
    return "\(Int(seconds / 86_400))d ago"
}

func relativeTime(_ date: Date) -> String {
    guard date != .distantPast else { return "—" }
    let seconds = max(0, Date().timeIntervalSince(date))
    if seconds < 60 { return "now" }
    if seconds < 3_600 { return "\(Int(seconds / 60))m" }
    if seconds < 86_400 { return "\(Int(seconds / 3_600))h" }
    return "\(Int(seconds / 86_400))d"
}
