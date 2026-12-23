import AppKit
import Darwin
import IOKit

// Volts, amps and watts of this Mac for the Power page and the power line. Everything here only reads.
// Readings stay in memory while the page is open. They are not saved and not sent.

/// The power sensors of the system controller. The names come from the Linux driver for Apple silicon.
/// The App Store build has no access, so each reading can be missing.
final class MacPowerSensors {
    static let shared = MacPowerSensors()
    private let lock = NSLock()
    private var connection: io_connect_t = 0
    private var opened = false
    private var known: [String: Bool] = [:]

    /// One sensor in volts, amps or watts. Nil when this Mac does not have it.
    func read(_ name: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard open(), name.utf8.count == 4, known[name] != false else { return nil }
        let key = name.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        if known[name] == nil {
            let info = call(key: key, size: 0, command: 9)
            let isNumber = info.map { Self.word($0, 28) == 4 && Self.word($0, 32) == 0x666C_7420 } ?? false // "flt "
            known[name] = isNumber
            guard isNumber else { return nil }
        }
        guard let answer = call(key: key, size: 4, command: 5) else { return nil }
        let value = Double(Float(bitPattern: Self.word(answer, 48)))
        return value.isFinite ? value : nil
    }

    private func open() -> Bool {
        if opened { return connection != 0 }
        opened = true
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) != KERN_SUCCESS { connection = 0 }
        return connection != 0
    }
    /// The controller takes and gives one record of 80 bytes. Command 5 reads a value and 9 reads its type.
    private func call(key: UInt32, size: UInt32, command: UInt8) -> [UInt8]? {
        var question = [UInt8](repeating: 0, count: 80), answer = question, length = 80
        withUnsafeBytes(of: key) { question.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: size) { question.replaceSubrange(28..<32, with: $0) }
        question[42] = command
        guard IOConnectCallStructMethod(connection, 2, question, 80, &answer, &length) == KERN_SUCCESS, answer[40] == 0 else { return nil }
        return answer
    }
    private static func word(_ bytes: [UInt8], _ at: Int) -> UInt32 { bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) } }
}

/// Volts and amps at one place. Their product is the watts.
struct PowerFlow: Equatable {
    var volts: Double, amps: Double
    var watts: Double { volts * amps }
}

struct PowerReading: Equatable {
    struct Battery: Equatable {
        var volts: Double
        /// Above zero when it charges and under zero when it gives.
        var amps: Double
        /// Milliamp-hours: now, when full, the full charge that macOS takes for the battery health, and when it was new.
        var charge: Double?, full: Double?, rated: Double?, new: Double?
        var cycles: Int?
        /// The cells sit in rows of about 3.85 V, so the pack volts tell how many rows there are.
        var fullWattHours: Double? { full.map { $0 / 1_000 * (volts / 4.1).rounded() * 3.85 } }
    }
    var time: Date
    /// What the whole Mac uses.
    var total: Double?
    /// The heat that the chip gives to the heat pipes, which is the power of the chip.
    var chip: Double?
    var cable: PowerFlow?
    /// The supply of about 3.8 V that feeds the chip and the parts around it.
    var board: PowerFlow?
    /// The busiest supply under 1.5 V.
    var core: PowerFlow?
    var battery: Battery?
    var isPluggedIn = false
    var charger: Double?
    /// The volts that the charger offers.
    var offers: [Double] = []
    /// The fastest fan in turns a minute, and the warmest processor core in °C.
    /// Turns per minute of each fan. Empty on a Mac without fans.
    var fanSpeeds: [Double] = []
    var fans: Double? { fanSpeeds.max() }
    var warmest: Double?
    /// Bytes that the built-in SSD has read and written since the start.
    var diskRead: UInt64?, diskWritten: UInt64?

    /// The watts that the battery adds. Zero while it rests or charges.
    var fromBattery: Double { battery.map { max(-$0.amps * $0.volts, 0) } ?? 0 }

    static func read(_ now: Date = Date()) -> PowerReading {
        let sensors = MacPowerSensors.shared
        func flow(_ volts: String, _ amps: String, _ range: ClosedRange<Double>) -> PowerFlow? {
            guard let v = sensors.read(volts), range.contains(v), let a = sensors.read(amps), (0...200).contains(a) else { return nil }
            return PowerFlow(volts: v, amps: a)
        }
        func watts(_ name: String) -> Double? { sensors.read(name).flatMap { (0.05...1_000).contains($0) ? $0 : nil } }
        var r = PowerReading(time: now, total: watts("PSTR"), chip: watts("PHPC"))
        r.board = flow("VDMA", "IMVC", 3...4.5)
        // These names differ between chips. A supply counts only when its own volts, amps and watts agree.
        r.core = ["P0b", "R0b", "P2b", "S0b"].compactMap { name -> PowerFlow? in
            guard let flow = flow("V" + name, "I" + name, 0.3...1.5), let own = sensors.read("P" + name), own > 0.02, abs(own - flow.watts) < max(own * 0.35, 0.1) else { return nil }
            return flow
        }.max { $0.watts < $1.watts }
        (r.diskRead, r.diskWritten) = disk()
        r.fanSpeeds = ["F0Ac", "F1Ac"].compactMap(MacPowerSensors.shared.read)
        // A core that is asleep gives about 3 °C. That is not a temperature.
        r.warmest = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0T"].compactMap(MacPowerSensors.shared.read).filter { (10...130).contains($0) }.max()

        let pack = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard pack != 0 else { return r }
        defer { IOObjectRelease(pack) }
        func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(pack, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        // A current out of the battery comes as a negative number in 64 bits.
        func number(_ key: String) -> Double? { (value(key) as? NSNumber).map { Double($0.int64Value) } }
        // Newer systems keep the capacities one level deeper.
        let details = value("BatteryData") as? [String: Any]
        func capacity(_ key: String) -> Double? { (number(key) ?? (details?[key] as? NSNumber)?.doubleValue).flatMap { $0 > 100 ? $0 : nil } }
        r.isPluggedIn = value("ExternalConnected") as? Bool ?? false
        if let volts = number("Voltage"), volts > 1_000 {
            r.battery = Battery(volts: volts / 1_000, amps: (number("InstantAmperage") ?? number("Amperage") ?? 0) / 1_000,
                                charge: capacity("AppleRawCurrentCapacity"), full: capacity("AppleRawMaxCapacity"), rated: capacity("NominalChargeCapacity"), new: capacity("DesignCapacity"), cycles: number("CycleCount").map { Int($0) })
        }
        let meter = value("PowerTelemetryData") as? [String: Any]
        func milli(_ key: String) -> Double? { (meter?[key] as? NSNumber).map { Double($0.int64Value) / 1_000 }.flatMap { (0.01...1_000).contains($0) ? $0 : nil } }
        if r.total == nil { r.total = milli("SystemLoad") }
        guard r.isPluggedIn else { return r }
        r.cable = flow("VD0R", "ID0R", 4...60)
        if r.cable == nil, let volts = milli("SystemVoltageIn"), let amps = milli("SystemCurrentIn") { r.cable = PowerFlow(volts: volts, amps: amps) }
        let adapter = value("AdapterDetails") as? [String: Any]
        r.charger = (adapter?["Watts"] as? NSNumber)?.doubleValue
        r.offers = (adapter?["UsbHvcMenu"] as? [[String: Any]] ?? []).compactMap { ($0["MaxVoltage"] as? NSNumber).map { $0.doubleValue / 1_000 } }.sorted()
        return r
    }
}

extension PowerReading {
    /// Disk images and external disks have counters too. Only the built-in SSD counts here.
    fileprivate static func disk() -> (UInt64?, UInt64?) {
        var list: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &list) == KERN_SUCCESS else { return (nil, nil) }
        defer { IOObjectRelease(list) }
        var read: UInt64?, written: UInt64?
        while case let drive = IOIteratorNext(list), drive != 0 {
            defer { IOObjectRelease(drive) }
            let place = IORegistryEntrySearchCFProperty(drive, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)) as? [String: Any]
            guard place?["Physical Interconnect Location"] as? String == "Internal",
                  let counts = IORegistryEntryCreateCFProperty(drive, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else { continue }
            if let bytes = counts["Bytes (Read)"] as? NSNumber { read = (read ?? 0) + bytes.uint64Value }
            if let bytes = counts["Bytes (Write)"] as? NSNumber { written = (written ?? 0) + bytes.uint64Value }
        }
        return (read, written)
    }
}

/// The energy that the chip's processor cores spent for one app.
struct AppPower: Identifiable, Equatable {
    let id: String
    let name: String
    /// The app to take the icon from.
    let bundle: String?
    /// The coding agent to take the logo from.
    var agent: String? = nil
    var watts: Double
}

/// Adds up the energy counters that macOS keeps for each process of this person. Only the queue of the model uses it.
private final class AppPowerSampler: @unchecked Sendable {
    private struct Owner { let id: String, name: String, bundle: String?, agent: String? }
    private var last: (time: Date, energy: [pid_t: UInt64])?
    private var owners: [pid_t: Owner] = [:]

    func sample(_ now: Date = Date()) -> [AppPower] {
        var pids = [pid_t](repeating: 0, count: 16_384)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        var energy: [pid_t: UInt64] = [:]
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            var usage = rusage_info_v6()
            let result = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }
            if result == 0 { energy[pid] = usage.ri_energy_nj }
        }
        defer { last = (now, energy); owners = owners.filter { energy[$0.key] != nil } }
        guard let last, now.timeIntervalSince(last.time) > 0.5 else { return [] }
        let seconds = now.timeIntervalSince(last.time)
        var apps: [String: AppPower] = [:]
        for (pid, spent) in energy {
            // A process that started since the last sample, or took over an old number, has nothing to compare with.
            guard let old = last.energy[pid], spent > old else { if last.energy[pid] == nil { owners[pid] = nil }; continue }
            let owner = owners[pid] ?? Self.owner(pid)
            owners[pid] = owner
            apps[owner.id, default: AppPower(id: owner.id, name: owner.name, bundle: owner.bundle, agent: owner.agent, watts: 0)].watts += Double(spent - old) / 1e9 / seconds
        }
        return apps.values.sorted { $0.watts > $1.watts }
    }

    private static func owner(_ pid: pid_t) -> Owner {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return Owner(id: "macos", name: "macOS", bundle: nil, agent: nil) }
        return owner(path: String(cString: buffer))
    }
    private static let agents = ["claude": (id: "claude-code", name: "Claude Code"), "codex": (id: "codex", name: "Codex"), "opencode": (id: "opencode", name: "OpenCode"), "amp": (id: "amp", name: "Amp"), "goose": (id: "goose", name: "Goose")]
    /// The helpers of an app count for the app around them, and the small services of macOS count as one.
    private static func owner(path: String) -> Owner {
        let name = (path as NSString).lastPathComponent
        if path.contains("/CoreSimulator/") || path.contains(".simruntime/") { return Owner(id: "simulator", name: "iOS Simulator", bundle: nil, agent: nil) }
        if let agent = agents[name] { return Owner(id: agent.id, name: agent.name, bundle: nil, agent: agent.id) }
        if let end = path.range(of: ".app/") {
            let bundle = String(path[..<end.lowerBound]) + ".app"
            // Two copies of one app count as one.
            let app = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            return Owner(id: app, name: app, bundle: bundle, agent: nil)
        }
        if name.hasPrefix("com.apple.WebKit") { return Owner(id: "webkit", name: "Web pages in apps", bundle: nil, agent: nil) }
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"].contains(where: path.hasPrefix) { return Owner(id: "macos", name: "macOS", bundle: nil, agent: nil) }
        return Owner(id: name, name: name, bundle: nil, agent: nil)
    }
}

@MainActor final class MacPowerModel: ObservableObject {
    static let shared = MacPowerModel()
    /// Shows the Power page in the main window. The app sets it.
    var openPage: () -> Void = {}

    @Published private(set) var now: PowerReading?
    /// The watts of the last two minutes.
    @Published private(set) var history: [(time: Date, watts: Double)] = []
    @Published private(set) var apps: [AppPower] = []

    /// The reading of every third second. All but the total show this one, so the page changes in one calm step and costs little.
    @Published private(set) var calm: PowerReading?
    /// Two samples are in, so an empty list means that no app does anything.
    @Published private(set) var knowsApps = false
    /// Bytes per second of the built-in SSD.
    @Published private(set) var disk: (read: Double, written: Double)?

    /// The watts to compare with.
    @Published private(set) var mark: Double?
    /// How much of the ten seconds of work is over. Nil while the chip is left alone.
    @Published private(set) var work: Double?
    /// What the last work cost, in watts.
    @Published private(set) var cost: Double?

    /// False while the window is hidden, so a page that nobody sees costs nothing.
    @Published var isSeen = true
    private var loop: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var load: ChipLoad?
    private let sampler = AppPowerSampler()
    private static let queue = DispatchQueue(label: "app.cstate.power", qos: .utility)

    /// The pages that show the meters. A window that opens can build a page twice, and the first copy leaves after the second came.
    private var pages = 0

    func start() {
        pages += 1
        guard loop == nil else { return }
        isSeen = true
        // The page has its numbers and its line from the first frame.
        now = PowerReading.read(); calm = now
        history = CSMacStats.shared.history.compactMap { r in r.watts.map { (r.time, $0) } }
        loop = Task { [weak self] in
            var turn = 0
            while !Task.isCancelled {
                if let self, self.isSeen || self.work != nil { await self.sample(apps: turn < 2 || turn % 3 == 0); turn += 1 }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
    func stop() {
        pages = max(pages - 1, 0)
        guard pages == 0 else { return }
        loop?.cancel(); loop = nil
        endWork(); clearMark(); history = []; apps = []; knowsApps = false; disk = nil
    }

    private func sample(apps wantsApps: Bool) async {
        let sampler = sampler
        let (reading, list) = await withCheckedContinuation { done in
            Self.queue.async { done.resume(returning: (PowerReading.read(), wantsApps ? sampler.sample() : nil)) }
        }
        guard loop != nil else { return }
        if wantsApps, let old = calm, let a = old.diskRead, let b = reading.diskRead, let c = old.diskWritten, let d = reading.diskWritten, b >= a, d >= c {
            let seconds = reading.time.timeIntervalSince(old.time)
            if seconds > 0.5 { disk = (Double(b - a) / seconds, Double(d - c) / seconds) }
        }
        now = reading
        if wantsApps { calm = reading }
        if let watts = reading.total { history = history.filter { reading.time.timeIntervalSince($0.time) <= 125 && $0.time < reading.time } + [(reading.time, watts)] }
        if let list, !list.isEmpty { apps = list; knowsApps = true }
    }

    /// The average of the last seconds. One reading alone jumps too much.
    func average(_ seconds: TimeInterval) -> Double? {
        guard let end = history.last?.time else { return nil }
        let recent = history.filter { end.timeIntervalSince($0.time) <= seconds }.map(\.watts)
        return recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
    }

    func setMark() { cost = nil; mark = average(5) }
    func clearMark() { mark = nil; cost = nil }

    /// Keeps the fast cores busy for ten seconds, to show what work costs.
    func startWork() {
        guard job == nil, let from = average(5) else { return }
        mark = from; cost = nil; work = 0
        load = ChipLoad()
        job = Task { [weak self] in
            for second in 1...10 {
                self?.work = Double(second) / 10
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            guard let self else { return }
            // The first seconds still hold the time before the work.
            let to = self.average(4) ?? from
            self.endWork()
            self.cost = to - from
        }
    }
    func endWork() {
        job?.cancel(); job = nil
        load?.stop(); load = nil
        work = nil
    }
}

/// Simple sums on every fast core until it stops.
private final class ChipLoad {
    private final class Switch { let lock = NSLock(); private var on = true; var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }; func off() { lock.lock(); on = false; lock.unlock() } }
    private let state = Switch()
    init() {
        var cores: Int32 = 0, size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) != 0 { cores = Int32(max(ProcessInfo.processInfo.activeProcessorCount / 2, 1)) }
        let state = state
        // It ends by itself too, so a lost stop can not keep the chip busy.
        let end = Date().addingTimeInterval(12)
        for _ in 0..<max(Int(cores), 1) {
            let thread = Thread {
                var x = 1.5
                while state.isOn, Date() < end { for _ in 0..<200_000 { x = (x * 1.000_001).squareRoot() + 0.5 } }
                withExtendedLifetime(x) {}
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
    func stop() { state.off() }
    deinit { state.off() }
}
