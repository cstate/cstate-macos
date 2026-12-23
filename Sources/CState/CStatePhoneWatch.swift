import Foundation
import UserNotifications

/// Reads the iPhones and iPads every 5 minutes, for the sidebar and for one notification when a battery gets low.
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
        if iCloud { CSDevicesModel.shared.iCloudPhones = { await CSPhoneICloud.load() } }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if CSCloud.shared.signedIn || iCloud { await CSDevicesModel.shared.refresh(); self?.check(CSDevicesModel.shared.phones) }
                try? await Task.sleep(nanoseconds: 300_000_000_000)
            }
        }
    }

    /// Turning it on asks macOS for permission. False when the person said no.
    static func setEnabled(_ on: Bool) async -> Bool {
        if on, (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) != true { return false }
        UserDefaults.standard.set(on, forKey: enabledKey)
        return true
    }

    /// One notification for each discharge: a phone counts again after it was charged.
    private func check(_ phones: [CSLinkedPhone]) {
        phones.forEach(tellMonitor)
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        var told = Set(UserDefaults.standard.stringArray(forKey: Self.toldKey) ?? [])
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
        UserDefaults.standard.set(Array(told), forKey: Self.toldKey)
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
