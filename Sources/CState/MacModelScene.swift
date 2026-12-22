import AppKit
import IOKit
import SceneKit
import SwiftUI

/// A small picture of this Mac that shows what its switches do. The lid follows "keep running with the lid closed", and the screen turns orange while the Mac stays awake.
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MacModelView { MacModelView(isLaptop: look.isLaptop) }
    func updateNSView(_ view: MacModelView, context: Context) { view.moves = !reduceMotion; view.look = look }
}

final class MacModelView: SCNView {
    var moves = true
    var look: MacModelScene.Look { didSet { if look != oldValue { follow() } } }

    private let turntable = SCNNode(), lid = SCNNode(), mark = SCNNode()
    private var parts: [(paint: SCNMaterial, light: UInt32, dark: UInt32)] = []
    private let screen = SCNMaterial(), key = SCNMaterial()
    private var yaw: CGFloat = -0.5, pitch: CGFloat = 0
    private var pressed: NSPoint?, dragged = false, opened = false, spin: CGFloat = 0, spinTime: TimeInterval = 0

    init(isLaptop: Bool) {
        look = .init(isLaptop: isLaptop)
        super.init(frame: .zero, options: nil)
        let scene = SCNScene(); self.scene = scene
        backgroundColor = .clear; antialiasingMode = .multisampling4X
        setAccessibilityElement(false)
        scene.rootNode.addChildNode(turntable)
        isLaptop ? buildLaptop() : buildBox()
        let camera = SCNNode(); camera.camera = SCNCamera(); camera.camera?.fieldOfView = 25; camera.camera?.projectionDirection = .vertical
        camera.position = SCNVector3(0, 3.3, 7.2); camera.look(at: SCNVector3(0, isLaptop ? 0.72 : 0.35, -0.1))
        scene.rootNode.addChildNode(camera); pointOfView = camera
        let soft = SCNNode(); soft.light = SCNLight(); soft.light?.type = .ambient; soft.light?.intensity = 760
        let side = SCNNode(); side.light = SCNLight(); side.light?.type = .directional; side.light?.intensity = 330; side.eulerAngles = SCNVector3(-1.0, 0.5, 0)
        scene.rootNode.addChildNode(soft); scene.rootNode.addChildNode(side)
        turn(); paint()
    }
    required init?(coder: NSCoder) { nil }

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
        lay(plate(1.16, 0.012, 0.7, round: 0.06), 0, 0.064, 0.62, 0xC4C2BC, 0x606066)
        // Five rows of keys. They share one shape and one paint.
        let cap = SCNBox(width: 0.166, height: 0.03, length: 0.15, chamferRadius: 0.02); key.lightingModel = .lambert; cap.materials = [key]
        for row in 0..<5 {
            for column in 0..<14 where !(row == 4 && (4...8).contains(column)) {
                let node = SCNNode(geometry: cap); node.position = SCNVector3(-1.268 + CGFloat(column) * 0.195, 0.08, -0.72 + CGFloat(row) * 0.18); turntable.addChildNode(node)
            }
        }
        let bar = SCNBox(width: 0.946, height: 0.03, length: 0.15, chamferRadius: 0.02); bar.materials = [key]
        let space = SCNNode(geometry: bar); space.position = SCNVector3(-0.098, 0.08, 0); turntable.addChildNode(space)

        lid.position = SCNVector3(0, 0.07, -1.08); turntable.addChildNode(lid)
        add(plate(3.2, 0.06, 2.1, round: 0.16), 0, 1.05, 0, 0xD2D1CC, 0x55555A, to: lid)
        let glass = plate(3.04, 0.01, 1.94, round: 0.1); add(glass, 0, 1.06, 0.034, 0x141515, 0x0C0C0D, to: lid)
        let face = SCNPlane(width: 2.92, height: 1.82); face.cornerRadius = 0.07; screen.lightingModel = .constant; face.materials = [screen]
        let front = SCNNode(geometry: face); front.position = SCNVector3(0, 1.06, 0.042); lid.addChildNode(front)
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

    private func follow() {
        guard opened else { return }
        change(0.6) { lid.eulerAngles.x = angle }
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
        screen.diffuse.contents = Self.picture(look, size: look.isLaptop ? CGSize(width: 730, height: 455) : CGSize(width: 400, height: 400), box: look.isLaptop ? nil : color(isDark ? 0x606066 : 0xD2D1CC))
        needsDisplay = true
    }
    /// The mark of cState. On orange, the c and its dot are black.
    private static func picture(_ look: MacModelScene.Look, size: CGSize, box: NSColor?) -> NSImage {
        let orange = NSColor(cgColor: CSAppIconArt.orange) ?? .orange
        return NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let isLit = look.isAwake && !look.isScreenOff
            (box ?? (look.isScreenOff ? .black : isLit ? orange : NSColor(white: 0.11, alpha: 1))).setFill(); rect.fill()
            guard !look.isScreenOff || box != nil else { return true }
            let height = rect.height * (box == nil ? 0.42 : 0.7)
            var place = CSLogoGeometry.transform(into: CGRect(x: rect.midX - height * CSLogoGeometry.aspect / 2, y: rect.midY - height / 2, width: height * CSLogoGeometry.aspect, height: height))
            guard let c = CSLogoGeometry.c.copy(using: &place), let dot = CSLogoGeometry.dot.copy(using: &place) else { return false }
            let onOrange = isLit && box == nil
            context.setFillColor(onOrange ? .black : box == nil ? .white : NSColor(white: 0.08, alpha: 1).cgColor); context.addPath(c); context.fillPath()
            context.setFillColor(onOrange ? .black : orange.cgColor); context.addPath(dot); context.fillPath()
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
        guard window != nil, !opened else { return }
        opened = true
        guard moves else { lid.eulerAngles.x = angle; return }
        lid.eulerAngles.x = 1.56; yaw = -1.1; turn()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.change(1.0) { self.lid.eulerAngles.x = self.angle; self.yaw = -0.5; self.turn() }
        }
    }

    // MARK: Pointer

    override func mouseDown(with event: NSEvent) {
        pressed = convert(event.locationInWindow, from: nil); dragged = false; spin = 0
        yaw = turntable.presentation.eulerAngles.y; pitch = turntable.presentation.eulerAngles.x
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; turn(); SCNTransaction.commit()
    }
    override func mouseDragged(with event: NSEvent) {
        guard pressed != nil else { return }
        dragged = true; NSCursor.closedHand.set()
        let step = event.deltaX * 0.011, seconds = max(event.timestamp - spinTime, 0.004)
        spinTime = event.timestamp; spin = spin * 0.6 + step / seconds * 0.4
        yaw += step; pitch = min(max(pitch + event.deltaY * 0.006, -0.35), 0.6)
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; turn(); SCNTransaction.commit(); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if dragged {
            NSCursor.openHand.set()
            if event.timestamp - spinTime < 0.08, abs(spin) > 0.3 { change(0.9) { yaw += min(max(spin, -6), 6) * 0.22; turn() } }
        }
        pressed = nil; dragged = false
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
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
