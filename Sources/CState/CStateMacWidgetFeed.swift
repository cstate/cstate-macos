import Foundation
import WidgetKit

// Feeds the Mac widgets and controls. It writes a short copy of this Mac, the other Macs and the phones to the app group,
// and it runs what a Control Center control asks for. A control runs in the widget extension, so it cannot reach
// this Mac's keep-awake itself: it leaves a request in the app group and posts a Darwin notification.

@MainActor
enum CStateMacWidgetFeed {
    private static var thisMac: CompanionMacStatus?
    private static var last: CSDeviceWidgetData?
    private static var reloadedAt = Date.distantPast
    private static var keepAwake: ((Bool) -> Void)?
    private static var blackout: (() -> Void)?

    /// Called once at launch with what the controls may do.
    static func start(keepAwake: @escaping (Bool) -> Void, blackout: @escaping () -> Void) {
        self.keepAwake = keepAwake
        self.blackout = blackout
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
            Task { @MainActor in CStateMacWidgetFeed.takeRequest() }
        }, CSDeviceWidgetData.requestNote as CFString, nil, .deliverImmediately)
        takeRequest()
    }

    private static func takeRequest() {
        let defaults = UserDefaults(suiteName: CSStatusSummary.group)
        guard let request = defaults?.string(forKey: CSDeviceWidgetData.requestKey) else { return }
        defaults?.removeObject(forKey: CSDeviceWidgetData.requestKey)
        switch request {
        case "awake-on": keepAwake?(true)
        case "awake-off": keepAwake?(false)
        case "blackout": blackout?()
        default: break
        }
    }

    /// The keep-awake control shows this. Called each time the state of this Mac changes.
    static func publish(keepAwake on: Bool) {
        let defaults = UserDefaults(suiteName: CSStatusSummary.group)
        guard defaults?.object(forKey: CSDeviceWidgetData.keepAwakeKey) as? Bool != on else { return }
        defaults?.set(on, forKey: CSDeviceWidgetData.keepAwakeKey)
        if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
    }

    /// The newest status of this Mac, as it goes to the iPhone.
    static func update(thisMac status: CompanionMacStatus) {
        thisMac = status
        write()
    }

    /// The other Macs and the phones, after each read of the account and iCloud.
    static func write() {
        let devices = CSDevicesModel.shared
        var list: [CSDeviceWidgetData.Device] = []
        if let mac = thisMac { list.append(device(mac, thisMac: true)) }
        list += devices.otherMacs.map { device($0, thisMac: false) }
        list += devices.phones.filter { $0.status != nil }.map { phone in
            CSDeviceWidgetData.Device(id: phone.id, name: phone.name, kind: phone.status?.kind == "pad" ? "pad" : "phone",
                                      battery: phone.status?.batteryPercent, charging: phone.status?.isCharging == true,
                                      low: phone.batteryIsLow, stale: phone.isStale)
        }
        let usage = thisMac?.usage
        let limits = (usage?.limits ?? []).map {
            CSDeviceWidgetData.Limit(id: $0.id, agent: $0.agent, title: $0.title, used: $0.used, resetsAt: $0.resetsAt, line: $0.text(), close: $0.isClose)
        }
        let data = CSDeviceWidgetData(devices: list, limits: limits, weekDollars: usage.map(\.weekDollars), updated: Date())
        // Figures move all the time. Write only when what a widget shows changed, and reload at most once a minute.
        var compare = data; compare.updated = last?.updated ?? data.updated
        guard compare != last else { return }
        last = data
        data.save()
        guard Date().timeIntervalSince(reloadedAt) > 60 else { return }
        reloadedAt = Date()
        for kind in [CSDeviceWidgetData.macsKind, CSDeviceWidgetData.batteriesKind, CSDeviceWidgetData.usageKind] {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    private static func device(_ mac: CompanionMacStatus, thisMac: Bool) -> CSDeviceWidgetData.Device {
        CSDeviceWidgetData.Device(id: mac.deviceID, name: mac.displayName, kind: "mac",
                                  battery: mac.batteryPercent.map { Int($0.rounded()) }, charging: mac.isCharging,
                                  low: mac.batteryIsLow, stale: !thisMac && mac.isStale,
                                  heat: mac.cooling?.temperatureCelsius.map { Int($0.rounded()) },
                                  watts: mac.estimatedWatts.map { Int($0.rounded()) },
                                  agents: mac.confirmedActiveSessionCount, thisMac: thisMac)
    }
}
