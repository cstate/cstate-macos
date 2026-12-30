import Foundation

/// Remembers which monitors failed two checks. One failed check can be a short network problem.
struct MonitorFailures {
    /// The time of the first failed check, for each monitor of each connection.
    private var first:[String:Double]=[:]
    private var again:Set<String>=[]
    /// The monitors that are down now. The same check can come many times and counts once.
    mutating func down(_ monitors:[MonitorBotMonitor],of connection:String)->Set<String> {
        var down:Set<String>=[]
        for monitor in monitors {
            let key=connection+"|"+monitor.id
            guard !monitor.paused,monitor.last?.ok != true else{first[key]=nil;again.remove(key);continue}
            // No answer from the place that checks says nothing new.
            guard monitor.unknown != true,let last=monitor.last else{continue}
            if let old=first[key] {if last.at>old {again.insert(key)}} else {first[key]=last.at}
            if again.contains(key) {down.insert(monitor.id)}
        }
        return down
    }
}

/// The menu reports the selected connection's last observation, not an inferred global uptime.
struct CStateMenuSummary {
    struct Attention {
        let title:String
        let destination:MonitorBotWorkspace
        var recordID:String? = nil
        /// Opens the Security pane instead of an incident or a monitor.
        var opensSecurity=false
    }
    let items:[Attention]
    let connectionTitle:String
    let isUncertain:Bool
    let title:String
    let personalTitle:String
    let onCall:Bool
    let currentShifts:[MonitorBotShift]
    /// A running Security scan, for example "Scanning api, 14 of 60". Shown as a note under the attention items.
    let securityLine:String?

    /// `securityAttention` is the number of open critical and high findings. `securityLine` describes a running scan. Both come from the Security pane's overview.
    /// `down` has the monitors that failed two checks. A monitor that failed one check makes the status uncertain.
    init(connection:MonitorBotConnection?,snapshot:MonitorBotSnapshot?,page:MonitorBotPublicPage?,checkedAt:Date?,error:String?,networkOffline:Bool,thermalWarning:Bool,down:Set<String>=[],securityAttention:Int=0,securityLine:String?=nil,now:Date=Date()) {
        // Without a status page the menu reports this Mac only. A saved connection is not read.
        let local=UserDefaults.standard.string(forKey:"csSourceV1")==CSStore.localID
        let connection=local ? nil:connection,snapshot=local ? nil:snapshot,page=local ? nil:page,error=local ? nil:error
        var attention:[Attention]=[]
        if networkOffline {attention.append(.init(title:"This Mac is offline",destination:.thisMac))}
        if thermalWarning {attention.append(.init(title:"This Mac is running hot",destination:.thisMac))}
        if let snapshot {
            attention += snapshot.records.filter{$0.affectsStatus && $0.state=="active"}.sorted{$0.id<$1.id}.map{.init(title:$0.title,destination:.incidents,recordID:$0.id)}
            attention += snapshot.oncall.pages.values.filter{$0.status != "resolved"}.sorted{$0.id<$1.id}.map{.init(title:$0.title+", "+$0.status.lowercased(),destination:.oncall)}
            attention += snapshot.monitors.filter{!$0.paused && $0.unknown != true && $0.last?.ok==false && down.contains($0.id)}.sorted{$0.id<$1.id}.map{.init(title:$0.name+" is down",destination:.monitors)}
        } else if let page, !["ok","operational","healthy","unknown"].contains(page.summaryStatus.lowercased()) {
            attention.append(.init(title:"Status page: "+page.summaryStatus.lowercased(),destination:.overview))
        }
        // Security reads only from a connected cState Monitor. Without one the count is not shown.
        let securityOn = !local && connection?.mode == .monitorbot
        if securityOn && securityAttention>0 {
            attention.append(.init(title:securityAttention==1 ? "1 critical or high finding":"\(securityAttention) critical or high findings",destination:.overview,opensSecurity:true))
        }
        self.securityLine=securityOn ? securityLine:nil
        items=attention
        connectionTitle=local ? "Local only, no status page":connection?.name ?? "No status page connected"
        let stale=checkedAt.map{now.timeIntervalSince($0)>90} ?? true
        let unknownMonitor=snapshot?.monitors.contains{!$0.paused && ($0.unknown==true || $0.last==nil)} ?? false
        let failedOnce=snapshot?.monitors.filter{!$0.paused && $0.unknown != true && $0.last?.ok==false && !down.contains($0.id)}.count ?? 0
        let unknownPage=page?.summaryStatus.lowercased()=="unknown"
        isUncertain = !local && (connection==nil || error != nil || stale || (snapshot==nil && page==nil) || unknownMonitor || unknownPage || failedOnce>0)
        if !attention.isEmpty {title=attention.count==1 ? "1 item needs attention":"\(attention.count) items need attention"}
        else if local {title="Nothing needs attention"}
        else if connection==nil {title="Connect a status page…"}
        else if error != nil {title="Status unavailable. Retry."}
        else if checkedAt==nil {title="Checking status…"}
        else if stale {title="Status is out of date"}
        else if snapshot==nil && page==nil {title="Status unavailable"}
        else if failedOnce>0 {title=failedOnce==1 ? "1 check failed, waiting for the next":"\(failedOnce) checks failed, waiting for the next"}
        else if unknownMonitor || unknownPage {title="Some status is unknown"}
        else {title="Nothing needs attention"}
        if connection==nil {
            currentShifts=[];onCall=false;personalTitle=local ? "This Mac":"Not connected"
        } else if stale || error != nil {
            currentShifts=[];onCall=false;personalTitle="Status unavailable"
        } else if let member=snapshot?.status.principal?.memberId {
            currentShifts=(snapshot?.shifts ?? []).filter{shift in
                guard shift.memberId==member,let start=Self.date(shift.start),let end=Self.date(shift.end) else{return false}
                return start<=now && now<end
            }.sorted{$0.start<$1.start}
            onCall = !currentShifts.isEmpty
            personalTitle=onCall ? "On call":"Off call"
        }else{
            currentShifts=[];onCall=false
            personalTitle=connection?.mode == .staticPage ? "Read-only connection":snapshot==nil ? "Not connected":"Identity not linked"
        }
    }
    var hasAttention:Bool {!items.isEmpty}
    static func time(_ text:String)->String {
        guard let value=date(text) else{return text}
        return DateFormatter.localizedString(from:value,dateStyle:.short,timeStyle:.short)
    }
    private static let fractional:ISO8601DateFormatter={let formatter=ISO8601DateFormatter();formatter.formatOptions=[.withInternetDateTime,.withFractionalSeconds];return formatter}()
    private static let whole=ISO8601DateFormatter()
    private static func date(_ text:String)->Date? {fractional.date(from:text) ?? whole.date(from:text)}
}
