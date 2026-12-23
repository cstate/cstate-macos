import Darwin
import Foundation

// What the network of this Mac does, by process and by connection. Everything here only reads the counters of macOS.
// It never sees what is in the traffic.

/// How far a connection is.
enum NetworkState { case open, waiting, closing, closed }

/// The two ends of a connection and the process that has it.
struct NetworkTuple: Hashable {
    let pid: pid_t
    let isTCP: Bool
    let local: NetworkAddress?, localPort: UInt16
    let remote: NetworkAddress?, port: UInt16
}

struct NetworkSample {
    struct Process { let pid: pid_t, name: String, received: UInt64, sent: UInt64 }
    struct Connection {
        let tuple: NetworkTuple
        /// QUIC has a transport of its own, and macOS says so.
        var isQUIC = false
        var interface = ""
        var state = NetworkState.open
        var received: UInt64 = 0, sent: UInt64 = 0
        /// Seconds for a message to go there and back.
        var delay: Double?
    }
    struct Listener: Hashable { let pid: pid_t, name: String, port: UInt16, isLocal: Bool }
    var time = Date()
    var processes: [Process] = []
    var connections: [Connection] = []
    var listeners: [Listener] = []
}

/// Reads the lines of `nettop -L`. The header names the columns, so a new column does no harm.
struct NetTopParser {
    private var columns: [Substring] = []
    private var nameAt = 0
    private var process: (pid: pid_t, name: String)?
    private(set) var sample = NetworkSample()

    /// True when the line is the header of the next sample.
    static func isHeader(_ line: Substring) -> Bool { line.hasSuffix(",") && (line.hasPrefix(",") || line.hasPrefix("time,,")) && (line.contains("bytes_in,") || line.contains("state,")) }

    mutating func start(_ header: Substring) {
        columns = header.split(separator: ",", omittingEmptySubsequences: false)
        nameAt = columns.firstIndex(of: "") ?? 0
        process = nil; sample = NetworkSample()
    }

    mutating func add(_ line: Substring) {
        let after = columns.count - nameAt - 1
        let fields = line.split(separator: ",", omittingEmptySubsequences: false)
        // A name can hold a comma. The columns after it cannot.
        guard after > 0, fields.count > nameAt + after else { return }
        let first = fields.count - after
        func value(_ name: Substring) -> Substring { columns.lastIndex(of: name).map { fields[first + $0 - nameAt - 1] } ?? "" }
        let name = fields[nameAt..<first].joined(separator: ",")
        let received = UInt64(value("bytes_in")) ?? 0, sent = UInt64(value("bytes_out")) ?? 0
        guard let middle = name.range(of: "<->") else {
            // Such as "Codex (Aperitif.17909". The number after the last dot is the process.
            guard let dot = name.lastIndex(of: "."), let pid = pid_t(name[name.index(after: dot)...]) else { return process = nil }
            process = (pid, String(name[..<dot]))
            sample.processes.append(.init(pid: pid, name: String(name[..<dot]), received: received, sent: sent))
            return
        }
        guard let process, let space = name.firstIndex(of: " ") else { return }
        let kind = name[..<space], isFour = kind.hasSuffix("4")
        guard let here = Self.end(name[name.index(after: space)..<middle.lowerBound], isFour), let there = Self.end(name[middle.upperBound...], isFour) else { return }
        let state = value("state")
        if state == "Listen" {
            sample.listeners.append(.init(pid: process.pid, name: process.name, port: here.port, isLocal: here.address?.place == .thisMac))
            return
        }
        let tuple = NetworkTuple(pid: process.pid, isTCP: kind.hasPrefix("tcp"), local: here.address, localPort: here.port, remote: there.address, port: there.port)
        sample.connections.append(.init(tuple: tuple, isQUIC: kind.hasPrefix("quic"), interface: String(value("interface")), state: NetworkState(state), received: received, sent: sent,
                                        delay: value("rtt_avg").split(separator: " ").first.flatMap { Double($0) }.flatMap { $0 > 0 ? $0 / 1_000 : nil }))
    }

    /// Such as "127.0.0.1:8021", "::1.8021" or "*:*".
    private static func end(_ text: Substring, _ isFour: Bool) -> (address: NetworkAddress?, port: UInt16)? {
        guard let cut = text.lastIndex(of: isFour ? ":" : ".") else { return nil }
        let address = NetworkAddress(text[..<cut])
        return (address?.place == NetworkAddress.Place.none ? nil : address, UInt16(text[text.index(after: cut)...]) ?? 0)
    }
}

extension NetworkState {
    /// The words of the kernel. UDP has none, and an empty word means open.
    init(_ word: Substring) {
        self = switch word {
        case "SynSent", "SynReceived", "SynRcvd": .waiting
        case "FinWait1", "FinWait2", "CloseWait", "Closing", "LastAck", "TimeWait": .closing
        case "Closed": .closed
        default: .open
        }
    }
}

/// Runs Apple's `nettop`. It is the one public tool that sees every process, and it needs no rights.
/// One long run costs under 1% of a core. It dies with cState, because its next write then finds no reader.
final class NetTop: @unchecked Sendable {
    enum Detail { case connections, totals }
    private let queue: DispatchQueue
    private let onSample: (NetworkSample, _ isFirst: Bool) -> Void
    private var process: Process?, input: Pipe?
    private var rest = Data(), parser = NetTopParser(), hasHeader = false, isFirst = true
    private var done: DispatchWorkItem?, again: DispatchWorkItem?
    private var detail = Detail.connections, every = 3.0, failures = 0, run = 0

    init(queue: DispatchQueue, onSample: @escaping (NetworkSample, Bool) -> Void) { self.queue = queue; self.onSample = onSample }

    /// nettop writes each line at once only on macOS 15 and later. Before that, cState starts it again for each reading.
    private static let canStream = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0))

    func start(_ detail: Detail, every seconds: Double) {
        stop()
        self.detail = detail; every = Self.canStream ? seconds : max(seconds, 6); failures = 0; isFirst = true
        launch()
    }
    func stop() {
        run += 1
        done?.cancel(); done = nil; again?.cancel(); again = nil
        if let process { (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil; process.terminationHandler = nil; if process.isRunning { process.terminate() } }
        process = nil; input = nil; rest = Data(); hasHeader = false
    }

    private func launch() {
        let process = Process(), output = Pipe(), input = Pipe(), mine = run
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-n", "-x", "-t", "external", "-L", Self.canStream ? "0" : "1", "-s", "\(Int(every))"] + (detail == .totals ? ["-P", "-J", "bytes_in,bytes_out"] : ["-J", "interface,state,bytes_in,bytes_out,rtt_avg"])
        process.environment = ["_STDBUF_O": "L"]
        // nettop reads its keyboard. At the end of the input it would ask again and again, so the input stays open.
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            self?.queue.async { if self?.run == mine { self?.take(data) } }
        }
        process.terminationHandler = { [weak self] _ in self?.queue.async { if self?.run == mine { self?.ended() } } }
        do { try process.run(); self.process = process; self.input = input } catch { ended() }
    }
    private func ended() {
        finish()
        process = nil; input = nil; rest = Data(); hasHeader = false
        if Self.canStream { failures += 1; isFirst = true }
        guard failures < 5 else { return }
        let next = DispatchWorkItem { [weak self] in self?.launch() }
        again = next; queue.asyncAfter(deadline: .now() + every, execute: next)
    }

    private func take(_ data: Data) {
        rest.append(data)
        guard let last = rest.lastIndex(of: 10) else { return }
        let text = String(decoding: rest[rest.startIndex...last], as: UTF8.self)
        rest = Data(rest[rest.index(after: last)...])
        for line in text.split(whereSeparator: \.isNewline) {
            if NetTopParser.isHeader(line) { finish(); parser.start(line); hasHeader = true } else if hasHeader { parser.add(line) }
        }
        // A sample comes in one go. Silence means that it is complete.
        done?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.finish() }
        done = end; queue.asyncAfter(deadline: .now() + 0.25, execute: end)
    }
    private func finish() {
        done?.cancel(); done = nil
        guard hasHeader else { return }
        hasHeader = false
        guard !parser.sample.processes.isEmpty else { return }
        failures = 0
        onSample(parser.sample, isFirst)
        isFirst = false
    }

    /// Every process that waits for connections. One short run, on the queue that calls it.
    static func listeners() -> [NetworkSample.Listener]? {
        let process = Process(), output = Pipe(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-m", "tcp", "-n", "-x", "-L", "1", "-J", "interface,state"]
        process.environment = [:]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let limit = DispatchWorkItem { if process.isRunning { process.terminate() } }
        // This takes under a second, but 5 seconds and more on a very busy Mac.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20, execute: limit)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit(); limit.cancel()
        guard process.terminationStatus == 0 else { return nil }
        var parser = NetTopParser(), hasHeader = false
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if NetTopParser.isHeader(line) { parser.start(line); hasHeader = true } else if hasHeader { parser.add(line) }
        }
        return hasHeader ? parser.sample.listeners : nil
    }
}

#if !APP_STORE
/// Follows the connections of this person with a private framework of macOS. It hears of a connection the moment that it opens,
/// so it also has the ones that open and close between two samples of nettop. When Apple changes it, only these go missing.
final class NetworkWatch: @unchecked Sendable {
    struct Flow { var sample: NetworkSample.Connection; let name: String; var isOver = false }
    private typealias Pointer = UnsafeMutableRawPointer
    private typealias Added = @convention(block) (Pointer, Pointer?) -> Void
    private typealias Told = @convention(block) (NSDictionary) -> Void
    private typealias Done = @convention(block) () -> Void

    private struct Calls {
        let create: @convention(c) (CFAllocator?, DispatchQueue, @escaping Added) -> Pointer?
        let destroy, ask: @convention(c) (Pointer) -> Void
        let addTCP, addUDP: @convention(c) (Pointer) -> Int32
        let onDescription, onCounts: @convention(c) (Pointer, @escaping Told) -> Void
        let onEnd: @convention(c) (Pointer, @escaping Done) -> Void
        let askAll: @convention(c) (Pointer, @escaping Done) -> Void
    }
    /// Nil when one call is missing.
    private static let calls: Calls? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_NOW) else { return nil }
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let create = find("NStatManagerCreate", (@convention(c) (CFAllocator?, DispatchQueue, @escaping Added) -> Pointer?).self),
              let destroy = find("NStatManagerDestroy", (@convention(c) (Pointer) -> Void).self), let ask = find("NStatSourceQueryDescription", (@convention(c) (Pointer) -> Void).self),
              let addTCP = find("NStatManagerAddAllTCP", (@convention(c) (Pointer) -> Int32).self), let addUDP = find("NStatManagerAddAllUDP", (@convention(c) (Pointer) -> Int32).self),
              let onDescription = find("NStatSourceSetDescriptionBlock", (@convention(c) (Pointer, @escaping Told) -> Void).self), let onCounts = find("NStatSourceSetCountsBlock", (@convention(c) (Pointer, @escaping Told) -> Void).self),
              let onEnd = find("NStatSourceSetRemovedBlock", (@convention(c) (Pointer, @escaping Done) -> Void).self), let askAll = find("NStatManagerQueryAllSources", (@convention(c) (Pointer, @escaping Done) -> Void).self)
        else { return nil }
        return Calls(create: create, destroy: destroy, ask: ask, addTCP: addTCP, addUDP: addUDP, onDescription: onDescription, onCounts: onCounts, onEnd: onEnd, askAll: askAll)
    }()

    private let queue: DispatchQueue
    /// Runs when a process is seen for the first time, while it still lives.
    private let onProcess: (pid_t, String) -> Void
    private var manager: Pointer?
    private var flows: [Pointer: Flow] = [:]
    private var counts: [Pointer: (UInt64, UInt64)] = [:]
    private var over: [Flow] = []
    /// The sources whose process is known, and the ones that stay inside this Mac.
    private var met = Set<Pointer>(), inside = Set<Pointer>()
    /// The name of an interface by its number. To ask macOS costs more than all the rest here.
    private var interfaces: [UInt32: String] = [:], interfacesAt = Date.distantPast

    init(queue: DispatchQueue, onProcess: @escaping (pid_t, String) -> Void) { self.queue = queue; self.onProcess = onProcess }

    func start() {
        guard manager == nil, let calls = Self.calls else { return }
        manager = calls.create(kCFAllocatorDefault, queue) { [weak self] source, _ in
            guard let self else { return }
            calls.onDescription(source) { [weak self] in self?.describe(source, $0) }
            calls.onCounts(source) { [weak self] in self?.counts[source] = (($0["rxBytes"] as? NSNumber)?.uint64Value ?? 0, ($0["txBytes"] as? NSNumber)?.uint64Value ?? 0) }
            calls.onEnd(source) { [weak self] in self?.end(source) }
            calls.ask(source)
        }
        if let manager { _ = calls.addTCP(manager); _ = calls.addUDP(manager) }
    }
    func stop() {
        if let manager { Self.calls?.destroy(manager) }
        manager = nil; flows = [:]; counts = [:]; over = []; met = []; inside = []; interfaces = [:]
    }

    private func describe(_ source: Pointer, _ about: NSDictionary) {
        guard !inside.contains(source), let pid = (about["processID"] as? NSNumber)?.int32Value else { return }
        let name = about["processName"] as? String ?? ""
        // A tool such as curl can be gone before its connection has an address. Its parents are known only while it lives.
        if met.insert(source).inserted { onProcess(pid, name) }
        guard let remote = NetworkAddress.read(about["remoteAddress"] as? Data), remote.address.place != .none else { return }
        // Traffic from this Mac to itself does not use the network.
        let interface = (about["interface"] as? NSNumber).map { self.interface($0.uint32Value) } ?? ""
        guard remote.address.place != .thisMac, !interface.hasPrefix("lo") else { inside.insert(source); return }
        let local = NetworkAddress.read(about["localAddress"] as? Data), isTCP = about["provider"] as? String == "TCP"
        let tuple = NetworkTuple(pid: pid, isTCP: isTCP, local: local?.address, localPort: local?.port ?? 0, remote: remote.address, port: remote.port)
        let delay = (about["rttAverage"] as? NSNumber)?.doubleValue ?? (about["rttAverage"] as? String).flatMap(Double.init)
        var sample = NetworkSample.Connection(tuple: tuple, interface: interface, state: NetworkState(Substring(about["TCPState"] as? String ?? "")), delay: delay.flatMap { $0 > 0 ? $0 : nil })
        sample.received = (about["rxBytes"] as? NSNumber)?.uint64Value ?? 0; sample.sent = (about["txBytes"] as? NSNumber)?.uint64Value ?? 0
        flows[source] = Flow(sample: sample, name: name)
    }
    private func interface(_ number: UInt32) -> String {
        // A VPN that starts again can take an old number.
        if Date().timeIntervalSince(interfacesAt) > 30 { interfaces = [:]; interfacesAt = Date() }
        if let known = interfaces[number] { return known }
        var link = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        let name = if_indextoname(number, &link) == nil ? "" : String(cString: link)
        interfaces[number] = name
        return name
    }
    private func full(_ source: Pointer, _ flow: Flow) -> Flow {
        var flow = flow
        if let last = counts[source] { flow.sample.received = max(flow.sample.received, last.0); flow.sample.sent = max(flow.sample.sent, last.1) }
        return flow
    }
    private func end(_ source: Pointer) {
        if var flow = flows[source].map({ full(source, $0) }), over.count < 5_000 { flow.isOver = true; flow.sample.state = .closed; over.append(flow) }
        flows[source] = nil; counts[source] = nil; met.remove(source); inside.remove(source)
    }

    /// The connections now, and the ones that ended since the last time. The answer comes on the queue.
    func read(_ answer: @escaping ([Flow]) -> Void) {
        guard let manager, let calls = Self.calls else { return answer([]) }
        var isAnswered = false
        let finish = { [weak self] in
            guard !isAnswered else { return }
            isAnswered = true
            guard let self else { return }
            let all = self.over + self.flows.map { self.full($0.key, $0.value) }
            self.over = []
            answer(all)
        }
        calls.askAll(manager, finish)
        // No answer must not hold back the page.
        queue.asyncAfter(deadline: .now() + 0.5, execute: finish)
    }
}
#endif
