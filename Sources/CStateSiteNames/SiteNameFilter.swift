import Darwin
import Foundation
import NetworkExtension

/// The names of the last hour. They are in memory only, and only cState can ask for them.
final class SiteNameStore: NSObject, NSXPCListenerDelegate, SiteNameService {
    static let shared = SiteNameStore()
    private static let keeps: TimeInterval = 3_600, most = 4_000
    private let lock = NSLock()
    private var records: [(time: Date, record: SiteNameRecord)] = []
    private var last = 0
    private let listener = NSXPCListener(machServiceName: SiteNameLink.service)

    func listen() { listener.delegate = self; listener.resume() }

    func add(pid: pid_t, address: String, port: UInt16, localPort: UInt16, host: String) {
        lock.lock(); defer { lock.unlock() }
        last += 1
        records.append((Date(), SiteNameRecord(number: last, pid: pid, address: address, port: port, localPort: localPort, host: host)))
        if records.count > Self.most + 500 { records.removeFirst(records.count - Self.most) }
    }
    func names(after number: Int, reply: @escaping (Data) -> Void) {
        lock.lock()
        let now = Date()
        records.removeAll { now.timeIntervalSince($0.time) > Self.keeps }
        // The numbers start again when macOS starts the extension again.
        let new = records.map(\.record).filter { number > last || $0.number > number }
        lock.unlock()
        reply((try? JSONEncoder().encode(new)) ?? Data())
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(SiteNameLink.requirement(SiteNameLink.app))
        connection.exportedInterface = NSXPCInterface(with: SiteNameService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
}

/// Reads names and lets everything through. No path in it can stop a connection.
final class SiteNameFilter: NEFilterDataProvider {
    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        // Only what this Mac starts itself. The rest does not come here at all.
        let out = NENetworkRule(remoteNetwork: nil, remotePrefix: 0, localNetwork: nil, localPrefix: 0, protocol: .any, direction: .outbound)
        apply(NEFilterSettings(rules: [NEFilterRule(networkRule: out, action: .filterData)], defaultAction: .allow), completionHandler: completionHandler)
    }
    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) { completionHandler() }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard let flow = flow as? NEFilterSocketFlow else { return .allow() }
        if let host = flow.remoteHostname.flatMap(SiteNameReader.host) { keep(host, flow); return .allow() }
        guard flow.socketProtocol == IPPROTO_TCP, remote(flow)?.port == 443 else { return .allow() }
        // The first bytes hold the name. After them, macOS does not ask again.
        return .filterDataVerdict(withFilterInbound: false, peekInboundBytes: 0, filterOutbound: true, peekOutboundBytes: 1_024)
    }
    override func handleOutboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        guard offset == 0 else { return .allow() }
        switch SiteNameReader.read(readBytes) {
        case .name(let host): if let flow = flow as? NEFilterSocketFlow { keep(host, flow) }
        // The greeting comes in two parts. It says how long it is, so the rest is on its way.
        case .more(let count) where count > readBytes.count: return NEFilterDataVerdict(passBytes: 0, peekBytes: count)
        case .more, .none: break
        }
        return .allow()
    }
    override func handleOutboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict { .allow() }
    override func handleInboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict { .allow() }
    override func handleInboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict { .allow() }

    private func remote(_ flow: NEFilterSocketFlow) -> (address: String, port: UInt16)? { end(flow.remoteEndpoint) }
    private func end(_ point: NWEndpoint?) -> (address: String, port: UInt16)? { (point as? NWHostEndpoint).flatMap { host in UInt16(host.port).map { (host.hostname, $0) } } }
    private func keep(_ host: String, _ flow: NEFilterSocketFlow) {
        guard let remote = remote(flow), let token = flow.sourceAppAuditToken, token.count == MemoryLayout<audit_token_t>.size else { return }
        let pid = audit_token_to_pid(token.withUnsafeBytes { $0.loadUnaligned(as: audit_token_t.self) })
        SiteNameStore.shared.add(pid: pid, address: remote.address, port: remote.port, localPort: end(flow.localEndpoint)?.port ?? 0, host: host)
    }
}
