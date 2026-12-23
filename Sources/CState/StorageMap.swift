import SwiftUI

// The disk as the "c" of cState. The arc is what is in use, its opening is the free room, and orange is what can go.

/// What the pointer is on. The map and the list beside it share it, and nothing else draws again when it moves.
@MainActor final class StorageHover: ObservableObject {
    @Published private(set) var node: StorageNode?
    /// The pointer moves far more often than it changes from one thing to the next.
    func set(_ new: StorageNode?) { if new !== node { node = new } }
}

/// The part of the disk that the map shows. Positions run from 0 to 1 over the whole disk, so a zoom is a change of three numbers.
struct StorageWindow: Equatable {
    var start = 0.0, end = 1.0, depth = 0.0

    init() {}
    @MainActor init(_ node: StorageNode, top: StorageNode) {
        var start = 0.0, size = 1.0
        for one in node.line.dropFirst() {
            guard let above = one.parent, above.bytes > 0 else { break }
            let before = above.children.prefix { $0 !== one }.reduce(Int64(0)) { $0 + $1.bytes }
            start += size * Double(before) / Double(above.bytes)
            size *= Double(one.bytes) / Double(above.bytes)
        }
        self.start = start; end = start + size; depth = Double(node.line.count - 1)
    }
}

/// The colours of folders. Orange is not one of them: it always means "can go". They stay apart for color-blind people too, next to each other and next to orange.
enum StorageHue {
    private static let dark: [UInt32] = [0x5B9DEB, 0xD062B4, 0x3BB273, 0xA07CEB, 0x1FA6B8], light: [UInt32] = [0x2F78D6, 0xC2439C, 0x127A4E, 0x7A55DB, 0x0E8FA3]
    static let count = 5
    /// How strong the colour is in each ring. The folder is the strongest, and what is in it steps back.
    private static let steps = [1, 0.74, 0.56, 0.43, 0.33]

    private static func parts(_ hex: UInt32) -> SIMD3<Double> { SIMD3(Double(hex >> 16 & 255), Double(hex >> 8 & 255), Double(hex & 255)) / 255 }
    /// Everything after the largest things is grey.
    static func parts(_ hue: Int?, _ level: Double, _ scheme: ColorScheme) -> SIMD3<Double> {
        let full = parts(hue.map { scheme == .dark ? dark[$0] : light[$0] } ?? (scheme == .dark ? 0x8E8E93 : 0x8A8A8E)), card = parts(scheme == .dark ? 0x252527 : 0xF4F3F0)
        let level = min(max(level, 0), Double(steps.count - 1)), low = Int(level), high = min(low + 1, steps.count - 1)
        let strength = steps[low] + (steps[high] - steps[low]) * (level - Double(low))
        return card + (full - card) * strength
    }
    static func color(_ parts: SIMD3<Double>) -> Color { Color(.sRGB, red: parts.x, green: parts.y, blue: parts.z) }
    static func color(_ hue: Int?, _ scheme: ColorScheme) -> Color { color(parts(hue, 0, scheme)) }
}

struct StorageMap: View {
    @ObservedObject var model: StorageModel
    @ObservedObject var hover: StorageHover
    let top: StorageNode, place: StorageNode, volume: StorageVolume
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var last: StorageNode?

    /// The opening of the c. It has a least size, because a full disk must still look like a c.
    static func opening(free: Int64, total: Int64) -> Double { min(max(Double(free) / Double(max(total, 1)), 0.09), 0.9) }

    var body: some View {
        let picked = model.pickedBytes
        let opening = Self.opening(free: volume.free + picked, total: volume.total)
        GeometryReader { g in
            let size = min(g.size.width, g.size.height), shape = StorageRing.Shape(size: size)
            ZStack {
                StorageRing(top: top, place: place, before: model.before, hues: model.hues(in: place), huesBefore: model.hues(in: model.before),
                            window: StorageWindow(place, top: top), opening: opening, sweep: shown ? 1 : 0, pull: picked > 0 ? 1 : 0,
                            hover: hover.node, canGo: model.tinted, picked: Set(model.picked.map(\.id)))
                    .animation(reduceMotion ? nil : .timingCurve(0.65, 0, 0.15, 1, duration: 0.55), value: place.id)
                    .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.45), value: picked)
                    .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.8), value: shown)
                    .contentShape(Circle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { hover.set(node(at: point, shape, opening)) } else { hover.set(nil) }
                    }
                    .onTapGesture { point in press(node(at: point, shape, opening), point, shape) }
                    .contextMenu { if let node = hover.node ?? last, node.isPlace { StorageMenu(model: model, node: node) } }
                    .onChange(of: hover.node?.id) { _ in if let node = hover.node { last = node } }
                free(picked, opening, shape)
                StorageDot(model: model, hover: hover, place: place).frame(width: shape.dot * 2, height: shape.dot * 2)
            }
            .frame(width: size, height: size).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { shown = true }
        // The list beside it has the same folders as real buttons.
        .accessibilityHidden(true)
    }

    private func free(_ picked: Int64, _ opening: Double, _ shape: StorageRing.Shape) -> some View {
        VStack(spacing: 0) {
            CSMacCount(StorageFormat.size(volume.free + picked)).csFont(.body, .bold)
            Text("free").csFont(.callout).foregroundStyle(CSColor.secondary)
        }
        .lineLimit(1).fixedSize()
        .position(x: shape.middle + (shape.dot + shape.outer) / 2 + 6, y: shape.middle)
        .allowsHitTesting(false)
    }

    private func press(_ node: StorageNode?, _ point: CGPoint, _ shape: StorageRing.Shape) {
        guard let node else { return }
        if NSEvent.modifierFlags.contains(.command) || node.kind == .file { model.toggle([node]); return }
        hover.set(nil)
        model.open(node)
    }

    /// The deepest thing under the pointer.
    private func node(at point: CGPoint, _ shape: StorageRing.Shape, _ opening: Double) -> StorageNode? {
        let x = point.x - shape.middle, y = point.y - shape.middle, distance = hypot(x, y)
        guard let ring = shape.ring(at: distance) else { return nil }
        var angle = atan2(y, x) / (2 * .pi); if angle < 0 { angle += 1 }
        let at = (angle - opening / 2) / (1 - opening)
        guard (0...1).contains(at) else { return nil }
        var node = place, left = at
        for _ in 0...ring {
            guard node.bytes > 0 else { return nil }
            var next: StorageNode?
            for child in node.children {
                let part = Double(child.bytes) / Double(node.bytes)
                if left < part { next = child; left /= max(part, .leastNonzeroMagnitude); break }
                left -= part
            }
            guard let next else { return nil }
            node = next
        }
        return node
    }
}

/// Draws the arcs. It is one drawing, so a zoom moves hundreds of them at the full speed of the display.
struct StorageRing: View, Animatable {
    let top: StorageNode
    /// The folder in the middle gives its things their colours. The one before it lends its colours while the map moves.
    let place: StorageNode, before: StorageNode?
    let hues: [ObjectIdentifier: Int], huesBefore: [ObjectIdentifier: Int]
    var window: StorageWindow
    var opening: Double
    /// From 0 to 1: how much of the arc is there. It draws the c when the page opens.
    var sweep: Double
    /// From 0 to 1: how far the picks have moved out.
    var pull: Double
    let hover: StorageNode?
    let canGo: Set<ObjectIdentifier>, picked: Set<ObjectIdentifier>
    @Environment(\.colorScheme) private var scheme

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, Double>>>> {
        get { .init(.init(window.start, window.end), .init(window.depth, .init(opening, .init(sweep, pull)))) }
        set {
            window.start = newValue.first.first; window.end = newValue.first.second; window.depth = newValue.second.first
            opening = newValue.second.second.first; sweep = newValue.second.second.second.first; pull = newValue.second.second.second.second
        }
    }

    /// The sizes that belong to one width. The outer rings are thinner, as the details matter less.
    struct Shape {
        static let rings = 5
        let middle: CGFloat, outer: CGFloat, dot: CGFloat
        private let edges: [CGFloat]
        init(size: CGFloat) {
            middle = size / 2; outer = size / 2 - 8; dot = outer * 0.35
            let weights: [CGFloat] = [1.35, 1.1, 0.95, 0.8, 0.65], start = outer * 0.41, room = outer - start, all = weights.reduce(0, +)
            var edges = [start], now = start
            for weight in weights { now += room * weight / all; edges.append(now) }
            self.edges = edges
        }
        /// The radius at a depth below the folder in the middle. Between two rings it slides.
        func radius(_ depth: Double) -> CGFloat {
            if depth <= 0 { return max(edges[0] + CGFloat(depth) * (edges[0] - dot * 0.6), dot * 0.6) }
            let low = min(Int(depth), edges.count - 1), high = min(low + 1, edges.count - 1)
            return edges[low] + (edges[high] - edges[low]) * CGFloat(min(depth, Double(edges.count - 1)) - Double(low))
        }
        func ring(at distance: CGFloat) -> Int? { distance < edges[0] ? nil : edges.dropFirst().firstIndex { distance < $0 }.map { $0 - 1 } }
    }

    var body: some View {
        Canvas { context, size in
            let shape = Shape(size: size.width), span = max(window.end - window.start, 1e-12)
            let near = hover.map { Set($0.line.map(\.id)) } ?? []
            let goal = Double(place.line.count - 1), origin = before.map { Double($0.line.count - 1) } ?? goal
            let turn = goal == origin ? 1 : min(max((window.depth - origin) / (goal - origin), 0), 1)
            /// The colour of a thing: from its large folder on this map, and during a move also from the one before.
            func paint(_ now: Int?, _ old: Int?, _ level: Double) -> Color {
                let new = StorageHue.parts(now, level, scheme)
                return StorageHue.color(turn == 1 ? new : new * turn + StorageHue.parts(old, level, scheme) * (1 - turn))
            }
            // About one and a half points at the outer edge. Smaller arcs join.
            let least = 0.0011
            func arc(_ from: Double, _ to: Double, _ inner: CGFloat, _ outer: CGFloat, out: CGFloat) -> Path {
                let a = Angle(radians: 2 * .pi * (opening / 2 + from * (1 - opening) * sweep)), b = Angle(radians: 2 * .pi * (opening / 2 + to * (1 - opening) * sweep))
                let half = (a.radians + b.radians) / 2, centre = CGPoint(x: shape.middle + cos(half) * out, y: shape.middle + sin(half) * out)
                var path = Path()
                path.addArc(center: centre, radius: outer, startAngle: a, endAngle: b, clockwise: false)
                path.addArc(center: centre, radius: inner, startAngle: b, endAngle: a, clockwise: true)
                path.closeSubpath()
                return path
            }
            func walk(_ node: StorageNode, _ start: Double, _ size: Double, _ depth: Int, _ go: Bool, _ pick: Bool, _ lit: Bool, _ now: Int?, _ old: Int?) {
                var at = start, rest = 0.0
                for child in node.children {
                    let part = node.bytes > 0 ? size * Double(child.bytes) / Double(node.bytes) : 0
                    defer { at += part }
                    let from = (at - window.start) / span, to = (at + part - window.start) / span
                    if to <= 0 || from >= 1 { continue }
                    if to - from < least { rest += part; continue }
                    let now = node === place ? hues[child.id] : now, old = node === before ? huesBefore[child.id] : old
                    draw(child, max(from, 0), min(to, 1), depth, go, pick, lit, now, old)
                    let level = Double(depth) - window.depth
                    if level < Double(Shape.rings), !child.children.isEmpty {
                        walk(child, at, part, depth + 1, go || canGo.contains(child.id), pick || picked.contains(child.id), lit || hover === child, now, old)
                    }
                }
                // Many little things: one quiet arc says that something is there.
                if rest / span >= least {
                    let to = (start + size - window.start) / span, level = Double(depth) - window.depth - 1
                    guard level > -1, level < Double(Shape.rings), to > 0, to <= 1.000001 else { return }
                    let path = arc(max(to - rest / span, 0), min(to, 1), shape.radius(level), shape.radius(level + 1), out: 0)
                    context.fill(path, with: .color(go ? CSColor.action.opacity(0.45) : paint(now, old, 4)))
                }
            }
            func draw(_ node: StorageNode, _ from: Double, _ to: Double, _ depth: Int, _ go: Bool, _ pick: Bool, _ lit: Bool, _ now: Int?, _ old: Int?) {
                let level = Double(depth) - window.depth - 1
                guard level > -1, level < Double(Shape.rings) else { return }
                let isGo = go || canGo.contains(node.id), isPick = pick || picked.contains(node.id)
                let path = arc(from, to, shape.radius(level), shape.radius(level + 1), out: isPick ? 6 * pull : 0)
                // The ring that comes in or goes out fades.
                var strength = level < 0 ? 1 + level : min(Double(Shape.rings) - level, 1)
                if hover != nil, !lit, hover !== node, !near.contains(node.id) { strength *= 0.38 }
                var layer = context; layer.opacity = strength
                if node.kind == .hidden {
                    layer.fill(path, with: .color(CSMac.fill))
                } else if isPick || isGo {
                    layer.fill(path, with: .color(CSColor.action.opacity(isPick || picked.isEmpty ? 1 : 0.5)))
                } else {
                    layer.fill(path, with: .color(paint(now, old, level)))
                }
                context.stroke(path, with: .color(CSMac.card), lineWidth: 1)
            }
            walk(top, 0, 1, 1, canGo.contains(top.id), false, hover === top, nil, nil)
        }
    }
}

/// The dot inside the c. It says what the pointer is on. A click goes up, or picks everything that comes back.
private struct StorageDot: View {
    @ObservedObject var model: StorageModel
    @ObservedObject var hover: StorageHover
    let place: StorageNode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let node = hover.node, isTop = place.parent == nil, safe = model.safeBytes
        let isOrange = node.map(model.canGo) ?? (isTop && safe > 0)
        Button { isTop ? model.toggle(model.safe) : model.up() } label: {
            VStack(spacing: 1) {
                if let node {
                    Text(StorageFormat.size(node.bytes)).csFont(.title3, .bold).monospacedDigit().lineLimit(1)
                    Text(StorageName.of(node)).csFont(.callout, .medium).lineLimit(2).multilineTextAlignment(.center)
                } else if isTop {
                    if safe > 0 { CSMacCount(StorageFormat.size(safe)).csFont(.title3, .bold).lineLimit(1); Text(model.safe.allSatisfy(model.isPicked) ? "picked" : "can go").csFont(.callout, .medium) }
                    else { Text(StorageFormat.size(place.bytes)).csFont(.title3, .bold).lineLimit(1); Text("in use").csFont(.callout, .medium) }
                } else {
                    CSIcon("caret-up", .bold, size: 13)
                    Text(StorageFormat.size(place.bytes)).csFont(.title3, .bold).monospacedDigit().lineLimit(1)
                    Text(StorageName.of(place)).csFont(.callout, .medium).lineLimit(1)
                }
            }
            .minimumScaleFactor(0.7).padding(.horizontal, 8)
            .foregroundStyle(isOrange ? CSColor.onAction : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isOrange ? CSColor.action : CSMac.fill, in: Circle()).contentShape(Circle())
            .animation(reduceMotion ? nil : CSMac.ease(0.16), value: isOrange)
        }
        .buttonStyle(CSPressStyle())
        .disabled(isTop && safe == 0)
        .help(isTop ? "Pick everything that comes back by itself" : "Up to \(place.parent.map(StorageName.of) ?? "")")
    }
}

/// The c while the scan runs. It grows with what cState has seen, one arc for each folder at the top of the disk.
struct StorageLiveMap: View {
    let progress: StorageScanner.Progress
    let volume: StorageVolume?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let used = Double(max(volume?.used ?? 1, 1)), part = min(Double(progress.bytes) / used, 1)
        let opening = StorageMap.opening(free: volume?.free ?? 0, total: volume?.total ?? 1)
        GeometryReader { g in
            let size = min(g.size.width, g.size.height), shape = StorageRing.Shape(size: size)
            let width = shape.outer * 0.42, radius = shape.outer - width / 2 - 6
            ZStack {
                CArc(opening: opening, from: 0, to: 1).stroke(CSMac.fill, style: StrokeStyle(lineWidth: width)).frame(width: radius * 2, height: radius * 2)
                ForEach(Array(arcs(used).enumerated()), id: \.offset) { index, arc in
                    CArc(opening: opening, from: arc.from, to: arc.to).stroke(StorageHue.color(index < StorageHue.count ? index : nil, scheme), style: StrokeStyle(lineWidth: width)).frame(width: radius * 2, height: radius * 2)
                }
                VStack(spacing: 1) {
                    Text("\(Int(part * 100))%").monospacedDigit().csFont(.title2, .bold)
                    Text("read").csFont(.callout, .medium)
                }
                .foregroundStyle(CSColor.onAction).frame(width: shape.dot * 2, height: shape.dot * 2)
                .background(CSColor.action, in: Circle())
            }
            .frame(width: size, height: size).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(reduceMotion ? nil : .linear(duration: 0.4), value: progress.bytes)
        .accessibilityElement(children: .ignore).accessibilityLabel("Reading the disk").accessibilityValue("\(Int(part * 100)) percent")
    }
    private func arcs(_ used: Double) -> [(from: Double, to: Double)] {
        var at = 0.0
        return progress.tops.filter { Double($0.bytes) / used > 0.002 }.map { top in
            let from = at; at = min(at + Double(top.bytes) / used, 1)
            return (from, at)
        }
    }
}

/// The c before a scan: used and free are known, the rest is not.
struct StorageEmptyMap: View {
    let volume: StorageVolume?
    let scan: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let opening = StorageMap.opening(free: volume?.free ?? 0, total: volume?.total ?? 1)
        GeometryReader { g in
            let size = min(g.size.width, g.size.height), shape = StorageRing.Shape(size: size), width = shape.outer * 0.42, radius = shape.outer - width / 2 - 6
            ZStack {
                CArc(opening: opening, from: 0, to: shown ? 1 : 0).stroke(Color.primary, style: StrokeStyle(lineWidth: width)).frame(width: radius * 2, height: radius * 2)
                if let volume {
                    VStack(spacing: 0) {
                        Text(StorageFormat.size(volume.free)).csFont(.body, .bold)
                        Text("free").csFont(.callout).foregroundStyle(CSColor.secondary)
                    }.lineLimit(1).fixedSize().position(x: shape.middle + (shape.dot + shape.outer) / 2 + 6, y: shape.middle)
                }
                Button(action: scan) {
                    VStack(spacing: 3) { CSIcon("magnifying-glass", .bold, size: 20); Text("Scan").csFont(.title3, .bold) }
                        .foregroundStyle(CSColor.onAction).frame(maxWidth: .infinity, maxHeight: .infinity).background(CSColor.action, in: Circle()).contentShape(Circle())
                }.buttonStyle(CSPressStyle()).frame(width: shape.dot * 2, height: shape.dot * 2)
            }
            .frame(width: size, height: size).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.8), value: shown)
        .onAppear { shown = true }
    }
}

/// A piece of the c, along its middle.
private struct CArc: Shape {
    var opening: Double, from: Double, to: Double
    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { .init(opening, .init(from, to)) }
        set { opening = newValue.first; from = newValue.second.first; to = newValue.second.second }
    }
    func path(in rect: CGRect) -> Path {
        func angle(_ at: Double) -> Angle { Angle(radians: 2 * .pi * (opening / 2 + at * (1 - opening))) }
        var path = Path()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, startAngle: angle(from), endAngle: angle(to), clockwise: false)
        return path
    }
}

/// The names that a person knows.
enum StorageName {
    static func of(_ node: StorageNode) -> String {
        guard node.kind == .folder || node.kind == .file else { return node.name }
        // A scan of one folder has that folder at its top.
        if node.parent == nil, node.path != "/" { return (node.path as NSString).lastPathComponent }
        switch node.path {
        case "/": return disk
        case NSHomeDirectory(): return "Home"
        case "/private": return "macOS data"
        case "/System": return "macOS"
        case "/Users": return "Other users"
        case "/opt", "/usr": return "Tools (\(node.name))"
        case NSHomeDirectory() + "/.Trash": return "Trash"
        default: break
        }
        if let id = UUID(uuidString: node.name), node.parent?.name == "Devices", let name = simulator(node.path, id) { return name }
        return node.name.hasSuffix(".app") ? String(node.name.dropLast(4)) : node.name
    }
    private static let disk = StorageVolume.read("/")?.name ?? "Macintosh HD"
    private static var simulators: [UUID: String] = [:]
    /// Xcode names the folder of a simulator with a number. The name is in a file inside.
    private static func simulator(_ path: String, _ id: UUID) -> String? {
        if let known = simulators[id] { return known }
        guard let data = FileManager.default.contents(atPath: path + "/device.plist"), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let name = plist["name"] as? String else { return nil }
        let system = (plist["runtime"] as? String)?.split(separator: ".").last.map { $0.replacingOccurrences(of: "-", with: ".").replacingOccurrences(of: "iOS.", with: "iOS ") }
        simulators[id] = [name, system].compactMap { $0 }.joined(separator: ", ")
        return simulators[id]
    }
}

/// What a person can do with one thing: a right-click on the map and on every row.
struct StorageMenu: View {
    @ObservedObject var model: StorageModel
    let node: StorageNode
    var body: some View {
        if node.kind == .folder && !node.children.isEmpty { Button("Open in map") { model.open(node) } }
        if StorageModel.canRemove { Button(model.isPicked(node) ? "Do not pick" : "Pick") { model.toggle([node]) } }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
        Button("Copy path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(node.path, forType: .string) }
    }
}
