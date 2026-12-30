import Foundation
import UserNotifications

/// Reads the iPhones, iPads and other Macs every 5 minutes, for the sidebar and for one notification when a battery gets low.
@MainActor final class CStatePhoneWatch: ObservableObject {
    static let shared = CStatePhoneWatch()
    static let enabledKey = "phoneBatteryAlertsV1"
    /// The notifications page of cState in System Settings.
    static var settings: URL { URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + (Bundle.main.bundleIdentifier ?? ""))! }
    private static let toldKey = "phoneBatteryToldV1"
    private var task: Task<Void, Never>?

    /// `iCloud` is false in a build that may not open the iCloud container.
    func start(iCloud: Bool) {
        guard task == nil else { return }
        CSDevicesModel.shared.thisDeviceID = CompanionMachineFingerprint.deviceID()
        if iCloud { CSDevicesModel.shared.iCloudPhones = { await CSPhoneICloud.load() } }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if CSCloud.shared.signedIn || iCloud {
                    await CSDevicesModel.shared.refresh()
                    self?.check(CSDevicesModel.shared.phones)
                    self?.check(CSDevicesModel.shared.otherMacs)
                }
                CStateMacWidgetFeed.write()
                try? await Task.sleep(nanoseconds: 300_000_000_000)
            }
        }
    }

    /// Turning it on asks macOS for permission. False when the person said no.
    static func setEnabled(_ on: Bool, key: String = enabledKey) async -> Bool {
        if on, (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) != true { return false }
        UserDefaults.standard.set(on, forKey: key)
        return true
    }

    /// One notification for each discharge: a phone counts again after it was charged.
    private func check(_ phones: [CSLinkedPhone]) {
        phones.forEach(tellMonitor)
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        let before = Set(UserDefaults.standard.stringArray(forKey: Self.toldKey) ?? [])
        var told = before
        for phone in phones where phone.status != nil {
            guard phone.batteryIsLow, let percent = phone.status?.batteryPercent else {
                if phone.status?.isCharging == true || (phone.status?.batteryPercent ?? 0) > 20 { told.remove(phone.id) }
                continue
            }
            guard told.insert(phone.id).inserted else { continue }
            let content = UNMutableNotificationContent()
            content.title = "\(phone.name) is at \(percent)%"
            content.body = "It is not charging. \(phone.updatedText)."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "phone-battery-" + phone.id, content: content, trigger: nil))
        }
        if told != before { UserDefaults.standard.set(Array(told), forKey: Self.toldKey) }
    }

    /// Other Macs of the account: the same rule as for phones. An old report never counts as low.
    private func check(_ macs: [CompanionMacStatus]) {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        let before = Set(UserDefaults.standard.stringArray(forKey: Self.toldKey) ?? [])
        var told = before
        for mac in macs {
            guard let percent = mac.batteryPercent.map({ Int($0.rounded()) }) else { continue }
            guard mac.batteryIsLow, !mac.isStale else {
                if mac.isCharging || percent > 20 { told.remove(mac.deviceID) }
                continue
            }
            guard told.insert(mac.deviceID).inserted else { continue }
            let content = UNMutableNotificationContent()
            content.title = "\(mac.displayName) is at \(percent)%"
            content.body = mac.chargerIsTooWeak == true ? "Its charger is too weak." : "It is not charging."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "mac-battery-" + mac.deviceID, content: content, trigger: nil))
        }
        if told != before { UserDefaults.standard.set(Array(told), forKey: Self.toldKey) }
    }

    /// The same rule as the notification, with its own switch. An old report of a low battery is not a recovery.
    private func tellMonitor(_ phone: CSLinkedPhone) {
        guard let status = phone.status else { return }
        let percent = status.batteryPercent, report = { (isProblem: Bool, title: String, detail: String?) in
            MonitorBotDeviceAlerts.shared.report(MonitorBotDeviceReport(device: phone.name, deviceID: phone.id, kind: .battery, isProblem: isProblem, title: title, detail: detail))
        }
        if phone.batteryIsLow, let percent { report(true, "\(phone.name) is at \(percent)%", "It is not charging.") }
        else if status.isCharging { report(false, "\(phone.name) is charging", percent.map { "It is at \($0)%." }) }
        else if let percent, percent > 20 { report(false, "\(phone.name) is at \(percent)%", nil) }
    }
}

/// Decides when a charger can not keep up. Over ten minutes, all of this must be true: the battery of a plugged-in Mac
/// loses at least 1 % of its charge, and the Mac uses about as much as the charger can give.
/// macOS also drains a battery on purpose, when it is full or over the charge limit. Then the charger has power left, so it is not weak.
struct ChargerDrain {
    struct Sample {
        var time: Date
        /// Goes into the battery, so under zero it drains.
        var watts: Double
        /// From 0 to 1.
        var charge: Double?
        /// What the whole Mac uses, and what the charger can give.
        var uses: Double?, charger: Double?
    }
    static let window: TimeInterval = 600
    /// A charger that can keep up again shows it sooner.
    static let recovery: TimeInterval = 180
    private var samples: [Sample] = []
    private(set) var isDraining = false
    /// The average over the window. One reading can be far from it.
    var uses: Double? { Self.average(samples.compactMap(\.uses)) }

    /// Nil means that no charger is connected.
    mutating func update(_ now: Date, _ sample: Sample?) {
        guard let sample else { samples = []; isDraining = false; return }
        // After a sleep, the old readings say nothing about now.
        if let last = samples.last?.time, now < last || now.timeIntervalSince(last) > 120 { samples = [] }
        samples.append(sample)
        while samples.count > 1, now.timeIntervalSince(samples[1].time) >= Self.window { samples.removeFirst() }
        if isDraining {
            // A full battery that rests still gives a little.
            guard now.timeIntervalSince(samples[0].time) >= Self.recovery,
                  let recent = Self.average(samples.filter { now.timeIntervalSince($0.time) <= Self.recovery }.map(\.watts)) else { return }
            // The old readings must not start the same alert again.
            if recent > -1 { isDraining = false; samples = [sample] }
            return
        }
        guard now.timeIntervalSince(samples[0].time) >= Self.window,
              let before = samples[0].charge, let charge = sample.charge, before - charge >= 0.01,
              let average = Self.average(samples.map(\.watts)), average < -1,
              // One short peak is not a weak charger, so most of the readings must drain.
              samples.filter({ $0.watts < 0 }).count * 2 > samples.count else { return }
        // Some simple chargers do not say what they can give. Then the lost charge decides.
        if let uses, let charger = sample.charger, charger > 0, uses < charger * 0.8 { return }
        isDraining = true
    }

    private static func average(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
}

/// Reads the charger and the battery of this Mac every 30 seconds, for one notification when the charger is too weak.
/// The iPhone gets the same fact with the status of this Mac.
@MainActor final class CStateChargerWatch {
    static let shared = CStateChargerWatch()
    static let enabledKey = "weakChargerAlertsV1"
    static let hasBattery = PowerReading.read().battery != nil
    private static let queue = DispatchQueue(label: "app.cstate.charger", qos: .utility)
    private static let notification = "weak-charger"
    private var drain = ChargerDrain()
    /// The last notification for the charger that is connected now.
    private var toldAt: Date?
    private var toldThisTime = false
    private var task: Task<Void, Never>?
    var isDraining: Bool { drain.isDraining }

    func start() {
        guard task == nil, Self.hasBattery else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let reading = await withCheckedContinuation { done in Self.queue.async { done.resume(returning: PowerReading.read()) } }
                self?.check(reading)
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private func check(_ r: PowerReading) {
        guard let battery = r.battery else { return }
        let charge = battery.charge.flatMap { now in battery.full.map { now / $0 } }
        drain.update(r.time, r.isPluggedIn ? .init(time: r.time, watts: battery.volts * battery.amps, charge: charge, uses: r.total, charger: r.charger) : nil)
        if !r.isPluggedIn { toldAt = nil }
        guard drain.isDraining else {
            if toldThisTime { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notification]) }
            toldThisTime = false
            return
        }
        // A Mac that goes back and forth between charging and draining says so at most twice an hour.
        guard UserDefaults.standard.bool(forKey: Self.enabledKey), !toldThisTime, toldAt.map({ r.time.timeIntervalSince($0) >= 1_800 }) ?? true else { return }
        toldThisTime = true; toldAt = r.time
        let content = UNMutableNotificationContent()
        content.title = "Your charger is too weak"
        content.body = Self.text(percent: IOKitPowerTelemetryProvider().read().batteryPercent, charger: r.charger, uses: drain.uses)
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notification, content: content, trigger: nil))
    }

    static func text(percent: Double?, charger: Double?, uses: Double?) -> String {
        var parts = ["The battery drains while this Mac is plugged in" + (percent.map { ". It is at \(Int($0.rounded()))%." } ?? ".")]
        if let charger, let uses, uses > 0 { parts.append("This Mac uses \(Int(uses.rounded())) W and the charger is \(Int(charger.rounded())) W.") }
        parts.append("Use a stronger charger or close busy apps.")
        return parts.joined(separator: " ")
    }
}

/// The free space at which cState warns. The person picks it, or it is 50 GB, and 10% of a disk under 500 GB.
/// Free space counts what macOS deletes by itself, as Finder does.
enum DiskLimit {
    static let key = "diskAlertGBV1"
    static func standard(total: Int64) -> Int64 { min(50_000_000_000, total / 10) }
    static func bytes(total: Int64, chosen: Int = UserDefaults.standard.integer(forKey: key)) -> Int64 { chosen > 0 ? Int64(chosen) * 1_000_000_000 : standard(total: total) }
    /// The warning ends a little above the limit, so it does not come and go.
    static func end(_ limit: Int64) -> Int64 { limit + max(limit / 5, 2_000_000_000) }
}

/// Decides when a disk fills so fast that the person must act now: at least 10 GB went in ten minutes, it does not stop,
/// and at this pace the free space is at the limit within half an hour.
struct DiskFill {
    struct State: Equatable {
        var lost: Int64
        var during: TimeInterval
        var untilFull: TimeInterval
        /// "It lost 38 GB in 3 minutes. At this pace, the disk is full in about 5 minutes."
        var text: String { "It lost \(MacFormat.disk(lost)) in \(Self.time(during)). At this pace, the disk is full in about \(Self.time(untilFull))." }
        static func time(_ seconds: TimeInterval) -> String {
            let minutes = max(1, Int((seconds / 60).rounded()))
            if minutes < 90 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
            return "\(Int((seconds / 3_600).rounded())) hours"
        }
    }
    static let window: TimeInterval = 600, recent: TimeInterval = 120, ahead: TimeInterval = 1_800
    static let least: Int64 = 10_000_000_000
    private var samples: [(time: Date, room: Int64)] = []
    private(set) var state: State?
    /// The last reading was clearly lower than the one before, so the next one must come soon.
    private(set) var isFalling = false

    mutating func update(_ now: Date, room: Int64, limit: Int64) {
        // After a sleep, the old readings say nothing about the pace.
        if let last = samples.last?.time, now < last || now.timeIntervalSince(last) > 180 { samples = []; state = nil }
        isFalling = samples.last.map { $0.room - room >= 200_000_000 } ?? false
        samples.append((now, room)); samples.removeAll { now.timeIntervalSince($0.time) > Self.window }
        let late = samples.filter { now.timeIntervalSince($0.time) <= Self.recent }
        guard let first = late.first, let highest = samples.max(by: { $0.room < $1.room }) else { return }
        let span = now.timeIntervalSince(first.time), fell = first.room - room
        // macOS counts the space that it can free again now and then. That is one step, so one step is not enough.
        let steps = zip(late, late.dropFirst()).filter { $0.room - $1.room >= 200_000_000 }.count
        guard span >= 60, fell >= 1_000_000_000, steps >= 2 else { if span >= 60 { state = nil }; return }
        let pace = Double(fell) / span, lost = highest.room - room
        guard state != nil || lost >= Self.least && Double(room - limit) / pace <= Self.ahead else { return }
        state = State(lost: lost, during: now.timeIntervalSince(highest.time), untilFull: Double(room) / pace)
    }
}

/// Reads the free space of the disk every minute, and every 15 seconds while it falls. It never looks at files.
@MainActor final class CStateDiskWatch {
    static let shared = CStateDiskWatch()
    static let enabledKey = "diskAlertsV1"
    private static let toldKey = "diskAlertToldV1", notification = "disk-space"
    private static let queue = DispatchQueue(label: "app.cstate.disk", qos: .utility)
    private var rule = DiskFill()
    private var room: Int64?, limit: Int64 = 0
    private var toldFast: Date?
    /// The person knows that the disk is under the limit. It stays over a restart of cState.
    private var toldLow: Bool {
        get { UserDefaults.standard.bool(forKey: Self.toldKey) }
        set { if newValue != toldLow { UserDefaults.standard.set(newValue, forKey: Self.toldKey) } }
    }
    private var task: Task<Void, Never>?
    var fill: DiskFill.State? { rule.state }

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if CSMacTracking.shared.isOn(.storage) {
                    let disk = await withCheckedContinuation { done in Self.queue.async { done.resume(returning: CStateStorageSnapshot.read()) } }
                    if let disk { self?.check(disk, Date()) }
                } else { self?.rule = DiskFill() }
                try? await Task.sleep(nanoseconds: self?.rule.isFalling == true ? 15_000_000_000 : 60_000_000_000)
            }
        }
    }

    /// The new limit counts at the next reading. A disk that is over it now can warn again later.
    func limitChanged(total: Int64) {
        limit = DiskLimit.bytes(total: total)
        if let room, room >= limit { toldLow = false }
    }

    private func check(_ disk: CStateStorageSnapshot, _ now: Date) {
        let room = disk.availableBytes + disk.purgeableBytes
        self.room = room; limit = DiskLimit.bytes(total: disk.totalBytes)
        rule.update(now, room: room, limit: limit)
        let isLow = room < (toldLow ? DiskLimit.end(limit) : limit)
        if !isLow, toldLow { toldLow = false; UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notification]) }
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        if isLow, !toldLow {
            toldLow = true
            if fill != nil { toldFast = now }
            tell("Your disk is almost full", "\(MacFormat.disk(room)) is free, and your limit is \(MacFormat.disk(limit)).")
        } else if fill != nil, toldFast.map({ now.timeIntervalSince($0) >= 3_600 }) ?? true {
            toldFast = now
            tell("Your disk fills fast", "\(MacFormat.disk(room)) is free.")
        }
    }
    private func tell(_ title: String, _ text: String) {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = [text, fill?.text].compactMap { $0 }.joined(separator: " "); content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notification, content: content, trigger: nil))
    }
}
