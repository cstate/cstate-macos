import AppIntents
import SwiftUI
import WidgetKit

// Two Control Center controls for this Mac. They run in the extension, so they leave a request for the app.

/// Starts or ends a keep-awake session with no end time on this Mac.
@available(macOS 26.0, *)
struct CSKeepAwakeControlIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Keep this Mac awake"
    static var isDiscoverable = false
    @Parameter(title: "Awake") var value: Bool
    func perform() async throws -> some IntentResult {
        CSMacControlRequest.send(value ? "awake-on" : "awake-off")
        UserDefaults(suiteName: CSStatusSummary.group)?.set(value, forKey: CSDeviceWidgetData.keepAwakeKey)
        return .result()
    }
}

/// Turns the display of this Mac off. The Mac keeps running.
@available(macOS 26.0, *)
struct CSBlackoutControlIntent: AppIntent {
    static var title: LocalizedStringResource = "Blackout the display"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult {
        CSMacControlRequest.send("blackout")
        return .result()
    }
}

/// A control leaves its request in the app group and wakes the app with a Darwin notification.
private enum CSMacControlRequest {
    static func send(_ request: String) {
        UserDefaults(suiteName: CSStatusSummary.group)?.set(request, forKey: CSDeviceWidgetData.requestKey)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(CSDeviceWidgetData.requestNote as CFString), nil, nil, true)
    }
}

@available(macOS 26.0, *)
struct CStateKeepAwakeControl: ControlWidget {
    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }
        func currentValue() async throws -> Bool { UserDefaults(suiteName: CSStatusSummary.group)?.bool(forKey: CSDeviceWidgetData.keepAwakeKey) ?? false }
    }
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "CStateKeepAwakeControl", provider: Provider()) { isOn in
            ControlWidgetToggle("Keep awake", isOn: isOn, action: CSKeepAwakeControlIntent()) { on in
                Label(on ? "Awake" : "Off", systemImage: on ? "cup.and.heat.waves.fill" : "cup.and.saucer")
            }
            .tint(Color(red: 0.953, green: 0.420, blue: 0.196))
        }
        .displayName("Keep this Mac awake")
        .description("Starts or ends a cState session with no end time. cState must be running.")
    }
}

@available(macOS 26.0, *)
struct CStateBlackoutControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "CStateBlackoutControl") {
            ControlWidgetButton(action: CSBlackoutControlIntent()) { Label("Blackout display", systemImage: "moon.fill") }
        }
        .displayName("Blackout display")
        .description("Turns the display off. The Mac and its agents keep running. cState must be running.")
    }
}
