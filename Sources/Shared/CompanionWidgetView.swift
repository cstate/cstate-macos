import SwiftUI
import WidgetKit

enum CStateWidgetMetric {
    case overview, battery, thermal, fan, agents, power, connection
}


struct CStateStatusEntry: TimelineEntry {
    let date: Date
    let showMacName: Bool
    let missingConfiguredMac: Bool
    let snapshot: CompanionWidgetSnapshot?
    let freshness: CompanionWidgetRefreshPlan.Freshness
    let freshnessLabel: String
}


struct CStateWidgetView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    var previewFamily: WidgetFamily? = nil
    private var family: WidgetFamily { previewFamily ?? environmentFamily }
    let entry: CStateStatusEntry
    let fixedMetric: CStateWidgetMetric?

    private var metric: CStateWidgetMetric { fixedMetric ?? .overview }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot { content(snapshot) } else { emptyState }
        }
        .containerBackground(for: .widget) { Color.black.opacity(0.001) }
    }

    @ViewBuilder private func content(_ snapshot: CompanionWidgetSnapshot) -> some View {
        switch family {
        case .accessoryInline:
            Text(inlineText(snapshot))
        case .accessoryCircular:
            Gauge(value: gaugeValue(snapshot), in: 0...1) {
                Image(systemName: metricSymbol)
            } currentValueLabel: {
                Text(lockScreenValue(snapshot))
            }
            .gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: metricSymbol).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(primaryValue(snapshot)).font(.headline).lineLimit(1)
                    freshnessRow().font(.caption2)
                }
                Spacer(minLength: 0)
            }
        case .systemLarge, .systemExtraLarge:
            largeContent(snapshot)
        case .systemMedium:
            wideContent(snapshot)
        default:
            compactContent(snapshot)
        }
    }

    private func compactContent(_ snapshot: CompanionWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if entry.showMacName {
                Text(snapshot.macName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: metricSymbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(.tint)
                .padding(.bottom, 5)
            Text(primaryValue(snapshot))
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let mode = activeMode(snapshot) {
                Label(mode.title, systemImage: mode.symbol)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
            freshnessRow().font(.caption.weight(.semibold))
        }
    }

    private func wideContent(_ snapshot: CompanionWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                if entry.showMacName {
                    Text(snapshot.macName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                freshnessRow().font(.caption.weight(.semibold))
            }
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: metricSymbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.tint)
                Text(primaryValue(snapshot))
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if metric == .overview, let temperature = snapshot.temperatureCelsius {
                    Label("\(Int(temperature.rounded()))°", systemImage: "thermometer.medium")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if let mode = activeMode(snapshot) {
                Label(mode.title, systemImage: mode.symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
        }
    }

    private func largeContent(_ snapshot: CompanionWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if entry.showMacName {
                    Text(snapshot.macName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                freshnessRow().font(.caption.weight(.semibold))
            }
            Spacer(minLength: 0)
            Image(systemName: metricSymbol)
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(.tint)
                .padding(.bottom, 8)
            Text(primaryValue(snapshot))
                .font(.system(size: 56, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let mode = activeMode(snapshot) {
                Label(mode.title, systemImage: mode.symbol)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            Spacer(minLength: 0)
            if metric == .overview {
                HStack(spacing: 18) {
                    if let temperature = snapshot.temperatureCelsius {
                        Label("\(Int(temperature.rounded()))°", systemImage: "thermometer.medium")
                    }
                    if let rpm = snapshot.fanRPM {
                        Label("\(Int(rpm.rounded()))", systemImage: "fan.fill")
                    }
                    if snapshot.isCharging {
                        Image(systemName: "bolt.fill")
                    }
                }
                .font(.headline.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: !entry.missingConfiguredMac ? "laptopcomputer.and.iphone" : "laptopcomputer.slash")
            Text(!entry.missingConfiguredMac ? "Open cState" : "Mac unavailable")
                .font(.caption)
                .multilineTextAlignment(.center)
        }
    }

    private var freshnessColor: Color {
        switch entry.freshness {
        case .reporting: .green
        case .recent: .yellow
        case .stale: .orange
        case .noData: .secondary
        }
    }

    private func freshnessRow() -> some View {
        HStack(spacing: 5) {
            Circle().fill(freshnessColor).frame(width: 7, height: 7)
            Text(entry.freshnessLabel)
        }
        .foregroundStyle(entry.freshness == .stale ? .secondary : .primary)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityLabel(entry.freshnessLabel)
    }

    private func activeMode(_ snapshot: CompanionWidgetSnapshot) -> (title: String, symbol: String)? {
        guard metric == .overview, entry.freshness != .stale else { return nil }
        if snapshot.isKeepingAwake == true { return ("Keeping awake", "cup.and.saucer.fill") }
        if snapshot.enhancedCooling == true { return ("Enhanced cooling", "fan.fill") }
        return nil
    }

    private var metricSymbol: String {
        switch metric {
        case .overview: "laptopcomputer"
        case .battery: "battery.75percent"
        case .thermal: "thermometer.medium"
        case .fan: "fan"
        case .agents: "terminal"
        case .power: "bolt.fill"
        case .connection: "icloud"
        }
    }

    private func primaryValue(_ snapshot: CompanionWidgetSnapshot) -> String {
        switch metric {
        case .overview, .battery: return batteryText(snapshot)
        case .thermal: return temperatureText(snapshot)
        case .fan: return snapshot.fanRPM.map { "\(Int($0.rounded())) RPM" } ?? "—"
        case .agents:
            guard entry.freshness != .stale, let count = snapshot.confirmedActiveSessionCount else { return "—" }
            return count > 0 ? "Active" : "Quiet"
        case .power: return snapshot.isCharging ? "Charging" : "Battery"
        case .connection: return entry.freshness == .reporting ? "Online" : "Last seen"
        }
    }

    private func inlineText(_ snapshot: CompanionWidgetSnapshot) -> String {
        let name = entry.showMacName ? "\(snapshot.macName): " : ""
        return "\(name)\(metric == .connection ? entry.freshnessLabel : primaryValue(snapshot))"
    }

    private func lockScreenValue(_ snapshot: CompanionWidgetSnapshot) -> String {
        switch metric {
        case .battery, .overview: return snapshot.batteryPercent.map { "\(Int($0.rounded()))" } ?? "–"
        case .thermal: return snapshot.temperatureCelsius.map { "\(Int($0.rounded()))°" } ?? "–"
        case .fan: return snapshot.fanRPM.map { "\(Int($0.rounded() / 100))" } ?? "–"
        case .agents: return snapshot.confirmedActiveSessionCount.map { $0 > 0 && entry.freshness != .stale } == true ? "●" : "–"
        case .power: return snapshot.isCharging ? "+" : "–"
        case .connection: return entry.freshness == .reporting ? "●" : "–"
        }
    }

    private func gaugeValue(_ snapshot: CompanionWidgetSnapshot) -> Double {
        switch metric {
        case .battery, .overview, .power: return min(max((snapshot.batteryPercent ?? 0) / 100, 0), 1)
        case .thermal: return min(max((snapshot.temperatureCelsius ?? 20) / 100, 0), 1)
        case .fan: return min(max((snapshot.fanRPM ?? 0) / 6_000, 0), 1)
        case .agents: return snapshot.confirmedActiveSessionCount.map { $0 > 0 && entry.freshness != .stale } == true ? 1 : 0.2
        case .connection: return entry.freshness == .reporting ? 1 : 0.2
        }
    }

    private func batteryText(_ value: CompanionWidgetSnapshot) -> String { value.batteryPercent.map { "\(Int($0.rounded()))%" } ?? "Battery —" }
    private func temperatureText(_ value: CompanionWidgetSnapshot) -> String { value.temperatureCelsius.map { "\(Int($0.rounded()))°C" } ?? "—" }
}
