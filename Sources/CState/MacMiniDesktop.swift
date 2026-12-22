import AppKit

/// A number that moves like a weight on a spring. `k` is the stiffness and `c` the damping.
struct MiniSpring {
    var x: CGFloat, target: CGFloat, v: CGFloat = 0
    var k: CGFloat = 260, c: CGFloat = 24
    init(_ x: CGFloat, k: CGFloat = 260, c: CGFloat = 24) { self.x = x; target = x; self.k = k; self.c = c }
    var isStill: Bool { abs(x - target) < 0.001 && abs(v) < 0.01 }
    mutating func step(_ seconds: CGFloat) {
        guard !isStill else { return snap() }
        // Small steps keep a stiff spring stable when a frame is late.
        let count = max(1, Int((seconds * 120).rounded(.up))), h = seconds / CGFloat(count)
        for _ in 0..<count { v += (-k * (x - target) - c * v) * h; x += v * h }
    }
    mutating func snap() { x = target; v = 0 }
}

/// The desktop on the screen of the small 3D Mac: a menu bar, a Dock with the icons of this Mac, and windows that open, move and close. It draws a frame only while something moves.
@MainActor final class MacMiniDesktop {
    enum App: Int, CaseIterable {
        case finder, cstate, safari, calendar, terminal, trash
        var title: String { ["Finder", "cState", "Safari", "Calendar", "Terminal", "Finder"][rawValue] }
        fileprivate var home: CGRect {
            switch self {
            case .finder: CGRect(x: 42, y: 62, width: 262, height: 150)
            case .cstate: CGRect(x: 74, y: 31, width: 332, height: 215)
            case .safari: CGRect(x: 158, y: 40, width: 280, height: 180)
            case .calendar: CGRect(x: 262, y: 48, width: 176, height: 168)
            case .terminal: CGRect(x: 50, y: 104, width: 250, height: 128)
            case .trash: CGRect(x: 214, y: 92, width: 220, height: 128)
            }
        }
        /// The icon that this Mac shows for the app.
        fileprivate var picture: NSImage? {
            let paths: [String]
            switch self {
            case .cstate: return NSApp.applicationIconImage
            case .trash: return NSImage(named: NSImage.trashEmptyName)
            case .finder: paths = ["/System/Library/CoreServices/Finder.app"]
            case .safari: paths = ["/System/Cryptexes/App/System/Applications/Safari.app", "/Applications/Safari.app"] // The second one is a link, and its icon has an arrow.
            case .calendar: paths = ["/System/Applications/Calendar.app"]
            case .terminal: paths = ["/System/Applications/Utilities/Terminal.app"]
            }
            return paths.first { FileManager.default.fileExists(atPath: $0) }.map { NSWorkspace.shared.icon(forFile: $0) }
        }
    }
    enum Pane: Int, CaseIterable {
        case inbox, ai, skills, prompts, mac
        var title: String { ["Inbox", "AI", "Skills", "Prompts", "This Mac"][rawValue] }
        var icon: String { ["tray", "sparkle", "lightning", "chat-text", "laptop"][rawValue] }
    }
    /// What the real Mac says.
    struct Facts: Equatable {
        var name = "This Mac"
        var battery: Int?
        var isCharging = false
        var isAwake = false
        var isScreenOff = false
        /// The real switch that the small one works, and the pane that shows it.
        var isOn = false
        var home = Pane.mac
    }
    enum Click: Equatable { case nothing, handled, keepAwake }

    static let size = CGSize(width: 480, height: 306)
    private static let detail: CGFloat = 2.5

    var facts = Facts() { didSet { if facts != oldValue { follow() } } }
    var isDark = true
    var moves = true

    private struct Window {
        enum Place { case shown, closed, inDock }
        let app: App
        var place = Place.closed
        var open = MiniSpring(0, k: 240, c: 23), full = MiniSpring(0), x = MiniSpring(0, k: 900, c: 50), y = MiniSpring(0, k: 900, c: 50)
        var since: CGFloat = 0
        var frame: CGRect {
            let home = app.home
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * full.x }
            return CGRect(x: mix(home.minX, 5) + x.x, y: mix(home.minY, 18) + y.x, width: mix(home.width, 470), height: mix(home.height, 248))
        }
    }
    /// From the back to the front.
    private var windows = App.allCases.map { Window(app: $0) }
    private var bar = MiniSpring(0), dock = MiniSpring(0, k: 280, c: 22)
    private var awake = MiniSpring(0, k: 120, c: 22), dark = MiniSpring(0, k: 160, c: 25), knob = MiniSpring(0, k: 520, c: 30)
    private var row = MiniSpring(4, k: 620, c: 40), fade = MiniSpring(1, k: 200, c: 28)
    private var near = App.allCases.map { _ in MiniSpring(0, k: 620, c: 42) }
    private var bounces: [App: CGFloat] = [:]
    private var pane = Pane.mac, last = Pane.mac
    private var pointer: CGPoint?, held: (app: App, from: CGPoint)?
    private var time: CGFloat = 0, plans: [(at: CGFloat, run: () -> Void)] = []
    private var clock = "", pictures: [App: NSImage] = [:], folder: NSImage?
    private let hasNotch = NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }

    init() {
        readClock()
        // The system keeps many sizes of an icon. One copy in the size of the Dock is quicker to draw.
        for app in App.allCases { pictures[app] = app.picture.map { Self.copy($0) } }
        folder = NSImage(named: NSImage.folderName).map { Self.copy($0) }
    }
    private static func copy(_ image: NSImage) -> NSImage {
        let side = 112
        guard let bits = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return image }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bits); NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        let result = NSImage(size: CGSize(width: side, height: side)); result.addRepresentation(bits)
        return result
    }

    // MARK: Time

    /// True when the minute changed.
    @discardableResult func readClock() -> Bool {
        let text = Self.clockFormat.string(from: Date())
        defer { clock = text }
        return text != clock
    }
    private static let clockFormat: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM jmm"); return f }()

    /// The Mac starts: the menu bar comes down, the Dock comes up, and cState opens out of the Dock.
    func start() {
        pane = facts.home; last = pane; row = MiniSpring(CGFloat(pane.rawValue), k: 620, c: 40)
        after(0.45) { [weak self] in self?.bar.target = 1; self?.dock.target = 1 }
        after(0.8) { [weak self] in self?.bounces[.cstate] = self?.time }
        after(1.15) { [weak self] in self?.show(.cstate) }
    }
    private func after(_ seconds: CGFloat, _ run: @escaping () -> Void) { plans.append((time + seconds, run)) }

    /// Moves everything on. False when the picture stands still.
    func step(_ seconds: CGFloat) -> Bool {
        time += seconds
        let due = plans.filter { $0.at <= time || !moves }
        plans.removeAll { $0.at <= time || !moves }
        due.forEach { $0.run() }
        bounces = bounces.filter { moves && time - $0.value < Self.bounceTime }
        let spots = icons()
        for n in near.indices {
            let gap = pointer.flatMap { $0.y > 258 ? abs($0.x - spots[n].midX) : nil }
            near[n].target = gap.map { max(0, 1 - $0 / 44) } ?? 0
        }
        var isMoving = !plans.isEmpty || !bounces.isEmpty || isTyping
        func go(_ spring: inout MiniSpring) { moves ? spring.step(seconds) : spring.snap(); if !spring.isStill { isMoving = true } }
        go(&bar); go(&dock); go(&awake); go(&dark); go(&knob); go(&row); go(&fade)
        for n in near.indices { go(&near[n]) }
        for n in windows.indices { go(&windows[n].open); go(&windows[n].full); go(&windows[n].x); go(&windows[n].y) }
        return isMoving
    }
    private func follow() {
        awake.target = facts.isAwake ? 1 : 0; dark.target = facts.isScreenOff ? 1 : 0; knob.target = facts.isOn ? 1 : 0
    }

    // MARK: Pointer

    private func index(_ app: App) -> Int { windows.firstIndex { $0.app == app } ?? 0 }
    private func show(_ app: App) {
        let n = index(app)
        if windows[n].place == .closed { windows[n].since = time; windows[n].x = MiniSpring(0, k: 900, c: 50); windows[n].y = windows[n].x }
        windows[n].place = .shown; windows[n].open.target = 1
        raise(app)
    }
    private func raise(_ app: App) { windows.append(windows.remove(at: index(app))) }
    private var front: Window? { windows.last { $0.place == .shown } }

    /// The place of the pointer on the screen, or nil when it left.
    func hover(_ point: CGPoint?) { pointer = point }
    func isButton(_ point: CGPoint) -> Bool { switch target(point) { case nil, .window: false; default: true } }

    private enum Target: Equatable { case app(App), light(App, Int), pane(Pane), keepAwake, window(App) }
    private func target(_ point: CGPoint) -> Target? {
        if let n = icons().firstIndex(where: { $0.insetBy(dx: -1, dy: -3).contains(point) }) { return .app(App.allCases[n]) }
        for window in windows.reversed() where window.place == .shown && window.frame.contains(point) {
            let frame = window.frame
            for n in 0..<3 where hypot(point.x - frame.minX - 11 - CGFloat(n) * 10, point.y - frame.minY - 11) < 5.5 { return .light(window.app, n) }
            guard window.app == .cstate else { return .window(window.app) }
            for pane in Pane.allCases where rowRect(CGFloat(pane.rawValue), frame).contains(point) { return .pane(pane) }
            if pane == facts.home, switchRow(content(frame)).contains(point) { return .keepAwake }
            return .window(.cstate)
        }
        return nil
    }
    func click(_ point: CGPoint) -> Click {
        guard !facts.isScreenOff, let target = target(point) else { return .nothing }
        switch target {
        case .app(let app):
            guard windows[index(app)].place != .shown else { raise(app); break }
            bounces[app] = time
            after(windows[index(app)].place == .closed ? 0.3 : 0) { [weak self] in self?.show(app) }
        case .light(let app, let n):
            raise(app)
            let i = index(app)
            if n == 2 { windows[i].full.target = windows[i].full.target == 0 ? 1 : 0; windows[i].x.target = 0; windows[i].y.target = 0 }
            else { windows[i].place = n == 0 ? .closed : .inDock; windows[i].open.target = 0 }
        case .pane(let next):
            raise(.cstate)
            if next != pane { last = pane; pane = next; row.target = CGFloat(next.rawValue); fade.x = 0; fade.v = 0; fade.target = 1 }
        case .keepAwake: raise(.cstate); return .keepAwake
        case .window(let app): raise(app)
        }
        return .handled
    }
    /// True when the pointer took a window by its top edge.
    func hold(_ point: CGPoint) -> Bool {
        guard !facts.isScreenOff, case .window(let app) = target(point) else { return false }
        let window = windows[index(app)]
        guard window.full.target == 0, point.y < window.frame.minY + 22 else { return false }
        raise(app)
        held = (app, CGPoint(x: point.x - window.x.target, y: point.y - window.y.target))
        return true
    }
    func pull(_ point: CGPoint) {
        guard let held else { return }
        let n = index(held.app), home = held.app.home
        windows[n].x.target = min(max(point.x - held.from.x, 50 - home.maxX), 430 - home.minX)
        windows[n].y.target = min(max(point.y - held.from.y, 15 - home.minY), 250 - home.minY)
    }
    func letGo() { held = nil }

    // MARK: Places

    private static let side: CGFloat = 86
    private func rowRect(_ n: CGFloat, _ frame: CGRect) -> CGRect { CGRect(x: frame.minX + 6, y: frame.minY + 43 + n * 17, width: Self.side - 12, height: 16) }
    private func content(_ frame: CGRect) -> CGRect { CGRect(x: frame.minX + Self.side + 12, y: frame.minY + 10, width: frame.width - Self.side - 24, height: frame.height - 21) }
    private func switchRow(_ area: CGRect) -> CGRect { CGRect(x: area.minX, y: area.minY + 57, width: area.width * 0.6, height: 20) }

    private static let bounceTime: CGFloat = 1.05
    private func jump(_ app: App) -> CGFloat {
        guard let start = bounces[app] else { return 0 }
        let t = (time - start) / Self.bounceTime
        return t < 0 || t > 1 ? 0 : abs(sin(t * 3 * .pi)) * 15 * pow(1 - t, 1.2)
    }
    private static let floor: CGFloat = 298
    /// The icons of the Dock. One under the pointer is larger, and the others move aside.
    private func icons() -> [CGRect] {
        let sizes = near.map { 25 + 14 * $0.x }, gap: CGFloat = 1.5, split: CGFloat = 7
        var x = (Self.size.width - sizes.reduce(0, +) - gap * CGFloat(sizes.count - 1) - split) / 2
        return sizes.enumerated().map { n, side in
            if n == sizes.count - 1 { x += split }
            defer { x += side + gap }
            return CGRect(x: x, y: Self.floor - side + (1 - dock.x) * 40, width: side, height: side)
        }
    }

    // MARK: Drawing

    private func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: alpha) }
    private func pick(_ light: UInt32, _ dark: UInt32) -> NSColor { hex(isDark ? dark : light) }
    private var ink: NSColor { pick(0x141515, 0xF2F2F0) }
    private var dim: NSColor { pick(0x6E6D69, 0x9A9A9E) }
    private var page: NSColor { pick(0xFFFFFF, 0x1C1C1E) }
    private var panel: NSColor { pick(0xECEBE8, 0x29292B) }
    private var fill: NSColor { pick(0xDAD9D5, 0x464648) }
    private let orange = NSColor(cgColor: CSAppIconArt.orange) ?? .orange

    private func round(_ rect: CGRect, _ radius: CGFloat, _ color: NSColor) { color.setFill(); let r = max(0, min(radius, rect.width / 2, rect.height / 2)); NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill() }
    private func font(_ size: CGFloat, _ bold: Bool) -> NSFont { NSFont(name: bold ? "AcariSans-Bold" : "AcariSans-Medium", size: size) ?? .systemFont(ofSize: size, weight: bold ? .bold : .medium) }
    private func write(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor, bold: Bool = false, align: NSTextAlignment = .left, width: CGFloat = 200, lines: CGFloat = 1, font: NSFont? = nil) {
        let style = NSMutableParagraphStyle(); style.lineBreakMode = lines > 1 ? .byWordWrapping : .byTruncatingTail; style.alignment = align
        let left = align == .right ? x - width : align == .center ? x - width / 2 : x
        (text as NSString).draw(with: CGRect(x: left, y: y, width: width, height: size * 1.4 * lines), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: font ?? self.font(size, bold), .foregroundColor: color, .paragraphStyle: style])
    }
    private var tinted: [String: NSImage] = [:]
    /// An icon in one color. `name` is the name in the asset catalog.
    private func icon(_ name: String, _ rect: CGRect, _ color: NSColor) {
        let key = name + color.description
        if tinted[key] == nil, let shape = NSImage(named: name) {
            tinted[key] = NSImage(size: CGSize(width: 64, height: 64), flipped: false) { all in
                let part = min(64 / shape.size.width, 64 / shape.size.height), size = CGSize(width: shape.size.width * part, height: shape.size.height * part)
                shape.draw(in: CGRect(x: (64 - size.width) / 2, y: (64 - size.height) / 2, width: size.width, height: size.height)); color.set(); all.fill(using: .sourceIn); return true
            }
        }
        if let image = tinted[key] { put(image, rect) }
    }
    private func put(_ image: NSImage, _ rect: CGRect) { image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }
    private func mark(_ context: CGContext, _ middle: CGPoint, _ height: CGFloat, _ c: NSColor, _ dot: NSColor) {
        var place = CSLogoGeometry.transform(into: CGRect(x: middle.x - height * CSLogoGeometry.aspect / 2, y: middle.y - height / 2, width: height * CSLogoGeometry.aspect, height: height))
        for (path, color) in [(CSLogoGeometry.c, c), (CSLogoGeometry.dot, dot)] {
            guard let path = path.copy(using: &place) else { continue }
            context.setFillColor(color.cgColor); context.addPath(path); context.fillPath()
        }
    }
    private func faded(_ context: CGContext, _ alpha: CGFloat, _ draw: () -> Void) {
        guard alpha > 0.004 else { return }
        guard alpha < 0.996 else { return draw() }
        context.saveGState(); context.setAlpha(min(max(alpha, 0), 1)); context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw(); context.endTransparencyLayer(); context.restoreGState()
    }

    func picture() -> CGImage? {
        let scale = Self.detail, width = Int(Self.size.width * scale), height = Int(Self.size.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: scale, y: -scale)
        let old = NSGraphicsContext.current; defer { NSGraphicsContext.current = old }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        // The wallpaper is orange while the Mac stays awake, and has the color of the night while it may sleep.
        backdrop(context, pick(0xA9C6EE, 0x2C3550), pick(0x9BBBE8, 0x36415F), ink)
        faded(context, awake.x) { backdrop(context, orange, hex(0xE4602A), .black) }
        for window in windows where window.open.x > 0.01 { draw(window, context) }
        drawDock(context)
        if hasNotch { round(CGRect(x: 214, y: -6, width: 52, height: 18.5), 4, .black) }
        if dark.x > 0.004 { NSColor.black.withAlphaComponent(min(dark.x, 1)).setFill(); CGRect(origin: .zero, size: Self.size).fill(using: .sourceOver) }
        return context.makeImage()
    }
    /// The wallpaper with the menu bar, which has no field of its own.
    private func backdrop(_ context: CGContext, _ back: NSColor, _ shape: NSColor, _ text: NSColor) {
        back.setFill(); CGRect(origin: .zero, size: Self.size).fill()
        mark(context, CGPoint(x: 318, y: 176), 400, shape, shape)
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x: 0, y: (bar.x - 1) * 16)
        // The mark of cState stands where the menu of the system is.
        mark(context, CGPoint(x: 12, y: 7), 7.5, text, text)
        let name = front?.app.title ?? "Finder"
        write(name, 22, 2.2, 7, text, bold: true)
        var x = 22 + (name as NSString).size(withAttributes: [.font: font(7, true)]).width + 7
        for word in ["File", "Edit", "View", "Window"] { write(word, x, 2.2, 7, text); x += (word as NSString).size(withAttributes: [.font: font(7, false)]).width + 7 }
        write(clock, Self.size.width - 9, 2.2, 7, text, align: .right, width: 120)
        guard let battery = facts.battery else { return }
        let end = Self.size.width - 16 - (clock as NSString).size(withAttributes: [.font: font(7, false)]).width
        round(CGRect(x: end - 13, y: 4.2, width: 12, height: 6), 1.8, text.withAlphaComponent(0.3))
        round(CGRect(x: end - 12.2, y: 5, width: max(1.4, 10.4 * CGFloat(battery) / 100), height: 4.4), 1.1, text)
        round(CGRect(x: end - 0.6, y: 6.1, width: 1, height: 2.2), 0.5, text.withAlphaComponent(0.4))
    }

    private func drawDock(_ context: CGContext) {
        let spots = icons()
        guard let first = spots.first, let last = spots.last else { return }
        let low = (1 - dock.x) * 40
        round(CGRect(x: first.minX - 4, y: Self.floor - 27 + low, width: last.maxX - first.minX + 8, height: 31.5), 9, isDark ? hex(0x1C1C1E, 0.62) : hex(0xFFFFFF, 0.6))
        round(CGRect(x: last.minX - 4.6, y: Self.floor - 21 + low, width: 0.8, height: 17), 0.4, dim.withAlphaComponent(0.6))
        for (n, app) in App.allCases.enumerated() {
            let spot = spots[n].offsetBy(dx: 0, dy: -jump(app))
            if let image = pictures[app] { put(image, spot) }
            if app != .trash, windows[index(app)].place != .closed || app == .finder { round(CGRect(x: spot.midX - 0.9, y: Self.floor + 0.9 + low, width: 1.8, height: 1.8), 0.9, ink) }
        }
    }

    private func draw(_ window: Window, _ context: CGContext) {
        let frame = window.frame, open = window.open.x, icon = icons()[window.app.rawValue]
        context.saveGState(); defer { context.restoreGState() }
        // It comes out of its icon in the Dock and goes back there. A closed window only gets smaller.
        let isClosed = window.place == .closed, size = isClosed ? 0.92 + 0.08 * open : 0.08 + 0.92 * open, far = isClosed ? 0 : 1 - open
        context.translateBy(x: frame.midX + (icon.midX - frame.midX) * far, y: frame.midY + (icon.midY - frame.midY) * far)
        context.scaleBy(x: size, y: size); context.translateBy(x: -frame.midX, y: -frame.midY)
        faded(context, isClosed ? open : min(1, open * 3)) {
            // A thin edge keeps two windows apart.
            round(frame.insetBy(dx: -0.6, dy: -0.6), 8.6, isDark ? hex(0x000000, 0.5) : hex(0x000000, 0.16))
            context.saveGState(); NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8).addClip()
            switch window.app {
            case .cstate: drawCState(frame, context)
            case .finder: drawFinder(frame)
            case .safari: drawSafari(frame, context)
            case .calendar: drawCalendar(frame)
            case .terminal: drawTerminal(frame, window)
            case .trash: drawTrash(frame)
            }
            for (n, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() { round(CGRect(x: frame.minX + 8 + CGFloat(n) * 10, y: frame.minY + 8, width: 6, height: 6), 3, window.app == front?.app ? hex(UInt32(color)) : fill) }
            context.restoreGState()
        }
    }

    // MARK: Apps

    private func drawFinder(_ frame: CGRect) {
        page.setFill(); frame.fill(); panel.setFill(); CGRect(x: frame.minX, y: frame.minY, width: 70, height: frame.height).fill()
        let places = [("desktop", "Desktop"), ("folder-open", "Documents"), ("export", "Downloads"), ("house", "Home")]
        for (n, item) in places.enumerated() {
            let y = frame.minY + 26 + CGFloat(n) * 15
            if n == 3 { round(CGRect(x: frame.minX + 5, y: y - 2, width: 60, height: 14), 3.5, fill) }
            icon("Phosphor-" + item.0, CGRect(x: frame.minX + 10, y: y + 0.8, width: 8.4, height: 8.4), n == 3 ? orange : dim); write(item.1, frame.minX + 22, y, 7.2, ink)
        }
        write("Home", frame.minX + 82, frame.minY + 6, 8.5, ink, bold: true)
        let across = max(3, Int((frame.width - 80) / 60)), names = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"], step = (frame.width - 80) / CGFloat(across)
        for (n, name) in names.enumerated() {
            let x = frame.minX + 75 + step * (CGFloat(n % across) + 0.5), y = frame.minY + 28 + CGFloat(n / across) * 58
            if let folder { put(folder, CGRect(x: x - 18, y: y, width: 36, height: 36)) }
            write(name, x, y + 37, 7.2, ink, align: .center, width: step)
        }
    }
    private func drawTrash(_ frame: CGRect) {
        page.setFill(); frame.fill()
        write("Trash", frame.midX, frame.minY + 6, 8.5, ink, bold: true, align: .center)
        if let image = pictures[.trash] { put(image, CGRect(x: frame.midX - 20, y: frame.midY - 24, width: 40, height: 40)) }
        write("Nothing in this one", frame.midX, frame.midY + 20, 7.6, dim, align: .center)
    }
    private func drawSafari(_ frame: CGRect, _ context: CGContext) {
        page.setFill(); frame.fill(); panel.setFill(); CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 22).fill()
        round(CGRect(x: frame.midX - 62, y: frame.minY + 5, width: 124, height: 12.5), 4, fill)
        icon("Phosphor-lock-simple", CGRect(x: frame.midX - 27, y: frame.minY + 8, width: 6.5, height: 6.5), dim); write("cstate.app", frame.midX + 4, frame.minY + 6.6, 7.2, ink, align: .center, width: 60)
        let top = frame.minY + 22, height = frame.height - 22
        mark(context, CGPoint(x: frame.midX, y: top + height * 0.26), 34, ink, orange)
        write("More than just\nstatus pages", frame.midX, top + height * 0.42, 14, ink, bold: true, align: .center, width: frame.width - 30, lines: 2.2)
        round(CGRect(x: frame.midX - 32, y: top + height * 0.76, width: 64, height: 17), 8.5, orange); write("Download", frame.midX, top + height * 0.76 + 3.2, 7.8, hex(0x141515), bold: true, align: .center)
    }
    private func drawCalendar(_ frame: CGRect) {
        page.setFill(); frame.fill()
        let calendar = Calendar.current, now = Date()
        guard let month = calendar.dateInterval(of: .month, for: now), let days = calendar.range(of: .day, in: .month, for: now) else { return }
        write(now.formatted(.dateTime.month(.wide)), frame.minX + 12, frame.minY + 20, 13, ink, bold: true)
        write(now.formatted(.dateTime.year()), frame.maxX - 12, frame.minY + 23.4, 9, dim, align: .right, width: 50)
        let skip = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7, step = (frame.width - 16) / 7, tall = min(20, (frame.height - 56) / 6)
        for n in 0..<7 { write(calendar.veryShortStandaloneWeekdaySymbols[(n + calendar.firstWeekday - 1) % 7], frame.minX + 8 + step * (CGFloat(n) + 0.5), frame.minY + 40, 6.4, dim, bold: true, align: .center, width: step) }
        for day in days {
            let n = day - 1 + skip, x = frame.minX + 8 + step * (CGFloat(n % 7) + 0.5), y = frame.minY + 52 + CGFloat(n / 7) * tall, isToday = day == calendar.component(.day, from: now)
            if isToday { round(CGRect(x: x - 7.5, y: y - 2.4, width: 15, height: 15), 7.5, orange) }
            write("\(day)", x, y, 7.6, isToday ? hex(0x141515) : ink, bold: isToday, align: .center, width: step)
        }
    }
    private static let command = "npx skills add cstate/cstate-ai-skills"
    /// The command types itself when the window opens.
    private var isTyping: Bool { let window = windows[index(.terminal)]; return moves && window.place == .shown && time - window.since < 0.5 + CGFloat(Self.command.count) / 26 }
    private func drawTerminal(_ frame: CGRect, _ window: Window) {
        hex(0x141515).setFill(); frame.fill(); hex(0x29292B).setFill(); CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 22).fill()
        let mono = NSFont.monospacedSystemFont(ofSize: 7.4, weight: .medium), wide = ("m" as NSString).size(withAttributes: [.font: mono]).width
        write("zsh", frame.midX, frame.minY + 6, 7.6, hex(0x9A9A9E), bold: true, align: .center)
        let count = moves ? min(Self.command.count, max(0, Int((time - window.since - 0.5) * 26))) : Self.command.count
        write("~", frame.minX + 10, frame.minY + 30, 7.4, hex(0x8FBCF2), font: mono); write("%", frame.minX + 10 + wide * 2, frame.minY + 30, 7.4, orange, font: mono)
        write(String(Self.command.prefix(count)), frame.minX + 10 + wide * 4, frame.minY + 30, 7.4, hex(0xF2F2F0), width: frame.width - 40, font: mono)
        hex(0xF2F2F0).setFill(); CGRect(x: frame.minX + 10 + wide * CGFloat(4 + count), y: frame.minY + 30.5, width: wide, height: 9).fill()
    }

    // MARK: cState

    private func drawCState(_ frame: CGRect, _ context: CGContext) {
        page.setFill(); frame.fill()
        panel.setFill(); CGRect(x: frame.minX, y: frame.minY, width: Self.side, height: frame.height).fill()
        mark(context, CGPoint(x: frame.minX + 14, y: frame.minY + 30), 9.6, ink, orange); write("State", frame.minX + 18.8, frame.minY + 23, 11, ink, bold: true)
        round(rowRect(row.x, frame), 4, fill)
        for item in Pane.allCases {
            let rect = rowRect(CGFloat(item.rawValue), frame)
            icon("Phosphor-" + item.icon, CGRect(x: rect.minX + 5, y: rect.minY + 3.4, width: 9.2, height: 9.2), ink)
            write(item.title, rect.minX + 18.5, rect.minY + 2.6, 8.2, ink, bold: item == pane, width: 54)
        }
        let area = content(frame)
        if last != pane { faded(context, 1 - fade.x) { draw(last, area, context) } }
        faded(context, fade.x) { context.saveGState(); context.translateBy(x: 0, y: (1 - fade.x) * 5); draw(pane, area, context); context.restoreGState() }
    }
    private func draw(_ pane: Pane, _ area: CGRect, _ context: CGContext) {
        write(pane.title, area.minX, area.minY - 2, 10.5, ink, bold: true)
        if pane == facts.home { drawSwitch(pane, area, context) }
        let top = area.minY + (pane == facts.home ? 86 : 20), left = area.maxY - top
        switch pane {
        case .inbox:
            fan(CGPoint(x: area.midX, y: area.midY - 14), ["lightning", "tray", "chat-text"], context)
            write("Your inbox", area.midX, area.midY + 24, 11, ink, bold: true, align: .center)
            write("Requests from your agents come here", area.midX, area.midY + 40, 7.8, dim, align: .center)
        case .ai:
            let height: CGFloat = 23
            for (n, agent) in [("claude-code", "Claude Code"), ("codex", "Codex"), ("antigravity-cli", "Antigravity CLI"), ("opencode", "OpenCode"), ("cursor-agent", "Cursor Agent"), ("goose", "Goose")].prefix(Int(left / height)).enumerated() {
                let y = top + CGFloat(n) * height
                if n > 0 { round(CGRect(x: area.minX, y: y, width: area.width, height: 0.6), 0, fill) }
                let color = CSAgentMark.color(of: agent.0).map { NSColor($0).usingColorSpace(.sRGB) ?? ink } ?? ink
                icon("Agent-" + agent.0, CGRect(x: area.minX + 2, y: y + 5.4, width: 12, height: 12), color); write(agent.1, area.minX + 21, y + 6, 8.4, ink, bold: true)
                icon("Phosphor-caret-right", CGRect(x: area.maxX - 9, y: y + 8, width: 7, height: 7), dim)
            }
        case .skills:
            let width = (area.width - 8) / 2
            for (n, kit) in CSSkillKit.all.prefix(2).enumerated() {
                let card = CGRect(x: area.minX + CGFloat(n) * (width + 8), y: top, width: width, height: 62), color = NSColor(kit.color.fill).usingColorSpace(.sRGB) ?? orange
                round(card, 7, color); icon("Phosphor-" + kit.icon, CGRect(x: card.minX + 8, y: card.minY + 8, width: 15, height: 15), hex(0x141515)); write(kit.name, card.minX + 8, card.maxY - 18, 9, hex(0x141515), bold: true, width: width - 16)
            }
            for (n, skill) in (CSSkillKit.all.first?.skills ?? []).prefix(Int((left - 70) / 22)).enumerated() {
                let y = top + 70 + CGFloat(n) * 22
                if n > 0 { round(CGRect(x: area.minX, y: y, width: area.width, height: 0.6), 0, fill) }
                icon("Phosphor-lightning", CGRect(x: area.minX + 2, y: y + 6, width: 10, height: 10), dim); write(skill.name, area.minX + 19, y + 5.4, 8, ink, bold: true, width: area.width - 30)
            }
        case .prompts:
            for (n, turn, x, color) in [(1, -8, -70, hex(0xC4A8F0)), (2, 8, 70, hex(0x8FBCF2)), (0, 0, 0, hex(0xF5C542))] as [(Int, CGFloat, CGFloat, NSColor)] {
                context.saveGState(); context.translateBy(x: area.midX + x, y: area.midY + 8 + abs(x) * 0.08); context.rotate(by: turn * .pi / 180)
                round(CGRect(x: -36, y: -48, width: 72, height: 96), 9, page); round(CGRect(x: -34, y: -46, width: 68, height: 92), 8, color)
                icon("Phosphor-chat-text", CGRect(x: -27, y: -39, width: 14, height: 14), hex(0x141515))
                write(CSPromptDemo.prompts[n].title, -27, 14, 8.6, hex(0x141515), bold: true, width: 56, lines: 2)
                context.restoreGState()
            }
        case .mac:
            let info = ProcessInfo.processInfo, width = (area.width - 7) / 2, height = min(38, (left - 7) / 2), hours = Int(info.systemUptime / 3600)
            var tiles = [("Memory", "\(info.physicalMemory >> 30) GB"), ("Chip", "\(info.processorCount) cores"), ("Since restart", hours < 48 ? "\(hours) h" : "\(hours / 24) days")]
            tiles.insert(facts.battery.map { ("Battery", "\($0)%") } ?? ("macOS", "\(info.operatingSystemVersion.majorVersion).\(info.operatingSystemVersion.minorVersion)"), at: 0)
            for (n, item) in tiles.enumerated() {
                let card = CGRect(x: area.minX + CGFloat(n % 2) * (width + 7), y: top + CGFloat(n / 2) * (height + 7), width: width, height: height)
                round(card, 6, panel); write(item.0, card.minX + 8, card.minY + 5, 7.4, dim, width: width - 14); write(item.1, card.minX + 8, card.minY + 15, 9.6, ink, bold: true, width: width - 14)
                guard n == 0, let battery = facts.battery else { continue }
                round(CGRect(x: card.minX + 8, y: card.maxY - 7, width: width - 16, height: 3), 1.5, fill)
                round(CGRect(x: card.minX + 8, y: card.maxY - 7, width: (width - 16) * CGFloat(battery) / 100, height: 3), 1.5, ink)
            }
        }
    }
    private func fan(_ middle: CGPoint, _ icons: [String], _ context: CGContext) {
        for (n, turn, x, color) in [(0, -14, -30, hex(0xF4A9C4)), (2, 14, 30, hex(0x8FBCF2)), (1, 0, 0, orange)] as [(Int, CGFloat, CGFloat, NSColor)] {
            context.saveGState(); context.translateBy(x: middle.x + x, y: middle.y + abs(x) * 0.1); context.rotate(by: turn * .pi / 180)
            let half: CGFloat = n == 1 ? 21 : 17
            round(CGRect(x: -half - 2, y: -half - 2, width: half * 2 + 4, height: half * 2 + 4), half * 0.6 + 2, page); round(CGRect(x: -half, y: -half, width: half * 2, height: half * 2), half * 0.6, color)
            icon("Phosphor-" + icons[n], CGRect(x: -half / 2, y: -half / 2, width: half, height: half), hex(0x141515))
            context.restoreGState()
        }
    }
    /// The card with the switch. It works the real one, and the wallpaper of this small Mac follows.
    private func drawSwitch(_ pane: Pane, _ area: CGRect, _ context: CGContext) {
        let card = CGRect(x: area.minX, y: area.minY + 18, width: area.width, height: 61)
        round(card, 7, panel)
        write(pane == .mac ? facts.name : "Agents", card.minX + 9, card.minY + 7, 12, ink, bold: true, width: card.width - 82)
        write(pane == .mac ? MacProduct.name?.components(separatedBy: " (").first ?? "Mac" : facts.isOn ? "Awake while they work" : "They do not keep it awake", card.minX + 9, card.minY + 23, 7.4, dim, width: card.width - 82)
        let track = CGRect(x: card.minX + 9, y: card.minY + 41, width: 19, height: 11)
        round(track, 5.5, fill); faded(context, knob.x) { round(track, 5.5, orange) }
        round(CGRect(x: track.minX + 1.5 + 8 * knob.x, y: track.minY + 1.5, width: 8, height: 8), 4, .white)
        write("Keep awake", track.maxX + 6, track.minY + 0.2, 8, ink, bold: true, width: 70)
        // A Mac on the screen of a Mac on the screen of a Mac.
        let lid = CGRect(x: card.maxX - 62, y: card.minY + 12, width: 50, height: 32)
        round(lid, 3.4, dim); round(lid.insetBy(dx: 1.6, dy: 1.6), 2.2, pick(0xA9C6EE, 0x2C3550)); faded(context, awake.x) { round(lid.insetBy(dx: 1.6, dy: 1.6), 2.2, orange) }
        mark(context, CGPoint(x: lid.midX, y: lid.midY), 13, facts.isAwake ? .black : isDark ? .white : .black, facts.isAwake ? .black : orange)
        round(CGRect(x: lid.minX - 5, y: lid.maxY + 0.8, width: lid.width + 10, height: 3.4), 1.7, dim)
    }
}
