import AppKit
import Combine
import SwiftUI

// The floating panel: a small window that stays over every app and every Space, also over a full-screen app.
// It holds what a person reaches for many times a day: prompts to copy, chats that wait and the state of this Mac.
// It collapses to a pill. The gear changes what it shows (CSPanelLayout). A right-click opens the menu of the menu bar icon.
// The content is in CStateFloatingPanelViews.swift.

@MainActor final class CStateFloatingPanel: NSObject, ObservableObject {
    static let shared = CStateFloatingPanel()

    typealias Tab = CSPanelLayout.Tab
    /// The corner the panel grows from, so it opens away from the edge of the screen it is near.
    struct Corner: Equatable {
        var right = true, top = true
        var alignment: Alignment { right ? (top ? .topTrailing : .bottomTrailing) : (top ? .topLeading : .bottomLeading) }
    }

    @Published private(set) var isOpen = false
    @Published private(set) var isCollapsed = UserDefaults.standard.bool(forKey: "csPanelCollapsedV1")
    @Published private(set) var corner = Corner()
    @Published var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "csPanelTabV1") ?? "") ?? .prompts {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "csPanelTabV1"); pace() }
    }
    /// The panel shows its own options.
    @Published var isCustomizing = false { didSet { pace() } }
    private var layoutObserver: AnyCancellable?
    private let hotKey = CSHotKey()
    private var layout: CSPanelLayout { CSPanelStore.shared.layout }
    /// The tab on screen. A tab that was turned off gives its place to the first one.
    var shownTab: Tab { layout.tabs.contains(tab) ? tab : layout.tabs.first ?? .prompts }

    private var panel: Panel?
    private var makeModel: (() -> CStateLocalWorkspaceModel)?
    private var menu: NSMenu?
    /// Opens a pane of the main window.
    private(set) var openPane: (CSMacPane) -> Void = { _ in }
    private var size = CGSize.zero
    /// True from a collapse or an expand until the new size arrives. That change keeps the corner; others keep the top edge.
    private var turning = false

    private static let openKey = "csPanelOpenV1", placeKey = "csPanelPlaceV2"
    /// The frame the panel has or moves to. A change in the middle of a move starts from here.
    private var target = CGRect.zero
    /// The pointer inside the panel, from its top left corner, while a drag runs.
    private var grab: CGPoint?
    private var trail: [(point: CGPoint, time: TimeInterval)] = []
    private var held = PanelSnap.Edges()

    /// Call once at launch. The panel comes back when it was open at the last quit.
    func start(menu: NSMenu, model: @escaping () -> CStateLocalWorkspaceModel, openPane: @escaping (CSMacPane) -> Void) {
        self.menu = menu; makeModel = model; self.openPane = openPane
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stayOnScreen() }
        }
        hotKey.action = { [weak self] in self?.toggleFromKeyboard() }
        // The value arrives before it is saved, so the work waits one turn.
        layoutObserver = CSPanelStore.shared.$layout.receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.applyLayout() } }
        if UserDefaults.standard.bool(forKey: Self.openKey) { open() }
    }

    private func applyLayout() {
        hotKey.set(layout.shortcut)
        if let panel {
            panel.level = layout.onTop ? .floating : .normal
            panel.collectionBehavior = [.canJoinAllSpaces, layout.fullScreen ? .fullScreenAuxiliary : .fullScreenNone]
            fade()
        }
        pace()
    }

    /// Readings every 2 seconds while the person can see them, every 30 seconds for the dot, and none for a closed panel.
    private func pace() {
        let pill = isCollapsed && [.cpu, .memory].contains(layout.pillShows), tab = !isCollapsed && !isCustomizing && shownTab == .mac
        CSMacStats.shared.want(!isOpen ? nil : tab ? 2 : pill ? 5 : layout.alertsOn ? 30 : nil, for: "panel")
    }

    private var isUnderPointer = false
    func hover(_ inside: Bool) { isUnderPointer = inside; fade() }
    private func fade() {
        guard let panel else { return }
        let alpha: CGFloat = layout.fade && !isUnderPointer && !panel.isKeyWindow ? 0.6 : 1
        guard alpha != panel.alphaValue else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = alpha }
    }

    /// The keyboard shortcut also gives the panel the keyboard, so the arrow keys and the search work at once.
    private func toggleFromKeyboard() {
        if isOpen { close(); return }
        open(); setCollapsed(false); takeKeyboard()
    }
    func takeKeyboard() { panel?.makeKey() }

    /// Opens the main window where the panel is now.
    func openMain() {
        switch shownTab { case .prompts: openPane(.prompts); case .inbox: openPane(.inbox); case .mac: openPane(.thisMac) }
    }

    func toggle() { if isOpen { close() } else { open() } }

    func open() {
        guard !isOpen, let makeModel else { return }
        let panel = self.panel ?? makePanel(model: makeModel())
        self.panel = panel
        isOpen = true
        UserDefaults.standard.set(true, forKey: Self.openKey)
        applyLayout()
        panel.orderFrontRegardless()
    }

    func close() {
        guard isOpen else { return }
        CSPromptStore.shared.saveWriting()
        isOpen = false
        UserDefaults.standard.set(false, forKey: Self.openKey)
        isCustomizing = false
        panel?.orderOut(nil)
        pace()
    }

    func setCollapsed(_ value: Bool) {
        guard value != isCollapsed, let panel else { return }
        if value { CSPromptStore.shared.saveWriting(); panel.makeFirstResponder(nil) }
        settleCorner()
        turning = true
        UserDefaults.standard.set(value, forKey: "csPanelCollapsedV1")
        withAnimation(Self.reduceMotion ? nil : CSMac.ease(0.24)) { isCollapsed = value }
        pace()
    }

    /// Opens the menu of the menu bar icon at the pointer.
    func openMenu() { menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func makePanel(model: CStateLocalWorkspaceModel) -> Panel {
        let panel = Panel(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "cState floating panel"
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        // The panel moves itself, so it can snap. A SwiftUI view does not pass a background drag to the window.
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        // The panel floats over other apps, and macOS hides the tooltips of an app that is not in front.
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.animationBehavior = .none
        panel.collapse = { [weak self] in self?.setCollapsed(true) }
        panel.delegate = self
        let host = FirstClickHost(rootView: AnyView(FloatingPanelView(panel: self, model: model, viewModel: model.operatorModel).csTypefaceRoot()))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    /// The content reports its size. The window follows it, so a tab with one row is short and never half empty.
    func fit(_ new: CGSize, collapsed: Bool) {
        guard collapsed == isCollapsed, new.width > 1, new.height > 1, new != size, panel != nil else { return }
        let first = size == .zero
        size = new
        var frame = CGRect(origin: .zero, size: new)
        if first {
            // The saved place is one corner of the panel, so another size opens in the same corner of the screen.
            let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
            var point = CGPoint(x: area.maxX - PanelSnap.margin, y: area.maxY - PanelSnap.margin)
            if let saved = UserDefaults.standard.array(forKey: Self.placeKey) as? [Double], saved.count == 4 {
                corner = Corner(right: saved[0] == 1, top: saved[1] == 1); point = CGPoint(x: saved[2], y: saved[3])
            }
            frame.origin = CGPoint(x: corner.right ? point.x - new.width : point.x, y: corner.top ? point.y - new.height : point.y)
        } else {
            // The tabs stay under the pointer, except when the panel sits on the bottom edge.
            let old = target, bottom = Self.screen(of: old).map { abs(old.minY - $0.visibleFrame.minY - PanelSnap.margin) < 1 } ?? false
            let top = turning ? corner.top : !bottom
            frame.origin.x = corner.right ? old.maxX - new.width : old.minX
            frame.origin.y = top ? old.maxY - new.height : old.minY
        }
        let animated = !first && grab == nil && !Self.reduceMotion
        let resized = turning
        turning = false
        move(to: grab == nil ? onScreen(frame) : frame, animated: animated, duration: resized ? 0.24 : 0.16)
    }

    // MARK: Drag

    func dragBegan(at mouse: CGPoint) {
        guard let panel else { return }
        // A panel that still glides stops under the pointer.
        let now = panel.frame
        NSAnimationContext.runAnimationGroup { $0.duration = 0; panel.animator().setFrame(now, display: true) }
        target = now
        grab = CGPoint(x: mouse.x - now.minX, y: mouse.y - now.maxY)
        trail = [(mouse, ProcessInfo.processInfo.systemUptime)]
        held = PanelSnap.Edges()
    }

    /// The panel follows the pointer. Near an edge it holds on to it, with a tap on the trackpad. Command turns this off.
    func dragMoved(to mouse: CGPoint) {
        guard let panel, let grab else { return }
        let time = ProcessInfo.processInfo.systemUptime
        trail.append((mouse, time)); trail.removeAll { time - $0.time > 0.08 }
        var frame = CGRect(x: mouse.x - grab.x, y: mouse.y - grab.y - panel.frame.height, width: panel.frame.width, height: panel.frame.height)
        var edges = PanelSnap.Edges()
        if layout.snap, !NSEvent.modifierFlags.contains(.command), let area = Self.screen(at: mouse)?.visibleFrame { (frame, edges) = PanelSnap.snap(frame, in: area, reach: PanelSnap.hold) }
        if edges != held, edges.x != nil && edges.x != held.x || edges.y != nil && edges.y != held.y {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        held = edges
        target = frame
        panel.setFrameOrigin(frame.origin)
    }

    /// Let go near an edge and the panel glides to it. A quick throw carries it to the edge it flies to.
    func dragEnded(at mouse: CGPoint) {
        guard let panel, grab != nil else { return }
        grab = nil
        let now = ProcessInfo.processInfo.systemUptime
        var speed = CGVector.zero
        if let first = trail.first, now - first.time < 0.12, now - first.time > 0.005 {
            speed = CGVector(dx: (mouse.x - first.point.x) / (now - first.time), dy: (mouse.y - first.point.y) / (now - first.time))
        }
        var frame = panel.frame
        if let area = Self.screen(at: mouse)?.visibleFrame {
            frame = PanelSnap.rest(frame, speed: speed, in: area, free: !layout.snap || NSEvent.modifierFlags.contains(.command))
        }
        move(to: frame, animated: !Self.reduceMotion)
        settleCorner()
    }

    /// Remembers the corner of the screen the panel is nearest to, and its place there.
    private func settleCorner() {
        guard let area = Self.screen(of: target)?.visibleFrame else { return }
        corner = Corner(right: target.midX > area.midX, top: target.midY > area.midY)
        UserDefaults.standard.set([corner.right ? 1 : 0, corner.top ? 1 : 0, Double(corner.right ? target.maxX : target.minX), Double(corner.top ? target.maxY : target.minY)], forKey: Self.placeKey)
    }

    private static func screen(at point: CGPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main }
    /// The screen that holds most of the frame. A display that was unplugged leaves the main one.
    private static func screen(of frame: CGRect) -> NSScreen? {
        func overlap(_ s: NSScreen) -> CGFloat { let r = s.frame.intersection(frame); return r.isNull ? 0 : r.width * r.height }
        guard let best = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return NSScreen.main }
        return best
    }

    private func move(to frame: CGRect, animated: Bool, duration: TimeInterval = 0.24) {
        target = frame
        guard let panel, frame != panel.frame else { return }
        guard animated else { panel.setFrame(frame, display: true); panel.invalidateShadow(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak panel] in MainActor.assumeIsolated { panel?.invalidateShadow() } }
    }

    private func onScreen(_ frame: CGRect) -> CGRect { Self.screen(of: frame).map { PanelSnap.inside(frame, $0.visibleFrame) } ?? frame }
    private func stayOnScreen() { if panel != nil, isOpen { move(to: onScreen(target), animated: false) } }

    /// Takes the keyboard for a prompt without bringing cState to the front.
    final class Panel: NSPanel {
        var collapse: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func cancelOperation(_ sender: Any?) { collapse() }
        /// The arrow keys turn the pages of a list.
        override func keyDown(with event: NSEvent) {
            guard event.keyCode == 123 || event.keyCode == 124 else { return super.keyDown(with: event) }
            NotificationCenter.default.post(name: CSMacSwipe.arrow, object: self, userInfo: ["step": event.keyCode == 123 ? -1 : 1])
        }
    }
    /// The first click works, also while another app is in front.
    private final class FirstClickHost: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

extension CStateFloatingPanel: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) { CSPromptStore.shared.saveWriting(); fade() }
    func windowDidBecomeKey(_ notification: Notification) { fade() }
}

// MARK: Snapping

/// Where the panel rests. The edges and corners of the screen pull it in; the open middle does not.
enum PanelSnap {
    struct Edges: Equatable { var x: Int?, y: Int? }
    static let margin: CGFloat = 12
    /// How near an edge holds the panel during a drag, after letting go, and after a throw.
    static let hold: CGFloat = 10, near: CGFloat = 48, far: CGFloat = 160

    static func snap(_ frame: CGRect, in area: CGRect, reach: CGFloat) -> (CGRect, Edges) {
        var frame = frame, edges = Edges()
        let box = area.insetBy(dx: margin, dy: margin)
        func pull(_ low: CGFloat, _ high: CGFloat) -> Int? { min(abs(low), abs(high)) > reach ? nil : abs(low) <= abs(high) ? 0 : 1 }
        edges.x = pull(frame.minX - box.minX, frame.maxX - box.maxX)
        edges.y = pull(frame.minY - box.minY, frame.maxY - box.maxY)
        if let x = edges.x { frame.origin.x = x == 0 ? box.minX : box.maxX - frame.width }
        if let y = edges.y { frame.origin.y = y == 0 ? box.minY : box.maxY - frame.height }
        return (frame, edges)
    }

    static func rest(_ frame: CGRect, speed: CGVector, in area: CGRect, free: Bool) -> CGRect {
        guard !free else { return inside(frame, area) }
        let thrown = hypot(speed.dx, speed.dy) > 700
        // A throw lands where a scroll with this speed would stop.
        let landed = inside(thrown ? frame.offsetBy(dx: speed.dx * 0.1, dy: speed.dy * 0.1) : frame, area)
        return snap(landed, in: area, reach: thrown ? far : near).0
    }

    static func inside(_ frame: CGRect, _ area: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = min(max(frame.minX, area.minX), max(area.minX, area.maxX - frame.width))
        frame.origin.y = max(min(frame.minY, area.maxY - frame.height), area.minY)
        return frame
    }
}

