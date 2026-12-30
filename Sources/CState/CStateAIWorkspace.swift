import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The AI pane of the main window: the agents that run on this Mac, their sessions, the board of Codex and Claude app chats and the automation.
// It uses the kit of the other panes: flat rows on the page margin, grey section titles, 28 pt controls.

struct OperatorAIWorkspace: View {
    @ObservedObject var viewModel: OperatorViewModel
    /// When the agents of this Mac worked.
    var history: InsightsViewModel? = nil
    @AppStorage("csAITabV1") private var stored = "agents"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tabs: [(id: String, title: String)] = [("agents", "Agents"), ("usage", "Usage"), ("sessions", "Sessions"), ("board", "Board"), ("automation", "Automation")]
    private var tab: String { Self.tabs.contains { $0.id == stored } ? stored : "agents" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSegmented(options: Self.tabs, selection: Binding(get: { tab }, set: { stored = $0 }))
                .padding(.horizontal, CSMac.margin).padding(.top, 4).padding(.bottom, 12)
            ZStack(alignment: .topLeading) {
                switch tab {
                case "usage": AIUsage(viewModel: viewModel).transition(.csMacSwap)
                case "sessions": AISessions(viewModel: viewModel).transition(.csMacSwap)
                case "board": AIBoard(viewModel: viewModel).transition(.csMacSwap)
                case "automation": AIAutomation(viewModel: viewModel).transition(.csMacSwap)
                default: AIAgents(viewModel: viewModel, history: history) { stored = "sessions" }.transition(.csMacSwap)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: tab)
        }
        .background(CSMac.page)
        .agentChatSide(viewModel)
    }
}

/// A scrolling page on the margin of the other panes. A wide pane shows its rows side by side.
struct AIPage<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, CSMac.margin).padding(.bottom, 24).frame(maxWidth: CSMacColumns.maxPage, alignment: .leading).frame(maxWidth: .infinity)
        }.modifier(CSMacAcross())
    }
}

/// The tone of a work state. Colors stand for a status only.
func aiTone(_ state: CompanionWorkState) -> CSTone {
    switch state {
    case .active: .ember
    case .waiting, .rateLimited, .stalled, .blocked: .amber
    case .failed: .red
    case .finished, .reviewReady: .green
    case .stopped, .unknown: .grey
    }
}

/// The text of a chat without the context blocks an agent adds in angle brackets. Those are not what the person wrote.
/// The board asks for each card each time it draws, so the answers are kept.
@MainActor func aiPreview(_ text: String) -> String {
    if let known = aiPreviews[text] { return known }
    if aiPreviews.count > 1_000 { aiPreviews = [:] }
    let new = aiCleaned(text)
    aiPreviews[text] = new
    return new
}
@MainActor private var aiPreviews: [String: String] = [:]
private func aiCleaned(_ text: String) -> String {
    var s = text.replacingOccurrences(of: "<([a-zA-Z][\\w-]*)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: .regularExpression)
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    // A block that was cut before its end has no closing tag. Nothing after it is the person's text.
    if let open = s.range(of: "<[a-zA-Z][\\w-]*[^>]*>", options: .regularExpression) { s = String(s[..<open.lowerBound]) }
    return s.split(whereSeparator: \.isWhitespace).filter { !$0.allSatisfy { $0 == "#" } }.joined(separator: " ")
}

// MARK: Agents

/// A green dot that breathes while an agent runs. With reduced motion it stays still; the word "Running" carries the state too.
private struct AIRunningDot: View {
    @CSScale private var scale
    private struct Ring: View {
        @State private var pulse = false
        var body: some View {
            Circle().fill(CSTone.green.fill.opacity(0.35)).scaleEffect(pulse ? 2.2 : 1).opacity(pulse ? 0 : 1)
                .onAppear { withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true } }
        }
    }
    var body: some View {
        ZStack {
            CSMacEndless { Ring() }.frame(width: 8 * scale, height: 8 * scale)
            Circle().fill(CSTone.green.fill).frame(width: 8 * scale, height: 8 * scale)
        }
        .frame(width: 18 * scale, height: 18 * scale)
        .accessibilityHidden(true)
    }
}

private struct AIAgents: View {
    @ObservedObject var viewModel: OperatorViewModel
    let history: InsightsViewModel?
    let showSessions: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var installed: Set<String> = AgentInstallScan.cached

    /// One agent of the list: an agent that runs now, is installed, or has a history cState reads.
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        let running: Bool
        let sessions: Int
        let note: String?
        /// The App Store build reads the history of Codex only after the person picks its folder.
        let needsFolder: Bool
    }

    private var rows: [Row] {
        let running = Set(viewModel.snapshot.automations.agentNames)
        let adapters = Dictionary(viewModel.snapshot.adapterSnapshots.map { ($0.harnessID, $0) }, uniquingKeysWith: { a, _ in a })
        let live = Dictionary(grouping: viewModel.activeSessions, by: \.harnessID).mapValues(\.count)
        let awakeNote = AgentAwake(viewModel.snapshot).agent
        var list: [Row] = AgentTracker.supportedAgents.compactMap { agent in
            let adapter = adapters[agent.id]
            let reads = adapter?.availability == .available
            let needsFolder = adapter?.availability == .permissionRequired
            let isRunning = running.contains(agent.name)
            guard isRunning || installed.contains(agent.id) || reads || needsFolder else { return nil }
            let sessions = live[agent.id] ?? 0
            let note: String? = needsFolder ? "Add its folder to see chats and sessions"
                : isRunning ? (sessions > 0 ? (sessions == 1 ? "1 live session" : "\(sessions) live sessions") : awakeNote)
                : reads ? "Shows its sessions and chats" : "Shows here when it runs"
            return Row(id: agent.id, name: agent.name, running: isRunning, sessions: sessions, note: note, needsFolder: needsFolder)
        }
        // A running agent that cState knows by name only.
        for name in running where !list.contains(where: { $0.name == name }) {
            list.append(Row(id: name.lowercased(), name: name, running: true, sessions: 0, note: awakeNote, needsFolder: false))
        }
        return list.sorted { ($0.running ? 0 : 1, $0.needsFolder ? 1 : 0) < ($1.running ? 0 : 1, $1.needsFolder ? 1 : 0) }
    }

    var body: some View {
        let rows = self.rows
        let sessions = viewModel.activeSessions.count
        let others = AgentTracker.supportedAgents.filter { agent in !rows.contains { $0.id == agent.id } }
        Group {
            if rows.isEmpty && viewModel.snapshot.refreshedAt != nil {
                CSMacEmpty(icon: "robot", title: "No agents on this Mac yet", text: "Install a coding agent and start it. cState finds it, shows its work and keeps the Mac awake for it.", behind: ["terminal-window", "chat-circle-text"]) {
                    AIAgentStrip(agents: Array(AgentTracker.supportedAgents.prefix(8))).frame(maxWidth: 440)
                }.padding(.horizontal, CSMac.margin).padding(.bottom, 40).frame(maxHeight: .infinity)
            } else {
                AIPage {
                    AgentNoticeOffer()
                    HStack(alignment: .firstTextBaseline) {
                        CSMacSection("On this Mac", first: true)
                        Spacer(minLength: 8)
                        if let date = viewModel.snapshot.refreshedAt {
                            Text("Checked \(date, style: .relative) ago").csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit()
                        }
                    }
                    if rows.isEmpty { CSMacSkeleton(text: "Looking for agents", rows: 4, tile: 20, height: 50) } else {
                        VStack(spacing: 0) {
                            CSMacRows(data: rows) { row in AIAgentRow(row: row) { viewModel.actions.connectCodex() } }
                            CSMacGrid {
                                VStack(spacing: 0) {
                                    CSMacLine()
                                    CSMacSwitchRow(title: "Keep this Mac awake while agents work", note: AgentAwake(viewModel.snapshot).note, icon: "laptop", isOn: viewModel.snapshot.automations.keepsAwakeForAgents) { viewModel.perform(viewModel.actions.toggleAgentAwake) }
                                }
                            }
                            if sessions > 0 {
                                CSMacGrid {
                                    VStack(spacing: 0) {
                                        CSMacLine()
                                        Button(action: showSessions) {
                                            CSMacItem(sessions == 1 ? "1 live session" : "\(sessions) live sessions", chevron: true) { CSIcon("list-bullets", size: 20).foregroundStyle(CSMac.icon) }
                                        }.buttonStyle(CSMacRowStyle())
                                    }
                                }
                            }
                        }
                        .animation(reduceMotion ? nil : CSMac.ease(0.22), value: rows)
                    }
                    if let history {
                        CSMacSection("Activity")
                        AgentHistory(model: history)
                    }
                    if CStateAgentLauncher.canStart {
                        CSMacSection("Start an agent")
                        AgentRoomLine()
                        AgentStart().frame(maxWidth: CSMacColumns.maxColumn, alignment: .leading)
                    }
                    if !others.isEmpty {
                        CSMacSection("Also works with")
                        AIAgentStrip(agents: others)
                        Text("cState finds an agent by itself once it is installed.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
                    }
                }
            }
        }
        .task { installed = await AgentInstallScan.installedIDs() }
    }
}

/// What the work of agents does to the sleep of this Mac, in words that follow the real state.
struct AgentAwake {
    /// The person wants the Mac awake for its agents.
    var isOn: Bool
    /// Something keeps the Mac awake now: an agent, a time that was set, or another choice.
    var isAwake: Bool
    var isLaptop: Bool
    /// The mode for a closed lid is on, and its rules allow it now.
    var lidCanClose: Bool
    var lidNeedsPower: Bool

    /// Under the name of an agent that runs.
    var agent: String {
        if isOn { return isAwake ? "Keeps this Mac awake while it works" : "This Mac can sleep while it works" }
        return isAwake ? "This Mac is awake now, but not because of its agents" : "This Mac can sleep while it works"
    }
    /// Beside the switch. An idle Mac stays awake on battery too. A closed lid is another matter.
    var note: String {
        guard isOn else { return isAwake ? "Something else keeps it awake now. After that, it can sleep in the middle of their work." : "Off, so this Mac can sleep in the middle of their work" }
        guard isLaptop else { return "It can sleep again when they finish" }
        if lidCanClose { return lidNeedsPower ? "On battery too. With the lid closed, only while it is plugged in." : "On battery too, and with the lid closed until the battery is low" }
        return "On battery too. When you close the lid, it sleeps as usual."
    }
}
extension AgentAwake {
    private static var needsPower: Bool { UserDefaults.standard.object(forKey: CStatePreferenceKey.lidClosedRequiresExternalPower) as? Bool ?? true }
    init(_ snapshot: OperatorWindowSnapshot) {
        let machine = snapshot.machine
        self.init(isOn: snapshot.automations.keepsAwakeForAgents, isAwake: machine.isKeepingAwake, isLaptop: machine.batteryPercent != nil, lidCanClose: machine.awakeModeRaw == KeepAwakeMode.lidClosed.rawValue, lidNeedsPower: Self.needsPower)
    }
    /// For the walkthrough, which has no readings of the Mac yet.
    static func firstRun(isOn: Bool) -> AgentAwake {
        AgentAwake(isOn: isOn, isAwake: false, isLaptop: IOKitPowerTelemetryProvider().read(at: Date(), watts: false).batteryPercent != nil,
                   lidCanClose: UserDefaults.standard.string(forKey: "awakeMode") == KeepAwakeMode.lidClosed.rawValue, lidNeedsPower: needsPower)
    }
}

/// One agent: its logo, its name, what cState sees of it, and the one action it needs.
private struct AIAgentRow: View {
    let row: AIAgents.Row
    let addFolder: () -> Void
    var body: some View {
        CSMacItem(title: row.name, note: row.note) {
            CSAgentMark(id: row.id, size: 20)
        } trail: {
            if row.needsFolder {
                Button(action: addFolder) { CSLabel("Add", icon: "plus") }.csButton()
                    .help("Pick the .codex folder in your home folder")
            } else if row.running {
                HStack(spacing: 4) {
                    AIRunningDot()
                    Text("Running").csFont(.callout, .semibold).foregroundStyle(CSTone.green.text)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Small logos of agents, in a row that wraps. Each names its agent on hover and to VoiceOver.
private struct AIAgentStrip: View {
    let agents: [AgentDefinition]
    var body: some View {
        SecurityWrap(spacing: 6) {
            ForEach(agents, id: \.id) { agent in
                HStack(spacing: 6) {
                    CSAgentMark(id: agent.id, size: 14)
                    Text(agent.name).csFont(.callout).lineLimit(1)
                }
                .foregroundStyle(CSColor.secondary)
                .padding(.horizontal, 9).csHeight(26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(CSMac.fill))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: Sessions

/// The history can hold thousands of sessions, so its rows load as they scroll in.
private struct AISessionGrid<Content: View>: View {
    @Environment(\.csMacAcross) private var across
    @ViewBuilder var content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: CSMacColumns.gap, alignment: .top), count: across), spacing: 0) { content }
    }
}

private struct AISessions: View {
    @ObservedObject var viewModel: OperatorViewModel

    var body: some View {
        let list = viewModel.displayedSessions
        let live = viewModel.sessionScope == .live
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CSMacSegmented(options: OperatorViewModel.SessionScope.allCases.map { ($0.rawValue, $0.rawValue) },
                               selection: Binding(get: { viewModel.sessionScope.rawValue }, set: { viewModel.sessionScope = OperatorViewModel.SessionScope(rawValue: $0) ?? .live }))
                Spacer(minLength: 8)
                if !list.isEmpty { Text(list.count == 1 ? "1 session" : "\(list.count) sessions").csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit() }
            }.padding(.horizontal, CSMac.margin).padding(.bottom, 10)
            if list.isEmpty && viewModel.snapshot.refreshedAt == nil {
                // The first read is not done, so an empty list says nothing yet.
                CSMacSkeleton(text: "Reading your sessions", tile: 8, height: 50).padding(.horizontal, CSMac.margin).frame(maxHeight: .infinity, alignment: .top).clipped()
            } else if list.isEmpty {
                let names = viewModel.snapshot.automations.agentNames
                CSMacEmpty(icon: "terminal-window", title: live ? "No live sessions" : "No sessions yet",
                           text: !live ? "Sessions show here after Codex or Hermes has worked on this Mac."
                               : names.isEmpty ? "A session of Codex or Hermes shows here while it works on this Mac."
                               : "\(names.formatted(.list(type: .and))) \(names.count == 1 ? "runs" : "run") now. cState reads the sessions of Codex and Hermes only.",
                           behind: ["robot", "clock"]) {
                    if live && !viewModel.recentSessions.isEmpty { Button { viewModel.sessionScope = .recent } label: { Text("Show recent sessions") }.csButton() }
                }.padding(.horizontal, CSMac.margin).padding(.bottom, 40).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        CSMacTableHead(columns: [.init(title: "Session"), .init(title: "Time", width: 64, trailing: true), .init(title: "Last active", width: 80, trailing: true)], rows: list.count)
                        AISessionGrid { ForEach(list) { session in VStack(spacing: 0) { CSMacLine(); row(session) } } }
                    }
                    .padding(.horizontal, CSMac.margin).padding(.bottom, 24).frame(maxWidth: CSMacColumns.maxPage, alignment: .leading).frame(maxWidth: .infinity)
                }.modifier(CSMacAcross())
            }
        }
    }

    @ViewBuilder private func row(_ session: OperatorSession) -> some View {
        let state = viewModel.workState(for: session)
        let thread = viewModel.codexThread(for: session)
        let line = HStack(spacing: 10) {
            HStack(spacing: 12) {
                Circle().fill(aiTone(state).fill).frame(width: 8, height: 8).csMinWidth(22).accessibilityLabel(state.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(thread?.title ?? session.harnessName).csFont(.body, .semibold).lineLimit(1)
                    Text("\(thread?.projectName ?? session.harnessName), \(thread?.recentActivity?.title ?? state.title)").csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(formatDuration(session.durationSeconds)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit().csWidth(64, alignment: .trailing)
            Text(lastActivityText(session)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit().csWidth(80, alignment: .trailing)
        }.csHeight(50).contentShape(Rectangle())
        // A session of a Codex chat opens that chat.
        if let thread { Button { viewModel.selectedCodexThread = thread } label: { line }.buttonStyle(CSMacRowStyle()).contextMenu { AIThreadMenu(thread: thread, viewModel: viewModel) } }
        else { line.contextMenu { Button("Copy Name") { CSClipboard.copy(session.harnessName) } } }
    }
}

// MARK: Board

private struct AIBoard: View {
    @ObservedObject var viewModel: OperatorViewModel
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var filters: Int {
        [viewModel.selectedHarness != "All harnesses", viewModel.selectedProject != "All projects", viewModel.selectedDirectory != "All folders",
         viewModel.selectedBoardStatus != "All statuses", viewModel.pinnedThreadsOnly, viewModel.includesArchivedThreads].filter { $0 }.count
    }
    private func clearFilters() {
        viewModel.selectedHarness = "All harnesses"; viewModel.selectedProject = "All projects"; viewModel.selectedDirectory = "All folders"
        viewModel.selectedBoardStatus = "All statuses"; viewModel.pinnedThreadsOnly = false; viewModel.includesArchivedThreads = false
    }
    /// The sandboxed build reads the Claude app's chat list only after the person picks its folder once.
    private var allowClaudeApp: some View {
        Button { viewModel.allowClaudeApp() } label: { CSLabel("Allow", icon: "folder-open") }.csButton()
    }

    var body: some View {
        content
            #if DEBUG
            .task {
                // Opens the first chat beside the board.
                if ProcessInfo.processInfo.arguments.contains("--cs-ai-chat") {
                    for _ in 0..<40 {
                        if let thread = viewModel.boardThreads.first { viewModel.selectedCodexThread = thread; return }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                }
                guard ProcessInfo.processInfo.arguments.contains("--cs-ai-collapse") else { return }
                for _ in 0..<40 {
                    if let lane = viewModel.boardLanes.dropFirst().first { viewModel.collapsedBoardLanes = [lane]; return }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
            #endif
    }
    @ViewBuilder private var content: some View {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let threads = viewModel.boardThreads.filter { thread in
            guard !words.isEmpty else { return true }
            let text = [thread.title, viewModel.boardProjectName(thread), thread.preview, thread.question?.summary ?? ""].joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        let isReading = viewModel.snapshot.refreshedAt == nil
        if viewModel.snapshot.codexThreads.isEmpty && isReading {
            CSMacBoardSkeleton(text: "Reading your chats").transition(.csMacSwap)
        } else if viewModel.snapshot.codexThreads.isEmpty {
            CSMacEmpty(icon: "chat-circle-text", title: "No chats yet",
                       text: "The board shows the chats of Codex and the Claude app on this Mac. Start a chat in either app and it shows here.", behind: ["robot", "squares-four"]) {
                if viewModel.claudeAppNeedsAccess { allowClaudeApp }
            }.padding(.horizontal, CSMac.margin).padding(.bottom, 40).frame(maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if viewModel.claudeAppNeedsAccess {
                    HStack(spacing: 8) {
                        CSIcon("folder-open", size: 16).foregroundStyle(CSMac.icon)
                        Text("Show the chats of the Claude app here too.").csFont(.callout).foregroundStyle(CSColor.secondary)
                        Spacer(minLength: 8)
                        allowClaudeApp
                    }.padding(.horizontal, CSMac.margin).padding(.bottom, 10)
                }
                // The search and the menus always show. In a narrow pane the number goes first, then the names of the menus.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text((threads.count == 1 ? "1 chat" : "\(threads.count) chats") + (isReading ? ", reading more…" : "")).csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit().lineLimit(1).fixedSize()
                        Spacer(minLength: 8)
                        CSMacSearchField(text: $query, prompt: "Search chats")
                        menus(compact: false)
                    }
                    HStack(spacing: 8) { CSMacSearchField(text: $query, prompt: "Search chats", fills: true).csMinWidth(140); menus(compact: false) }
                    HStack(spacing: 8) { CSMacSearchField(text: $query, prompt: "Search chats", fills: true); menus(compact: true) }
                }.padding(.horizontal, CSMac.margin).padding(.bottom, 10)
                if let issue = viewModel.boardMoveIssue {
                    HStack(spacing: 6) { CSIcon("warning", .fill, size: 14); Text(issue).lineLimit(2) }
                        .csFont(.callout).foregroundStyle(CSTone.amber.text).padding(.horizontal, CSMac.margin).padding(.bottom, 8).transition(.opacity)
                }
                if threads.isEmpty {
                    CSMacEmpty(icon: query.isEmpty ? "funnel" : "magnifying-glass", title: query.isEmpty ? "No chat matches the filter" : "No chat matches the search", behind: ["chat-circle-text", "squares-four"]) {
                        Button { clearFilters(); query = "" } label: { CSLabel("Show all chats", icon: "x") }.csButton()
                    }.padding(.horizontal, CSMac.margin).padding(.bottom, 40).frame(maxHeight: .infinity)
                } else {
                    // Columns scroll sideways. Each column scrolls its own cards, so its title stays in view.
                    let lanes = viewModel.boardLanes.filter { lane in query.isEmpty || threads.contains { viewModel.boardLane(for: $0) == lane } }
                    GeometryReader { area in
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 8) {
                                ForEach(Array(lanes.enumerated()), id: \.element) { index, lane in
                                    AILane(name: lane, threads: waitingFirst(threads.filter { viewModel.boardLane(for: $0) == lane }), width: laneWidth(area.size.width, lanes), searches: !query.isEmpty, viewModel: viewModel)
                                        .modifier(CSMacStagger(index: index * 2))
                                }
                            }
                            .padding(.horizontal, CSMac.margin - 8).padding(.bottom, 12)
                            .frame(minHeight: area.size.height, maxHeight: area.size.height, alignment: .top)
                            .animation(reduceMotion ? nil : CSMac.ease(0.22), value: viewModel.collapsedBoardLanes)
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : CSMac.ease(0.2), value: viewModel.boardMoveIssue)
            .transition(.csMacSwap)
        }
    }

    @ViewBuilder private func menus(compact: Bool) -> some View {
        CSMacMenuButton(title: "Group: \(viewModel.boardGrouping.rawValue)", icon: "squares-four", compact: compact) {
            OperatorViewModel.BoardGrouping.allCases.map { grouping in
                let item = CSMenuItem(grouping.rawValue) { viewModel.boardGrouping = grouping }
                item.state = viewModel.boardGrouping == grouping ? .on : .off
                return item
            }
        }
        CSMacMenuButton(title: filters == 0 ? "Filter" : "Filter (\(filters))", icon: "funnel", isActive: filters > 0, compact: compact) { filterMenu }
    }

    /// The open columns share the width. None gets narrower than 260 points; then the board scrolls sideways.
    private func laneWidth(_ total: CGFloat, _ lanes: [String]) -> CGFloat {
        let rails = lanes.filter(viewModel.collapsedBoardLanes.contains).count, open = max(1, lanes.count - rails)
        let room = total - 2 * (CSMac.margin - 8) - CGFloat(lanes.count - 1) * 8 - CGFloat(rails) * 36
        return min(420, max(260, room / CGFloat(open)))
    }
    /// A chat that waits for the person comes first in its column. The rest keeps the order of the app.
    private func waitingFirst(_ threads: [CodexThreadMirror]) -> [CodexThreadMirror] {
        let chats = AgentChats.shared
        func waits(_ t: CodexThreadMirror) -> Bool { (t.question != nil || t.needsAction != nil) && !chats.isAnswered(t) }
        return threads.filter(waits) + threads.filter { !waits($0) }
    }

    private var filterMenu: [NSMenuItem] {
        func group(_ title: String, _ options: [String], _ current: String, _ set: @escaping (String) -> Void) -> NSMenuItem {
            let parent = NSMenuItem(title: current == options.first ? title : "\(title): \(current)", action: nil, keyEquivalent: "")
            let menu = NSMenu()
            for option in options {
                let item = CSMenuItem(option) { set(option) }
                item.state = option == current ? .on : .off
                menu.addItem(item)
            }
            parent.submenu = menu
            return parent
        }
        let pinned = CSMenuItem("Pinned only") { viewModel.pinnedThreadsOnly.toggle() }
        pinned.state = viewModel.pinnedThreadsOnly ? .on : .off
        let archived = CSMenuItem("Show archived") { viewModel.includesArchivedThreads.toggle() }
        archived.state = viewModel.includesArchivedThreads ? .on : .off
        let clear = CSMenuItem("Clear the filter") { clearFilters() }
        clear.isEnabled = filters > 0
        if filters == 0 { clear.target = nil; clear.action = nil }
        return [
            group("Agent", viewModel.boardHarnesses, viewModel.selectedHarness) { viewModel.selectedHarness = $0 },
            group("Project", viewModel.boardProjects, viewModel.selectedProject) { viewModel.selectedProject = $0 },
            group("Folder", viewModel.boardDirectories, viewModel.selectedDirectory) { viewModel.selectedDirectory = $0 },
            group("Status", viewModel.boardStatuses, viewModel.selectedBoardStatus) { viewModel.selectedBoardStatus = $0 },
            .separator(), pinned, archived, .separator(), clear,
        ]
    }
}

/// One column of the board. Collapsed, it is a slim rail with its name turned on its side.
private struct AILane: View {
    let name: String
    let threads: [CodexThreadMirror]
    let width: CGFloat
    /// While the person types a search, the cards change at once.
    let searches: Bool
    @ObservedObject var viewModel: OperatorViewModel
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var collapsed: Bool { viewModel.collapsedBoardLanes.contains(name) }
    /// A drop changes the section of a Codex chat, or the lane cState keeps itself.
    private var moves: Bool { viewModel.boardGrouping != .status }

    var body: some View {
        Group {
            if collapsed { rail.transition(.opacity) } else { column.transition(.opacity) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(targeted && moves ? CSMac.fill : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeOut(duration: 0.12), value: targeted)
        .onDrop(of: [UTType.text.identifier], isTargeted: $targeted) { providers in
            guard moves, let provider = providers.first else { return false }
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let id = object as? String else { return }
                DispatchQueue.main.async { viewModel.dropThread(id, onLane: name) }
            }
            return true
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(name).csFont(.body, .semibold).lineLimit(1)
                Text("\(threads.count)").csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit()
                Spacer(minLength: 4)
                Button { viewModel.toggleCollapsedBoardLane(name) } label: { CSIcon("caret-left", .bold, size: 11) }
                    .buttonStyle(CSMacIconButtonStyle()).help("Collapse \(name)").accessibilityLabel("Collapse \(name)")
            }.csHeight(28)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    if threads.isEmpty {
                        // It has the shape and the text edge of a card, so the first chat takes its place.
                        Text(moves ? "Drop a chat here" : "No chats").csFont(.callout).foregroundStyle(CSColor.secondary)
                            .padding(.horizontal, 12).csHeight(44).frame(maxWidth: .infinity, alignment: .leading)
                            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).transition(.opacity)
                    }
                    ForEach(threads) { thread in
                        AICard(thread: thread, viewModel: viewModel).transition(reduceMotion ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
                    }
                }.padding(.bottom, 8)
                    // A card slides to its new place when its state or its order changes.
                    .animation(reduceMotion || searches ? nil : CSMac.ease(0.24), value: threads.map(\.id))
            }
        }
        .padding(.horizontal, 8).frame(width: width, alignment: .leading)
    }

    private var rail: some View {
        Button { viewModel.toggleCollapsedBoardLane(name) } label: {
            VStack(spacing: 6) {
                CSIcon("caret-right", .bold, size: 11).foregroundStyle(CSMac.icon).csHeight(28)
                Text("\(threads.count)").csFont(.callout, .semibold).foregroundStyle(CSColor.secondary).monospacedDigit()
                // The name reads from top to bottom. The rotation turns it about its top left corner, then the offset brings it back into the rail.
                Text(name).csFont(.body, .semibold).lineLimit(1).csWidth(168, alignment: .leading)
                    .rotationEffect(.degrees(90), anchor: .topLeading).offset(x: 19)
                    .frame(width: 20, height: 168, alignment: .topLeading)
                Spacer(minLength: 0)
            }
            .frame(width: 36).frame(maxHeight: .infinity, alignment: .top).padding(.bottom, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(AIRailStyle()).help("Show \(name)").accessibilityLabel("Show \(name), \(threads.count) chats")
    }
}

private struct AIRailStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(configuration.isPressed ? CSMac.fillHover : hover ? CSMac.fill : CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// The right-click menu of a chat, on the board and in the sessions.
private struct AIThreadMenu: View {
    let thread: CodexThreadMirror
    let viewModel: OperatorViewModel
    var body: some View {
        Button("Read Chat") { viewModel.selectedCodexThread = thread }
        Button("Open in \(thread.source.appName)") { viewModel.openInApp(thread) }
        Divider()
        Button("Copy Title") { CSClipboard.copy(thread.title) }
        if !thread.cwd.isEmpty {
            Button("Copy Folder Path") { CSClipboard.copy(thread.cwd) }
            if FileManager.default.fileExists(atPath: thread.cwd) { Button("Show Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: thread.cwd, isDirectory: true)]) } }
        }
    }
}

/// A chat on the board.
private struct AICard: View {
    let thread: CodexThreadMirror
    @ObservedObject var viewModel: OperatorViewModel
    @ObservedObject private var side = CSMacSide.shared

    var body: some View {
        let state = thread.remoteWorkState(), answered = AgentChats.shared.isAnswered(thread)
        let isOpen = side.item?.id == "chat-" + thread.id
        Button { viewModel.selectedCodexThread = thread } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(thread.title).csFont(.body, .semibold).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                let preview = aiPreview(thread.preview)
                if let question = thread.question, !answered {
                    AIQuestionLine(text: question.summary)
                } else if !preview.isEmpty {
                    Text(preview).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                if let note = thread.remoteWorkNote {
                    HStack(alignment: .firstTextBaseline, spacing: 5) { CSIcon("warning", .fill, size: 12); Text(note).lineLimit(2).multilineTextAlignment(.leading) }
                        .csFont(.callout, .medium).foregroundStyle(aiTone(state).text)
                }
                HStack(spacing: 6) {
                    // The app that keeps the chat, once Codex and the Claude app share the board.
                    CSAgentMark(id: thread.source.agentID, size: 12).help(thread.source.appName)
                    if state != .unknown {
                        Circle().fill(aiTone(state).fill).frame(width: 7, height: 7)
                        Text(state.title).foregroundStyle(aiTone(state) == .grey ? CSColor.secondary : aiTone(state).text)
                    }
                    if thread.isPinned { CSIcon("push-pin", .fill, size: 11).accessibilityLabel("Pinned") }
                    Text(viewModel.boardProjectName(thread)).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                    Spacer(minLength: 4)
                    Text(relativeTime(thread.updatedAt)).monospacedDigit()
                }.csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(AICardStyle(isOpen: isOpen)).accessibilityAddTraits(isOpen ? .isSelected : [])
        .contextMenu {
            AIThreadMenu(thread: thread, viewModel: viewModel)
            if viewModel.boardGrouping == .workflow {
                Divider()
                ForEach(viewModel.workflowLanes, id: \.self) { lane in Button("Move to \(lane)") { viewModel.moveToWorkflowLane(lane, thread: thread) } }
            }
        }
        .onDrag { viewModel.boardGrouping == .status ? NSItemProvider() : NSItemProvider(object: thread.id as NSString) }
    }
}

private struct AICardStyle: ButtonStyle {
    let isOpen: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isOpen: isOpen) }
    private struct Face: View {
        let configuration: Configuration
        let isOpen: Bool
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .background(isOpen ? CSMac.selected : configuration.isPressed ? CSMac.fillHover : hover ? CSMac.fill : CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .onHover { hover = $0 }
                .animation(CSMac.ease(), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// An open question of an agent on a card: a flat orange mark, then the question in one to three lines.
struct AIQuestionLine: View {
    let text: String
    var lines = 3
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            AIWaitingMark()
            Text(text).csFont(.callout, .medium).lineLimit(lines).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Waiting for you": black on the brand orange, no shadow.
struct AIWaitingMark: View {
    var body: some View {
        HStack(spacing: 4) {
            CSIcon("chat-circle-text", .bold, size: 11)
            Text("Waiting for you")
        }
        .csFont(.caption, .semibold).foregroundStyle(CSColor.onAction)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(CSColor.action, in: Capsule())
    }
}

/// The text of an agent message. Inline Markdown (bold, code, links) shows; line breaks stay.
func aiMarkdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}

// MARK: Automation

private struct AIAutomation: View {
    @ObservedObject var viewModel: OperatorViewModel
    private var snapshot: OperatorAutomationSnapshot { viewModel.snapshot.automations }
    private var works: Bool { !snapshot.agentNames.isEmpty }

    var body: some View {
        AIPage {
            head
            #if !APP_STORE
            CStateRunnerSection()
            #endif
            CStateConnectionsSection()
            CSMacSection("When the agents finish")
            AIFinishTiles(snapshot: snapshot, works: works, viewModel: viewModel)
            if !works {
                Text("Start an agent first. The choice is for the work that runs now, and then ends.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
            }
            AgentNoticeSettings()
            CSMacSection("Also").padding(.top, 6)
            CSMacGrid {
                row {
                    CSMacSwitchRow(title: displayTitle, note: displayNote, icon: "monitor", isOn: snapshot.wakeDisplayWhenFinished) { viewModel.perform(viewModel.actions.toggleWakeWhenFinished) }
                        .disabled(!works && !snapshot.wakeDisplayWhenFinished)
                }
                row {
                    CSMacSwitchRow(title: "Run your commands", note: "When agents start and when they finish", icon: "terminal-window", isOn: snapshot.triggersEnabled) { viewModel.perform(viewModel.actions.toggleAgentTriggers) }
                }
                row {
                    CSMacSwitchRow(title: "Save history", note: "Energy use and agent activity, on this Mac only", icon: "chart-line-up", isOn: snapshot.historyEnabled) { viewModel.perform(viewModel.actions.toggleHistory) }
                }
                row {
                    Button { CSMacAppSettings.pick("automation"); viewModel.actions.showSettings() } label: {
                        CSMacItem("Commands and rules", note: "Write the commands in Settings", chevron: true) { CSIcon("gear", size: 20).foregroundStyle(CSMac.icon) }
                    }.buttonStyle(CSMacRowStyle())
                }
            }
        }
    }

    private func row<Row: View>(@ViewBuilder _ content: () -> Row) -> some View { VStack(spacing: 0) { CSMacLine(); content() } }

    // The version from the website turns the display off at once. The App Store version can only wake it.
    #if APP_STORE
    private var displayTitle: String { "Wake the display when agents finish" }
    private var displayNote: String { works ? "The display comes on when the work ends" : "Needs an agent that runs" }
    #else
    private var displayTitle: String { "Blackout until agents finish" }
    private var displayNote: String { works ? "Goes dark now and comes on when the work ends" : "Needs an agent that runs" }
    #endif

    /// What the Mac does for the agents now, beside its picture.
    private var head: some View {
        // Beside an open chat there is no room for the picture.
        ViewThatFits(in: .horizontal) { head(picture: true); head(picture: false) }
            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func head(picture: Bool) -> some View {
        let on = snapshot.keepsAwakeForAgents
        let machine = viewModel.snapshot.machine
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(!on ? "Agents do not keep this Mac awake" : works ? "Awake while agents work" : "Ready for the next agent")
                        .csFont(.title2, .bold).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(!on ? (machine.isKeepingAwake ? "Something else keeps it awake now." : "It can sleep in the middle of their work.") : works ? "It can sleep again when they finish." : "The Mac stays awake when an agent starts, and can sleep after it.")
                        .csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
                }.modifier(CSMacReveal(id: "\(on)\(works)", rises: false))
                if works { AIAgentStrip(agents: AgentTracker.supportedAgents.filter { snapshot.agentNames.contains($0.name) }).padding(.top, 12) }
                HStack(spacing: 10) {
                    Toggle("Keep awake for agents", isOn: Binding(get: { on }, set: { _ in viewModel.perform(viewModel.actions.toggleAgentAwake) }))
                        .toggleStyle(CSMacSwitchStyle(showsLabel: false))
                    Text("Keep awake for agents").csFont(.body, .semibold).accessibilityHidden(true)
                }.padding(.top, 16)
                if on, machine.batteryPercent != nil {
                    Text(AgentAwake(viewModel.snapshot).note).csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                }
            }.frame(minWidth: 230, idealWidth: 230, maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
            if picture {
                MacModelScene(look: .init(isLaptop: machine.batteryPercent != nil, isAwake: on && works || machine.isKeepingAwake, lidCanClose: machine.awakeModeRaw == "lidClosed", isScreenOff: machine.displayAsleep),
                              facts: .init(name: machine.name, battery: machine.batteryPercent.map { Int($0.rounded()) }, isCharging: machine.isCharging, isOn: on, home: .ai)) { viewModel.perform(viewModel.actions.toggleAgentAwake) }
                    .frame(width: 300, height: 200).help("The screen works. Drag the Mac to turn it.").accessibilityHidden(true)
            }
        }
        .padding(.leading, 20).padding(.trailing, picture ? 12 : 20)
    }
}

/// What the Mac does when the last agent finishes: one choice of two or three, as pictures.
private struct AIFinishTiles: View {
    let snapshot: OperatorAutomationSnapshot
    let works: Bool
    @ObservedObject var viewModel: OperatorViewModel
    var body: some View {
        let sleeps = snapshot.finishAction == "sleepMacWhenAgentsFinish", ends = snapshot.finishAction == "shutdownMacWhenAgentsFinish"
        // The tiles share the width. Beside an open chat they stand under each other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { tiles(sleeps, ends).frame(minWidth: 160, idealWidth: 160, maxWidth: .infinity) }
            VStack(spacing: 10) { tiles(sleeps, ends) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("When the agents finish")
    }
    @ViewBuilder private func tiles(_ sleeps: Bool, _ ends: Bool) -> some View {
        CSMacPosterChoice(title: "As usual", note: "The sleep settings of this Mac apply", icon: "laptop", tint: .yellow, isOn: !sleeps && !ends) {
            if sleeps { viewModel.perform(viewModel.actions.toggleSleepWhenFinished) }
            if ends { viewModel.perform(viewModel.actions.toggleShutdownWhenFinished) }
        }
        CSMacPosterChoice(title: "Sleep", note: sleeps ? "Sleeps after the last agent" : "Put this Mac to sleep", icon: "moon", tint: .purple, isOn: sleeps) {
            if !sleeps { viewModel.perform(viewModel.actions.toggleSleepWhenFinished) }
        }.disabled(!works && !sleeps)
        #if !APP_STORE
        CSMacPosterChoice(title: "Shut down", note: ends ? "Shuts down after the last agent" : "Asks you to confirm first", icon: "power", tint: .pink, isOn: ends) {
            if !ends { viewModel.perform(viewModel.actions.toggleShutdownWhenFinished) }
        }.disabled(!works && !ends)
        #endif
    }
}

// MARK: Walkthrough

/// The agents step of the first-launch walkthrough: the agents cState found on this Mac, with their logos.
struct WelcomeAgentsStep: View {
    @State private var installed = AgentInstallScan.cached
    @State private var scanned = !AgentInstallScan.cached.isEmpty
    @State private var showsAll = false
    @AppStorage("automaticAgentAwake") private var keepAwake = true
    /// The list shows this many agents. A button shows the rest.
    private let shortList = 5
    var body: some View {
        let found = AgentTracker.supportedAgents.filter { installed.contains($0.id) }
        let shown = showsAll || found.count <= shortList + 1 ? found : Array(found.prefix(shortList))
        VStack(alignment: .leading, spacing: 14) {
            if !scanned {
                CSMacLoading("Looking for agents…")
            } else if found.isEmpty {
                Text("No agent is installed yet. cState finds Claude Code, Codex and others by itself once you install one.")
                    .csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, agent in
                        if index > 0 { CSMacLine() }
                        HStack(spacing: 12) {
                            CSAgentMark(id: agent.id, size: 20)
                            Text(agent.name).csFont(.body)
                            Spacer()
                            CSIcon("check", .bold, size: 14).foregroundStyle(CSTone.green.text)
                        }
                        .padding(.horizontal, 14).csHeight(40)
                        .transition(.opacity)
                    }
                    if shown.count < found.count {
                        CSMacLine()
                        Button { withAnimation(CSMotion.ease(0.25)) { showsAll = true } } label: {
                            HStack(spacing: 8) {
                                Text("Show \(found.count - shown.count) more").csFont(.body, .semibold)
                                CSIcon("caret-down", .bold, size: 12)
                                Spacer()
                            }
                            .padding(.horizontal, 14).csHeight(40).contentShape(Rectangle())
                        }
                        .buttonStyle(CSMacRowStyle())
                        .accessibilityLabel("Show \(found.count - shown.count) more agents")
                    }
                }
                .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            CSMacSwitchRow(title: "Keep this Mac awake while agents work", note: AgentAwake.firstRun(isOn: keepAwake).note, isOn: keepAwake) { keepAwake.toggle() }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .animation(CSMotion.ease(0.25), value: installed)
        .task {
            installed = await AgentInstallScan.installedIDs()
            scanned = true
        }
    }
}

