import AppKit
import IOKit
import SceneKit
import SwiftUI

/// A small model of this Mac that shows what its switches do. The lid follows "keep running with the lid closed", and the wallpaper turns orange while the Mac stays awake.
/// The laptop runs a small desktop (`MacMiniDesktop`). Its screen works at any angle, and the Mac comes nearer while the pointer is on it.
struct MacModelScene: NSViewRepresentable {
    struct Look: Equatable {
        /// A Mac without a battery is a box on a desk.
        var isLaptop = true
        var isAwake = false
        /// The Mac runs on with the lid closed.
        var lidCanClose = false
        var isScreenOff = false
    }
    let look: Look
    /// What the small desktop shows. Its switch calls `toggle`.
    var facts = MacMiniDesktop.Facts()
    var toggle: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MacModelView { MacModelView(isLaptop: look.isLaptop) }
    func updateNSView(_ view: MacModelView, context: Context) { view.moves = !reduceMotion; view.look = look; view.toggle = toggle; view.show(facts) }
}

final class MacModelView: SCNView {
    var moves = true { didSet { desk.moves = moves } }
    var toggle: () -> Void = {}
    var look: MacModelScene.Look { didSet { if look != oldValue { follow() } } }

    private let turntable = SCNNode(), lid = SCNNode(), mark = SCNNode()
    private var keys = Set<SCNNode>()
    private var parts: [(paint: SCNMaterial, light: UInt32, dark: UInt32)] = []
    private let screen = SCNMaterial(), key = SCNMaterial()
    private static let rest: CGFloat = -0.42
    private var yaw = MacModelView.rest, pitch: CGFloat = 0
    private let desk = MacMiniDesktop(), display = SCNNode(), eye = SCNNode()
    private var ticker: Timer?, minute: Timer?, lastTick: TimeInterval = 0
    /// The Mac came nearer, because the pointer is on its screen.
    private var isNear = false, holdsWindow = false, leaving: DispatchWorkItem?, coming: DispatchWorkItem?
    private var far = (position: SCNVector3Zero, angles: SCNVector3Zero)
    private var pressed: NSPoint?, dragged = false, opened = false, spin: CGFloat = 0, spinTime: TimeInterval = 0

    init(isLaptop: Bool) {
        look = .init(isLaptop: isLaptop)
        super.init(frame: .zero, options: nil)
        let scene = SCNScene(); self.scene = scene
        backgroundColor = .clear; antialiasingMode = .multisampling2X
        setAccessibilityElement(false)
        scene.rootNode.addChildNode(turntable)
        isLaptop ? buildLaptop() : buildBox()
        let camera = eye; camera.camera = SCNCamera(); camera.camera?.fieldOfView = 18; camera.camera?.projectionDirection = .vertical
        camera.position = SCNVector3(0, 3.7, 10.2); camera.look(at: SCNVector3(0, isLaptop ? 0.8 : 0.35, -0.2))
        scene.rootNode.addChildNode(camera); pointOfView = camera; far = (camera.position, camera.eulerAngles)
        let soft = SCNNode(); soft.light = SCNLight(); soft.light?.type = .ambient; soft.light?.intensity = 760
        let side = SCNNode(); side.light = SCNLight(); side.light?.type = .directional; side.light?.intensity = 330; side.eulerAngles = SCNVector3(-1.0, 0.5, 0)
        scene.rootNode.addChildNode(soft); scene.rootNode.addChildNode(side)
        turn(); paint()
    }
    required init?(coder: NSCoder) { nil }
    deinit { ticker?.invalidate(); minute?.invalidate() }

    // MARK: Model

    private func add(_ geometry: SCNGeometry, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ light: UInt32, _ dark: UInt32, to parent: SCNNode? = nil) {
        let paint = SCNMaterial(); paint.lightingModel = .lambert
        geometry.materials = [paint]; parts.append((paint, light, dark))
        let node = SCNNode(geometry: geometry); node.position = SCNVector3(x, y, z)
        (parent ?? turntable).addChildNode(node)
    }
    private func plate(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, round: CGFloat) -> SCNGeometry {
        // A box rounds all its edges by the same amount. A drawn outline gives thin plates with round corners.
        let outline = NSBezierPath(roundedRect: NSRect(x: -w / 2, y: -d / 2, width: w, height: d), xRadius: round, yRadius: round)
        // The shape takes its smoothness from the outline when it is made. The default is for points on a screen, and this Mac is three units wide.
        outline.flatness = 0.002
        let shape = SCNShape(path: outline, extrusionDepth: h)
        shape.chamferRadius = min(0.015, h / 3)
        return shape
    }
    private func lay(_ geometry: SCNGeometry, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ light: UInt32, _ dark: UInt32) {
        add(geometry, x, y, z, light, dark); turntable.childNodes.last?.eulerAngles.x = -.pi / 2
    }

    private func buildLaptop() {
        lay(plate(3.2, 0.12, 2.2, round: 0.16), 0, 0, 0, 0xD2D1CC, 0x55555A)
        lay(plate(2.78, 0.012, 0.98, round: 0.05), 0, 0.064, -0.36, 0xBDBBB5, 0x3C3C40)
        lay(plate(1.4, 0.012, 0.84, round: 0.06), 0, 0.064, 0.62, 0xC4C2BC, 0x606066)
        // Five rows of keys. They share one shape and one paint.
        let cap = SCNBox(width: 0.166, height: 0.03, length: 0.15, chamferRadius: 0.02); key.lightingModel = .lambert; cap.materials = [key]
        for row in 0..<5 {
            for column in 0..<14 where !(row == 4 && (4...8).contains(column)) {
                let node = SCNNode(geometry: cap); node.position = SCNVector3(-1.268 + CGFloat(column) * 0.195, 0.08, -0.72 + CGFloat(row) * 0.18); turntable.addChildNode(node); keys.insert(node)
            }
        }
        let bar = SCNBox(width: 0.946, height: 0.03, length: 0.15, chamferRadius: 0.02); bar.materials = [key]
        let space = SCNNode(geometry: bar); space.position = SCNVector3(-0.098, 0.08, 0); turntable.addChildNode(space); keys.insert(space)

        lid.position = SCNVector3(0, 0.07, -1.08); turntable.addChildNode(lid)
        add(plate(3.2, 0.06, 2.1, round: 0.16), 0, 1.05, 0, 0xD2D1CC, 0x55555A, to: lid)
        let glass = plate(3.04, 0.01, 1.94, round: 0.1); add(glass, 0, 1.06, 0.034, 0x141515, 0x0C0C0D, to: lid)
        let face = SCNPlane(width: 2.94, height: 1.874); face.cornerRadius = 0.07; screen.lightingModel = .constant; face.materials = [screen]
        // The picture is larger than the screen on the page, so it needs smaller copies of itself to stay calm.
        screen.diffuse.mipFilter = .linear; screen.diffuse.maxAnisotropy = 8
        let front = display; front.geometry = face; front.position = SCNVector3(0, 1.06, 0.042); lid.addChildNode(front)
        lid.eulerAngles.x = angle
    }
    private func buildBox() {
        lay(plate(2.2, 0.75, 2.2, round: 0.42), 0, 0.3, 0, 0xD2D1CC, 0x606066)
        let face = SCNPlane(width: 0.9, height: 0.9); screen.lightingModel = .constant; face.materials = [screen]
        let top = SCNNode(geometry: face); top.position = SCNVector3(0, 0.69, 0); top.eulerAngles.x = -.pi / 2; turntable.addChildNode(top)
    }

    // MARK: Look

    /// The angle of the lid: open, or most of the way down when the Mac may run closed.
    private var angle: CGFloat { look.lidCanClose && look.isAwake ? 0.62 : -0.3 }

    private var isOpen: Bool { look.isLaptop && angle < 0 && !look.isScreenOff }

    func show(_ facts: MacMiniDesktop.Facts) {
        guard look.isLaptop else { return }
        var facts = facts
        facts.isAwake = look.isAwake; facts.isScreenOff = look.isScreenOff
        guard facts != desk.facts else { return }
        desk.facts = facts; wake()
    }
    /// Draws the desktop until nothing on it moves. A desktop that stands still costs nothing.
    private func wake() {
        guard look.isLaptop, opened, window != nil, ticker == nil else { return }
        lastTick = CACurrentMediaTime()
        // The picture on the screen is small, so 30 pictures a second look the same as 60.
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common); ticker = timer
        tick()
    }
    private func tick() {
        let now = CACurrentMediaTime(), isMoving = desk.step(CGFloat(min(max(now - lastTick, 0), 0.05)))
        lastTick = now
        drawDesk()
        if !isMoving { ticker?.invalidate(); ticker = nil }
    }
    private func drawDesk() { screen.diffuse.contents = desk.picture(); needsDisplay = true }

    private func follow() {
        guard opened else { return }
        if isNear, !isOpen { leave() }
        change(0.6) { lid.eulerAngles.x = angle }
        guard !look.isLaptop else { return }
        // The picture on the screen fades over to the next one.
        let fade = CATransition(); fade.type = .fade; fade.duration = moves ? 0.3 : 0
        layer?.add(fade, forKey: "look")
        paint()
    }
    private func paint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func color(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        for part in parts { part.paint.diffuse.contents = color(isDark ? part.dark : part.light) }
        key.diffuse.contents = color(isDark ? 0x202023 : 0x3A3A3C)
        desk.isDark = isDark
        if look.isLaptop { drawDesk() } else { screen.diffuse.contents = Self.picture(CGSize(width: 400, height: 400), box: color(isDark ? 0x606066 : 0xD2D1CC)) }
        needsDisplay = true
    }
    /// The mark of cState on top of a Mac without a screen.
    private static func picture(_ size: CGSize, box: NSColor) -> NSImage {
        let orange = NSColor(cgColor: CSAppIconArt.orange) ?? .orange
        return NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            box.setFill(); rect.fill()
            let height = rect.height * 0.7
            var place = CSLogoGeometry.transform(into: CGRect(x: rect.midX - height * CSLogoGeometry.aspect / 2, y: rect.midY - height / 2, width: height * CSLogoGeometry.aspect, height: height))
            guard let c = CSLogoGeometry.c.copy(using: &place), let dot = CSLogoGeometry.dot.copy(using: &place) else { return false }
            context.setFillColor(NSColor(white: 0.08, alpha: 1).cgColor); context.addPath(c); context.fillPath()
            context.setFillColor(orange.cgColor); context.addPath(dot); context.fillPath()
            return true
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
    private func turn() { turntable.eulerAngles = SCNVector3(pitch, yaw, 0) }
    private func change(_ seconds: Double, _ changes: () -> Void) {
        SCNTransaction.begin(); SCNTransaction.animationDuration = moves ? seconds : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        changes(); SCNTransaction.commit(); needsDisplay = true
    }
    /// The Mac opens once, when the page comes up.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        minute?.invalidate(); minute = nil
        guard window != nil else { ticker?.invalidate(); ticker = nil; leaving?.cancel(); return }
        if look.isLaptop {
            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self, self.window?.occlusionState.contains(.visible) == true, self.desk.readClock() { self.wake() } } }
            timer.tolerance = 5; RunLoop.main.add(timer, forMode: .common); minute = timer
        }
        guard !opened else { return wake() }
        opened = true
        desk.start(); wake()
        guard moves else { lid.eulerAngles.x = angle; return }
        lid.eulerAngles.x = 1.56; yaw = -1.1; turn()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.change(1.0) { self.lid.eulerAngles.x = self.angle; self.yaw = Self.rest; self.turn() }
        }
    }

    // MARK: Pointer

    /// The place on the small desktop under a point of the view.
    private func place(_ point: NSPoint) -> CGPoint? {
        guard isOpen, let hit = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first, hit.node === display else { return nil }
        let at = hit.localCoordinates, size = MacMiniDesktop.size
        return CGPoint(x: (at.x / 2.94 + 0.5) * size.width, y: (0.5 - at.y / 1.874) * size.height)
    }
    /// The Mac comes nearer and turns its screen to the person. It stays a thing with a depth: the keyboard shows, and it tilts with the pointer.
    private func come() {
        coming?.cancel(); coming = nil
        guard isOpen, !isNear else { return }
        isNear = true
        change(0.7) {
            yaw = -0.16; pitch = 0.05; turn()
            eye.position = SCNVector3(0, 2.7, 9.3); eye.look(at: SCNVector3(0, 0.86, -0.3))
        }
    }
    private func leave() {
        leaving?.cancel(); leaving = nil; coming?.cancel(); coming = nil
        desk.hover(nil); wake()
        guard isNear else { return }
        isNear = false; holdsWindow = false; desk.letGo()
        change(0.7) { yaw = Self.rest; pitch = 0; turn(); eye.position = far.position; eye.eulerAngles = far.angles }
    }
    /// A key or the trackpad goes down under the pointer and comes up again.
    private func press(_ point: NSPoint) {
        guard let node = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node, keys.contains(node), moves else { return }
        let home = node.position.y
        guard node.action(forKey: "press") == nil else { return }
        let down = SCNAction.moveBy(x: 0, y: -0.022, z: 0, duration: 0.05), up = SCNAction.move(to: SCNVector3(node.position.x, home, node.position.z), duration: 0.16)
        up.timingMode = .easeOut
        node.runAction(.sequence([down, up]), forKey: "press")
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pressed = point; dragged = false; spin = 0
        if let at = place(point), desk.hold(at) { holdsWindow = true; wake(); return }
        press(point)
        yaw = turntable.presentation.eulerAngles.y; pitch = turntable.presentation.eulerAngles.x
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; turn(); SCNTransaction.commit()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !dragged, hypot(point.x - pressed.x, point.y - pressed.y) < 3 { return }
        dragged = true
        // The top edge of a small window moves that window. Everything else turns the Mac.
        if holdsWindow { if let at = place(point) { desk.pull(at); wake() }; return }
        coming?.cancel(); coming = nil
        NSCursor.closedHand.set()
        let step = event.deltaX * 0.008, seconds = max(event.timestamp - spinTime, 0.004)
        spinTime = event.timestamp; spin = spin * 0.6 + step / seconds * 0.4
        yaw += step; pitch = min(max(pitch + event.deltaY * 0.005, -0.35), 0.6)
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; turn(); SCNTransaction.commit(); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; dragged = false; holdsWindow = false; desk.letGo() }
        if dragged, !holdsWindow {
            NSCursor.openHand.set()
            if event.timestamp - spinTime < 0.08, abs(spin) > 0.3 { change(0.9) { yaw += min(max(spin, -6), 6) * 0.22; turn() } }
        }
        guard !dragged, let at = place(convert(event.locationInWindow, from: nil)) else { return }
        if desk.click(at) == .keepAwake { toggle() }
        come(); wake()
    }
    private var wasOnScreen = false
    override func mouseMoved(with event: NSEvent) {
        leaving?.cancel(); leaving = nil
        let at = place(convert(event.locationInWindow, from: nil))
        (at.map(desk.isButton) == true ? NSCursor.pointingHand : at == nil ? .openHand : .arrow).set()
        // Only a pointer on the small screen moves something there.
        if at != nil || wasOnScreen { desk.hover(at); wake() }
        wasOnScreen = at != nil
        // A pointer that only passes does not bring the Mac nearer.
        if at == nil { coming?.cancel(); coming = nil }
        else if !isNear, coming == nil {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if self?.pressed == nil { self?.come() } } }
            coming = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }
    override func mouseEntered(with event: NSEvent) { leaving?.cancel(); leaving = nil }
    /// The Mac goes back a moment after the pointer left it.
    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        coming?.cancel(); coming = nil
        desk.hover(nil); wake()
        guard isNear else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if self?.pressed == nil { self?.leave() } } }
        leaving = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) {}
}

/// The name that Apple sells this Mac under, such as "MacBook Pro (16-inch, Nov 2024)".
enum MacProduct {
    static let name: String? = {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return nil }
        let text = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        return text.isEmpty ? nil : text
    }()
}
