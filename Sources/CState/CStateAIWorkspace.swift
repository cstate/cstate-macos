import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The AI pane of the main window: the agents that run on this Mac, their sessions, the board of Codex and Claude app chats and the automation.
// It uses the kit of the other panes: flat rows on the page margin, grey section titles, 28 pt controls.

struct OperatorAIWorkspace: View {
    @ObservedObject var viewModel: OperatorViewModel
    @AppStorage("csAITabV1") private var stored = "agents"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tabs: [(id: String, title: String)] = [("agents", "Agents"), ("sessions", "Sessions"), ("board", "Board"), ("automation", "Automation")]
    private var tab: String { Self.tabs.contains { $0.id == stored } ? stored : "agents" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSegmented(options: Self.tabs, selection: Binding(get: { tab }, set: { stored = $0 }))
                .padding(.horizontal, CSMac.margin).padding(.top, 4).padding(.bottom, 12)
            ZStack(alignment: .topLeading) {
                switch tab {
                case "sessions": AISessions(viewModel: viewModel).transition(.opacity)
                case "board": AIBoard(viewModel: viewModel).transition(.opacity)
                case "automation": AIAutomation(viewModel: viewModel).transition(.opacity)
                default: AIAgents(viewModel: viewModel) { stored = "sessions" }.transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: tab)
        }
        .background(CSMac.page)
        .sheet(item: $viewModel.selectedCodexThread) { thread in
            AIThreadSheet(thread: thread, viewModel: viewModel)
        }
    }
}

/// A scrolling page on the margin of the other panes.
private struct AIPage<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, CSMac.margin).padding(.bottom, 24).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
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
func aiPreview(_ text: String) -> String {
    var s = text.replacingOccurrences(of: "<([a-zA-Z][\\w-]*)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: .regularExpression)
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    // A block that was cut before its end has no closing tag. Nothing after it is the person's text.
    if let open = s.range(of: "<[a-zA-Z][\\w-]*[^>]*>", options: .regularExpression) { s = String(s[..<open.lowerBound]) }
    return s.split(whereSeparator: \.isWhitespace).filter { !$0.allSatisfy { $0 == "#" } }.joined(separator: " ")
}

// MARK: Agents

/// The logo of a coding agent, in one color like the other icons. An agent with no logo gets the terminal icon.
struct AIAgentLogo: View {
    let id: String
    var size: CGFloat = 20
    @CSScale private var scale
    var body: some View {
        if NSImage(named: "Agent-" + id) != nil {
            Image("Agent-" + id).resizable().renderingMode(.template).aspectRatio(contentMode: .fit).frame(width: size * scale, height: size * scale).accessibilityHidden(true)
        } else {
            CSIcon("terminal-window", size: size)
        }
    }
}

/// A green dot that breathes while an agent runs. With reduced motion it stays still; the word "Running" carries the state too.
private struct AIRunningDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @CSScale private var scale
    @State private var pulse = false
    var body: some View {
        ZStack {
            Circle().fill(CSTone.green.fill.opacity(0.35)).frame(width: 8 * scale, height: 8 * scale)
                .scaleEffect(pulse ? 2.2 : 1).opacity(pulse ? 0 : 1)
            Circle().fill(CSTone.green.fill).frame(width: 8 * scale, height: 8 * scale)
        }
        .frame(width: 18 * scale, height: 18 * scale)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

private struct AIAgents: View {
    @ObservedObject var viewModel: OperatorViewModel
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
        var list: [Row] = AgentTracker.supportedAgents.compactMap { agent in
            let adapter = adapters[agent.id]
            let reads = adapter?.availability == .available
            let needsFolder = adapter?.availability == .permissionRequired
            let isRunning = running.contains(agent.name)
            guard isRunning || installed.contains(agent.id) || reads || needsFolder else { return nil }
            let sessions = live[agent.id] ?? 0
            let note: String? = needsFolder ? "Add its folder to see chats and sessions"
                : isRunning ? (sessions > 0 ? (sessions == 1 ? "1 live session" : "\(sessions) live sessions") : "Keeps this Mac awake while it works")
                : reads ? "Shows its sessions and chats" : "Shows here when it runs"
            return Row(id: agent.id, name: agent.name, running: isRunning, sessions: sessions, note: note, needsFolder: needsFolder)
        }
        // A running agent that cState knows by name only.
        for name in running where !list.contains(where: { $0.name == name }) {
            list.append(Row(id: name.lowercased(), name: name, running: true, sessions: 0, note: "Keeps this Mac awake while it works", needsFolder: false))
        }
        return list.sorted { ($0.running ? 0 : 1, $0.needsFolder ? 1 : 0) < ($1.running ? 0 : 1, $1.needsFolder ? 1 : 0) }
    }

    var body: some View {
        let rows = self.rows
        let sessions = viewModel.activeSessions.count
        let others = AgentTracker.supportedAgents.filter { agent in !rows.contains { $0.id == agent.id } }
        Group {
            if rows.isEmpty && viewModel.snapshot.refreshedAt != nil {
                CSMacEmpty(icon: "robot", title: "No agents on this Mac yet", text: "Install a coding agent and start it. cState finds it, shows its work and keeps the Mac awake for it.") {
                    AIAgentStrip(agents: Array(AgentTracker.supportedAgents.prefix(8)))
                }
            } else {
                AIPage {
                    HStack(alignment: .firstTextBaseline) {
                        CSMacSection("On this Mac", first: true)
                        Spacer(minLength: 8)
                        if let date = viewModel.snapshot.refreshedAt {
                            Text("Checked \(date, style: .relative) ago").csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit()
                        }
                    }
                    if rows.isEmpty { CSMacNone("Looking for agents…") } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { CSMacLine() }
                                AIAgentRow(row: row) { viewModel.actions.connectCodex() }
                                    .transition(.opacity.combined(with: .offset(y: -4)))
                            }
                            if sessions > 0 {
                                CSMacLine()
                                Button(action: showSessions) {
                                    CSMacItem(sessions == 1 ? "1 live session" : "\(sessions) live sessions", chevron: true) { CSIcon("list-bullets", size: 20).foregroundStyle(CSMac.icon) }
                                }.buttonStyle(CSMacRowStyle())
                            }
                        }
                        .animation(reduceMotion ? nil : CSMac.ease(0.22), value: rows)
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

/// One agent: its logo, its name, what cState sees of it, and the one action it needs.
private struct AIAgentRow: View {
    let row: AIAgents.Row
    let addFolder: () -> Void
    var body: some View {
        CSMacItem(title: row.name, note: row.note) {
            AIAgentLogo(id: row.id).foregroundStyle(row.running ? Color.primary : CSMac.icon)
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
                    AIAgentLogo(id: agent.id, size: 14)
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
            if list.isEmpty {
                CSMacEmpty("terminal-window", live ? "No live sessions" : "No sessions yet", live ? "A session shows here while an agent works on this Mac." : "Sessions show here after an agent has worked on this Mac.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        CSMacTableHead(columns: [.init(title: "Session"), .init(title: "Time", width: 64, trailing: true), .init(title: "Last active", width: 80, trailing: true)])
                        ForEach(list) { session in
                            CSMacLine()
                            row(session)
                        }
                    }
                    .padding(.horizontal, CSMac.margin).padding(.bottom, 24).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }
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
                    Text("\(thread?.projectName ?? session.harnessName) · \(thread?.recentActivity?.title ?? state.title)").csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(formatDuration(session.durationSeconds)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit().csWidth(64, alignment: .trailing)
            Text(lastActivityText(session)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit().csWidth(80, alignment: .trailing)
        }.csHeight(50).contentShape(Rectangle())
        // A session of a Codex chat opens that chat.
        if let thread { Button { viewModel.selectedCodexThread = thread } label: { line }.buttonStyle(CSMacRowStyle()) } else { line }
    }
}

// MARK: Board

private struct AIBoard: View {
    @ObservedObject var viewModel: OperatorViewModel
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
                guard ProcessInfo.processInfo.arguments.contains("--cs-ai-collapse") else { return }
                for _ in 0..<40 {
                    if let lane = viewModel.boardLanes.dropFirst().first { viewModel.collapsedBoardLanes = [lane]; return }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
            #endif
    }
    @ViewBuilder private var content: some View {
        let threads = viewModel.boardThreads
        if viewModel.snapshot.codexThreads.isEmpty {
            CSMacEmpty(icon: "chat-circle-text", title: viewModel.snapshot.adapterSnapshots.isEmpty ? "Looking for chats" : "No chats yet",
                       text: viewModel.snapshot.adapterSnapshots.isEmpty ? "" : "The board shows the chats of Codex and the Claude app on this Mac. Start a chat in either app and it shows here.") {
                if viewModel.claudeAppNeedsAccess { allowClaudeApp }
            }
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
                HStack(spacing: 8) {
                    Text(threads.count == 1 ? "1 chat" : "\(threads.count) chats").csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit()
                    Spacer(minLength: 8)
                    CSMacMenuButton(title: "Group: \(viewModel.boardGrouping.rawValue)", icon: "squares-four") {
                        OperatorViewModel.BoardGrouping.allCases.map { grouping in
                            let item = CSMenuItem(grouping.rawValue) { viewModel.boardGrouping = grouping }
                            item.state = viewModel.boardGrouping == grouping ? .on : .off
                            return item
                        }
                    }
                    CSMacMenuButton(title: filters == 0 ? "Filter" : "Filter · \(filters)", icon: "funnel") { filterMenu }
                }.padding(.horizontal, CSMac.margin).padding(.bottom, 10)
                if let issue = viewModel.boardMoveIssue {
                    HStack(spacing: 6) { CSIcon("warning", .fill, size: 14); Text(issue).lineLimit(2) }
                        .csFont(.callout).foregroundStyle(CSTone.amber.text).padding(.horizontal, CSMac.margin).padding(.bottom, 8)
                }
                if threads.isEmpty {
                    CSMacEmpty(icon: "funnel", title: "No chat matches the filter", text: "") {
                        Button { clearFilters() } label: { CSLabel("Clear the filter", icon: "x") }.csButton()
                    }
                } else {
                    // Columns scroll sideways. Each column scrolls its own cards, so its title stays in view.
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(viewModel.boardLanes, id: \.self) { lane in
                                AILane(name: lane, threads: threads.filter { viewModel.boardLane(for: $0) == lane }, viewModel: viewModel)
                            }
                        }
                        .padding(.horizontal, CSMac.margin - 8).padding(.bottom, 12)
                        .animation(reduceMotion ? nil : CSMac.ease(0.22), value: viewModel.collapsedBoardLanes)
                    }
                }
            }
        }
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
    @ObservedObject var viewModel: OperatorViewModel
    @State private var targeted = false

    private var collapsed: Bool { viewModel.collapsedBoardLanes.contains(name) }
    private var moves: Bool { viewModel.boardGrouping == .codexSection }

    var body: some View {
        Group {
            if collapsed { rail.transition(.opacity) } else { column.transition(.opacity) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(targeted && moves ? CSMac.fill : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onDrop(of: [UTType.text.identifier], isTargeted: $targeted) { providers in
            guard moves, let provider = providers.first else { return false }
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let id = object as? String else { return }
                DispatchQueue.main.async { viewModel.moveDroppedThread(id, toCodexSectionLane: name) }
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
                        Text(moves ? "Drop a chat here" : "No chats").csFont(.callout).foregroundStyle(CSMac.faint).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.top, 6)
                    }
                    ForEach(threads) { thread in AICard(thread: thread, viewModel: viewModel) }
                }.padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 8).frame(width: 280, alignment: .leading)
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

/// A chat on the board.
private struct AICard: View {
    let thread: CodexThreadMirror
    @ObservedObject var viewModel: OperatorViewModel

    var body: some View {
        let state = thread.remoteWorkState()
        Button { viewModel.selectedCodexThread = thread } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(thread.title).csFont(.body, .semibold).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                let preview = aiPreview(thread.preview)
                if let question = thread.question {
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
                    AIAgentLogo(id: thread.source.agentID, size: 12).foregroundStyle(CSMac.icon).help(thread.source.appName)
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
        .buttonStyle(AICardStyle())
        .contextMenu {
            Button("Open in \(thread.source.appName)") { viewModel.openInApp(thread) }
            if viewModel.boardGrouping == .workflow {
                Divider()
                ForEach(viewModel.workflowLanes, id: \.self) { lane in Button("Move to \(lane)") { viewModel.moveToWorkflowLane(lane, thread: thread) } }
            }
        }
        .onDrag { viewModel.boardGrouping == .codexSection ? NSItemProvider(object: thread.id as NSString) : NSItemProvider() }
    }
}

private struct AICardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .background(configuration.isPressed ? CSMac.fillHover : hover ? CSMac.fill : CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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

// MARK: One chat

struct AIThreadSheet: View {
    let thread: CodexThreadMirror
    @ObservedObject var viewModel: OperatorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = thread.remoteWorkState()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(thread.title).csFont(.title3, .bold).lineLimit(3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(viewModel.boardProjectName(thread)).csFont(.body).foregroundStyle(CSColor.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if state != .unknown { CSBadge(text: state.title, tone: aiTone(state)) }
            }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let note = thread.remoteWorkNote {
                        HStack(alignment: .firstTextBaseline, spacing: 6) { CSIcon("warning", .fill, size: 14); Text(note).fixedSize(horizontal: false, vertical: true) }
                            .csFont(.body, .medium).foregroundStyle(aiTone(state).text).padding(.bottom, 10)
                    }
                    if let question = thread.question {
                        // The question as the agent wrote it. It is shown as text and never run.
                        AIWaitingMark().padding(.bottom, 8)
                        Text(aiMarkdown(question.text)).csFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .padding(.bottom, 12)
                    }
                    VStack(spacing: 0) {
                        if !thread.cwd.isEmpty { fact("Folder", (thread.cwd as NSString).abbreviatingWithTildeInPath); CSMacLine() }
                        if let activity = thread.recentActivity { fact("Last step", activity.title); CSMacLine() }
                        fact("Changed", thread.updatedAt == .distantPast ? "—" : thread.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    let preview = aiPreview(thread.preview)
                    if thread.question == nil, !preview.isEmpty {
                        // The Claude app writes a short summary after each turn. cState does not read its messages.
                        CSMacSection(thread.source == .codex ? "Last message" : "Last turn")
                        Text(preview).csFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if !thread.messages.isEmpty {
                        CSMacSection("Recent messages")
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(thread.messages) { message in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(message.role == .user ? "You" : thread.source.appName).csFont(.callout, .semibold).foregroundStyle(CSColor.secondary)
                                    Text(message.text).csFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 12)
            }
            HStack(spacing: 8) {
                if viewModel.boardGrouping == .workflow {
                    CSMacMenuButton(title: "Move to", icon: "squares-four") {
                        viewModel.workflowLanes.map { lane in CSMenuItem(lane) { viewModel.moveToWorkflowLane(lane, thread: thread); dismiss() } }
                    }
                }
                Spacer()
                Button("Close") { dismiss() }.csButton().keyboardShortcut(.cancelAction)
                Button { viewModel.openInApp(thread); dismiss() } label: { CSLabel(thread.question == nil ? "Open in \(thread.source.appName)" : "Answer in \(thread.source.appName)", icon: "arrow-square-out") }.csButton(.primary)
                    // Return runs the action from a hidden button, so no system default button draws white on the action color.
                    .background(Button("") { viewModel.openInApp(thread); dismiss() }.keyboardShortcut(.defaultAction).opacity(0).accessibilityHidden(true))
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
        }
        .frame(width: 520).frame(minHeight: 280, idealHeight: 480, maxHeight: 640).background(CSMac.page).csTypefaceRoot()
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).csFont(.body).foregroundStyle(CSColor.secondary).csWidth(96, alignment: .leading)
            Text(value).csFont(.body).textSelection(.enabled).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        }.csHeight(34)
    }
}

// MARK: Automation

private struct AIAutomation: View {
    @ObservedObject var viewModel: OperatorViewModel
    private var snapshot: OperatorAutomationSnapshot { viewModel.snapshot.automations }

    var body: some View {
        let sessions = snapshot.activeSessionCount
        AIPage {
            CSMacSection("While agents work", first: true)
            VStack(spacing: 0) {
                AISwitch(title: "Keep this Mac awake", note: sessions == 0 ? "No agent works now." : "\(sessions == 1 ? "1 live session" : "\(sessions) live sessions") · \(snapshot.agentNames.joined(separator: ", "))",
                         isOn: snapshot.keepsAwakeForAgents) { viewModel.perform(viewModel.actions.toggleAgentAwake) }
                CSMacLine()
                AISwitch(title: "Wake the display when agents finish", isOn: snapshot.wakeDisplayWhenFinished) { viewModel.perform(viewModel.actions.toggleWakeWhenFinished) }
            }
            CSMacSection("When the work ends")
            VStack(spacing: 0) {
                AISwitch(title: "Sleep this Mac", note: snapshot.finishAction == "sleepMacWhenAgentsFinish" ? "Queued. The Mac sleeps when the last agent finishes." : nil,
                         isOn: snapshot.finishAction == "sleepMacWhenAgentsFinish") { viewModel.perform(viewModel.actions.toggleSleepWhenFinished) }
                CSMacLine()
                AISwitch(title: "Shut down this Mac", note: snapshot.finishAction == "shutdownMacWhenAgentsFinish" ? "Queued. The Mac shuts down when the last agent finishes." : nil,
                         isOn: snapshot.finishAction == "shutdownMacWhenAgentsFinish") { viewModel.perform(viewModel.actions.toggleShutdownWhenFinished) }
            }
            CSMacSection("Diagnostics")
            VStack(spacing: 0) {
                AISwitch(title: "Agent triggers", isOn: snapshot.triggersEnabled) { viewModel.perform(viewModel.actions.toggleAgentTriggers) }
                CSMacLine()
                AISwitch(title: "Detection diagnostics", isOn: snapshot.diagnosticsEnabled) { viewModel.perform(viewModel.actions.toggleDiagnostics) }
                CSMacLine()
                AISwitch(title: "Save local insights", isOn: snapshot.historyEnabled) { viewModel.perform(viewModel.actions.toggleHistory) }
            }
            CSMacFlow {
                Button { viewModel.actions.showInsights() } label: { CSLabel("Open insights", icon: "chart-line-up") }.csButton()
                Button { viewModel.actions.showDiagnostics() } label: { CSLabel("Show diagnostics", icon: "list-bullets") }.csButton()
                Button { viewModel.actions.showSettings() } label: { CSLabel("Settings…", icon: "gear") }.csButton()
            }.padding(.top, 14)
        }
    }
}

/// A row with a switch at its right end.
struct AISwitch: View {
    let title: String
    var note: String? = nil
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in action() })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).csFont(.body, .semibold).lineLimit(1)
                if let note { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(2) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.small).tint(CSColor.action)
        .csHeight(note == nil ? 40 : 50)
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
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for agents").foregroundStyle(CSColor.secondary) }
            } else if found.isEmpty {
                Text("No agent is installed yet. cState finds Claude Code, Codex and others by itself once you install one.")
                    .csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, agent in
                        if index > 0 { CSMacLine() }
                        HStack(spacing: 12) {
                            AIAgentLogo(id: agent.id)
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
            Toggle(isOn: $keepAwake) {
                Text("Keep this Mac awake while agents work").csFont(.body).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small).tint(CSColor.action)
            .padding(.horizontal, 14).csHeight(44)
            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .animation(CSMotion.ease(0.25), value: installed)
        .task {
            installed = await AgentInstallScan.installedIDs()
            scanned = true
        }
    }
}

