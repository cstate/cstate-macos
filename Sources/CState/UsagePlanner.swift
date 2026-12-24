import Foundation

// Sorts planned work into now, after the reset, and another agent.

/// What work of each size costs, from the person's own chats.
struct WorkSizes: Equatable {
    struct Range: Equatable { let low: Double, high: Double }
    /// Dollars at API prices, and credits for Codex.
    let dollars: [PlannedWork.Size: Range], credits: [PlannedWork.Size: Range]
    let chats: Int

    /// The chats of the project count when there are at least eight. Else all chats of the agent do.
    static func make(_ chats: [UsageItem], agent: String, project: String) -> WorkSizes? {
        // One question is not a piece of work.
        let own = chats.filter { $0.agents.contains(agent) && $0.tokens.requests >= 5 }, near = own.filter { !project.isEmpty && $0.project == project }
        let list = near.count >= 8 ? near : own
        guard list.count >= 5 else { return nil }
        func sizes(_ values: [Double]) -> [PlannedWork.Size: Range] {
            let sorted = values.sorted()
            func at(_ share: Double) -> Double { sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * share).rounded()))] }
            return [.small: Range(low: at(0.1), high: at(0.35)), .medium: Range(low: at(0.35), high: at(0.7)), .large: Range(low: at(0.7), high: at(0.95))]
        }
        return WorkSizes(dollars: sizes(list.map(\.dollars)), credits: sizes(list.map(\.credits)), chats: list.count)
    }
}

struct WorkPlace: Equatable {
    enum Place: Equatable { case now, after(Date), other(String), unknown }
    let place: Place
    /// "About 3 to 6% of this week".
    let note: String
}

enum UsagePlanner {
    /// The first work in the list gets the room first.
    static func sort(_ work: [PlannedWork], limits: [QuotaState], credits: [CreditState], worth: [String: QuotaWorth], sizes: (PlannedWork, String) -> WorkSizes?) -> [String: WorkPlace] {
        var used: [String: Double] = [:], spent: [String: Double] = [:], result: [String: WorkPlace] = [:]

        /// Percent of the tightest limit, or credits. Nil: cState cannot say.
        func need(_ item: PlannedWork, _ agent: String) -> (fits: Bool, note: String, percent: Double, credits: Double, resets: Date?)? {
            let own = limits.filter { $0.agent == agent && $0.scope.isEmpty }
            guard let size = sizes(item, agent) else { return nil }
            let tight = own.min { $0.left < $1.left }, balance = (credits.first { $0.agent == agent }?.balance ?? 0) - spent[agent, default: 0]
            if let tight, tight.left >= 1, let perPercent = worth[tight.id]?.perPercent, let range = size.dollars[item.size] {
                let low = range.low / perPercent, high = range.high / perPercent
                let note = "About \(percent(low, high)) of \(tight.length.lowercased() == "this week" ? "the week" : tight.length.lowercased())"
                return (high <= tight.left - used[agent, default: 0], note, high, 0, tight.resets)
            }
            if tight == nil || tight!.left < 1, balance >= 1, let range = size.credits[item.size], range.high > 0 {
                return (range.high <= balance, amount(range.low, range.high), 0, range.high, tight?.resets)
            }
            if let tight, tight.left < 1 { return (false, "\(AgentNames.name(agent)) is used up", 0, 0, tight.resets) }
            return nil
        }
        for item in work where item.started == nil {
            guard let own = need(item, item.agent) else { result[item.id] = WorkPlace(place: .unknown, note: "cState needs more history to say what it costs"); continue }
            if own.fits {
                used[item.agent, default: 0] += own.percent; spent[item.agent, default: 0] += own.credits
                result[item.id] = WorkPlace(place: .now, note: own.note); continue
            }
            if let other = ["claude-code", "codex"].first(where: { $0 != item.agent }), let there = need(item, other), there.fits {
                used[other, default: 0] += there.percent; spent[other, default: 0] += there.credits
                result[item.id] = WorkPlace(place: .other(other), note: there.note); continue
            }
            result[item.id] = WorkPlace(place: own.resets.map { .after($0) } ?? .unknown, note: own.note)
        }
        return result
    }
    static func amount(_ low: Double, _ high: Double) -> String {
        let to = UsageText.number(Int(high.rounded(.up)))
        return low < 1 ? "Up to \(to) credits" : "About \(UsageText.number(Int(low.rounded()))) to \(to) credits"
    }
    static func percent(_ low: Double, _ high: Double) -> String {
        if high < 1 { return "1%" }
        let a = max(1, Int(low.rounded())), b = max(1, Int(high.rounded(.up)))
        return a == b ? "\(a)%" : "\(a) to \(b)%"
    }
}

// MARK: Files

enum UsageExport {
    /// One line for each project, month, agent and model.
    static func csv(_ months: [(name: String, rows: [UsageRow])], chats: [String: UsageChat]) -> String {
        func field(_ text: String) -> String {
            // A cell that starts with one of these runs as a formula in a spreadsheet.
            let safe = text.first.map { "=+-@\t".contains($0) } == true ? "'" + text : text
            return safe.contains { ",\"\n\r".contains($0) } ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
        }
        var lines = ["Month,Project,Folder,Agent,Model,Answers,New input tokens,Cached tokens,Cache write tokens,Output tokens,Cost at API prices (USD)"]
        let families = UsageFamilies(chats)
        for month in months {
            var sums: [[String]: (UsageTokens, Double?)] = [:]
            for row in month.rows {
                let key = [families.project(row.chat), row.agent, row.model], old = sums[key] ?? (UsageTokens(), 0)
                sums[key] = (old.0 + row.tokens, old.1.flatMap { a in row.dollars.map { a + $0 } })
            }
            for (key, sum) in sums.sorted(by: { ($0.key[0], -($0.value.1 ?? 0), $0.key[2]) < ($1.key[0], -($1.value.1 ?? 0), $1.key[2]) }) {
                let t = sum.0
                lines.append([month.name, key[0].isEmpty ? "No project" : (key[0] as NSString).lastPathComponent, key[0], AgentNames.name(key[1]), ModelNames.name(key[2]), "\(t.requests)", "\(t.input)", "\(t.cached)", "\(t.write + t.writeLong)", "\(t.output)",
                              sum.1.map { String(format: "%.2f", $0) } ?? ""].map(field).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    static func calendar(_ events: [UsageEvent], now: Date = Date()) -> String {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.timeZone = TimeZone(identifier: "UTC"); stamp.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        func text(_ value: String) -> String { value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n") }
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//cState//AI usage//EN", "CALSCALE:GREGORIAN"]
        for event in events {
            lines += ["BEGIN:VEVENT", "UID:\(text(event.id.replacingOccurrences(of: " ", with: "-")))@cstate.app", "DTSTAMP:\(stamp.string(from: now))", "DTSTART:\(stamp.string(from: event.date))",
                      "DTEND:\(stamp.string(from: event.date.addingTimeInterval(900)))", "SUMMARY:\(text(event.title))", "TRANSP:TRANSPARENT", "END:VEVENT"]
        }
        return (lines + ["END:VCALENDAR"]).joined(separator: "\r\n") + "\r\n"
    }
}
