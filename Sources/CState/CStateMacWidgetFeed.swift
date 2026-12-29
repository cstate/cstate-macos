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
        if let mac = thisMac {
            var here = CSDeviceWidgetData.Device(mac, here: true)
            // This Mac reports all the time. A new time every 2 minutes is enough to say that it is here.
            here.seen = Date(timeIntervalSinceReferenceDate: (mac.lastSeen.timeIntervalSinceReferenceDate / 120).rounded(.down) * 120)
            list.append(here)
        }
        list += devices.otherMacs.map { CSDeviceWidgetData.Device($0) } + devices.phones.compactMap { CSDeviceWidgetData.Device($0) }
        let usage = thisMac?.usage
        let data = CSDeviceWidgetData(devices: list, limits: (usage?.limits ?? []).map(CSDeviceWidgetData.Limit.init), weekDollars: usage.map(\.weekDollars),
                                      main: thisMac?.deviceID, usageMac: thisMac?.deviceID, updated: Date())
        // Figures move all the time. Write only when what a widget shows changed. The widgets read them again every 5 minutes.
        var compare = data; compare.updated = last?.updated ?? data.updated
        guard compare != last else { return }
        let old = last
        last = data
        data.save()
        guard data.needsReload(after: old, last: reloadedAt) else { return }
        reloadedAt = Date()
        CSDeviceWidgetData.kinds.forEach { WidgetCenter.shared.reloadTimelines(ofKind: $0) }
    }
}
