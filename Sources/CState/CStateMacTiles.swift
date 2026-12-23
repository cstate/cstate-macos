import SwiftUI

/// The readings of this Mac as tiles, and one line for each thing that needs attention. The floating panel and This Mac use it.
struct CStateMacTiles: View {
    let tiles: [CSPanelLayout.Tile]
    let style: CSPanelLayout.TileStyle
    /// Only the sizes that differ from the standard one.
    var sizes: [CSPanelLayout.Tile: CSPanelLayout.TileSize] = [:]
    /// The editor of the panel shows the tiles without their menus and without the attention lines.
    var isEditing = false
    var customize: (() -> Void)? = nil
    var open: (() -> Void)? = nil
    @ObservedObject private var stats = CSMacStats.shared
    @ObservedObject private var alerts = CSMacAlerts.shared
    @ObservedObject private var tracking = CSMacTracking.shared
    /// The floating panel opens This Mac. There, a reading that is off has no tile.
    private var isPanel: Bool { open != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let r = stats.reading {
                CSTileFlow {
                    ForEach(shown(r), id: \.tile) { item in one(item.tile, item.face, r).layoutValue(key: CSTileFlow.IsHalf.self, value: size(item.tile) == .half && !isEditing) }
                }
            } else { CSMacLoading("Reading this Mac…") }
            if let r = stats.reading, !alerts.now.isEmpty, !isEditing {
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

    private func size(_ tile: CSPanelLayout.Tile) -> CSPanelLayout.TileSize { sizes[tile] ?? tile.standardSize }
    /// The tiles that this Mac has a reading for, each with its face. A face walks over two minutes of readings, so it is made once.
    private func shown(_ r: MacReading) -> [(tile: CSPanelLayout.Tile, face: Face?)] {
        tiles.compactMap { tile in
            if isLine(tile) { return r.battery != nil || !isPanel ? (tile, nil) : nil }
            return face(tile, r).map { (tile, $0) }
        }
    }
    /// A wide battery is a line with the way of the power. The editor needs that room for its buttons.
    private func isLine(_ tile: CSPanelLayout.Tile) -> Bool { tile == .battery && size(tile) != .half && !isEditing }

    @ViewBuilder private func one(_ tile: CSPanelLayout.Tile, _ face: Face?, _ r: MacReading) -> some View {
        if isLine(tile) {
            CStatePowerLine(reading: r, battery: r.battery, moves: style != .number, needsAttention: alerts.now.contains(.battery)) { MacPowerModel.shared.openPage() }
                .contextMenu { Button("Open Power") { MacPowerModel.shared.openPage() }; items(tile) }
        } else if let face { self.tile(face, tile) }
    }

    /// What a right click offers on every tile: its size and its place in the floating panel.
    @ViewBuilder private func items(_ tile: CSPanelLayout.Tile) -> some View {
        let panel = CSPanelStore.shared
        if isPanel {
            Divider()
            Menu("Size") {
                ForEach(tile.sizes, id: \.self) { option in
                    Toggle(option.title, isOn: Binding(get: { size(tile) == option }, set: { _ in panel.layout.resize(tile, option) }))
                }
            }
            Button("Move Up") { panel.layout.move(tile, by: -1) }.disabled(tiles.first == tile)
            Button("Move Down") { panel.layout.move(tile, by: 1) }.disabled(tiles.last == tile)
            Button("Remove from Panel") { panel.layout.tiles.removeAll { $0 == tile } }
            if let customize { Divider(); Button("Customize…", action: customize) }
        } else {
            Divider()
            if panel.layout.tiles.contains(tile) { Button("Remove from Floating Panel") { panel.layout.tiles.removeAll { $0 == tile } } }
            else { Button("Add to Floating Panel") { panel.layout.tiles.append(tile) } }
        }
    }

    private struct Face {
        var title: String, value: String, note: String?, corner: String? = nil
        /// The full part for a ring, the parts for blocks, or the points of a line.
        var part: Double? = nil, blocks: [Double]? = nil, line: [(ago: Double, value: Double)] = []
        var help: String? = nil
        var alert: MacAlert? = nil
        /// The page of this reading, when it has one.
        var page: (() -> Void)? = nil
        /// The reading that a right click turns on or off.
        var reading: CSMacTracking.Reading? = nil
        var isOff = false
    }

    private func tile(_ face: Face, _ tile: CSPanelLayout.Tile) -> some View {
        let isTall = size(tile) == .large
        let picture: CSMacStatTile.Picture = switch isTall ? .graph : style {
        case _ where face.isOff: .none
        case .number: .none
        case .ring: face.part.map { .ring($0) } ?? .none
        case .graph, .automatic: face.blocks.map { .blocks($0) } ?? .line(face.line)
        }
        let text = [[face.title, face.value, face.note].compactMap { $0 }.joined(separator: " "), face.help].compactMap { $0 }.joined(separator: "\n")
        return CSMacStatTile(title: face.title, value: face.value, note: face.note, corner: isEditing ? nil : face.corner, picture: picture, needsAttention: face.alert.map(alerts.now.contains) ?? false, isTall: isTall && !face.isOff, action: face.page ?? open)
            .help(face.isOff ? "cState does not read this. Click to turn it on." : face.page != nil ? text + "\nClick for \(face.title)" : open == nil ? text : text + "\nClick for This Mac")
            .contextMenu {
                if !face.isOff {
                    if let page = face.page { Button("Open \(face.title)", action: page) }
                    if let open { Button("Open This Mac", action: open) }
                    Button("Copy Reading") { CSClipboard.copy(text.components(separatedBy: "\n")[0]) }
                }
                items(tile)
                if let reading = face.reading {
                    Divider()
                    Button(face.isOff ? "Turn On \(reading.title) Readings" : "Turn Off \(reading.title) Readings") { tracking.set(reading, on: face.isOff) }
                }
            }
    }

    /// The tile of a reading that is off. It keeps its place, so the person can turn it on again.
    private func off(_ reading: CSMacTracking.Reading) -> Face? {
        isPanel ? nil : Face(title: reading.title, value: "Off", note: "Turn on", page: { tracking.set(reading, on: true) }, reading: reading, isOff: true)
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
            guard tracking.isOn(.storage) else { return off(.storage) }
            guard let free = r.storageFree, let part = r.storageFreePercent else { return nil }
            let canGo = StorageModel.shared.canGoBytes
            return Face(title: tile.title, value: MacFormat.disk(free), note: "free", corner: "\(min(Int((100 - part).rounded()), 99))% full", part: 1 - part / 100, blocks: [1 - part / 100], help: [r.storageTotal.map { "of \(MacFormat.disk($0))" }, canGo > 0 ? "\(StorageFormat.size(canGo)) can go" : nil].compactMap { $0 }.joined(separator: "\n"),
                        alert: .storage, page: { StorageModel.shared.openPage() }, reading: .storage)
        case .cooling:
            let fans = r.fanRPM.map { $0 < 1 ? "fans off" : $0.formatted(.number.precision(.fractionLength(0))) + " RPM" }
            if let now = r.temperature {
                return Face(title: tile.title, value: "\(Int(now.rounded())) °C", note: fans, part: (now - 20) / 90, line: line(r.time) { $0.temperature.map { ($0 - 20) / 90 } }, help: "The line shows the temperature", alert: .temperature)
            }
            if let now = r.fanRPM {
                let top = max(r.fanMaximum ?? 0, stats.history.compactMap(\.fanRPM).max() ?? 0, 1)
                return Face(title: tile.title, value: fans ?? "", note: nil, part: now / top, line: line(r.time) { $0.fanRPM.map { $0 / top } }, help: "The line shows the speed of the fans")
            }
            // macOS always says how warm it is, also where the sensors cannot be read.
            let heat = switch ProcessInfo.processInfo.thermalState { case .fair: "A little warm"; case .serious: "Hot"; case .critical: "Too hot"; default: "Normal" }
            return Face(title: tile.title, value: heat, note: nil, help: "What macOS says about the heat", alert: .temperature)
        case .battery:
            guard let now = r.battery else { return nil }
            return Face(title: tile.title, value: "\(Int(now.rounded()))%", note: r.isCharging ? "charging" : r.isPluggedIn ? "plugged in" : r.watts.map { "\(Int($0.rounded())) W" }, part: now / 100, blocks: [now / 100], help: "Click for Power", alert: .battery, page: { MacPowerModel.shared.openPage() })
        case .network:
            guard tracking.isOn(.network) else { return off(.network) }
            guard r.down != nil || stats.history.count < 2 else { return nil }
            let top = max(stats.history.map { ($0.down ?? 0) + ($0.up ?? 0) }.max() ?? 0, 100_000) * 1.1
            return Face(title: tile.title, value: "↓ " + MacFormat.rate(r.down ?? 0), note: "↑ " + MacFormat.rate(r.up ?? 0), part: nil, line: line(r.time) { r in r.down.map { ($0 + (r.up ?? 0)) / top } }, alert: nil, page: { NetworkModel.shared.openPage() }, reading: .network)
        }
    }
}

/// Half tiles stand two in a row. Every other tile has a row of its own. The tiles of a row are equally high.
/// One layout for all rows lets a tile keep its identity when it moves to another row.
struct CSTileFlow: Layout {
    struct IsHalf: LayoutValueKey { static let defaultValue = true }
    var gap: CGFloat = 8

    /// The frames by width. SwiftUI asks for the size a few times and then for the places, and it makes a new cache when a tile changes.
    func makeCache(subviews: Subviews) -> [CGFloat: [CGRect]] { [:] }
    private func frames(_ width: CGFloat, _ views: Subviews, _ cache: inout [CGFloat: [CGRect]]) -> [CGRect] {
        if let known = cache[width] { return known }
        let frames = frames(width, views)
        cache[width] = frames
        return frames
    }
    private func frames(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var frames: [CGRect] = [], y: CGFloat = 0, index = 0
        let half = (width - gap) / 2
        func height(_ i: Int, _ width: CGFloat) -> CGFloat { views[i].sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        while index < views.count {
            if views[index][IsHalf.self] {
                let pair = index + 1 < views.count && views[index + 1][IsHalf.self]
                let high = max(height(index, half), pair ? height(index + 1, half) : 0)
                frames.append(CGRect(x: 0, y: y, width: half, height: high))
                if pair { frames.append(CGRect(x: half + gap, y: y, width: half, height: high)) }
                index += pair ? 2 : 1; y += high + gap
            } else {
                let high = height(index, width)
                frames.append(CGRect(x: 0, y: y, width: width, height: high))
                index += 1; y += high + gap
            }
        }
        return frames
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: [CGRect]]) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 292, height: 0)).width
        return CGSize(width: width, height: frames(width, subviews, &cache).last?.maxY ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: [CGRect]]) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews, &cache)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The tiles of the floating panel as they are, to drag, resize and remove. The ones that are not in the panel wait under them.
struct CSPanelTileEditor: View {
    @ObservedObject private var store = CSPanelStore.shared
    @ObservedObject private var stats = CSMacStats.shared
    @State private var reader = "tiles " + UUID().uuidString
    @State private var frames: [CSPanelLayout.Tile: CGRect] = [:]
    @State private var held: CSPanelLayout.Tile?
    @State private var grab = CGSize.zero
    @State private var pointer = CGPoint.zero
    /// The tile that the held one changed places with last. The pointer must leave it before they change again.
    @State private var passed: CSPanelLayout.Tile?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let space = "csPanelTiles"
    private var motion: Animation? { reduceMotion ? nil : CSMac.ease(0.2) }

    /// The tiles this Mac has a reading for.
    private var possible: [CSPanelLayout.Tile] {
        guard let r = stats.reading else { return CSPanelLayout.Tile.allCases }
        return CSPanelLayout.Tile.allCases.filter { $0 != .battery || r.battery != nil }
    }

    var body: some View {
        let shown = store.layout.tiles.filter(possible.contains), rest = possible.filter { !shown.contains($0) }
        VStack(alignment: .leading, spacing: 8) {
            if shown.isEmpty { Text("No tiles. Add one here.").csFont(.body).foregroundStyle(CSColor.secondary) }
            CSTileFlow {
                ForEach(shown, id: \.self) { tile in cell(tile, shown).layoutValue(key: CSTileFlow.IsHalf.self, value: store.layout.size(tile) == .half) }
            }
            .coordinateSpace(name: Self.space)
            if !rest.isEmpty {
                SecurityWrap(spacing: 6, lineSpacing: 6) {
                    ForEach(rest, id: \.self) { tile in
                        Button { withAnimation(motion) { store.layout.tiles.append(tile) } } label: { CSLabel(tile.title, icon: "plus") }.csButton().help("Add \(tile.title) to the panel").accessibilityLabel("Add \(tile.title)")
                    }
                }
            }
        }
        .csMacSeen { CSMacStats.shared.want($0 ? 5 : nil, for: reader) }
        .onDisappear { CSMacStats.shared.want(nil, for: reader) }
    }

    private func cell(_ tile: CSPanelLayout.Tile, _ shown: [CSPanelLayout.Tile]) -> some View {
        let size = store.layout.size(tile), isHeld = held == tile
        return CStateMacTiles(tiles: [tile], style: store.layout.drawnStyle, sizes: [tile: size], isEditing: true, open: {})
            .allowsHitTesting(false).accessibilityHidden(true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    Button { withAnimation(motion) { store.layout.resize(tile, next(tile)) } } label: { Text(size.title).csFont(.callout, .semibold).padding(.horizontal, 8).csHeight(22).background(CSMac.page, in: Capsule()).contentShape(Capsule()) }
                        .buttonStyle(CSPressStyle()).help("Change the size. Next: \(next(tile).title.lowercased())").accessibilityLabel("Size of \(tile.title)").accessibilityValue(size.title)
                    Button { remove(tile) } label: { CSIcon("x", .bold, size: 11).csWidth(22).csHeight(22).background(CSMac.page, in: Circle()).contentShape(Circle()) }
                        .buttonStyle(CSPressStyle()).help("Remove \(tile.title) from the panel").accessibilityLabel("Remove \(tile.title)")
                }.padding(6)
            }
            .contextMenu {
                ForEach(tile.sizes, id: \.self) { option in Toggle(option.title, isOn: Binding(get: { store.layout.size(tile) == option }, set: { _ in withAnimation(motion) { store.layout.resize(tile, option) } })) }
                Divider()
                Button("Move Up") { withAnimation(motion) { store.layout.move(tile, by: -1) } }.disabled(shown.first == tile)
                Button("Move Down") { withAnimation(motion) { store.layout.move(tile, by: 1) } }.disabled(shown.last == tile)
                Divider()
                Button("Remove from Panel") { remove(tile) }
            }
            .offset(isHeld ? CGSize(width: pointer.x - grab.width - (frames[tile]?.minX ?? 0), height: pointer.y - grab.height - (frames[tile]?.minY ?? 0)) : .zero)
            // After the offset, so this is the place in the layout and not the place under the pointer.
            .background { GeometryReader { g in Color.clear.onAppear { frames[tile] = g.frame(in: .named(Self.space)) }.onChange(of: g.frame(in: .named(Self.space))) { frames[tile] = $0 } } }
            .zIndex(isHeld ? 1 : 0)
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space)).onChanged { drag(tile, $0) }.onEnded { _ in withAnimation(motion) { held = nil; passed = nil } })
            .help("Drag to move")
            .accessibilityElement(children: .contain).accessibilityLabel(tile.title)
            .accessibilityAction(named: "Move up") { store.layout.move(tile, by: -1) }.accessibilityAction(named: "Move down") { store.layout.move(tile, by: 1) }
    }

    private func next(_ tile: CSPanelLayout.Tile) -> CSPanelLayout.TileSize {
        let all = tile.sizes, now = all.firstIndex(of: store.layout.size(tile)) ?? 0
        return all[(now + 1) % all.count]
    }
    private func remove(_ tile: CSPanelLayout.Tile) { withAnimation(motion) { store.layout.tiles.removeAll { $0 == tile } } }

    private func drag(_ tile: CSPanelLayout.Tile, _ value: DragGesture.Value) {
        if held != tile {
            let origin = frames[tile]?.origin ?? .zero
            held = tile; passed = nil
            grab = CGSize(width: value.startLocation.x - origin.x, height: value.startLocation.y - origin.y)
        }
        pointer = value.location
        let over = frames.first { $0.key != tile && store.layout.tiles.contains($0.key) && $0.value.contains(pointer) }?.key
        guard let over else { passed = nil; return }
        guard over != passed, let from = store.layout.tiles.firstIndex(of: tile), let to = store.layout.tiles.firstIndex(of: over) else { return }
        passed = over
        withAnimation(motion) { store.layout.tiles.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to) }
    }
}

/// The battery and where the power comes from, on one line. The dots run faster when this Mac uses more.
private struct CStatePowerLine: View {
    let reading: MacReading
    /// Nil on a Mac without a battery. Its power still has a page.
    let battery: Double?
    let moves: Bool
    let needsAttention: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) { face }.buttonStyle(CSPressStyle())
        .help(words + "\nClick for Power").accessibilityElement(children: .ignore).accessibilityLabel(battery == nil ? "Power" : "Battery and power").accessibilityValue(words).accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
    }
    private var face: some View {
        HStack(spacing: 6) {
            if let battery { CSMacBattery(percent: Int(battery.rounded()), charging: reading.isCharging) } else { CSIcon("plug", size: 16).foregroundStyle(CSMac.icon) }
            if needsAttention { CSMacAttentionDot() }
            if let watts = reading.watts {
                if battery != nil, reading.isPluggedIn { CSIcon("plug", size: 16).foregroundStyle(CSMac.icon).padding(.leading, 6) }
                // 5 W is a slow walk and 100 W is a rush.
                if moves { CSMacPowerFlow(speed: (8 + min(watts, 120) * 0.6).rounded()).frame(maxWidth: .infinity).frame(height: 10) } else { Spacer(minLength: 4) }
                CSIcon(battery == nil ? "desktop" : "laptop", size: 17).foregroundStyle(CSMac.icon)
                Text("\(Int(watts.rounded())) W").monospacedDigit().csFont(.body, .semibold).fixedSize()
            } else {
                Text(state).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10).csHeight(38)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private var state: String { battery == nil ? "Power from the wall" : reading.isCharging ? "charging" : reading.isPluggedIn ? "plugged in" : "on battery" }
    private var words: String {
        var lines = [battery.map { "Battery \(Int($0.rounded()))%, \(state)" } ?? state]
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
