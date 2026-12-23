import AppKit
import SwiftUI

// The two pictures of the Network page: the speed over time, and who talks to whom.

/// Tells the page whether somebody can see its window.
struct NetworkWindowWatch: NSViewRepresentable {
    func makeNSView(context: Context) -> Watch { Watch() }
    func updateNSView(_ view: Watch, context: Context) {}
    final class Watch: NSView {
        private var tokens: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver); tokens = []
            guard let window else { return }
            tokens = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
            }
            look()
        }
        private func look() {
            guard let window else { return }
            NetworkModel.shared.isSeen = window.occlusionState.contains(.visible)
            // A window in the Dock still counts. A closed one does not.
            NetworkModel.shared.windowClosed(!window.isVisible && !window.isMiniaturized && !NSApp.isHidden)
        }
    }
}

// MARK: Speed over time

/// The speed of the whole Mac. A drag over it picks a time, and a click picks the spike under the pointer.
struct NetworkTimeline: View {
    @ObservedObject var pace: NetworkPace
    private var points: [NetworkPace.Point] { pace.points }
    /// Before this time cState counted the Mac, but not its apps.
    let since: Date?
    let range: ClosedRange<Date>?
    let pick: (ClosedRange<Date>?) -> Void
    @State private var pointer: CGFloat?
    @State private var start: Date?
    @Environment(\.colorScheme) private var scheme

    private var end: Date { points.last?.time ?? Date() }
    private var span: TimeInterval { min(max(end.timeIntervalSince(points.first?.time ?? end), 60), NetworkModel.keepsLine) }
    private var top: Double { max(points.map { max($0.down, $0.up) }.max() ?? 0, 50_000) * 1.12 }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let width = g.size.width
                Canvas { context, size in draw(&context, size) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in if case .active(let point) = phase { pointer = point.x } else { pointer = nil } }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            guard abs(drag.translation.width) > 4 || start != nil else { return }
                            let from = start ?? date(drag.startLocation.x, width)
                            if start == nil { start = from }
                            let to = date(drag.location.x, width)
                            select(min(from, to), max(from, to))
                        }
                        .onEnded { drag in
                            defer { start = nil }
                            guard start == nil else { return }
                            if range != nil { return pick(nil) }
                            let at = date(drag.location.x, width)
                            select(at.addingTimeInterval(-6), at.addingTimeInterval(6))
                        })
            }
            CSMacLine()
            HStack(spacing: 0) {
                Text(Self.time(end.addingTimeInterval(-span)))
                Spacer(minLength: 12)
                Text(middle).lineLimit(1)
                Spacer(minLength: 12)
                Text("Now")
            }.monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary)
        }
        .help("Drag over the line to see only that time. Click a spike to see what made it.")
        .accessibilityElement(children: .ignore).accessibilityLabel("Speed over time")
        .accessibilityValue(points.last.map { "\(MacFormat.rate($0.down)) down, \(MacFormat.rate($0.up)) up" } ?? "")
        .accessibilityAction(named: "Show the last minute") { select(end.addingTimeInterval(-60), end) }
        .accessibilityAction(named: "Show all") { pick(nil) }
    }

    /// The point under the pointer in words, or the way to use the line.
    private var middle: String {
        guard let pointer, start == nil, !points.isEmpty, let point = points.min(by: { abs(x($0.time, width: lastWidth) - pointer) < abs(x($1.time, width: lastWidth) - pointer) }) else { return range == nil ? "Drag over the line to pick a time" : "Click the line to see all" }
        return "\(Self.time(point.time, seconds: true))   ↓ \(MacFormat.rate(point.down))   ↑ \(MacFormat.rate(point.up))"
    }
    @State private var lastWidth: CGFloat = 1

    private func select(_ from: Date, _ to: Date) {
        let first = max(since ?? end.addingTimeInterval(-span), end.addingTimeInterval(-span))
        // Everything is counted in steps of three seconds, so a shorter time would show nothing.
        let low = max(min(from, to.addingTimeInterval(-6)), first), high = min(max(to, low.addingTimeInterval(6)), max(end, low.addingTimeInterval(1)))
        guard low < high, high > first else { return }
        pick(low...high)
    }
    private func x(_ time: Date, width: CGFloat) -> CGFloat { width * (1 - end.timeIntervalSince(time) / span) }
    private func date(_ x: CGFloat, _ width: CGFloat) -> Date { end.addingTimeInterval(-span * (1 - Double(min(max(x / max(width, 1), 0), 1)))) }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        if lastWidth != size.width { DispatchQueue.main.async { lastWidth = size.width } }
        guard points.count > 1 else { return }
        let top = top, width = size.width - 4
        func at(_ time: Date, _ value: Double) -> CGPoint { CGPoint(x: x(time, width: width), y: size.height - 1 - (size.height - 8) * value / top) }
        func line(_ value: (NetworkPace.Point) -> Double) -> Path { Path { $0.addLines(points.map { at($0.time, value($0)) }) } }
        let picked = range.map { CGRect(x: x($0.lowerBound, width: width), y: 0, width: max(x($0.upperBound, width: width) - x($0.lowerBound, width: width), 2), height: size.height) }
        if let picked { context.fill(Path(roundedRect: picked, cornerRadius: 4, style: .continuous), with: .color(CSMac.selected)) }
        func paint(_ context: GraphicsContext, _ strength: Double) {
            var area = line(\.down)
            area.addLine(to: CGPoint(x: at(points[points.count - 1].time, 0).x, y: size.height)); area.addLine(to: CGPoint(x: at(points[0].time, 0).x, y: size.height)); area.closeSubpath()
            context.fill(area, with: .color(.primary.opacity(0.1 * strength)))
            context.stroke(line(\.up), with: .color(.primary.opacity(0.42 * strength)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            context.stroke(line(\.down), with: .color(.primary.opacity(strength)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        /// The time without a list of apps is pale, and so is all outside of a picked time.
        let strong = picked ?? CGRect(x: since.map { max(x($0, width: width), 0) } ?? 0, y: 0, width: size.width, height: size.height)
        paint(context, 0.3)
        var inside = context
        inside.clip(to: Path(strong))
        inside.fill(Path(strong), with: .color(picked == nil ? CSMac.page : CSMac.selected))
        paint(inside, 1)
        if let pointer, start == nil { context.fill(Path(CGRect(x: min(pointer, size.width - 1), y: 0, width: 1, height: size.height)), with: .color(CSMac.icon.opacity(0.5))) }
        if range == nil, let last = points.last { context.fill(Path(ellipseIn: CGRect(origin: at(last.time, last.down), size: .zero).insetBy(dx: -3.5, dy: -3.5)), with: .color(CSColor.action)) }
    }

    static func time(_ date: Date, seconds: Bool = false) -> String { date.formatted(date: .omitted, time: seconds ? .standard : .shortened) }
}

// MARK: Who talks to whom

/// The bands between the apps on the left and the companies on the right. Core Animation moves the dots, so cState itself does no work.
struct NetworkRibbons: NSViewRepresentable {
    struct Band: Equatable, Identifiable {
        let id: String
        /// The rows that it joins.
        var left: Int, right: Int
        var bytes: UInt64
        /// Bytes per second. Below zero they come to this Mac.
        var flow: Double
    }
    let bands: [Band]
    let row: CGFloat
    /// The bands to show in orange. The others then step back.
    let lit: Set<String>
    let onPoint: (String?) -> Void
    let onPick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Lane { Lane() }
    func updateNSView(_ view: Lane, context: Context) {
        view.onPoint = onPoint; view.onPick = onPick
        view.show(bands, row: row, lit: lit, moves: !reduceMotion)
    }

    final class Lane: NSView {
        private struct Face { let band = CAShapeLayer(), dots = CAShapeLayer(); var target = CGPath(rect: .zero, transform: nil); var isDown = false, length: CGFloat = 0 }
        private var faces: [String: Face] = [:]
        private var bands: [Band] = [], row: CGFloat = 40, lit: Set<String> = [], moves = true
        private var pointed: String?
        var onPoint: (String?) -> Void = { _ in }, onPick: (String) -> Void = { _ in }

        init() { super.init(frame: .zero); wantsLayer = true; setAccessibilityElement(false) }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func layout() { super.layout(); place(animated: false) }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); color(animated: false) }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); place(animated: false) }

        func show(_ new: [Band], row: CGFloat, lit: Set<String>, moves: Bool) {
            let changed = new != bands || row != self.row || moves != self.moves, relit = lit != self.lit
            let isFirst = bands.isEmpty
            bands = new; self.row = row; self.lit = lit; self.moves = moves
            if changed { place(animated: !isFirst && moves) }
            if changed || relit { color(animated: relit) }
        }

        /// The bands of one row lie on each other in the order of the other side, so they cross as little as possible.
        private func place(animated: Bool) {
            guard bounds.width > 1, let layer else { return }
            let most = Double(max(Dictionary(grouping: bands, by: \.left).values.map { $0.reduce(0) { $0 + $1.bytes } }.max() ?? 0, Dictionary(grouping: bands, by: \.right).values.map { $0.reduce(0) { $0 + $1.bytes } }.max() ?? 0, 1))
            let room = row - 12
            func thick(_ band: Band) -> CGFloat { max(room * Double(band.bytes) / most, 1.5) }
            func tops(_ side: (Band) -> Int, _ other: (Band) -> Int) -> [String: CGFloat] {
                var tops: [String: CGFloat] = [:]
                for (index, group) in Dictionary(grouping: bands, by: side) {
                    var y = (CGFloat(index) + 0.5) * row - group.reduce(0) { $0 + thick($1) } / 2
                    for band in group.sorted(by: { other($0) < other($1) }) { tops[band.id] = y; y += thick(band) }
                }
                return tops
            }
            let left = tops(\.left, \.right), right = tops(\.right, \.left), width = bounds.width
            for (id, face) in faces where !bands.contains(where: { $0.id == id }) { face.band.removeFromSuperlayer(); face.dots.removeFromSuperlayer(); faces[id] = nil }
            for band in bands {
                let isNew = faces[band.id] == nil
                var face = faces[band.id] ?? Face()
                if isNew {
                    face.dots.fillColor = nil; face.dots.lineCap = .round; face.dots.speed = 0
                    layer.addSublayer(face.band); layer.addSublayer(face.dots)
                }
                let a = left[band.id] ?? 0, b = right[band.id] ?? 0, t = thick(band), bend = width * 0.45
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: a)); path.addCurve(to: CGPoint(x: width, y: b), control1: CGPoint(x: bend, y: a), control2: CGPoint(x: width - bend, y: b))
                path.addLine(to: CGPoint(x: width, y: b + t)); path.addCurve(to: CGPoint(x: 0, y: a + t), control1: CGPoint(x: width - bend, y: b + t), control2: CGPoint(x: bend, y: a + t)); path.closeSubpath()
                let isDown = band.flow < 0, middle = CGMutablePath(), from = CGPoint(x: 0, y: a + t / 2), to = CGPoint(x: width, y: b + t / 2)
                let c1 = CGPoint(x: bend, y: from.y), c2 = CGPoint(x: width - bend, y: to.y)
                if isDown { middle.move(to: to); middle.addCurve(to: from, control1: c2, control2: c1) } else { middle.move(to: from); middle.addCurve(to: to, control1: c1, control2: c2) }
                if animated, !isNew {
                    for (shape, target) in [(face.band, path as CGPath)] + (isDown == face.isDown ? [(face.dots, middle as CGPath)] : []) {
                        let move = CABasicAnimation(keyPath: "path")
                        move.fromValue = shape.presentation()?.path ?? shape.path; move.toValue = target; move.duration = 0.45; move.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                        shape.add(move, forKey: "fit")
                    }
                }
                CATransaction.begin(); CATransaction.setDisableActions(true)
                face.band.path = path; face.dots.path = middle
                face.dots.lineWidth = min(max(t * 0.4, 2), 4)
                face.dots.lineDashPattern = [0, 14]
                face.dots.isHidden = band.flow == 0 || !moves
                CATransaction.commit()
                face.target = t < 12 ? middle.copy(strokingWithWidth: 12, lineCap: .butt, lineJoin: .round, miterLimit: 1) : path
                face.isDown = isDown
                faces[band.id] = face
                run(face.dots, speed: band.flow == 0 || !moves ? 0 : 16 + 22 * log10(1 + abs(band.flow) / 2_000))
            }
            color(animated: false)
        }
        /// One point per second. The layer runs its clock faster or slower, so the dots keep their place when the speed changes.
        private func run(_ dots: CAShapeLayer, speed: Double) {
            guard window != nil else { return dots.removeAnimation(forKey: "flow") }
            if dots.animation(forKey: "flow") == nil {
                let move = CABasicAnimation(keyPath: "lineDashPhase")
                move.fromValue = 14; move.toValue = 0; move.duration = 14; move.repeatCount = .infinity
                move.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30); move.isRemovedOnCompletion = false
                dots.add(move, forKey: "flow")
            }
            guard dots.speed != Float(speed) else { return }
            let now = CACurrentMediaTime(), place = dots.convertTime(now, from: nil)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            dots.timeOffset = place; dots.beginTime = now; dots.speed = Float(speed)
            CATransaction.commit()
        }
        private func color(animated: Bool) {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                CATransaction.begin(); CATransaction.setDisableActions(!animated); CATransaction.setAnimationDuration(0.14)
                for (id, face) in faces {
                    let isLit = lit.contains(id)
                    face.band.fillColor = isLit ? NSColor(CSColor.action).cgColor : NSColor.labelColor.withAlphaComponent(lit.isEmpty ? 0.16 : 0.07).cgColor
                    face.dots.strokeColor = isLit ? NSColor(CSColor.onAction).cgColor : NSColor.labelColor.withAlphaComponent(lit.isEmpty ? 0.6 : 0.2).cgColor
                    face.band.zPosition = isLit ? 1 : 0; face.dots.zPosition = isLit ? 2 : 1
                }
                CATransaction.commit()
            }
        }

        // MARK: Pointer

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }
        private func band(_ event: NSEvent) -> String? {
            let point = convert(event.locationInWindow, from: nil)
            // The thinnest band under the pointer wins, because a wide one is easy to point at beside it.
            return bands.filter { faces[$0.id]?.target.contains(point) ?? false }.min { $0.bytes < $1.bytes }?.id
        }
        private func point(_ id: String?) { if id != pointed { pointed = id; onPoint(id) } }
        override func mouseMoved(with event: NSEvent) { point(band(event)) }
        override func mouseExited(with event: NSEvent) { point(nil) }
        override func mouseUp(with event: NSEvent) { if let id = band(event) { onPick(id) } }
        override func mouseDown(with event: NSEvent) {}
        override func resetCursorRects() {}
    }
}
