import SwiftUI
import WidgetKit

// The Mac widget extension. The workspace widget is shared with the iPhone app; the device widgets and controls are the Mac's own.
@main
struct CStateMacWidgets: WidgetBundle {
    var body: some Widget {
        CStateWorkspaceWidget()
        CStateMacsWidget()
        CStateBatteriesWidget()
        CStateUsageWidget()
        if #available(macOS 26.0, *) {
            CStateKeepAwakeControl()
            CStateBlackoutControl()
        }
    }
}
