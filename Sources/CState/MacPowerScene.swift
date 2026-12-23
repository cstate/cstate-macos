import AppKit
import SceneKit
import SwiftUI

/// The parts of a laptop that a person can point at.
enum PowerPart: String, CaseIterable, Identifiable {
    case charger, battery, chip, screen, storage, cooling
    var id: String { rawValue }
    var title: String {
        switch self {
        case .charger: "Charger"
        case .battery: "Battery"
        case .chip: "Chip"
        case .screen: "Screen"
        case .storage: "SSD"
        case .cooling: "Cooling"
        }
    }
}

/// An open laptop without its keyboard. Drag turns it, a click picks a part, and dots show where the power goes.
struct MacPowerScene: NSViewRepresentable {
    @Binding var part: PowerPart
    /// Watts through each lane. A lane without a number runs at one slow speed, and zero stops it.
    let watts: [PowerPart: Double]
    /// The charger gives all it can and the battery adds the rest.
    var isShort = false
    /// Turns per minute of each fan. Empty when the Mac has none.
    let fans: [Double]
    var onTurn: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MacPowerSceneView { MacPowerSceneView() }
    func updateNSView(_ view: MacPowerSceneView, context: Context) {
        view.onPick = { part = $0 }
        view.onTurn = onTurn
        view.moves = !reduceMotion
        view.selected = part
        view.isShort = isShort
        view.lanes.set(watts, fans: fans)
    }
}

/// Moves the dots. SceneKit calls it on its own thread, so the speeds have a lock.
final class PowerLanes: NSObject, SCNSceneRendererDelegate {
    struct Lane {
        let part: PowerPart
        /// Shows only while the battery helps the charger.
        let helps: Bool
        let points: [SIMD3<Float>]
        let dots: [SCNNode]
        let length: Float
        var offset: Float = 0
        func place(_ distance: Float) -> SIMD3<Float> {
            var left = distance
            for (a, b) in zip(points, points.dropFirst()) {
                let step = simd_length(b - a)
                if left <= step { return a + (b - a) * (left / max(step, 0.0001)) }
                left -= step
            }
            return points.last ?? .zero
        }
    }
    static let gap: Float = 0.2
    private let lock = NSLock()
    private var speeds: [PowerPart: Float] = [:]
    private var isShort = false
    private var last: TimeInterval?
    var lanes: [Lane] = []
    var blades: [SCNNode] = []
    /// The picture shows a laptop with fans, so without a reading they turn at a calm speed.
    private static let calm = 1_400.0
    private var goals: [Float] = [], turns: [Float] = [0, 0], angles: [Float] = [0, 0]

    func set(isShort: Bool) { lock.lock(); self.isShort = isShort; lock.unlock() }
    func set(_ watts: [PowerPart: Double], fans: [Double]) {
        lock.lock()
        // 2,000 turns a minute shows as one turn a second. The eye can not follow the real speed.
        // With seven blades and 30 pictures a second, more than two turns a second would seem to go backwards.
        let read = fans.isEmpty ? [Self.calm] : fans
        goals = blades.indices.map { Float(min(max(read[min($0, read.count - 1)], 0) / 2_000, 2)) }
        // 5 W is a slow walk and 60 W is a rush. A part without a meter gets the slow walk.
        for part in PowerPart.allCases {
            let value = watts[part]
            speeds[part] = value.map { abs($0) < 0.05 ? 0 : Float(($0 < 0 ? -1 : 1) * (0.12 + min(abs($0), 100) * 0.012)) } ?? 0.15
        }
        lock.unlock()
    }
    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let step = Float(min(max(time - (last ?? time), 0), 0.1)); last = time
        lock.lock(); let speeds = speeds, goals = goals, isShort = isShort; lock.unlock()
        for (n, goal) in goals.enumerated() where n < turns.count {
            // A fan needs about a second to reach a new speed.
            turns[n] += (goal - turns[n]) * min(step * 2.5, 1)
            angles[n] = (angles[n] + turns[n] * step * 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
            blades[n].simdEulerAngles.y = -angles[n]
        }
        for i in lanes.indices {
            let speed = speeds[lanes[i].part] ?? 0
            // Every lane has a whole number of gaps, so a dot that leaves one end meets the start.
            let gap = lanes[i].length / Float(lanes[i].dots.count)
            lanes[i].offset = (lanes[i].offset + speed * step).truncatingRemainder(dividingBy: gap)
            for (n, dot) in lanes[i].dots.enumerated() {
                let at = lanes[i].offset + gap * Float(n)
                dot.simdPosition = lanes[i].place(at < 0 ? at + lanes[i].length : at)
                let hides = speed == 0 || lanes[i].helps && !isShort
                if dot.isHidden != hides { dot.isHidden = hides }
            }
        }
    }
}

final class MacPowerSceneView: SCNView {
    var onPick: (PowerPart) -> Void = { _ in }
    let lanes = PowerLanes()
    var onTurn: () -> Void = {}
    var moves = true { didSet { if moves != oldValue { run() } } }
    /// The cable is orange and thicker, because it is full. The battery sends three wide orange lanes to help.
    var isShort = false {
        didSet {
            guard isShort != oldValue else { return }
            lanes.set(isShort: isShort)
            change(0.4) {
                paint()
                for wire in wires { wire.simdScale = isShort ? SIMD3(1.7, 1, 1.7) : SIMD3(1, 1, 1) }
                for lane in lanes.lanes where lane.part == .battery { lane.dots.forEach { $0.simdScale = SIMD3(repeating: isShort ? 1.5 : 1) } }
            }
            // Without motion, one pass shows or hides the lanes.
            if !moves { lanes.renderer(self, updateAtTime: 0) }
        }
    }
    var selected = PowerPart.chip { didSet { if selected != oldValue { pick() } } }

    private let turntable = SCNNode()
    private struct Body { let node: SCNNode, part: PowerPart?, light: UInt32, dark: UInt32, home: SCNVector3, paints: Bool, lifts: Bool }
    private var bodies: [Body] = []
    private var hovered: PowerPart? { didSet { if hovered != oldValue { change(0.14) { paint() }; toolTip = hovered?.title; (hovered == nil ? NSCursor.openHand : .pointingHand).set() } } }
    private let lid = SCNNode(), dots = SCNNode()
    private var wires: [SCNNode] = []
    private static let lean: CGFloat = -0.3
    private var yaw: CGFloat = -0.42, pitch: CGFloat = 0
    private var pressed: NSPoint?, dragged = false, opened = false
    /// How fast the pointer turns the laptop, for the glide after a drag.
    private var spin: CGFloat = 0, spinTime: TimeInterval = 0
    private lazy var sight = CSMacSight(self) { [weak self] _ in self?.run() }

    init() {
        super.init(frame: .zero, options: nil)
        let scene = SCNScene()
        self.scene = scene
        backgroundColor = .clear
        antialiasingMode = .multisampling2X
        preferredFramesPerSecond = 30
        delegate = lanes
        setAccessibilityElement(false)
        build(scene)
        turn()
        paint()
        // One pass puts the dots on their lanes, also when they do not move.
        lanes.renderer(self, updateAtTime: 0)
    }
    required init?(coder: NSCoder) { nil }

    // MARK: Model

    private func add(_ geometry: SCNGeometry, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ part: PowerPart?, _ light: UInt32, _ dark: UInt32, to parent: SCNNode? = nil, paints: Bool = true, lifts: Bool = true) {
        let paint = SCNMaterial(); paint.lightingModel = .lambert
        geometry.materials = [paint]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(x, y, z)
        (parent ?? turntable).addChildNode(node)
        // The parts of a fan go up with the fan.
        bodies.append(Body(node: node, part: part, light: light, dark: dark, home: node.position, paints: paints, lifts: lifts && paints && part != nil && !(part == .cooling && parent != nil)))
    }
    private func box(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, round: CGFloat = 0.02) -> SCNBox { SCNBox(width: w, height: h, length: d, chamferRadius: min(round, h / 2)) }

    private func build(_ scene: SCNScene) {
        scene.rootNode.addChildNode(turntable)
        turntable.position = SCNVector3(0.22, 0, 0)
        // The bottom case and its rim.
        add(box(3.2, 0.05, 2.2), 0, 0, 0, nil, 0xDEDDD9, 0x3A3A3D)
        for x in [-1.58, 1.58] { add(box(0.04, 0.16, 2.2), x, 0.08, 0, nil, 0xD2D1CC, 0x46464A) }
        for z in [-1.08, 1.08] { add(box(3.2, 0.16, 0.04), 0, 0.08, z, nil, 0xD2D1CC, 0x46464A) }
        // Six battery cells at the front.
        for x in [-1.15, -0.69, -0.23, 0.23, 0.69, 1.15] { add(box(0.42, 0.09, 0.86, round: 0.03), x, 0.08, 0.55, .battery, 0xB9B7B1, 0x626267) }
        // The board with the chip, its memory and the storage.
        add(box(1.62, 0.03, 0.84), 0, 0.06, -0.52, nil, 0xC8C6C0, 0x505055)
        add(box(0.4, 0.06, 0.4, round: 0.01), 0, 0.11, -0.52, .chip, 0x55555B, 0xD5D4D0)
        for x in [-0.31, 0.31] { add(box(0.13, 0.05, 0.36, round: 0.01), x, 0.1, -0.52, .chip, 0x55555B, 0xD5D4D0) }
        for z in [-0.74, -0.52, -0.3] { add(box(0.18, 0.05, 0.16, round: 0.01), 0.64, 0.1, z, .storage, 0x8E8D88, 0x97979C) }
        // Two fans and the heat pipe that joins them over the chip.
        for x in [-1.18, 1.18] {
            add(SCNCylinder(radius: 0.32, height: 0.05), x, 0.06, -0.62, .cooling, 0xBAB8B2, 0x5A5A5F, paints: false)
            let fan = SCNNode(); fan.position = SCNVector3(x, 0.11, -0.62)
            turntable.addChildNode(fan); lanes.blades.append(fan)
            add(SCNCylinder(radius: 0.1, height: 0.06), 0, 0, 0, .cooling, 0x8E8D88, 0x97979C, to: fan)
            for n in 0..<7 {
                let arm = SCNNode(); arm.eulerAngles.y = CGFloat(n) / 7 * 2 * .pi; fan.addChildNode(arm)
                add(box(0.05, 0.04, 0.2, round: 0.01), 0, 0, 0.18, .cooling, 0x8E8D88, 0x97979C, to: arm)
                bodies.last?.node.eulerAngles.y = 0.35
            }
        }
        add(box(2.1, 0.03, 0.07), 0, 0.17, -0.8, .cooling, 0xA9A7A1, 0x74747A)
        // The lid leans back a little.
        lid.position = SCNVector3(0, 0.12, -1.1); lid.eulerAngles.x = Self.lean
        turntable.addChildNode(lid)
        add(box(3.2, 2.06, 0.05), 0, 1.03, 0, nil, 0xD2D1CC, 0x46464A, to: lid)
        add(box(3.04, 1.88, 0.02), 0, 1.04, 0.035, .screen, 0xF2F1EE, 0x6A6A70, to: lid)
        // The charger beside the laptop.
        add(box(0.62, 0.34, 0.62, round: 0.08), -2.65, 0.15, -0.05, .charger, 0xE6E5E1, 0x7C7C82)

        turntable.addChildNode(dots)
        let bend: Float = 1.94 // The screen middle, from the lean of the lid.
        lane(.charger, [[-2.33, 0.1, -0.05], [-1.95, 0.05, -0.05], [-1.62, 0.16, -0.32], [-0.84, 0.16, -0.36]], cable: true)
        lane(.battery, [[-0.46, 0.18, 0.5], [-0.46, 0.18, -0.36]])
        for x: Float in [-0.92, 0.23] { lane(.battery, [[x, 0.18, 0.5], [x, 0.18, 0.02], [-0.46, 0.18, -0.36]], helps: true) }
        lane(.chip, [[-0.8, 0.18, -0.5], [-0.2, 0.18, -0.5]])
        lane(.storage, [[0.2, 0.18, -0.44], [0.6, 0.18, -0.44]])
        lane(.cooling, [[-0.2, 0.22, -0.8], [-1.18, 0.22, -0.7]])
        lane(.cooling, [[0.2, 0.22, -0.8], [1.18, 0.22, -0.7]])
        lane(.screen, [[0.4, 0.18, -0.85], [0.4, 0.2, -1.02], [0.4, 0.98, -1.27], [0.4, bend * 0.62, -1.34]])

        let camera = SCNNode(); camera.camera = SCNCamera(); camera.camera?.fieldOfView = 27; camera.camera?.projectionDirection = .vertical
        camera.position = SCNVector3(0, 4.3, 7.5); camera.look(at: SCNVector3(-0.1, 0.8, -0.15))
        scene.rootNode.addChildNode(camera); pointOfView = camera
        let soft = SCNNode(); soft.light = SCNLight(); soft.light?.type = .ambient; soft.light?.intensity = 760
        let side = SCNNode(); side.light = SCNLight(); side.light?.type = .directional; side.light?.intensity = 330; side.eulerAngles = SCNVector3(-1.0, 0.5, 0)
        scene.rootNode.addChildNode(soft); scene.rootNode.addChildNode(side)
    }

    /// A lane of dots, with a cable under it where the real one shows.
    private func lane(_ part: PowerPart, _ points: [SIMD3<Float>], cable: Bool = false, helps: Bool = false) {
        let length = zip(points, points.dropFirst()).map { simd_length($1 - $0) }.reduce(0, +)
        let ball = SCNSphere(radius: 0.03), paint = SCNMaterial(); paint.lightingModel = .constant
        ball.segmentCount = 10; ball.materials = [paint]
        let balls = (0..<max(Int((length / PowerLanes.gap).rounded()), 2)).map { _ in SCNNode(geometry: ball) }
        balls.forEach { $0.categoryBitMask = 2; dots.addChildNode($0) }
        lanes.lanes.append(.init(part: part, helps: helps, points: points, dots: balls, length: length))
        guard cable else { return }
        for (a, b) in zip(points, points.dropFirst()).prefix(2) {
            let wire = SCNCylinder(radius: 0.022, height: CGFloat(simd_length(b - a)))
            add(wire, 0, 0, 0, .charger, 0xBDBBB5, 0x5C5C61, lifts: false)
            guard let node = bodies.last?.node else { continue }
            wires.append(node)
            node.simdPosition = (a + b) / 2 - SIMD3(0, 0.03, 0)
            node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(b - a))
        }
    }

    // MARK: Look

    private func paint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func color(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        var orange = NSColor.orange
        effectiveAppearance.performAsCurrentDrawingAppearance { orange = NSColor(CSColor.action).usingColorSpace(.sRGB) ?? .orange }
        for body in bodies where body.paints {
            let base = color(isDark ? body.dark : body.light)
            let on = body.part != nil && body.part == selected, near = body.part != nil && body.part == hovered
            body.node.geometry?.firstMaterial?.diffuse.contents = on || isShort && wires.contains { $0 === body.node } ? orange : near ? base.blended(withFraction: 0.35, of: orange) ?? base : base
        }
        for body in bodies where !body.paints { body.node.geometry?.firstMaterial?.diffuse.contents = color(isDark ? body.dark : body.light) }
        for lane in lanes.lanes {
            // The dots of a full cable keep their own color, or nobody sees them on the orange wire.
            let on = isShort && lane.part == .charger ? false : lane.part == selected || isShort && lane.part == .battery
            lane.dots.first?.geometry?.firstMaterial?.diffuse.contents = on ? orange : color(isDark ? 0xFFFFFF : 0x141515)
        }
        needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
    private func turn() { turntable.eulerAngles = SCNVector3(pitch, yaw, 0) }

    private func change(_ seconds: Double, _ changes: () -> Void) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = moves ? seconds : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        changes()
        SCNTransaction.commit()
        needsDisplay = true
    }
    /// The picked part comes up out of the laptop and turns orange.
    private func pick() {
        change(0.4) {
            paint()
            for body in bodies where body.lifts {
                let up: CGFloat = body.part == selected ? 0.12 : 0
                // The screen comes to the front of the lid.
                body.node.position = body.part == .screen ? SCNVector3(body.home.x, body.home.y, body.home.z + up * 0.7) : SCNVector3(body.home.x, body.home.y + up, body.home.z)
            }
            for blade in lanes.blades { blade.position.y = selected == .cooling ? 0.23 : 0.11 }
        }
    }
    /// The lid opens once, and then the power starts to flow.
    private func open() {
        guard !opened else { return }
        opened = true
        guard moves else { return pick() }
        lid.eulerAngles.x = 1.5; dots.opacity = 0; yaw = -0.8; turn()
        // The closed laptop needs one frame on screen first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.change(1.1) { self.lid.eulerAngles.x = Self.lean; self.yaw = -0.42; self.turn() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                self?.change(0.4) { self?.dots.opacity = 1 }
                self?.pick()
            }
        }
    }

    // MARK: Pace

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sight.follow()
        run()
    }
    /// The dots move only while somebody can see them and cState is in front. Behind another app, the laptop stands still.
    private func run() {
        let runs = moves && sight.isSeen
        rendersContinuously = runs
        isPlaying = runs
        if window?.occlusionState.contains(.visible) == true { open() }
    }

    // MARK: Pointer

    private func part(at point: NSPoint) -> PowerPart? {
        let hits = hitTest(point, options: [.categoryBitMask: 1, .searchMode: SCNHitTestSearchMode.closest.rawValue])
        return hits.first.flatMap { hit in bodies.first { $0.node === hit.node }?.part }
    }
    override func mouseDown(with event: NSEvent) {
        pressed = convert(event.locationInWindow, from: nil); dragged = false; spin = 0
        // A laptop that still glides stops under the pointer.
        yaw = turntable.presentation.eulerAngles.y; pitch = turntable.presentation.eulerAngles.x
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; turn(); SCNTransaction.commit()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !dragged, hypot(point.x - pressed.x, point.y - pressed.y) < 4 { return }
        dragged = true; NSCursor.closedHand.set()
        let step = event.deltaX * 0.008, seconds = max(event.timestamp - spinTime, 0.004)
        spinTime = event.timestamp
        spin = spin * 0.6 + step / seconds * 0.4
        yaw += step
        pitch = min(max(pitch + event.deltaY * 0.005, -0.35), 0.6)
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; turn(); SCNTransaction.commit()
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if !dragged, let part = part(at: convert(event.locationInWindow, from: nil)) { onPick(part) }
        if dragged {
            NSCursor.openHand.set(); onTurn()
            // It glides on when the pointer let go of it in motion.
            if event.timestamp - spinTime < 0.08, abs(spin) > 0.3 { change(0.9) { yaw += min(max(spin, -6), 6) * 0.22; turn() } }
        }
        pressed = nil; dragged = false
    }
    override func mouseMoved(with event: NSEvent) { hovered = part(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { NSCursor.openHand.set() }
    override func mouseExited(with event: NSEvent) { hovered = nil; NSCursor.arrow.set() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    // The page scrolls under the pointer, and the laptop does not zoom.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) {}
}
