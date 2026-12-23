import Foundation

// Turns the samples of the readers into what the Network page shows. It lives in memory only.

/// Who is on the other side of a connection.
enum NetworkParty: Hashable {
    case company(String)
    /// A device in the same network, or a message to all of them.
    case nearby
    case vpn
    /// cState saw the bytes, but not where they went.
    case unknown

    var title: String {
        switch self {
        case .company(let name): name
        case .nearby: "Your network"
        case .vpn: "Your VPN"
        case .unknown: "Without detail"
        }
    }
    var help: String {
        switch self {
        case .company(let name): name == Self.noOwner ? "The list of cState has no owner for this address." : "Servers run by \(name). The site can belong to another company that rents a server there."
        case .nearby: "Devices in the same network as this Mac"
        case .vpn: "Devices behind a VPN, such as Tailscale"
        case .unknown: "cState counted these bytes, but macOS did not say where they went."
        }
    }
    var icon: String { switch self { case .company: "globe"; case .nearby: "wifi-high"; case .vpn: "shield-check"; case .unknown: "question" } }
    static let noOwner = "Unknown owner"
}

struct NetworkSnapshot {
    /// Connections of one kind to one place, as one row.
    struct Line: Identifiable, Equatable {
        let id: String, kind: String, place: String
        /// The address, when `place` is the name of a site.
        var address: String? = nil
        var state: NetworkState
        var open = 0
        var received: UInt64 = 0, sent: UInt64 = 0
        var delay: Double?
    }
    struct Link: Identifiable, Equatable {
        var id: String { app.id + "\u{1f}" + party.title }
        let app: AppOwner, party: NetworkParty
        var received: UInt64 = 0, sent: UInt64 = 0
        /// Bytes per second in the last sample.
        var down = 0.0, up = 0.0
        var open = 0
        var lines: [Line] = []
        var bytes: UInt64 { received + sent }
    }
    /// The ports of one app with the same reach.
    struct Port: Identifiable, Equatable {
        var id: String { "\(app.id) \(tool ?? "") \(isLocal)" }
        let app: AppOwner
        /// The tool that waits, when an agent started it.
        var tool: String? = nil
        var numbers: [UInt16]
        let isLocal: Bool
        /// A tool for developers that the whole network can reach. That is often not on purpose.
        var isTool = false
    }
    var since = Date(), time = Date()
    /// The first sample only says where the counters stand. The list means something from the second one on.
    var isReady = false
    /// The part of the time that the person picked.
    var range: ClosedRange<Date>?
    var links: [Link] = []

    struct Side<ID: Hashable>: Identifiable { let id: ID; var received: UInt64 = 0, sent: UInt64 = 0, open = 0, links: [Link] = []; var bytes: UInt64 { received + sent } }
    /// The busiest first. With the same bytes, the one with more connections.
    private static func sides<ID: Hashable>(_ links: [Link], _ key: (Link) -> ID, _ name: (ID) -> String) -> [Side<ID>] {
        Dictionary(grouping: links, by: key).map { id, links in
            Side(id: id, received: links.reduce(0) { $0 + $1.received }, sent: links.reduce(0) { $0 + $1.sent }, open: links.reduce(0) { $0 + $1.open }, links: links.sorted { ($1.bytes, $1.open, $0.party.title) < ($0.bytes, $0.open, $1.party.title) })
        }.sorted { ($1.bytes, $1.open, name($0.id)) < ($0.bytes, $0.open, name($1.id)) }
    }
    var apps: [Side<AppOwner>] { Self.sides(links, \.app, \.name) }
    var parties: [Side<NetworkParty>] { Self.sides(links, \.party, \.title) }
}

/// One queue uses it.
final class NetworkBook {
    private struct Flow {
        let app: AppOwner, party: NetworkParty
        let tuple: NetworkTuple?, isQUIC: Bool
        /// What was counted since the page opened.
        var received: UInt64 = 0, sent: UInt64 = 0
        /// The counters of macOS at the last sample.
        var last: (received: UInt64, sent: UInt64)
        var state: NetworkState, delay: Double?
        var ended: Date?
    }
    private struct Move { var flow: UInt32; let received: UInt64, sent: UInt64 }
    private struct Slice { let from: Date, to: Date; var moves: [Move] }
    /// What nettop says about a process, beside what its connections explain.
    private struct Total { var last: (UInt64, UInt64); var seen: (UInt64, UInt64) = (0, 0), before: (UInt64, UInt64) = (0, 0), explained: (UInt64, UInt64) = (0, 0), open: (UInt64, UInt64) = (0, 0) }

    static let keeps: TimeInterval = 15 * 60
    static let most = 5_000
    private let owners: AppOwners, companies: AddressOwners
    private(set) var since = Date()
    private var time: Date?
    private var samples = 0
    private var next: UInt32 = 0
    private var flows: [UInt32: Flow] = [:]
    private var index: [NetworkTuple: UInt32] = [:]
    /// One place for the bytes of an app that have no connection, and one for old connections.
    private var rests: [String: UInt32] = [:]
    private var slices: [Slice] = []
    private var totals: [pid_t: Total] = [:]
    /// The bytes of each app that are not in the daily totals yet.
    private var unsaved: [String: (name: String, received: UInt64, sent: UInt64)] = [:]
    /// The name of a site for an address, when the person asked for site names.
    var site: (NetworkTuple) -> String? = { _ in nil }

    init(owners: AppOwners, companies: AddressOwners) { self.owners = owners; self.companies = companies }

    func forget() {
        since = Date(); time = nil; samples = 0
        flows = [:]; index = [:]; rests = [:]; slices = []; totals = [:]; unsaved = [:]
    }

    /// `isFirst` starts the count of a new run of nettop. What macOS counted before then is not news.
    func add(_ sample: NetworkSample, short: [(connection: NetworkSample.Connection, isOver: Bool)], isFirst: Bool) {
        let isStart = isFirst || time == nil, now = sample.time
        var moves: [UInt32: (UInt64, UInt64)] = [:], alive = Set<UInt32>(), explained: [pid_t: (UInt64, UInt64)] = [:]

        func take(_ c: NetworkSample.Connection, name: String?, isOver: Bool) {
            let id: UInt32
            var flow: Flow
            if let known = index[c.tuple], let old = flows[known], isStart || c.received >= old.last.received && c.sent >= old.last.sent {
                id = known; flow = old
                // After a pause, the bytes of the pause do not count.
                if isStart { flow.last = (c.received, c.sent) }
            } else {
                next += 1; id = next
                // The first sample holds connections that are open for a while. A socket without one other side is a sum of many, and a sum can fall.
                let start = isStart || c.tuple.remote == nil ? (c.received, c.sent) : (0, 0)
                flow = Flow(app: owners.owner(c.tuple.pid, name: name), party: party(c), tuple: c.tuple, isQUIC: c.isQUIC, last: start, state: c.state, delay: c.delay)
                index[c.tuple] = id
            }
            let received = c.received - flow.last.received, sent = c.sent - flow.last.sent
            flow.received += received; flow.sent += sent; flow.last = (c.received, c.sent)
            flow.state = isOver ? .closed : c.state; flow.delay = c.delay ?? flow.delay; flow.ended = isOver ? now : nil
            flows[id] = flow
            if !isOver { alive.insert(id) }
            guard received + sent > 0 else { return }
            moves[id, default: (0, 0)].0 += received; moves[id]!.1 += sent
            explained[c.tuple.pid, default: (0, 0)].0 += received; explained[c.tuple.pid]!.1 += sent
        }

        let names = Dictionary(sample.processes.map { ($0.pid, $0.name) }, uniquingKeysWith: { $1 })
        // A connection can be in both lists. The higher count is the later one.
        var both: [NetworkTuple: NetworkSample.Connection] = [:]
        for connection in sample.connections {
            guard let same = both[connection.tuple] else { both[connection.tuple] = connection; continue }
            both[connection.tuple]!.received = same.received + connection.received; both[connection.tuple]!.sent = same.sent + connection.sent
        }
        for (connection, isOver) in short {
            guard !isOver, var same = both[connection.tuple] else { if both[connection.tuple] == nil { take(connection, name: names[connection.tuple.pid], isOver: isOver) }; continue }
            same.received = max(same.received, connection.received); same.sent = max(same.sent, connection.sent)
            both[connection.tuple] = same
        }
        for connection in both.values { take(connection, name: names[connection.tuple.pid], isOver: false) }
        for (id, flow) in flows where flow.ended == nil && flow.tuple != nil && !alive.contains(id) { flows[id]!.ended = now; flows[id]!.state = .closed }

        // What nettop counts for a process beyond its connections has no detail. A short connection can explain it one sample later, so it waits that long.
        for process in sample.processes {
            var total = totals[process.pid] ?? Total(last: isFirst ? (process.received, process.sent) : (0, 0))
            if isFirst { total.last = (process.received, process.sent) }
            let found = explained.removeValue(forKey: process.pid) ?? (0, 0)
            total.explained.0 += found.0; total.explained.1 += found.1
            func open(_ before: UInt64, _ explained: UInt64, _ given: UInt64) -> UInt64 { before > explained + given ? before - explained - given : 0 }
            let received = open(total.before.0, total.explained.0, total.open.0), sent = open(total.before.1, total.explained.1, total.open.1)
            if received + sent > 0 {
                total.open.0 += received; total.open.1 += sent
                let id = rest(owners.owner(process.pid, name: process.name))
                flows[id]!.received += received; flows[id]!.sent += sent
                moves[id, default: (0, 0)].0 += received; moves[id]!.1 += sent
            }
            total.before = total.seen
            if process.received >= total.last.0 { total.seen.0 += process.received - total.last.0 }
            if process.sent >= total.last.1 { total.seen.1 += process.sent - total.last.1 }
            total.last = (process.received, process.sent)
            totals[process.pid] = total
        }

        for (id, bytes) in moves { if let app = flows[id]?.app { save(app, bytes.0, bytes.1) } }
        slices.append(Slice(from: isStart ? now : time ?? now, to: now, moves: moves.map { Move(flow: $0.key, received: $0.value.0, sent: $0.value.1) }))
        time = now; samples += 1
        prune(now)
        let processes = Set(names.keys)
        totals = totals.filter { processes.contains($0.key) }
        owners.keep { pid in processes.contains(pid) || short.contains { $0.connection.tuple.pid == pid } }
    }

    /// Only totals, for the daily numbers while the page is closed.
    func add(totals sample: NetworkSample, isFirst: Bool) {
        for process in sample.processes {
            let old = isFirst ? (process.received, process.sent) : totals[process.pid]?.last ?? (0, 0)
            if process.received >= old.0, process.sent >= old.1, process.received + process.sent > old.0 + old.1 { save(owners.owner(process.pid, name: process.name), process.received - old.0, process.sent - old.1) }
            totals[process.pid] = Total(last: (process.received, process.sent))
        }
        let processes = Set(sample.processes.map(\.pid))
        totals = totals.filter { processes.contains($0.key) }
        owners.keep { processes.contains($0) }
    }
    private func save(_ app: AppOwner, _ received: UInt64, _ sent: UInt64) {
        var sum = unsaved[app.id] ?? (app.name, 0, 0)
        sum.received += received; sum.sent += sent
        unsaved[app.id] = sum
    }
    func takeUnsaved() -> [(id: String, name: String, received: UInt64, sent: UInt64)] {
        defer { unsaved = [:] }
        return unsaved.map { ($0.key, $0.value.name, $0.value.received, $0.value.sent) }
    }

    private func party(_ c: NetworkSample.Connection) -> NetworkParty {
        guard let remote = c.tuple.remote else { return .unknown }
        switch remote.place {
        case .internet: return .company(companies.company(remote) ?? NetworkParty.noOwner)
        case .nearby: return ["utun", "ipsec", "ppp", "tun"].contains(where: c.interface.hasPrefix) ? .vpn : .nearby
        case .none, .thisMac: return .unknown
        }
    }
    private func rest(_ app: AppOwner, _ party: NetworkParty = .unknown) -> UInt32 {
        let key = app.id + "\u{1f}" + party.title
        if let id = rests[key] { return id }
        next += 1; rests[key] = next
        flows[next] = Flow(app: app, party: party, tuple: nil, isQUIC: false, last: (0, 0), state: .closed, delay: nil)
        return next
    }

    /// Connections that ended long ago become one number for each app and company.
    private func prune(_ now: Date) {
        slices.removeAll { now.timeIntervalSince($0.to) > Self.keeps }
        var old = flows.filter { $0.value.tuple != nil && $0.value.ended.map { now.timeIntervalSince($0) > Self.keeps } ?? false }.map(\.key)
        let over = flows.count - old.count - Self.most
        if over > 0 { old += flows.filter { $0.value.tuple != nil && $0.value.ended != nil && !old.contains($0.key) }.sorted { $0.value.ended! < $1.value.ended! }.prefix(over).map(\.key) }
        guard !old.isEmpty else { return }
        var moved: [UInt32: UInt32] = [:]
        for id in old {
            guard let flow = flows.removeValue(forKey: id) else { continue }
            if let tuple = flow.tuple, index[tuple] == id { index[tuple] = nil }
            guard flow.received + flow.sent > 0 else { continue }
            let place = rest(flow.app, flow.party)
            flows[place]!.received += flow.received; flows[place]!.sent += flow.sent
            moved[id] = place
        }
        for i in slices.indices { for j in slices[i].moves.indices { if let place = moved[slices[i].moves[j].flow] { slices[i].moves[j].flow = place } } }
    }

    // MARK: What the page shows

    func snapshot(_ range: ClosedRange<Date>? = nil) -> NetworkSnapshot {
        let now = time ?? Date()
        var snapshot = NetworkSnapshot(since: since, time: now, isReady: samples > 1, range: range)
        var bytes: [UInt32: (UInt64, UInt64)] = [:]
        if let range {
            for slice in slices where range.contains(slice.from.addingTimeInterval(slice.to.timeIntervalSince(slice.from) / 2)) {
                for move in slice.moves { bytes[move.flow, default: (0, 0)].0 += move.received; bytes[move.flow]!.1 += move.sent }
            }
        } else { for (id, flow) in flows where flow.received + flow.sent > 0 || flow.ended == nil && flow.tuple != nil { bytes[id] = (flow.received, flow.sent) } }

        var links: [String: NetworkSnapshot.Link] = [:], lines: [String: [String: NetworkSnapshot.Line]] = [:]
        for (id, sum) in bytes {
            guard let flow = flows[id] else { continue }
            var link = NetworkSnapshot.Link(app: flow.app, party: flow.party)
            let key = link.id, isOpen = flow.ended == nil && flow.tuple != nil
            link = links[key] ?? link
            link.received += sum.0; link.sent += sum.1; link.open += isOpen ? 1 : 0
            links[key] = link
            let about = line(flow)
            var row = lines[key]?[about.id] ?? about
            row.received += sum.0; row.sent += sum.1; row.open += isOpen ? 1 : 0
            if isOpen, row.state == .closed { row.state = flow.state } else if flow.state == .open { row.state = .open }
            if isOpen, let delay = flow.delay { row.delay = min(row.delay ?? delay, delay) }
            lines[key, default: [:]][about.id] = row
        }
        // A sample that is long ago says nothing about now.
        if range == nil, let last = slices.last, now.timeIntervalSince(last.to) < 10 {
            let seconds = max(last.to.timeIntervalSince(last.from), 0.5)
            for move in last.moves {
                guard let flow = flows[move.flow] else { continue }
                let key = NetworkSnapshot.Link(app: flow.app, party: flow.party).id
                links[key]?.down += Double(move.received) / seconds; links[key]?.up += Double(move.sent) / seconds
            }
        }
        snapshot.links = links.map { key, link in
            var link = link
            link.lines = (lines[key].map { Array($0.values) } ?? []).sorted { ($1.received + $1.sent, $1.open, $0.id) < ($0.received + $0.sent, $0.open, $1.id) }
            return link
        }
        return snapshot
    }

    private func line(_ flow: Flow) -> NetworkSnapshot.Line {
        guard let tuple = flow.tuple else { return .init(id: "rest", kind: flow.party == .unknown ? "Bytes without a connection" : "Connections of before", place: "", state: .closed) }
        let kind = Self.words(tuple.port, isTCP: tuple.isTCP)
        guard let remote = tuple.remote else { return .init(id: "any \(tuple.localPort)", kind: "Many addresses", place: "From port \(tuple.localPort)", state: flow.state) }
        let address = remote.text, site = site(tuple)
        return .init(id: (site ?? address) + " \(kind)", kind: kind, place: site ?? address, address: site == nil ? nil : address, state: flow.state)
    }

    /// What a port is for, in words. Any other port shows its number.
    static func words(_ port: UInt16, isTCP: Bool) -> String {
        switch port {
        case 443: "Web, encrypted"
        case 80: "Web, not encrypted"
        case 53: "Name lookup"
        case 853: "Name lookup, encrypted"
        case 5223: "Apple push"
        case 5228: "Google push"
        case 22: "SSH"
        case 123: "Clock"
        case 143, 993: "Mail"
        case 25, 465, 587: "Sending mail"
        case 67, 68: "Joining the network"
        case 1900, 5353: "Devices nearby"
        case 3478...3481, 19302: "Calls"
        case 41641: "Tailscale"
        case 51820: "WireGuard"
        case 3306: "MySQL"
        case 5432: "PostgreSQL"
        case 6379: "Redis"
        default: "Port \(port)"
        }
    }

    // MARK: Ports

    private static let tools = ["node", "python", "php", "ruby", "bun", "deno", "java", "go", "uvicorn", "gunicorn", "vite", "hugo", "nginx", "caddy", "postgres", "mysqld", "redis-server", "mongod"]
    func ports(_ listeners: [NetworkSample.Listener]) -> [NetworkSnapshot.Port] {
        // The same port on IPv4 and IPv6 counts once, and the wider reach counts.
        var reach: [String: (listener: NetworkSample.Listener, app: AppOwner)] = [:]
        for listener in listeners {
            let app = owners.owner(listener.pid, name: listener.name), key = "\(app.id) \(listener.port)"
            if let old = reach[key], !old.listener.isLocal || listener.isLocal { continue }
            reach[key] = (listener, app)
        }
        var ports: [String: NetworkSnapshot.Port] = [:]
        for (listener, app) in reach.values {
            let name = listener.name.lowercased()
            let isTool = !listener.isLocal && Self.tools.contains { name == $0 || name.hasPrefix($0) && !name.dropFirst($0.count).contains(where: \.isLetter) }
            let port = NetworkSnapshot.Port(app: app, tool: app.agent != nil && AppOwners.agents[listener.name] == nil ? listener.name : nil, numbers: [], isLocal: listener.isLocal, isTool: isTool)
            ports[port.id, default: port].numbers.append(listener.port)
        }
        func rank(_ port: NetworkSnapshot.Port) -> (Int, String, Int, String) { (port.isTool ? 0 : port.app.id == "macos" ? 2 : 1, port.app.name.lowercased(), port.isLocal ? 1 : 0, port.tool ?? "") }
        return ports.values.map { var port = $0; port.numbers.sort(); return port }.sorted { rank($0) < rank($1) }
    }
}
