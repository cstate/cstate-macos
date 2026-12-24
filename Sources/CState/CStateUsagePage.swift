import AppKit
import SwiftUI
import UniformTypeIdentifiers

// AI, Usage: how much of each limit is left, where the use went, and what to do with the rest.

struct AIUsage: View {
    @ObservedObject var viewModel: OperatorViewModel
    @ObservedObject private var center = UsageCenter.shared

    var body: some View {
        Group {
            if !center.isOn {
                CSMacEmpty(icon: "chart-line-up", title: "cState does not count the use", text: "Turn it on to see your limits, your credits and what each chat costs. All of it stays on this Mac.", behind: ["coins", "robot"]) {
                    Button { center.setOn(true) } label: { Text("Count the use") }.csButton(.primary)
                }.padding(.horizontal, CSMac.margin)
            } else {
                AIPage {
                    UsageProgress(center: center)
                    UsageLimits(center: center)
                    if !center.snapshot.credits.isEmpty { UsageCredits(center: center) }
                    if !center.snapshot.events.isEmpty { UsageAhead(events: center.snapshot.events) }
                    if !center.snapshot.advice.isEmpty { UsageAdviceList(center: center, viewModel: viewModel) }
                    UsageWhere(center: center, viewModel: viewModel)
                    #if !APP_STORE
                    if CStateCommand.shared.isBundled { NightRunsSection(projects: center.snapshot.month.projects.map(\.id).filter { $0.hasPrefix("/") }.prefix(20).map { $0 }) }
                    #endif
                    UsagePlanned(center: center)
                    if let check = center.snapshot.check { UsagePlanCheck(check: check) }
                    UsageKeeping(center: center)
                }
            }
        }
        .csMacSeen { center.isSeen = $0 }
        .onDisappear { center.isSeen = false }
    }
}

// MARK: First reading

private struct UsageProgress: View {
    @ObservedObject var center: UsageCenter
    var body: some View {
        if let part = center.progress {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reading your chat logs, \(Int(part * 100))%").csFont(.body, .semibold).monospacedDigit()
                CSMacMeter(part: part)
                Text("This happens once. You can go on with your work.").csFont(.callout).foregroundStyle(CSColor.secondary)
            }
            .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.bottom, 14)
            .accessibilityElement(children: .combine)
        }
        if ClaudeCodeFolder.shared.needsAccess {
            HStack(spacing: 12) {
                CSAgentMark(id: "claude-code", size: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add the folder of Claude Code").csFont(.body, .semibold)
                    Text("Pick .claude in your home folder. cState only reads it.").csFont(.callout).foregroundStyle(CSColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { pick() } label: { CSLabel("Add", icon: "plus") }.csButton()
            }
            .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.bottom, 14)
        }
    }
    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.showsHiddenFiles = true
        panel.directoryURL = ClaudeCodeFolder.standard; panel.prompt = "Add"; panel.message = "Pick the .claude folder in your home folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if ClaudeCodeFolder.shared.allow(url) { center.readLimitsNow() } else {
            let alert = NSAlert()
            alert.messageText = "This is not the folder of Claude Code"; alert.informativeText = "It is named .claude and has a folder named projects in it."
            alert.runModal()
        }
    }
}

// MARK: Limits

private struct UsageLimits: View {
    @ObservedObject var center: UsageCenter
    private var agents: [String] { UsageCenter.agents.filter { agent in center.snapshot.limits.contains { $0.agent == agent } || center.problems[agent] != nil } }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            CSMacSection("Limits", first: true)
            Spacer(minLength: 8)
            if CStateAgentLauncher.canStart {
                Button { center.readLimitsNow() } label: { CSLabel(center.isReadingLimits.isEmpty ? "Read again" : "Reading…", icon: "arrow-clockwise") }
                    .csButton().disabled(!center.isReadingLimits.isEmpty)
            }
        }
        if agents.isEmpty {
            if !center.isReadingLimits.isEmpty { CSMacLoading("Reading your limits…") } else {
                CSMacEmpty("hourglass-medium", "No limits yet", CStateAgentLauncher.canStart ? "cState reads them from Claude Code and Codex when you are signed in there." : "cState reads the limits of Codex from its logs. The version from the App Store cannot ask Claude Code.")
            }
        } else {
            CSMacGrid(spacing: 12) { ForEach(agents, id: \.self) { agent in card(agent) } }
            if !CStateAgentLauncher.canStart {
                Text("The version from the App Store cannot ask Claude Code for its limits.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
            }
        }
    }

    private func card(_ agent: String) -> some View {
        let limits = center.snapshot.limits.filter { $0.agent == agent }, extra = center.snapshot.extra[agent], banked = center.snapshot.banked[agent] ?? []
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CSAgentMark(id: agent, size: 20)
                Text(AgentNames.name(agent)).csFont(.title3, .bold)
                Spacer(minLength: 8)
                CSMacMenuButton(title: center.snapshot.plans[agent].map { "\($0.name), $\($0.price)" } ?? "Plan") { plans(agent) }
            }
            ForEach(limits) { UsageBar(limit: $0) }
            if let problem = center.problems[agent] {
                Text(problem).csFont(.callout).foregroundStyle(CSTone.amber.text).fixedSize(horizontal: false, vertical: true)
            }
            let notes = notes(agent, extra: extra, banked: banked)
            if !notes.isEmpty { Text(notes.joined(separator: " ")).csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func notes(_ agent: String, extra: ExtraUsage?, banked: [BankedReset]) -> [String] {
        var notes: [String] = []
        if center.snapshot.isOnCredits(agent) { notes.append("\(AgentNames.name(agent)) uses your credits now.") }
        if !banked.isEmpty { notes.append(banked.count == 1 ? "1 extra reset is saved." : "\(banked.count) extra resets are saved.") }
        if let period = UsagePeriod.now(agent, Date()) { notes.append("Use counts \(period.weight == 0.5 ? "half" : "\(Int(period.weight * 100))%") until \(UsageText.day(period.end)).") }
        if let elsewhere = center.snapshot.limits.filter({ $0.agent == agent && $0.scope.isEmpty }).compactMap({ center.snapshot.worth[$0.id]?.elsewhere }).max(), elsewhere >= 2 {
            notes.append("About \(Int(elsewhere.rounded()))% was used in other places, such as the web or another computer.")
        }
        if let extra, extra.used > 0 || extra.limit != nil { notes.append("Paid extra use: \(extra.used.formatted(.currency(code: extra.currency)))" + (extra.limit.map { " of \($0.formatted(.currency(code: extra.currency)))" } ?? "") + ".") }
        if let at = center.readings[agent]?.at { notes.append("Read \(at.formatted(.relative(presentation: .named))).") }
        return notes
    }

    private func plans(_ agent: String) -> [NSMenuItem] {
        let stored = UserDefaults.standard.string(forKey: UsageCenter.planKey(agent))
        let own = CSMenuItem("As \(AgentNames.name(agent)) Says") { center.setPlan(nil, agent: agent) }
        own.state = stored == nil ? .on : .off
        return [own, .separator()] + AgentPlan.all.filter { $0.agent == agent }.map { plan in
            let item = CSMenuItem("\(plan.name), $\(plan.price) a Month") { center.setPlan(plan, agent: agent) }
            item.state = stored == plan.id ? .on : .off
            return item
        }
    }
}

/// One limit: what is used, a mark for the usual pace, and what happens next.
private struct UsageBar: View {
    let limit: QuotaState
    private var isClose: Bool { limit.shared.isClose }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { time in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(limit.title).csFont(.body, .semibold)
                    Spacer(minLength: 8)
                    Text("\(Int(limit.used.rounded()))% used").csFont(.body, .semibold).monospacedDigit()
                }
                CSMacMeter(part: limit.used / 100, color: limit.used >= 95 ? CSTone.red.fill : isClose ? CSTone.amber.fill : .primary)
                    .overlay(alignment: .leading) {
                        if let pace = limit.pace, pace > 1, pace < 99 {
                            GeometryReader { g in RoundedRectangle(cornerRadius: 1).fill(CSMac.icon).frame(width: 2, height: 13).offset(x: g.size.width * pace / 100 - 1, y: -4) }
                        }
                    }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(UsageText.outlook(limit, now: time.date)).foregroundStyle(isClose ? CSTone.amber.text : CSColor.secondary)
                    Spacer(minLength: 0)
                    if let resets = limit.resets, resets > time.date { Text("New \(UsageText.day(resets, now: time.date))").foregroundStyle(CSColor.secondary) }
                }.csFont(.callout)
            }
        }
        .help(limit.pace.map { "The mark at \(Int($0.rounded()))% is where you would be if you used all of it at your usual hours." } ?? "")
        .accessibilityElement(children: .combine)
    }
}

// MARK: Credits

private struct UsageCredits: View {
    @ObservedObject var center: UsageCenter
    @State private var edits: String?
    @State private var date = Date()

    var body: some View {
        CSMacSection("Credits")
        CSMacGrid(spacing: 12) { ForEach(center.snapshot.credits, id: \.agent) { card($0) } }
    }

    private func card(_ credit: CreditState) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CSAgentMark(id: credit.agent, size: 20)
                Text("\(UsageText.number(Int(credit.balance))) credits").csFont(.title3, .bold).monospacedDigit()
                Spacer(minLength: 8)
                Button { date = credit.expires ?? Date().addingTimeInterval(7 * 86_400); edits = credit.agent } label: { Text(credit.expires == nil ? "Add end date" : "Change end date") }.csButton()
                    .popover(isPresented: Binding(get: { edits == credit.agent }, set: { if !$0 { edits = nil } }), arrowEdge: .bottom) { editor(credit) }
            }
            HStack(spacing: 12) {
                CSMacFigure(title: "You use", value: credit.pace >= 1 ? "\(UsageText.number(Int(credit.pace))) a day" : nil, missing: "Nothing this week")
                CSMacFigure(title: "At this pace", value: credit.runsOut.map { out in out.timeIntervalSinceNow > 365 * 86_400 ? "More than a year" : "Gone \(UsageText.day(out))" }, missing: "They stay")
                CSMacFigure(title: "They expire", value: credit.expires.map { UsageText.day($0) }, missing: "No date")
            }
            Text(line(credit)).csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private func line(_ credit: CreditState) -> String {
        guard let expires = credit.expires, let perDay = credit.perDay else { return "\(AgentNames.name(credit.agent)) does not say when credits expire. Add the date from your receipt." }
        if let out = credit.runsOut, out < expires { return "They run out before they expire." }
        return "Use about \(UsageText.number(Int(perDay.rounded(.up)))) a day to use them all before they expire."
    }
    private func editor(_ credit: CreditState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CSDatePicker("Last day", selection: $date, from: Date(), showsTime: false)
            HStack(spacing: 8) {
                if credit.expires != nil { Button("Remove") { center.setCreditsEnd(nil, agent: credit.agent); edits = nil }.csButton() }
                Spacer(minLength: 0)
                Button("Save") { center.setCreditsEnd(date, agent: credit.agent); edits = nil }.csButton(.primary).keyboardShortcut(.defaultAction)
            }
        }.padding(16).csWidth(280)
    }
}

// MARK: Next days

private struct UsageAhead: View {
    let events: [UsageEvent]
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            CSMacSection("Next 14 days")
            Spacer(minLength: 8)
            Button { save() } label: { CSLabel("Calendar file", icon: "calendar-blank") }.csButton().padding(.top, 14)
        }
        CSMacGrid {
            ForEach(events) { event in
                VStack(spacing: 0) {
                    CSMacLine()
                    CSMacItem(event.title, note: UsageText.day(event.date).csCapitalized) {
                        CSIcon(event.kind == .credits ? "coins" : event.kind == .period ? "calendar-blank" : "arrow-clockwise", size: 20).foregroundStyle(CSMac.icon)
                    }
                }
            }
        }
    }
    private func save() { UsageSave.text(UsageExport.calendar(events), name: "cState AI limits.ics", type: UTType(filenameExtension: "ics") ?? .data) }
}

private extension String {
    var csCapitalized: String { prefix(1).uppercased() + dropFirst() }
}

private enum UsageSave {
    @MainActor static func text(_ text: String, name: String, type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name; panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: Advice

private struct UsageAdviceList: View {
    @ObservedObject var center: UsageCenter
    @ObservedObject var viewModel: OperatorViewModel
    var body: some View {
        CSMacSection("Worth a look")
        CSMacGrid {
            ForEach(center.snapshot.advice) { advice in
                VStack(spacing: 0) {
                    CSMacLine()
                    if let action = advice.action, title(action) != nil || opens(action) {
                        Button { run(action) } label: { item(advice, chevron: true) }.buttonStyle(CSMacRowStyle())
                    } else { item(advice, chevron: false) }
                }
            }
        }
    }
    private func item(_ advice: UsageAdvice, chevron: Bool) -> some View {
        CSMacItem(advice.title, note: advice.note, chevron: chevron) { CSIcon(advice.icon, size: 20).foregroundStyle(CSMac.icon) }
    }
    private func title(_ action: UsageAdvice.Action) -> String? { if case .chat(let id) = action { return center.thread(id) }; return nil }
    private func opens(_ action: UsageAdvice.Action) -> Bool {
        switch action { case .chat: false; case .start: CStateAgentLauncher.canStart; case .planner, .skills: true }
    }
    private func run(_ action: UsageAdvice.Action) {
        switch action {
        case .chat(let id): UsageOpen.chat(id, center, viewModel)
        case .start: UserDefaults.standard.set("agents", forKey: "csAITabV1")
        case .planner: NotificationCenter.default.post(name: UsagePlanned.adds, object: nil)
        case .skills: NotificationCenter.default.post(name: CSMacCommands.go, object: CSMacPane.prompts.rawValue)
        }
    }
}

@MainActor private enum UsageOpen {
    static func chat(_ id: String, _ center: UsageCenter, _ viewModel: OperatorViewModel) {
        guard let thread = center.thread(id), let found = viewModel.snapshot.codexThreads.first(where: { $0.id == thread }) else { return }
        viewModel.openInApp(found)
    }
}

// MARK: Where it went

private struct UsageWhere: View {
    @ObservedObject var center: UsageCenter
    @ObservedObject var viewModel: OperatorViewModel
    @AppStorage("usage.page.period") private var period = "week"
    @AppStorage("usage.page.table") private var table = "chats"
    @State private var project: String?
    @State private var report = UsageReport()
    @State private var isLoaded = false
    @State private var shown = 12

    private static let periods: [(id: String, title: String)] = [("today", "Today"), ("week", "This week"), ("month", "30 days")]
    private static let tables: [(id: String, title: String)] = [("chats", "Chats"), ("projects", "Projects"), ("skills", "Skills"), ("models", "Models"), ("servers", "MCP")]

    /// "This week" is the window of the vendor. Without one it is the last 7 days.
    private var since: [String: Date] {
        Dictionary(uniqueKeysWithValues: UsageCenter.agents.map { agent in
            let from: Date
            switch period {
            case "today": from = Calendar.current.startOfDay(for: Date())
            case "month": from = Date().addingTimeInterval(-30 * 86_400)
            default: from = weekly(agent)?.start ?? Date().addingTimeInterval(-7 * 86_400)
            }
            return (agent, from)
        })
    }
    private func weekly(_ agent: String) -> QuotaState? { center.snapshot.limits.first { $0.agent == agent && $0.scope.isEmpty && $0.minutes == 10_080 && $0.outlook != .fresh } }
    private var items: [UsageItem] {
        switch table {
        case "projects": report.projects
        case "skills": report.skills
        case "models": report.models
        case "servers": report.servers
        default: report.chats
        }
    }

    var body: some View {
        CSMacSection("Where it went")
        CSMacFlow(spacing: 10) {
            CSMacSegmented(options: Self.tables, selection: $table, label: "Group by")
            CSMacSegmented(options: Self.periods, selection: $period, label: "Time")
            CSMacMenuButton(title: project.map(name) ?? "All projects", icon: "folder-open", isActive: project != nil) { projects }
        }
        .padding(.bottom, 12)
        summary.padding(.bottom, 10)
        if !isLoaded { CSMacLoading("Adding it up…") }
        else if items.isEmpty { CSMacNone(empty) }
        else {
            CSMacGrid { ForEach(Array(items.prefix(shown))) { item in row(item) } }
            if items.count > shown { Button("Show more") { shown += 24 }.csButton().padding(.top, 10) }
            if table == "skills" { unused }
        }
        Color.clear.frame(height: 0)
            .task(id: "\(period)|\(project ?? "-")|\(center.snapshot.today)|\(center.snapshot.started != nil)") { load() }
            .onChange(of: table) { _ in shown = 12 }
    }
    private func load() {
        center.report(since: since, project: project) { report = $0; isLoaded = true; center.findNames(Array($0.chats.prefix(shown))) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(UsageText.dollars(report.total.dollars)).monospacedDigit().csFont(.title2, .bold)
                    Text("at API prices. \(UsageText.tokens(report.total.tokens.total)) tokens in \(UsageText.number(report.total.chats.count)) chats").monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                CSMacBars(values: center.snapshot.days.map { Int(($0 * 100).rounded()) }).frame(width: 220, height: 44)
                    .help("The cost of each of the last 30 days, in all projects")
            }
            if report.total.unpriced > 0 { Text("\(UsageText.tokens(report.total.unpriced)) tokens are from models without a public price.").csFont(.callout).foregroundStyle(CSColor.secondary) }
        }
        .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private var empty: String {
        switch table {
        case "skills": "No skill was used in this time."
        case "servers": "No MCP server was used in this time."
        default: "Nothing was used in this time."
        }
    }

    private func row(_ item: UsageItem) -> some View {
        let opens = table == "chats" && center.thread(item.id) != nil
        return VStack(spacing: 0) {
            CSMacLine()
            Button {
                if opens { UsageOpen.chat(item.id, center, viewModel) } else if table == "projects", item.id != "?" { project = item.id; table = "chats" }
            } label: {
                CSMacItem(title: title(item), note: note(item), titleLines: 1) { lead(item) } trail: {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(table == "skills" ? "\(item.uses)×" : UsageText.dollars(item.dollars)).csFont(.body, .semibold)
                        Text(table == "skills" ? UsageText.dollars(item.dollars) : share(item)).csFont(.callout).foregroundStyle(CSColor.secondary)
                    }.monospacedDigit()
                }
            }
            .buttonStyle(CSMacRowStyle())
            .contextMenu {
                if opens { Button("Open Chat") { UsageOpen.chat(item.id, center, viewModel) } }
                Button("Copy Name") { CSClipboard.copy(title(item)) }
                if table == "projects", item.id.hasPrefix("/") { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.id)]) } }
            }
        }
    }
    @ViewBuilder private func lead(_ item: UsageItem) -> some View {
        if table == "projects" { CSIcon("folder", size: 20).foregroundStyle(CSMac.icon) }
        else if table == "skills" { CSIcon("sparkle", size: 20).foregroundStyle(CSMac.icon) }
        else if table == "servers" { CSIcon("terminal-window", size: 20).foregroundStyle(CSMac.icon) }
        else { CSAgentMark(id: item.agents.first ?? "", size: 20) }
    }
    private func name(_ project: String) -> String { project == "?" || project.isEmpty ? "No project" : (project as NSString).lastPathComponent }
    private func title(_ item: UsageItem) -> String {
        switch table {
        case "projects": name(item.id)
        case "models": ModelNames.name(item.id)
        case "skills", "servers": item.id
        default: center.names[item.id]?.title ?? "Chat in \(name(item.project))"
        }
    }
    private func note(_ item: UsageItem) -> String {
        var parts: [String] = []
        switch table {
        case "chats":
            parts.append(name(item.project))
            if item.helpers > 0, item.dollars > 0 { parts.append("\(Int((item.helpers / item.dollars * 100).rounded()))% by helpers") }
            if item.carried >= 100_000 { parts.append("carries \(UsageText.tokens(item.carried)) tokens") }
        case "skills": parts.append(item.agents.sorted().map(AgentNames.name).joined(separator: " and "))
        default: parts.append(item.chats.count == 1 ? "1 chat" : "\(UsageText.number(item.chats.count)) chats")
        }
        if table != "skills" { parts.append("\(UsageText.tokens(item.tokens.total)) tokens") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
    /// Its part of the weekly limit when that is known, else its part of the cost.
    private func share(_ item: UsageItem) -> String {
        if period != "month", item.agents.count == 1, let agent = item.agents.first, let limit = weekly(agent), let value = center.snapshot.worth[limit.id]?.perPercent, value > 0 {
            let part = item.dollars / value
            return part < 0.5 ? "< 1% of the week" : "about \(Int(part.rounded()))% of the week"
        }
        guard report.total.dollars > 0 else { return "" }
        let part = item.dollars / report.total.dollars * 100
        return part < 0.5 ? "< 1%" : "\(Int(part.rounded()))%"
    }
    private var projects: [NSMenuItem] {
        let all = CSMenuItem("All Projects") { project = nil }
        all.state = project == nil ? .on : .off
        return [all, .separator()] + center.snapshot.month.projects.filter { $0.id != "?" }.prefix(30).map { item in
            let row = CSMenuItem(name(item.id)) { project = item.id }
            row.state = project == item.id ? .on : .off
            return row
        }
    }
    @ViewBuilder private var unused: some View {
        let list = center.snapshot.unusedSkills
        if !list.isEmpty {
            DisclosureGroup {
                Text(list.joined(separator: ", ")).csFont(.callout).foregroundStyle(CSColor.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            } label: { Text("\(list.count) of \(center.snapshot.installedSkills) installed skills had no use in 30 days").csFont(.body, .semibold) }
                .padding(.top, 14)
        }
    }
}

// MARK: Planner

private struct UsagePlanned: View {
    static let adds = Notification.Name("cstateUsagePlannerAdds")
    @ObservedObject var center: UsageCenter
    @State private var edited: PlannedWork?
    @State private var problem: String?

    var body: some View {
        let work = center.snapshot.planned.filter { $0.started == nil }, places = center.places
        HStack(alignment: .firstTextBaseline) {
            CSMacSection("Planned work")
            Spacer(minLength: 8)
            Button { add() } label: { CSLabel("Add", icon: "plus") }.csButton().padding(.top, 14)
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.adds)) { _ in add() }
        .sheet(item: $edited) { UsageWorkSheet(work: $0, center: center) }
        if work.isEmpty {
            CSMacEmpty("list-bullets", "Nothing is planned", "Write down work for later. cState says if it fits now, after a reset, or with another agent.")
        } else {
            CSMacGrid { ForEach(work) { item in row(item, places[item.id]) } }
        }
        if let problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.amber.text).padding(.top, 8) }
    }
    private func add() {
        let room = AgentRoom.best(limits: center.snapshot.limits, credits: center.snapshot.credits, now: Date())
        edited = PlannedWork(text: "", project: center.snapshot.week.projects.first { $0.id.hasPrefix("/") }?.id ?? "", agent: room?.agent ?? "claude-code")
    }
    private func row(_ work: PlannedWork, _ place: WorkPlace?) -> some View {
        VStack(spacing: 0) {
            CSMacLine()
            CSMacItem(title: work.text.split(separator: "\n").first.map(String.init) ?? work.text, note: note(work, place), noteTone: place?.place == .now ? .green : nil, titleLines: 1) {
                CSAgentMark(id: work.agent, size: 20)
            } trail: {
                if CStateAgentLauncher.canStart { Button { start(work, other(place)) } label: { CSLabel("Start", icon: "play") }.csButton() }
                else { Button { CSClipboard.copy(work.text) } label: { Text("Copy") }.csButton() }
                CSMacMoreButton(label: "More") {
                    var items: [NSMenuItem] = [CSMenuItem("Edit…") { edited = work }]
                    if CStateAgentLauncher.canStart, other(place) != nil { items.append(CSMenuItem("Start with \(AgentNames.name(work.agent))") { start(work, nil) }) }
                    return items + [CSMenuItem("Done") { var done = work; done.started = Date(); center.save(done) }, .separator(), CSMenuItem("Delete") { center.remove(work) }]
                }
            }
        }
    }
    private func other(_ place: WorkPlace?) -> String? { if case .other(let agent) = place?.place { return agent }; return nil }
    private func note(_ work: PlannedWork, _ place: WorkPlace?) -> String {
        guard let place else { return work.size.title }
        let first: String
        switch place.place {
        case .now: first = "Fits now"
        case .after(let date): first = "After the reset, \(UsageText.day(date))"
        case .other(let agent): first = "Fits \(AgentNames.name(agent)) now"
        case .unknown: return place.note
        }
        return "\(first). \(place.note)" + (work.startsAlone ? ". Starts by itself" : "")
    }
    private func start(_ work: PlannedWork, _ agent: String?) { Task { problem = await center.start(work, with: agent) } }
}

private struct UsageWorkSheet: View {
    @State var work: PlannedWork
    @ObservedObject var center: UsageCenter
    @Environment(\.dismiss) private var dismiss
    private var projects: [String] {
        var list = center.snapshot.month.projects.map(\.id).filter { $0.hasPrefix("/") }.prefix(25).map { $0 }
        if !work.project.isEmpty, !list.contains(work.project) { list.insert(work.project, at: 0) }
        return list
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Planned work").csFont(.title2, .bold)
            TextEditor(text: $work.text).csFont(.body).scrollContentBackground(.hidden).padding(8).csHeight(110)
                .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityLabel("What the agent has to do")
            Text("The agent gets this text as its first message.").csFont(.callout).foregroundStyle(CSColor.secondary)
            CSMacControlRow(title: "Agent") { CSMacSegmented(options: UsageCenter.agents.map { ($0, AgentNames.name($0)) }, selection: $work.agent, label: "Agent") }
            CSMacControlRow(title: "Size", note: "Compared with your own chats") { CSMacSegmented(options: PlannedWork.Size.allCases.map { ($0, $0.title) }, selection: $work.size, label: "Size") }
            CSMacControlRow(title: "Project") {
                CSMacMenuButton(title: work.project.isEmpty ? "None" : (work.project as NSString).lastPathComponent, icon: "folder-open") {
                    [CSMenuItem("None") { work.project = "" }, .separator()] + projects.map { path in CSMenuItem((path as NSString).lastPathComponent) { work.project = path } }
                }
            }
            if CStateAgentLauncher.canStart {
                CSMacSwitchRow(title: "Start by itself after the reset", note: "Opens the agent in Terminal. It still asks before it changes something", isOn: work.startsAlone) { work.startsAlone.toggle() }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.csButton().keyboardShortcut(.cancelAction)
                Button("Save") { center.save(work); dismiss() }.csButton(.primary).keyboardShortcut(.defaultAction)
                    .disabled(work.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).csWidth(480)
    }
}

// MARK: Plan check

private struct UsagePlanCheck: View {
    let check: PlanCheck
    private var note: String {
        let limits = "A smaller plan also has a smaller 5-hour limit, and that is not compared here."
        guard check.estimated > 0 else { return limits }
        return (check.estimated == check.weeks ? "This is an estimate from the cost of your chats on this Mac. It gets exact as cState reads your limits each week. " : "\(check.estimated) of these weeks are an estimate from the cost of your chats on this Mac. ") + limits
    }
    var body: some View {
        CSMacSection("Your plan")
        CSMacGrid {
            ForEach(check.options) { option in
                VStack(spacing: 0) {
                    CSMacLine()
                    CSMacItem(title: "\(option.plan.name), $\(option.plan.price) a month", note: option.fits == check.weeks ? "Enough in each of the last \(check.weeks) weeks" : "Enough in \(option.fits) of the last \(check.weeks) weeks") {
                        CSMacRing(part: Double(option.fits) / Double(max(1, check.weeks)), color: option.fits == check.weeks ? CSTone.green.fill : .primary, size: 18)
                    } trail: {
                        if option.plan == check.current { CSMacChip(text: "Now") } else if option.plan == check.best { CSMacChip(text: "Would do") }
                    }
                }
            }
        }
        Text(note)
            .csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
    }
}

// MARK: History

private struct UsageKeeping: View {
    @ObservedObject var center: UsageCenter
    @State private var asks = false
    private var since: String {
        guard let started = center.snapshot.started else { return "" }
        return ", since " + started.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(center.snapshot.unreadable, id: \.self) { agent in
                Text("\(AgentNames.name(agent)) changed the format of its logs. Some numbers can be too low until cState has an update.").csFont(.callout).foregroundStyle(CSTone.amber.text)
            }
            if let failure = center.failure { Text(failure).csFont(.callout).foregroundStyle(CSTone.amber.text) }
            HStack(spacing: 12) {
                Text("Counts and costs only, on this Mac\(since). Your plan is not billed at API prices.")
                    .csFont(.callout).foregroundStyle(CSColor.secondary).frame(maxWidth: .infinity, alignment: .leading)
                CSMacMenuButton(title: "Usage", icon: "chart-line-up") {
                    [CSMenuItem("Save as CSV…") { center.csv { UsageSave.text($0, name: "cState AI usage.csv", type: .commaSeparatedText) } },
                     .separator(),
                     CSMenuItem("Stop Counting") { center.setOn(false) },
                     CSMenuItem("Delete and Count Again…") { asks = true }]
                }
            }
        }
        .padding(.top, 24)
        .alert("Delete the counted usage on this Mac?", isPresented: $asks) {
            Button("Delete", role: .destructive) { center.deleteHistory() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("cState then reads the logs that are still on this Mac again. The use from logs that are gone cannot come back.") }
    }
}

// MARK: Tell me

/// The switches for the messages about agents, in AI, Automation.
struct AgentNoticeSettings: View {
    @ObservedObject private var notices = AgentNotices.shared
    @AppStorage(AgentNotices.macKey) private var onMac = true
    @AppStorage(AgentNotices.phoneKey) private var onPhone = true
    @AppStorage(AgentNotices.awayKey) private var onlyAway = true
    private var kinds: [AgentNotice.Kind] { AgentNotice.Kind.allCases }
    private var isAnyOn: Bool { kinds.contains { notices.isOn($0) } }

    var body: some View {
        CSMacSection("Tell me").padding(.top, 6)
        CSMacGrid {
            ForEach(kinds) { kind in
                row { CSMacSwitchRow(title: kind.title, note: kind.note, icon: kind.icon, isOn: notices.isOn(kind)) { notices.set(kind, !notices.isOn(kind)) } }
            }
        }
        if isAnyOn {
            CSMacSection("Where").padding(.top, 6)
            CSMacGrid {
                row { CSMacSwitchRow(title: "This Mac", note: "The Inbox always has the message too", icon: "laptop", isOn: onMac) { onMac.toggle() } }
                row { CSMacSwitchRow(title: "iPhone and iPad", note: notices.phoneProblem ?? "Through your cState account, or your own iCloud", icon: "device-mobile", isOn: onPhone) { onPhone.toggle() } }
                row { CSMacSwitchRow(title: "Only when I am away", note: "No push to other devices while you use this Mac", icon: "bell", isOn: onlyAway) { onlyAway.toggle() }.disabled(!onPhone) }
            }
        }
        Text("cState sees the end of the work of Claude Code, Codex and Hermes Agent. Other agents do not hold the message back.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
    }
    private func row<Row: View>(@ViewBuilder _ content: () -> Row) -> some View { VStack(spacing: 0) { CSMacLine(); content() } }
}

/// Shows once in Agents, after the first long piece of work.
struct AgentNoticeOffer: View {
    @ObservedObject private var center = UsageCenter.shared
    var body: some View {
        if center.offersFinished {
            HStack(spacing: 12) {
                CSIcon("bell-ringing", size: 20).foregroundStyle(CSMac.icon).csMinWidth(22)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your agents just finished").csFont(.body, .semibold)
                    Text("cState can tell you the next time, here and on your iPhone.").csFont(.callout).foregroundStyle(CSColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button("No") { center.answerOffer(false) }.csButton()
                Button("Tell me") { center.answerOffer(true) }.csButton(.primary)
            }
            .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.bottom, 14)
        }
    }
}

/// Which agent has room, beside "Start an agent".
struct AgentRoomLine: View {
    @ObservedObject private var center = UsageCenter.shared
    var body: some View {
        let rooms = AgentRoom.all(limits: center.snapshot.limits, credits: center.snapshot.credits, now: Date()), empty = Set(center.snapshot.limits.filter { $0.outlook == .full && $0.scope.isEmpty }.map(\.agent)).subtracting(rooms.map(\.agent)).sorted()
        if !rooms.isEmpty || !empty.isEmpty {
            CSMacFlow {
                ForEach(rooms, id: \.agent) { room in chip(room.agent, room.text) }
                ForEach(empty, id: \.self) { chip($0, "used up") }
            }.padding(.bottom, 10)
        }
    }
    private func chip(_ agent: String, _ text: String) -> some View {
        HStack(spacing: 6) { CSAgentMark(id: agent, size: 14); Text("\(AgentNames.name(agent)): \(text)").csFont(.callout).monospacedDigit() }
            .padding(.horizontal, 9).csHeight(26).background(CSMac.fill, in: Capsule()).accessibilityElement(children: .combine)
    }
}
