import Foundation

/// Answers every request from a table, so the Security client runs with no server. It records what it was asked.
final class SecurityStub: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var seen: [(method: String, path: String, body: String)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let path = url.path.replacingOccurrences(of: "/v1/", with: "") + (url.query.map { "?" + $0 } ?? "")
        var body = ""
        if let data = request.httpBody ?? request.httpBodyStream.flatMap({ stream -> Data in
            stream.open(); defer { stream.close() }
            var out = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; out.append(buffer, count: n) }
            return out
        }) { body = String(data: data, encoding: .utf8) ?? "" }
        Self.seen.append((request.httpMethod ?? "GET", path, body))
        let key = (request.httpMethod ?? "GET") + " " + path
        let (status, text) = Self.routes[key] ?? (404, #"{"error":"Endpoint not found."}"#)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct SecurityDecodeAcceptance {
    static func decode<T: Decodable>(_ text: String, _ type: T.Type = T.self) -> T { try! JSONDecoder().decode(type, from: Data(text.utf8)) }

    static func main() async throws {
        // Overview: counts, a batch scan that waits, the AI block, an unknown field.
        let overview = decode(#"""
        {"enabled":true,"repos":1,"counts":{"open":{"critical":1,"high":3,"medium":0,"low":2,"info":0},"unconfirmed":1,"dismissed":2,"snoozed":1,"fixed":4},
         "running":[{"id":"scan-1","repo_id":"app","repo_name":"app","kind":"full","state":"waiting","step":"mapping","mode":"batch",
                     "waiting":{"step":"mapping","requests":42,"submitted_at":"2026-12-15T17:55:59.056Z","next_check_at":"2026-12-15T18:00:00Z","checked_at":null},
                     "started_at":"2026-12-15T17:55:00Z","future_field":{"a":1}}],
         "spend":{"month_cents":4,"cap_cents":10000},"ai":{"configured":true,"providers":1},"tools":{"semgrep":false},"last_watch_at":"2026-12-15T17:00:00Z","something_new":true}
        """#, SecurityOverview.self)
        precondition(overview.enabled && overview.repos == 1 && overview.counts.open.attention == 4 && overview.counts.open.total == 6)
        precondition(overview.counts.unconfirmed == 1 && overview.counts.snoozed == 1 && overview.counts.fixed == 4)
        precondition(overview.aiConfigured && overview.providers == 1 && overview.lastWatchAt != nil)
        let scan = overview.running[0]
        precondition(scan.batch && scan.waiting && scan.isActive && scan.state == .waiting && scan.waitingFor?.nextCheck != nil)
        precondition(scan.progressLine == "Waiting for the AI provider for app")
        precondition(overview.scanLine == scan.progressLine)

        // Security off: the server says so and sends no lists.
        let off = decode(#"{"enabled":false,"message":"Security is off."}"#, SecurityOverview.self)
        precondition(!off.enabled && off.message == "Security is off." && off.repos == 0 && off.running.isEmpty && off.counts.open.total == 0)
        let bare = decode("{}", SecurityOverview.self)
        precondition(!bare.enabled && bare.counts.open.attention == 0)

        // A live scan with counts, a pull request scan, and a kind and a state nobody has seen.
        let live = decode(#"{"id":"s2","repo_id":"app","repo_name":"api","kind":"full","state":"hunting","mode":"live","done_units":14,"total_units":60,"started_at":"2026-12-15T10:00:00Z"}"#, SecurityScan.self)
        precondition(!live.batch && !live.waiting && live.isActive && live.progressLine == "Scanning api, 14 of 60" && abs((live.fraction ?? 0) - 14.0 / 60.0) < 0.0001)
        let pr = decode(#"{"id":"s3","repo_id":"app","repo_name":"api","kind":"pr","state":"done","ended_at":"2026-12-15T10:05:00Z","counts":{"opened":2,"fixed":1,"refuted":0}}"#, SecurityScan.self)
        precondition(pr.isPullRequest && pr.kindLabel == "Pull request" && !pr.isActive && pr.opened == 2 && pr.fixed == 1 && pr.state.ended)
        let odd = decode(#"{"id":"s4","kind":"nightly","state":"reticulating","end_reason":"budget"}"#, SecurityScan.self)
        precondition(odd.kind == "nightly" && odd.kindLabel == "Nightly" && odd.state == .other && odd.endNote == "Stopped at the budget. It kept what it confirmed.")
        precondition(decode(#"{"id":"s5","state":"failed","error":"Clone failed."}"#, SecurityScan.self).endNote == "Clone failed.")

        // Findings: reachability, fix_pr as a link and as an object, odd values, a number for the cursor.
        let page = decode(#"""
        {"findings":[
          {"id":"f1","repo_id":"app","repo_name":"app","kind":"advisory","severity":"high","title":"lodash 4.17.15: Command injection in lodash","file":"package-lock.json","state":"open","verdict":"confirmed",
           "component":{"ecosystem":"npm","name":"lodash","version":"4.17.15","direct":true,"fixed_version":"4.17.21"},
           "reachability":{"state":"not_used","basis":"static","note":"Nothing names this package.","files":[],"checked_at":"2026-12-15T17:55:50Z"},
           "first_seen":"2026-12-15T17:55:00Z","last_seen":"2026-12-15T17:55:00Z","fix_pr":"https://github.com/acme/app/pull/12"},
          {"id":"f2","repo_id":"app","repo_name":"app","kind":"pattern","severity":"critical","title":"SQL built from a template string","file":"src/app.js","start_line":5,"end_line":5,"cwe":"CWE-89","state":"open",
           "reachability":{"state":"used","basis":"ai","files":["src/app.js"]},"fix_pr":{"url":"https://github.com/acme/app/pull/13","number":13},
           "excerpt":[{"line":4,"text":"app.get('/user', (req, res) => {","hit":false},{"line":5,"text":"  db.query(`SELECT * FROM users WHERE id = ${req.query.id}`);","hit":true}],
           "trace":[{"file":"src/app.js","line":5,"note":"Value goes to the query."}],"events":[{"at":"2026-12-15T17:55:00Z","kind":"found","by":"scan"}],"git_url":"https://github.com/acme/app/blob/main/src/app.js#L5"},
          {"id":"f3","repo_id":"app","repo_name":"app","kind":"telepathy","severity":"catastrophic","title":"Future kind","state":"parked","verdict":"maybe","fix_pr":"not a link","git_url":"javascript:alert(1)"}
        ],"next_cursor":120,"counts":{"open":{"critical":1,"high":1,"medium":0,"low":0,"info":0}}}
        """#, SecurityFindingPage.self)
        precondition(page.findings.count == 3 && page.nextCursor == "120" && page.counts.open.total == 2)
        let lodash = page.findings[0]
        precondition(lodash.notUsed && lodash.reachability?.chip == "Not used" && lodash.reachability?.basisLabel == "Checked by text search" && lodash.reachability?.headline == "Installed, not used")
        precondition(lodash.location == "package-lock.json" && lodash.whereLine == "app, package-lock.json" && lodash.component?.fixedVersion == "4.17.21")
        precondition(lodash.fixPR?.url.absoluteString == "https://github.com/acme/app/pull/12" && lodash.fixPR?.number == nil)
        let sql = page.findings[1]
        precondition(sql.severity == .critical && sql.kind == .pattern && sql.location == "src/app.js:5" && sql.reachability?.state == .used && sql.reachability?.basisLabel == "Checked by AI")
        precondition(sql.fixPR?.number == 13 && sql.excerpt.count == 2 && sql.excerpt[1].hit && sql.trace.count == 1 && sql.events.count == 1)
        precondition(sql.gitURL?.host == "github.com")
        let future = page.findings[2]
        precondition(future.severity == .other && future.kind == .other && future.state == .other && future.verdict == .other)
        precondition(future.fixPR == nil && future.gitURL == nil)
        precondition(decode(#"{"findings":[],"next_cursor":"abc"}"#, SecurityFindingPage.self).nextCursor == "abc")
        precondition(decode(#"{"findings":[{"id":"x"}]}"#, SecurityFindingPage.self).findings[0].title.isEmpty)

        // Filter becomes a query.
        var filter = SecurityFilter(); filter.repo = "app"; filter.kind = "advisory"; filter.query = "  lodash "; filter.reachability = "used"
        precondition(filter.items.map { $0.name + "=" + ($0.value ?? "") } == ["state=open", "repo=app", "kind=advisory", "reachability=used", "q=lodash"])

        // Dependencies, with a list of packages a change removes.
        let deps = decode(#"""
        {"advisories":[{"finding_id":"f1","repo_id":"app","repo_name":"app","package":"lodash","ecosystem":"npm","version":"4.17.15","fixed_version":"4.17.21","advisory_id":"GHSA-xxxx","aliases":["GHSA-xxxx","CVE-2021-23337"],
                         "severity":"high","kev":true,"epss":0.0123,"direct":true,"reachability":{"state":"not_used","basis":"static"}}],
         "updates":[{"repo_id":"app","package":"express","ecosystem":"npm","current":"4.17.1","newest_in_range":"4.21.2","newest":"5.1.0","removes":["qs","body-parser"],"too_new":true,"direct":true}]}
        """#, SecurityDependencies.self)
        precondition(deps.advisories[0].label == "CVE-2021-23337" && deps.advisories[0].kev && deps.advisories[0].epss == 0.0123 && deps.advisories[0].reachability?.state == .notUsed)
        precondition(deps.updates[0].removes == ["qs", "body-parser"] && deps.updates[0].tooNew && deps.updates[0].id == "app/npm/express")

        // Providers, kinds, settings, estimate.
        let providers = decode(#"""
        {"providers":[{"id":"p1","kind":"anthropic","name":"Claude","base_url":"https://api.anthropic.com","key_hint":"…3456","triage_model":"claude-haiku-5-5","review_model":"claude-sonnet-5-5","zdr":false,"batch_supported":true,"batch":true,
                       "retention_note":"Check it.","quality":{"warning":"Small models miss bugs."}}],
         "kinds":[{"kind":"anthropic","name":"Claude","retention_note":"x","default_triage_model":"a","default_review_model":"b"},{"kind":"ollama","name":"Ollama"}]}
        """#, SecurityProviderList.self)
        precondition(providers.offersBatch && providers.providers[0].keyHint == "…3456" && providers.providers[0].qualityWarning == "Small models miss bugs.")
        precondition(providers.kinds[0].batchSupported && !providers.kinds[1].batchSupported)
        var noBatch = providers; noBatch.providers[0].batch = false; precondition(!noBatch.offersBatch)
        precondition(decode(#"{"ok":false,"error":"Bad key."}"#, SecurityProviderTest.self).error == "Bad key.")
        let settings = decode(#"{"budgets":{"scan_cents":200,"repo_month_cents":2000,"workspace_month_cents":10000},"alerts":{"critical_push":true,"secret_push":false,"page_oncall":true,"scan_failed_inbox":false,"digest":"weekly"},"watch_minutes":30,"full_scan":"weekly"}"#, SecuritySettings.self)
        precondition(settings.scanCents == 200 && settings.workspaceMonthCents == 10000 && !settings.secretPush && settings.pageOncall && settings.digest == "weekly" && settings.watchMinutes == 30)
        precondition(((settings.budgetsBody["budgets"] as? [String: Any])?["repo_month_cents"] as? Double) == 2000)
        precondition(decode("{}", SecuritySettings.self).criticalPush)
        let estimate = decode(#"{"available":true,"units":120,"tokens_low":50000,"tokens_high":80000,"cents_low":20,"cents_high":42,"cap_cents":200,"within_cap":true,"ai":true,"batch":{"available":true,"cents_low":10,"cents_high":21}}"#, SecurityEstimate.self)
        precondition(estimate.units == 120 && estimate.centsHigh == 42 && estimate.batchAvailable && estimate.batchCentsHigh == 21 && estimate.withinCap && estimate.ai)
        precondition(!decode("{}", SecurityEstimate.self).batchAvailable)

        // Money, time, repo draft.
        precondition(SecurityMoney.text(cents: 0) == "$0" && SecurityMoney.text(cents: 300) == "$3" && SecurityMoney.text(cents: 7) == "$0.07" && SecurityMoney.text(cents: 340) == "$3.40" && SecurityMoney.text(cents: -5) == "$0")
        precondition(SecurityTime.parse("2026-12-15T17:55:59.056Z") != nil && SecurityTime.parse("2026-12-15T17:55:59Z") != nil && SecurityTime.parse("2026-12-22") != nil && SecurityTime.parse("") == nil && SecurityTime.parse(nil) == nil)
        var draft = SecurityRepoDraft(); draft.name = " app "; draft.url = "/srv/app"; draft.auth = .local; draft.secret = "ignored"
        precondition(!draft.isValid); draft.confirmRights = true; precondition(draft.isValid)
        precondition(draft.body["name"] as? String == "app" && draft.body["secret"] == nil && draft.body["auth_kind"] as? String == "local" && draft.body["confirm_rights"] as? Bool == true)

        // Push taps.
        precondition(SecurityPushTarget.parse(["event": "security.finding", "findingId": "fnd-4c9aedb86cc0"])?.finding == "fnd-4c9aedb86cc0")
        precondition(SecurityPushTarget.parse(["event": "security.digest"])?.finding == nil)
        precondition(SecurityPushTarget.parse(["event": "security.finding", "findingId": "../../x"])?.finding == nil)
        precondition(SecurityPushTarget.parse(["aps": ["category": "CS_SECURITY"]]) != nil)
        let answered = SecurityPushTarget.parse(["event": "security.response", "responseId": "rsp-4c9aedb86cc0", "state": "asking"])
        precondition(answered?.response == "rsp-4c9aedb86cc0" && answered?.state == "asking" && answered?.finding == nil)
        precondition(SecurityPushTarget.parse(["event": "security.response", "responseId": "../../x", "state": "failed"])?.response == nil)

        // The overview carries the work of a newer server. The shared models have their own check in cstate-ios.
        let work = decode(#"{"enabled":true,"needs_you":3,"autonomy":{"mode":"auto"},"updates":{"ready":4}}"#, SecurityOverview.self)
        precondition(work.enabled && work.work.available && work.work.needsYou == 3 && work.work.autonomy.mode == .auto && work.work.updatesReady == 4)
        precondition(!decode(#"{"enabled":true}"#, SecurityOverview.self).work.available)
        let asset = decode(#"{"id":"f","kind":"surface","severity":"high","title":"T","repo_id":"host:a.example.com","asset":{"type":"host","id":"a.example.com","name":"a.example.com"},"detail":"D","exploited":true}"#, SecurityFinding.self)
        precondition(asset.kind == .surface && asset.whereLine == "a.example.com" && asset.detail == "D" && asset.exploited)
        precondition(SecurityPushTarget.parse(["event": "incident.opened"]) == nil && SecurityPushTarget.parse([:]) == nil)

        // Agent launcher: the prompt never goes on a command line, and no flag skips the agent's own approvals.
        precondition(CStateAgentLauncher.quote("it's") == #"'it'\''s'"#)
        let script = CStateAgentLauncher.script(agent: URL(fileURLWithPath: "/opt/homebrew/bin/claude"), directory: URL(fileURLWithPath: "/Users/me/my app"), promptFile: URL(fileURLWithPath: "/tmp/p x/prompt.txt"), folder: URL(fileURLWithPath: "/tmp/p x"))
        precondition(script.hasPrefix("#!/bin/zsh\n") && script.contains("cd -- '/Users/me/my app' || exit 1") && script.contains("exec '/opt/homebrew/bin/claude' \"$prompt\""))
        precondition(!script.contains("dangerously") && !script.contains("--yolo") && !script.contains("full-auto") && !script.contains("bypass"))

        // The client against a stub: paths, methods, bodies and the plain errors.
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [SecurityStub.self]
        let connection = MonitorBotConnection(name: "Stub", baseURL: URL(string: "http://localhost:8101/")!, mode: .monitorbot)
        let client = MonitorBotClient(connection: connection, token: "test-token", session: URLSession(configuration: config))
        SecurityStub.routes = [
            "GET security": (200, #"{"enabled":true,"repos":0,"counts":{"open":{"high":2}},"running":[]}"#),
            "GET security/findings?state=open&repo=app&q=sql%20in&limit=100": (200, #"{"findings":[{"id":"f1","title":"SQL"}],"next_cursor":null}"#),
            "PATCH security/findings/f1": (200, #"{"finding":{"id":"f1","state":"dismissed","state_reason":"False alarm"}}"#),
            "POST security/findings/f1/agent": (200, #"{"prompt":"Fix the SQL in src/app.js."}"#),
            "POST security/repos/app/scans": (200, #"{"scan":{"id":"s9","repo_id":"app","state":"queued","mode":"batch"}}"#),
            "GET security/providers": (200, #"{"providers":[],"kinds":[]}"#),
            "GET security/dependencies": (200, #"{"advisories":[],"updates":[]}"#),
            "GET status": (200, #"{"scopes":["read","security"],"dryRun":false,"principal":{"id":"t","memberId":"alice"}}"#),
            "DELETE security/repos/app?checkout=only": (200, "{}"),
            "DELETE security/repos/app": (200, "{}"),
            "PATCH security/repos/bad": (400, #"{"error":"The folder does not exist."}"#),
            "GET security/denied": (403, #"{"error":"No."}"#),
        ]
        let got = try await client.macSecurityOverview(); precondition(got.enabled && got.counts.open.high == 2)
        var query = SecurityFilter(); query.repo = "app"; query.query = "sql in"
        let list = try await client.macSecurityFindings(query); precondition(list.findings.first?.id == "f1" && list.nextCursor == nil)
        precondition(SecurityStub.seen.last?.path.hasPrefix("security/findings?state=open&repo=app&q=sql%20in") == true)
        let dismissed = try await client.macSecurityDismiss("f1", reason: "False alarm"); precondition(dismissed.state == .dismissed && dismissed.stateReason == "False alarm")
        let patch = SecurityStub.seen.last!; precondition(patch.method == "PATCH" && patch.body.contains(#""state":"dismissed""#) && patch.body.contains(#""reason":"False alarm""#))
        let prompt = try await client.macSecurityAgentPrompt("f1"); precondition(prompt == "Fix the SQL in src/app.js.")
        let started = try await client.macSecurityStartScan("app", kind: "full", batch: true); precondition(started.batch && started.id == "s9")
        precondition(SecurityStub.seen.last!.body.contains(#""batch":true"#) && SecurityStub.seen.last!.body.contains(#""kind":"full""#))
        _ = try await client.macSecurityProviders(); _ = try await client.macSecurityDependencies()
        try await client.macSecurityDeleteRepo("app", checkoutOnly: true); precondition(SecurityStub.seen.last!.method == "DELETE" && SecurityStub.seen.last!.path == "security/repos/app?checkout=only")
        try await client.macSecurityDeleteRepo("app"); precondition(SecurityStub.seen.last!.path == "security/repos/app")
        let scopes = try await client.macSecurityScopes(); precondition(scopes == ["read", "security"])
        // An old server has no Security. The client says 404 and the pane says so.
        SecurityStub.routes["GET security"] = nil
        do { _ = try await client.macSecurityOverview(); preconditionFailure("A missing route decoded") } catch MonitorBotError.failed(let code) { precondition(code == 404) }
        // A refused change keeps the server's sentence.
        do { _ = try await client.macSecurityEditRepo("bad", ["url": "/nope"]); preconditionFailure("A refused edit passed") } catch MonitorBotError.rejected(let text) { precondition(text == "The folder does not exist.") }
        // A token with no rights.
        SecurityStub.routes["GET security"] = (403, #"{"error":"No."}"#)
        do { _ = try await client.macSecurityOverview(); preconditionFailure("A denied read passed") } catch MonitorBotError.denied {}
        SecurityStub.routes["GET security"] = (401, "{}")
        do { _ = try await client.macSecurityOverview(); preconditionFailure("An expired token passed") } catch MonitorBotError.expired {}
        print("Security decode acceptance passed.")
    }
}
