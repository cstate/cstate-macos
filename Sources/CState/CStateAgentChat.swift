import AppKit
import SwiftUI

// One agent chat: what it is about, its messages and a field to answer it.
// It opens beside the board, the sessions or the Inbox, over the whole page, or in its own window.

@MainActor final class AgentChat: ObservableObject {
    enum Sending: Equatable { case no, starting, running }

    let id: String
    @Published private(set) var thread: CodexThreadMirror
    @Published private(set) var messages: [CodexThreadMessage] = []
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
    /// What the person is typing. It stays when the chat closes, until cState quits.
    @Published var draft = ""
    /// When the person last answered from here. The app's own record still shows the old question for a while.
    @Published private(set) var answeredAt: Date?
    private var limit = 40
    private var file: URL?
    private var stamp: String?
    private var checked = Date.distantPast
    private var process: Process?
    private var stopped = false

    init(_ thread: CodexThreadMirror) { id = thread.id; self.thread = thread }

    var source: AgentChatSource { AgentChatSource(thread: thread) }
    /// The app wrote its record after the answer, so the record is right again.
    var isAnswered: Bool { answeredAt.map { $0 > thread.updatedAt } ?? false }

    func update(_ next: CodexThreadMirror) { if next != thread { thread = next } }

    /// Reads the chat when it changed. Who has it open costs more to find out, so that is asked every 15 seconds, and again right before a message goes out.
    func reload() async {
        let source = source, limit = limit, known = file, last = stamp, checks = Date().timeIntervalSince(checked) > 15
        let next = await Task.detached(priority: .userInitiated) { () -> (page: (messages: [CodexThreadMessage], hasEarlier: Bool)?, same: Bool, file: URL?, stamp: String?, route: AgentChatRoute?) in
            let file = checks || known == nil ? source.transcript() : known
            let stamp = file.flatMap(AgentChatSource.stamp).map { "\($0) \(limit)" }
            let same = stamp != nil && stamp == last
            return (same ? nil : source.read(limit: limit, transcript: file), same, file, stamp, checks ? source.route() : nil)
        }.value
        guard !Task.isCancelled else { return }
        file = next.file
        if checks { checked = Date() }
        if let route = next.route, route != self.route { self.route = route }
        if !loaded { loaded = true }
        guard !next.same else { return }
        stamp = next.stamp
        // The App Store version reads only the last messages that the board already has.
        let page = next.page ?? (thread.messages.isEmpty ? nil : (thread.messages, false))
        if let page {
            if page.messages != messages { messages = page.messages }
            if page.hasEarlier != hasEarlier { hasEarlier = page.hasEarlier }
            if let pending, page.messages.contains(where: { $0.role == .user && $0.createdAt >= pending.createdAt.addingTimeInterval(-2) && $0.text == pending.text }) { self.pending = nil }
        }
        if readable != (page != nil) { readable = page != nil }
    }
    func showEarlier() async { limit += 80; await reload() }

    func send(open: @escaping () -> Void) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, sending == .no else { return }
        sending = .starting; problem = nil; note = nil; stopped = false
        // The app can open the chat at any time, so this asks again right before it sends.
        let source = source
        let route = await Task.detached(priority: .userInitiated) { source.route() }.value
        self.route = route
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
                show(text)
                let command = try await Task.detached { try source.turn() }.value
                process = try command.start(input: text) { [weak self] result in Task { @MainActor in self?.finish(result, text: text, sent: nil) } }
                sending = .running
            }
        } catch { fail(error.localizedDescription, text: text) }
    }
    func stop() { stopped = true; process?.interrupt() }

    private func show(_ text: String) {
        pending = CodexThreadMessage(id: "pending", role: .user, text: text, createdAt: Date())
        draft = ""
    }
    private func finish(_ result: AgentCommand.Result, text: String, sent: String?) {
        process = nil
        // A stopped turn is in the chat already. Its message must not come back as a draft.
        if stopped { sending = .no; note = "Stopped."; answeredAt = Date(); Task { await reload(); pending = nil }; return }
        if let problem = source.problem(status: result.status, output: result.output, errors: result.errors) { fail(problem, text: text); return }
        sending = .no; note = sent; answeredAt = Date()
        Task { await reload(); if sent == nil { pending = nil } }
    }
    private func fail(_ text: String, text message: String) {
        sending = .no; process = nil; problem = text
        Task {
            await reload()
            // The agent can fail after it took the message. Then the message is in the chat and does not come back.
            if pending != nil { pending = nil; if draft.isEmpty { draft = message } }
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
        let chat = AgentChat(thread); chats[thread.id] = chat
        return chat
    }
    /// The person answered from cState and the app has not written its record since.
    func isAnswered(_ thread: CodexThreadMirror) -> Bool { chats[thread.id]?.answeredAt.map { $0 > thread.updatedAt } ?? false }
}

extension View {
    /// Opens the chosen chat beside this pane.
    @MainActor func agentChatSide(_ viewModel: OperatorViewModel) -> some View {
        csMacSide(item: Binding(get: { viewModel.selectedCodexThread }, set: { viewModel.selectedCodexThread = $0 }), id: { "chat-" + $0.id }, title: { $0.title }) {
            AgentChatView(chat: AgentChats.shared.chat($0), viewModel: viewModel)
        }
    }
}

struct AgentChatView: View {
    @ObservedObject var chat: AgentChat
    @ObservedObject var viewModel: OperatorViewModel
    @State private var atEnd = true
    @FocusState private var typing: Bool
    private static let width: CGFloat = 760

    private var thread: CodexThreadMirror { chat.thread }
    private var asked: String? { chat.isAnswered ? nil : thread.question?.text ?? thread.needsAction }

    var body: some View {
        VStack(spacing: 0) {
            facts
            CSMacLine()
            messages
            CSMacLine()
            composer
        }
        .background(CSMac.page)
        .onChange(of: viewModel.snapshot.refreshedAt) { _ in
            if let next = viewModel.snapshot.codexThreads.first(where: { $0.id == chat.id }) { chat.update(next) }
        }
        .task {
            typing = true
            while !Task.isCancelled {
                await chat.reload()
                let busy = chat.sending != .no || chat.pending != nil || thread.status == .running
                try? await Task.sleep(nanoseconds: busy ? 1_500_000_000 : 5_000_000_000)
            }
        }
    }

    // MARK: Top

    private var facts: some View {
        let state = thread.remoteWorkState()
        return HStack(spacing: 8) {
            AIAgentLogo(id: thread.source.agentID, size: 14).foregroundStyle(CSMac.icon)
            if chat.sending == .running { CSBadge(text: "Working", tone: .ember).fixedSize() }
            else if !chat.isAnswered, state != .unknown { CSBadge(text: state.title, tone: aiTone(state)).fixedSize() }
            Text(viewModel.boardProjectName(thread)).lineLimit(1).truncationMode(.middle).help((thread.cwd as NSString).abbreviatingWithTildeInPath)
            Text(relativeTime(thread.updatedAt)).monospacedDigit().fixedSize()
            Spacer(minLength: 4)
            if viewModel.boardGrouping == .workflow {
                CSMacMenuButton(title: "Move to", icon: "squares-four") {
                    viewModel.workflowLanes.map { lane in CSMenuItem(lane) { viewModel.moveToWorkflowLane(lane, thread: thread) } }
                }
            }
            // A narrow panel keeps only the icon.
            ViewThatFits(in: .horizontal) {
                Button { viewModel.openInApp(thread) } label: { CSLabel("Open in \(thread.source.appName)", icon: "arrow-square-out") }.csButton()
                Button { viewModel.openInApp(thread) } label: { CSIcon("arrow-square-out", .bold, size: 15) }.buttonStyle(CSMacIconButtonStyle()).accessibilityLabel("Open in \(thread.source.appName)")
            }
            .disabled(chat.sending == .running).help(chat.sending == .running ? "Wait for the reply first. Two programs in one chat can lose messages." : "Open this chat in \(thread.source.appName)")
        }
        .csFont(.callout).foregroundStyle(CSColor.secondary)
        .padding(.horizontal, CSMac.margin).padding(.vertical, 8)
    }

    @ViewBuilder private var overview: some View {
        let turn = thread.source == .claudeApp ? aiPreview(thread.preview) : ""
        VStack(alignment: .leading, spacing: 10) {
            if let note = thread.remoteWorkNote, !chat.isAnswered {
                HStack(alignment: .firstTextBaseline, spacing: 6) { CSIcon("warning", .fill, size: 14); Text(note).fixedSize(horizontal: false, vertical: true) }
                    .csFont(.body, .medium).foregroundStyle(aiTone(thread.remoteWorkState()).text)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Summary").csFont(.subheadline, .semibold).foregroundStyle(CSColor.secondary).accessibilityAddTraits(.isHeader)
                if let date = chat.summaryDate { Text("by \(thread.source.appName), \(date.formatted(date: .omitted, time: .shortened))").csFont(.callout).foregroundStyle(CSColor.secondary) }
                Spacer(minLength: 4)
                if CStateAgentLauncher.canStart, !chat.messages.isEmpty {
                    Button { Task { await chat.summarize() } } label: { CSLabel(chat.summarizing ? "Writing…" : chat.summary == nil ? "Summarize" : "Update", icon: "sparkle") }.csButton()
                        .disabled(chat.summarizing).help("Uses \(thread.source.appName) and counts toward its usage")
                }
            }
            if let text = chat.summary ?? (turn.isEmpty ? nil : turn) {
                Text(aiMarkdown(text)).csFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No summary yet.").csFont(.body).foregroundStyle(CSColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Messages

    private var messages: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    overview
                    if chat.hasEarlier {
                        Button { Task { atEnd = false; await chat.showEarlier() } } label: { CSLabel("Show earlier messages", icon: "arrow-up") }.csButton().frame(maxWidth: .infinity)
                    }
                    ForEach(chat.messages) { AgentMessage(message: $0, agent: thread.source.appName) }
                    if let pending = chat.pending { AgentMessage(message: pending, agent: thread.source.appName).opacity(0.6) }
                    if !chat.loaded { CSMacLoading("Reading the chat…") }
                    else if !chat.readable { unreadable }
                    else if chat.messages.isEmpty { CSMacNone("No messages yet.") }
                    // The end of the transcript already holds the question when the messages can be read.
                    if let asked {
                        VStack(alignment: .leading, spacing: 8) {
                            AIWaitingMark()
                            if !chat.readable || chat.messages.last?.role != .agent { AgentText(text: asked) }
                        }
                    }
                    if chat.sending == .running { CSMacLoading("\(thread.source.appName) is working…") }
                    Color.clear.frame(height: 1).id("end").onAppear { atEnd = true }.onDisappear { atEnd = false }
                }
                .padding(.horizontal, CSMac.margin).padding(.vertical, 14)
                .frame(maxWidth: Self.width, alignment: .leading).frame(maxWidth: .infinity)
            }
            .onChange(of: chat.loaded) { _ in end(scroll) }
            .onChange(of: chat.messages.last?.id) { _ in if atEnd { end(scroll) } }
            .onChange(of: chat.pending?.text) { text in if text != nil { end(scroll) } }
        }
        .frame(maxHeight: .infinity)
    }
    private func end(_ scroll: ScrollViewProxy) {
        // The list lays out long messages as they come in, so it goes to the end twice.
        DispatchQueue.main.async { scroll.scrollTo("end", anchor: .bottom) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { scroll.scrollTo("end", anchor: .bottom) }
    }

    private var unreadable: some View {
        Text(CStateAgentLauncher.canStart ? "cState did not find the messages of this chat on this Mac." : "The App Store version of cState cannot read the messages of this chat.")
            .csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Answer

    private var composer: some View {
        let busy = chat.sending != .no
        var paste: String? { if case .paste(let why)? = chat.route { return why }; return nil }
        let empty = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            if let problem = chat.problem {
                HStack(alignment: .firstTextBaseline, spacing: 6) { CSIcon("warning-circle", .fill, size: 13); Text(problem).lineLimit(4).textSelection(.enabled) }
                    .csFont(.callout).foregroundStyle(CSTone.red.text)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $chat.draft, prompt: Text(asked == nil ? "Message \(thread.source.appName)" : "Answer \(thread.source.appName)"), axis: .vertical)
                    .textFieldStyle(.plain).csFont(.body).lineLimit(1...10).focused($typing).onSubmit(send)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                if chat.sending == .running {
                    Button { chat.stop() } label: { CSLabel("Stop", icon: "stop") }.csButton().help("Stop this turn")
                } else {
                    Button(action: send) { CSLabel(chat.sending == .starting ? "Sending…" : paste == nil ? "Send" : "Copy and open", icon: paste == nil ? "paper-plane-tilt" : "copy") }
                        .csButton(.primary).disabled(empty || busy || chat.route == nil).help(paste == nil ? "Send (Return)" : "Copies the message and opens the chat in \(thread.source.appName)")
                }
            }
            Text(chat.note ?? hint(paste)).csFont(.footnote).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, CSMac.margin).padding(.top, 10).padding(.bottom, 12)
        .frame(maxWidth: Self.width).frame(maxWidth: .infinity)
    }
    private func hint(_ paste: String?) -> String {
        if let paste { return paste + " cState copies your message and opens the chat. Paste it there." }
        if chat.sending == .running { return "The agent works in the folder of this chat. Steps that need your approval are refused." }
        switch chat.route {
        case .queue: return "Return sends. Option-Return starts a new line."
        case .run: return "Return sends. The agent then works in the folder of this chat, with its permissions."
        default: return " "
        }
    }
    private func send() {
        guard chat.route != nil else { return }
        Task { await chat.send { viewModel.openInApp(thread) } }
    }
}

/// One message. The person's own stand on a fill, the agent's are plain text.
private struct AgentMessage: View, Equatable {
    let message: CodexThreadMessage
    let agent: String

    var body: some View {
        let mine = message.role == .user
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(mine ? "You" : agent).csFont(.callout, .semibold)
                if message.createdAt != .distantPast { Text(relativeTime(message.createdAt)).csFont(.callout).monospacedDigit() }
            }.foregroundStyle(CSColor.secondary)
            AgentText(text: message.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(mine ? 12 : 0)
        .background(mine ? CSMac.card : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu { Button("Copy Message") { CSClipboard.copy(message.text) } }
        .accessibilityElement(children: .contain)
    }
}

/// Markdown in blocks: paragraphs, headings, lists and code.
struct AgentText: View {
    let text: String
    private enum Block { case text(String), heading(String), code(String) }

    private static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], lines: [String] = [], code: [String]?
        func flush() {
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty { blocks.append(.text(joined)) }
            lines = []
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let open = code { blocks.append(.code(open.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
            } else if code != nil { code?.append(line) }
            else if trimmed.range(of: "^#{1,6} ", options: .regularExpression) != nil { flush(); blocks.append(.heading(String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces))) }
            else if trimmed.hasPrefix("|") {
                // A table keeps its columns in a fixed-width font.
                flush()
                if case .code(let table)? = blocks.last, table.hasPrefix("|") { blocks[blocks.count - 1] = .code(table + "\n" + trimmed) } else { blocks.append(.code(trimmed)) }
            } else if trimmed.isEmpty { flush() }
            else if let mark = trimmed.range(of: "^[-*•] ", options: .regularExpression) { lines.append(line.prefix { $0 == " " } + "• " + trimmed[mark.upperBound...]) }
            else { lines.append(line) }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text): Text(aiMarkdown(text)).csFont(.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                case .heading(let text): Text(aiMarkdown(text)).csFont(.body, .bold).fixedSize(horizontal: false, vertical: true)
                case .code(let text):
                    ScrollView(.horizontal, showsIndicators: false) { Text(text).csSystemFont(12, .regular, .monospaced).fixedSize().padding(10) }
                        .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
