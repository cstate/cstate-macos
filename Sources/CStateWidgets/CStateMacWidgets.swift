import SwiftUI
import WidgetKit

// The Mac widget extension. The widget itself is shared with the iPhone app.
@main
struct CStateMacWidgets: WidgetBundle {
    var body: some Widget { CStateWorkspaceWidget() }
}
