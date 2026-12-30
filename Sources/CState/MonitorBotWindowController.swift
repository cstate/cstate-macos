import AppKit
import SwiftUI
@MainActor
final class MonitorBotWindowController:NSWindowController {
    private let localModel:CStateLocalWorkspaceModel
    private var closing:NSObjectProtocol?
    private var resting:Task<Void,Never>?
    /// A closed window keeps all of its views, the 3D Mac and its pictures. Ten minutes after it closed, `rest` lets go of it.
    /// A window with an open form stays, because the person can come back to it.
    func whenUnused(_ rest:@escaping (NSRect)->Void) {
        guard let window,closing==nil else{return}
        closing=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main){[weak self] _ in
            MainActor.assumeIsolated{
                self?.resting?.cancel()
                self?.resting=Task{[weak self] in
                    while true {
                        do{try await Task.sleep(for:.seconds(Self.restAfter),tolerance:.seconds(Self.restAfter/10))}catch{return}
                        guard let self,let window=self.window,!window.isVisible,!window.isMiniaturized else{return}
                        if CSMacNavigation.main.dialog==nil,!CSMacSide.shared.holdsForm,window.attachedSheet==nil {rest(window.frame);return}
                    }
                }
            }
        }
    }
    private static let restAfter:Double={
        #if DEBUG
        if let text=ProcessInfo.processInfo.environment["CS_REST"],let seconds=Double(text){return seconds}
        #endif
        return 600
    }()
    deinit {resting?.cancel();if let closing{NotificationCenter.default.removeObserver(closing)}}
    init(model:MonitorBotModel,local:CStateLocalWorkspaceModel,settings:CSMacAppSettings=CSMacAppSettings()){
        localModel=local
        let root=CSMacRoot(bot:model,refreshLocal:local.refresh){navigation in CStateLocalWorkspaceView(navigation:navigation,model:local)}
            .environment(\.csWelcomeAgentStep,AnyView(WelcomeAgentsStep())).environment(\.csMacAppSettings,settings)
        #if CSTATE_UI_PREVIEW && CSTATE_PREVIEW_INACTIVE
        // Exercise a genuinely non-key native window without changing macOS settings.
        let window=CStateInactivePreviewWindow(contentViewController:NSHostingController(rootView:root))
        #else
        let window=NSWindow(contentViewController:NSHostingController(rootView:root))
        #endif
        window.title="Overview";
        #if CSTATE_UI_PREVIEW
        window.setContentSize(NSSize(width:760,height:540))
        // Such as --cs-size 1440x1000.
        let arguments=ProcessInfo.processInfo.arguments
        if let i=arguments.firstIndex(of:"--cs-size"),arguments.count>i+1 {let parts=arguments[i+1].split(separator:"x").compactMap{Double($0)};if parts.count==2 {window.setContentSize(NSSize(width:parts[0],height:parts[1]))}}
        #else
        window.setContentSize(NSSize(width:1180,height:740))
        #endif
        window.styleMask.insert([.resizable,.miniaturizable]);window.toolbarStyle = .unified;window.titlebarAppearsTransparent=true;window.styleMask.insert(.fullSizeContentView);window.minSize=NSSize(width:760,height:540)
        // The first window fits on a small display.
        if let room=(window.screen ?? NSScreen.main)?.visibleFrame.size {let size=window.frame.size,fitted=NSSize(width:min(size.width,room.width),height:min(size.height,room.height));if fitted != size {window.setFrame(NSRect(origin:window.frame.origin,size:fitted),display:false)}}
        window.center();super.init(window:window)}
    required init?(coder:NSCoder){nil}
    func show(){resting?.cancel();showWindow(nil);NSApp.activate(ignoringOtherApps:true);window?.makeKeyAndOrderFront(nil)}
}


#if CSTATE_UI_PREVIEW && CSTATE_PREVIEW_INACTIVE
private final class CStateInactivePreviewWindow:NSWindow {
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
}
#endif
