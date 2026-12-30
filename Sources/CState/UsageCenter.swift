import AppKit
import Foundation

/// What the Usage page shows. It is worked out away from the main thread and then replaced as a whole.
struct UsageSnapshot: Equatable {
    var limits: [QuotaState] = []
    var credits: [CreditState] = []
    var banked: [String: [BankedReset]] = [:]
    var extra: [String: ExtraUsage] = [:]
    var events: [UsageEvent] = []
    /// The plan of each agent: what the person chose, or what the agent says.
    var plans: [String: AgentPlan] = [:]
    /// Dollars at API prices for one percent of each limit, as it counts now.
    var worth: [String: QuotaWorth] = [:]
    var advice: [UsageAdvice] = []
    var check: PlanCheck?
    var chats: [String: UsageChat] = [:]
    /// The last 7 and 30 days.
    var week = UsageReport(), month = UsageReport()
    var today = 0.0
    /// The cost of each day of the last 30, the oldest first.
    var days: [Double] = []
    var unusedSkills: [String] = [], installedSkills = 0
    var planned: [PlannedWork] = []
    var started: Date?
    /// Agents whose logs have a new format.
    var unreadable: [String] = []

    /// The limit is used up, and credits pay for the work.
    func isOnCredits(_ agent: String) -> Bool { limits.contains { $0.agent == agent && $0.scope.isEmpty && $0.outlook == .full } && credits.contains { $0.agent == agent && $0.balance >= 1 } }
}

/// Counts the use of the agents, reads their limits and tells the person about both.
@MainActor final class UsageCenter: ObservableObject {
    static let shared = UsageCenter()
    static let enabledKey = "usage.enabled"
    private static let marksKey = "usage.marks.v1", limitsKey = "usage.readings.v1"
    /// The agents that keep logs and limits cState can read.
    nonisolated static let agents = ["claude-code", "codex"]

    @Published private(set) var snapshot = UsageSnapshot()
    /// The share of the logs that is read, during the first reading.
    @Published private(set) var progress: Double?
    @Published private(set) var isReadingLimits: Set<String> = []
    /// Why the limits of an agent are missing.
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var names: [String: ChatName] = [:]
    @Published private(set) var readings: [String: QuotaReading] = [:]
    @Published private(set) var failure: String?
    @Published var offersFinished = false

    private var store: UsageStore?, reader: UsageReader?
    private let logQueue = DispatchQueue(label: "app.cstate.usage", qos: .utility), limitQueue = DispatchQueue(label: "app.cstate.usage.limits", qos: .utility, attributes: .concurrent)
    private var isStarted = false, isReading = false, isBuilding = false, buildsAgain = false
    private var lastRead = Date.distantPast, lastBusy = Date.distantPast, lastBuilt = Date.distantPast, startedAt = Date()
    private var tried: [String: Date] = [:]
    private var round = AgentRound()
    private var working: Set<String> = []
    private var threads: [CodexThreadMirror] = [], questions: Set<String>?, asked: [String: Asked] = [:], waiting = 0
    private var codexFolder: () -> URL? = { nil }
    private var marks: [String: Date] = (UserDefaults.standard.dictionary(forKey: UsageCenter.marksKey) as? [String: Date]) ?? [:]
    /// The page is on screen.
    var isSeen = false { didSet { if isSeen, !oldValue { step() } } }
    /// Read by the log queue while it works.
    private final class Pause { private let lock = NSLock(); private var on = false; var isOn: Bool { get { lock.withLock { on } } set { lock.withLock { on = newValue } } } }
    private let pause = Pause()
    /// Tokens of each chat, for the pages that list sessions.
    private final class Totals { private let lock = NSLock(); private var all: [String: UsageTokens] = [:]; var value: [String: UsageTokens] { get { lock.withLock { all } } set { lock.withLock { all = newValue } } } }
    nonisolated private static let totals = Totals()
    nonisolated static func tokens(of chat: String) -> UsageTokens? { totals.value[chat] }

    var isOn: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    // MARK: Start

    func start(codex: @escaping () -> URL?) {
        guard !isStarted else { return }
        isStarted = true; startedAt = Date(); codexFolder = codex
        #if !APP_STORE
        NightCenter.shared.start()
        #endif
        if let data = UserDefaults.standard.data(forKey: Self.limitsKey), let saved = try? JSONDecoder().decode([String: SavedReading].self, from: data) { readings = saved.mapValues(\.reading) }
        open()
    }
    private func open() {
        guard isOn, store == nil else { return }
        let pause = pause, codex = codexFolder
        logQueue.async { [weak self] in
            let result = Result { try UsageStore() }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let store):
                    self.store = store
                    self.reader = UsageReader(store: store, claude: { ClaudeCodeFolder.shared.root }, codex: codex, pause: { pause.isOn })
                    self.build(); self.step()
                case .failure(let error): self.failure = error.localizedDescription
                }
            }
        }
    }
    func setOn(_ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { open(); step() }
    }

    // MARK: Agents

    /// Comes after each look at the running agents, every 15 seconds.
    func agentsScanned(_ now: [String: Set<String>]) {
        working = Set(now.filter { !$0.value.isEmpty }.keys)
        if let finished = round.update(Date(), working: now) { tell(finished) }
        step()
    }

    private func tell(_ finished: AgentRound.Finished) {
        let families = UsageFamilies(snapshot.chats), chats = Set(finished.chats.map(families.root)), notices = AgentNotices.shared
        guard notices.isOn(.finished) else {
            // Offered once, after a round that was long enough to walk away from.
            if finished.duration >= 600, !UserDefaults.standard.bool(forKey: "agentNotice.offered") { offersFinished = true }
            return
        }
        notices.tell(AgentNotice(id: "agents-finished:" + AgentNotices.macName, kind: .finished, title: "All agents finished on \(AgentNotices.macName)",
                                 message: AgentRound.text(chats: chats.count, duration: finished.duration, waiting: waiting), date: Date()))
    }
    func answerOffer(_ on: Bool) {
        UserDefaults.standard.set(true, forKey: "agentNotice.offered")
        offersFinished = false
        if on { AgentNotices.shared.set(.finished, true) }
    }

    private struct Asked { let text: String?, completedAt: Date? }
    /// Only a question that the person can not know yet is news.
    private func isNews(_ thread: CodexThreadMirror) -> Bool {
        let date = thread.completedAt ?? thread.updatedAt
        // What waited before cState started is no news. The chats of one agent can come later than the others.
        guard date >= startedAt else { return false }
        // The person had the chat open after the question.
        if let seen = thread.seenAt, seen >= date { return false }
        guard let before = asked[thread.id], before.text == thread.question?.summary ?? thread.needsAction else { return true }
        // The same question gets another time when its agent closes. A later turn asks again.
        guard let old = before.completedAt, let new = thread.completedAt else { return false }
        return new > old
    }

    /// The chats of the board, after each refresh.
    func chatsChanged(_ list: [CodexThreadMirror]) {
        let now = Date()
        let first = InboxFirstStart.date
        let open = list.filter { !$0.isArchived && InboxRules.kind(of: $0, now: now) == .question && InboxRules.standing(of: $0, kind: .question, firstStart: first, now: now) == .now }
        waiting = InboxRules.items(threads: open.filter { !AgentChats.shared.isAnswered($0) }, files: [], marks: InboxMarks(defaults: .standard), project: { _ in "" }, firstStart: first, now: now).filter(\.needsYou).count
        let keys = Set(open.map { "\($0.id)|\(Int(($0.completedAt ?? $0.updatedAt).timeIntervalSince1970))" })
        if let questions {
            for thread in open where !questions.contains("\(thread.id)|\(Int((thread.completedAt ?? thread.updatedAt).timeIntervalSince1970))") && isNews(thread) {
                AgentNotices.shared.tell(AgentNotice(id: "waiting:" + thread.id, kind: .waiting, title: thread.title, message: InboxRules.note(of: thread, kind: .question), date: now, chat: thread.id))
            }
        }
        questions = (questions ?? []).union(keys)
        asked = Dictionary(open.map { ($0.id, Asked(text: $0.question?.summary ?? $0.needsAction, completedAt: $0.completedAt)) }) { $1 }
        guard list.map(\.id) != threads.map(\.id) || list.map(\.title) != threads.map(\.title) else { return }
        threads = list
        logQueue.async { [weak self] in
            let board = UsageNames.board(list)
            DispatchQueue.main.async { self?.names.merge(board) { $1 } }
        }
    }
    /// Looks for the titles of chats that the board does not have.
    func findNames(_ items: [UsageItem]) {
        let missing = items.filter { names[$0.id] == nil }.map { ($0.id, $0.agents, $0.project) }
        guard !missing.isEmpty else { return }
        logQueue.async { [weak self] in
            var found: [String: ChatName] = [:]
            for (id, agents, project) in missing {
                let title = agents.contains("claude-code") ? autoreleasepool { UsageNames.title(inLog: id, project: project) } : nil
                found[id] = ChatName(title: title ?? (agents.first.map { AgentNames.name($0) } ?? "Agent") + " chat")
            }
            DispatchQueue.main.async { self?.names.merge(found) { old, _ in old } }
        }
    }
    func thread(_ chat: String) -> String? { names[chat]?.thread }

    // MARK: Reading

    /// Starts what is due. It costs nothing when nothing is.
    private func step() {
        guard isStarted, isOn, let reader else { return }
        let now = Date(), busy = !working.isEmpty || isSeen
        if busy { lastBusy = now }
        let power = IOKitPowerTelemetryProvider().read()
        // The first reading goes through many gigabytes. It can wait for the charger.
        pause.isOn = power.source == .battery && (power.batteryPercent ?? 100) < 30
        let age = now.timeIntervalSince(lastRead)
        if !isReading, !pause.isOn, age >= (busy || lastBusy > lastRead ? 60 : 1_800) {
            isReading = true
            logQueue.async { [weak self] in
                let result = Result { try reader.run { part in DispatchQueue.main.async { self?.show(part) } } }
                let recent = reader.store.latest(since: Date().addingTimeInterval(-600))
                try? reader.store.clean()
                DispatchQueue.main.async { self?.didRead(result, recent) }
            }
        }
        for agent in Self.agents where limitsAreDue(agent, now) { readLimits(agent) }
        report(now)
        if isSeen, now.timeIntervalSince(lastBuilt) >= 300 { build() }
    }
    /// A short reading shows no progress.
    private func show(_ part: Double) {
        guard isReading, snapshot.started == nil || progress != nil || Date().timeIntervalSince(startedAt) < 600 else { return }
        if part >= 1 { progress = nil } else if progress != nil || part < 0.9, part - (progress ?? -1) >= 0.01 { progress = part }
    }
    private func didRead(_ result: Result<UsageReader.Report, Error>, _ recent: [(at: Date, chat: String, dollars: Double)]) {
        isReading = false; progress = nil
        switch result {
        case .success(let report):
            failure = nil
            // A pause for the battery goes on as soon as it can.
            lastRead = report.isComplete ? Date() : .distantPast
            if report.answers > 0 { build(); lookForRunaway(recent) }
        case .failure(let error): lastRead = Date(); failure = error.localizedDescription
        }
    }

    private func limitsAreDue(_ agent: String, _ now: Date) -> Bool {
        guard CStateAgentLauncher.canStart, !isReadingLimits.contains(agent), now.timeIntervalSince(startedAt) > 15 || isSeen else { return false }
        let age = now.timeIntervalSince(readings[agent]?.at ?? .distantPast), lastTry = now.timeIntervalSince(tried[agent] ?? .distantPast)
        // After a failure it waits longer. A person who looks at the page gets a new try sooner.
        if problems[agent] != nil, lastTry < (isSeen ? 300 : 1_800) { return false }
        guard lastTry >= 120 else { return false }
        if let resets = readings[agent]?.quotas.compactMap(\.resets).min(), resets < now, resets > readings[agent]?.at ?? .distantPast { return true }
        if isSeen { return age >= 300 }
        if working.contains(agent) { return age >= (agent == "codex" ? 900 : 1_200) }
        return age >= 6 * 3_600
    }
    func readLimits(_ agent: String) {
        guard !isReadingLimits.contains(agent) else { return }
        isReadingLimits.insert(agent); tried[agent] = Date()
        limitQueue.async { [weak self] in
            let result = Result { try QuotaReader.read(agent) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isReadingLimits.remove(agent)
                switch result {
                case .success(let reading):
                    self.problems[agent] = nil
                    self.readings[agent] = reading
                    self.keepReadings()
                    let store = self.store
                    self.logQueue.async {
                        for sample in reading.quotas { try? store?.save(sample) }
                        if let credits = reading.credits { try? store?.save(CreditSample(at: reading.at, agent: agent, balance: credits)) }
                        DispatchQueue.main.async { self.build() }
                    }
                // An agent that is not here has no limits, and that is no problem.
                case .failure(QuotaReader.Failure.missing): self.problems[agent] = nil
                case .failure(let error): self.problems[agent] = error.localizedDescription
                }
            }
        }
    }
    func readLimitsNow() { for agent in Self.agents { readLimits(agent) }; step() }

    /// The last answers, so the page is full at the next start.
    private struct SavedReading: Codable {
        struct Quota: Codable { let account, limit, scope, plan: String, minutes: Int, used: Double, resets: Date? }
        let at: Date, agent: String, plan: String, quotas: [Quota], credits: Double?, banked: [BankedReset], extra: ExtraUsage?
        init(_ r: QuotaReading) { at = r.at; agent = r.agent; plan = r.plan; credits = r.credits; banked = r.banked; extra = r.extra; quotas = r.quotas.map { Quota(account: $0.account, limit: $0.limit, scope: $0.scope, plan: $0.plan, minutes: $0.minutes, used: $0.used, resets: $0.resets) } }
        var reading: QuotaReading { QuotaReading(at: at, agent: agent, quotas: quotas.map { QuotaSample(at: at, agent: agent, account: $0.account, limit: $0.limit, scope: $0.scope, minutes: $0.minutes, used: $0.used, resets: $0.resets, plan: $0.plan) }, credits: credits, plan: plan, banked: banked, extra: extra) }
    }
    private func keepReadings() { if let data = try? JSONEncoder().encode(readings.mapValues(SavedReading.init)) { UserDefaults.standard.set(data, forKey: Self.limitsKey) } }

    // MARK: Choices of the person

    static func planKey(_ agent: String) -> String { "usage.plan." + agent }
    func setPlan(_ plan: AgentPlan?, agent: String) { UserDefaults.standard.set(plan?.id, forKey: Self.planKey(agent)); build() }
    static func endKey(_ agent: String) -> String { "usage.creditsEnd." + agent }
    func setCreditsEnd(_ date: Date?, agent: String) {
        // The whole day still counts.
        let end = date.map { Calendar.current.startOfDay(for: $0).addingTimeInterval(86_400 - 60) }
        UserDefaults.standard.set(end, forKey: Self.endKey(agent)); build()
    }
    func save(_ work: PlannedWork) { try? store?.save(work); build() }
    func remove(_ work: PlannedWork) { try? store?.remove(work); build() }
    func deleteHistory() {
        guard let store else { return }
        logQueue.async { [weak self] in
            let result = Result { try store.deleteHistory() }
            DispatchQueue.main.async {
                if case .failure(let error) = result { self?.failure = error.localizedDescription }
                self?.readings = [:]; self?.keepReadings(); self?.build()
            }
        }
    }

    // MARK: Work out

    private func build() {
        guard let store else { return }
        guard !isBuilding else { buildsAgain = true; return }
        isBuilding = true; lastBuilt = Date()
        let readings = readings, defaults = UserDefaults.standard
        let plans = Dictionary(uniqueKeysWithValues: Self.agents.compactMap { agent -> (String, AgentPlan)? in
            (defaults.string(forKey: Self.planKey(agent)).flatMap { AgentPlan.find(agent, $0) } ?? readings[agent].flatMap { AgentPlan.find(agent, $0.plan) }).map { (agent, $0) }
        })
        let ends = Dictionary(uniqueKeysWithValues: Self.agents.compactMap { agent in (defaults.object(forKey: Self.endKey(agent)) as? Date).map { (agent, $0) } })
        logQueue.async { [weak self] in
            let result = Result { try UsageBuilder.build(store, readings: readings, plans: plans, creditEnds: ends) }
            let totals = Result { try store.totals(agent: "codex").merging(store.totals(agent: "claude-code")) { $1 } }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBuilding = false
                if let totals = try? totals.get() { Self.totals.value = totals }
                switch result {
                case .success(let new):
                    if new != self.snapshot { self.snapshot = new }
                    self.findNames(Array(new.week.chats.prefix(12)))
                    self.alert(); self.startPlanned()
                case .failure(let error): self.failure = error.localizedDescription
                }
                if self.buildsAgain { self.buildsAgain = false; self.build() }
            }
        }
    }

    /// The table for one period and project.
    func report(since: [String: Date], project: String?, done: @escaping (UsageReport) -> Void) {
        guard let store else { return }
        let chats = snapshot.chats
        logQueue.async {
            var rows: [UsageRow] = [], skills: [SkillUse] = []
            for (agent, from) in since {
                rows += ((try? store.usage(from: from)) ?? []).filter { $0.agent == agent }
                skills += ((try? store.skillUses(from: from)) ?? []).filter { $0.agent == agent }
            }
            let report = UsageReport.make(rows, chats: chats, skills: skills, project: project)
            DispatchQueue.main.async { done(report) }
        }
    }
    func csv(done: @escaping (String) -> Void) {
        guard let store else { return }
        let chats = snapshot.chats
        logQueue.async {
            let calendar = Calendar.current, now = Date(), format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM"
            var months: [(name: String, rows: [UsageRow])] = []
            for back in 0..<13 {
                guard let day = calendar.date(byAdding: .month, value: -back, to: now), let month = calendar.dateInterval(of: .month, for: day) else { continue }
                let rows = (try? store.usage(from: month.start, to: month.end)) ?? []
                if !rows.isEmpty { months.append((format.string(from: month.start), rows)) }
            }
            let text = UsageExport.csv(months, chats: chats)
            DispatchQueue.main.async { done(text) }
        }
    }

    /// What the iPhone gets. Nil while nothing is counted.
    func companion(sharesProjects: Bool) -> CompanionUsageSummary? {
        guard isOn, snapshot.started != nil || !snapshot.limits.isEmpty else { return nil }
        let s = snapshot
        return CompanionUsageSummary(
            limits: s.limits.map(\.shared),
            credits: s.credits.map { .init(agent: $0.agent, agentName: AgentNames.name($0.agent), balance: $0.balance.rounded(), pace: $0.pace.rounded(), runsOutAt: $0.runsOut, expiresAt: $0.expires, perDay: $0.perDay?.rounded(.up)) },
            events: s.events.map { .init(id: $0.id, title: $0.title, date: $0.date) },
            projects: sharesProjects ? s.week.projects.filter { $0.id != "?" }.prefix(5).map { .init(name: ($0.id as NSString).lastPathComponent, dollars: $0.dollars) } : nil,
            todayDollars: s.today, weekDollars: s.week.total.dollars, updatedAt: readings.values.map(\.at).max() ?? lastBuilt)
    }

    // MARK: Messages

    /// True the first time. A mark goes away after two months.
    private func mark(_ key: String) -> Bool {
        guard marks[key] == nil else { return false }
        marks = marks.filter { Date().timeIntervalSince($0.value) < 60 * 86_400 }
        marks[key] = Date()
        UserDefaults.standard.set(marks, forKey: Self.marksKey)
        return true
    }
    private func alert() {
        let now = Date(), notices = AgentNotices.shared
        // A limit that was close before the person turned the switch on is no news.
        let isKnown = marks["on:limitClose"] != nil, isOn = notices.isOn(.limitClose)
        if isOn != isKnown { marks["on:limitClose"] = isOn ? .distantFuture : nil; UserDefaults.standard.set(marks, forKey: Self.marksKey) }
        for alert in UsageAlerts.check(snapshot, now: now) where notices.isOn(alert.notice.kind) && mark(alert.mark) {
            if alert.notice.kind != .limitClose || isKnown { notices.tell(alert.notice) }
        }
        // A limit that was nearly used has a new window. This looks at the last window that was close.
        for limit in snapshot.limits where limit.scope.isEmpty {
            let key = "close:" + limit.id
            if limit.used >= 80, let resets = limit.resets { if marks[key] != resets { marks[key] = resets; UserDefaults.standard.set(marks, forKey: Self.marksKey) } }
            else if limit.used < 50, marks[key] != nil {
                marks[key] = nil; UserDefaults.standard.set(marks, forKey: Self.marksKey)
                notices.tell(AgentNotice(id: "new:" + limit.id, kind: .limitNew, title: "\(AgentNames.name(limit.agent)) is new again", message: "\(limit.title): \(Int(limit.left.rounded()))% left." + (limit.resets.flatMap { $0 > now ? " The next reset is \(UsageText.day($0, now: now))." : nil } ?? ""), date: now))
            }
        }
    }

    /// A chat that used five times a normal hour in the last 10 minutes.
    private func lookForRunaway(_ recent: [(at: Date, chat: String, dollars: Double)]) {
        guard AgentNotices.shared.isOn(.runaway), let store else { return }
        let families = UsageFamilies(snapshot.chats), sums = Dictionary(grouping: recent) { families.root($0.chat) }.mapValues { $0.reduce(0) { $0 + $1.dollars } }.filter { $0.value >= 5 }
        guard !sums.isEmpty else { return }
        logQueue.async { [weak self] in
            guard let hours = try? store.chatHours(from: Date().addingTimeInterval(-14 * 86_400)) else { return }
            let found = UsageAlerts.runaway(sums, hours: hours, families: families, now: Date())
            DispatchQueue.main.async {
                guard let self else { return }
                for (chat, dollars, times) in found where self.mark("runaway:\(chat):\(Int(Date().timeIntervalSince1970 / 21_600))") {
                    AgentNotices.shared.tell(AgentNotice(id: "runaway:" + chat, kind: .runaway, title: "A chat uses far more than usual",
                                                         message: "It used \(UsageText.dollars(dollars)) at API prices in 10 minutes. That is \(times) times a normal hour.", date: Date(), chat: chat))
                }
            }
        }
    }

    /// Once a week, on Monday from 9:00, or when the Mac wakes later in the week.
    private func report(_ now: Date) {
        guard AgentNotices.shared.isOn(.report), let store, snapshot.started != nil else { return }
        var calendar = Calendar(identifier: .iso8601); calendar.timeZone = .current
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now), now >= week.start.addingTimeInterval(9 * 3_600), let last = calendar.date(byAdding: .weekOfYear, value: -1, to: week.start) else { return }
        let id = "report:\(calendar.component(.yearForWeekOfYear, from: last))-\(calendar.component(.weekOfYear, from: last))"
        guard mark(id) else { return }
        let chats = snapshot.chats, advice = snapshot.advice.first?.title
        logQueue.async {
            guard let rows = try? store.usage(from: last, to: week.start), !rows.isEmpty, let quotas = try? store.quotas(from: last.addingTimeInterval(-31 * 86_400)) else { return }
            let report = UsageReport.make(rows, chats: chats, skills: []), text = UsageAlerts.report(report, quotas: quotas, from: last, to: week.start, advice: advice)
            DispatchQueue.main.async { AgentNotices.shared.tell(AgentNotice(id: id, kind: .report, title: "Last week with your agents", message: text, date: Date())) }
        }
    }

    // MARK: Planned work

    /// Where each planned task fits, with what it needs.
    var places: [String: WorkPlace] {
        UsagePlanner.sort(snapshot.planned, limits: snapshot.limits, credits: snapshot.credits, worth: snapshot.worth) { [snapshot] work, agent in WorkSizes.make(snapshot.month.chats, agent: agent, project: work.project) }
    }
    func start(_ work: PlannedWork, with agent: String? = nil) async -> String? {
        let agent = agent ?? work.agent, id = agent == "claude-code" ? "claude" : agent
        guard let found = await CStateAgentLauncher.installed().first(where: { $0.id == id }) else { return "\(AgentNames.name(agent)) is not on this Mac." }
        do { try CStateAgentLauncher.start(found, prompt: work.text, directory: work.project.isEmpty ? nil : URL(fileURLWithPath: work.project, isDirectory: true)) } catch { return error.localizedDescription }
        var done = work; done.started = Date(); save(done)
        return nil
    }
    /// Starts the tasks that wait for a new window, one after the other, only when the person asked for it.
    private func startPlanned() {
        guard CStateAgentLauncher.canStart else { return }
        for work in snapshot.planned where work.startsAlone && work.started == nil {
            guard let limit = snapshot.limits.filter({ $0.agent == work.agent && $0.scope.isEmpty }).max(by: { $0.used < $1.used }), limit.used < 50, limit.start > work.added, limit.outlook != .fresh, mark("start:" + work.id) else { continue }
            Task {
                let problem = await start(work)
                AgentNotices.shared.tell(AgentNotice(id: "started:" + work.id, kind: .limitNew, title: problem == nil ? "Planned work started" : "Planned work did not start", message: problem ?? String(work.text.prefix(120)), date: Date()), always: true)
            }
            return
        }
    }

    #if DEBUG
    func preview(_ new: UsageSnapshot) { snapshot = new }
    #endif
}
