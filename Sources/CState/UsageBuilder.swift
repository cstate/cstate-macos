import Foundation

/// Puts the snapshot together from the database. It runs away from the main thread.
enum UsageBuilder {
    static func build(_ store: UsageStore, readings: [String: QuotaReading], plans: [String: AgentPlan], creditEnds: [String: Date], now: Date = Date()) throws -> UsageSnapshot {
        var s = UsageSnapshot()
        let day = 86_400.0, month = now.addingTimeInterval(-30 * day), calendar = Calendar.current
        s.chats = try store.chats(); s.plans = plans; s.started = try store.start(); s.planned = try store.planned()
        s.unreadable = try store.unreadShare().filter { $0.value > 0.05 }.keys.sorted()

        let monthRows = try store.usage(from: month), weekRows = try store.usage(from: now.addingTimeInterval(-7 * day)), uses = try store.skillUses(from: month)
        s.month = UsageReport.make(monthRows, chats: s.chats, skills: uses)
        s.week = UsageReport.make(weekRows, chats: s.chats, skills: uses.filter { $0.at >= now.addingTimeInterval(-7 * day) })
        let hours = try store.hours(from: now.addingTimeInterval(-63 * day)), today = calendar.startOfDay(for: now)
        let priced = hours.map { (hour: $0.hour, agent: $0.agent, model: $0.model, dollars: ModelPrices.price($0.model, tier: $0.tier)?.dollars($0.tokens) ?? 0) }
        var days = [Double](repeating: 0, count: 30)
        for hour in priced where hour.hour >= today.addingTimeInterval(-31 * day) {
            let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: hour.hour), to: today).day ?? 99
            if (0..<30).contains(back) { days[29 - back] += hour.dollars }
        }
        s.days = days; s.today = days[29]

        // MARK: Limits
        let samples = Dictionary(grouping: try store.quotas(from: now.addingTimeInterval(-63 * day)), by: \.agent), credits = try store.credits(from: now.addingTimeInterval(-9 * day))
        for agent in UsageCenter.agents {
            let own = priced.filter { $0.agent == agent }, reading = readings[agent], all = samples[agent] ?? []
            let rhythm = UsageRhythm(agent: agent, work: Dictionary(own.map { ($0.hour, $0.dollars) }, uniquingKeysWith: +), now: now)
            let isFromLog = (all.last?.at ?? .distantPast) > (reading?.at ?? .distantPast)
            // A change of plan or account leaves old limits behind. Only the ones of the newest reading count.
            let live: [QuotaSample] = isFromLog || reading?.quotas.isEmpty != false ? newest(all) : reading?.quotas ?? []
            for sample in live {
                var series = all.filter { $0.limit == sample.limit && $0.account == sample.account && $0.plan == sample.plan }
                if series.last?.used != sample.used || (series.last?.at ?? .distantPast) < sample.at.addingTimeInterval(-6 * 3_600) { series.append(sample) }
                let windows = QuotaWindow.cut(series.isEmpty ? [sample] : series)
                guard let window = windows.last else { continue }
                let state = QuotaState.make(window, rhythm: rhythm, readAt: sample.at, now: now)
                s.limits.append(state)
                let scope = sample.scope.lowercased(), models = own.filter { scope.isEmpty || $0.model.contains(scope) }
                /// What the vendor counted between two times.
                func cost(_ from: Date, _ to: Date) -> Double {
                    let from = Date(timeIntervalSince1970: (from.timeIntervalSince1970 / 3_600).rounded(.down) * 3_600)
                    return models.reduce(0) { $1.hour >= from && $1.hour < to ? $0 + $1.dollars * UsagePeriod.weight(agent, at: $1.hour) : $0 }
                }
                let current = QuotaWorth.make(window, cost: cost), before = windows.dropLast().suffix(4).compactMap { QuotaWorth.make($0, cost: cost).perPercent }.sorted()
                let perPercent = (current.perPercent ?? (before.isEmpty ? nil : before[before.count / 2])).map { $0 / UsagePeriod.weight(agent, at: now) }
                s.worth[state.id] = QuotaWorth(perPercent: perPercent, elsewhere: current.elsewhere)

                if sample.limit == "weekly_all", let plan = plans[agent] {
                    s.check = check(plan, windows: windows, start: window.start, firstHour: s.started, now: now) { from, to in
                        // A normal week has no half weight, so this asks for the plain cost.
                        perPercent.map { value in models.reduce(0) { $1.hour >= from && $1.hour < to ? $0 + $1.dollars : $0 } / (value * UsagePeriod.weight(agent, at: now)) }
                    }
                }
            }
            if let balance = isFromLog ? credits.last(where: { $0.agent == agent })?.balance ?? reading?.credits : reading?.credits, balance >= 1 {
                s.credits.append(CreditState.make(agent: agent, samples: credits.filter { $0.agent == agent }, balance: balance, expires: creditEnds[agent], now: now))
            }
            if let reading { s.banked[agent] = reading.banked.filter { ($0.expires ?? .distantFuture) > now }; s.extra[agent] = reading.extra }
        }
        s.events = events(s, now: now)
        let installed = UsageNames.installedSkills(), used = Set(s.month.skills.filter { $0.uses > 0 }.flatMap { [$0.id, String($0.id.split(separator: ":").last ?? "")] })
        // Without a month of history, a skill can only look unused.
        let isLongEnough = s.started.map { now.timeIntervalSince($0) >= 25 * day } ?? false
        s.unusedSkills = isLongEnough ? installed.subtracting(used).sorted() : []; s.installedSkills = installed.count
        s.advice = UsageAdvice.make(limits: s.limits, credits: s.credits, week: s.week, unused: s.unusedSkills.count, installed: s.installedSkills, small: SmallChats.make(weekRows, chats: s.chats), now: now)
        return s
    }

    /// The last reading of each limit that the newest reading also had.
    private static func newest(_ all: [QuotaSample]) -> [QuotaSample] {
        guard let last = all.last else { return [] }
        let same = all.filter { $0.account == last.account && $0.plan == last.plan }
        return Dictionary(grouping: same, by: \.limit).values.compactMap(\.last).filter { $0.resets.map { $0 > last.at.addingTimeInterval(-86_400) } ?? true }.sorted { $0.minutes < $1.minutes }
    }

    /// The last eight full weeks. A week that cState did not watch is worked out from its cost.
    private static func check(_ plan: AgentPlan, windows: [QuotaWindow], start: Date, firstHour: Date?, now: Date, percent: (Date, Date) -> Double?) -> PlanCheck? {
        var peaks: [Double] = [], estimated = 0
        let closed = windows.filter { $0.end == .reset && $0.samples.count > 1 }
        for back in 1...8 {
            let to = start.addingTimeInterval(Double(1 - back) * 7 * 86_400), from = to.addingTimeInterval(-7 * 86_400)
            if let window = closed.first(where: { abs(($0.endedAt ?? .distantPast).timeIntervalSince(to)) < 86_400 }) { peaks.append(window.peak); continue }
            guard let firstHour, firstHour <= from, let value = percent(from, to), value > 0 else { continue }
            peaks.append(value); estimated += 1
        }
        return PlanCheck.make(current: plan, peaks: peaks, estimated: estimated)
    }

    private static func events(_ s: UsageSnapshot, now: Date) -> [UsageEvent] {
        let end = now.addingTimeInterval(14 * 86_400)
        var events: [UsageEvent] = []
        for limit in s.limits {
            guard let resets = limit.resets, resets > now, resets < end else { continue }
            // A limit for one model resets with the others.
            if events.contains(where: { $0.kind == .reset && $0.agent == limit.agent && abs($0.date.timeIntervalSince(resets)) < 600 }) { continue }
            events.append(.init(id: "reset \(limit.id) \(Int(resets.timeIntervalSince1970))", kind: .reset, agent: limit.agent, title: "\(AgentNames.name(limit.agent)): \(limit.minutes == 10_080 ? "a new week" : "new " + limit.length.lowercased())", date: resets))
        }
        for (agent, list) in s.banked { for item in list { if let date = item.expires, date < end { events.append(.init(id: "banked \(item.id)", kind: .banked, agent: agent, title: "\(AgentNames.name(agent)): an extra reset expires", date: date)) } } }
        for credit in s.credits {
            if let date = credit.expires, date < end { events.append(.init(id: "expire \(credit.agent)", kind: .credits, agent: credit.agent, title: "\(AgentNames.name(credit.agent)): credits expire", date: date)) }
            if let date = credit.runsOut, date < min(end, credit.expires ?? end) { events.append(.init(id: "out \(credit.agent)", kind: .credits, agent: credit.agent, title: "\(AgentNames.name(credit.agent)): credits run out, about", date: date)) }
        }
        for period in UsagePeriod.all where period.end > now && period.end < end && s.limits.contains(where: { $0.agent == period.agent }) {
            events.append(.init(id: "period \(period.agent) \(Int(period.end.timeIntervalSince1970))", kind: .period, agent: period.agent, title: "\(AgentNames.name(period.agent)) counts in full again", date: period.end))
        }
        return events.sorted { $0.date < $1.date }
    }
}

/// When a number is worth a message.
enum UsageAlerts {
    struct Alert: Equatable { let mark: String, notice: AgentNotice }

    static func check(_ s: UsageSnapshot, now: Date) -> [Alert] {
        var alerts: [Alert] = []
        for limit in s.limits {
            guard let resets = limit.resets, resets > now else { continue }
            let name = AgentNames.name(limit.agent), window = "\(limit.id):\(Int(resets.timeIntervalSince1970 / 3_600))"
            if let step = [95.0, 80].first(where: { limit.used >= $0 }) {
                let what = limit.scope.isEmpty ? limit.length.lowercased() : "\(limit.length.lowercased()) for \(limit.scope)"
                alerts.append(Alert(mark: "limit:\(window):\(Int(step))", notice: AgentNotice(id: "limit:" + limit.id, kind: .limitClose, title: "\(name): \(Int(limit.used.rounded()))% of \(what) is used", message: "\(UsageText.outlook(limit, now: now)). New again \(UsageText.day(resets, now: now))." + (s.isOnCredits(limit.agent) ? " \(name) uses your credits now." : ""), date: now)))
            }
            let hours = resets.timeIntervalSince(now) / 3_600
            if limit.scope.isEmpty, limit.minutes >= 1_440, limit.used > 0, limit.left > 30, hours <= 24, hours >= 2 {
                alerts.append(Alert(mark: "left:\(window)", notice: AgentNotice(id: "left:" + limit.id, kind: .leftover, title: "\(Int(limit.left.rounded()))% of \(name) is left", message: "It is new again \(UsageText.day(resets, now: now))." + (s.planned.contains { $0.started == nil } ? " You have planned work that can use it." : ""), date: now)))
            }
        }
        for credit in s.credits {
            guard let end = credit.end, end.timeIntervalSince(now) <= 7 * 86_400, credit.balance >= 1 else { continue }
            let expires = credit.expires == end, day = UsageText.day(end, now: now)
            alerts.append(Alert(mark: "credits:\(credit.agent):\(expires ? "e" : "r"):\(Int(end.timeIntervalSince1970 / (expires ? 86_400 : 604_800)))", notice: AgentNotice(id: "credits:" + credit.agent, kind: .credits, title: expires ? "\(AgentNames.name(credit.agent)) credits expire \(day)" : "\(AgentNames.name(credit.agent)) credits run out about \(day)", message: "\(UsageText.number(Int(credit.balance))) are left, and you use about \(UsageText.number(Int(credit.pace))) a day.", date: now)))
        }
        return alerts
    }

    /// The chats that used at least five times what they, or a usual chat, use in an hour.
    /// Agents work in bursts: one answer can cost all of a normal hour. So a sixth of an hour is not a normal 10 minutes.
    static func runaway(_ sums: [String: Double], hours: [String: [Int: Double]], families: UsageFamilies, now: Date) -> [(chat: String, dollars: Double, times: Int)] {
        let current = UsageStore.hour(now)
        var chats: [String: [Int: Double]] = [:]
        for (chat, list) in hours { for (hour, cost) in list where hour < current { chats[families.root(chat), default: [:]][hour, default: 0] += cost } }
        func middle(_ values: [Double]) -> Double? { let sorted = values.filter { $0 > 0 }.sorted(); return sorted.count >= 3 ? sorted[sorted.count / 2] : nil }
        let usual = middle(chats.values.flatMap(\.values))
        return sums.compactMap { chat, dollars in
            guard let normal = middle(chats[chat].map { Array($0.values) } ?? []) ?? usual else { return nil }
            let times = dollars / normal
            return times >= 5 ? (chat, dollars, Int(times)) : nil
        }
    }

    static func report(_ report: UsageReport, quotas: [QuotaSample], from: Date, to: Date, advice: String?) -> String {
        var parts = ["\(report.chats.count) chats, \(UsageText.dollars(report.total.dollars)) at API prices."]
        for agent in UsageCenter.agents {
            let weekly = Dictionary(grouping: quotas.filter { $0.agent == agent && $0.scope.isEmpty && $0.minutes >= 1_440 }, by: { $0.limit + $0.account }).values
            if let peak = weekly.flatMap({ $0.filter { $0.at >= from && $0.at < to } }).map(\.used).max() { parts.append("\(AgentNames.name(agent)) went up to \(Int(peak.rounded()))%.") }
        }
        if let top = report.projects.first(where: { $0.id != "?" }) { parts.append("Most went to \((top.id as NSString).lastPathComponent).") }
        if let advice { parts.append(advice + ".") }
        return parts.joined(separator: " ")
    }
}
