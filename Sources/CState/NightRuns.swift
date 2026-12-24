#if !APP_STORE
import AppKit
import SwiftUI

// Agent runs that finish. `cstate night` does the work in a program of its own, so a run goes on when cState quits.
// This file reads the runs from ~/.cstate/night, shows them on AI, Usage, and tells the person when one waits.

struct NightRun: Decodable, Identifiable, Equatable {
    struct Round: Decodable, Equatable { struct Check: Decodable, Equatable { let ok: Bool; let command: String; let tail: String? }; let did: String; let files: Int; let check: Check? }
    struct Question: Decodable, Equatable, Identifiable { let id: String, text: String; let answer: String? }
    struct Checkpoint: Decodable, Equatable { let number: Int; let ok: Bool? }
    let id: String, title: String, task: String, folder: String, agent: String, state: String
    let model: String?, reason: String?, note: String?, tell: String?
    let cap: Double, spent: Double, files: Int
    let rounds: [Round], questions: [Question], checkpoints: [Checkpoint]
    let started_at: String, ended_at: String?, resume_at: String?, alert_at: String?

    var isLive: Bool { ["working", "waiting", "limit"].contains(state) }
    var open: [Question] { questions.filter { $0.answer == nil } }
    var label: String {
        switch state { case "working": "Works"; case "waiting": "Waits for you"; case "limit": "Waits for the reset"; case "done": "Done"; case "looping": "Looping"; default: "Stopped" }
    }
    var tone: CSTone { switch state { case "working", "done": .green; case "waiting", "looping": .amber; case "stopped": .red; default: .grey } }
    var icon: String { switch state { case "done": "check-circle"; case "waiting": "chat-circle-text"; case "looping": "arrows-clockwise"; case "stopped": "warning-circle"; case "limit": "hourglass-medium"; default: "moon" } }
    var money: String { String(format: "$%.2f", spent) }
    var place: String { (folder as NSString).lastPathComponent }
    /// The last checkpoint where the tests passed.
    var good: Int? { checkpoints.last { $0.ok == true }?.number }
    static func date(_ text: String?) -> Date? { text.flatMap(MonitorBotIncidentDraft.parseDate) }
}

struct NightReady: Decodable, Equatable { struct Row: Decodable, Equatable, Identifiable { let id: String, title: String, state: String, note: String }; let ready: Bool; let rows: [Row] }

@MainActor final class NightCenter: ObservableObject {
    static let shared = NightCenter()
    private static let toldKey = "night.told.v1", morningKey = "night.morning.v1"
    @Published private(set) var runs: [NightRun] = []
    @Published private(set) var problem: String?
    private var loop: Task<Void, Never>?
    private var folder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cstate/night", isDirectory: true) }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.read(); self?.tell()
                try? await Task.sleep(for: .seconds(self?.runs.contains(where: \.isLive) == true ? 4 : 30), tolerance: .seconds(1))
            }
        }
    }
    func read() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let found = names.compactMap { name in (try? Data(contentsOf: folder.appendingPathComponent(name + "/run.json"))).flatMap { try? JSONDecoder().decode(NightRun.self, from: $0) } }.sorted { $0.started_at > $1.started_at }
        if found != runs { runs = found }
    }

    // MARK: what it tells

    /// A run that waits for 10 minutes, or that stopped, is news now when the person chose that. Everything else waits for the morning.
    private func tell() {
        var told = Set(UserDefaults.standard.stringArray(forKey: Self.toldKey) ?? []); let before = told
        for run in runs {
            guard run.tell == "now", let news: (key: String, title: String, text: String) = run.state == "waiting" && run.alert_at != nil ? ("\(run.id):\(run.open.first?.id ?? "")", "A run waits for you", "It has a question. It waits for more than 10 minutes.")
                : ["stopped", "looping"].contains(run.state) && run.ended_at != nil ? ("\(run.id):\(run.ended_at ?? "")", run.state == "looping" ? "A run goes in circles" : "A run stopped", run.reason ?? "") : nil else { continue }
            // A stop that the person made is no news.
            if told.insert(news.key).inserted, run.reason != "You stopped it.", let at = NightRun.date(run.state == "waiting" ? run.alert_at : run.ended_at), at.timeIntervalSinceNow > -12 * 3600 {
                AgentNotices.shared.tell(AgentNotice(id: "night:" + run.id, kind: .night, title: news.title, message: news.text, date: Date()), always: true)
            }
        }
        if told != before { UserDefaults.standard.set(Array(told.sorted().suffix(200)), forKey: Self.toldKey) }
        morning()
    }
    /// Once a day, when the person is back: what is done, what stopped, and what it cost.
    private func morning() {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        guard calendar.component(.hour, from: Date()) >= 5, AgentNotices.isHere, (UserDefaults.standard.object(forKey: Self.morningKey) as? Date ?? .distantPast) < today else { return }
        let since = today.addingTimeInterval(-10 * 3600)
        let night = runs.filter { NightRun.date($0.started_at).map { $0 >= since && $0 < today.addingTimeInterval(5 * 3600) } == true }
        guard !night.isEmpty else { return }
        UserDefaults.standard.set(Date(), forKey: Self.morningKey)
        let done = night.filter { $0.state == "done" }, rest = night.filter { $0.state != "done" }
        let lines = rest.prefix(3).map { "\($0.title.prefix(50)): \($0.reason ?? $0.label)" }
        AgentNotices.shared.tell(AgentNotice(id: "night-report", kind: .night, title: "\(done.count) of \(night.count) run\(night.count == 1 ? "" : "s") done, \(String(format: "$%.2f", night.reduce(0) { $0 + $1.spent }))", message: lines.isEmpty ? "Everything is finished." : lines.joined(separator: "\n"), date: Date()), always: true)
    }

    // MARK: what the person does

    @discardableResult func run(_ words: [String]) async -> String? {
        problem = nil
        do { let answer = try await CStateCommand.shared.cli(["night"] + words); read(); return answer } catch { problem = error.localizedDescription; read(); return nil }
    }
    func ready(_ words: [String]) async -> NightReady? {
        // It ends with 1 when something is not ready, and the answer is still in the output.
        guard let text = try? await CStateCommand.shared.cli(["night", "ready", "--json"] + words, okCodes: [0, 1]) else { return nil }
        return try? JSONDecoder().decode(NightReady.self, from: Data(text.utf8))
    }
}

// MARK: On AI, Usage

struct NightRunsSection: View {
    @ObservedObject private var center = NightCenter.shared
    let projects: [String]
    @State private var adds = false
    @State private var shown: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            CSMacSection("Runs for the night")
            Spacer(minLength: 8)
            Button { adds = true } label: { CSLabel("New run", icon: "moon") }.csButton().padding(.top, 14)
        }
        .sheet(isPresented: $adds) { NightRunSheet(projects: projects) }
        .sheet(item: Binding(get: { center.runs.first { $0.id == shown } }, set: { shown = $0?.id })) { NightRunDetail(run: $0) }
        if center.runs.isEmpty {
            CSMacEmpty("moon", "No run yet", "An agent works while you sleep. It stops at your spend cap, and every step can be undone.")
        } else {
            CSMacGrid {
                ForEach(center.runs.prefix(8)) { run in
                    VStack(spacing: 0) {
                        CSMacLine()
                        Button { shown = run.id } label: {
                            CSMacItem(title: run.title, note: note(run), noteTone: run.isLive ? run.tone : nil, chevron: true, titleLines: 1) { CSMark(icon: run.icon, tone: run.tone, size: 20) } trail: { Text(run.money).csFont(.body).monospacedDigit().foregroundStyle(CSColor.secondary) }
                        }.buttonStyle(CSMacRowStyle())
                    }
                }
            }
        }
    }
    private func note(_ run: NightRun) -> String {
        let why = run.state == "limit" ? NightRun.date(run.resume_at).map { "Goes on \($0.formatted(date: .omitted, time: .shortened))" } : run.state == "working" ? run.note ?? run.rounds.last?.did : run.reason
        return [run.label, why].compactMap { $0 }.joined(separator: ". ")
    }
}

private struct NightRunSheet: View {
    let projects: [String]
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var center = NightCenter.shared
    @State private var task = ""
    @State private var folder = ""
    @State private var agent = ""
    @State private var cap = 5
    @State private var hours = 10
    @State private var check = ""
    @State private var tells = true
    @State private var ready: NightReady?
    @State private var looking = false
    @State private var starting = false
    @State private var agents: [CStateAgentLauncher.Agent] = []

    private var words: [String] {
        var list = ["--folder", folder, "--cap", String(cap), "--hours", String(hours)]
        if !agent.isEmpty { list += ["--agent", agent] }
        let test = check.trimmingCharacters(in: .whitespacesAndNewlines); if !test.isEmpty { list += ["--check", test] }
        return list
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New run for the night").csFont(.title2, .bold)
            TextEditor(text: $task).csFont(.body).scrollContentBackground(.hidden).padding(8).csHeight(96)
                .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityLabel("What the agent has to do")
            Text("The agent changes files in the project. It runs no commands, so nothing is pushed or deleted elsewhere.").csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
            CSMacControlRow(title: "Project") {
                CSMacMenuButton(title: folder.isEmpty ? "Choose" : (folder as NSString).lastPathComponent, icon: "folder-open") {
                    projects.map { path in CSMenuItem((path as NSString).lastPathComponent) { folder = path } } + [.separator(), CSMenuItem("Other…") { pick() }]
                }
            }
            if agents.count > 1 { CSMacControlRow(title: "Agent") { CSMacSegmented(options: agents.map { ($0.id, $0.name) }, selection: $agent, label: "Agent") } }
            CSMacControlRow(title: "Spend cap", note: "The run stops there") { CSMacSegmented(options: [1, 5, 10, 25].map { ($0, "$\($0)") }, selection: $cap, label: "Spend cap") }
            CSMacControlRow(title: "Time") { CSMacSegmented(options: [4, 10, 24].map { ($0, "\($0) h") }, selection: $hours, label: "Time") }
            CSMacControlRow(title: "Test after each step") { TextField("npm test", text: $check).textFieldStyle(.roundedBorder).csWidth(200) }
            CSMacSwitchRow(title: "Tell me when it waits", note: tells ? "After 10 minutes, also on your iPhone" : "In the morning", isOn: tells) { tells.toggle() }
            if looking { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking at what can stop it").csFont(.callout).foregroundStyle(CSColor.secondary) } }
            else if let ready {
                VStack(alignment: .leading, spacing: 6) {
                    // What is fine needs no line of its own.
                    ForEach(ready.rows.filter { $0.state != "ok" }) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 8) { CSDot(tone: row.state == "stop" ? .red : .amber, size: 8); Text("\(row.title): \(row.note)").csFont(.callout).fixedSize(horizontal: false, vertical: true) }
                    }
                    if let limit {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { CSDot(tone: .amber, size: 8); Text("Usage limit: \(limit)").csFont(.callout).fixedSize(horizontal: false, vertical: true) }
                    }
                    if ready.ready { HStack(spacing: 8) { CSDot(tone: .green, size: 8); Text("Ready for the night").csFont(.callout) } }
                }
            }
            if let problem = center.problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.csButton().keyboardShortcut(.cancelAction)
                Button(starting ? "Starting…" : ready?.ready == false ? "Start anyway" : "Start") { start() }.csButton(.primary).keyboardShortcut(.defaultAction)
                    .disabled(starting || looking || folder.isEmpty || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ready?.rows.contains { $0.state == "stop" && ["git", "agent", "cap"].contains($0.id) } == true)
            }
        }
        .padding(20).csWidth(500)
        .task {
            agents = await CStateAgentLauncher.installed().filter { ["opencode", "claude", "codex"].contains($0.id) }
            if agent.isEmpty { agent = AgentPreference.shared.agents(for: .code).first { one in agents.contains { $0.id == one.id } }?.id ?? agents.first?.id ?? "" }
            if folder.isEmpty { folder = projects.first ?? "" }
        }
        .task(id: words) {
            guard !folder.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(500)); guard !Task.isCancelled else { return }
            looking = true; let answer = await center.ready(words); if !Task.isCancelled { ready = answer; looking = false }
        }
    }
    /// The tightest limit of the agent, when the run will meet it.
    private var limit: String? {
        let id = agent == "claude" ? "claude-code" : agent
        guard let tight = UsageCenter.shared.snapshot.limits.filter({ $0.agent == id && $0.scope.isEmpty }).min(by: { $0.left < $1.left }), tight.left < 40 else { return nil }
        return "\(Int(tight.left))% left. The run waits for the reset and goes on."
    }
    private func pick() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
    private func start() {
        starting = true
        Task {
            let title = task.split(separator: "\n").first.map { String($0.prefix(80)) } ?? "Run"
            if await center.run(["start", "--title=" + title, "--tell", tells ? "now" : "morning", "--anyway", "--json"] + words + ["--", task]) != nil { dismiss() }
            starting = false
        }
    }
}

private struct NightRunDetail: View {
    let run: NightRun
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var center = NightCenter.shared
    @State private var answers: [String: String] = [:]
    @State private var asks = false
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(run.title).csFont(.title2, .bold).lineLimit(2)
            HStack(spacing: 8) { CSBadge(text: run.label, tone: run.tone, icon: run.icon); Text("\(run.place) · \(AgentPreference.name(run.agent)) · \(run.money) of $\(run.cap.formatted()) · \(run.files) file\(run.files == 1 ? "" : "s")").csFont(.callout).foregroundStyle(CSColor.secondary) }
            if let reason = run.reason { Text(reason).csFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(run.open) { question in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(question.text).csFont(.body, .semibold).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            HStack {
                                TextField("Your answer", text: Binding(get: { answers[question.id] ?? "" }, set: { answers[question.id] = $0 })).textFieldStyle(.roundedBorder)
                                Button("Answer") { act(["answer", "--", run.id, question.id, answers[question.id] ?? ""]) }.csButton(.primary).disabled(working || (answers[question.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                    }
                    ForEach(Array(run.rounds.enumerated()), id: \.offset) { _, round in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            CSDot(tone: round.check.map { $0.ok ? .green : .red } ?? .grey, size: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(round.did).csFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                if let check = round.check, !check.ok { Text("Failed: \(check.command)").csFont(.callout).foregroundStyle(CSTone.red.text) }
                            }
                        }
                    }
                    if run.rounds.isEmpty { Text(run.note ?? "The first step is not finished yet.").csFont(.body).foregroundStyle(CSColor.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 320)
            if let problem = center.problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text) }
            HStack {
                if run.isLive { Button("Stop") { act(["stop", run.id]) }.csButton(.danger) } else {
                    if run.state != "done" { Button("Go on") { act(["resume", run.id]) }.csButton() }
                    if let good = run.good, good != run.checkpoints.last?.number { Button("Back to the last good step") { act(["back", run.id, String(good)]) }.csButton() }
                    if run.files > 0 { Button("Undo everything…") { asks = true }.csButton(.danger) }
                }
                Spacer()
                Button("Close") { dismiss() }.csButton().keyboardShortcut(.cancelAction)
            }.disabled(working)
        }
        .padding(20).csWidth(540)
        .confirmationDialog("Bring \(run.place) back to the state before this run?", isPresented: $asks) { Button("Undo everything", role: .destructive) { act(["back", run.id, "1"]) } } message: { Text("cState keeps the state of now as a checkpoint, so you can take this back.") }
    }
    private func act(_ words: [String]) { working = true; Task { await center.run(words); working = false } }
}
#endif
