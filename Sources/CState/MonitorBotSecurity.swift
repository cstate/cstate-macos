import Foundation

// The /v1/security contract of cState Monitor, as the Mac app uses it.
// Every model reads what the server sends and keeps going when a field is missing, has a new value or has a new type.
// The server writes keys in snake_case. The keys below are written the way the API documents them.

// MARK: Tolerant decoding

private struct SecKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ text: String) { stringValue = text }
    init?(stringValue text: String) { self.stringValue = text }
    init?(intValue: Int) { nil }
}
private extension KeyedDecodingContainer where K == SecKey {
    /// The value, or the fallback when the key is missing or has another type.
    func value<T: Decodable>(_ key: String, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: SecKey(key))) ?? fallback }
    func optional<T: Decodable>(_ key: String) -> T? { (try? decodeIfPresent(T.self, forKey: SecKey(key))) ?? nil }
    /// A number the server may write as a whole number or a decimal, or as text.
    func number(_ key: String, _ fallback: Double = 0) -> Double {
        if let number = try? decodeIfPresent(Double.self, forKey: SecKey(key)) { return number }
        if let text = try? decodeIfPresent(String.self, forKey: SecKey(key)), let number = Double(text) { return number }
        return fallback
    }
}
private func securityContainer(_ decoder: Decoder) throws -> KeyedDecodingContainer<SecKey> { try decoder.container(keyedBy: SecKey.self) }
private func rawText(_ decoder: Decoder) -> String { ((try? decoder.singleValueContainer().decode(String.self)) ?? "").lowercased() }

// MARK: Values with a word for "something new"

enum SecuritySeverity: String, CaseIterable, Decodable, Hashable {
    case critical, high, medium, low, info, other
    init(from decoder: Decoder) throws { self = SecuritySeverity(rawValue: rawText(decoder)) ?? .other }
    var rank: Int { switch self { case .critical: 0; case .high: 1; case .medium: 2; case .low: 3; case .info: 4; case .other: 5 } }
    var label: String { switch self { case .critical: "Critical"; case .high: "High"; case .medium: "Medium"; case .low: "Low"; case .info: "Info"; case .other: "Other" } }
    /// The severities the lists and the strip show, in order.
    static let listed: [SecuritySeverity] = [.critical, .high, .medium, .low, .info]
}
enum SecurityFindingKind: String, Decodable, Hashable {
    case advisory, secret, pattern, ai, `import`, server, surface, supplier, pentest, other
    init(from decoder: Decoder) throws { self = SecurityFindingKind(rawValue: rawText(decoder)) ?? .other }
    var label: String { switch self { case .advisory: "Package"; case .secret: "Secret"; case .pattern: "Pattern"; case .ai: "AI review"; case .import: "Imported"; case .server: "Server"; case .surface: "Attack surface"; case .supplier: "Supplier"; case .pentest: "Pentest"; case .other: "Other" } }
}
enum SecurityFindingState: String, Decodable, Hashable {
    case open, fixed, dismissed, snoozed, other
    init(from decoder: Decoder) throws { self = SecurityFindingState(rawValue: rawText(decoder)) ?? .other }
}
enum SecurityVerdict: String, Decodable, Hashable {
    case confirmed, plausible, other
    init(from decoder: Decoder) throws { self = SecurityVerdict(rawValue: rawText(decoder)) ?? .other }
}
enum SecurityReach: String, Decodable, Hashable {
    case used, notUsed = "not_used", unknown
    init(from decoder: Decoder) throws { self = SecurityReach(rawValue: rawText(decoder)) ?? .unknown }
}
enum SecurityScanState: String, Decodable, Hashable {
    case queued, fetching, inventory, dependencies, secrets, patterns, reachability, mapping, hunting, verifying, waiting, done, partial, failed, other
    init(from decoder: Decoder) throws { self = SecurityScanState(rawValue: rawText(decoder)) ?? .other }
    var ended: Bool { self == .done || self == .partial || self == .failed }
}
enum SecurityAuth: String, Decodable, Hashable, CaseIterable {
    case token, ssh, local, other
    init(from decoder: Decoder) throws { self = SecurityAuth(rawValue: rawText(decoder)) ?? .other }
}
enum SecuritySchedule: String, Decodable, Hashable, CaseIterable {
    case daily, weekly, manual
    init(from decoder: Decoder) throws { self = SecuritySchedule(rawValue: rawText(decoder)) ?? .manual }
    var label: String { rawValue.capitalized }
}

// MARK: Time and money

enum SecurityTime {
    private static let fractional: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain = ISO8601DateFormatter()
    private static let dayOnly: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        return fractional.date(from: text) ?? plain.date(from: text) ?? dayOnly.date(from: text)
    }
    static func text(_ date: Date) -> String { plain.string(from: date) }
}
enum SecurityMoney {
    /// US cents as dollars. Whole dollars have no decimals: "$0", "$3". Other amounts have two: "$0.07", "$3.40".
    static func text(cents: Double) -> String {
        let dollars = max(0, cents) / 100
        if dollars == dollars.rounded() { return "$\(Int(dollars))" }
        return "$" + String(format: "%.2f", dollars)
    }
}

// MARK: Overview

struct SecurityCounts: Decodable, Equatable {
    var critical = 0, high = 0, medium = 0, low = 0, info = 0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        critical = c.value("critical", 0); high = c.value("high", 0); medium = c.value("medium", 0); low = c.value("low", 0); info = c.value("info", 0)
    }
    subscript(severity: SecuritySeverity) -> Int {
        switch severity { case .critical: critical; case .high: high; case .medium: medium; case .low: low; case .info: info; case .other: 0 }
    }
    var total: Int { critical + high + medium + low + info }
    /// What the menu bar and the sidebar call attention: critical and high.
    var attention: Int { critical + high }
}
struct SecurityTotals: Decodable, Equatable {
    var open = SecurityCounts(), unconfirmed = 0, dismissed = 0, snoozed = 0, fixed = 0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        open = c.value("open", SecurityCounts()); unconfirmed = c.value("unconfirmed", 0); dismissed = c.value("dismissed", 0); snoozed = c.value("snoozed", 0); fixed = c.value("fixed", 0)
    }
}
struct SecuritySpend: Decodable, Equatable {
    var month = "", cents = 0.0, capCents = 0.0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        month = c.value("month", ""); cents = c.number("cents"); capCents = c.number("cap_cents")
    }
}
struct SecurityTools: Decodable, Equatable {
    var git = true, gitleaks = true, opengrep = true
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        git = c.value("git", true); gitleaks = c.value("gitleaks", true); opengrep = c.value("opengrep", true)
    }
}
struct SecurityOverview: Decodable, Equatable {
    /// False when an admin asks a server that has Security turned off.
    var enabled = false
    var message: String?
    var repos = 0
    var counts = SecurityTotals()
    var running: [SecurityScan] = []
    var spend = SecuritySpend()
    var aiConfigured = false
    var providers = 0
    var tools = SecurityTools()
    var lastWatchAt: String?
    /// Responses, servers, the surface and the updates. A server without them leaves `available` false.
    var work = CSWork.Overview()
    init() {}
    init(from decoder: Decoder) throws {
        work = CSWork.Overview(try CSJSON(from: decoder))
        let c = try securityContainer(decoder)
        enabled = c.value("enabled", false); message = c.optional("message"); repos = c.value("repos", 0)
        counts = c.value("counts", SecurityTotals()); running = c.value("running", [SecurityScan]()); spend = c.value("spend", SecuritySpend())
        struct AI: Decodable { var configured = false, providers = 0
            init(from decoder: Decoder) throws { let c = try securityContainer(decoder); configured = c.value("configured", false); providers = c.value("providers", 0) } }
        let ai: AI? = c.optional("ai"); aiConfigured = ai?.configured ?? false; providers = ai?.providers ?? 0
        tools = c.value("tools", SecurityTools()); lastWatchAt = c.optional("last_watch_at")
    }
    /// The line the menu bar and the Overview show while a scan runs: "Scanning api · 14 of 60".
    var scanLine: String? { running.first { !$0.waiting }.map(\.progressLine) ?? running.first?.progressLine }
}

// MARK: Scans

struct SecurityWaiting: Decodable, Equatable {
    var step = "", requests = 0, submittedAt: String?, nextCheckAt: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        step = c.value("step", ""); requests = c.value("requests", 0); submittedAt = c.optional("submitted_at"); nextCheckAt = c.optional("next_check_at")
    }
    var nextCheck: Date? { SecurityTime.parse(nextCheckAt) }
}
struct SecurityStep: Decodable, Equatable, Identifiable {
    var step = "", state = "", ms = 0.0, note: String?
    var id: String { step }
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        step = c.value("step", ""); state = c.value("state", ""); ms = c.number("ms"); note = c.optional("note")
    }
}
struct SecurityScan: Decodable, Equatable, Identifiable {
    var id = "", repoId = "", repoName = "", commit: String?
    /// full, incremental, advisory or pr. A new kind shows as it is written.
    var kind = "full"
    var state = SecurityScanState.queued
    var step = "", label = ""
    var batch = false
    var waitingFor: SecurityWaiting?
    var doneUnits = 0, totalUnits = 0
    var startedAt = "", endedAt: String?, endReason: String?
    var tokensIn = 0, tokensOut = 0, costCents = 0.0
    var steps: [SecurityStep] = []
    var opened = 0, fixed = 0, refuted = 0
    var error: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        id = c.value("id", ""); repoId = c.value("repo_id", ""); repoName = c.value("repo_name", ""); commit = c.optional("commit")
        kind = c.value("kind", "full"); state = c.value("state", SecurityScanState.queued); step = c.value("step", ""); label = c.value("label", "")
        batch = (c.value("mode", "live") as String).lowercased() == "batch"
        waitingFor = c.optional("waiting")
        doneUnits = c.value("done_units", 0); totalUnits = c.value("total_units", 0)
        startedAt = c.value("started_at", ""); endedAt = c.optional("ended_at"); endReason = c.optional("end_reason")
        tokensIn = c.value("tokens_in", 0); tokensOut = c.value("tokens_out", 0); costCents = c.number("cost_cents")
        steps = c.value("steps", [SecurityStep]())
        struct Counts: Decodable { var opened = 0, fixed = 0, refuted = 0
            init(from decoder: Decoder) throws { let c = try securityContainer(decoder); opened = c.value("opened", 0); fixed = c.value("fixed", 0); refuted = c.value("refuted", 0) } }
        let counts: Counts? = c.optional("counts"); opened = counts?.opened ?? 0; fixed = counts?.fixed ?? 0; refuted = counts?.refuted ?? 0
        error = c.optional("error")
    }
    /// True while the scan has not ended. A batch scan that waits at the provider is active too.
    var isActive: Bool { endedAt == nil && !state.ended }
    var waiting: Bool { state == .waiting || waitingFor != nil && !state.ended }
    var isPullRequest: Bool { kind == "pr" }
    var started: Date? { SecurityTime.parse(startedAt) }
    var kindLabel: String {
        switch kind { case "full": "Full scan"; case "incremental": "Changes only"; case "advisory": "Packages only"; case "pr": "Pull request"; default: kind.capitalized }
    }
    /// "Scanning api · 14 of 60", or the step name when the server gave no counts.
    var progressLine: String {
        if waiting { return "Waiting for the AI provider · \(repoName)" }
        let name = label.isEmpty ? step.capitalized : label
        if totalUnits > 0 { return "Scanning \(repoName) · \(doneUnits) of \(totalUnits)" }
        return name.isEmpty ? "Scanning \(repoName)" : "\(name) · \(repoName)"
    }
    /// 0...1 when the server gave counts.
    var fraction: Double? { totalUnits > 0 ? min(1, Double(doneUnits) / Double(totalUnits)) : nil }
    /// A plain sentence for an ended scan that did not finish the way it should.
    var endNote: String? {
        switch endReason {
        case "budget": "Stopped at the budget. It kept what it confirmed."
        case "limit_size", "limit_files": "The repository is larger than the scan limit. Part of it was scanned."
        case "limit_time": "The scan ran out of time. Part of it was scanned."
        case "stopped": "Stopped by a person."
        case "no_ai": "No AI provider. Only packages and secrets were checked."
        case "batch_failed": "The half-price job failed at the provider."
        case "error": error ?? "The scan failed."
        case nil: state == .failed ? (error ?? "The scan failed.") : nil
        default: endReason?.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: Repositories

struct SecurityRepo: Decodable, Equatable, Identifiable {
    var id = "", name = "", url = ""
    var auth = SecurityAuth.token
    var secretHint: String?
    var defaultBranch = "main"
    var schedule = SecuritySchedule.manual
    var aiEnabled = false
    var budgetMonthCents: Double?
    var notes = ""
    var lastCommit: String?
    var lastScan: SecurityScan?
    var counts = SecurityCounts()
    var components = 0
    var spendMonthCents = 0.0
    var checkoutPresent = false, checkoutBytes = 0
    var createdAt = ""
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        id = c.value("id", ""); name = c.value("name", ""); url = c.value("url", ""); auth = c.value("auth_kind", SecurityAuth.token); secretHint = c.optional("secret_hint")
        defaultBranch = c.value("default_branch", "main"); schedule = c.value("schedule", SecuritySchedule.manual); aiEnabled = c.value("ai_enabled", false)
        budgetMonthCents = (c.optional("budget_month_cents") as Double?); notes = c.value("notes", ""); lastCommit = c.optional("last_commit")
        lastScan = c.optional("last_scan"); counts = c.value("counts", SecurityCounts()); components = c.value("components", 0); spendMonthCents = c.number("spend_month_cents")
        struct Checkout: Decodable { var present = false, bytes = 0
            init(from decoder: Decoder) throws { let c = try securityContainer(decoder); present = c.value("present", false); bytes = c.value("bytes", 0) } }
        let checkout: Checkout? = c.optional("checkout"); checkoutPresent = checkout?.present ?? false; checkoutBytes = checkout?.bytes ?? 0
        createdAt = c.value("created_at", "")
    }
    /// A repository on this Mac or on the server's disk has no host to open.
    var isLocal: Bool { auth == .local }
}
struct SecurityEstimate: Decodable, Equatable {
    var units = 0, tokensLow = 0, tokensHigh = 0
    var centsLow = 0.0, centsHigh = 0.0, capCents = 0.0
    var withinCap = true, ai = false
    var batchAvailable = false, batchCentsLow = 0.0, batchCentsHigh = 0.0
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        units = c.value("units", 0); tokensLow = c.value("tokens_low", 0); tokensHigh = c.value("tokens_high", 0)
        centsLow = c.number("cents_low"); centsHigh = c.number("cents_high"); capCents = c.number("cap_cents")
        withinCap = c.value("within_cap", true); ai = c.value("ai", false)
        struct Batch: Decodable { var available = false, low = 0.0, high = 0.0
            init(from decoder: Decoder) throws { let c = try securityContainer(decoder); available = c.value("available", false); low = c.number("cents_low"); high = c.number("cents_high") } }
        let batch: Batch? = c.optional("batch"); batchAvailable = batch?.available ?? false; batchCentsLow = batch?.low ?? 0; batchCentsHigh = batch?.high ?? 0
    }
}

// MARK: Findings

struct SecurityComponent: Decodable, Equatable {
    var ecosystem = "", name = "", version = "", direct = false, fixedVersion: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        ecosystem = c.value("ecosystem", ""); name = c.value("name", ""); version = c.value("version", ""); direct = c.value("direct", false); fixedVersion = c.optional("fixed_version")
    }
}
struct SecurityAdvisory: Decodable, Equatable {
    var id = "", aliases: [String] = [], kev = false, epss: Double?, cvss: Double?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        id = c.value("id", ""); aliases = c.value("aliases", [String]()); kev = c.value("kev", false)
        epss = c.optional("epss"); cvss = c.optional("cvss")
    }
}
struct SecurityReachability: Decodable, Equatable {
    var state = SecurityReach.unknown
    /// static or ai
    var basis: String?
    var note: String?, files: [String] = [], checkedAt: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        state = c.value("state", SecurityReach.unknown); basis = c.optional("basis"); note = c.optional("note"); files = c.value("files", [String]()); checkedAt = c.optional("checked_at")
    }
    /// The chip on a row. A finding with no answer has no chip.
    var chip: String? { switch state { case .used: "Used"; case .notUsed: "Not used"; case .unknown: nil } }
    var headline: String { switch state { case .used: "Used in your code"; case .notUsed: "Installed, not used"; case .unknown: "Could not tell" } }
    var basisLabel: String? { switch basis { case "static": "Checked by text search"; case "ai": "Checked by AI"; default: nil } }
}
/// A pull request that fixes a finding. The contract does not carry it yet. It reads a link or an object with a link.
struct SecurityFixPR: Decodable, Equatable {
    var url: URL
    var number: Int?
    init?(url: URL?, number: Int? = nil) { guard let url, url.scheme == "https" || url.scheme == "http" else { return nil }; self.url = url; self.number = number }
    init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self), let made = SecurityFixPR(url: URL(string: text)) { self = made; return }
        let c = try securityContainer(decoder)
        guard let made = SecurityFixPR(url: (c.optional("url") as String?).flatMap { URL(string: $0) }, number: c.optional("number")) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No link")) }
        self = made
    }
}
struct SecurityExcerptLine: Decodable, Equatable, Identifiable {
    var line = 0, text = "", hit = false
    var id: Int { line }
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        line = c.value("line", 0); text = c.value("text", ""); hit = c.value("hit", false)
    }
}
struct SecurityTraceStep: Decodable, Equatable {
    var file = "", line = 0, note = ""
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        file = c.value("file", ""); line = c.value("line", 0); note = c.value("note", "")
    }
}
struct SecurityEvent: Decodable, Equatable {
    var at = "", kind = "", by: String?, note: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        at = c.value("at", ""); kind = c.value("kind", ""); by = c.optional("by"); note = c.optional("note")
    }
}
/// A finding. The list gives the summary fields. The one finding adds the detail fields.
struct SecurityFinding: Decodable, Equatable, Identifiable {
    var id = "", repoId = "", repoName = ""
    var kind = SecurityFindingKind.other
    var severity = SecuritySeverity.other
    var title = ""
    var cwe: String?, file: String?, startLine: Int?, endLine: Int?
    var state = SecurityFindingState.open
    var verdict = SecurityVerdict.confirmed
    var snoozedUntil: String?
    var component: SecurityComponent?
    var advisory: SecurityAdvisory?
    var reachability: SecurityReachability?
    var firstSeen = "", lastSeen = ""
    var fixPR: SecurityFixPR?
    /// The server, host or supplier of a finding that has no repository.
    var assetName: String?
    var detail: String?
    var exploited = false
    /// The threat that this finding is a part of. Only the detail has it.
    var threatID: String?, threatTitle: String?
    /// True for a finding about the software of a server.
    var hasServerPackage = false
    // Detail
    var excerpt: [SecurityExcerptLine] = []
    var trace: [SecurityTraceStep] = []
    var source: String?, sink: String?, exploit: String?, fix: String?, verifierNote: String?
    var stateReason: String?, stateBy: String?
    var events: [SecurityEvent] = []
    var gitURL: URL?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        id = c.value("id", ""); repoId = c.value("repo_id", ""); repoName = c.value("repo_name", ""); kind = c.value("kind", SecurityFindingKind.other)
        severity = c.value("severity", SecuritySeverity.other); title = c.value("title", "")
        cwe = c.optional("cwe"); file = c.optional("file"); startLine = c.optional("start_line"); endLine = c.optional("end_line")
        state = c.value("state", SecurityFindingState.open); verdict = c.value("verdict", SecurityVerdict.confirmed); snoozedUntil = c.optional("snoozed_until")
        component = c.optional("component"); advisory = c.optional("advisory"); reachability = c.optional("reachability")
        firstSeen = c.value("first_seen", ""); lastSeen = c.value("last_seen", "")
        fixPR = c.optional("fix_pr")
        let asset: CSJSON? = c.optional("asset"); assetName = asset?["name"].string; detail = c.optional("detail"); exploited = c.value("exploited", false)
        let threat: CSJSON? = c.optional("threat"); threatID = threat?["id"].string; threatTitle = threat?["title"].string
        let package: CSJSON? = c.optional("package"); hasServerPackage = package?["name"].string != nil
        excerpt = c.value("excerpt", [SecurityExcerptLine]()); trace = c.value("trace", [SecurityTraceStep]())
        source = c.optional("source"); sink = c.optional("sink"); exploit = c.optional("exploit"); fix = c.optional("fix"); verifierNote = c.optional("verifier_note")
        stateReason = c.optional("state_reason"); stateBy = c.optional("state_by"); events = c.value("events", [SecurityEvent]())
        gitURL = (c.optional("git_url") as String?).flatMap { URL(string: $0) }.flatMap { $0.scheme == "https" ? $0 : nil }
    }
    var confirmed: Bool { verdict == .confirmed }
    /// "src/app.js:5", the file alone, or the package for a finding with no file.
    var location: String {
        if let file, !file.isEmpty { return startLine.map { "\(file):\($0)" } ?? file }
        if let component { return "\(component.name) \(component.version)".trimmingCharacters(in: .whitespaces) }
        return ""
    }
    /// "api · src/app.js:5"
    var whereLine: String { [assetName ?? repoName, location].filter { !$0.isEmpty }.joined(separator: " · ") }
    var first: Date? { SecurityTime.parse(firstSeen) }
    var snoozedDate: Date? { SecurityTime.parse(snoozedUntil) }
    /// True for a finding the scan found in code that the project does not use.
    var notUsed: Bool { reachability?.state == .notUsed }
}
struct SecurityFindingPage: Decodable, Equatable {
    var findings: [SecurityFinding] = []
    var nextCursor: String?
    var counts = SecurityTotals()
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        findings = c.value("findings", [SecurityFinding]()); counts = c.value("counts", SecurityTotals())
        // The cursor is text. An older build may send a number.
        if let text: String = c.optional("next_cursor") { nextCursor = text } else if let number: Int = c.optional("next_cursor") { nextCursor = String(number) }
    }
}
/// What the list asks for. State is open unless a person picks another.
struct SecurityFilter: Equatable {
    var repo: String?, kind: String?, severity: String?, verdict: String?, reachability: String?
    var state = "open"
    var query = ""
    var items: [URLQueryItem] {
        var list = [URLQueryItem(name: "state", value: state)]
        for (name, value) in [("repo", repo), ("kind", kind), ("severity", severity), ("verdict", verdict), ("reachability", reachability)] { if let value, !value.isEmpty { list.append(URLQueryItem(name: name, value: value)) } }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { list.append(URLQueryItem(name: "q", value: text)) }
        return list
    }
}
struct SecurityFix: Decodable, Equatable {
    var diff = "", note: String?, costCents = 0.0
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        diff = c.value("diff", ""); note = c.optional("note"); costCents = c.number("cost_cents")
    }
}

// MARK: Dependencies

struct SecurityAdvisoryRow: Decodable, Equatable, Identifiable {
    var findingId = "", repoId = "", repoName = "", package = "", ecosystem = "", version = "", fixedVersion: String?
    var advisoryId = "", aliases: [String] = []
    var severity = SecuritySeverity.other
    var kev = false, epss: Double?, direct = false
    var reachability: SecurityReachability?
    var id: String { findingId }
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        findingId = c.value("finding_id", ""); repoId = c.value("repo_id", ""); repoName = c.value("repo_name", ""); package = c.value("package", ""); ecosystem = c.value("ecosystem", "")
        version = c.value("version", ""); fixedVersion = c.optional("fixed_version"); advisoryId = c.value("advisory_id", ""); aliases = c.value("aliases", [String]())
        severity = c.value("severity", SecuritySeverity.other); kev = c.value("kev", false); epss = c.optional("epss"); direct = c.value("direct", false); reachability = c.optional("reachability")
    }
    /// The first alias that is a CVE, else the advisory id.
    var label: String { aliases.first { $0.hasPrefix("CVE-") } ?? advisoryId }
}
struct SecurityUpdateRow: Decodable, Equatable, Identifiable {
    var repoId = "", package = "", ecosystem = "", current = "", newestInRange: String?, newest: String?, removes: [String] = [], tooNew = false, direct = false
    var id: String { repoId + "/" + ecosystem + "/" + package }
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        repoId = c.value("repo_id", ""); package = c.value("package", ""); ecosystem = c.value("ecosystem", ""); current = c.value("current", "")
        newestInRange = c.optional("newest_in_range"); newest = c.optional("newest"); removes = c.value("removes", [String]()); tooNew = c.value("too_new", false); direct = c.value("direct", false)
    }
}
struct SecurityDependencies: Decodable, Equatable {
    var advisories: [SecurityAdvisoryRow] = [], updates: [SecurityUpdateRow] = []
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        advisories = c.value("advisories", [SecurityAdvisoryRow]()); updates = c.value("updates", [SecurityUpdateRow]())
    }
}

// MARK: Providers and settings

struct SecurityProvider: Decodable, Equatable, Identifiable {
    var id = "", kind = "", name = "", baseURL = "", keyHint = "", triageModel = "", reviewModel = ""
    var zdr = false, batchSupported = false, batch = false
    var retentionNote = ""
    var qualityWarning: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        id = c.value("id", ""); kind = c.value("kind", ""); name = c.value("name", ""); baseURL = c.value("base_url", ""); keyHint = c.value("key_hint", "")
        triageModel = c.value("triage_model", ""); reviewModel = c.value("review_model", ""); zdr = c.value("zdr", false)
        batchSupported = c.value("batch_supported", false); batch = c.value("batch", false); retentionNote = c.value("retention_note", "")
        struct Quality: Decodable { var warning: String?
            init(from decoder: Decoder) throws { warning = try securityContainer(decoder).optional("warning") } }
        qualityWarning = (c.optional("quality") as Quality?)?.warning
    }
}
struct SecurityProviderKind: Decodable, Equatable, Identifiable {
    var kind = "", name = "", retentionNote = "", defaultTriageModel = "", defaultReviewModel = ""
    var id: String { kind }
    /// Claude, OpenAI and Gemini offer a batch API.
    var batchSupported: Bool { ["anthropic", "openai", "gemini"].contains(kind) }
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        kind = c.value("kind", ""); name = c.value("name", ""); retentionNote = c.value("retention_note", "")
        defaultTriageModel = c.value("default_triage_model", ""); defaultReviewModel = c.value("default_review_model", "")
    }
}
struct SecurityProviderList: Decodable, Equatable {
    var providers: [SecurityProvider] = [], kinds: [SecurityProviderKind] = []
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        providers = c.value("providers", [SecurityProvider]()); kinds = c.value("kinds", [SecurityProviderKind]())
    }
    /// A repository can run at half price when its server has one provider that offers batch.
    var offersBatch: Bool { providers.contains { $0.batchSupported && $0.batch } }
}
struct SecurityProviderTest: Decodable, Equatable {
    var ok = false, model: String?, latencyMs: Double?, retentionNote: String?, error: String?
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        ok = c.value("ok", false); model = c.optional("model"); latencyMs = c.optional("latency_ms"); retentionNote = c.optional("retention_note"); error = c.optional("error")
    }
}
struct SecuritySettings: Decodable, Equatable {
    var scanCents = 0.0, repoMonthCents = 0.0, workspaceMonthCents = 0.0
    var criticalPush = true, secretPush = true, pageOncall = false, scanFailedInbox = true
    var digest = "off"
    var watchMinutes = 5
    var fullScan = "manual"
    init() {}
    init(from decoder: Decoder) throws {
        let c = try securityContainer(decoder)
        struct Budgets: Decodable { var scan = 0.0, repo = 0.0, workspace = 0.0
            init(from decoder: Decoder) throws { let c = try securityContainer(decoder); scan = c.number("scan_cents"); repo = c.number("repo_month_cents"); workspace = c.number("workspace_month_cents") } }
        struct Alerts: Decodable { var critical = true, secret = true, page = false, failed = true, digest = "off"
            init(from decoder: Decoder) throws {
                let c = try securityContainer(decoder)
                critical = c.value("critical_push", true); secret = c.value("secret_push", true); page = c.value("page_oncall", false); failed = c.value("scan_failed_inbox", true); digest = c.value("digest", "off")
            } }
        if let budgets: Budgets = c.optional("budgets") { scanCents = budgets.scan; repoMonthCents = budgets.repo; workspaceMonthCents = budgets.workspace }
        if let alerts: Alerts = c.optional("alerts") { criticalPush = alerts.critical; secretPush = alerts.secret; pageOncall = alerts.page; scanFailedInbox = alerts.failed; digest = alerts.digest }
        watchMinutes = c.value("watch_minutes", 5); fullScan = c.value("full_scan", "manual")
    }
    /// The body of a settings change. The web console sends the whole section, so this does too.
    var budgetsBody: [String: Any] { ["budgets": ["scan_cents": scanCents, "repo_month_cents": repoMonthCents, "workspace_month_cents": workspaceMonthCents]] }
    var alertsBody: [String: Any] { ["alerts": ["critical_push": criticalPush, "secret_push": secretPush, "page_oncall": pageOncall, "scan_failed_inbox": scanFailedInbox, "digest": digest]] }
}

// MARK: Client

private struct SecurityRepoReply: Decodable { var repo: SecurityRepo }
private struct SecurityReposReply: Decodable { var repos: [SecurityRepo] }
private struct SecurityScanReply: Decodable { var scan: SecurityScan }
private struct SecurityScansReply: Decodable { var scans: [SecurityScan] }
private struct SecurityFindingReply: Decodable { var finding: SecurityFinding }
private struct SecurityProviderReply: Decodable { var provider: SecurityProvider }
private struct SecurityPromptReply: Decodable { var prompt: String }
/// A reply the app does not read: `{deleted:true}` or a summary. It only has to be valid JSON.
private struct SecurityAck: Decodable { init(from decoder: Decoder) throws {} }

/// A repository the person adds. The secret is write-only: the server never sends it back.
struct SecurityRepoDraft {
    var name = "", url = "", auth = SecurityAuth.token, secret = "", branch = "", schedule = SecuritySchedule.manual, aiEnabled = true, confirmRights = false
    var isValid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && !url.trimmingCharacters(in: .whitespaces).isEmpty && confirmRights }
    var body: [String: Any] {
        var body: [String: Any] = ["name": name.trimmingCharacters(in: .whitespaces), "url": url.trimmingCharacters(in: .whitespaces), "auth_kind": auth.rawValue,
                                   "schedule": schedule.rawValue, "ai_enabled": aiEnabled, "confirm_rights": confirmRights]
        let branch = branch.trimmingCharacters(in: .whitespaces)
        if !branch.isEmpty { body["default_branch"] = branch }
        if auth != .local, !secret.isEmpty { body["secret"] = secret }
        return body
    }
}

extension MonitorBotClient {
    private func security<T: Decodable>(_ route: String, method: String = "GET", query: [URLQueryItem] = [], values: [String: Any]? = nil) async throws -> T {
        var path = "security" + (route.isEmpty ? "" : "/" + route)
        if !query.isEmpty {
            var components = URLComponents(); components.queryItems = query
            if let text = components.percentEncodedQuery, !text.isEmpty { path += "?" + text }
        }
        let body = try values.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await request(path, method: method, body: body)
    }
    private static func part(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id }

    /// What this token may do. Security reads it on its own, so a server without on-call or a failed snapshot does not hide the controls.
    func macSecurityScopes() async throws -> Set<String> { let status: MonitorBotStatus = try await request("status"); return Set(status.scopes) }
    func macSecurityOverview() async throws -> SecurityOverview { try await security("") }
    func macSecurityRepos() async throws -> [SecurityRepo] { let reply: SecurityReposReply = try await security("repos"); return reply.repos }
    func macSecurityAddRepo(_ draft: SecurityRepoDraft) async throws -> SecurityRepo { let reply: SecurityRepoReply = try await security("repos", method: "POST", values: draft.body); return reply.repo }
    func macSecurityEditRepo(_ id: String, _ changes: [String: Any]) async throws -> SecurityRepo {
        let reply: SecurityRepoReply = try await security("repos/" + Self.part(id), method: "PATCH", values: changes); return reply.repo
    }
    /// Removes the repository and its findings, or with `checkoutOnly` only the copy of the code on the server.
    func macSecurityDeleteRepo(_ id: String, checkoutOnly: Bool = false) async throws {
        let _: SecurityAck = try await security("repos/" + Self.part(id), method: "DELETE", query: checkoutOnly ? [URLQueryItem(name: "checkout", value: "only")] : [])
    }
    func macSecurityEstimate(_ repo: String) async throws -> SecurityEstimate { try await security("repos/" + Self.part(repo) + "/estimate") }
    /// `kind` is full, incremental or advisory. `batch` runs the AI steps at half price and waits at the provider.
    func macSecurityStartScan(_ repo: String, kind: String = "full", batch: Bool = false) async throws -> SecurityScan {
        let reply: SecurityScanReply = try await security("repos/" + Self.part(repo) + "/scans", method: "POST", values: ["kind": kind, "batch": batch]); return reply.scan
    }
    func macSecurityStopScan(_ id: String) async throws -> SecurityScan { let reply: SecurityScanReply = try await security("scans/" + Self.part(id), method: "DELETE"); return reply.scan }
    func macSecurityScans(repo: String? = nil, state: String? = nil, limit: Int = 20) async throws -> [SecurityScan] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let repo { items.append(URLQueryItem(name: "repo", value: repo)) }
        if let state { items.append(URLQueryItem(name: "state", value: state)) }
        let reply: SecurityScansReply = try await security("scans", query: items); return reply.scans
    }
    /// One page of findings. Pass the cursor of the last page for the next one.
    func macSecurityFindings(_ filter: SecurityFilter, cursor: String? = nil, limit: Int = 100) async throws -> SecurityFindingPage {
        var items = filter.items + [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await security("findings", query: items)
    }
    func macSecurityFinding(_ id: String) async throws -> SecurityFinding { let reply: SecurityFindingReply = try await security("findings/" + Self.part(id)); return reply.finding }
    /// The server needs a reason to dismiss. The web console sends "<chip>: <note>".
    func macSecurityDismiss(_ id: String, reason: String) async throws -> SecurityFinding {
        let reply: SecurityFindingReply = try await security("findings/" + Self.part(id), method: "PATCH", values: ["state": "dismissed", "reason": reason]); return reply.finding
    }
    /// Without a date the finding stays quiet until the problem is fixed.
    func macSecuritySnooze(_ id: String, until: Date?) async throws -> SecurityFinding {
        let reply: SecurityFindingReply = try await security("findings/" + Self.part(id), method: "PATCH", values: ["state": "snoozed", "snoozed_until": until.map { SecurityTime.text($0) as Any } ?? NSNull()]); return reply.finding
    }
    func macSecurityReopen(_ id: String) async throws -> SecurityFinding {
        let reply: SecurityFindingReply = try await security("findings/" + Self.part(id), method: "PATCH", values: ["state": "open"]); return reply.finding
    }
    /// Asks the AI provider for a patch. It costs tokens.
    func macSecurityWriteFix(_ id: String) async throws -> SecurityFix { try await security("findings/" + Self.part(id) + "/fix", method: "POST", values: [:]) }
    /// The hand-off text for an agent. The server also notes on the finding that it went to an agent.
    func macSecurityAgentPrompt(_ id: String) async throws -> String { let reply: SecurityPromptReply = try await security("findings/" + Self.part(id) + "/agent", method: "POST", values: [:]); return reply.prompt }
    func macSecurityDependencies(repo: String? = nil) async throws -> SecurityDependencies { try await security("dependencies", query: repo.map { [URLQueryItem(name: "repo", value: $0)] } ?? []) }
    func macSecurityProviders() async throws -> SecurityProviderList { try await security("providers") }
    func macSecurityAddProvider(kind: String, key: String, batch: Bool?) async throws -> SecurityProvider {
        var values: [String: Any] = ["kind": kind, "key": key]
        if let batch { values["batch"] = batch }
        let reply: SecurityProviderReply = try await security("providers", method: "POST", values: values); return reply.provider
    }
    func macSecurityPatchProvider(_ id: String, _ changes: [String: Any]) async throws -> SecurityProvider {
        let reply: SecurityProviderReply = try await security("providers/" + Self.part(id), method: "PATCH", values: changes); return reply.provider
    }
    func macSecurityTestProvider(_ id: String) async throws -> SecurityProviderTest { try await security("providers/" + Self.part(id) + "/test", method: "POST", values: [:]) }
    func macSecurityDeleteProvider(_ id: String) async throws { let _: SecurityAck = try await security("providers/" + Self.part(id), method: "DELETE") }
    func macSecuritySettings() async throws -> SecuritySettings { try await security("settings") }
    func macSecurityUpdateSettings(_ changes: [String: Any]) async throws -> SecuritySettings { try await security("settings", method: "PATCH", values: changes) }
}

/// A tap on a Security push. The payload names the event (`security.finding`, `security.scan`, `security.digest`, `security.response`)
/// and may carry a finding id, or a response id with its state. Nothing else is read from it.
struct SecurityPushTarget: Equatable {
    var finding: String?
    var response: String? = nil
    var state: String? = nil

    static func parse(_ userInfo: [AnyHashable: Any]) -> SecurityPushTarget? {
        func text(_ keys: [String]) -> String? { keys.lazy.compactMap { userInfo[$0] as? String }.first { !$0.isEmpty } }
        let event = text(["event", "eventName", "event_name", "type"]) ?? ((userInfo["aps"] as? [String: Any])?["category"] as? String) ?? ""
        guard event.hasPrefix("security.") || event == "CS_SECURITY" else { return nil }
        let id = text(["findingId", "finding_id"]).flatMap { $0.range(of: "^[a-z0-9][a-z0-9-]{0,80}$", options: .regularExpression) != nil ? $0 : nil }
        let response = CSWork.safeID(text(["responseId", "response_id"]))
        let state = text(["state"]).flatMap { $0.range(of: "^[a-z]{1,20}$", options: .regularExpression) != nil ? $0 : nil }
        return SecurityPushTarget(finding: id, response: response, state: response == nil ? nil : state)
    }
}
