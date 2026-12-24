import AppKit
import SwiftUI

// One agent chat: what it is about, its messages and a field to answer it.
// It opens beside the board, the sessions or the Inbox, over the whole page, or in its own window.

@MainActor final class AgentChat: ObservableObject {
    enum Sending: Equatable { case no, starting, running }

    let id: String
    @Published private(set) var thread: CodexThreadMirror
    @Published private(set) var entries: [AgentChatEntry] = []
    /// The model and the mode of the next turn.
    @Published private(set) var facts = AgentChatFacts()
    @Published private(set) var hasEarlier = false
    @Published private(set) var loaded = false
    @Published private(set) var readable = true
    @Published private(set) var route: AgentChatRoute?
    @Published private(set) var sending = Sending.no
    /// The message on its way, until the chat holds it.
    @Published private(set) var pending: CodexThreadMessage?
    @Published private(set) var note: String?
    @Published private(set) var problem: String?
    @Published private(set) var summary: String?
    @Published private(set) var summaryDate: Date?
    @Published private(set) var summarizing = false
    /// What the person chose here in place of the settings of the chat. It counts for turns from cState.
    @Published var choice = AgentTurnSettings()
    /// When this turn started here.
    @Published private(set) var startedAt: Date?
    /// What the person is typing. It stays when the chat closes, until cState quits.
    @Published var draft = ""
    /// The earlier message that the person changes now. It and all after it leave the chat when the new text goes out.
    @Published private(set) var rewind: AgentRewind?
    /// What the field held before that.
    private var aside = ""
    /// The first message that is out of the chat already, while the agent still writes the new one.
    private var cut: String?
    /// When the last answer from here went out, once its turn is over. The app's own record still shows the old question for a while.
    @Published private(set) var answeredAt: Date?
    private var limit = 40
    private var file: URL?
    private var stamp: String?
    private var checked = Date.distantPast, factsAt = Date.distantPast
    private let tail = ClaudeTranscript.Tail()
    private var process: Process?
    private var stopped = false
    /// The message on its way came from the iPhone.
    private var isRemote = false

    init(_ thread: CodexThreadMirror) { id = thread.id; self.thread = thread }

    var source: AgentChatSource { AgentChatSource(thread: thread) }
    /// The settings of the next turn.
    var settings: AgentTurnSettings {
        let model = choice.model ?? facts.settings.model, effort = choice.effort ?? facts.settings.effort
        return AgentTurnSettings(model: model, effort: facts.model(model).map { $0.effort(effort) } ?? effort, mode: choice.mode ?? facts.settings.mode)
    }
    var messages: [CodexThreadMessage] { entries.compactMap(\.message) }
    /// The question that ends the chat, when it has no answer yet.
    private var question: AgentChatStep? {
        guard !isAnswered, case .step(let step)? = entries.last, step.kind == .question else { return nil }
        return step
    }
    /// The answers the open question offers.
    var options: [String]? { sending == .no && pending == nil ? question.flatMap { $0.options.isEmpty ? nil : $0.options } : nil }
    /// What the agent asked and the person has not answered yet.
    var asked: String? { isAnswered ? nil : question?.title ?? thread.question?.text ?? thread.needsAction }
    /// The agent works on a turn now, from here or in its own app.
    var isLive: Bool { sending == .running || pending != nil || asked == nil && !isAnswered && thread.remoteWorkState() == .active }
    /// An answer is on its way, or the app has not written its record since the last one. After that the record is right again.
    func isAnswered(_ thread: CodexThreadMirror) -> Bool { sending != .no || answeredAt.map { $0 > thread.updatedAt } ?? false }
    var isAnswered: Bool { isAnswered(thread) }

    func update(_ next: CodexThreadMirror) { if next != thread { thread = next } }

    /// The views that show the chat now.
    var viewers = 0
    /// Nobody looks, nothing runs and nothing of the person would get lost.
    var isIdle: Bool { viewers <= 0 && draft.isEmpty && rewind == nil && sending == .no && pending == nil && !summarizing && answeredAt == nil && choice == AgentTurnSettings() }

    /// Reads the chat when it changed. Who has it open costs more to find out, so that is asked every 15 seconds, and again right before a message goes out.
    /// The models and the settings change less often, so they are read once a minute.
    func reload() async {
        let source = source, limit = limit, known = file, last = stamp, tail = tail
        let checks = Date().timeIntervalSince(checked) > 15, wantsFacts = Date().timeIntervalSince(factsAt) > 60
        // During a turn from here the agent of cState has the chat open. That is no reason to stop.
        let asksRoute = checks && sending == .no
        let next = await Task.detached(priority: .userInitiated) { () -> (page: AgentChatPage?, same: Bool, file: URL?, stamp: String?, route: AgentChatRoute?, facts: AgentChatFacts?) in
            let file = checks || known == nil ? source.transcript() : known
            let stamp = file.flatMap(AgentChatSource.stamp).map { "\($0) \(limit)" }
            let same = stamp != nil && stamp == last
            return (same ? nil : source.read(limit: limit, transcript: file, tail: tail), same, file, stamp, asksRoute ? source.route() : nil, wantsFacts ? source.facts() : nil)
        }.value
        guard !Task.isCancelled else { return }
        file = next.file
        if checks { checked = Date() }
        if wantsFacts { factsAt = Date() }
        if let route = next.route, route != self.route { self.route = route }
        if let facts = next.facts, facts != self.facts { self.facts = facts }
        guard !next.same else { if !loaded { loaded = true }; return }
        stamp = next.stamp
        // The App Store version reads only the last messages that the board already has.
        let page = next.page ?? (thread.messages.isEmpty ? nil : AgentChatPage(entries: thread.messages.map { .message($0) }, hasEarlier: false))
        if let page {
            let shown = cut.flatMap { cut in page.entries.firstIndex { $0.id == cut } }.map { Array(page.entries[..<$0]) } ?? page.entries
            if shown != entries { entries = shown }
            if page.hasEarlier != hasEarlier { hasEarlier = page.hasEarlier }
            if let pending, page.messages.contains(where: { $0.role == .user && $0.createdAt >= pending.createdAt.addingTimeInterval(-2) && $0.text == pending.text }) { self.pending = nil }
        }
        if readable != (page != nil) { readable = page != nil }
        // Last, so the view that shows the first page has all of it.
        if !loaded { loaded = true }
    }
    func showEarlier() async { limit += 80; await reload() }

    func send(open: @escaping () -> Void) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, sending == .no else { return }
        isRemote = false
        let route = await nextRoute()
        // Only cState can send an old message again, and only while no app has the chat open.
        if rewind != nil, route != .run { sending = .no; problem = Self.closed(route, in: thread.source); return }
        await start(text, route: route, from: rewind, open: open)
    }

    // MARK: Going back

    /// Why an earlier message cannot change now. Nil when it can.
    private static func closed(_ route: AgentChatRoute?, in source: BoardChatSource) -> String? {
        switch route {
        case .run: nil
        case .queue: "Codex has this chat open. Close it in Codex first, then edit the message here."
        case .paste(let why): why + " Close it there first, then edit the message here."
        case nil: "cState still looks at this chat. Try again in a moment."
        }
    }
    /// Puts an earlier message in the field. Nothing changes until the person sends it.
    func edit(_ message: CodexThreadMessage, images: Int) {
        guard sending == .no, pending == nil, let place = entries.firstIndex(where: { $0.id == message.id }) else { return }
        problem = nil; note = nil
        if let why = Self.closed(route, in: thread.source) { note = why; return }
        if rewind == nil { aside = draft }
        rewind = AgentRewind(message: message, images: images, later: entries[(place + 1)...].count { $0.message != nil })
        draft = message.text
        let source = source
        // The agent can still have a reason against it, and the person hears that before the new text is there.
        Task {
            guard let why = await Task.detached(priority: .userInitiated, operation: { source.block(before: message.id) }).value, rewind?.message.id == message.id, sending == .no else { return }
            stopEditing(); note = why
        }
    }
    func undoesFiles(_ on: Bool) { rewind?.undoesFiles = on }
    func stopEditing() {
        guard rewind != nil, sending == .no else { return }
        rewind = nil; draft = aside; aside = ""; problem = nil
    }
    /// The app can open the chat at any time, so this asks again right before a message goes out.
    private func nextRoute() async -> AgentChatRoute {
        sending = .starting; problem = nil; note = nil; stopped = false
        let source = source
        let route = await Task.detached(priority: .userInitiated) { source.route() }.value
        self.route = route
        return route
    }

    /// An answer from the iPhone. The person is not at this Mac, so nothing is copied and no app opens.
    func answer(_ text: String) async throws {
        guard sending == .no else { throw AgentChatFailure.message("\(thread.source.appName) still works on the last message. Send this one when it is done.") }
        let route = await nextRoute()
        if case .paste(let why) = route { sending = .no; throw AgentChatFailure.message(why) }
        isRemote = true
        await start(text, route: route) {}
        // The command for Codex ends at once, and an agent that cannot start ends in a few seconds. Then the iPhone hears why.
        for _ in 0..<(route == .queue ? 40 : 20) where sending != .no { try? await Task.sleep(nanoseconds: 200_000_000) }
        if let problem { throw AgentChatFailure.message(problem) }
    }
    /// The newest messages for the iPhone, and how an answer gets to the agent.
    func remoteContent() async -> CompanionOperatorContent {
        await reload()
        // The answer shows on the iPhone before the agent has written it into the chat.
        var content = CompanionOperatorProjection.threadContent(thread, messages: readable ? messages + (pending.map { [$0] } ?? []) : nil)
        content.isTruncated = content.isTruncated || hasEarlier
        var answer = CompanionOperatorAnswer(isDirect: true, options: options, isWorking: isLive, problem: problem)
        if case .paste(let why)? = route {
            let source = source
            answer.isDirect = false; answer.reason = why
            answer.claudeSession = await Task.detached { source.claudeSession() }.value
        }
        content.answer = answer
        return content
    }

    private func start(_ text: String, route: AgentChatRoute, from rewind: AgentRewind? = nil, open: @escaping () -> Void) async {
        let source = source
        turnRewind = rewind
        do {
            switch route {
            case .paste:
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                sending = .no
                note = "Copied. Paste it in \(thread.source.appName) with ⌘V."
                open()
            case .queue:
                show(text)
                let command = try source.queue(text)
                process = try command.start(input: nil) { [weak self] result in
                    Task { @MainActor in self?.finish(result, text: text, sent: "Sent. \(source.thread.source.appName) reads it when its turn ends.") }
                }
            case .run:
                if let rewind {
                    cut = rewind.message.id
                    if let place = entries.firstIndex(where: { $0.id == rewind.message.id }) { entries = Array(entries[..<place]) }
                }
                show(text)
                let choice = choice
                let command = try await Task.detached(priority: .userInitiated) {
                    try source.turn(choice, extra: rewind.map { try source.goBack(before: $0.message.id, undoesFiles: $0.undoesFiles) } ?? [])
                }.value
                process = try command.start(input: text) { [weak self] result in Task { @MainActor in self?.finish(result, text: text, sent: nil) } }
                sending = .running
            }
        } catch { fail(error.localizedDescription, text: text) }
    }
    func stop() { stopped = true; process?.interrupt() }

    private func show(_ text: String) {
        pending = CodexThreadMessage(id: "pending", role: .user, text: text, createdAt: Date())
        startedAt = pending?.createdAt
        // What the person types on this Mac stays when the answer comes from the iPhone.
        if !isRemote { draft = aside; aside = ""; rewind = nil }
    }
    /// The message that this turn took out of the chat.
    private var turnRewind: AgentRewind?
    /// Reads the chat as the agent has it now, with no message held back.
    private func settle() async {
        cut = nil; stamp = nil
        await reload()
    }
    private func finish(_ result: AgentCommand.Result, text: String, sent: String?) {
        process = nil
        // A stopped turn is in the chat already. Its message must not come back as a draft.
        if stopped { sending = .no; note = "Stopped."; answeredAt = startedAt; Task { await settle(); pending = nil }; return }
        if let problem = source.problem(status: result.status, output: result.output, errors: result.errors) { fail(problem, text: text); return }
        sending = .no; note = sent; answeredAt = startedAt
        Task { await settle(); if sent == nil { pending = nil } }
    }
    private func fail(_ text: String, text message: String) {
        sending = .no; process = nil; problem = text
        Task {
            await settle()
            // The agent can fail after it took the message. Then the message is in the chat and does not come back.
            if pending != nil {
                pending = nil
                if !isRemote, draft.isEmpty || turnRewind != nil {
                    // The old message is still there when the agent did not go back, so the person goes on with its change.
                    if let old = turnRewind, entries.contains(where: { $0.id == old.message.id }) { rewind = old; aside = draft; draft = message }
                    // The old message is gone, so the draft of the person and this message both stay.
                    else { draft = draft.isEmpty ? message : message + "\n\n" + draft }
                }
            }
        }
    }

    func summarize() async {
        guard !summarizing, !messages.isEmpty else { return }
        summarizing = true; problem = nil
        defer { summarizing = false }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-summary-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let source = source, prompt = AgentChatSource.summaryPrompt(messages)
        do {
            let command = try await Task.detached { try source.summaryCommand(output: output) }.value
            let result = try await withCheckedThrowingContinuation { (next: CheckedContinuation<AgentCommand.Result, Error>) in
                do { _ = try command.start(input: prompt) { next.resume(returning: $0) } } catch { next.resume(throwing: error) }
            }
            let raw = (try? String(contentsOf: output, encoding: .utf8)) ?? result.output
            let text = AgentChatSource.summaryText(raw)
            guard result.status == 0, !text.isEmpty else { throw AgentChatFailure.message(result.errors.split(separator: "\n").last.map { String($0.prefix(300)) } ?? "\(thread.source.appName) wrote no summary.") }
            summary = text; summaryDate = Date()
        } catch { problem = error.localizedDescription }
    }
}

/// The chats that were opened since cState started. A chat keeps its draft and a running turn when its panel closes.
@MainActor final class AgentChats {
    static let shared = AgentChats()
    private var chats: [String: AgentChat] = [:]
    func chat(_ thread: CodexThreadMirror) -> AgentChat {
        if let chat = chats[thread.id] { chat.update(thread); return chat }
        // A long chat takes megabytes. One that is closed and holds nothing of the person goes, and it is read again when it opens.
        if chats.count >= 6 { chats = chats.filter { !$0.value.isIdle } }
        let chat = AgentChat(thread); chats[thread.id] = chat
        return chat
    }
    func isAnswered(_ thread: CodexThreadMirror) -> Bool { chats[thread.id]?.isAnswered(thread) ?? false }
}

extension View {
    /// Opens the chosen chat beside this pane.
    @MainActor func agentChatSide(_ viewModel: OperatorViewModel) -> some View {
        csMacSide(item: Binding(get: { viewModel.selectedCodexThread }, set: { viewModel.selectedCodexThread = $0 }), id: { "chat-" + $0.id }, title: { $0.title },
                  header: { AnyView(AgentChatHeader(chat: AgentChats.shared.chat($0), viewModel: viewModel, isWindow: $1)) }) {
            AgentChatView(chat: AgentChats.shared.chat($0), viewModel: viewModel)
        }
    }
}

// MARK: Top

/// The title of the chat, its state and its few actions, in one bar.
struct AgentChatHeader: View {
    @ObservedObject var chat: AgentChat
    @ObservedObject var viewModel: OperatorViewModel
    /// The window has room for the name of the main action.
    let isWindow: Bool
    @State private var showsSummary = false
    @CSScale private var scale

    private var thread: CodexThreadMirror { chat.thread }
    private var state: (text: String, color: Color)? {
        if chat.isLive { return ("Working", CSColor.action) }
        if chat.asked != nil { return ("Waiting for you", CSColor.action) }
        let state = thread.remoteWorkState()
        return chat.isAnswered || state == .unknown ? nil : (state.title, aiTone(state).fill)
    }

    private func line(hasProject: Bool) -> some View {
        HStack(spacing: 5) {
            if let state {
                Circle().fill(state.color).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(state.text).foregroundStyle(.primary).fixedSize()
                dot
            }
            if hasProject {
                Text(viewModel.boardProjectName(thread)).lineLimit(1).help((thread.cwd as NSString).abbreviatingWithTildeInPath)
                dot
            }
            Text(relativeTime(thread.updatedAt)).monospacedDigit().fixedSize().help(thread.updatedAt.formatted(date: .long, time: .shortened))
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            CSAgentMark(id: thread.source.agentID, size: 17).padding(7)
                .background((CSAgentMark.color(of: thread.source.agentID) ?? CSMac.icon).opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(thread.title).csFont(.body, .semibold).lineLimit(1).truncationMode(.tail).accessibilityAddTraits(.isHeader)
                // A narrow panel leaves the project out. The folder menu under the field has it too.
                ViewThatFits(in: .horizontal) { line(hasProject: true); line(hasProject: false) }
                .csFont(.footnote).foregroundStyle(CSColor.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)

            if canSummarize || chat.summary != nil || !turn.isEmpty {
                Button { showsSummary.toggle() } label: { CSIcon("sparkle", .bold, size: 15) }
                    .buttonStyle(CSMacIconButtonStyle()).help("Summary").accessibilityLabel("Summary")
                    .popover(isPresented: $showsSummary, arrowEdge: .bottom) { summary }
            }
            if viewModel.boardGrouping == .workflow {
                CSMacMenuButton(title: "Move to", icon: "squares-four", compact: true) {
                    viewModel.workflowLanes.map { lane in CSMenuItem(lane) { viewModel.moveToWorkflowLane(lane, thread: thread) } }
                }
                .padding(.horizontal, 4)
            }
            Group {
                if isWindow {
                    Button { viewModel.openInApp(thread) } label: {
                        CSLabel("Open in \(thread.source.appName)", icon: "arrow-square-out")
                    }.csButton().padding(.leading, 6)
                } else {
                    Button { viewModel.openInApp(thread) } label: { CSIcon("arrow-square-out", .bold, size: 15) }
                        .buttonStyle(CSMacIconButtonStyle()).accessibilityLabel("Open in \(thread.source.appName)")
                }
            }
            .disabled(chat.sending == .running).help(chat.sending == .running ? "Wait for the reply first. Two programs in one chat can lose messages." : "Open this chat in \(thread.source.appName)")
        }
        .animation(CSMac.ease(0.2), value: state?.text)
    }
    private var dot: some View { Text("·").accessibilityHidden(true) }

    // MARK: Summary

    private var canSummarize: Bool { CStateAgentLauncher.canStart && thread.source != .openCode && chat.entries.contains { $0.message != nil } }
    /// What the app itself wrote about the last turn.
    private var turn: String { thread.source == .claudeApp ? aiPreview(thread.preview) : "" }
    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Summary").csFont(.body, .semibold).accessibilityAddTraits(.isHeader)
                if let date = chat.summaryDate { Text("\(thread.source.appName), \(date.formatted(date: .omitted, time: .shortened))").csFont(.footnote).foregroundStyle(CSColor.secondary) }
            }
            if let text = chat.summary ?? (turn.isEmpty ? nil : turn) {
                ScrollView { AgentText(text: text, folder: thread.cwd) }.frame(maxHeight: 320 * scale).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(thread.source.appName) can sum up this chat in a few lines.").csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = chat.problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true) }
            if canSummarize {
                HStack(spacing: 10) {
                    Button { Task { await chat.summarize() } } label: { Text(chat.summarizing ? "Writing…" : chat.summary == nil ? "Summarize chat" : "Update") }.csButton().disabled(chat.summarizing)
                    if chat.summarizing { ProgressView().controlSize(.small) } else { Text("Counts toward your \(thread.source.appName) usage").csFont(.footnote).foregroundStyle(CSColor.secondary) }
                }
                .padding(.top, 2)
            }
        }
        .padding(16).frame(width: 360 * scale, alignment: .leading)
    }
}

// MARK: Chat

struct AgentChatView: View {
    @ObservedObject var chat: AgentChat
    @ObservedObject var viewModel: OperatorViewModel
    /// The column of the chat. It grows with the text, so a line keeps its number of words.
    fileprivate static let width: CGFloat = 680
    @State private var isSeen = false
    @CSScale private var scale

    private var thread: CodexThreadMirror { chat.thread }

    var body: some View {
        VStack(spacing: 0) {
            AgentTranscript(entries: chat.entries, pending: chat.pending, asked: chat.asked, isLive: chat.isLive, startedAt: chat.sending == .running ? chat.startedAt : nil,
                            hasEarlier: chat.hasEarlier, loaded: chat.loaded, readable: chat.readable, source: thread.source, folder: thread.cwd, editing: chat.rewind?.message.id,
                            edit: CStateAgentLauncher.canStart ? { chat.edit($0, images: $1) } : nil) { await chat.showEarlier() }
                .equatable()
            composer
        }
        .background(CSMac.page)
        .onChange(of: viewModel.snapshot.refreshedAt) { _ in
            if let next = viewModel.snapshot.codexThreads.first(where: { $0.id == chat.id }) { chat.update(next) }
        }
        .onAppear { chat.viewers += 1 }
        .onDisappear { chat.viewers -= 1 }
        .csMacSeen { isSeen = $0 }
        // A chat that nobody can see is not read. It reads at once when it comes back.
        .task(id: isSeen) {
            while !Task.isCancelled, isSeen || !chat.loaded {
                await chat.reload()
                let busy = chat.sending != .no || chat.pending != nil || thread.status == .running
                try? await Task.sleep(for: .seconds(busy ? 1.5 : 5), tolerance: .seconds(busy ? 0.15 : 0.5))
            }
        }
    }

    // MARK: Answer

    private var composer: some View {
        var paste: String? { if case .paste(let why)? = chat.route { return why }; return nil }
        let empty = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let running = chat.sending == .running, ready = !empty && chat.sending == .no && chat.route != nil
        return VStack(alignment: .leading, spacing: 8) {
            if let options = chat.options, chat.rewind == nil { answers(options) }
            if let problem = chat.problem { notice(problem, icon: "warning-circle", tone: .red) }
            else if let note = thread.remoteWorkNote, !chat.isAnswered { notice(note, icon: "warning", tone: aiTone(thread.remoteWorkState())) }
            VStack(alignment: .leading, spacing: 6) {
                if let rewind = chat.rewind { AgentRewindLine(chat: chat, rewind: rewind) }
                AgentComposerField(text: $chat.draft, placeholder: chat.rewind != nil ? "Your new message" : chat.asked == nil ? "Message \(thread.source.appName)" : "Answer \(thread.source.appName)", editing: chat.rewind?.message.id, onSend: send)
                    .padding(.horizontal, 8).padding(.top, 6)
                HStack(spacing: 8) {
                    AgentTurnMenus(chat: chat, folder: viewModel.boardProjectName(thread))
                    Spacer(minLength: 0)
                    AgentSendButton(isRunning: running, isReady: ready, isStarting: chat.sending == .starting, copiesTo: paste == nil ? nil : thread.source.appName) { if running { chat.stop() } else { send() } }
                }
            }
            .padding(8)
            .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let line = chat.note ?? paste.map({ $0 + " Your message is copied, and the chat opens there." }) {
                Text(line).csFont(.footnote).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
            }
        }
        .padding(.horizontal, CSMac.margin).padding(.bottom, 14)
        .frame(maxWidth: Self.width * scale + CSMac.margin * 2).frame(maxWidth: .infinity)
    }

    /// The answers the agent offers. A click writes one in the field, so the person can add to it before it goes out.
    private func answers(_ options: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button { chat.draft = option } label: {
                    HStack(spacing: 10) {
                        Text("\(index + 1)").csFont(.footnote, .semibold).monospacedDigit().foregroundStyle(CSColor.secondary).csWidth(20).csHeight(20).background(CSMac.fillPress, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(option).csFont(.body, .medium).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        if chat.draft == option { CSIcon("check", .bold, size: 13) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                }
                .buttonStyle(AgentPillStyle(radius: 12, isFilled: true)).accessibilityAddTraits(chat.draft == option ? .isSelected : [])
            }
        }
    }
    private func notice(_ text: String, icon: String, tone: CSTone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            CSIcon(icon, .fill, size: 13).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            Text(text).lineLimit(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .csFont(.callout).foregroundStyle(tone.text).padding(.horizontal, 16)
    }
    private func send() {
        guard chat.route != nil else { return }
        Task { await chat.send { viewModel.openInApp(thread) } }
    }
}

/// Over the field while an earlier message changes: what leaves the chat, what stays, and the way out.
private struct AgentRewindLine: View {
    @ObservedObject var chat: AgentChat
    let rewind: AgentRewind
    private var source: BoardChatSource { chat.thread.source }

    private var words: String {
        let later = rewind.later == 0 ? "It replaces the old message." : rewind.later == 1 ? "The message after it leaves the chat." : "The \(rewind.later) messages after it leave the chat."
        let images = rewind.images == 0 ? "" : rewind.images == 1 ? " Its image does not go out again." : " Its images do not go out again."
        return later + images + (rewind.undoesFiles ? "" : " Files stay as they are.")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                CSIcon("pencil-simple", .bold, size: 14).foregroundStyle(CSMac.icon).csWidth(20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Edit an earlier message").csFont(.callout, .semibold)
                    Text(words).csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button("Cancel") { chat.stopEditing() }.csButton().fixedSize()
            }
            if source.canUndoFiles {
                Toggle(isOn: Binding(get: { rewind.undoesFiles }, set: { chat.undoesFiles($0) })) {
                    Text("Also undo the file changes that \(source.appName) made since then").csFont(.callout).fixedSize(horizontal: false, vertical: true)
                }.toggleStyle(CSMacCheckStyle()).padding(.leading, 30)
            }
        }
        .padding(.leading, 8).padding(.trailing, 4).padding(.top, 4).padding(.bottom, 6)
        .accessibilityElement(children: .contain)
    }
}

/// The round button of the composer. The arrow turns into a stop mark while the agent works.
/// When the app has the chat open, the button says that it copies.
private struct AgentSendButton: View {
    let isRunning: Bool
    let isReady: Bool
    let isStarting: Bool
    /// The app that gets the copied message.
    let copiesTo: String?
    let action: () -> Void
    @State private var hover = false
    @CSScale private var scale
    var body: some View {
        let on = isRunning || isReady, copies = copiesTo != nil && !isRunning
        Button(action: action) {
            HStack(spacing: 6) {
                if copies { CSIcon("copy", .bold, size: 14); Text("Copy and open").lineLimit(1).fixedSize() }
                else { CSMacSwapIcon("arrow-up", "stop", on: isRunning, weight: .bold, toWeight: .fill, size: 14) }
            }
            .csFont(.callout, .semibold)
            .foregroundStyle(isRunning ? CSMac.page : isReady ? CSColor.onAction : CSColor.secondary)
            .padding(.horizontal, copies ? 12 : 0).frame(minWidth: 28 * scale, minHeight: 28 * scale)
            .background(isRunning ? Color.primary : isReady ? (hover ? CSMac.orangeHover : CSColor.action) : CSMac.fillPress, in: Capsule())
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(CSPressStyle(scale: 0.95)).disabled(!on).onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover).animation(CSMac.ease(0.16), value: on)
        .help(isRunning ? "Stop this turn" : isStarting ? "Sending…" : copiesTo.map { "Copies the message and opens the chat in \($0)" } ?? "Send (Return)")
        .accessibilityLabel(isRunning ? "Stop" : copies ? "Copy and open" : "Send")
    }
}

/// A quiet control on the fill of the composer. Its own fill comes under the pointer.
private struct AgentPillStyle: ButtonStyle {
    var radius: CGFloat = 8
    var isFilled = false
    /// The list of the control is open.
    var isOpen = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, radius: radius, isFilled: isFilled, isOpen: isOpen) }
    private struct Face: View {
        let configuration: Configuration
        let radius: CGFloat
        let isFilled: Bool
        let isOpen: Bool
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .background(configuration.isPressed || isOpen ? CSMac.fillPress : hover ? CSMac.fillHover : isFilled ? CSMac.fill : .clear, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .contentShape(Rectangle()).contentShape(.focusEffect, RoundedRectangle(cornerRadius: radius, style: .continuous)).scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

// MARK: Menus

/// The colors of the steps, the modes and the code. Green, amber and red stay for a state.
enum AgentTint {
    static let blue = CSMac.dynamic(0x0A66C8, 0x6CB2FF), indigo = CSMac.dynamic(0x4B49C8, 0xA3A1FF), purple = CSMac.dynamic(0x8A3FC7, 0xC79BF2)
    static let teal = CSMac.dynamic(0x0B7587, 0x5CC8DA), pink = CSMac.dynamic(0xC0306B, 0xF59ABF), gold = CSMac.dynamic(0x8A6100, 0xF2C94C), slate = CSMac.dynamic(0x5B5F66, 0xB6BBC2)
}
extension AgentTurnMode {
    var icon: String { switch self { case .manual: "hand-waving"; case .acceptEdits: "pencil-simple"; case .plan: "list-bullets"; case .auto: "lightning"; case .bypass: "shield-warning" } }
    var tint: Color { switch self { case .manual: AgentTint.blue; case .acceptEdits: AgentTint.purple; case .plan: AgentTint.teal; case .auto: AgentTint.gold; case .bypass: CSTone.red.text } }
}

/// Five bars. The filled ones show the effort, so each effort has its own icon and its own color.
struct AgentEffortMark: View {
    let effort: String
    @CSScale private var scale
    static func level(_ effort: String) -> Int { switch effort { case "none", "minimal": 0; case "low": 1; case "medium": 2; case "high": 3; case "xhigh": 4; default: 5 } }
    static func tint(_ effort: String) -> Color {
        switch level(effort) { case 0: AgentTint.slate; case 1: AgentTint.teal; case 2: AgentTint.blue; case 3: AgentTint.indigo; case 4: AgentTint.purple; default: AgentTint.pink }
    }
    var body: some View {
        HStack(alignment: .bottom, spacing: 1.25 * scale) {
            ForEach(1..<6, id: \.self) { bar in
                Capsule().fill(Self.tint(effort).opacity(bar <= Self.level(effort) ? 1 : 0.28)).frame(width: 2 * scale, height: (3 + 2 * CGFloat(bar)) * scale)
            }
        }
        .frame(width: 15 * scale, height: 15 * scale).animation(.easeOut(duration: 0.16), value: effort).accessibilityHidden(true)
    }
}

/// The picture of a value in the composer and in its list.
private enum AgentGlyph {
    case icon(String, Color), agent(String), effort(String)
    @ViewBuilder @MainActor var view: some View {
        switch self {
        case .icon(let name, let tint): CSIcon(name, size: 15).foregroundStyle(tint)
        case .agent(let id): CSAgentMark(id: id, size: 14)
        case .effort(let effort): AgentEffortMark(effort: effort)
        }
    }
}

/// One line of a list in the composer.
private struct AgentChoice: Identifiable {
    let id: String
    let title: String
    var note: String?
    var glyph: AgentGlyph?
    var isOn = false
    /// It shows, but nobody can choose it. The note says why.
    var isBlocked = false
    /// The grey title over this line and the ones after it.
    var header: String?
    let run: () -> Void
}

/// Where the next turn runs, what it may do, and with which model. Each one is a list.
private struct AgentTurnMenus: View {
    @ObservedObject var chat: AgentChat
    let folder: String

    private enum Part { case folder, mode, model, effort }
    /// cState runs the turn itself only when no app has the chat open. The app sets these values in all other cases.
    private var canChoose: Bool { chat.route == .run && chat.sending == .no }
    private var app: String { chat.thread.source.appName }
    private var agent: String { chat.thread.source.agentID }
    private var settings: AgentTurnSettings { chat.settings }
    private var model: AgentModelChoice? { chat.facts.model(settings.model) }

    var body: some View {
        // In a narrow panel the words go first and the icons stay. The model and the effort keep their words the longest.
        ViewThatFits(in: .horizontal) {
            row([.folder, .mode, .model, .effort])
            row([.mode, .model, .effort])
            row([.model, .effort])
            row([.effort])
            row([])
        }
    }
    private func row(_ words: Set<Part>) -> some View {
        HStack(spacing: 0) {
            AgentMenu(name: "Folder", title: folder, glyph: .icon("folder", AgentTint.blue), showsTitle: words.contains(.folder), help: (chat.thread.cwd as NSString).abbreviatingWithTildeInPath, choices: folders)
            if let mode = settings.mode {
                AgentMenu(name: "What \(app) may do", title: mode.title, glyph: .icon(mode.icon, mode.tint), showsTitle: words.contains(.mode), help: help(mode.note), choices: canChoose ? modes : nil)
            }
            if let id = settings.model {
                AgentMenu(name: "Model", title: model?.name ?? AgentChatSource.modelName(id), glyph: .agent(agent), showsTitle: words.contains(.model), help: help("Model"), choices: canChoose ? models : nil)
            }
            if let effort = settings.effort {
                AgentMenu(name: "Effort", title: AgentChatFacts.effortName(effort), glyph: .effort(effort), showsTitle: words.contains(.effort), help: help("Effort: " + AgentChatFacts.effortName(effort)), choices: canChoose ? efforts : nil)
            }
        }
        .fixedSize()
    }
    private func help(_ text: String) -> String { canChoose ? text + ". For messages you send from here." : chat.sending == .no ? "\(text). Change it in \(app)." : text }

    private func folders() -> [AgentChoice] {
        let path = chat.thread.cwd, url = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: path) else {
            return [AgentChoice(id: "none", title: (path as NSString).lastPathComponent, note: "This folder is not on this Mac", glyph: .icon("folder", CSColor.secondary), isBlocked: true) {}]
        }
        return [
            AgentChoice(id: "finder", title: "Show in Finder", glyph: .icon("folder-open", AgentTint.blue), header: (path as NSString).abbreviatingWithTildeInPath) { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            AgentChoice(id: "terminal", title: "Open in Terminal", glyph: .icon("terminal-window", AgentTint.indigo)) {
                guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
                NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
            },
            AgentChoice(id: "copy", title: "Copy path", glyph: .icon("copy", CSMac.icon)) { CSClipboard.copy(path) },
        ]
    }
    private func modes() -> [AgentChoice] {
        AgentTurnMode.allCases.enumerated().map { index, mode in
            let block = mode == .bypass ? chat.facts.bypassBlock : nil
            return AgentChoice(id: mode.rawValue, title: mode == .bypass ? "Bypass permissions" : mode.title, note: block ?? mode.note, glyph: .icon(mode.icon, mode.tint),
                               isOn: settings.mode == mode, isBlocked: block != nil, header: index == 0 ? "What \(app) may do" : nil) { chat.choice.mode = mode }
        }
    }
    private func models() -> [AgentChoice] {
        let all = chat.facts.models, own = chat.facts.model(chat.facts.settings.model)?.id, list = all.filter { !$0.isOlder } + all.filter(\.isOlder)
        let older = list.first(where: \.isOlder)?.id
        return list.map { item in
            AgentChoice(id: item.id, title: item.name, note: item.id == own ? "The model of this chat" : nil, isOn: item.id == model?.id,
                        header: item.id == older ? "Older models" : item.id == list.first?.id ? "Model" : nil) { chat.choice.model = item.id }
        }
    }
    private func efforts() -> [AgentChoice] {
        (model?.efforts ?? AgentChatFacts.efforts).enumerated().map { index, effort in
            AgentChoice(id: effort, title: AgentChatFacts.effortName(effort), glyph: .effort(effort), isOn: settings.effort == effort, header: index == 0 ? "Effort" : nil) { chat.choice.effort = effort }
        }
    }
}

/// One value of the composer: a colored icon and its name. With `choices` it opens a list and shows a caret.
private struct AgentMenu: View {
    /// What the value is, for VoiceOver.
    let name: String
    let title: String
    let glyph: AgentGlyph
    let showsTitle: Bool
    let help: String
    let choices: (() -> [AgentChoice])?
    @State private var isOpen = false
    var body: some View {
        if let choices {
            Button { isOpen.toggle() } label: { face(isMenu: true) }.buttonStyle(AgentPillStyle(isOpen: isOpen)).help(help)
                .accessibilityLabel(name).accessibilityValue(title).accessibilityHint(help)
                // The list opens over the control, because the composer stands at the end of the window.
                .popover(isPresented: $isOpen, arrowEdge: .top) { AgentPicker(choices: choices()) { isOpen = false } }
        } else { face(isMenu: false).help(help).accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(title) }
    }
    private func face(isMenu: Bool) -> some View {
        HStack(spacing: 5) {
            glyph.view
            if showsTitle { Text(title).foregroundStyle(isMenu ? Color.primary : CSColor.secondary) }
            if isMenu { CSIcon("caret-down", .bold, size: 8).foregroundStyle(CSColor.secondary) }
        }
        .csFont(.callout).lineLimit(1).padding(.horizontal, 7).csHeight(28)
    }
}

/// Gives the keys to the list that opened last. A list that closes slowly must not take the keys of the next one.
@MainActor private final class AgentPickerKeys {
    static let shared = AgentPickerKeys()
    private var owner: UUID?
    private var handler: ((NSEvent) -> Bool)?
    private var monitor: Any?
    func take(_ id: UUID, _ handler: @escaping (NSEvent) -> Bool) {
        owner = id; self.handler = handler
        if monitor == nil { monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handler?(event) == true ? nil : event } }
    }
    func release(_ id: UUID) {
        guard owner == id else { return }
        owner = nil; handler = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// The list of one value. A system menu has its own text size and hides its icons on macOS 27, so this is a view of cState.
private struct AgentPicker: View {
    let choices: [AgentChoice]
    let close: () -> Void
    /// The line under the pointer or the arrow keys.
    @State private var current: String?
    @State private var id = UUID()
    /// Where the pointer stood at the last key. A list that scrolls under a still pointer must not take the line back.
    @State private var still: NSPoint?
    /// The letters of a name, typed one after the other.
    @State private var typed = (text: "", at: Date.distantPast)
    @CSScale private var scale

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(choices) { choice in
                        if let header = choice.header {
                            Text(header).csFont(.footnote, .medium).foregroundStyle(CSColor.secondary).lineLimit(1).truncationMode(.middle)
                                .padding(.horizontal, 8).padding(.top, choice.id == choices.first?.id ? 3 : 10).padding(.bottom, 3).accessibilityAddTraits(.isHeader)
                        }
                        row(choice).id(choice.id)
                    }
                }
                .padding(6)
            }
            .frame(width: (choices.contains { $0.note != nil && $0.glyph != nil } ? 310 : 230) * scale).frame(maxHeight: 480 * min(max(scale, 1), 1.25)).fixedSize(horizontal: false, vertical: true)
            .onAppear {
                current = choices.first(where: \.isOn)?.id
                if let current { scroll.scrollTo(current, anchor: .center) }
                AgentPickerKeys.shared.take(id) { press($0, scroll) }
            }
            .onDisappear { AgentPickerKeys.shared.release(id) }
        }
    }
    private func row(_ choice: AgentChoice) -> some View {
        Button { pick(choice) } label: {
            HStack(spacing: 9) {
                if let glyph = choice.glyph { glyph.view.csWidth(18).opacity(choice.isBlocked ? 0.5 : 1) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.title).csFont(.body, choice.isOn ? .medium : .regular).foregroundStyle(choice.isBlocked ? CSColor.secondary : .primary)
                    if let note = choice.note { Text(note).csFont(.footnote).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 4)
                if choice.isOn { CSIcon("check", .bold, size: 13) } else if choice.isBlocked { CSIcon("lock-simple", size: 13).foregroundStyle(CSColor.secondary) }
            }
            .multilineTextAlignment(.leading).padding(.horizontal, 8).padding(.vertical, 6 * scale)
            .background(current == choice.id && !choice.isBlocked ? CSMac.fillHover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(Bare()).disabled(choice.isBlocked).onHover { inside in
            guard inside, NSEvent.mouseLocation != still else { return }
            still = nil; current = choice.id
        }
        .accessibilityAddTraits(choice.isOn ? .isSelected : [])
    }
    /// The plain style fades a blocked line so much that nobody can read the reason.
    private struct Bare: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label } }
    private func pick(_ choice: AgentChoice) { guard !choice.isBlocked else { return }; close(); choice.run() }
    /// The keys of a menu: the arrows, Home and End, Return, Space, Escape, and the first letters of a name.
    private func press(_ event: NSEvent, _ scroll: ScrollViewProxy) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        let open = choices.filter { !$0.isBlocked }, index = open.firstIndex { $0.id == current }
        func go(_ next: Int) {
            guard open.indices.contains(next) else { return }
            still = NSEvent.mouseLocation; current = open[next].id; scroll.scrollTo(open[next].id)
        }
        switch event.keyCode {
        case 125: go(min(open.count - 1, (index ?? -1) + 1))
        case 126: go(max(0, (index ?? open.count) - 1))
        case 115: go(0)
        case 119: go(open.count - 1)
        case 36, 76: if let index { pick(open[index]) }
        case 49 where !isTyping: if let index { pick(open[index]) }
        case 53: close()
        default:
            guard let letters = event.characters, let first = letters.unicodeScalars.first, CharacterSet.alphanumerics.union(.punctuationCharacters).union(.whitespaces).contains(first) else { return false }
            typed = (isTyping ? typed.text + letters : letters, Date())
            if let match = open.firstIndex(where: { $0.title.lowercased().hasPrefix(typed.text.lowercased()) }) { go(match) }
        }
        return true
    }
    private var isTyping: Bool { Date().timeIntervalSince(typed.at) < 1 }
}

// MARK: Transcript

/// One piece of the transcript as it shows. The work between two messages folds into one line.
private enum AgentChatPart: Equatable, Identifiable {
    case person(CodexThreadMessage, images: Int)
    case agent(CodexThreadMessage)
    /// `seconds` is there when the work also holds short messages. Then its time says more than its steps.
    case work(id: String, entries: [AgentChatEntry], seconds: TimeInterval?)

    var id: String { switch self { case .person(let m, _), .agent(let m): m.id; case .work(let id, _, _): "work-" + id } }

    /// A message this long is an answer, also when the agent went on to work after it.
    static let answer = 600

    static func parts(_ entries: [AgentChatEntry], isLive: Bool) -> [AgentChatPart] {
        var parts: [AgentChatPart] = [], turn: [AgentChatEntry] = [], since: Date?
        func close(live: Bool) {
            defer { turn = [] }
            let last = turn.lastIndex { $0.message != nil }
            var run: [AgentChatEntry] = []
            func fold(until end: Date?) {
                defer { run = [] }
                guard let first = run.first else { return }
                let steps = run.contains { $0.message == nil }, notes = run.contains { $0.message != nil }
                guard steps else { parts += run.compactMap { $0.message.map(AgentChatPart.agent) }; return }
                let from = since ?? first.createdAt, to = end ?? run.last?.createdAt ?? from
                let seconds = from == .distantPast ? 0 : to.timeIntervalSince(from)
                parts.append(.work(id: first.id, entries: run, seconds: notes && seconds >= 1 ? seconds : nil))
            }
            for (index, entry) in turn.enumerated() {
                if let message = entry.message, live || index == last || message.text.count >= answer {
                    fold(until: message.createdAt)
                    parts.append(.agent(message)); since = message.createdAt
                } else { run.append(entry) }
            }
            fold(until: nil)
        }
        for entry in entries {
            if case .message(let message, let images) = entry, message.role == .user {
                close(live: false)
                parts.append(.person(message, images: images)); since = message.createdAt
            } else { turn.append(entry) }
        }
        close(live: isLive)
        return parts
    }
}

private struct AgentTranscript: View, Equatable {
    let entries: [AgentChatEntry]
    let pending: CodexThreadMessage?
    let asked: String?
    let isLive: Bool
    let startedAt: Date?
    let hasEarlier: Bool
    let loaded: Bool
    let readable: Bool
    let source: BoardChatSource
    let folder: String
    /// The message that the person changes. It and the ones after it are pale, because they leave the chat.
    let editing: String?
    let edit: ((CodexThreadMessage, Int) -> Void)?
    let earlier: () async -> Void

    @State private var atEnd = true
    /// The transcript shows once it stands at its end, so it does not jump there in sight.
    @State private var placed = false
    @State private var loadsEarlier = false
    @CSScale private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (a: Self, b: Self) -> Bool {
        a.entries == b.entries && a.pending == b.pending && a.asked == b.asked && a.isLive == b.isLive && a.startedAt == b.startedAt && a.hasEarlier == b.hasEarlier
            && a.loaded == b.loaded && a.readable == b.readable && a.source == b.source && a.folder == b.folder && a.editing == b.editing
    }

    var body: some View {
        let parts = AgentChatPart.parts(entries, isLive: isLive)
        let lastAnswer = parts.last { if case .agent = $0 { return true }; return false }?.id
        let leaves = editing.flatMap { id in parts.firstIndex { $0.id == id } } ?? .max
        GeometryReader { area in
            ScrollViewReader { scroll in
                ScrollView {
                    // Not lazy: the pages are short, and a lazy list guesses heights and jumps.
                    VStack(alignment: .leading, spacing: 0) {
                        if hasEarlier { earlierButton(scroll, first: parts.first?.id) }
                        ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                            row(part, isLast: part.id == lastAnswer && !isLive, endsTurn: endsTurn(parts, index)).id(part.id)
                                .opacity(index >= leaves ? 0.35 : 1).animation(CSMac.ease(0.16), value: leaves)
                                .padding(.top, index == 0 ? 0 : gap(parts[index - 1], part))
                        }
                        if let pending {
                            AgentPersonMessage(text: pending.text, images: 0).padding(.top, 28)
                                .transition(.asymmetric(insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)), removal: .identity))
                        }
                        // The end of the transcript already holds the question when the messages can be read.
                        if let asked, loaded, !readable || entries.last?.message?.role != .agent { AgentText(text: asked, folder: folder).padding(.top, 20) }
                        if isLive { AgentWorking(source: source, step: currentStep, since: startedAt ?? lastRequest).padding(.top, 20) }
                        if loaded, !readable, asked == nil { empty(unreadable) }
                        else if loaded, readable, entries.isEmpty, pending == nil { empty("No messages yet.") }
                        Color.clear.frame(height: 24).id("end")
                    }
                    .animation(CSMac.ease(0.22), value: pending?.createdAt)
                    .padding(.horizontal, CSMac.margin).padding(.top, 12)
                    .frame(maxWidth: AgentChatView.width * scale + CSMac.margin * 2, alignment: .leading).frame(maxWidth: .infinity)
                    .background(GeometryReader { content in
                        Color.clear.preference(key: AgentChatEndKey.self, value: content.frame(in: .named("chat")).maxY - area.size.height < 48)
                    })
                }
                .coordinateSpace(name: "chat")
                .onPreferenceChange(AgentChatEndKey.self) { if atEnd != $0 { atEnd = $0 } }
                .opacity(placed ? 1 : 0)
                .overlay { if !loaded { ProgressView().controlSize(.small).accessibilityLabel("Reading the chat") } }
                .overlay(alignment: .top) { edge(.top) }
                .overlay(alignment: .bottom) { edge(.bottom) }
                .overlay(alignment: .bottom) { endButton(scroll) }
                .onAppear { if loaded { place(scroll) } }
                .onChange(of: loaded) { _ in place(scroll) }
                .onChange(of: entries.last?.id) { _ in if atEnd, placed { follow(scroll) } }
                .onChange(of: isLive) { _ in if atEnd, placed { follow(scroll) } }
                .onChange(of: pending?.createdAt) { if $0 != nil { follow(scroll) } }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// A short note between two steps has no tools under it, so the notes stand close to the work.
    private func endsTurn(_ parts: [AgentChatPart], _ index: Int) -> Bool {
        if case .agent(let message) = parts[index], message.text.count >= AgentChatPart.answer { return true }
        guard index + 1 < parts.count else { return !isLive }
        if case .person = parts[index + 1] { return true }
        return !isLive && index + 2 == parts.count
    }
    @ViewBuilder private func row(_ part: AgentChatPart, isLast: Bool, endsTurn: Bool) -> some View {
        switch part {
        case .person(let message, let images): AgentPersonMessage(text: message.text, images: images, date: message.createdAt, edit: message.text.isEmpty ? nil : edit.map { edit in { edit(message, images) } })
        case .agent(let message): AgentAnswer(message: message, folder: folder, isLast: isLast, hasTools: endsTurn).equatable()
        case .work(_, let entries, let seconds): AgentWork(entries: entries, seconds: seconds, folder: folder)
        }
    }
    /// More room before a new request, less between an answer and the work around it.
    private func gap(_ before: AgentChatPart, _ part: AgentChatPart) -> CGFloat {
        if case .person = part { return 24 }
        // The hidden tools of a request already keep some room.
        if case .person = before { return 2 }
        if case .agent = before { return 8 }
        return 12
    }
    private var currentStep: AgentChatStep? { if case .step(let step)? = entries.last { return step }; return nil }
    private var lastRequest: Date? { entries.last { $0.message?.role == .user }.map(\.createdAt).flatMap { $0 == .distantPast ? nil : $0 } }

    private func edge(_ side: VerticalEdge) -> some View {
        LinearGradient(colors: [CSMac.page, CSMac.page.opacity(0)], startPoint: side == .top ? .top : .bottom, endPoint: side == .top ? .bottom : .top)
            // The scroll bar stays clear.
            .frame(height: side == .top ? 12 : 20).padding(.trailing, 14).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func earlierButton(_ scroll: ScrollViewProxy, first: String?) -> some View {
        Button {
            loadsEarlier = true
            Task {
                await earlier()
                loadsEarlier = false
                // The message at the top stays where it was.
                DispatchQueue.main.async { if let first { scroll.scrollTo(first, anchor: .top) } }
            }
        } label: { Text(loadsEarlier ? "Loading…" : "Show earlier messages") }
            .csButton().disabled(loadsEarlier).frame(maxWidth: .infinity).padding(.bottom, 20)
    }
    private func endButton(_ scroll: ScrollViewProxy) -> some View {
        let shown = placed && !atEnd
        return Button { withAnimation(reduceMotion ? nil : CSMac.ease(0.3)) { scroll.scrollTo("end", anchor: .bottom) } } label: {
            CSIcon("arrow-up", .bold, size: 14).rotationEffect(.degrees(180)).foregroundStyle(CSMac.icon).csWidth(32).csHeight(32)
                .background(CSMac.fillHover, in: Circle()).contentShape(Circle().inset(by: -4))
        }
        .buttonStyle(CSPressStyle(scale: 0.94)).help("Go to the last message").accessibilityLabel("Go to the last message")
        .padding(.bottom, 12)
        .opacity(shown ? 1 : 0).scaleEffect(shown || reduceMotion ? 1 : 0.95).allowsHitTesting(shown).accessibilityHidden(!shown)
        .animation(CSMac.ease(0.16), value: shown)
    }

    private func place(_ scroll: ScrollViewProxy) {
        DispatchQueue.main.async {
            scroll.scrollTo("end", anchor: .bottom)
            // The text views know their height after the first layout.
            DispatchQueue.main.async { scroll.scrollTo("end", anchor: .bottom); withAnimation(CSMac.ease(0.16)) { placed = true } }
        }
    }
    private func follow(_ scroll: ScrollViewProxy) {
        DispatchQueue.main.async { withAnimation(reduceMotion ? nil : CSMac.ease(0.22)) { scroll.scrollTo("end", anchor: .bottom) } }
    }

    private var unreadable: String {
        CStateAgentLauncher.canStart ? "cState did not find the messages of this chat on this Mac." : "The App Store version of cState cannot read the messages of this chat."
    }
    private func empty(_ text: String) -> some View {
        VStack(spacing: 12) {
            CSAgentMark(id: source.agentID, size: 28)
            Text(text).csFont(.body).foregroundStyle(CSColor.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.top, 120)
    }
}
private struct AgentChatEndKey: PreferenceKey {
    static let defaultValue = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
}

/// What the person wrote, on a fill at the right. A long one shows its start.
private struct AgentPersonMessage: View {
    let text: String
    let images: Int
    var date: Date = .distantPast
    var edit: (() -> Void)?
    @State private var isOpen = false
    @State private var hover = false
    @CSScale private var scale
    private var isLong: Bool { text.count > 900 || text.lazy.filter { $0 == "\n" }.count > 12 }

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            VStack(alignment: .leading, spacing: 8) {
                if images > 0 {
                    HStack(spacing: 5) { CSIcon("image", size: 14); Text(images == 1 ? "1 image" : "\(images) images") }.csFont(.callout).foregroundStyle(CSColor.secondary)
                }
                if !text.isEmpty {
                    let short = isLong && !isOpen
                    AgentProse(markdown: .plain(text), hugs: true)
                        .frame(maxHeight: short ? 190 * scale : nil, alignment: .top).clipped()
                        .mask { if short { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) } else { Rectangle() } }
                }
                if isLong {
                    Button { isOpen.toggle() } label: { Text(isOpen ? "Show less" : "Show more").csFont(.callout, .medium).foregroundStyle(CSColor.secondary).contentShape(Rectangle()) }.buttonStyle(CSPressStyle())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contextMenu { if !text.isEmpty { Button("Copy Message") { CSClipboard.copy(text) }; if let edit { Button("Edit Message…", action: edit) } } }
            .padding(.leading, 56)
            AgentMessageTools(text: text, date: date, isShown: hover, isTrailing: true, edit: edit)
        }
        .frame(maxWidth: .infinity, alignment: .trailing).contentShape(Rectangle()).onHover { hover = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("You")
    }
}

/// What the agent wrote, as plain text on the page.
private struct AgentAnswer: View, Equatable {
    let message: CodexThreadMessage
    let folder: String
    /// The newest answer keeps its tools in sight.
    let isLast: Bool
    let hasTools: Bool
    @State private var hover = false
    static func == (a: Self, b: Self) -> Bool { a.message == b.message && a.isLast == b.isLast && a.hasTools == b.hasTools && a.folder == b.folder }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AgentText(text: message.text, folder: folder)
            if hasTools { AgentMessageTools(text: message.text, date: message.createdAt, isShown: hover || isLast, isTrailing: false) }
        }
        .contentShape(Rectangle()).onHover { hover = $0 }
        .contextMenu { Button("Copy Message") { CSClipboard.copy(message.text) } }
        .accessibilityElement(children: .contain)
    }
}

/// Copy and the time, under a message. They keep their room, so nothing moves when they come.
private struct AgentMessageTools: View {
    let text: String
    let date: Date
    let isShown: Bool
    let isTrailing: Bool
    var edit: (() -> Void)?
    @StateObject private var copied = CSMacFlash()
    var body: some View {
        HStack(spacing: 6) {
            if isTrailing { time }
            if let edit {
                Button(action: edit) { CSIcon("pencil-simple", size: 15) }
                    .buttonStyle(CSMacIconButtonStyle()).help("Edit this message and go on from here").accessibilityLabel("Edit message").padding(.horizontal, -6)
            }
            Button { CSClipboard.copy(text); copied.fire("Copied") } label: { CSMacSwapIcon("copy", "check", on: copied.on, weight: .regular, toWeight: .bold, size: 15) }
                .buttonStyle(CSMacIconButtonStyle()).help("Copy message").accessibilityLabel("Copy message").padding(.horizontal, -6)
            if !isTrailing { time }
        }
        .opacity(isShown || copied.on ? 1 : 0).animation(.easeOut(duration: 0.12), value: isShown)
    }
    @ViewBuilder private var time: some View {
        if date != .distantPast {
            Text(Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                .csFont(.footnote).monospacedDigit().foregroundStyle(CSColor.secondary).padding(.horizontal, 4)
        }
    }
}

// MARK: Work

/// The steps between two messages in one line. A click shows them.
private struct AgentWork: View {
    let entries: [AgentChatEntry]
    let seconds: TimeInterval?
    let folder: String
    @State private var isOpen = false
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let words = Self.words(entries)
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(reduceMotion ? nil : CSMac.ease(0.2)) { isOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    HStack(spacing: 3) { ForEach(Self.kinds(entries), id: \.self) { CSIcon($0.icon, size: 15).foregroundStyle($0.tint) } }.padding(.trailing, 2)
                    Text(seconds.map { "Worked for \(agentDuration($0))" } ?? words).foregroundStyle(hover || isOpen ? Color.primary : CSColor.secondary).layoutPriority(1)
                    if seconds != nil { Text(words.prefix(1).lowercased() + words.dropFirst()).foregroundStyle(CSColor.secondary).opacity(0.8) }
                    CSIcon("caret-right", .bold, size: 10).foregroundStyle(CSColor.secondary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .csFont(.callout).monospacedDigit().lineLimit(1).csHeight(28).contentShape(Rectangle())
            }
            .buttonStyle(CSPressStyle(scale: 1)).onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Self.rows(entries), id: \.entry.id) { row in
                        switch row.entry {
                        case .message(let message, _): AgentText(text: message.text, folder: folder, isQuiet: true).padding(.vertical, 6)
                        case .step(let step): AgentStepRow(step: step, count: row.count, folder: folder)
                        }
                    }
                }
                .padding(.top, 2).padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The kinds of the steps, in the order of the words.
    private static func kinds(_ entries: [AgentChatEntry]) -> [AgentChatStep.Kind] {
        let found = entries.compactMap { if case .step(let step) = $0 { return step.kind }; return nil }
        return Array([.edit, .command, .read, .search, .web, .agent, .image, .tool, .skill, .question].filter(found.contains).prefix(4))
    }
    /// The same tool many times in a row shows once, with a count.
    private static func rows(_ entries: [AgentChatEntry]) -> [(entry: AgentChatEntry, count: Int)] {
        var rows: [(entry: AgentChatEntry, count: Int)] = []
        for entry in entries {
            if case .step(let step) = entry, step.kind == .tool, case .step(let last)? = rows.last?.entry, last.kind == .tool, last.title == step.title, last.detail == step.detail, last.failed == step.failed { rows[rows.count - 1].count += 1 }
            else { rows.append((entry, 1)) }
        }
        return rows
    }
    /// Such as "Edited 2 files, ran 3 commands".
    static func words(_ entries: [AgentChatEntry]) -> String {
        let steps = entries.compactMap { if case .step(let step) = $0 { return step }; return nil }
        func count(_ kind: AgentChatStep.Kind, files: Bool = false) -> Int {
            let found = steps.filter { $0.kind == kind }
            return files ? Set(found.map { $0.detail ?? $0.title }).count : found.count
        }
        func say(_ number: Int, _ verb: String, _ one: String, _ many: String) -> String? { number == 0 ? nil : "\(verb) \(number == 1 ? one : "\(number) \(many)")" }
        let all = [
            say(count(.edit, files: true), "edited", "a file", "files"), say(count(.command), "ran", "a command", "commands"), say(count(.read, files: true), "read", "a file", "files"),
            say(count(.search), "searched", "the code", "times"), say(count(.web), "looked up", "a web page", "web pages"), say(count(.agent), "started", "an agent", "agents"),
            say(count(.image), "used", "an image", "images"), say(count(.tool), "used", "a tool", "tools"), say(count(.skill), "loaded", "a skill", "skills"), say(count(.question), "asked", "a question", "questions"),
        ].compactMap { $0 }
        let text = all.prefix(3).joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

extension AgentChatStep.Kind {
    var icon: String {
        switch self {
        case .command: "terminal-window"; case .edit: "pencil-simple"; case .read: "file"; case .search: "magnifying-glass"; case .web: "globe"; case .image: "image"
        case .agent: "robot"; case .skill: "book-open"; case .tool: "wrench"; case .question: "question"
        }
    }
    var tint: Color {
        switch self {
        case .command: AgentTint.indigo; case .edit: AgentTint.purple; case .read: AgentTint.blue; case .search, .web: AgentTint.teal
        case .image, .agent: AgentTint.pink; case .skill, .question: AgentTint.gold; case .tool: AgentTint.slate
        }
    }
    var verb: String {
        switch self {
        case .command: "Ran"; case .edit: "Edited"; case .read: "Read"; case .search: "Searched"; case .web: "Looked up"; case .image: "Image"
        case .agent: "Agent"; case .skill: "Skill"; case .tool: "Used"; case .question: "Asked"
        }
    }
}

/// One step. A click shows the changed lines, the whole command or the path.
private struct AgentStepRow: View {
    let step: AgentChatStep
    var count = 1
    let folder: String
    @State private var isOpen = false
    @State private var hover = false
    @CSScale private var scale
    private var opens: Bool { step.diff?.isEmpty == false || step.kind != .tool && step.detail.map { $0 != step.title && !$0.isEmpty } ?? false }
    /// The file of the step, when it is still there.
    private var file: URL? {
        guard [.edit, .read, .image].contains(step.kind), let path = step.detail?.components(separatedBy: "\n").first, !path.isEmpty else { return nil }
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: folder, isDirectory: true)).absoluteURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 8) {
                    CSIcon(step.kind.icon, size: 13).foregroundStyle(step.kind.tint).csWidth(22).csHeight(22).background(step.kind.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(step.kind.verb).foregroundStyle(CSColor.secondary).fixedSize()
                    Text(step.title).foregroundStyle(.primary).truncationMode(step.kind == .edit || step.kind == .read ? .middle : .tail)
                    if step.kind == .tool, let server = step.detail { Text(server).foregroundStyle(CSColor.secondary).truncationMode(.tail).layoutPriority(-1) }
                    if count > 1 { Text("×\(count)").foregroundStyle(CSColor.secondary).fixedSize() }
                    if step.added > 0 { Text("+\(step.added)").foregroundStyle(CSTone.green.text).fixedSize() }
                    if step.removed > 0 { Text("−\(step.removed)").foregroundStyle(CSTone.red.text).fixedSize() }
                    if step.failed { Text("Failed").csFont(.footnote, .medium).foregroundStyle(CSTone.red.text).padding(.horizontal, 6).padding(.vertical, 1).background(CSTone.red.wash, in: Capsule()).fixedSize() }
                    if opens { CSIcon("caret-right", .bold, size: 9).foregroundStyle(CSColor.secondary).rotationEffect(.degrees(isOpen ? 90 : 0)).opacity(hover || isOpen ? 1 : 0) }
                    Spacer(minLength: 0)
                }
                .csFont(.callout).monospacedDigit().lineLimit(1).csHeight(30).padding(.horizontal, 4)
            }
            .buttonStyle(CSMacRowStyle()).allowsHitTesting(opens).onHover { hover = $0 }
            .contextMenu {
                if let detail = step.detail { Button(step.kind == .command ? "Copy Command" : "Copy") { CSClipboard.copy(detail) } }
                if let file { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
            }
            if isOpen {
                Group {
                    if let diff = step.diff, !diff.isEmpty { AgentDiff(text: diff, path: step.detail ?? step.title, file: file) }
                    else if let detail = step.detail { AgentCode(text: detail, language: step.kind == .command ? "bash" : nil, showsLanguage: false) }
                }
                .padding(.leading, 12 + 22 * scale).padding(.bottom, 8)
            }
        }
    }
}

/// The changed lines of a file: green came, red went.
private struct AgentDiff: View {
    let text: String
    let path: String
    let file: URL?
    private static let most = 160
    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text((path.components(separatedBy: "\n").first ?? path) as String).csFont(.footnote).foregroundStyle(CSColor.secondary).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                Spacer(minLength: 4)
                if let file {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: { CSIcon("folder-open", size: 15) }.buttonStyle(CSMacIconButtonStyle()).help("Show in Finder").accessibilityLabel("Show in Finder")
                }
            }
            .padding(.leading, 12).padding(.trailing, 4).csHeight(32)
            ForEach(Array(lines.prefix(Self.most).enumerated()), id: \.offset) { _, line in
                if line.hasPrefix("@@") { CSMacLine().padding(.vertical, 5) } else {
                    let came = line.hasPrefix("+"), went = line.hasPrefix("-")
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(came ? "+" : went ? "−" : " ").foregroundStyle(came ? CSTone.green.text : went ? CSTone.red.text : CSColor.secondary).accessibilityLabel(came ? "Added" : went ? "Removed" : "")
                        Text(verbatim: String(line.dropFirst())).foregroundStyle(came || went ? Color.primary : CSColor.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .csSystemFont(12, .regular, .monospaced).lineSpacing(1).padding(.horizontal, 12).padding(.vertical, 1.5)
                    .background { Rectangle().fill(came ? CSTone.green.fill.opacity(0.13) : went ? CSTone.red.fill.opacity(0.13) : .clear) }
                }
            }
            if lines.count > Self.most { Text("\(lines.count - Self.most) more lines").csFont(.footnote).foregroundStyle(CSColor.secondary).padding(.horizontal, 12).padding(.top, 6) }
        }
        .padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private func agentDuration(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds))
    if s < 60 { return "\(s)s" }
    if s < 3_600 { return s % 60 == 0 ? "\(s / 60)m" : "\(s / 60)m \(s % 60)s" }
    if s < 86_400 { return "\(s / 3_600)h \(s % 3_600 / 60)m" }
    return "\(s / 86_400)d \(s % 86_400 / 3_600)h"
}

/// The last line while the agent works: what it does now and for how long. A light runs over the word.
private struct AgentWorking: View {
    let source: BoardChatSource
    let step: AgentChatStep?
    let since: Date?

    private struct Light: View {
        @State private var run = false
        var body: some View {
            Text("Working").foregroundStyle(.primary).fixedSize().mask {
                GeometryReader { area in
                    LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: area.size.width).offset(x: run ? area.size.width * 1.4 : -area.size.width * 1.4)
                }
            }
            .onAppear { withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { run = true } }
            .accessibilityHidden(true)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            CSAgentMark(id: source.agentID, size: 16)
            Text("Working").foregroundStyle(CSColor.secondary).fixedSize().overlay { CSMacEndless { Light() } }
            if let step { Text(step.title).foregroundStyle(CSColor.secondary).truncationMode(.middle) }
            if let since {
                TimelineView(.periodic(from: since, by: 1)) { time in Text(agentDuration(time.date.timeIntervalSince(since))).monospacedDigit().foregroundStyle(CSColor.secondary) }.fixedSize()
            }
        }
        .csFont(.callout).lineLimit(1).csHeight(28)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(source.appName) is working")
    }
}

// MARK: Text

/// The Markdown of an agent: text, lists, tables and code.
struct AgentText: View {
    let text: String
    /// The folder of the chat, for links to its files.
    var folder = ""
    /// Smaller and grey, for what the agent said between its steps.
    var isQuiet = false
    @AppStorage(CSTypeface.key) private var typeface = CSTypeface.acari.rawValue
    @CSScale private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(AgentMarkdown.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let lines): AgentProse(markdown: .lines(lines), folder: folder, isQuiet: isQuiet)
                case .code(let language, let code): AgentCode(text: code, language: language)
                case .table(let rows): table(rows)
                case .rule: CSMacLine().padding(.vertical, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func table(_ rows: [[String]]) -> some View {
        let columns = rows.map(\.count).max() ?? 0
        return Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { CSMacLine().gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        Text(aiMarkdown(column < row.count ? row[column] : "")).csFont(.callout, index == 0 ? .semibold : .regular).foregroundStyle(isQuiet ? CSColor.secondary : .primary)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.vertical, 7)
                    }
                }
            }
        }
    }
}

/// A block of code with its language and a copy button. Long lines scroll to the side.
private struct AgentCode: View {
    let text: String
    let language: String?
    var showsLanguage = true
    @StateObject private var copied = CSMacFlash()
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsLanguage, let language {
                HStack(spacing: 5) { CSIcon("code", size: 13).foregroundStyle(AgentTint.indigo); Text(language) }.csFont(.footnote).foregroundStyle(CSColor.secondary).padding(.leading, 12).padding(.top, 9)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(AgentSyntax.colored(text, language)).csSystemFont(12.5, .regular, .monospaced).lineSpacing(3).fixedSize().textSelection(.enabled).padding(.horizontal, 12).padding(.top, language == nil || !showsLanguage ? 10 : 5).padding(.bottom, 11)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button { CSClipboard.copy(text); copied.fire("Copied") } label: { CSMacSwapIcon("copy", "check", on: copied.on, weight: .regular, toWeight: .bold, size: 15) }
                .buttonStyle(CSMacIconButtonStyle()).background(CSMac.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).padding(4)
                .help("Copy code").accessibilityLabel("Copy code").opacity(hover || copied.on ? 1 : 0).animation(.easeOut(duration: 0.12), value: hover)
        }
        .onHover { hover = $0 }
    }
}

/// Colors for code: comments, texts, numbers, words of the language and types. One set of rules is near enough for every language.
private enum AgentSyntax {
    private final class Known { let text: AttributedString; init(_ text: AttributedString) { self.text = text } }
    private static let cache: NSCache<NSString, Known> = { let cache = NSCache<NSString, Known>(); cache.countLimit = 200; return cache }()
    private static let words = "let|var|const|func|function|fn|def|class|struct|enum|protocol|interface|type|extension|trait|impl|import|from|export|package|use|using|namespace|public|private|protected|internal|static|final|return|if|else|elif|then|fi|for|foreach|while|do|done|in|of|switch|case|default|break|continue|guard|try|catch|throw|throws|finally|async|await|yield|new|self|this|super|nil|null|None|true|false|True|False|and|or|not|is|as|with|where|echo|SELECT|FROM|WHERE|INSERT|INTO|UPDATE|DELETE|SET|JOIN|ON|ORDER|BY|GROUP|LIMIT|CREATE|TABLE|ALTER|AND|OR|NOT|NULL"
    private static func rule(_ comment: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: "(\(comment))|(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*')|\\b(\\d[\\w.]*)\\b|(?<![\\w.$-])(\(words))(?![\\w-])|\\b([A-Z][a-z]\\w*)\\b", options: [.anchorsMatchLines])
    }
    private static let slashes = rule("//[^\\n]*|/\\*[\\s\\S]*?\\*/"), hashes = rule("(?:^|(?<=\\s))#[^\\n]*"), dashes = rule("--[^\\n]*")

    static func colored(_ text: String, _ language: String?) -> AttributedString {
        guard let language = language?.lowercased(), !["text", "txt", "md", "markdown", "plain", "console", "output", "log"].contains(language), text.utf16.count < 20_000 else { return AttributedString(text) }
        let key = "\(language)\n\(text)" as NSString
        if let known = cache.object(forKey: key) { return known.text }
        let rule = switch language { case "bash", "sh", "zsh", "shell", "fish", "python", "py", "ruby", "rb", "yaml", "yml", "toml", "ini", "dockerfile", "make", "nginx", "env": hashes; case "sql", "lua": dashes; default: slashes }
        let colors: [Color] = [CSColor.secondary, AgentTint.teal, AgentTint.pink, AgentTint.purple, AgentTint.blue]
        let whole = text as NSString
        var result = AttributedString(), end = 0
        for match in rule?.matches(in: text, range: NSRange(location: 0, length: whole.length)) ?? [] {
            guard let group = (1...5).first(where: { match.range(at: $0).location != NSNotFound }) else { continue }
            if match.range.location > end { result += AttributedString(whole.substring(with: NSRange(location: end, length: match.range.location - end))) }
            var part = AttributedString(whole.substring(with: match.range)); part.foregroundColor = colors[group - 1]
            result += part; end = NSMaxRange(match.range)
        }
        if end < whole.length { result += AttributedString(whole.substring(from: end)) }
        cache.setObject(Known(result), forKey: key)
        return result
    }
}

/// Splits Markdown into blocks. Text of a chat is data: this only styles it.
enum AgentMarkdown: Equatable {
    /// Text as the person typed it.
    case plain(String)
    case lines([Line])

    struct Line: Equatable {
        enum Kind: Equatable { case text, heading(Int), item(level: Int, mark: String), quote }
        var kind: Kind
        var text: String
    }
    enum Block: Equatable { case prose([Line]), code(language: String?, String), table([[String]]), rule }

    static func blocks(_ text: String) -> [Block] {
        if let known = cache.object(forKey: text as NSString) { return known.blocks }
        let blocks = parse(text)
        cache.setObject(Known(blocks), forKey: text as NSString)
        return blocks
    }
    private final class Known { let blocks: [Block]; init(_ blocks: [Block]) { self.blocks = blocks } }
    private static let cache: NSCache<NSString, Known> = { let cache = NSCache<NSString, Known>(); cache.countLimit = 600; return cache }()

    private static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = [], lines: [Line] = [], table: [[String]] = []
        var fence: (mark: String, language: String?, indent: Int, code: [String])?
        // After an empty line the next text starts a paragraph of its own.
        var isFresh = true
        func flush() {
            if !lines.isEmpty { blocks.append(.prose(lines)); lines = [] }
            if !table.isEmpty { blocks.append(.table(table)); table = [] }
            isFresh = true
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\t", with: "    "), trimmed = line.trimmingCharacters(in: .whitespaces), indent = line.prefix { $0 == " " }.count
            if var open = fence {
                if trimmed.hasPrefix(open.mark), trimmed.allSatisfy({ $0 == open.mark.first }) { blocks.append(.code(language: open.language, open.code.joined(separator: "\n"))); fence = nil }
                else { open.code.append(String(raw.dropFirst(min(open.indent, raw.prefix { $0 == " " }.count)))); fence = open }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let mark = String(trimmed.prefix { $0 == trimmed.first }), language = trimmed.dropFirst(mark.count).split(separator: " ").first.map(String.init)
                fence = (mark, language, indent, [])
                continue
            }
            if trimmed.hasPrefix("|"), trimmed.count > 1 {
                if table.isEmpty { flush() }
                let cells = cells(trimmed)
                if !cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
                continue
            }
            if !table.isEmpty { flush() }
            if trimmed.isEmpty { isFresh = true; continue }
            if trimmed.range(of: "^([-*_])( *\\1){2,}$", options: .regularExpression) != nil { flush(); blocks.append(.rule); continue }
            if let mark = trimmed.range(of: "^#{1,6} +", options: .regularExpression) {
                lines.append(Line(kind: .heading(trimmed.prefix { $0 == "#" }.count), text: String(trimmed[mark.upperBound...])))
                isFresh = true; continue
            }
            if let mark = trimmed.range(of: "^([-*+•]|\\d{1,3}[.)]) +", options: .regularExpression) {
                var sign = trimmed[mark].trimmingCharacters(in: .whitespaces), body = String(trimmed[mark.upperBound...])
                if sign.first?.isNumber != true { sign = "•" }
                if body.hasPrefix("[ ] ") { sign = "☐"; body.removeFirst(4) } else if body.lowercased().hasPrefix("[x] ") { sign = "☑"; body.removeFirst(4) }
                lines.append(Line(kind: .item(level: min(indent / 2, 6), mark: sign), text: body))
                isFresh = false; continue
            }
            if trimmed.hasPrefix(">") {
                let body = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if lines.last?.kind == .quote, !isFresh { lines[lines.count - 1].text += "\n" + body } else { lines.append(Line(kind: .quote, text: body)) }
                isFresh = false; continue
            }
            // A line under a list item or a paragraph belongs to it.
            if !isFresh || indent >= 2, let last = lines.last, last.kind != .quote, !isHeading(last.kind), !(isFresh && last.kind == .text) { lines[lines.count - 1].text += "\n" + trimmed }
            else { lines.append(Line(kind: .text, text: trimmed)) }
            isFresh = false
        }
        if let open = fence { blocks.append(.code(language: open.language, open.code.joined(separator: "\n"))) }
        flush()
        return normalized(blocks)
    }
    private static func isHeading(_ kind: Line.Kind) -> Bool { if case .heading = kind { return true }; return false }
    private static func cells(_ row: String) -> [String] {
        var inner = row.dropFirst()
        if inner.hasSuffix("|"), !inner.hasSuffix("\\|") { inner = inner.dropLast() }
        return inner.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|").map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
    /// A list can indent by two, three or four spaces. The levels count up by one.
    private static func normalized(_ blocks: [Block]) -> [Block] {
        blocks.map { block in
            guard case .prose(var lines) = block else { return block }
            var stack: [Int] = []
            for index in lines.indices {
                guard case .item(let level, let mark) = lines[index].kind else { if lines[index].kind == .text { stack = [] }; continue }
                while let last = stack.last, last > level { stack.removeLast() }
                if stack.last != level { stack.append(level) }
                lines[index].kind = .item(level: stack.count - 1, mark: mark)
            }
            return .prose(lines)
        }
    }

    // MARK: Style

    static let codeKey = NSAttributedString.Key("cStateCode")
    /// Code in a message that stands on a fill itself.
    static let codeOnFillKey = NSAttributedString.Key("cStateCodeOnFill")

    @MainActor func styled(size: CGFloat, isQuiet: Bool) -> NSAttributedString {
        let color = isQuiet ? NSColor(CSColor.secondary) : NSColor.labelColor
        func paragraph(first: CGFloat = 0, rest: CGFloat = 0, before: CGFloat = 0, after: CGFloat = 0) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = (size * 0.32).rounded()
            style.firstLineHeadIndent = first; style.headIndent = rest
            style.paragraphSpacingBefore = before; style.paragraphSpacing = after
            style.tabStops = rest > 0 ? [NSTextTab(textAlignment: .left, location: rest)] : []
            return style
        }
        switch self {
        case .plain(let text):
            let whole = NSMutableAttributedString(string: text, attributes: [.font: CSTypeface.nsFont(size: size), .foregroundColor: color, .paragraphStyle: paragraph()])
            // Only code between backticks gets a style. A star or a line under a word can be a file pattern.
            let marks = try? NSRegularExpression(pattern: "(?<!`)`([^`\\n]+)`(?!`)")
            for match in (marks?.matches(in: text, range: NSRange(location: 0, length: whole.length)) ?? []).reversed() {
                let code = NSAttributedString(string: (text as NSString).substring(with: match.range(at: 1)), attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: (size * 0.89).rounded(), weight: .regular), .foregroundColor: color, .paragraphStyle: paragraph(), Self.codeOnFillKey: true])
                whole.replaceCharacters(in: match.range, with: code)
            }
            return whole
        case .lines(let lines):
            let whole = NSMutableAttributedString()
            for (index, line) in lines.enumerated() {
                let isEnd = index == lines.count - 1, next = isEnd ? nil : lines[index + 1].kind
                var nextIsItem: Bool { if case .item? = next { return true }; return false }
                let block = size * 0.8, part = NSMutableAttributedString()
                let style: NSParagraphStyle
                switch line.kind {
                case .text:
                    part.append(Self.inline(line.text, size: size, weight: .regular, color: color))
                    style = paragraph(after: isEnd ? 0 : nextIsItem ? size * 0.45 : block)
                case .heading(let level):
                    part.append(Self.inline(line.text, size: size * (level == 1 ? 1.3 : level == 2 ? 1.15 : 1), weight: .bold, color: color))
                    style = paragraph(before: index == 0 ? 0 : size * 0.6, after: isEnd ? 0 : size * 0.4)
                case .item(let level, let mark):
                    let start = CGFloat(level) * size * 1.4, width = mark.first?.isNumber == true ? max(size * 1.5, CGFloat(mark.count) * size * 0.72) : size * 1.25
                    part.append(NSAttributedString(string: mark + "\t", attributes: [.font: CSTypeface.nsFont(size: size), .foregroundColor: NSColor(CSColor.secondary)]))
                    part.append(Self.inline(line.text, size: size, weight: .regular, color: color))
                    style = paragraph(first: start, rest: start + width, after: isEnd ? 0 : nextIsItem ? size * 0.35 : block)
                case .quote:
                    part.append(Self.inline(line.text, size: size, weight: .regular, color: NSColor(CSColor.secondary)))
                    style = paragraph(first: size * 1.1, rest: size * 1.1, after: isEnd ? 0 : block)
                }
                // A line break inside a paragraph is not the end of it.
                part.mutableString.replaceOccurrences(of: "\n", with: "\u{2028}", range: NSRange(location: 0, length: part.length))
                if !isEnd { part.append(NSAttributedString(string: "\n", attributes: [.font: CSTypeface.nsFont(size: size)])) }
                part.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: part.length))
                whole.append(part)
            }
            return whole
        }
    }
    /// Bold, italic, code and links inside one line.
    @MainActor private static func inline(_ text: String, size: CGFloat, weight: Font.Weight, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let parsed = aiMarkdown(text)
        for run in parsed.runs {
            let words = String(parsed[run.range].characters), intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if intent.contains(.code) {
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: (size * 0.89).rounded(), weight: weight == .bold ? .semibold : .regular)
                attributes[codeKey] = true
            } else {
                attributes[.font] = CSTypeface.nsFont(size: size, weight: intent.contains(.stronglyEmphasized) ? .bold : weight)
                // The app's own face has no italic.
                if intent.contains(.emphasized) { attributes[.obliqueness] = 0.14 }
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link; attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue; attributes[.underlineColor] = color.withAlphaComponent(0.4) }
            // The fill of code runs past its letters, so the letters beside it move away.
            if attributes[codeKey] != nil, result.length > 0 { result.addAttribute(.kern, value: 3, range: NSRange(location: result.length - 1, length: 1)) }
            let start = result.length
            result.append(NSAttributedString(string: words, attributes: attributes))
            if attributes[codeKey] != nil, result.length > start { result.addAttribute(.kern, value: 3, range: NSRange(location: result.length - 1, length: 1)) }
        }
        return result
    }
}

/// Text that a person can select from the first paragraph to the last, as in a document. SwiftUI selects only one paragraph at a time.
private struct AgentProse: NSViewRepresentable {
    let markdown: AgentMarkdown
    var folder = ""
    var isQuiet = false
    /// As wide as its longest line, for a message on a fill.
    var hugs = false
    @AppStorage(CSTypeface.key) private var typeface = CSTypeface.acari.rawValue
    @AppStorage(CSTextSize.key) private var step = 0

    fileprivate struct Look: Equatable { let markdown: AgentMarkdown; let isQuiet: Bool; let typeface: String; let step: Int }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        private var look: Look?
        /// True when the text must be made again.
        fileprivate func takes(_ next: Look) -> Bool { if next == look { return false }; look = next; return true }
        fileprivate var folder = ""
        fileprivate var sizes: [CGFloat: CGSize] = [:]
        // A second layout measures, so a guess of SwiftUI does not change the one on screen.
        private let storage = NSTextStorage(), manager = NSLayoutManager(), container = NSTextContainer(size: .zero)
        override init() {
            super.init()
            container.lineFragmentPadding = 0; manager.addTextContainer(container); storage.addLayoutManager(manager)
        }
        func set(_ text: NSAttributedString) { storage.setAttributedString(text); sizes = [:] }
        func size(_ width: CGFloat) -> CGSize {
            if let known = sizes[width] { return known }
            container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
            manager.ensureLayout(for: container)
            let used = manager.usedRect(for: container), size = CGSize(width: ceil(used.width) + 1, height: ceil(used.height))
            sizes[width] = size
            return size
        }
        /// Only a web page or a mail address opens. A file shows in Finder and never runs.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) else { return true }
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url); return true }
            guard url.scheme == nil || url.isFileURL else { return true }
            let path = url.path.replacingOccurrences(of: "(:\\d+)+$", with: "", options: .regularExpression)
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: folder, isDirectory: true))
            if FileManager.default.fileExists(atPath: file.path) { NSWorkspace.shared.activateFileViewerSelecting([file.absoluteURL]) }
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let storage = NSTextStorage(), manager = AgentCodeLayout(), container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0; container.widthTracksTextView = true
        manager.addTextContainer(container); storage.addLayoutManager(manager)
        let view = AgentProseView(frame: .zero, textContainer: container)
        view.owned = storage
        view.isEditable = false; view.isSelectable = true; view.drawsBackground = false
        view.textContainerInset = .zero; view.isVerticallyResizable = false; view.isHorizontallyResizable = false
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        update(view, context.coordinator)
        return view
    }
    func updateNSView(_ view: NSTextView, context: Context) { update(view, context.coordinator) }
    private func update(_ view: NSTextView, _ coordinator: Coordinator) {
        coordinator.folder = folder
        let look = Look(markdown: markdown, isQuiet: isQuiet, typeface: typeface, step: step)
        guard coordinator.takes(look) else { return }
        let size = (CSTypeface.size(isQuiet ? .callout : .body) * CSTextSize.factor(step)).rounded()
        let text = markdown.styled(size: size, isQuiet: isQuiet)
        view.textStorage?.setAttributedString(text)
        coordinator.set(text)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        let offer = proposal.width.map { $0.isFinite ? max(1, $0) : 100_000 } ?? 600
        let size = context.coordinator.size(offer)
        return CGSize(width: hugs || offer >= 100_000 ? min(size.width, offer) : offer, height: size.height)
    }
}

private final class AgentProseView: NSTextView {
    /// The view does not keep the storage it did not make itself.
    var owned: NSTextStorage?
    /// A click elsewhere takes the selection away, as in other chats.
    override func resignFirstResponder() -> Bool {
        let resigns = super.resignFirstResponder()
        if resigns { setSelectedRange(NSRange(location: 0, length: 0)) }
        return resigns
    }
}

/// Draws a rounded fill behind code in a line of text.
private final class AgentCodeLayout: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let storage = textStorage, let container = textContainers.first {
            for (key, fill) in [(AgentMarkdown.codeKey, CSMac.fill), (AgentMarkdown.codeOnFillKey, CSMac.fillPress)] {
            NSColor(fill).setFill()
            storage.enumerateAttribute(key, in: characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) { value, range, _ in
                guard value != nil, let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
                let code = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                enumerateLineFragments(forGlyphRange: code) { line, _, _, fragment, _ in
                    let part = NSIntersectionRange(code, fragment)
                    guard part.length > 0 else { return }
                    let box = self.boundingRect(forGlyphRange: part, in: container), base = line.minY + self.location(forGlyphAt: part.location).y
                    let ends = NSMaxRange(part) == NSMaxRange(code)
                    let rect = NSRect(x: box.minX - 3, y: base - font.ascender - 1.5, width: box.width + (ends ? 3 : 6), height: font.ascender - font.descender + 3)
                    NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), xRadius: 4, yRadius: 4).fill()
                }
            }
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }
}

// MARK: Composer

/// The field of the composer. Return sends. Shift-Return and Option-Return start a new line. It grows to ten lines and then scrolls.
private struct AgentComposerField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// The earlier message in the field. A new one takes the keys, with the cursor at its end.
    var editing: String?
    let onSend: () -> Void
    @AppStorage(CSTypeface.key) private var typeface = CSTypeface.acari.rawValue
    @AppStorage(CSTextSize.key) private var step = 0

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AgentComposerField
        var editing: String?
        init(_ parent: AgentComposerField) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string; view.needsDisplay = true
        }
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil) } else { parent.onSend() }
                return true
            case #selector(NSResponder.insertTab(_:)): view.window?.selectNextKeyView(nil); return true
            case #selector(NSResponder.insertBacktab(_:)): view.window?.selectPreviousKeyView(nil); return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Escape belongs to the panel, which closes.
                if let event = NSApp.currentEvent { _ = view.window?.performKeyEquivalent(with: event) }
                return true
            default: return false
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), view = AgentComposerView(frame: .zero)
        view.isRichText = false; view.allowsUndo = true; view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = .zero; view.textContainer?.lineFragmentPadding = 0; view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false; view.autoresizingMask = .width
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.insertionPointColor = NSColor(CSColor.action)
        view.delegate = context.coordinator
        scroll.documentView = view; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? AgentComposerView else { return }
        let size = (CSTypeface.size(.body) * CSTextSize.factor(step)).rounded(), font = CSTypeface.nsFont(size: size)
        if view.font != font {
            let style = NSMutableParagraphStyle(); style.lineSpacing = 3
            view.defaultParagraphStyle = style; view.typingAttributes = [.font: font, .paragraphStyle: style, .foregroundColor: NSColor.labelColor]
            view.font = font; view.textColor = .labelColor
        }
        if view.placeholder != placeholder { view.placeholder = placeholder; view.setAccessibilityLabel(placeholder); view.needsDisplay = true }
        // Text in the middle of an input method stays alone.
        if view.string != text, !view.hasMarkedText() { view.string = text; view.needsDisplay = true }
        if context.coordinator.editing != editing {
            context.coordinator.editing = editing
            if editing != nil { DispatchQueue.main.async { view.window?.makeFirstResponder(view); view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0)); view.scrollRangeToVisible(view.selectedRange()) } }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let view = scroll.documentView as? NSTextView, let font = view.font else { return nil }
        let width = proposal.width.map { $0.isFinite ? max(1, $0) : 600 } ?? 600
        let style = NSMutableParagraphStyle(); style.lineSpacing = 3
        // A line break at the end opens a line that has no letter yet.
        let measured = (text.isEmpty || text.hasSuffix("\n") ? text + " " : text) as NSString
        let height = measured.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font, .paragraphStyle: style]).height
        let line = ceil(font.ascender - font.descender + font.leading) + 3
        return CGSize(width: width, height: min(max(ceil(height) + 3, line), line * 10))
    }
}

private final class AgentComposerView: NSTextView {
    var placeholder = ""
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The person opened the chat to read or to answer, so the keys go to the field.
        DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
    }
    override func draw(_ rect: NSRect) {
        super.draw(rect)
        guard string.isEmpty, !hasMarkedText(), let font else { return }
        (placeholder as NSString).draw(at: .zero, withAttributes: [.font: font, .foregroundColor: NSColor(CSColor.secondary)])
    }
}
