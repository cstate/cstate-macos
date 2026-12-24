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

/// Decides when a charger can not keep up: over three minutes, the battery of a plugged-in Mac gives more than it gets.
/// The average counts, because a busy Mac goes up and down around the limit of its charger.
struct ChargerDrain {
    static let window: TimeInterval = 180
    private var samples: [(time: Date, watts: Double)] = []
    private(set) var isDraining = false

    /// `watts` go into the battery, so under zero it drains. Nil means that no charger is connected.
    mutating func update(_ now: Date, watts: Double?) {
        guard let watts else { samples = []; isDraining = false; return }
        // After a sleep, the old readings say nothing about now.
        if let last = samples.last?.time, now < last || now.timeIntervalSince(last) > 120 { samples = [] }
        samples.append((now, watts))
        while samples.count > 1, now.timeIntervalSince(samples[1].time) >= Self.window { samples.removeFirst() }
        guard now.timeIntervalSince(samples[0].time) >= Self.window else { return }
        let average = samples.map(\.watts).reduce(0, +) / Double(samples.count)
        // One short peak is not a weak charger, so most of the readings must drain.
        if average < -1, samples.filter({ $0.watts < 0 }).count * 2 > samples.count { isDraining = true }
        else if average >= 0 { isDraining = false }
    }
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
        drain.update(r.time, watts: r.isPluggedIn ? battery.volts * battery.amps : nil)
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
        content.body = Self.text(percent: IOKitPowerTelemetryProvider().read().batteryPercent, charger: r.charger, uses: r.total)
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
