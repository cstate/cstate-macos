import AppKit
import SwiftUI
@MainActor
final class MonitorBotWindowController:NSWindowController {
    private let localModel:CStateLocalWorkspaceModel
    init(model:MonitorBotModel,operatorModel:OperatorViewModel,deviceProvider:@escaping()->CStateDeviceSnapshot?){
        let local=CStateLocalWorkspaceModel(operatorModel:operatorModel,deviceProvider:deviceProvider)
        localModel=local
        let root=CSMacRoot(bot:model,refreshLocal:local.refresh){navigation in CStateLocalWorkspaceView(navigation:navigation,model:local)}
            .environment(\.csWelcomeAgentStep,AnyView(WelcomeAgentsStep()))
        #if CSTATE_UI_PREVIEW && CSTATE_PREVIEW_INACTIVE
        // Exercise a genuinely non-key native window without changing macOS settings.
        let window=CStateInactivePreviewWindow(contentViewController:NSHostingController(rootView:root))
        #else
        let window=NSWindow(contentViewController:NSHostingController(rootView:root))
        #endif
        window.title="Overview";
        #if CSTATE_UI_PREVIEW
        window.setContentSize(NSSize(width:760,height:540))
        #else
        window.setContentSize(NSSize(width:960,height:660))
        #endif
        window.styleMask.insert([.resizable,.miniaturizable]);window.toolbarStyle = .unified;window.titlebarAppearsTransparent=true;window.styleMask.insert(.fullSizeContentView);window.minSize=NSSize(width:760,height:540);window.center();super.init(window:window)}
    required init?(coder:NSCoder){nil}
    func show(){showWindow(nil);NSApp.activate(ignoringOtherApps:true);window?.makeKeyAndOrderFront(nil)}
}


#if CSTATE_UI_PREVIEW && CSTATE_PREVIEW_INACTIVE
private final class CStateInactivePreviewWindow:NSWindow {
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
}
#endif
