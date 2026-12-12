import Foundation
@main struct ClientAcceptance {
    static func main() async throws {
        let args=CommandLine.arguments
        let connection=MonitorBotConnection(name:"Local fixture",baseURL:try MonitorBotConnection.validatedURL(args[1]),mode:.monitorbot)
        let client=MonitorBotClient(connection:connection,token:args[2])
        var snapshot=try await client.snapshot()
        precondition(snapshot.status.permits("control") && snapshot.oncall.members["alice"] != nil)
        precondition(snapshot.monitors.first?.paused==true)
        _ = try await client.mutate("monitors/native-api/enable")
        _ = try await client.mutate("monitors/native-api/run")
        let history=try await client.history("native-api");precondition(history.samples.count==1 && history.samples[0].ok)
        let catalogue = await MainActor.run { MonitorBotComponentCatalog() }
        await catalogue.load(client)
        let catalogueReady = await MainActor.run { !catalogue.loading && catalogue.message == nil && catalogue.components.map(\.name).contains("Native API") }
        precondition(catalogueReady)
        let components = try await client.components(); precondition(components.map(\.name).contains("Native API"))
        var draft = MonitorBotIncidentDraft(); draft.title = "Native fixture incident"; draft.body = "## Investigating\n\nThe **API** is slow."; draft.affected = ["Native API"]; draft.severity = "disrupted"; draft.pin = true; draft.summary = "API delay."
        var create = draft.values(record: nil); create["id"] = "native-incident"
        _ = try await client.mutate("incidents",values:create)
        snapshot=try await client.snapshot();let incident=snapshot.records.first{$0.id=="native-incident"}!;precondition(incident.revision==1)
        precondition(incident.severity == "disrupted" && incident.pin == true && incident.summary == "API delay.")
        var update = MonitorBotIncidentDraft(record: incident); update.body = "### Monitoring\n\nMitigating."; update.severity = "notice"
        _ = try await client.mutate("records/native-incident",method:"PATCH",values:update.values(record:incident),revision:incident.revision)
        do{_ = try await client.mutate("records/native-incident",method:"PATCH",values:["summary":"Stale edit must fail"],revision:incident.revision);preconditionFailure("A stale draft overwrote the record")}catch MonitorBotError.failed(412){}
        _ = try await client.mutate("incidents/native-incident/resolve",revision:2)
        _ = try await client.mutate("oncall/pages/native-page/acknowledge",values:["memberId":"alice"])
        _ = try await client.mutate("oncall/pages/native-page/resolve")
        snapshot=try await client.snapshot();precondition(snapshot.records.first{$0.id=="native-incident"}?.state=="completed");precondition(snapshot.oncall.pages["native-page"]?.status=="resolved");precondition(!snapshot.shifts.isEmpty)
        let until=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600)),start=ISO8601DateFormatter().string(from:Date())
        _ = try await client.mutate("oncall/covers",values:["scheduleId":"primary","requestedBy":"alice","memberId":"bob","start":start,"end":until])
        snapshot=try await client.snapshot();let cover=snapshot.oncall.covers.values.first!;_ = try await client.mutate("oncall/covers/"+cover.id+"/accept")
        let finalIncident = snapshot.records.first{$0.id == "native-incident"}!
        precondition(finalIncident.body.contains("## Investigating") && finalIncident.body.contains("### Monitoring") && finalIncident.pin == true && finalIncident.summary == "API delay." && finalIncident.affected == ["Native API"] && finalIncident.severity == "notice")
        let denied=MonitorBotClient(connection:connection,token:"invalid-fixture-token")
        do {let _:MonitorBotStatus=try await denied.request("status");preconditionFailure("Invalid credential accepted")}catch MonitorBotError.expired{}
        let viewer=MonitorBotClient(connection:connection,token:args[3]);do{_ = try await viewer.mutate("incidents",values:["title":"Denied"]);preconditionFailure("Viewer wrote")}catch MonitorBotError.denied{}
        let publicConnection=MonitorBotConnection(name:"Static fixture",baseURL:try MonitorBotConnection.validatedURL(args[4]),mode:.staticPage)
        let publicClient=MonitorBotClient(connection:publicConnection,token:"must-not-be-sent");let page=try await publicClient.publicPage();precondition(page.summaryStatus=="ok")
        do{_ = try await publicClient.mutate("incidents");preconditionFailure("Static connection wrote")}catch MonitorBotError.denied{}
        do{_ = try await publicClient.components();preconditionFailure("Static connection accessed private catalogue")}catch MonitorBotError.denied{}
        precondition(MonitorBotClient.destination(["recordId":"native-incident"])=="native-incident");precondition(MonitorBotClient.destination(["recordId":"../outside"])==nil)
        do{_ = try MonitorBotConnection.validatedURL("https://user:password@example.test/");preconditionFailure("Credential URL accepted")}catch MonitorBotError.invalidURL{}
        let store=MonitorBotCredentialStore(),id=UUID();try store.save("fixture-token-only",for:id);precondition(store.read(id)=="fixture-token-only");store.remove(id);precondition(store.read(id)==nil)
        print("Native MonitorBot client acceptance passed: real HTTP read/control/record/page/cover, static isolation, permissions, notification routing and Keychain.")
    }
}
