import Foundation

// Where the use went, and what the person can do about it. Plain functions over the rows of `UsageStore`.

/// One line of a table: a chat, a project, a skill, a model or an MCP server.
struct UsageItem: Equatable, Identifiable {
    let id: String
    var agents: Set<String> = []
    var tokens = UsageTokens()
    var dollars = 0.0
    var credits = 0.0
    /// Tokens of models without a price. They are not in `dollars`.
    var unpriced = 0
    var chats: Set<String> = []
    /// What the helpers of a chat used.
    var helpers = 0.0
    /// How often agents opened the skill.
    var uses = 0
    /// The prompts of the chat itself, without its helpers.
    var ownRequests = 0, ownPrompt = 0
    var project = ""

    /// How much a chat carries in each answer.
    var carried: Int { ownRequests == 0 ? 0 : ownPrompt / ownRequests }
    /// The share of the prompt that had to go into the cache. It is high when a chat lost its cache and loaded its history again.
    var reloaded: Double { tokens.prompt == 0 ? 0 : Double(tokens.write + tokens.writeLong) / Double(tokens.prompt) }

    mutating func add(_ row: UsageRow, chat: String) {
        agents.insert(row.agent); tokens += row.tokens; chats.insert(chat); credits += row.credits ?? 0
        let cost = row.dollars
        if let cost { dollars += cost } else { unpriced += row.tokens.total }
        if row.subagent.isEmpty { ownRequests += row.tokens.requests; ownPrompt += row.tokens.prompt } else { helpers += cost ?? 0 }
    }
}

struct UsageReport: Equatable {
    var total = UsageItem(id: "total")
    var chats: [UsageItem] = [], projects: [UsageItem] = [], skills: [UsageItem] = [], models: [UsageItem] = [], servers: [UsageItem] = []

    static func make(_ rows: [UsageRow], chats known: [String: UsageChat], skills used: [SkillUse], project only: String? = nil) -> UsageReport {
        let families = UsageFamilies(known)
        var report = UsageReport(), chats: [String: UsageItem] = [:], projects: [String: UsageItem] = [:], skills: [String: UsageItem] = [:], models: [String: UsageItem] = [:], servers: [String: UsageItem] = [:]
        func add(_ row: UsageRow, _ chat: String, _ project: String, to table: inout [String: UsageItem], _ key: String) {
            guard !key.isEmpty else { return }
            table[key, default: UsageItem(id: key, project: project)].add(row, chat: chat)
        }
        for row in rows {
            let chat = families.root(row.chat), project = families.project(row.chat)
            if let only, only != project { continue }
            report.total.add(row, chat: chat)
            add(row, chat, project, to: &chats, chat)
            add(row, chat, project, to: &projects, project.isEmpty ? "?" : project)
            add(row, chat, "", to: &skills, row.skill)
            add(row, chat, "", to: &models, row.model)
            add(row, chat, "", to: &servers, row.mcp)
        }
        var calls: [String: Set<String>] = [:]
        for use in used where only == nil || families.project(use.chat) == only {
            if use.called { skills[use.skill, default: UsageItem(id: use.skill)].uses += 1; calls[use.skill, default: []].insert(use.chat) }
            skills[use.skill]?.agents.insert(use.agent)
        }
        // A skill that starts with a slash has no call, so its first answer in a chat stands for one.
        for use in used where !use.called && calls[use.skill]?.contains(use.chat) != true && (only == nil || families.project(use.chat) == only) { skills[use.skill, default: UsageItem(id: use.skill)].uses += 1 }
        func sorted(_ table: [String: UsageItem]) -> [UsageItem] { table.values.sorted { ($0.dollars, $0.tokens.total, $1.id) > ($1.dollars, $1.tokens.total, $0.id) } }
        report.chats = sorted(chats); report.projects = sorted(projects); report.models = sorted(models); report.servers = sorted(servers)
        report.skills = skills.values.sorted { ($0.uses, $0.dollars, $1.id) > ($1.uses, $1.dollars, $0.id) }
        return report
    }
}

/// Helpers belong to the chat that started them, and a worktree belongs to its project.
struct UsageFamilies {
    private let chats: [String: UsageChat]
    private var named: [String: String] = [:]

    init(_ chats: [String: UsageChat]) {
        self.chats = chats
        // Codex does not say which project a worktree came from. A single project with the same folder name is the one.
        var folders: [String: Set<String>] = [:]
        for project in Set(chats.values.map(\.project)) where !project.isEmpty && !project.hasPrefix("worktree:") { folders[(project as NSString).lastPathComponent, default: []].insert(project) }
        for (name, paths) in folders where paths.count == 1 { named[name] = paths.first }
    }
    func root(_ id: String) -> String {
        var id = id, steps = 0
        while let parent = chats[id]?.parent, parent != id, steps < 12 { id = parent; steps += 1 }
        return id
    }
    func project(_ id: String) -> String {
        let root = root(id)
        var project = chats[root]?.project ?? ""
        if project.isEmpty { project = chats[id]?.project ?? "" }
        guard project.hasPrefix("worktree:") else { return project }
        let name = String(project.dropFirst("worktree:".count))
        return named[name] ?? name
    }
}

// MARK: Advice

struct UsageAdvice: Equatable, Identifiable {
    enum Action: Equatable { case chat(String), start(agent: String), planner, skills }
    let id: String, icon: String, title: String, note: String
    var action: Action?

    /// At most three, the most useful first. `unused` are the skills that no agent opened for 30 days, of `installed`.
    static func make(limits: [QuotaState], credits: [CreditState], week: UsageReport, unused: Int, installed: Int, small: SmallChats?, now: Date) -> [UsageAdvice] {
        var list: [UsageAdvice] = []
        for limit in limits where limit.scope.isEmpty && limit.minutes >= 1_440 {
            let name = AgentNames.name(limit.agent), other = AgentRoom.best(limits: limits, credits: credits, except: limit.agent, now: now)
            var end: Date?
            if case .reaches(let date, _) = limit.outlook { end = date }
            // With credits the agent goes on.
            if limit.outlook == .full, !credits.contains(where: { $0.agent == limit.agent && $0.balance >= 1 }) { end = now }
            if let end, let other {
                list.append(.init(id: "room", icon: "robot", title: end <= now ? "\(name) is used up" : "\(name) can end \(UsageText.day(end, now: now))", note: "\(AgentNames.name(other.agent)) has \(other.text).", action: .start(agent: other.agent)))
            }
            if case .left(let low, _) = limit.outlook, low >= 30, let resets = limit.resets, resets.timeIntervalSince(now) <= 48 * 3_600 {
                list.append(.init(id: "left", icon: "hourglass-medium", title: "About \(Int(low.rounded()))% of \(name) stays unused", note: "It is new again \(UsageText.day(resets, now: now)). Work that you planned can use it.", action: .planner))
            }
        }
        for credit in credits {
            if let perDay = credit.perDay, let expires = credit.expires, credit.pace < perDay * 0.8, credit.balance > 0 {
                let lost = Int(max(0, credit.balance - credit.pace * expires.timeIntervalSince(now) / 86_400))
                list.append(.init(id: "credits", icon: "coins", title: "About \(UsageText.number(lost)) credits expire unused", note: "They end \(UsageText.day(expires, now: now)). Use about \(UsageText.number(Int(perDay.rounded(.up)))) a day to use them all.", action: .start(agent: credit.agent)))
            }
        }
        if let chat = week.chats.first(where: { $0.carried >= 200_000 && $0.ownRequests >= 100 }) {
            list.append(.init(id: "long:" + chat.id, icon: "chat-circle-text", title: "One chat carries \(UsageText.tokens(chat.carried)) tokens in every answer", note: "A new chat with a short summary costs less.", action: .chat(chat.id)))
        }
        if let chat = week.chats.first(where: { $0.reloaded >= 0.25 && $0.ownRequests >= 60 && $0.dollars >= 5 }) {
            list.append(.init(id: "cache:" + chat.id, icon: "arrow-clockwise", title: "One chat loaded its history again and again", note: "Long pauses end the cache. Finish a task in one go, or start a new chat.", action: .chat(chat.id)))
        }
        if let small, small.saving >= 3 {
            list.append(.init(id: "small", icon: "brain", title: "\(small.chats) small chats used \(ModelNames.name(small.model))", note: "With \(ModelNames.name(small.cheaper)) they cost \(UsageText.dollars(small.dollars - small.saving)), not \(UsageText.dollars(small.dollars)), at API prices."))
        }
        if installed >= 10, unused * 2 >= installed {
            list.append(.init(id: "skills", icon: "sparkle", title: "\(unused) of \(installed) skills had no use in 30 days", note: "Every chat loads the name and description of each skill.", action: .skills))
        }
        return Array(list.prefix(3))
    }
}

/// Last week again with a smaller model, only for chats that did little.
struct SmallChats: Equatable {
    let model: String, cheaper: String, chats: Int, dollars: Double, saving: Double

    static func make(_ rows: [UsageRow], chats known: [String: UsageChat]) -> SmallChats? {
        let families = UsageFamilies(known)
        var size: [String: UsageTokens] = [:]
        for row in rows { size[families.root(row.chat), default: UsageTokens()] += row.tokens }
        var found: [String: (chats: Set<String>, dollars: Double, cheaper: Double)] = [:]
        for row in rows {
            let chat = families.root(row.chat)
            guard let all = size[chat], all.requests <= 30, all.output <= 20_000, let dollars = row.dollars, let smaller = ModelPrices.smaller(row.model),
                  let less = ModelPrices.price(smaller, tier: ModelPrices.tier(smaller, prompt: row.tokens.prompt / max(1, row.tokens.requests), fast: false))?.dollars(row.tokens) else { continue }
            found[row.model, default: ([], 0, 0)].chats.insert(chat)
            found[row.model]?.dollars += dollars; found[row.model]?.cheaper += less
        }
        return found.map { SmallChats(model: $0.key, cheaper: ModelPrices.smaller($0.key) ?? "", chats: $0.value.chats.count, dollars: $0.value.dollars, saving: $0.value.dollars - $0.value.cheaper) }.max { $0.saving < $1.saving }
    }
}

// MARK: Room

/// Which agent can take more work now.
struct AgentRoom: Equatable {
    let agent: String
    /// Percent of the tightest limit that is left. Nil when the agent runs on credits.
    let left: Double?
    let credits: Double?
    var text: String { left.map { "\(Int($0.rounded()))% left" } ?? "\(UsageText.number(Int(credits ?? 0))) credits left" }

    static func all(limits: [QuotaState], credits: [CreditState], now: Date) -> [AgentRoom] {
        Set(limits.map(\.agent)).union(credits.map(\.agent)).sorted().compactMap { agent in
            let own = limits.filter { $0.agent == agent && $0.scope.isEmpty }, left = own.map(\.left).min()
            if let left, left >= 1 { return AgentRoom(agent: agent, left: left, credits: nil) }
            if let credit = credits.first(where: { $0.agent == agent && $0.balance >= 1 }) { return AgentRoom(agent: agent, left: nil, credits: credit.balance) }
            return nil
        }
    }
    static func best(limits: [QuotaState], credits: [CreditState], except: String? = nil, now: Date) -> AgentRoom? {
        all(limits: limits, credits: credits, now: now).filter { $0.agent != except }.max { ($0.left ?? 50) < ($1.left ?? 50) }
    }
}

// MARK: Plans

struct AgentPlan: Equatable, Identifiable {
    let id: String, agent: String, name: String
    /// Dollars for a month.
    let price: Int
    /// How much of the smallest plan fits in one week. Nil: the vendor does not publish it.
    let weekly: Double?

    /// claude.com/pricing and learn.chatgpt.com/docs/pricing, read on 2026-12-24.
    static let all = [
        AgentPlan(id: "pro", agent: "claude-code", name: "Pro", price: 20, weekly: 1),
        AgentPlan(id: "max_5x", agent: "claude-code", name: "Max", price: 100, weekly: 5),
        AgentPlan(id: "max_20x", agent: "claude-code", name: "Ultra", price: 200, weekly: 10),
        AgentPlan(id: "free", agent: "codex", name: "Free", price: 0, weekly: nil),
        AgentPlan(id: "go", agent: "codex", name: "Go", price: 8, weekly: nil),
        AgentPlan(id: "plus", agent: "codex", name: "Plus", price: 20, weekly: nil),
        AgentPlan(id: "pro", agent: "codex", name: "Pro", price: 100, weekly: nil),
        AgentPlan(id: "pro_200", agent: "codex", name: "Pro", price: 200, weekly: nil),
        AgentPlan(id: "pro_500", agent: "codex", name: "Pro", price: 500, weekly: nil),
    ]
    static func find(_ agent: String, _ id: String) -> AgentPlan? { all.first { $0.agent == agent && $0.id == id } }
}

/// The last weeks on each plan of the same vendor.
struct PlanCheck: Equatable {
    struct Option: Equatable, Identifiable { let plan: AgentPlan; let fits: Int; var id: String { plan.id } }
    let current: AgentPlan
    let weeks: Int
    /// The weeks that were worked out from the cost, because cState did not read the limit yet.
    let estimated: Int
    let options: [Option]

    /// `peaks` has the highest percent of each full week, newest first, on the current plan.
    static func make(current: AgentPlan, peaks: [Double], estimated: Int) -> PlanCheck? {
        guard let own = current.weekly, !peaks.isEmpty else { return nil }
        let options = AgentPlan.all.filter { $0.agent == current.agent }.compactMap { plan in
            plan.weekly.map { weekly in Option(plan: plan, fits: peaks.filter { $0 * own / weekly <= 100 }.count) }
        }
        return PlanCheck(current: current, weeks: peaks.count, estimated: estimated, options: options)
    }
    /// The cheapest plan that was enough in nearly every week. A guess from the cost is not enough to name one.
    var best: AgentPlan? { estimated * 2 > weeks || weeks < 3 ? nil : options.first { $0.fits == weeks || weeks >= 4 && $0.fits >= weeks - 1 }?.plan }
}

// MARK: Text

enum AgentNames {
    static func name(_ agent: String) -> String { switch agent { case "claude-code": "Claude"; case "codex": "Codex"; default: agent.capitalized } }
}

enum ModelNames {
    /// "claude-opus-5-6" is "Opus 5.6" and "gpt-6.2-sol" is "GPT-6.2 Sol".
    static func name(_ model: String) -> String {
        if model.isEmpty { return "Unknown model" }
        if model.hasPrefix("claude-") {
            let parts = model.dropFirst(7).split(separator: "-"), words = parts.filter { Int($0) == nil }, numbers = parts.filter { Int($0) != nil }
            return (words.map(\.capitalized) + [numbers.joined(separator: ".")]).filter { !$0.isEmpty }.joined(separator: " ")
        }
        if model.hasPrefix("gpt-") {
            let parts = model.split(separator: "-")
            return (["GPT-" + parts[1]] + parts.dropFirst(2).map(\.capitalized)).joined(separator: " ")
        }
        return model
    }
}

enum UsageText {
    static func dollars(_ value: Double) -> String { CompanionUsageSummary.dollars(value) }
    static func number(_ value: Int) -> String { value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US"))) }
    static func tokens(_ value: Int) -> String {
        switch value {
        case 1_000_000_000...: String(format: "%.1fB", Double(value) / 1e9)
        case 10_000_000...: "\(value / 1_000_000)M"
        case 1_000_000...: String(format: "%.1fM", Double(value) / 1e6)
        case 1_000...: "\(value / 1_000)k"
        default: "\(value)"
        }
    }
    static func day(_ date: Date, now: Date = Date()) -> String { CompanionUsageSummary.day(date, now: now) }
    /// The one line under a limit. The iPhone shows the same.
    static func outlook(_ limit: QuotaState, now: Date = Date()) -> String { limit.shared.text(now: now) }
}

extension QuotaState {
    /// What the iPhone gets.
    var shared: CompanionUsageSummary.Limit {
        var kind = "quiet", from: Date?, to: Date?, low: Double?, high: Double?
        switch outlook {
        case .quiet: break
        case .full: kind = "full"
        case .reaches(let a, let b): kind = "reaches"; from = a; to = b
        case .may(let a): kind = "may"; from = a
        case .left(let a, let b): kind = "left"; low = a; high = b
        case .fresh: kind = "fresh"
        }
        return .init(id: id, agent: agent, agentName: AgentNames.name(agent), title: title, used: used, pace: pace, resetsAt: resets, outlook: kind, from: from, to: to, low: low, high: high)
    }
}
