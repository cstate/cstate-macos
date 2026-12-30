import Foundation

@main
struct MenuSummaryAcceptance {
    static func decode<T:Decodable>(_ value:Any,_ type:T.Type)->T {try! JSONDecoder().decode(type,from:JSONSerialization.data(withJSONObject:value))}
    static func main() {
        let now=ISO8601DateFormatter().date(from:"2026-10-31T12:00:00Z")!
        let connection=MonitorBotConnection(name:"Test",baseURL:URL(string:"http://localhost:8205")!,mode:.monitorbot)
        let status=decode(["scopes":["read"],"dryRun":true,"principal":["id":"test","memberId":"alice"]],MonitorBotStatus.self)
        let oncall=decode(["members":[:],"schedules":[:],"pages":[:],"covers":[:]],MonitorBotOnCall.self)
        var snapshot=MonitorBotSnapshot(status:status,monitors:[],records:[],oncall:oncall,shifts:[])
        func summary(_ data:MonitorBotSnapshot?=snapshot,checked:Date?=now,error:String?=nil,offline:Bool=false,down:Set<String>=[])->CStateMenuSummary {
            CStateMenuSummary(connection:connection,snapshot:data,page:nil,checkedAt:checked,error:error,networkOffline:offline,thermalWarning:false,down:down,now:now)
        }
        precondition(summary().title=="Nothing needs attention" && !summary().isUncertain)
        precondition(summary().personalTitle=="Off call")
        precondition(summary(checked:now.addingTimeInterval(-91)).isUncertain)
        precondition(summary(error:"Unavailable").personalTitle=="Status unavailable")
        precondition(summary(nil,checked:nil).title=="Checking status…")
        precondition(summary(nil).title=="Status unavailable")
        precondition(summary(offline:true).items.first?.destination == .thisMac)
        snapshot.records=[decode(["id":"incident","title":"API unavailable","recordType":"incident","kind":"incident","state":"active","revision":1,"body":"Investigating","affected":[]],MonitorBotRecord.self)]
        precondition(summary().items.first?.recordID=="incident")
        snapshot.records[0].kind="announcement";precondition(!summary().hasAttention)
        snapshot.records[0].kind="maintenance";precondition(!summary().hasAttention)
        snapshot.records[0].kind="incident";snapshot.records[0].state="completed";precondition(!summary().hasAttention)
        snapshot.monitors=[decode(["id":"api","name":"API","type":"http","paused":false,"unknown":true,"last":["at":1,"ok":false]],MonitorBotMonitor.self)]
        precondition(summary().isUncertain && !summary().hasAttention)
        snapshot.monitors[0].unknown=false;precondition(!summary().hasAttention && summary().isUncertain && summary().title=="1 check failed, waiting for the next")
        precondition(summary(down:["api"]).items.first?.title=="API is down")
        snapshot.monitors[0].paused=true;precondition(!summary(down:["api"]).hasAttention && !summary().isUncertain)
        snapshot.shifts=[decode(["id":"current","title":"Primary: Alice","memberId":"alice","start":"2026-10-31T13:00:00+02:00","end":"2026-10-31T13:00:00Z"],MonitorBotShift.self)]
        precondition(summary().onCall)
        snapshot.shifts[0].end="2026-10-31T12:00:00Z";precondition(!summary().onCall)
        snapshot.shifts[0].end="2026-10-31T13:00:00Z";snapshot.shifts[0].memberId="bob";precondition(!summary().onCall)
        snapshot.status.principal?.memberId=nil;precondition(summary().personalTitle=="Identity not linked")
        let disconnected=CStateMenuSummary(connection:nil,snapshot:nil,page:nil,checkedAt:nil,error:nil,networkOffline:false,thermalWarning:false,now:now)
        precondition(disconnected.isUncertain && disconnected.title=="Connect a status page…")
        precondition(disconnected.personalTitle=="Not connected")
        let staticConnection=MonitorBotConnection(name:"Public page",baseURL:URL(string:"https://status.example.test/")!,mode:.staticPage)
        var page=decode(["summaryStatus":"ok","systems":[],"records":[]],MonitorBotPublicPage.self)
        func publicSummary()->CStateMenuSummary {CStateMenuSummary(connection:staticConnection,snapshot:nil,page:page,checkedAt:now,error:nil,networkOffline:false,thermalWarning:false,now:now)}
        precondition(!publicSummary().hasAttention && !publicSummary().isUncertain && publicSummary().personalTitle=="Read-only connection")
        page.summaryStatus="down";precondition(publicSummary().hasAttention)
        page.summaryStatus="unknown";precondition(publicSummary().isUncertain)
        print("Menu summary: attention, disconnected/stale/unknown, informational records, monitor state and identity-aware shift boundaries passed.")
    }
}
