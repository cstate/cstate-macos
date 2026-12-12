import Foundation

// Every request is intercepted in-process. This suite never accesses Keychain,
// opens sockets, or talks to a configured backend.
private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var pending: FixtureProtocol?
    private static var writes = 0
    static var writeCount: Int { lock.withLock { writes } }
    static var hasPendingWrite: Bool { lock.withLock { pending != nil } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.httpMethod != "GET" {
            Self.lock.withLock { Self.writes += 1; Self.pending = self }
            return
        }
        let json: String
        switch request.url!.path {
        case "/v1/status": json = #"{"scopes":["read","write","respond"],"dryRun":false}"#
        case "/v1/monitors": json = #"{"monitors":[]}"#
        case "/v1/records": json = #"{"records":[]}"#
        case "/v1/oncall": json = #"{"members":{},"schedules":{},"pages":{},"covers":{}}"#
        case "/v1/oncall/calendar": json = #"{"events":[]}"#
        default: preconditionFailure("Unexpected fixture route: \(request.url!)")
        }
        respond(json)
    }
    override func stopLoading() {}
    private func respond(_ json: String) {
        client!.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(json.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
    static func finishWrite(dryRun: Bool) {
        let item = lock.withLock { let item = pending; pending = nil; return item }
        precondition(item != nil)
        item!.respond(dryRun ? #"{"dryRun":true}"# : #"{"dryRun":false}"#)
    }
}

@main struct StateTransitionAcceptance {
    @MainActor static func main() async throws {
        let name = "cstate-state-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let first = MonitorBotConnection(name:"Staging", baseURL:URL(string:"https://staging.example.test/")!, mode:.staticPage)
        let second = MonitorBotConnection(name:"Production", baseURL:URL(string:"https://production.example.test/")!, mode:.staticPage)
        let selection = MonitorBotModel(defaults:defaults)
        try await selection.save(first, token:"")
        try await selection.save(second, token:"")
        precondition(MonitorBotModel(defaults:defaults).selectedID == second.id)
        selection.selectedID = first.id
        precondition(MonitorBotModel(defaults:defaults).selectedID == first.id)
        var edited = first; edited.name = "Renamed staging"
        try await selection.save(edited, token:"")
        precondition(MonitorBotModel(defaults:defaults).selected?.name == edited.name)
        await selection.remove(edited)
        precondition(MonitorBotModel(defaults:defaults).selectedID == second.id)
        defaults.set(UUID().uuidString, forKey:"monitorBotSelectedConnectionV1")
        precondition(MonitorBotModel(defaults:defaults).selectedID == second.id)

        selection.connections = [first,second]; selection.selectedID = first.id
        selection.receiveInitialNotification("old-incident")
        precondition(selection.focusedRecordID == "old-incident")
        selection.selectedID = second.id
        selection.receiveInitialNotification("old-incident")
        precondition(selection.focusedRecordID == nil, "A connection change must not replay the initial destination")
        selection.receiveNotification(["recordId":"new-incident"])
        precondition(selection.focusedRecordID == "new-incident")
        precondition(MonitorBotPresentation(recordID:"old-incident").recordID != MonitorBotPresentation().recordID)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        let connection = MonitorBotConnection(name:"Fixture",baseURL:URL(string:"https://fixture.example.test/")!,mode:.monitorbot)
        let client = MonitorBotClient(connection:connection,token:"in-memory-fixture-only",session:URLSession(configuration:configuration))
        let model = MonitorBotModel(defaults:defaults,client:client)
        model.connections = [connection]; model.selectedID = connection.id
        let mutation = Task { await model.mutate("incidents",values:["title":"Keep this draft","body":"Unpublished text"]) }
        try await waitForWrite()
        await model.refresh()
        precondition(model.busy && model.mutating && !model.refreshing, "A completed refresh must not release an outstanding mutation")
        let duplicate = await model.mutate("incidents")
        precondition(duplicate == .failed && FixtureProtocol.writeCount == 1)
        FixtureProtocol.finishWrite(dryRun:true)
        let preview = await mutation.value
        precondition(preview == .dryRun && preview != .applied, "A dry run must not dismiss the editor")
        precondition(model.feedback?.dryRun == true && !model.busy)
        let applied = Task { await model.mutate("incidents") }
        try await waitForWrite(); FixtureProtocol.finishWrite(dryRun:false)
        let result = await applied.value
        precondition(result == .applied && !model.busy && model.feedback?.title == "Incident published")
        print("Native state transitions: selected connection restoration/removal, one-shot notification routing, pending writes across refresh, duplicate exclusion, dry-run retention and applied outcomes passed; no Keychain or network.")
    }
    private static func waitForWrite() async throws {
        for _ in 0..<200 {
            if FixtureProtocol.hasPendingWrite { return }
            try await Task.sleep(nanoseconds:10_000_000)
        }
        preconditionFailure("Fixture did not receive the mutation")
    }
}
