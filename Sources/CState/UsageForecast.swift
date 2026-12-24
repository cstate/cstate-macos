import Foundation

// What the limits mean: how fast they go, when they end, and what a chat took from them.
// Plain functions, so a script can check them.

/// How the person works in a week: the share of the work in each hour, from Sunday 0:00.
struct UsageRhythm: Equatable {
    /// 168 numbers. Nil: too little history, so every hour counts the same.
    let hours: [Double]?
    let agent: String
    var calendar = Calendar.current

    /// `work` has the cost of each hour of the last four weeks.
    init(agent: String, work: [Date: Double], now: Date, calendar: Calendar = .current) {
        self.agent = agent; self.calendar = calendar
        let start = now.addingTimeInterval(-28 * 86_400)
        // A week in which the vendor counted less is not a normal week.
        let normal = work.filter { $0.key >= start && UsagePeriod.weight(agent, at: $0.key) == 1 && $0.value > 0 }
        guard Set(normal.keys.map { calendar.startOfDay(for: $0) }).count >= 7 else { hours = nil; return }
        var sum = [Double](repeating: 0, count: 168)
        for (hour, cost) in normal { sum[Self.slot(hour, calendar)] += cost }
        // The hours beside it count too, because nobody works by the clock.
        let smooth = (0..<168).map { i in sum[i] * 0.5 + (sum[(i + 1) % 168] + sum[(i + 167) % 168]) * 0.25 }
        let mean = smooth.reduce(0, +) / 168
        // Every hour keeps a small part, so work at an unusual time is possible.
        hours = smooth.map { $0 * 0.8 + mean * 0.2 }
    }

    static func slot(_ date: Date, _ calendar: Calendar) -> Int { (calendar.component(.weekday, from: date) - 1) * 24 + calendar.component(.hour, from: date) }

    /// How much work falls between two times. The unit has no meaning, only the relation of two results.
    /// `counted` also takes the periods in which the vendor counts less.
    func work(_ from: Date, _ to: Date, counted: Bool = true) -> Double {
        var total = 0.0
        walk(from, to, counted: counted) { _, part, _ in total += part; return true }
        return total
    }
    /// The time at which this much work is done.
    func time(from: Date, work: Double, until end: Date) -> Date? {
        var left = work, found: Date?
        walk(from, end, counted: true) { start, part, length in
            guard part >= left else { left -= part; return true }
            found = start.addingTimeInterval(part > 0 ? length * left / part : 0)
            return false
        }
        return found
    }
    private func walk(_ from: Date, _ to: Date, counted: Bool, _ body: (Date, Double, TimeInterval) -> Bool) {
        var at = from
        while at < to {
            let next = min(to, Date(timeIntervalSince1970: (at.timeIntervalSince1970 / 3_600).rounded(.down) * 3_600 + 3_600))
            let length = next.timeIntervalSince(at), weight = hours?[Self.slot(at, calendar)] ?? 1
            if !body(at, weight * length / 3_600 * (counted ? UsagePeriod.weight(agent, at: at) : 1), length) { return }
            at = next
        }
    }
}

/// One window of one limit, from its start to its reset.
struct QuotaWindow: Equatable {
    enum End: String { case open, reset, early }
    var samples: [QuotaSample]
    var end = End.open
    var endedAt: Date?
    var last: QuotaSample { samples[samples.count - 1] }
    var peak: Double { samples.map(\.used).max() ?? 0 }
    /// Percent falls inside a window are corrections of the vendor. They are small.
    var start: Date {
        if let resets = last.resets, last.minutes > 0 { return resets.addingTimeInterval(-Double(last.minutes) * 60) }
        return samples[0].at
    }

    /// Cuts the readings of one limit into windows. A window ends when its time comes, or when the vendor starts a new one early.
    static func cut(_ samples: [QuotaSample]) -> [QuotaWindow] {
        var windows: [QuotaWindow] = []
        for sample in samples {
            guard var window = windows.last else { windows.append(QuotaWindow(samples: [sample])); continue }
            let before = window.last
            if let resets = before.resets, sample.at >= resets {
                window.end = .reset; window.endedAt = resets
            } else if sample.used <= before.used - 5 || sample.used < before.used - 1 && abs((sample.resets ?? .distantPast).timeIntervalSince(before.resets ?? .distantPast)) > max(1_800, Double(sample.minutes) * 3) {
                window.end = .early; window.endedAt = sample.at
            } else {
                window.samples.append(sample)
                windows[windows.count - 1] = window
                continue
            }
            windows[windows.count - 1] = window
            windows.append(QuotaWindow(samples: [sample]))
        }
        return windows
    }
}

/// A limit as the page shows it.
struct QuotaState: Equatable, Identifiable {
    enum Outlook: Equatable {
        /// Too little is used to say something.
        case quiet
        case full
        /// The limit comes before the reset, between these two times.
        case reaches(Date, Date)
        /// Only when the last day goes on.
        case may(Date)
        /// This much stays unused, from and to.
        case left(Double, Double)
        /// The reset has passed, and no newer number is here.
        case fresh
    }
    let agent: String, limit: String, scope: String
    let minutes: Int
    var used: Double
    let resets: Date?, start: Date
    let plan: String
    /// When the number was read.
    let at: Date
    /// Where the bar would be at the normal rhythm, in percent.
    var pace: Double?
    var outlook: Outlook
    var id: String { agent + "|" + limit }
    var left: Double { max(0, 100 - used) }

    /// "This week", "5 hours", "30 days".
    var length: String { Self.length(minutes, limit: limit) }
    var title: String { scope.isEmpty ? length : length + ", " + scope }
    static func length(_ minutes: Int, limit: String = "") -> String {
        switch minutes {
        case 10_080: "This week"
        case 1_440: "Today"
        case 0: limit.isEmpty ? "Limit" : limit.replacingOccurrences(of: "_", with: " ").capitalized
        case let m where m % 1_440 == 0: "\(m / 1_440) days"
        case let m where m % 60 == 0: "\(m / 60) hours"
        default: "\(minutes) minutes"
        }
    }

    /// The end of the window is the normal pace of the person, and the last day and the last week say how fast it goes now.
    static func make(_ window: QuotaWindow, rhythm: UsageRhythm, readAt: Date, now: Date) -> QuotaState {
        let last = window.last
        var state = QuotaState(agent: last.agent, limit: last.limit, scope: last.scope, minutes: last.minutes, used: last.used, resets: last.resets, start: window.start, plan: last.plan, at: max(readAt, last.at), pace: nil, outlook: .quiet)
        guard let resets = last.resets else { state.outlook = last.used >= 100 ? .full : .quiet; return state }
        if now >= resets { state.used = 0; state.outlook = .fresh; return state }
        let whole = rhythm.work(state.start, resets)
        if last.minutes > 0, whole > 0 { state.pace = min(100, rhythm.work(state.start, now) / whole * 100) }
        if last.used >= 100 { state.outlook = .full; return state }
        let elapsed = now.timeIntervalSince(state.start), quiet = min(6 * 3_600, Double(last.minutes) * 60 * 0.1)
        guard last.minutes > 0, last.used >= 3, elapsed >= quiet else { return state }

        func used(at date: Date) -> Double { date <= state.start ? 0 : window.samples.last { $0.at <= date }?.used ?? 0 }
        func rate(_ from: Date) -> Double? {
            let from = max(from, state.start), done = rhythm.work(from, now)
            return done > 0 ? max(0, last.used - used(at: from)) / done : nil
        }
        // Before the first reading nobody knows how the percent grew, so the day counts only when a reading is older than it.
        let day = window.samples[0].at <= now.addingTimeInterval(-86_400) || state.start > now.addingTimeInterval(-86_400) ? rate(now.addingTimeInterval(-86_400)) : nil
        let rates = [day, rate(now.addingTimeInterval(-7 * 86_400))].compactMap { $0 }
        guard let slow = rates.min(), let quick = rates.max() else { return state }
        let ahead = rhythm.work(now, resets)
        func reach(_ rate: Double) -> Date? { rate > 0 && last.used + rate * ahead >= 100 ? rhythm.time(from: now, work: (100 - last.used) / rate, until: resets) : nil }
        switch (reach(quick), reach(slow)) {
        case (let soon?, let late?): state.outlook = .reaches(soon, late)
        case (let soon?, nil): state.outlook = .may(soon)
        default: state.outlook = .left(max(0, 100 - last.used - quick * ahead), max(0, 100 - last.used - slow * ahead))
        }
        return state
    }
}

/// Credits that go down as an agent works.
struct CreditState: Equatable {
    let agent: String
    let balance: Double
    /// For a day, over the last week.
    let pace: Double
    /// When they are gone at this pace.
    let runsOut: Date?
    /// The date that the person wrote down. Codex does not tell it.
    var expires: Date?
    /// To use all of them before that date.
    var perDay: Double?
    var end: Date? { [runsOut, expires].compactMap { $0 }.min() }

    static func make(agent: String, samples: [CreditSample], balance: Double, expires: Date?, now: Date) -> CreditState {
        let from = now.addingTimeInterval(-7 * 86_400)
        // A rise is a purchase. Only what went down counts.
        var spent = 0.0, before: CreditSample?
        for sample in samples {
            if let before, sample.at >= from { spent += max(0, before.balance - sample.balance) }
            before = sample
        }
        if let before { spent += max(0, before.balance - balance) }
        let since = max(from, samples.first?.at ?? now), days = max(1, now.timeIntervalSince(since) / 86_400), pace = spent / days
        let expires = expires.flatMap { $0 > now ? $0 : nil }
        return CreditState(agent: agent, balance: balance, pace: pace, runsOut: pace > 0 && balance > 0 ? now.addingTimeInterval(balance / pace * 86_400) : nil, expires: expires,
                           perDay: expires.map { balance / max(1, $0.timeIntervalSince(now) / 86_400) })
    }
}

/// What one percent of a limit was worth in the work on this Mac.
struct QuotaWorth: Equatable {
    /// Dollars at API prices for one percent. Nil: too little is known.
    let perPercent: Double?
    /// Percent that went while nothing ran on this Mac.
    let elsewhere: Double

    /// `cost` gives the cost on this Mac between two times, for the models of the limit.
    static func make(_ window: QuotaWindow, cost: (Date, Date) -> Double) -> QuotaWorth {
        var elsewhere = 0.0
        // An answer that is not in the log yet explains a small step, so a pause of less than an hour says nothing.
        for (before, after) in zip(window.samples, window.samples.dropFirst()) where after.used > before.used && after.at.timeIntervalSince(before.at) >= 3_600 {
            if cost(before.at.addingTimeInterval(-3_600), after.at.addingTimeInterval(60)) == 0 { elsewhere += after.used - before.used }
        }
        let local = window.last.used - elsewhere, dollars = cost(window.start, window.last.at.addingTimeInterval(60))
        return QuotaWorth(perPercent: local >= 3 && dollars > 0 ? dollars / local : nil, elsewhere: elsewhere)
    }
}

/// Something that happens to a limit in the next two weeks.
struct UsageEvent: Equatable, Identifiable {
    enum Kind: String { case reset, banked, credits, period }
    let id: String, kind: Kind, agent: String, title: String, date: Date
}
