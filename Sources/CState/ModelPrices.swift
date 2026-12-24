import Foundation

// What the models cost through the API, in dollars for a million tokens. Copied on 2026-12-24 from
// platform.claude.com/docs/en/about-claude/pricing, developers.openai.com/api/docs/pricing and learn.chatgpt.com/docs/pricing.
// A model that is not here shows its tokens and "no price". cState never takes the price of a similar model.

struct ModelPrice: Equatable {
    var input: Double
    /// Tokens written to a cache for 5 minutes at Claude, and for 30 minutes at OpenAI. Nil: the vendor lists no such price, and the tokens count as input.
    var write: Double?
    /// Tokens written to a cache for 1 hour. OpenAI also has 12 hours, but the Codex logs do not tell the two apart.
    var writeLong: Double?
    var cached: Double
    var output: Double

    func dollars(_ t: UsageTokens) -> Double {
        (Double(t.input) * input + Double(t.write) * (write ?? input) + Double(t.writeLong) * (writeLong ?? write ?? input) + Double(t.cached) * cached + Double(t.output) * output) / 1_000_000
    }
    fileprivate func times(_ all: Double) -> ModelPrice {
        ModelPrice(input: input * all, write: write.map { $0 * all }, writeLong: writeLong.map { $0 * all }, cached: cached * all, output: output * all)
    }
}

/// The tokens of one or more answers. `input` has only the new tokens: what came from a cache or went into one is apart.
struct UsageTokens: Equatable {
    var requests = 0, input = 0, cached = 0, write = 0, writeLong = 0, output = 0
    /// A part of `output`.
    var reasoning = 0

    /// What the model read for the answers.
    var prompt: Int { input + cached + write + writeLong }
    var total: Int { prompt + output }

    static func + (a: UsageTokens, b: UsageTokens) -> UsageTokens {
        UsageTokens(requests: a.requests + b.requests, input: a.input + b.input, cached: a.cached + b.cached, write: a.write + b.write,
                    writeLong: a.writeLong + b.writeLong, output: a.output + b.output, reasoning: a.reasoning + b.reasoning)
    }
    static func += (a: inout UsageTokens, b: UsageTokens) { a = a + b }
}

enum ModelPrices {
    /// How one answer was billed. The two can come together.
    enum Tier { static let long = 1, fast = 2 }

    private struct Entry {
        let price: ModelPrice
        /// Prompts above this many tokens cost `long`.
        var limit = Int.max
        var long: ModelPrice? = nil
        /// Fast answers cost this many times the price. Nil: the vendor lists none.
        var fast: Double? = nil
    }

    private static func claude(_ input: Double, cached: Double, output: Double, fast: Double? = nil) -> Entry {
        Entry(price: ModelPrice(input: input, write: input * 1.25, writeLong: input * 2, cached: cached, output: output), fast: fast)
    }
    /// Prompts above 272,000 tokens cost twice as much to read and 1.5 times as much to answer.
    private static func gpt(_ input: Double, cached: Double, output: Double, writes: Bool = true) -> Entry {
        let write = writes ? input * 1.25 : nil
        return Entry(price: ModelPrice(input: input, write: write, writeLong: nil, cached: cached, output: output), limit: 272_000,
                     long: ModelPrice(input: input * 2, write: write.map { $0 * 2 }, writeLong: nil, cached: cached * 2, output: output * 1.5))
    }
    private static func flat(_ input: Double, cached: Double, output: Double) -> Entry {
        Entry(price: ModelPrice(input: input, write: nil, writeLong: nil, cached: cached, output: output))
    }

    private static let entries: [String: Entry] = [
        "claude-fable-5-2": claude(8, cached: 0.20, output: 40, fast: 2), "claude-mythos-5-2": claude(8, cached: 0.20, output: 40, fast: 2),
        "claude-fable-5-1": claude(10, cached: 0.25, output: 50), "claude-mythos-5-1": claude(10, cached: 0.25, output: 50),
        "claude-fable-5": claude(10, cached: 1, output: 50), "claude-mythos-5": claude(10, cached: 1, output: 50),
        "claude-opus-5-6": claude(4, cached: 0.20, output: 20, fast: 2), "claude-opus-5-5": claude(4, cached: 0.20, output: 20, fast: 2),
        "claude-opus-5": claude(5, cached: 0.50, output: 25, fast: 2),
        "claude-opus-4-8": claude(5, cached: 0.50, output: 25), "claude-opus-4-7": claude(5, cached: 0.50, output: 25),
        "claude-opus-4-6": claude(5, cached: 0.50, output: 25), "claude-opus-4-5": claude(5, cached: 0.50, output: 25),
        "claude-opus-4-1": claude(15, cached: 1.50, output: 75), "claude-opus-4": claude(15, cached: 1.50, output: 75),
        "claude-sonnet-5-6": claude(2, cached: 0.10, output: 10), "claude-sonnet-5-5": claude(2, cached: 0.10, output: 10),
        "claude-sonnet-5": claude(2, cached: 0.20, output: 10),
        "claude-sonnet-4-6": claude(3, cached: 0.30, output: 15), "claude-sonnet-4-5": claude(3, cached: 0.30, output: 15), "claude-sonnet-4": claude(3, cached: 0.30, output: 15),
        "claude-haiku-5-5": Entry(price: ModelPrice(input: 0.10, write: 0.125, writeLong: 0.20, cached: 0.01, output: 0.50), limit: 100_000,
                                  long: ModelPrice(input: 0.50, write: 0.625, writeLong: 1, cached: 0.05, output: 2.50)),
        "claude-haiku-4-5": claude(1, cached: 0.10, output: 5),
        "gpt-6.3-astra": gpt(8, cached: 0.40, output: 40), "gpt-6.2-astra": gpt(8, cached: 0.40, output: 40), "gpt-6-astra": gpt(10, cached: 1, output: 50),
        "gpt-6.2-sol": gpt(2, cached: 0.10, output: 10), "gpt-6.1-sol": gpt(2, cached: 0.10, output: 10), "gpt-6-sol": gpt(2, cached: 0.20, output: 10),
        "gpt-6.1-terra": gpt(1, cached: 0.05, output: 5), "gpt-6-luna": gpt(0.10, cached: 0.01, output: 0.50),
        "gpt-5.6-sol": gpt(5, cached: 0.50, output: 30), "gpt-5.6-terra": gpt(2, cached: 0.20, output: 12), "gpt-5.6-luna": gpt(0.20, cached: 0.02, output: 1.20),
        "gpt-5.5": gpt(5, cached: 0.50, output: 30, writes: false), "gpt-5.4": gpt(2.50, cached: 0.25, output: 15, writes: false),
        "gpt-5.4-mini": flat(0.75, cached: 0.075, output: 4.50), "gpt-5.4-nano": flat(0.20, cached: 0.02, output: 1.25),
        "gpt-5.2": flat(1.75, cached: 0.175, output: 14), "gpt-5.1": flat(1.25, cached: 0.125, output: 10),
    ]

    /// Codex credits for a million tokens at normal speed. Codex takes no credits for a cache write, so those tokens count as input.
    private static let credits: [String: ModelPrice] = {
        func rate(_ input: Double, _ cached: Double, _ output: Double) -> ModelPrice { ModelPrice(input: input, write: nil, writeLong: nil, cached: cached, output: output) }
        return ["gpt-6.3-astra": rate(200, 10, 1_000), "gpt-6.2-astra": rate(200, 10, 1_000), "gpt-6-astra": rate(250, 25, 1_250),
                "gpt-6.2-sol": rate(50, 2.5, 250), "gpt-6.1-sol": rate(50, 2.5, 250), "gpt-6-sol": rate(50, 5, 250), "gpt-6.1-terra": rate(25, 1.25, 125),
                "gpt-6-luna": rate(2.5, 0.25, 12.5), "gpt-5.6-sol": rate(125, 12.5, 750), "gpt-5.6-terra": rate(50, 5, 300), "gpt-5.6-luna": rate(5, 0.5, 30)]
    }()

    /// "claude-haiku-4-5-20251001" and "claude-opus-5-6[1m]" are the same models as without the ends.
    static func base(_ model: String) -> String {
        var name = String(model.prefix { $0 != "[" })
        if let dash = name.lastIndex(of: "-"), name[name.index(after: dash)...].count == 8, name[name.index(after: dash)...].allSatisfy(\.isNumber) { name = String(name[..<dash]) }
        if name.count > 11, name.range(of: #"-20\d\d-\d\d-\d\d$"#, options: .regularExpression) != nil { name = String(name.dropLast(11)) }
        return name
    }

    static func tier(_ model: String, prompt: Int, fast: Bool) -> Int {
        (prompt > entries[base(model)]?.limit ?? Int.max ? Tier.long : 0) | (fast ? Tier.fast : 0)
    }

    static func price(_ model: String, tier: Int = 0) -> ModelPrice? {
        guard let entry = entries[base(model)] else { return nil }
        let price = tier & Tier.long != 0 ? entry.long ?? entry.price : entry.price
        guard tier & Tier.fast != 0 else { return price }
        return entry.fast.map(price.times)
    }
    static func creditRate(_ model: String) -> ModelPrice? { credits[base(model)] }

    /// The next smaller model of the same vendor, for "what if".
    static func smaller(_ model: String) -> String? {
        let name = base(model)
        if name.hasPrefix("claude-fable") || name.hasPrefix("claude-mythos") { return "claude-opus-5-6" }
        if name.hasPrefix("claude-opus") { return "claude-sonnet-5-6" }
        if name.hasPrefix("claude-sonnet") { return "claude-haiku-5-5" }
        if name.hasSuffix("-astra") { return "gpt-6.2-sol" }
        if name.hasSuffix("-sol") || name == "gpt-5.5" || name == "gpt-5.4" { return "gpt-6.1-terra" }
        if name.hasSuffix("-terra") { return "gpt-6-luna" }
        return nil
    }
}

/// Times when a vendor counts use differently. Such days say little about a normal week, so the forecast treats them apart.
struct UsagePeriod: Equatable {
    let agent: String
    let start: Date, end: Date
    /// How much of the normal amount counts.
    let weight: Double
    let name: String

    /// support.claude.com/en/articles/19096155: 21 December 2026 11:00 to 3 January 2027 16:00, Pacific time.
    static let all = [UsagePeriod(agent: "claude-code", start: Date(timeIntervalSince1970: 1_797_879_600), end: Date(timeIntervalSince1970: 1_799_020_800), weight: 0.5, name: "Claude counts half until 4 January")]
    static func weight(_ agent: String, at date: Date) -> Double { all.first { $0.agent == agent && $0.start <= date && date < $0.end }?.weight ?? 1 }
    static func now(_ agent: String, _ date: Date) -> UsagePeriod? { all.first { $0.agent == agent && $0.start <= date && date < $0.end } }
}
