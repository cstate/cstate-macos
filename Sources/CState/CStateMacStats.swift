import AppKit
import Combine
import Darwin

// The readings of this Mac for the floating panel and This Mac: load, swap, pressure, network, and what needs attention.
// Readings stay in memory for two minutes and are not saved. They leave this Mac only as a device alert, when the person turned that on.

struct MacReading: Equatable {
    enum Pressure: Int { case normal = 1, warning = 2, critical = 4 }
    var time: Date
    var cpu: Double?
    var memoryUsed: UInt64?, memoryTotal: UInt64?
    var pressure: Pressure?
    /// The parts of the used memory: apps with the system, and what macOS compressed. Files that it only keeps for speed are apart.
    var memoryApps: UInt64?, memoryCompressed: UInt64?, memoryFiles: UInt64?
    var swapUsed: UInt64?
    /// Bytes per second to and from the swap file.
    var swapRate: Double?
    var storageFree: Int64?, storageTotal: Int64?, storageName: String?
    /// What macOS frees by itself when something needs it.
    var storagePurgeable: Int64 = 0
    /// The limit that the person picked, in GB. Zero is the standard one.
    var storageLimit = 0
    /// The disk fills fast now.
    var diskFill: DiskFill.State?
    var temperature: Double?
    var fanRPM: Double?, fanMaximum: Double?
    /// Turns per minute of each fan. Empty on a Mac without fans.
    var fanSpeeds: [Double] = []
    var battery: Double?, isCharging = false
    var isPluggedIn = false
    /// The battery drains on the charger.
    var chargerIsTooWeak = false
    /// A plugged-in battery can rest for a while before it charges.
    var isOnBattery: Bool { !isCharging && (!isPluggedIn || chargerIsTooWeak) }
    /// What this Mac uses now, what the charger gives and what the charger can give.
    var watts: Double?, wattsIn: Double?, charger: Double?, wattsFromBattery = 0.0
    var isHot = false
    /// Bytes per second.
    var down: Double?, up: Double?

    var storageFreePercent: Double? { guard let storageFree, let storageTotal, storageTotal > 0 else { return nil }; return Double(storageFree) / Double(storageTotal) * 100 }
    /// The free part with the space that macOS frees by itself. The alert counts with it, as Finder does.
    var storageRoomPercent: Double? { guard let storageFree, let storageTotal, storageTotal > 0 else { return nil }; return Double(storageFree + storagePurgeable) / Double(storageTotal) * 100 }
    /// The free space with what macOS frees by itself. The warnings compare this with the limit.
    var storageRoom: Int64? { storageFree.map { $0 + storagePurgeable } }
    var isStorageLow: Bool { guard let storageRoom, let storageTotal else { return false }; return storageRoom < DiskLimit.bytes(total: storageTotal, chosen: storageLimit) }
    var hasStorageRoom: Bool { guard let storageRoom, let storageTotal else { return false }; return storageRoom > DiskLimit.end(DiskLimit.bytes(total: storageTotal, chosen: storageLimit)) }
}

/// What can be wrong with this Mac.
enum MacAlert: String, CaseIterable, Identifiable {
    case cpu, memory, swap, storage, storageFast, temperature, battery
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: "CPU busy for 5 minutes"
        case .memory: "High memory pressure"
        case .swap: "Swap grows fast"
        case .storage: "Disk almost full"
        case .storageFast: "Disk fills fast"
        case .temperature: "This Mac is too hot"
        case .battery: "Low battery"
        }
    }
    func line(_ reading: MacReading) -> String {
        switch self {
        case .cpu: reading.cpu.map { "CPU busy for 5 minutes, at \(Int($0.rounded()))%" } ?? title
        case .memory: title
        case .swap: reading.swapUsed.map { "Swap grows fast, \(MacFormat.memory($0)) used" } ?? title
        case .storage: reading.storageRoom.map { "Disk almost full, \(MacFormat.disk($0)) free" } ?? title
        case .storageFast: reading.diskFill.map { "Disk fills fast, full in about \(DiskFill.State.time($0.untilFull))" } ?? title
        case .temperature: reading.temperature.map { "This Mac is too hot, at \(Int($0.rounded())) °C" } ?? title
        case .battery: reading.battery.map { "Low battery, at \(Int($0.rounded()))%" } ?? title
        }
    }
}

/// The name of this Mac. `Host` can ask the network for names, so one answer stands for five minutes.
enum MacName {
    private static let lock = NSLock()
    private static var known: (name: String?, at: Date)?
    static var current: String? {
        lock.lock()
        defer { lock.unlock() }
        if let known, (0..<300).contains(Date().timeIntervalSince(known.at)) { return known.name }
        let name = Host.current().localizedName
        known = (name, Date())
        return name
    }
}

enum MacFormat {
    private static func short(_ value: Double, _ unit: String) -> String { value.formatted(.number.precision(.fractionLength(value < 9.95 ? 1 : 0))) + " " + unit }
    static func memory(_ bytes: UInt64) -> String { let gb = Double(bytes) / 1_073_741_824; return gb < 0.95 ? "\(bytes / 1_048_576) MB" : short(gb, "GB") }
    static func disk(_ bytes: Int64) -> String { let gb = Double(bytes) / 1e9; return gb >= 1_000 ? short(gb / 1_000, "TB") : short(gb, "GB") }
    static func rate(_ bytes: Double) -> String { bytes < 1e6 ? "\(Int((bytes / 1_000).rounded())) KB/s" : short(bytes / 1e6, "MB/s") }
}

/// Decides when a reading needs the person. A limit must hold for a while, and it ends at another limit, so a dot does not blink.
struct MacAttention {
    private struct Latch { var on = false; var since: Date? }
    private var latches: [MacAlert: Latch] = [:]
    private var swaps: [(time: Date, used: UInt64)] = []
    private var last: Date?

    private(set) var active: Set<MacAlert> = []

    mutating func update(_ r: MacReading) {
        // After a sleep, the time between two readings says nothing about the load.
        if let last, r.time.timeIntervalSince(last) > 120 || r.time < last { for key in latches.keys { latches[key]?.since = nil }; swaps = [] }
        last = r.time
        if let cpu = r.cpu { step(.cpu, bad: cpu >= 90, good: cpu < 75, after: 300, until: 60, r.time) }
        if let pressure = r.pressure { step(.memory, bad: pressure == .critical, good: pressure == .normal, after: 60, until: 0, r.time) }
        if let swap = r.swapUsed {
            swaps.append((r.time, swap)); swaps.removeAll { r.time.timeIntervalSince($0.time) > 600 }
            let growth = Double(swap) - Double(swaps.map(\.used).min() ?? swap)
            let tight = r.pressure.map { $0 != .normal } ?? false
            step(.swap, bad: tight && growth >= 2 * 1_073_741_824, good: growth < 512 * 1_048_576 || !tight, after: 0, until: 0, r.time)
        }
        if r.storageRoomPercent != nil { step(.storage, bad: r.isStorageLow, good: r.hasStorageRoom, after: 0, until: 0, r.time) }
        step(.storageFast, bad: r.diskFill != nil, good: r.diskFill == nil, after: 0, until: 0, r.time)
        // A build can heat the chip for a moment. Without a wait, Monitor gets "too hot" and "cooled down" again and again.
        step(.temperature, bad: r.isHot, good: !r.isHot, after: 60, until: 120, r.time)
        if let battery = r.battery { step(.battery, bad: battery <= 20 && r.isOnBattery, good: battery > 25 || !r.isOnBattery, after: 0, until: 0, r.time) }
        active = Set(latches.filter(\.value.on).keys)
    }
    /// The limit of this alert changed, so it is decided again.
    mutating func forget(_ alert: MacAlert) { latches[alert] = nil }
    private mutating func step(_ alert: MacAlert, bad: Bool, good: Bool, after: TimeInterval, until: TimeInterval, _ now: Date) {
        var latch = latches[alert] ?? Latch()
        if latch.on ? good : bad {
            let since = latch.since ?? now
            latch.since = since
            if now.timeIntervalSince(since) >= (latch.on ? until : after) { latch.on.toggle(); latch.since = nil }
        } else { latch.since = nil }
        latches[alert] = latch
    }
}

/// The readings of this Mac that a person can turn off. cState does not take a reading that is off, and it drops what it had.
@MainActor final class CSMacTracking: ObservableObject {
    static let shared = CSMacTracking()
    enum Reading: String, CaseIterable, Identifiable {
        case network, storage
        var id: String { rawValue }
        var title: String { switch self { case .network: "Network"; case .storage: "Storage" } }
        var icon: String { switch self { case .network: "globe"; case .storage: "hard-drive" } }
        /// What cState reads while it is on.
        var promise: String {
            switch self {
            case .network: "cState counts the bytes that this Mac sends and receives. While the Network page is open, it also counts them for each app and company. It never sees content, and it saves nothing unless you keep daily totals."
            case .storage: "cState reads the size of the disk. It reads the names, sizes and dates of files only when you click Scan, never what is in them."
            }
        }
    }
    @Published private(set) var off: Set<Reading>
    private static let key = "csReadingsOffV1"
    private init() { off = Set((UserDefaults.standard.stringArray(forKey: Self.key) ?? []).compactMap(Reading.init)) }
    func isOn(_ reading: Reading) -> Bool { !off.contains(reading) }
    func set(_ reading: Reading, on: Bool) {
        guard on != isOn(reading) else { return }
        if on { off.remove(reading) } else { off.insert(reading) }
        UserDefaults.standard.set(off.map(\.rawValue).sorted(), forKey: Self.key)
        if reading == .network { NetworkModel.shared.trackingChanged(isOn: on) }
        guard !on else { return }
        CSMacStats.shared.forget(reading)
        if reading == .storage { StorageModel.shared.forget() }
    }
}

/// What needs the person now, without what they have seen. It changes rarely, so the whole panel can follow it.
@MainActor final class CSMacAlerts: ObservableObject {
    static let shared = CSMacAlerts()
    @Published fileprivate(set) var now: [MacAlert] = []
}

@MainActor final class CSMacStats: ObservableObject {
    static let shared = CSMacStats()
    /// The last two minutes, newest last. One change for each sample, so the tiles draw once.
    @Published private(set) var history: [MacReading] = []
    var reading: MacReading? { history.last }
    var alerts: [MacAlert] { CSMacAlerts.shared.now }

    /// The slower readings: temperature, fans, battery and disk.
    var provider: () -> CStateDeviceSnapshot? = { nil }
    private var slow: (time: Date, device: CStateDeviceSnapshot)?
    private let sampler = SystemLoadSampler()
    private var attention = MacAttention()
    private var bytes: (time: Date, links: [String: (UInt32, UInt32)])?
    private var loop: Task<Void, Never>?
    private var pace: TimeInterval?
    private var wants: [String: TimeInterval] = [:]
    private var observer: AnyCancellable?, monitorObserver: AnyCancellable?
    private static let machineID = CompanionMachineFingerprint.deviceID()
    private static let seenKey = "csMacSeenV1"
    /// The disk space left, in percent, when the person clicked Seen.
    private var seenDisk = UserDefaults.standard.object(forKey: seenKey) as? Double
    private var seen: Set<MacAlert> = []

    private init() {
        if seenDisk != nil { seen.insert(.storage) }
        observer = CSPanelStore.shared.$layout.map(\.alertsOff).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }
        // Without this, no reading runs while the panel and the pages are closed.
        monitorObserver = MonitorBotDeviceAlerts.shared.$server.map { $0 != nil }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] on in MainActor.assumeIsolated { self?.want(on ? 60 : nil, for: "monitor") } }
    }

    /// Each view says how often it needs a reading, or nil for never. The fastest one wins.
    func want(_ seconds: TimeInterval?, for name: String) {
        wants[name] = seconds
        let seconds = wants.values.min()
        guard seconds != pace else { return }
        pace = seconds
        loop?.cancel(); loop = nil
        guard let seconds else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 10))
            }
        }
    }

    /// A page or the panel shows the readings now.
    var isLive: Bool { (pace ?? .infinity) <= 10 }

    private var warm: (time: Date, value: Double)?

    private static let queue = DispatchQueue(label: "app.cstate.stats", qos: .utility)
    func sample() async {
        if let last = reading?.time, (0..<1.5).contains(Date().timeIntervalSince(last)) { return }
        // The system controller answers slowly, so the main thread does not wait for it.
        let (power, top) = await withCheckedContinuation { (done: CheckedContinuation<(PowerReading, Double?), Never>) in
            Self.queue.async { let power = PowerReading.read(); done.resume(returning: (power, power.fanSpeeds.isEmpty ? nil : MacPowerSensors.shared.read("F0Mx"))) }
        }
        // Another pace started, and it reads by itself.
        guard !Task.isCancelled else { return }
        let now = power.time
        if slow == nil || now.timeIntervalSince(slow!.time) >= 10, let device = provider() { slow = (now, device) }
        let load = sampler.sample(at: now), device = slow?.device, machine = device?.machine
        var r = MacReading(time: now, cpu: load.cpuPercent, memoryUsed: load.memoryUsedBytes, memoryTotal: load.memoryTotalBytes, pressure: Self.pressure(), swapUsed: Self.swap())
        r.storagePurgeable = device?.storage?.purgeableBytes ?? 0; r.storageLimit = UserDefaults.standard.integer(forKey: DiskLimit.key)
        if CSMacTracking.shared.isOn(.storage) { r.diskFill = CStateDiskWatch.shared.fill }
        r.storageFree = device?.storage?.availableBytes; r.storageTotal = device?.storage?.totalBytes; r.storageName = device?.storage?.name
        r.temperature = machine?.temperatureCelsius
        r.fanRPM = device?.fans.map(\.actualRPM).max(); r.fanMaximum = device?.fans.compactMap(\.maximumRPM).max()
        r.battery = machine?.batteryPercent.map { Double($0) }; r.isCharging = machine.map { $0.isCharging } ?? false
        r.isHot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        if CSMacTracking.shared.isOn(.network) { network(&r) }
        memory(&r)
        Self.power(&r, power, top)
        r.chargerIsTooWeak = CStateChargerWatch.shared.isDraining
        // All cores can be asleep at once. The last real reading stands for half a minute.
        if let now = r.temperature { warm = (r.time, now) } else if let warm, r.time.timeIntervalSince(warm.time) < 30 { r.temperature = warm.value }
        history = history.filter { now.timeIntervalSince($0.time) <= 125 && $0.time < now } + [r]
        attention.update(r)
        settle()
        tellMonitor(r)
    }

    /// Monitor knows that the disk fills fast, and the disk was never under the limit.
    private var toldFill = false
    /// The limits are the ones of the dot. What the person marked as seen still goes to Monitor.
    private func tellMonitor(_ r: MacReading) {
        let alerts = MonitorBotDeviceAlerts.shared
        guard alerts.isOn else { return }
        let name = slow?.device.machine.name ?? "This Mac"
        let report = { (kind: MonitorBotDeviceReport.Kind, isProblem: Bool, title: String, detail: String?) in
            alerts.report(MonitorBotDeviceReport(device: name, deviceID: Self.machineID, kind: kind, isProblem: isProblem, title: title, detail: detail))
        }
        if CSMacTracking.shared.isOn(.storage), let free = r.storageRoom {
            let detail = "\(MacFormat.disk(free)) free" + (r.storageTotal.map { " of \(MacFormat.disk($0))." } ?? ".")
            if attention.active.contains(.storage) { toldFill = false; report(.storage, true, "The disk of \(name) is almost full", detail) }
            else if let fill = r.diskFill { toldFill = true; report(.storage, true, "The disk of \(name) fills fast", detail + " " + fill.text) }
            // After a restart of cState, the space can be between the two limits.
            else if r.hasStorageRoom || toldFill { report(.storage, false, "\(name) has disk space again", detail) }
        }
        let hot = attention.active.contains(.temperature)
        report(.heat, hot, hot ? "\(name) is too hot" : "\(name) cooled down", r.temperature.map { "\(Int($0.rounded())) °C now." })
    }

    /// Clears the dot until it gets worse: the disk loses another 2%, or the problem ends and starts again.
    func markSeen() {
        seen.formUnion(alerts)
        if alerts.contains(.storage), let free = reading?.storageRoomPercent { seenDisk = free; UserDefaults.standard.set(free, forKey: Self.seenKey) }
        settle()
    }
    /// The person picked another limit for the disk. What they had seen was about the old one.
    func diskLimitChanged() {
        seen.remove(.storage); seenDisk = nil; UserDefaults.standard.removeObject(forKey: Self.seenKey)
        attention.forget(.storage)
        guard var last = history.last else { return }
        last.storageLimit = UserDefaults.standard.integer(forKey: DiskLimit.key)
        history[history.count - 1] = last
        attention.update(last); settle()
    }
    private func settle() {
        guard let reading else { return }
        seen = seen.filter { attention.active.contains($0) || ($0 == .storage && reading.storageRoomPercent == nil) }
        if let free = reading.storageRoomPercent, let old = seenDisk, free <= old - 2 { seen.remove(.storage) }
        if reading.storageRoomPercent != nil, !seen.contains(.storage), seenDisk != nil { seenDisk = nil; UserDefaults.standard.removeObject(forKey: Self.seenKey) }
        let off = CSPanelStore.shared.layout.alertsOff
        let new = MacAlert.allCases.filter { attention.active.contains($0) && !seen.contains($0) && !off.contains($0) && (![.storage, .storageFast].contains($0) || CSMacTracking.shared.isOn(.storage)) }
        if new != alerts { CSMacAlerts.shared.now = new }
        if CSMacAttention.shared.thisMac != !new.isEmpty { CSMacAttention.shared.thisMac = !new.isEmpty }
    }

    /// Drops what the last two minutes hold about a reading that the person turned off.
    fileprivate func forget(_ reading: CSMacTracking.Reading) {
        switch reading {
        case .network: bytes = nil; history = history.map { var r = $0; r.down = nil; r.up = nil; return r }
        case .storage: slow = nil; history = history.map { var r = $0; r.storageFree = nil; r.storageTotal = nil; r.storageName = nil; r.diskFill = nil; return r }
        }
        settle()
    }

    private var swapped: (time: Date, bytes: UInt64)?
    /// The same parts as Activity Monitor.
    private func memory(_ r: inout MacReading) {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var vm = vm_statistics64_data_t(), page: vm_size_t = 0
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        guard result == KERN_SUCCESS, host_page_size(host, &page) == KERN_SUCCESS else { return }
        let size = UInt64(page), purgeable = UInt64(vm.purgeable_count), own = UInt64(vm.internal_page_count)
        r.memoryApps = ((own > purgeable ? own - purgeable : 0) + UInt64(vm.wire_count)) * size
        r.memoryCompressed = UInt64(vm.compressor_page_count) * size
        r.memoryFiles = (UInt64(vm.external_page_count) + purgeable) * size
        let bytes = (vm.swapins &+ vm.swapouts) &* size
        if let old = swapped, bytes >= old.bytes, r.time > old.time { r.swapRate = Double(bytes - old.bytes) / r.time.timeIntervalSince(old.time) }
        swapped = (r.time, bytes)
    }

    /// The same meters as the Power page, so both show the same watts. A Mac without them gives nothing here.
    private static func power(_ r: inout MacReading, _ power: PowerReading, _ top: Double?) {
        r.isPluggedIn = power.isPluggedIn; r.charger = power.charger
        // The cooling helper reads more sensors, so its numbers win.
        r.temperature = r.temperature ?? power.warmest
        r.fanSpeeds = power.fanSpeeds; r.fanRPM = r.fanRPM ?? power.fans
        r.fanMaximum = r.fanMaximum ?? top
        r.watts = power.total; r.wattsIn = power.cable?.watts; r.wattsFromBattery = power.fromBattery
    }

    private static func pressure() -> MacReading.Pressure? {
        var level: Int32 = 0, size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return MacReading.Pressure(rawValue: Int(level))
    }
    private static func swap() -> UInt64? {
        var usage = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }
    /// The traffic of the network ports of this Mac. The counters are 32 bits wide and start again at zero, so only steps count.
    private func network(_ r: inout MacReading) {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return }
        defer { freeifaddrs(first) }
        var links: [String: (UInt32, UInt32)] = [:]
        var next = first
        while let link = next?.pointee {
            next = link.ifa_next
            guard link.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = link.ifa_data else { continue }
            let name = String(cString: link.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let counts = data.assumingMemoryBound(to: if_data.self).pointee
            links[name] = (counts.ifi_ibytes, counts.ifi_obytes)
        }
        defer { bytes = (r.time, links) }
        guard let bytes, r.time.timeIntervalSince(bytes.time) > 0 else { return }
        let seconds = r.time.timeIntervalSince(bytes.time)
        var down = 0.0, up = 0.0
        for (name, now) in links { if let old = bytes.links[name] { down += Double(now.0 &- old.0); up += Double(now.1 &- old.1) } }
        r.down = down / seconds; r.up = up / seconds
    }
}
