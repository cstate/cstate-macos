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

struct CStateSidebarButton: View {
    @Binding var visibility: NavigationSplitViewVisibility
    private var title: String { visibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar" }
    var body: some View {
        Button { visibility = visibility == .detailOnly ? .all : .detailOnly } label: {
            Image(systemName: "sidebar.left").csSystemFont(16).csWidth(20).csHeight(20)
        }
        .buttonStyle(CStateActionButtonStyle(iconOnly:true)).help(title).accessibilityLabel(title)
    }
}

struct CStateDetailNavigation: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swipeProgress: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden()
            .offset(x: reduceMotion ? 0 : swipeProgress * 60)
            .overlay(alignment: .leading) {
                if swipeProgress > 0 {
                    Image(systemName: "chevron.backward")
                        .csSystemFont(16, .semibold)
                        .padding(12).background(.regularMaterial, in: Circle())
                        .padding(.leading, 10).opacity(min(1, swipeProgress * 3))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .background(CStateBackSwipe(progress: $swipeProgress) {
                // AppKit has already settled the interactive gesture.
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { dismiss() }
            })
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    // Go > Back in the menu bar holds the Command-[ shortcut.
                    Button { dismiss() } label: { CSLabel("Back", icon: "caret-left") }
                        .csButton().help("Back (⌘[)").accessibilityLabel("Back")
                        // The toolbar starts 4 pt before the content margin. This puts the button on it.
                        .padding(.leading, CSMac.margin - 4)
                }.cStateQuietToolbar()
            }
    }
}

// Only a real, predominantly horizontal trackpad gesture starts navigation.
// Wheel scrolling, momentum and vertical/forward gestures keep their normal path.
enum CStateBackSwipePolicy {
    static func starts(precise: Bool, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                       x: CGFloat, y: CGFloat) -> Bool {
        precise && momentum.isEmpty && (phase == .began || phase == .changed)
            && x > 0 && abs(x) > abs(y) * 1.5
    }
    static func completes(amount: CGFloat, cancelled: Bool) -> Bool { !cancelled && amount > 0.5 }
}

private struct CStateBackSwipe: NSViewRepresentable {
    @Binding var progress: CGFloat
    let back: () -> Void
    func makeNSView(context: Context) -> BackSwipeView {
        let view = BackSwipeView(); updateNSView(view, context: context); return view
    }
    func updateNSView(_ view: BackSwipeView, context: Context) {
        view.onProgress = { progress = $0 }; view.onBack = back
    }
    static func dismantleNSView(_ view: BackSwipeView, coordinator: ()) { view.stop() }

    final class BackSwipeView: NSView {
        var onProgress: (CGFloat) -> Void = { _ in }
        var onBack: () -> Void = {}
        private var monitor: Any?
        private var tracking = false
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
            tracking = false
        }
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, window.isKeyWindow,
                  window.attachedSheet == nil, !tracking,
                  bounds.contains(convert(event.locationInWindow, from: nil)),
                  !hasHorizontalContent(at: event.locationInWindow, in: window) else { return event }
            if event.type == .swipe {
                guard event.deltaX < 0 else { return event }
                onBack(); return nil
            }
            guard NSEvent.isSwipeTrackingFromScrollEventsEnabled,
                  CStateBackSwipePolicy.starts(precise: event.hasPreciseScrollingDeltas,
                    phase: event.phase, momentum: event.momentumPhase,
                    x: event.scrollingDeltaX, y: event.scrollingDeltaY) else { return event }
            tracking = true
            var cancelled = false
            event.trackSwipeEvent(options: [.lockDirection], dampenAmountThresholdMin: 0, max: 1) { [weak self] amount, phase, complete, stop in
                guard let self, self.window != nil, self.tracking else { stop.pointee = true; return }
                if phase == .cancelled { cancelled = true }
                self.onProgress(max(0, min(1, amount)))
                if complete {
                    self.tracking = false
                    self.onProgress(0)
                    if CStateBackSwipePolicy.completes(amount: amount, cancelled: cancelled) { self.onBack() }
                }
            }
            return nil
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
