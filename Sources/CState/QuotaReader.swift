import Foundation

// Asks the person's own `claude` and `codex` commands for their limits. It uses no tokens, and cState never sees a sign-in.

/// An extra reset that Codex gave, to use before a date.
struct BankedReset: Codable, Equatable, Identifiable { let id: String, title: String; let expires: Date? }
/// What Claude charges after a limit, when the person allowed it.
struct ExtraUsage: Codable, Equatable { let used: Double, limit: Double?, currency: String }

struct QuotaReading: Equatable {
    var at = Date()
    var agent: String
    var quotas: [QuotaSample] = []
    var credits: Double?
    var plan = ""
    var banked: [BankedReset] = []
    var extra: ExtraUsage?
}

enum QuotaReader {
    enum Failure: LocalizedError {
        case missing(String), noAnswer(String), signedOut(String), changed(String)
        var errorDescription: String? {
            switch self {
            case .missing(let name): "The \(name) command is not on this Mac."
            case .noAnswer(let name): "\(name) did not say what its limits are. cState asks again later."
            case .signedOut(let name): "\(name) is not signed in with a plan, so it has no limits to show."
            case .changed(let name): "\(name) changed how it reports its limits. An update of cState can fix it."
            }
        }
    }

    static func read(_ agent: String) throws -> QuotaReading { try agent == "codex" ? codex() : claude() }

    // MARK: Codex

    /// The server that the Codex apps use too. It answers in about a second.
    private static func codex() throws -> QuotaReading {
        guard CStateAgentLauncher.canStart, let program = CStateAgentLauncher.executable("codex") else { throw Failure.missing("codex") }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        let input = ["{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"cstate\",\"title\":\"cState\",\"version\":\"\(version)\"}}}",
                     "{\"method\":\"initialized\"}", "{\"id\":2,\"method\":\"account/rateLimits/read\"}"].joined(separator: "\n") + "\n"
        let answer = try run(program, ["app-server"], input: input, seconds: 20) { ($0["id"] as? NSNumber)?.intValue == 2 }
        guard let answer else { throw Failure.noAnswer("Codex") }
        guard let result = answer["result"] as? [String: Any] else { throw Failure.signedOut("Codex") }
        return try codex(result)
    }

    static func codex(_ result: [String: Any], at: Date = Date()) throws -> QuotaReading {
        var reading = QuotaReading(at: at, agent: "codex")
        let account = CodexUsageParser.account(result["accountId"] as? String)
        let all = result["rateLimitsByLimitId"] as? [String: Any] ?? [:]
        let limits = all.isEmpty ? [result["rateLimits"]].compactMap { $0 as? [String: Any] } : all.values.compactMap { $0 as? [String: Any] }
        guard !limits.isEmpty else { throw Failure.changed("Codex") }
        for limit in limits {
            let id = limit["limitId"] as? String ?? "codex", plan = limit["planType"] as? String ?? ""
            if reading.plan.isEmpty || id == "codex" { reading.plan = plan }
            for part in ["primary", "secondary"] {
                guard let window = limit[part] as? [String: Any], let used = (window["usedPercent"] as? NSNumber)?.doubleValue else { continue }
                let minutes = UsageLogs.int(window["windowDurationMins"])
                reading.quotas.append(QuotaSample(at: at, agent: "codex", account: account, limit: CodexUsageParser.limit(id, minutes: minutes), scope: limit["limitName"] as? String ?? "", minutes: minutes, used: used,
                                                  resets: (window["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }, plan: plan))
            }
            if let credits = limit["credits"] as? [String: Any], credits["hasCredits"] as? Bool == true, credits["unlimited"] as? Bool != true, let balance = credits["balance"], let value = Double("\(balance)") { reading.credits = value }
        }
        let banked = (result["rateLimitResetCredits"] as? [String: Any])?["credits"] as? [[String: Any]] ?? []
        reading.banked = banked.compactMap { item in
            guard let id = item["id"] as? String, ["available", "active", "granted"].contains((item["status"] as? String ?? "available").lowercased()) else { return nil }
            let expires = (item["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? UsageLogs.date(item["expiresAt"])
            return BankedReset(id: id, title: item["title"] as? String ?? "Extra reset", expires: expires)
        }
        return reading
    }

    // MARK: Claude

    /// `/usage` in Claude Code. It takes 10 to 15 seconds, saves no chat and runs no hooks.
    private static func claude() throws -> QuotaReading {
        guard CStateAgentLauncher.canStart, let program = CStateAgentLauncher.executable("claude") else { throw Failure.missing("claude") }
        let arguments = ["-p", "/usage", "--output-format", "stream-json", "--verbose", "--no-session-persistence", "--strict-mcp-config", "--settings", "{\"disableAllHooks\":true}"]
        guard let answer = try run(program, arguments, input: nil, seconds: 75, until: { $0["usage_report"] != nil || $0["type"] as? String == "result" }) else { throw Failure.noAnswer("Claude Code") }
        guard let report = answer["usage_report"] as? [String: Any] else { throw Failure.changed("Claude Code") }
        var reading = try claude(report)
        // Only the name of the plan is read from this answer.
        if let account = try? run(program, ["auth", "status"], input: nil, seconds: 20, whole: true, until: { _ in true }) {
            reading.plan = account["planTier"] as? String ?? account["subscriptionType"] as? String ?? ""
            reading.quotas = reading.quotas.map { var sample = $0; sample.plan = reading.plan; return sample }
        }
        return reading
    }

    static func claude(_ report: [String: Any], at: Date = Date()) throws -> QuotaReading {
        var reading = QuotaReading(at: at, agent: "claude-code")
        // Without a plan, for example with an API key, there is nothing here.
        guard let limits = report["rate_limits"] as? [String: Any] else { throw Failure.signedOut("Claude Code") }
        guard let list = limits["limits"] as? [[String: Any]] else { throw Failure.changed("Claude Code") }
        for limit in list {
            guard let kind = limit["kind"] as? String, let used = (limit["percent"] as? NSNumber)?.doubleValue else { continue }
            let scope = limit["scope"] as? [String: Any], name = (scope?["model"] as? [String: Any])?["display_name"] as? String ?? scope?["surface"] as? String ?? ""
            // The answer names the kind of a limit, not its length.
            let minutes = kind == "session" ? 300 : kind.hasPrefix("weekly") ? 10_080 : 0
            reading.quotas.append(QuotaSample(at: at, agent: "claude-code", account: "", limit: name.isEmpty ? kind : kind + "." + name.lowercased(), scope: name, minutes: minutes, used: used, resets: UsageLogs.date(limit["resets_at"]), plan: ""))
        }
        if let extra = limits["extra_usage"] as? [String: Any], extra["is_enabled"] as? Bool == true, let used = (extra["used_credits"] as? NSNumber)?.doubleValue {
            reading.extra = ExtraUsage(used: used / 100, limit: (extra["monthly_limit"] as? NSNumber).map { $0.doubleValue / 100 }, currency: extra["currency"] as? String ?? "USD")
        }
        return reading
    }

    // MARK: Programs

    /// Runs a program until one of its lines is the answer, it ends, or the time is over. `whole` reads all of the output as one object.
    private static func run(_ program: URL, _ arguments: [String], input: String?, seconds: TimeInterval, whole: Bool = false, until: @escaping ([String: Any]) -> Bool) throws -> [String: Any]? {
        let process = Process(), output = Pipe(), entry = Pipe(), done = DispatchSemaphore(value: 0), lock = NSLock()
        var held = Data(), answer: [String: Any]?, isOver = false
        process.executableURL = program; process.arguments = arguments; process.environment = AgentCommand.environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardOutput = output; process.standardError = FileHandle.nullDevice
        process.standardInput = input == nil ? FileHandle.nullDevice : entry
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            lock.lock(); defer { lock.unlock() }
            guard !isOver else { return }
            held.append(data)
            if whole {
                if data.isEmpty { answer = (try? JSONSerialization.jsonObject(with: held)) as? [String: Any]; isOver = true; done.signal() }
                return
            }
            while let end = held.firstIndex(of: 0x0A) {
                let line = held.subdata(in: held.startIndex..<end)
                held.removeSubrange(held.startIndex...end)
                if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], until(object) { answer = object; isOver = true; done.signal(); return }
            }
            if data.isEmpty { isOver = true; done.signal() }
        }
        try process.run()
        let pid = process.processIdentifier
        AgentOwnPrograms.shared.add(pid)
        if let input {
            // A program that ended at once must not end cState too.
            _ = fcntl(entry.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? entry.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        }
        _ = done.wait(timeout: .now() + seconds)
        output.fileHandleForReading.readabilityHandler = nil
        if input != nil { try? entry.fileHandleForWriting.close() }
        if process.isRunning { process.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
            if process.isRunning { kill(pid, SIGKILL) }
            AgentOwnPrograms.shared.remove(pid)
        }
        lock.lock(); defer { lock.unlock() }
        isOver = true
        return answer
    }
}
