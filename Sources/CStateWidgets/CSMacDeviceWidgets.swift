import AppIntents
import SwiftUI
import WidgetKit

// The device widgets of the Mac: Macs, batteries and AI usage, and two Control Center controls for this Mac.
// The app writes the figures to the app group (CSDeviceWidgetData); these views only read them.

private struct CSDeviceEntry: TimelineEntry { let date: Date; let data: CSDeviceWidgetData? }

private struct CSDeviceProvider: TimelineProvider {
    func placeholder(in context: Context) -> CSDeviceEntry { CSDeviceEntry(date: Date(), data: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (CSDeviceEntry) -> Void) {
        completion(CSDeviceEntry(date: Date(), data: context.isPreview ? .sample : CSDeviceWidgetData.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CSDeviceEntry>) -> Void) {
        completion(Timeline(entries: [CSDeviceEntry(date: Date(), data: CSDeviceWidgetData.load())], policy: .after(Date().addingTimeInterval(300))))
    }
}

// MARK: Macs

struct CStateMacsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CSDeviceWidgetData.macsKind, provider: CSDeviceProvider()) { entry in
            CSMacsWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Macs")
        .description("Heat, power, battery and agents of your Macs.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct CSMacsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CSDeviceEntry
    var body: some View {
        let macs = entry.data?.macs ?? []
        VStack(alignment: .leading, spacing: family == .systemSmall ? 4 : 8) {
            CSWidgetHeader(title: "Macs", symbol: "laptopcomputer")
            if macs.isEmpty {
                Spacer(minLength: 0)
                CSWidgetEmpty(text: entry.data == nil ? "Open cState once" : "No Macs yet")
            } else if family == .systemSmall, let mac = macs.first {
                Spacer(minLength: 0)
                Text(mac.name).font(CSWidgetFont.font(.headline)).lineLimit(1)
                Text(Self.figures(mac)).font(CSWidgetFont.font(.caption)).foregroundStyle(.secondary).lineLimit(2)
                if macs.count > 1 { Text("\(macs.count - 1) more").font(CSWidgetFont.font(.caption2)).foregroundStyle(.tertiary) }
            } else {
                ForEach(macs.prefix(family == .systemLarge ? 7 : 3)) { mac in
                    HStack(spacing: 8) {
                        Image(systemName: mac.battery == nil ? "macmini" : "laptopcomputer").foregroundStyle(mac.stale ? .tertiary : .secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(mac.thisMac ? "\(mac.name) (this Mac)" : mac.name).font(CSWidgetFont.font(.subheadline, .semibold)).lineLimit(1)
                            Text(mac.stale ? "Not reachable" : Self.figures(mac)).font(CSWidgetFont.font(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let battery = mac.battery { CSWidgetBattery(percent: battery, low: mac.low, charging: mac.charging) }
                    }.opacity(mac.stale ? 0.6 : 1)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "cstate-companion://open/devices"))
    }

    static func figures(_ mac: CSDeviceWidgetData.Device) -> String {
        var parts: [String] = []
        if let heat = mac.heat { parts.append("\(heat) °C") }
        if let watts = mac.watts { parts.append("\(watts) W") }
        if let agents = mac.agents, agents > 0 { parts.append(agents == 1 ? "1 agent" : "\(agents) agents") }
        return parts.isEmpty ? "Online" : parts.joined(separator: " · ")
    }
}

// MARK: Batteries

struct CStateBatteriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CSDeviceWidgetData.batteriesKind, provider: CSDeviceProvider()) { entry in
            CSBatteriesWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Batteries")
        .description("The battery of each Mac, iPhone and iPad of your cState account.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct CSBatteriesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CSDeviceEntry
    var body: some View {
        // The lowest first: that is the one to charge.
        let list = (entry.data?.devices ?? []).filter { $0.battery != nil }.sorted { ($0.battery ?? 100) < ($1.battery ?? 100) }
        VStack(alignment: .leading, spacing: 6) {
            CSWidgetHeader(title: "Batteries", symbol: "battery.75percent")
            if list.isEmpty {
                Spacer(minLength: 0)
                CSWidgetEmpty(text: entry.data == nil ? "Open cState once" : "No battery reports yet")
            } else {
                ForEach(list.prefix(family == .systemSmall ? 3 : 4)) { device in
                    HStack(spacing: 6) {
                        Image(systemName: device.kind == "mac" ? "laptopcomputer" : device.kind == "pad" ? "ipad" : "iphone").foregroundStyle(.secondary).frame(width: 16)
                        Text(device.name).font(CSWidgetFont.font(.caption)).lineLimit(1)
                        Spacer(minLength: 4)
                        CSWidgetBattery(percent: device.battery ?? 0, low: device.low, charging: device.charging)
                    }.opacity(device.stale ? 0.6 : 1)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "cstate-companion://open/devices"))
    }
}

// MARK: AI usage

struct CStateUsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CSDeviceWidgetData.usageKind, provider: CSDeviceProvider()) { entry in
            CSUsageWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("AI usage")
        .description("How much of each Claude Code and Codex limit this Mac used, and when it resets.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct CSUsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CSDeviceEntry
    var body: some View {
        let limits = entry.data?.limits ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                CSWidgetHeader(title: "AI usage", symbol: "gauge.with.dots.needle.50percent")
                if let dollars = entry.data?.weekDollars, dollars > 0, family != .systemSmall {
                    Text("Week \(dollars.formatted(.currency(code: "USD").precision(.fractionLength(0))))").font(CSWidgetFont.font(.caption)).foregroundStyle(.secondary)
                }
            }
            if limits.isEmpty {
                Spacer(minLength: 0)
                CSWidgetEmpty(text: entry.data == nil ? "Open cState once" : "No limits yet. They show once an agent ran.")
            } else {
                ForEach(limits.prefix(family == .systemSmall ? 2 : 3)) { limit in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(limit.title).font(CSWidgetFont.font(.caption, .semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(Int(limit.used.rounded()))%").font(CSWidgetFont.font(.caption)).monospacedDigit().foregroundStyle(limit.close ? .red : .secondary)
                        }
                        ProgressView(value: min(max(limit.used, 0), 100), total: 100).tint(limit.close ? .red : Color(red: 0.953, green: 0.420, blue: 0.196))
                        if family != .systemSmall { Text(limit.line).font(CSWidgetFont.font(.caption2)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "cstate-companion://open/ai"))
    }
}

// MARK: Parts

private struct CSWidgetHeader: View {
    let title: String
    let symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(CSWidgetFont.font(.caption, .semibold)).foregroundStyle(.secondary).lineLimit(1)
    }
}

private struct CSWidgetEmpty: View {
    let text: String
    var body: some View { Text(text).font(CSWidgetFont.font(.caption)).foregroundStyle(.secondary).lineLimit(3) }
}

private struct CSWidgetBattery: View {
    let percent: Int
    let low: Bool
    let charging: Bool
    var body: some View {
        HStack(spacing: 3) {
            if charging { Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(.secondary) }
            Text("\(percent)%").font(CSWidgetFont.font(.caption, .semibold)).monospacedDigit().foregroundStyle(low ? .red : .primary)
        }
        .accessibilityLabel("Battery \(percent) percent\(charging ? ", charging" : "")")
    }
}

// MARK: Controls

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
