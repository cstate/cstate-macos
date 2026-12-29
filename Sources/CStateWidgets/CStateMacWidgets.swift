import SwiftUI
import WidgetKit

// The Mac widget extension. The widgets are the same files as in the iPhone app; the controls are the Mac's own.
@main
struct CStateMacWidgets: WidgetBundle {
    var body: some Widget {
        CStateWorkspaceWidget()
        CStateMonitorsWidget()
        CStateOnCallWidget()
        CStateMacWidget()
        CStateDevicesWidget()
        CStateUsageWidget()
        if #available(macOS 26.0, *) {
            CStateKeepAwakeControl()
            CStateBlackoutControl()
        }
    }
}
