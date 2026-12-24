#if os(macOS)
import AppKit
import SwiftUI

// Keep recovery in the window toolbar, including when the split view is collapsed.
struct CStateExplicitSidebarToggle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 14, *) { content.toolbar(removing: .sidebarToggle) }
        else { content }
    }
}

/// The way back from a page that a pane shows in its own place, such as one iPhone in Devices.
/// The page says it with `csPageBack`. The window then puts the button and the name in the top bar.
struct CSPageBack: Equatable {
    let title: String, parent: String
    let action: () -> Void
    /// Opens this page again, for the way forward. Nil when there is no way forward to it.
    var reopen: (() -> Void)? = nil
    static func == (a: CSPageBack, b: CSPageBack) -> Bool { a.title == b.title && a.parent == b.parent }
    struct Key: PreferenceKey {
        static var defaultValue: CSPageBack? { nil }
        static func reduce(value: inout CSPageBack?, nextValue: () -> CSPageBack?) { value = nextValue() ?? value }
    }
}

extension View {
    /// Names this page and the page it goes back to. A nil title means that no page is open.
    func csPageBack(_ title: String?, to parent: String, action: @escaping () -> Void) -> some View {
        preference(key: CSPageBack.Key.self, value: title.map { CSPageBack(title: $0, parent: parent, action: action) })
    }
    /// How the page inside opens again after the person went back from it.
    func csPageReopens(_ reopen: @escaping () -> Void) -> some View {
        transformPreference(CSPageBack.Key.self) { $0?.reopen = reopen }
    }
}

/// A page that the navigation stack pushed.
struct CStateDetailNavigation: ViewModifier {
    let parent: String
    let back: () -> Void
    let forward: (() -> Void)?
    func body(content: Content) -> some View {
        content.navigationBarBackButtonHidden().modifier(CStateBackNavigation(parent: parent, back: back, forward: forward))
    }
}

/// A back button in the top bar, a two-finger swipe to the right for back and one to the left for forward.
struct CStateBackNavigation: ViewModifier {
    let parent: String
    let back: (() -> Void)?
    var forward: (() -> Void)? = nil
    var closesOnEscape = false
    func body(content: Content) -> some View {
        content
            .modifier(CStateBackSwipeSurface(back: back, forward: forward))
            .toolbar {
                if let back {
                    ToolbarItem(placement: .navigation) {
                        // Go > Back in the menu bar holds the Command-[ shortcut.
                        Button(action: back) { CSLabel(parent, icon: "caret-left") }
                            .csButton().keyboardShortcut(closesOnEscape ? .cancelAction : nil)
                            .help("Back to \(parent) (⌘[)").accessibilityLabel("Back to \(parent)")
                            // The toolbar starts 4 pt before the content margin. This puts the button on it.
                            .padding(.leading, CSMac.margin - 4)
                    }.cStateQuietToolbar()
                }
            }
    }
}

/// Moves the page with the fingers and shows an arrow. The arrow turns orange when letting go would go back or forward.
struct CStateBackSwipeSurface: ViewModifier {
    let back: (() -> Void)?
    var forward: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Above zero the page goes back, below zero it goes forward.
    @State private var progress: CGFloat = 0
    private var ready: Bool { CStateBackSwipePolicy.completes(amount: abs(progress), cancelled: false) }
    func body(content: Content) -> some View {
        content
            .offset(x: reduceMotion ? 0 : progress * 64)
            .overlay(alignment: .leading) { if progress > 0 { arrow("caret-left").padding(.leading, 14) } }
            .overlay(alignment: .trailing) { if progress < 0 { arrow("caret-right").padding(.trailing, 14) } }
            .background(CStateBackSwipe(progress: $progress, back: back.map(still), forward: forward.map(still)))
    }
    private func arrow(_ icon: String) -> some View {
        CSIcon(icon, .bold, size: 16)
            .foregroundStyle(ready ? Color.black : CSMac.icon)
            .frame(width: 36, height: 36)
            .background(ready ? CSColor.action : CSMac.fill, in: Circle())
            .scaleEffect(reduceMotion ? 1 : 0.7 + 0.3 * min(1, abs(progress) * 2))
            .opacity(min(1, abs(progress) * 4))
            .animation(reduceMotion ? nil : CSMac.ease(0.12), value: ready)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    /// The fingers have already moved the page.
    private func still(_ action: @escaping () -> Void) -> () -> Void {
        {
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) { action() }
        }
    }
}

/// A view that holds a page of its own, such as the panel beside a pane. A swipe over it does not move the page under it.
protocol CSSwipeBoundary: NSView {}

// Only a real, predominantly horizontal trackpad gesture starts navigation.
// Wheel scrolling, momentum and vertical gestures keep their normal path.
// `x` is the travel in the direction of the page: to the right for back, to the left for forward.
enum CStateBackSwipePolicy {
    static func starts(precise: Bool, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                       x: CGFloat, y: CGFloat) -> Bool {
        precise && momentum.isEmpty && (phase == .began || phase == .changed)
            && x > 0 && abs(x) > abs(y) * 1.5
    }
    /// 180 points of finger travel is a full swipe, in a window of any size.
    static func amount(_ travel: CGFloat) -> CGFloat { min(max(travel / 180, 0), 1) }
    static func completes(amount: CGFloat, cancelled: Bool) -> Bool { !cancelled && amount > 0.5 }
}

private struct CStateBackSwipe: NSViewRepresentable {
    @Binding var progress: CGFloat
    let back: (() -> Void)?, forward: (() -> Void)?
    func makeNSView(context: Context) -> BackSwipeView {
        let view = BackSwipeView(); updateNSView(view, context: context); return view
    }
    func updateNSView(_ view: BackSwipeView, context: Context) {
        view.onProgress = { amount, smooth in withAnimation(smooth ? CSMac.ease(0.2) : nil) { progress = amount } }; view.onBack = back; view.onForward = forward
    }
    static func dismantleNSView(_ view: BackSwipeView, coordinator: ()) { view.stop() }

    final class BackSwipeView: NSView {
        /// How far the swipe is, below zero for forward, and if the change moves smoothly.
        var onProgress: (CGFloat, Bool) -> Void = { _, _ in }
        var onBack: (() -> Void)?, onForward: (() -> Void)?
        private var monitor: Any?
        private var tracking = false, coasting = false, decided = true
        private var travel = CGSize.zero
        /// 1 for a swipe that goes back, -1 for one that goes forward.
        private var side: CGFloat = 1
        private func action(_ side: CGFloat) -> (() -> Void)? { side > 0 ? onBack : onForward }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
                guard let self else { return event }; return self.handle(event)
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
            tracking = false; coasting = false
        }
        private func handle(_ event: NSEvent) -> NSEvent? {
            if tracking, event.type == .scrollWheel { return follow(event) }
            // The fingers left, and the rest of the movement must not scroll the page that came back.
            if coasting, event.type == .scrollWheel { if !event.momentumPhase.isEmpty { return nil }; coasting = false }
            if event.type == .scrollWheel {
                if event.phase == .began { travel = .zero; decided = false }
                if decided || !event.momentumPhase.isEmpty { return event }
            }
            // The floating panel does not always take the keyboard.
            guard onBack != nil || onForward != nil, let window, event.window === window, window.isKeyWindow || window is NSPanel,
                  window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor,
                  bounds.contains(convert(event.locationInWindow, from: nil)),
                  isOnTop(at: event.locationInWindow, in: window),
                  !hasHorizontalContent(at: event.locationInWindow, in: window) else { decided = true; return event }
            if event.type == .swipe {
                guard event.deltaX != 0, let action = action(-event.deltaX) else { return event }
                action(); return nil
            }
            guard NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return event }
            travel.width += event.scrollingDeltaX; travel.height += event.scrollingDeltaY
            // The first points of a gesture decide what it is. A scroll that drifts to the side stays a scroll.
            guard max(abs(travel.width), abs(travel.height)) > 4 else { return event }
            decided = true
            side = travel.width < 0 ? -1 : 1
            guard action(side) != nil, CStateBackSwipePolicy.starts(precise: event.hasPreciseScrollingDeltas,
                    phase: event.phase, momentum: event.momentumPhase,
                    x: travel.width * side, y: travel.height) else { return event }
            tracking = true
            onProgress(CStateBackSwipePolicy.amount(travel.width * side) * side, false)
            return nil
        }
        /// Every event of a gesture that goes back or forward stays here, so the page does not scroll with it.
        private func follow(_ event: NSEvent) -> NSEvent? {
            if event.phase == .began { stopTracking(); return handle(event) }
            if !event.momentumPhase.isEmpty { return nil }
            travel.width += event.scrollingDeltaX
            let amount = CStateBackSwipePolicy.amount(travel.width * side)
            guard event.phase == .ended || event.phase == .cancelled else { onProgress(amount * side, false); return nil }
            let goes = CStateBackSwipePolicy.completes(amount: amount, cancelled: event.phase == .cancelled)
            tracking = false; coasting = true
            onProgress(0, !goes)
            if goes { action(side)?() }
            return nil
        }
        private func stopTracking() { if tracking { onProgress(0, false) }; tracking = false; coasting = false }
        /// False when a panel with its own page covers this place.
        private func isOnTop(at point: NSPoint, in window: NSWindow) -> Bool {
            guard let root = window.contentView else { return false }
            func boundary(_ start: NSView?) -> NSView? {
                var view = start
                while let now = view, !(now is CSSwipeBoundary) { view = now.superview }
                return view
            }
            return boundary(root.hitTest(root.convert(point, from: nil))) === boundary(self)
        }
        private func hasHorizontalContent(at point: NSPoint, in window: NSWindow) -> Bool {
            guard let root = window.contentView else { return false }
            var candidate = root.hitTest(root.convert(point, from: nil))
            while let view = candidate {
                if let text = view as? NSTextView, text.isEditable { return true }
                if let scroll = view as? NSScrollView,
                   scroll.hasHorizontalScroller || (scroll.documentView?.bounds.width ?? 0) > scroll.contentView.bounds.width + 1 { return true }
                candidate = view.superview
            }
            return false
        }
    }
}

#endif
