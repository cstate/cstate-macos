import SwiftUI

/// The readings of this Mac as tiles, and one line for each thing that needs attention. The floating panel and This Mac use it.
struct CStateMacTiles: View {
    let tiles: [CSPanelLayout.Tile]
    let style: CSPanelLayout.TileStyle
    var open: (() -> Void)? = nil
    @ObservedObject private var stats = CSMacStats.shared
    @ObservedObject private var alerts = CSMacAlerts.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let r = stats.reading {
                let faces = tiles.filter { $0 != .battery }.compactMap { face($0, r) }
                VStack(spacing: 8) {
                    ForEach(Array(stride(from: 0, to: faces.count, by: 2)), id: \.self) { start in
                        HStack(spacing: 8) { ForEach(faces[start..<min(start + 2, faces.count)], id: \.title) { tile($0) } }.fixedSize(horizontal: false, vertical: true)
                    }
                    if tiles.contains(.battery), let battery = r.battery { CStatePowerLine(reading: r, battery: battery, moves: style != .number, needsAttention: alerts.now.contains(.battery)) { MacPowerModel.shared.openPage() } }
                }
            } else { CSMacLoading("Reading this Mac…") }
            if let r = stats.reading, !alerts.now.isEmpty {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(alerts.now) { alert in
                            HStack(spacing: 7) { CSMacAttentionDot().accessibilityHidden(true); Text(alert.line(r)).csFont(.body, .medium).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button("Seen") { stats.markSeen() }.csButton().help("Hide the dot until it gets worse")
                }.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: alerts.now)
    }

    private struct Face {
        var title: String, value: String, note: String?, corner: String? = nil
        /// The full part for a ring, the parts for blocks, or the points of a line.
        var part: Double? = nil, blocks: [Double]? = nil, line: [(ago: Double, value: Double)] = []
        var help: String? = nil
        var alert: MacAlert? = nil
        /// The page of this reading, when it has one.
        var page: (() -> Void)? = nil
    }

    private func tile(_ face: Face) -> some View {
        let picture: CSMacStatTile.Picture = switch style {
        case .number: .none
        case .ring: face.part.map { .ring($0) } ?? .none
        case .graph, .automatic: face.blocks.map { .blocks($0) } ?? .line(face.line)
        }
        let text = [[face.title, face.value, face.note].compactMap { $0 }.joined(separator: " "), face.help].compactMap { $0 }.joined(separator: "\n")
        return CSMacStatTile(title: face.title, value: face.value, note: face.note, corner: face.corner, picture: picture, needsAttention: face.alert.map(alerts.now.contains) ?? false, action: face.page ?? open)
            .help(face.page != nil ? text + "\nClick for \(face.title)" : open == nil ? text : text + "\nClick for This Mac")
    }

    /// The history of one reading, with heights from 0 to 1.
    private func line(_ now: Date, _ value: (MacReading) -> Double?) -> [(ago: Double, value: Double)] {
        stats.history.compactMap { r in value(r).map { (now.timeIntervalSince(r.time), $0) } }
    }

    /// A reading that this Mac does not have gives no tile.
    private func face(_ tile: CSPanelLayout.Tile, _ r: MacReading) -> Face? {
        switch tile {
        case .cpu:
            // The first reading has nothing to compare with yet.
            return Face(title: tile.title, value: r.cpu.map { "\(Int($0.rounded()))%" } ?? "—", note: nil, part: r.cpu.map { $0 / 100 }, line: line(r.time) { $0.cpu.map { $0 / 100 } }, help: "All cores, last 2 minutes", alert: .cpu)
        case .memory:
            guard let used = r.memoryUsed, let total = r.memoryTotal, total > 0 else { return nil }
            let parts: [UInt64] = r.memoryApps.map { [$0, r.memoryCompressed ?? 0, r.memoryFiles ?? 0] } ?? [used]
            let state: String? = switch r.pressure { case .warning: "tight"; case .critical: "too full"; default: nil }
            return Face(title: tile.title, value: MacFormat.memory(used), note: state ?? "of \(MacFormat.memory(total))", part: Double(used) / Double(total), blocks: parts.map { Double($0) / Double(total) },
                        help: r.memoryApps == nil ? nil : "Dark: apps and system \(MacFormat.memory(parts[0]))\nMiddle: compressed \(MacFormat.memory(parts[1]))\nLight: files kept for speed \(MacFormat.memory(parts[2]))", alert: .memory)
        case .swap:
            guard let used = r.swapUsed else { return nil }
            // The size hardly moves. The traffic says if this Mac waits for its disk now.
            let top = max(stats.history.compactMap(\.swapRate).max() ?? 0, 20e6), rate = r.swapRate ?? 0
            return Face(title: tile.title, value: MacFormat.memory(used), note: rate < 100_000 ? "idle" : MacFormat.rate(rate), line: line(r.time) { $0.swapRate.map { $0 / top } }, help: "The line shows memory that moves to and from the disk", alert: .swap)
        case .storage:
            guard let free = r.storageFree, let part = r.storageFreePercent else { return nil }
            return Face(title: tile.title, value: MacFormat.disk(free), note: "free", corner: "\(min(Int((100 - part).rounded()), 99))% full", part: 1 - part / 100, blocks: [1 - part / 100], help: r.storageTotal.map { "of \(MacFormat.disk($0))" }, alert: .storage, page: { StorageModel.shared.openPage() })
        case .temperature:
            guard let now = r.temperature else { return nil }
            return Face(title: tile.title, value: "\(Int(now.rounded())) °C", note: nil, part: (now - 20) / 90, line: line(r.time) { $0.temperature.map { ($0 - 20) / 90 } }, alert: .temperature)
        case .fans:
            guard let now = r.fanRPM else { return nil }
            let top = max(r.fanMaximum ?? 0, stats.history.compactMap(\.fanRPM).max() ?? 0, 1)
            return Face(title: tile.title, value: now.formatted(.number.precision(.fractionLength(0))), note: "RPM", part: now / top, line: line(r.time) { $0.fanRPM.map { $0 / top } }, alert: nil)
        case .battery:
            // It has a line of its own.
            return nil
        case .network:
            guard r.down != nil || stats.history.count < 2 else { return nil }
            let top = max(stats.history.map { ($0.down ?? 0) + ($0.up ?? 0) }.max() ?? 0, 100_000) * 1.1
            return Face(title: tile.title, value: "↓ " + MacFormat.rate(r.down ?? 0), note: "↑ " + MacFormat.rate(r.up ?? 0), part: nil, line: line(r.time) { r in r.down.map { ($0 + (r.up ?? 0)) / top } }, alert: nil)
        }
    }
}

/// The battery and where the power comes from, on one line. The dots run faster when this Mac uses more.
private struct CStatePowerLine: View {
    let reading: MacReading
    let battery: Double
    let moves: Bool
    let needsAttention: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) { face }.buttonStyle(CSPressStyle())
        .help(words + "\nClick for Power").accessibilityElement(children: .ignore).accessibilityLabel("Battery and power").accessibilityValue(words).accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
    }
    private var face: some View {
        HStack(spacing: 6) {
            CSIcon(icon, .fill, size: 19).foregroundStyle(needsAttention ? CSColor.action : reading.isPluggedIn ? CSTone.green.text : CSMac.icon)
            Text("\(Int(battery.rounded()))%").monospacedDigit().csFont(.body, .semibold).fixedSize()
            if needsAttention { CSMacAttentionDot() }
            if let watts = reading.watts {
                if reading.isPluggedIn { CSIcon("plug", size: 16).foregroundStyle(CSMac.icon).padding(.leading, 6) }
                // 5 W is a slow walk and 100 W is a rush.
                if moves { CSMacPowerFlow(speed: (8 + min(watts, 120) * 0.6).rounded()).frame(maxWidth: .infinity).frame(height: 10) } else { Spacer(minLength: 4) }
                CSIcon("laptop", size: 17).foregroundStyle(CSMac.icon)
                Text("\(Int(watts.rounded())) W").monospacedDigit().csFont(.body, .semibold).fixedSize()
            } else {
                Text(state).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10).csHeight(38)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private var state: String { reading.isCharging ? "charging" : reading.isPluggedIn ? "plugged in" : "on battery" }
    private var icon: String { reading.isCharging ? "battery-charging" : battery <= 10 ? "battery-empty" : battery <= 25 ? "battery-low" : battery <= 60 ? "battery-medium" : battery < 95 ? "battery-high" : "battery-full" }
    private var words: String {
        var lines = ["Battery \(Int(battery.rounded()))%, \(state)"]
        if let watts = reading.watts {
            lines.append("This Mac uses \(Int(watts.rounded())) W")
            if let given = reading.wattsIn {
                lines.append("The charger gives \(Int(given.rounded())) W" + (reading.charger.map { " of \(Int($0)) W" } ?? ""))
                // Under a heavy load a small charger is not enough, and the battery helps.
                if reading.wattsFromBattery >= 1 { lines.append("The battery adds \(Int(reading.wattsFromBattery.rounded())) W") }
            }
        }
        return lines.joined(separator: "\n")
    }
}
