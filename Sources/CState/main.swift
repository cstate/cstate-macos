import AppKit
import Combine
import ServiceManagement
#if APP_STORE
import StoreKit
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let attentionItem=NSMenuItem(title:"Checking status…",action:nil,keyEquivalent:"")
    private let attentionMenu=NSMenu(title:"Needs attention")
    private let macMenu=NSMenu(title:"This Mac")
    private let networkMenu=NSMenu(title:"Monitoring")
    private let personalMenu=NSMenu(title:"My status")
    private let aiMenu=NSMenu(title:"AI")
    private let promptsMenu=NSMenu(title:"Prompts")
    private var promptFlash:DispatchWorkItem?
    /// The items of a closed menu stay as they are. They get their text and images just before the menu opens, and while it is open.
    private var menuIsOpen=false
    /// What the menu bar shows now. macOS draws the menu bar again for each change of the button, also when the change is none.
    private struct StatusButtonLook:Equatable {
        let isVisible:Bool,appearance:StatusBarAppearance,indicator:StatusBarIndicator,symbol:String,title:String,toolTip:String
    }
    private var statusButtonLook:StatusButtonLook?
    private var lidPowerReading:EnergyReading?
    private lazy var machineFingerprint=CompanionMachineFingerprint.current()
    private var operatorSnapshotCache:(key:String,snapshot:CompanionOperatorSnapshot)?
    private var menuUpdateQueued=false,statusMenuNeedsUpdate=false,promptsMenuNeedsUpdate=false
    private let networkItem=NSMenuItem(title:"Monitoring",action:nil,keyEquivalent:"")
    private let personalItem=NSMenuItem(title:"My status",action:nil,keyEquivalent:"")
    private let postIncidentItem=NSMenuItem(title:"Post an incident…",action:#selector(composeFromMenu),keyEquivalent:"")
    #if DEBUG
    private let monitoringModel=CSSecurityPreview.isOn ? CSSecurityPreview.bot : MonitorBotModel()
    #else
    private let monitoringModel=MonitorBotModel()
    #endif
    private var monitoringObservation:AnyCancellable?
    private var securityObservation:AnyCancellable?
    private var lastMenuRefreshAttempt:Date?
    private let stateItem = NSMenuItem(title: "Sleep follows macOS settings", action: nil, keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Keep Awake", action: #selector(toggleKeepAwake), keyEquivalent: "")
    private let durationMenu = NSMenu(title: "Manual Duration")
    private let awakeModeMenu = NSMenu(title: "Awake Mode")
    private let awakeModeItem = NSMenuItem(title: "Awake Mode", action: nil, keyEquivalent: "")
#if !APP_STORE
    private let coolingMenu = NSMenu(title: "Cooling")
    private let coolingItem = NSMenuItem(
        title: "Cooling: System Control",
        action: nil,
        keyEquivalent: ""
    )
    private let coolingStatusItem = NSMenuItem(
        title: "System Control",
        action: nil,
        keyEquivalent: ""
    )
    private let coolingHelperItem = NSMenuItem(
        title: "Install Cooling Helper…",
        action: #selector(manageCoolingHelper),
        keyEquivalent: ""
    )
    private let coolingDetailsItem = NSMenuItem(
        title: "Cooling Details…",
        action: #selector(showCoolingInThisMac),
        keyEquivalent: ""
    )
    private let coolingAgentsOnlyItem = NSMenuItem(
        title: "Only Control Cooling While Agents Run",
        action: #selector(toggleCoolingAgentsOnly),
        keyEquivalent: ""
    )
#endif
    private let automaticAgentAwakeItem = NSMenuItem(
        title: "Keep Awake for Agents",
        action: #selector(toggleAutomaticAgentAwake),
        keyEquivalent: ""
    )
    private let agentsHeaderItem = NSMenuItem(title: "Checking agents…", action: nil, keyEquivalent: "")
    private let agentsSeparator = NSMenuItem.separator()
    private let sleepDisplayItem = NSMenuItem(
        title: "Blackout Display",
        action: #selector(sleepDisplayNow),
        keyEquivalent: ""
    )
    private let sleepUntilAgentsFinishItem = NSMenuItem(
        title: "Blackout Until Agents Finish",
        action: nil,
        keyEquivalent: ""
    )
    private let sleepMacWhenAgentsFinishItem = NSMenuItem(
        title: "Sleep Mac When Agents Finish",
        action: #selector(toggleSleepMacWhenAgentsFinish),
        keyEquivalent: ""
    )
#if !APP_STORE
    private let shutdownMacWhenAgentsFinishItem = NSMenuItem(
        title: "Shut Down Mac When Agents Finish",
        action: #selector(toggleShutdownMacWhenAgentsFinish),
        keyEquivalent: ""
    )
#endif
    private let powerItem = NSMenuItem(
        title: "Power…",
        action: #selector(showPower),
        keyEquivalent: ""
    )
    private let networkPageItem = NSMenuItem(
        title: "Network…",
        action: #selector(showNetwork),
        keyEquivalent: ""
    )
    private let settingsMenu = NSMenu(title: "Settings")
    private let supportMenu = NSMenu(title: AppLinks.menuTitle)
#if APP_STORE
    private var isUSStorefront = false
    private var storefrontObservationTask: Task<Void, Never>?
#endif
    private let keepDisplayAwakeItem = NSMenuItem(
        title: "Manual Sessions Keep Display Awake",
        action: #selector(toggleKeepDisplayAwake),
        keyEquivalent: ""
    )
    private let activateOnLaunchItem = NSMenuItem(
        title: "Activate on Launch",
        action: #selector(toggleActivateOnLaunch),
        keyEquivalent: ""
    )
    private let defaultDurationMenu = NSMenu(title: "Default Duration")
    private let launchAtLoginItem = NSMenuItem(
        title: "Launch at Login",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )
    private let saveHistoryItem = NSMenuItem(
        title: "Save Energy & Agent History",
        action: #selector(toggleHistorySaving),
        keyEquivalent: ""
    )
    private let deleteHistoryItem = NSMenuItem(
        title: "Delete History…",
        action: #selector(deleteHistory),
        keyEquivalent: ""
    )
    private let sendFileItem = NSMenuItem(
        title: "Send File to iPhone…",
        action: #selector(sendFileToPhone),
        keyEquivalent: ""
    )
    private let companionStatusItem = NSMenuItem(
        title: "iCloud Companion: Checking…",
        action: nil,
        keyEquivalent: ""
    )
    private lazy var networkAvailability = NetworkAvailabilityMonitor { [weak self] in
        self?.updateStatusMenu()
        if self?.companionBridgeEnabled == true {self?.companionBridge.publishStatusChange()}
    }
    private let codexFolderItem = NSMenuItem(
        title: "Connect Codex…",
        action: #selector(connectCodex),
        keyEquivalent: ""
    )
    private let codexFolderSeparatorItem = NSMenuItem.separator()
    private let codexDirectoryAccess = CodexDirectoryAccess()
    private lazy var agentTracker: AgentTracker = {
        let tracker = CodexSessionTracker(activeFileWindow: TimeInterval(codexActiveWindowSeconds))
#if APP_STORE
        let access = codexDirectoryAccess
        return AgentTracker(
            codexSessionTracker: tracker,
            codexSessionsDirectory: { access.sessionsDirectory }
        )
#else
        return AgentTracker(codexSessionTracker: tracker)
#endif
    }()
    private lazy var operatorCoordinator: OperatorCoordinator = {
#if APP_STORE
        let access = codexDirectoryAccess
        return OperatorCoordinator(
            codexSessionsDirectory: { access.sessionsDirectory },
            codexRootDirectory: { access.rootDirectory },
            skillSources: {
                guard let sessions = access.sessionsDirectory else { return [] }
                return [
                    .init(
                        url: sessions.deletingLastPathComponent()
                            .appendingPathComponent("skills", isDirectory: true),
                        label: "Codex"
                    )
                ]
            }
        )
#else
        return OperatorCoordinator()
#endif
    }()
    private let powerAssertions = PowerAssertionController()
    private let lidClosedSleep = LidClosedSleepController()
#if !APP_STORE
    private let powerHelperSetupItem = NSMenuItem(title: "Set Up Lid-Closed Mode…", action: nil, keyEquivalent: "")
#endif
    private let displayPower = DisplayPowerController()
    private let audioRestart = AudioRestartController()
    private var audioRestartRunning = false
    private let sshPostQuantum = SSHPostQuantumHotfix()
    private var sshPostQuantumRunning = false
    private let insightsRecorder = InsightsRecorder()
    private lazy var insightsModel = InsightsViewModel(recorder: insightsRecorder)
    private var monitorBotWindowController:MonitorBotWindowController?
    /// Where the main window was before it left the memory.
    private var monitorBotWindowFrame:NSRect?
    private let floatingPanelItem=NSMenuItem(title:"Floating Panel",action:nil,keyEquivalent:"")
    private var floatingPanelObservation:AnyCancellable?
    private var sharedOperatorViewModel:OperatorViewModel?
    private var companionBridgeEnabled = true
    private let remoteContextInbox = RemoteContextInbox()
    private lazy var companionBridge = CompanionMacBridge(
        statusProvider: { [weak self] in
            self?.companionStatus() ?? CompanionMacStatus.unavailable
        },
        historyProvider: { [weak self] in
            self?.companionHistory() ?? .empty(deviceID: "unavailable")
        },
        commandHandler: { [weak self] command in
            await self?.handleRemoteCommand(command)
                ?? CompanionRemoteResult(
                    commandID: command.id,
                    accepted: false,
                    executed: false,
                    completedAt: Date(),
                    message: "cState is no longer running."
                )
        },
        contextTransferHandler: { [weak self] transfer, assetURL in
            self?.remoteContextInbox.receive(transfer, assetURL: assetURL)
                ?? CompanionContextTransferResult(
                    transferID: transfer.id,
                    accepted: false,
                    deliveredAt: Date(),
                    message: "cState could not open the Inbox of this Mac."
                )
        }
    )
#if !APP_STORE
    private let fanHelperClient = FanHelperClient()
    private lazy var coolingCoordinator = CoolingCoordinator(
        client: fanHelperClient
    )
    private var coolingProfileItems: [NSMenuItem] = []
    private let coolingAgentsOnlyKey = "coolingAgentsOnly"
    private var coolingThermalAbortSuppressesAwake = false
    private var coolingProfileRequestPending = false
#endif
    private let agentScanQueue = DispatchQueue(
        label: "com.uncascade.cstate.macos.agent-scan",
        qos: .utility
    )
    /// The chats and sessions have a queue of their own, so the board does not wait for the agent scan.
    private let operatorQueue = DispatchQueue(label: "com.uncascade.cstate.macos.operator", qos: .utility)
    private let launchAtLoginConfiguredKey = "launchAtLoginConfigured"
    private let keepDisplayAwakeKey = "keepDisplayAwake"
    private let activateOnLaunchKey = "activateOnLaunch"
    private let defaultDurationSecondsKey = "defaultDurationSeconds"
    private let automaticAgentAwakeKey = "automaticAgentAwake"
    private let showsDockIconKey = "showsDockIcon"
    private let awakeModeKey = "awakeMode"
    private let triggerRunner = AgentTriggerRunner()
    private var manualAwakeSession: AwakeSession?
    private var detectedAgents: [DetectedAgent] = []
    private var agentItems: [NSMenuItem] = []
    private var awakeModeItems: [NSMenuItem] = []
    private var awakeReasonItems: [NSMenuItem] = []
    /// The last scan found the Monitor server, a worker or the runner on this Mac.
    private var monitorRuns = false
#if !APP_STORE
    private let monitorWatch = MonitorProcessWatch()
#endif
    private var wakeDisplayWhenAgentsFinish = false
    private var queuedAgentFinishAction: CompanionRemoteAction?
    private var queuedAgentFinishTimer: Timer?
    private var queuedAgentFinishObservedIdle = false
    private var displaySleepOverride = false
    private var agentIdleGraceDeadline: Date?
    private var agentIdleGraceTimer: Timer?
    private var agentScanInFlight = false
    private var operatorRefreshInFlight = false
    private var lastOperatorRefreshAt: Date?
    private var lastOperatorRefreshResult: OperatorRefreshResult?
    /// The Codex chats of the first refresh, until the whole refresh is done.
    private var earlyBoardThreads: [CodexThreadMirror] = []
    private var lastAgentScanAt: Date?
    private var lastCodexSessionCount: Int?
    private var refreshTimer: Timer?
    private var expiryTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        CSMacMenus.follow()
#if DEBUG
        let shouldShowPower = ProcessInfo.processInfo.arguments.contains("--show-power")
        #if CSTATE_UI_PREVIEW
        let shouldShowWindow = true
        #else
        let shouldShowWindow = ProcessInfo.processInfo.arguments.contains("--show-window")
        #endif
        // Preview windows should be self-contained: their unsigned debug build
        // cannot initialise the production iCloud container.
        if shouldShowPower || shouldShowWindow {
            companionBridgeEnabled = false
        }
#endif
        recheckServices()
        NotificationCenter.default.addObserver(forName:AppServiceStatus.changed,object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.reconcileAndUpdatePresentation()}}
        registerDefaults()
        #if CSTATE_UI_PREVIEW
        UserDefaults.standard.set(false,forKey:automaticAgentAwakeKey)
        UserDefaults.standard.set(false,forKey:activateOnLaunchKey)
        UserDefaults.standard.set(false,forKey:InsightsRecorder.historyEnabledKey)
        companionStatusItem.title="iCloud Companion: Unavailable in local preview"
        #endif
        ApplicationMenu.install(
            target: self, settings: #selector(showPreferences),
            sendFile: #selector(sendFileToPhone), floatingPanel: #selector(toggleFloatingPanel), monitorBot:#selector(showMonitorBot),
            newIncident:#selector(newIncidentFromMenu),newMonitor:#selector(addMonitorFromMenu)
        )
        CSMacCommands.shared.show = { [weak self] in self?.showMonitorBot() }
        CSMacCommands.shared.refreshApp = { [weak self] in self?.refresh(nil) }
        CSLocations.shared.follow(monitoringModel)
        #if APP_STORE
        CSSolo.shared.start()
        #endif
        // A change to the prompts, from the window or from the account server, rebuilds the menu bar list.
        NotificationCenter.default.addObserver(forName:CSPromptStore.changed,object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.setNeedsMenuUpdate(prompts:true)}}
        // Siri and Shortcuts ask for a place; the window must be open to show it.
        NotificationCenter.default.addObserver(forName:Notification.Name("csIntentRouteChanged"),object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.showMonitorBot()}}
        #if CSTATE_UI_PREVIEW
        let menuPreviewItem=NSMenuItem(title:"Open cState Menu",action:#selector(openStatusMenuPreview),keyEquivalent:"")
        menuPreviewItem.target=self
        NSApp.windowsMenu?.addItem(menuPreviewItem)
        #endif
#if APP_STORE
        codexDirectoryAccess.restoreAccess()
#endif
        configureMenu()
        floatingPanelObservation=CStateFloatingPanel.shared.$isOpen.sink{[weak self] open in self?.floatingPanelItem.state=open ? .on:.off}
        CSMacStats.shared.provider={[weak self] in self?.localDeviceSnapshot}
        MacPowerModel.shared.openPage={[weak self] in self?.showPower()}
        StorageModel.shared.openPage={[weak self] in self?.showStorage()}
        NetworkModel.shared.openPage={[weak self] in self?.showNetwork()}
        NetworkModel.shared.appStarted()
        startUsage()
        CStateFloatingPanel.shared.start(menu:menu,model:{[unowned self] in self.localWorkspaceModel}){[weak self] pane in
            self?.showMonitorBot()
            DispatchQueue.main.async{NotificationCenter.default.post(name:CSMacCommands.go,object:pane.rawValue)}
        }
        monitoringObservation=monitoringModel.objectWillChange.sink { [weak self] _ in self?.setNeedsMenuUpdate() }
        // Security: the count of open critical and high findings joins the attention items. The pane and the menu share one overview.
        CSDesk.shared.resume()
        CSMacSecurityBrief.shared.follow(monitoringModel)
        securityObservation=CSMacSecurityBrief.shared.objectWillChange.sink { [weak self] _ in self?.setNeedsMenuUpdate() }
#if APP_STORE
        observeStorefrontForSupportLinks()
#endif
        insightsRecorder.start()
        networkAvailability.start()
        DisplayPowerController.restoreLeftFromLastRun()
        observeDisplayWake()
#if DEBUG
        if !shouldShowPower && !shouldShowWindow {
            companionBridge.onDiagnosticsChange = { [weak self] diagnostics in
                self?.updateCompanionDiagnostics(diagnostics)
            }
        }
#else
        companionBridge.onDiagnosticsChange = { [weak self] diagnostics in
            self?.updateCompanionDiagnostics(diagnostics)
        }
#endif
#if !APP_STORE
        lidClosedSleep.onRestorationFailure = { [weak self] _ in
            self?.updatePresentation()
        }
        lidClosedSleep.onStateChanged = { [weak self] in
            self?.updatePresentation()
        }
        lidClosedSleep.onRestorationFinished = { [weak self] in
            self?.updatePresentation()
        }
#endif
#if !APP_STORE
        #if !CSTATE_UI_PREVIEW
        enableLaunchAtLoginByDefault()
        configureCoolingCoordinator()
        CStatePowerDown.shared.changed = { [weak self] in
            guard let self, self.companionBridgeEnabled else { return }
            self.companionBridge.relayStatusChanged()
            self.companionBridge.publishStatusChange()
        }
        coolingCoordinator.start()
        synchronizeCoolingOwnership()
        #endif
#endif

        if UserDefaults.standard.bool(forKey: activateOnLaunchKey) {
            startKeepingAwake(durationSeconds: defaultDurationSeconds)
        }

        // A new install opens the window, which asks what the person wants cState for.
        if CSWelcomeState.shouldShow(hasStatusPage: !monitoringModel.connections.isEmpty) {
            DispatchQueue.main.async { [weak self] in self?.showMonitorBot() }
        }
        NotificationCenter.default.addObserver(forName: CSWelcomeState.replay, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showMonitorBot() }
        }

        refreshState()
        startRefreshTimer()
#if DEBUG
        companionBridgeEnabled = !shouldShowPower && !shouldShowWindow
        if !shouldShowPower {
            if !shouldShowWindow {
                companionBridge.start()
            }
        }
        if shouldShowPower {
            DispatchQueue.main.async { [weak self] in
                self?.showPower()
            }
        }
        if shouldShowWindow {
            DispatchQueue.main.async { [weak self] in
                self?.showMonitorBot()
            }
        }
        // What Command-comma does, also when the window is not open yet.
        if ProcessInfo.processInfo.arguments.contains("--cs-settings") { DispatchQueue.main.async { [weak self] in self?.showPreferences() } }
#else
        companionBridge.start()
        if CommandLine.arguments.contains("--show-window") {DispatchQueue.main.async { [weak self] in self?.showMonitorBot() }}
#endif
        CStatePhoneWatch.shared.start(iCloud: companionBridgeEnabled)
        // The Control Center controls of the widget extension ask the app through the app group.
        CStateMacWidgetFeed.start(keepAwake: { [weak self] on in
            guard let self else { return }
            if on { _ = self.startKeepingAwake(durationSeconds: nil) } else { self.stopKeepingAwake() }
            if self.companionBridgeEnabled { self.companionBridge.publishStatusChange() }
        }, blackout: { [weak self] in try? self?.sleepDisplayForRemote() })
        CStateChargerWatch.shared.start()
        CStateDiskWatch.shared.start()
        CSMacPageAlerts.shared.start()
        // The store writes the state for the widgets, so it runs also when no window was opened yet.
        _ = CSStore.main(bot: monitoringModel)
        // Pages, asks and Security news from cState Cloud. Without the push right in the build, macOS answers with an error and nothing changes.
        NSApp.registerForRemoteNotifications()
        if CommandLine.arguments.contains("--monitoring") || CommandLine.arguments.contains("--monitorbot") {DispatchQueue.main.async { [weak self] in self?.showMonitorBot() }}
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        CSCloud.shared.setPushToken(deviceToken)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("cState push registration failed: %@", error.localizedDescription)
    }

    /// The alert itself is already on screen. This keeps the local alerts from showing the same page or ask again.
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        CSPageAlerts.markSeen(userInfo)
        if let kind = userInfo["kind"] as? String, kind == "alert" || kind == "alert.closed" || CSCloudAskNotices.isAsk(userInfo), let store = CSStore.shared {
            Task { await CSAlertStore.shared.refresh(store) }
        }
    }

    /// A click on a widget. It only opens a page.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.scheme == "cstate-companion" }) else { return }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "deviceID" || $0.name == "id" }?.value
        let devices = CSDevicesModel.shared
        switch url.host {
        case "open":
            guard let pane = CSMacPane(rawValue: url.lastPathComponent) else { return showMonitorBot() }
            if pane == .devices { devices.opened = nil; devices.openedMac = nil }
            openPane(pane)
        case "monitor":
            openPane(.monitors)
            // After the message that `openPane` sends, because that one opens the list.
            if let id { DispatchQueue.main.async { CSMacNavigation.main.paths[.monitors] = [.monitor(id)] } }
        case "phone": devices.openedMac = nil; devices.opened = id; openPane(.devices)
#if !APP_STORE
        // A phone asks its Mac to show what remote control still needs.
        case "settings" where url.lastPathComponent == "remote": CSMacAppSettings.pick("remote"); openPane(.settings)
#endif
        case "live-activity" where id == CompanionMachineFingerprint.deviceID(): openPane(.thisMac)
        case "live-activity": devices.opened = nil; devices.openedMac = id; openPane(.devices)
        default: showMonitorBot()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMonitorBot() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
#if !APP_STORE
        // An error window here would stop the shutdown that the person asked for from another device.
        if CStatePowerDown.shared.isLeaving {
            try? lidClosedSleep.stop()
            coolingCoordinator.stop()
            return .terminateNow
        }
#endif
        do {
            try lidClosedSleep.stop()
#if !APP_STORE
            coolingCoordinator.stop()
#endif
            return .terminateNow
        } catch {
            presentAssertionError(error)
            return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        CSDesk.shared.endChildren()
        expiryTimer?.invalidate()
        agentIdleGraceTimer?.invalidate()
        queuedAgentFinishTimer?.invalidate()
        refreshTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        displayPower.restoreDisplays()
        powerAssertions.stop()
        insightsRecorder.stop()
        NetworkModel.shared.appStops()
        networkAvailability.stop()
        if companionBridgeEnabled {
            companionBridge.stop()
        }
        try? lidClosedSleep.stop()
#if !APP_STORE
        coolingCoordinator.stop()
#endif
    }

    private func registerDefaults() {
        var registeredDefaults: [String: Any] = [
            keepDisplayAwakeKey: true,
            activateOnLaunchKey: false,
            defaultDurationSecondsKey: 0,
            automaticAgentAwakeKey: true,
            showsDockIconKey: false,
            CStatePreferenceKey.showsMenuBarIcon: true,
            awakeModeKey: KeepAwakeMode.preventSleep.rawValue,
            CStatePreferenceKey.lidClosedMinimumBatteryPercent: LidClosedSafetyPolicy.defaultMinimumBatteryPercent,
            CStatePreferenceKey.lidClosedRequiresExternalPower: true,
            CStatePreferenceKey.agentTriggerEnabled: false,
            CStatePreferenceKey.agentStartedTriggerCommand: "",
            CStatePreferenceKey.agentFinishedTriggerCommand: "",
            CStatePreferenceKey.codexActiveWindowSeconds: 3 * 60,
            CStatePreferenceKey.statusBarIconStyle: StatusBarIconStyle.adaptive.rawValue,
            CStatePreferenceKey.statusBarIconScale: StatusBarIconScale.standard.rawValue,
            CStatePreferenceKey.showsColoredStatusDots: true,
            CStatePreferenceKey.statusBarDotEmphasis: StatusBarDotEmphasis.standard.rawValue,
            CStatePreferenceKey.remoteWorkSharingEnabled: false,
            CStatePreferenceKey.remoteWorkTitlesEnabled: false,
            CStatePreferenceKey.remoteWorkProjectNamesEnabled: false
        ]
#if !APP_STORE
        registeredDefaults[coolingAgentsOnlyKey] = false
#endif
        UserDefaults.standard.register(defaults: registeredDefaults)
    }

    private func observeDisplayWake() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(displayDidWake(_:)),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
        // A dark screen ends when the display really sleeps, the Mac sleeps or the session
        // is locked or switched, so the screen is normal when it comes back.
        for name in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(darkScreenShouldEnd(_:)),
                name: name,
                object: nil
            )
        }
        displayPower.onUserReturn = { [weak self] in
            guard let self, self.displaySleepOverride else { return }
            self.displaySleepOverride = false
            self.reconcileAndUpdatePresentation()
        }
    }

    @objc private func darkScreenShouldEnd(_ notification: Notification) {
        displayPower.restoreDisplays()
    }

    @objc private func displayDidWake(_ notification: Notification) {
        guard displaySleepOverride else { return }
        displaySleepOverride = false
        reconcileAndUpdatePresentation()
    }

    private func configureMenu() {
        menu.delegate = self
#if APP_STORE
        automaticAgentAwakeItem.title = "Keep Awake for Codex"
        agentsHeaderItem.target = self
        agentsHeaderItem.action = #selector(connectCodex)
        agentsHeaderItem.isEnabled = true
        sleepUntilAgentsFinishItem.title = "Wake Display When Codex Finishes"
        sleepUntilAgentsFinishItem.action = #selector(toggleWakeWhenAgentsFinish)
#else
        agentsHeaderItem.isEnabled = false
        sleepUntilAgentsFinishItem.action = #selector(sleepUntilAgentsFinish)
#endif
        stateItem.isEnabled = false
        toggleItem.target = self
        automaticAgentAwakeItem.target = self
        sleepDisplayItem.target = self
        sleepUntilAgentsFinishItem.target = self
        sleepMacWhenAgentsFinishItem.target = self
#if !APP_STORE
        shutdownMacWhenAgentsFinishItem.target = self
#endif
        powerItem.target = self
        powerItem.image = NSImage(systemSymbolName: "bolt", accessibilityDescription: "Power")
        networkPageItem.target = self
        networkPageItem.image = NSImage(systemSymbolName: "network", accessibilityDescription: "Network")

        automaticAgentAwakeItem.image = NSImage(
            systemSymbolName: "terminal.fill",
            accessibilityDescription: "Agent awake controls"
        )
        sleepDisplayItem.image = NSImage(
            systemSymbolName: "display",
            accessibilityDescription: "Blackout display"
        )
        sleepUntilAgentsFinishItem.image = NSImage(
            systemSymbolName: "moon.zzz",
            accessibilityDescription: "Blackout until agents finish"
        )
        sleepMacWhenAgentsFinishItem.image = NSImage(
            systemSymbolName: "moon.badge.clock",
            accessibilityDescription: "Sleep this Mac when agents finish"
        )
#if !APP_STORE
        shutdownMacWhenAgentsFinishItem.image = NSImage(
            systemSymbolName: "power.circle",
            accessibilityDescription: "Shut down this Mac when agents finish"
        )
#endif
        toggleItem.image = NSImage(
            systemSymbolName: "cup.and.saucer.fill",
            accessibilityDescription: "Manual awake controls"
        )

        let durationItem = NSMenuItem(title: "Manual Duration", action: nil, keyEquivalent: "")
        durationItem.submenu = durationMenu
        durationItem.image = NSImage(
            systemSymbolName: "timer",
            accessibilityDescription: "Manual awake duration"
        )
        configureDurationMenu()

        awakeModeItem.submenu = awakeModeMenu
        awakeModeItem.image = NSImage(
            systemSymbolName: "laptopcomputer",
            accessibilityDescription: "Choose how cState prevents sleep"
        )
        configureAwakeModeMenu()

#if !APP_STORE
        coolingItem.submenu = coolingMenu
        coolingItem.image = NSImage(
            systemSymbolName: "fan",
            accessibilityDescription: "Cooling controls"
        )
        configureCoolingMenu()
#endif

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showPreferences), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = .command
        settingsItem.image = NSImage(
            systemSymbolName: "gearshape",
            accessibilityDescription: "cState settings"
        )
        sendFileItem.target = self
        sendFileItem.image = NSImage(
            systemSymbolName: "paperplane",
            accessibilityDescription: "Send a file to your iPhone"
        )
        configureSettingsMenu()

        let refreshItem = NSMenuItem(
            title: "Refresh Status",
            action: #selector(refresh(_:)),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        refreshItem.image = NSImage(
            systemSymbolName: "arrow.clockwise",
            accessibilityDescription: "Refresh cState status"
        )

        let supportItem = NSMenuItem(
            title: AppLinks.menuTitle,
            action: nil,
            keyEquivalent: ""
        )
        supportItem.submenu = supportMenu
        supportItem.image = NSImage(
            systemSymbolName: AppLinks.menuSymbolName,
            accessibilityDescription: "Support and creator links"
        )
        configureSupportMenu()

        let quitItem = NSMenuItem(
            title: "Quit cState",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        // Attention leads. Device and automation controls retain their existing handlers.
        attentionItem.submenu=attentionMenu
        menu.addItem(attentionItem)
        let openItem=menuCommand("Open cState…",#selector(showMonitorBot),symbol:"macwindow")
        menu.addItem(openItem)
        floatingPanelItem.target=self
        floatingPanelItem.action=#selector(toggleFloatingPanel)
        floatingPanelItem.image=NSImage(systemSymbolName:"pin",accessibilityDescription:"Floating panel")
        floatingPanelItem.toolTip="A small panel that stays over every app: prompts, inbox and this Mac. Settings has its options."
        menu.addItem(floatingPanelItem)
        postIncidentItem.target=self
        postIncidentItem.image=NSImage(systemSymbolName:"plus",accessibilityDescription:"Post an incident")
        menu.addItem(postIncidentItem)
        menu.addItem(menuCommand("Add Monitor…",#selector(addMonitorFromMenu),symbol:"plus"))
        menu.addItem(.separator())
        // Prompts lead the second group: a person copies one many times a day.
        let promptsItem=NSMenuItem(title:"Prompts",action:nil,keyEquivalent:"")
        promptsItem.image=NSImage(systemSymbolName:"text.bubble",accessibilityDescription:"Prompts")
        promptsItem.submenu=promptsMenu
        menu.addItem(promptsItem)
        buildPromptsMenu()
        let macItem=NSMenuItem(title:"This Mac",action:nil,keyEquivalent:"")
        macItem.image=NSImage(systemSymbolName:"laptopcomputer",accessibilityDescription:"This Mac")
        macItem.submenu=macMenu
        menu.addItem(macItem)
        macMenu.addItem(menuCommand("Open This Mac…",#selector(showThisMacFromMenu),symbol:"laptopcomputer"))
        macMenu.addItem(stateItem)
        macMenu.addItem(.separator())
        macMenu.addItem(toggleItem)
        macMenu.addItem(durationItem)
        macMenu.addItem(awakeModeItem)
        #if !APP_STORE
        macMenu.addItem(sleepDisplayItem)
        macMenu.addItem(coolingItem)
        let audioHotfixItem=menuCommand("Fix Audio Crackling…",#selector(fixAudioCrackling),symbol:"speaker.wave.2")
        audioHotfixItem.toolTip="Restart Core Audio (sudo killall coreaudiod). Asks for an administrator password."
        macMenu.addItem(audioHotfixItem)
        let sshHotfixItem=menuCommand("Use Post-Quantum SSH…",#selector(fixSSHPostQuantum),symbol:"lock.shield")
        sshHotfixItem.toolTip="Make ssh prefer post-quantum key exchange by adding KexAlgorithms to the top of ~/.ssh/config."
        macMenu.addItem(sshHotfixItem)
        #endif
        macMenu.addItem(.separator())
        macMenu.addItem(automaticAgentAwakeItem)
        for reason in AwakeReason.offered(hasBattery: recentPowerReading.batteryPercent != nil) where reason != .agents {
            let item = menuCommand(reason == .monitor ? "Keep Awake While Monitor Runs Here" : "Keep Awake While Plugged In", #selector(toggleAwakeReason(_:)), symbol: reason == .monitor ? "waveform.path.ecg" : "powerplug")
            item.representedObject = reason.rawValue
            awakeReasonItems.append(item)
            macMenu.addItem(item)
        }
        macMenu.addItem(sleepUntilAgentsFinishItem)
        macMenu.addItem(sleepMacWhenAgentsFinishItem)
        #if !APP_STORE
        macMenu.addItem(shutdownMacWhenAgentsFinishItem)
        #endif
        macMenu.addItem(.separator())
        macMenu.addItem(powerItem)
        macMenu.addItem(networkPageItem)
        macMenu.addItem(sendFileItem)
        networkItem.submenu=networkMenu
        networkItem.image=NSImage(systemSymbolName:"waveform.path.ecg",accessibilityDescription:"Monitoring")
        menu.addItem(networkItem)
        personalItem.submenu=personalMenu
        personalItem.image=NSImage(systemSymbolName:"person.crop.circle",accessibilityDescription:"My status")
        menu.addItem(personalItem)
        let aiItem=NSMenuItem(title:"AI",action:nil,keyEquivalent:"")
        aiItem.submenu=aiMenu
        aiItem.image=NSImage(systemSymbolName:"sparkles",accessibilityDescription:"AI")
        menu.addItem(aiItem)
        aiMenu.addItem(menuCommand("Open AI…",#selector(showAIFromMenu),symbol:"sparkles"))
        aiMenu.addItem(agentsHeaderItem)
        aiMenu.addItem(agentsSeparator)
        menu.addItem(.separator())
        menu.addItem(settingsItem)
        menu.addItem(refreshItem)
        menu.addItem(supportItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        updateStatusMenu()
        statusItem.menu = menu
        statusItem.isVisible=UserDefaults.standard.bool(forKey:CStatePreferenceKey.showsMenuBarIcon)
    }

    #if CSTATE_UI_PREVIEW
    @objc private func openStatusMenuPreview(){
        guard let view=NSApp.keyWindow?.contentView else{return}
        DispatchQueue.main.async {self.menu.popUp(positioning:nil,at:NSPoint(x:220,y:24),in:view)}
    }
    #endif

    private var monitorFailures=MonitorFailures()
    private var menuSummary:CStateMenuSummary {
        let down=monitoringModel.selected.map {monitorFailures.down(monitoringModel.snapshot?.monitors ?? [],of:$0.id.uuidString)} ?? []
        return CStateMenuSummary(connection:monitoringModel.selected,snapshot:monitoringModel.snapshot,page:monitoringModel.publicPage,checkedAt:monitoringModel.lastRefreshed,error:monitoringModel.refreshError,networkOffline:networkAvailability.status == .offline,thermalWarning:[.serious,.critical].contains(ProcessInfo.processInfo.thermalState),down:down,securityAttention:CSMacSecurityBrief.shared.attention,securityLine:CSMacSecurityBrief.shared.scanLine)
    }
    private func menuCommand(_ title:String,_ action:Selector,symbol:String?=nil)->NSMenuItem {
        let item=NSMenuItem(title:title,action:action,keyEquivalent:"");item.target=self
        if let symbol {item.image=NSImage(systemSymbolName:symbol,accessibilityDescription:title)}
        return item
    }
    // MARK: Prompts

    /// Favorites first with Command-1 to Command-9, then the others. Both follow the order of the Prompts screen. Option shows Add to or Remove from Favorites.
    private func buildPromptsMenu() {
        let store=CSPromptStore.shared
        let ranked=store.ranked
        let favorites=ranked.filter(store.isFavorite)
        let others=ranked.filter{!store.isFavorite($0)}
        let promptsMenu=NSMenu()
        defer {setItems(of:self.promptsMenu,to:promptsMenu)}
        promptsMenu.addItem(menuCommand("Open Prompts…",#selector(openPromptsFromMenu),symbol:"text.bubble"))
        promptsMenu.addItem(.separator())
        if ranked.isEmpty {
            promptsMenu.addItem(menuNote("No prompts yet"))
        } else {
            if !favorites.isEmpty {
                promptsMenu.addItem(promptHeader("Favorites"))
                for (index,prompt) in favorites.enumerated() {addPrompt(prompt,to:promptsMenu,key:index<9 ? "\(index+1)":"")}
            }
            // Ten of the others stay in sight. The rest wait under More.
            let shown=others.prefix(10),rest=others.dropFirst(10)
            if !shown.isEmpty {
                if !favorites.isEmpty {promptsMenu.addItem(.separator())}
                // Before the first copy the order by use is by title, so the header names it only once it is true.
                let named=store.sort == .changed || store.sort == .used && shown.contains{store.count($0)>0}
                let header=named ? store.sort.title : favorites.isEmpty ? nil : "Other prompts"
                if let header {promptsMenu.addItem(promptHeader(header))}
                for prompt in shown {addPrompt(prompt,to:promptsMenu,key:"")}
            }
            if !rest.isEmpty {
                let more=NSMenu(title:"More")
                for prompt in rest.prefix(60) {addPrompt(prompt,to:more,key:"")}
                if rest.count>60 {more.addItem(.separator());more.addItem(menuCommand("All \(ranked.count) Prompts…",#selector(openPromptsFromMenu)))}
                let moreItem=NSMenuItem(title:"More",action:nil,keyEquivalent:"")
                moreItem.submenu=more
                promptsMenu.addItem(moreItem)
            }
        }
        // The staff picks of cState Cloud wait in a submenu. A starred pick is with the favorites above.
        let picks=store.sorted(store.staff.filter{!store.isFavorite($0)},by:store.sort)
        if !picks.isEmpty {
            let staffMenu=NSMenu(title:"Staff Picks")
            for prompt in picks.prefix(60) {addPrompt(prompt,to:staffMenu,key:"")}
            let staffItem=NSMenuItem(title:"Staff Picks",action:nil,keyEquivalent:"")
            staffItem.submenu=staffMenu
            promptsMenu.addItem(.separator())
            promptsMenu.addItem(staffItem)
        }
        promptsMenu.addItem(.separator())
        promptsMenu.addItem(menuCommand("New Prompt…",#selector(newPromptFromMenu),symbol:"plus"))
    }
    private func promptHeader(_ title:String)->NSMenuItem {
        if #available(macOS 14.0, *) {return NSMenuItem.sectionHeader(title:title)}
        return menuNote(title)
    }
    /// One prompt and its Option alternate. The alternate keeps the same key, as AppKit needs.
    private func addPrompt(_ prompt:CSPrompt,to menu:NSMenu,key:String) {
        let item=NSMenuItem(title:prompt.title,action:#selector(copyPromptFromMenu(_:)),keyEquivalent:key)
        item.target=self;item.representedObject=prompt.id
        item.toolTip=String(prompt.body.prefix(280))+(prompt.body.count>280 ? "…":"")
        if !key.isEmpty {item.keyEquivalentModifierMask=[.command]}
        menu.addItem(item)
        let favorite=CSPromptStore.shared.isFavorite(prompt)
        let alternate=NSMenuItem(title:favorite ? "Remove “\(prompt.title)” from Favorites":"Add “\(prompt.title)” to Favorites",action:#selector(togglePromptFavoriteFromMenu(_:)),keyEquivalent:key)
        alternate.target=self;alternate.representedObject=prompt.id
        alternate.keyEquivalentModifierMask=key.isEmpty ? [.option]:[.command,.option]
        alternate.isAlternate=true
        menu.addItem(alternate)
    }
    @objc private func copyPromptFromMenu(_ sender:NSMenuItem) {
        guard let id=sender.representedObject as? String,let prompt=CSPromptStore.shared.prompt(id) else{return}
        CSPromptStore.shared.copy(prompt)
        NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,userInfo:[.announcement:"Copied \(prompt.title)",.priority:NSAccessibilityPriorityLevel.high.rawValue])
        // The menu closes on the click. A check in the menu bar for a moment says the text is on the clipboard.
        promptFlash?.cancel()
        let check=NSImage(systemSymbolName:"checkmark.circle.fill",accessibilityDescription:"Copied \(prompt.title)")?
            .withSymbolConfiguration(StatusBarAppearance().iconScale.symbolConfiguration)
        check?.isTemplate=true
        statusItem.button?.image=check
        statusButtonLook=nil
        let restore=DispatchWorkItem{[weak self] in self?.updatePresentation()}
        promptFlash=restore
        DispatchQueue.main.asyncAfter(deadline:.now()+1.2,execute:restore)
    }
    @objc private func togglePromptFavoriteFromMenu(_ sender:NSMenuItem) {
        guard let id=sender.representedObject as? String,let prompt=CSPromptStore.shared.prompt(id) else{return}
        CSPromptStore.shared.toggleFavorite(prompt)
    }
    @objc private func openPromptsFromMenu() {
        showMonitorBot()
        DispatchQueue.main.async{NotificationCenter.default.post(name:CSMacCommands.go,object:CSMacPane.prompts.rawValue)}
    }
    @objc private func newPromptFromMenu() {
        CSPromptStore.shared.wantsNew=true
        openPromptsFromMenu()
    }
    private func routeItem(_ title:String,_ request:MonitorBotMenuRequest,symbol:String?=nil)->NSMenuItem {
        let item=menuCommand(title,#selector(selectMenuDestination(_:)),symbol:symbol);item.representedObject=request;return item
    }
    private func menuNote(_ title:String)->NSMenuItem {
        let item=NSMenuItem(title:title,action:nil,keyEquivalent:"");item.isEnabled=false;return item
    }
    private func refreshMonitoring() {
        // The summary calls a status old after 90 seconds. A closed menu needs a new one each minute, and an open one now.
        let age = menuIsOpen ? 15.0 : monitoringModel.refreshError == nil ? 58 : 118
        guard monitoringModel.selected != nil,!monitoringModel.busy,lastMenuRefreshAttempt.map({Date().timeIntervalSince($0)>=age}) ?? true else{return}
        // The window asks too while it is open.
        if let last=monitoringModel.lastRefreshed,(0..<age-10).contains(Date().timeIntervalSince(last)) {return}
        lastMenuRefreshAttempt=Date()
        Task {await monitoringModel.refresh()}
    }
    /// One refresh changes many published values. The menu follows them once, on the next turn of the main queue.
    private func setNeedsMenuUpdate(prompts:Bool=false) {
        if prompts {promptsMenuNeedsUpdate=true} else {statusMenuNeedsUpdate=true}
        guard !menuUpdateQueued else{return}
        menuUpdateQueued=true
        DispatchQueue.main.async {[weak self] in
            guard let self else{return}
            self.menuUpdateQueued=false
            // A closed prompt menu is built when the menu opens.
            if self.promptsMenuNeedsUpdate {self.promptsMenuNeedsUpdate=false;if self.menuIsOpen {self.buildPromptsMenu()}}
            if self.statusMenuNeedsUpdate {self.statusMenuNeedsUpdate=false;self.updateStatusMenu()}
        }
    }
    /// Puts new items in a menu only when they differ. A rebuild under the pointer drops the highlight and flickers.
    private func setItems(of menu:NSMenu,to built:NSMenu) {
        if Self.sameItems(menu,built) {
            for (old,new) in zip(menu.items,built.items) {old.isEnabled=new.isEnabled}
            return
        }
        let items=built.items
        built.removeAllItems()
        menu.removeAllItems()
        for item in items {menu.addItem(item)}
    }
    private static func sameItems(_ a:NSMenu,_ b:NSMenu)->Bool {
        a.items.count==b.items.count && zip(a.items,b.items).allSatisfy {old,new in
            old.title==new.title && old.isSeparatorItem==new.isSeparatorItem && old.action==new.action && old.toolTip==new.toolTip
                && old.keyEquivalent==new.keyEquivalent && old.keyEquivalentModifierMask==new.keyEquivalentModifierMask
                && String(describing:old.representedObject)==String(describing:new.representedObject)
                && (old.submenu.map{sub in new.submenu.map{sameItems(sub,$0)} ?? false} ?? (new.submenu==nil))
        }
    }
    private func recheckServices() {
        AppServiceStatus.mainApp.recheck()
        #if !APP_STORE
        AppServiceStatus.powerHelper.recheck()
        AppServiceStatus.fanHelper.recheck()
        #endif
    }
    private func updateStatusMenu() {
        guard menuIsOpen else{updatePresentation();return}
        let summary=menuSummary
        let attentionMenu=NSMenu(),networkMenu=NSMenu(),personalMenu=NSMenu()
        defer {
            setItems(of:self.attentionMenu,to:attentionMenu)
            setItems(of:self.networkMenu,to:networkMenu)
            setItems(of:self.personalMenu,to:personalMenu)
        }
        attentionItem.title=summary.title
        attentionItem.image=NSImage(systemSymbolName:summary.hasAttention ? "exclamationmark.circle.fill":summary.isUncertain ? "questionmark.circle":"checkmark.circle",accessibilityDescription:summary.title)
        attentionMenu.addItem(menuNote(summary.connectionTitle))
        if let date=monitoringModel.lastRefreshed {attentionMenu.addItem(menuNote("Checked "+DateFormatter.localizedString(from:date,dateStyle:.none,timeStyle:.short)+(Date().timeIntervalSince(date)>90 ? ", out of date":"")))}
        if monitoringModel.refreshError != nil {attentionMenu.addItem(menuNote("Connection unavailable. This is the last known status."))}
        attentionMenu.addItem(.separator())
        for entry in summary.items.prefix(8) {
            if entry.opensSecurity {
                attentionMenu.addItem(menuCommand(entry.title,#selector(openSecurityFromMenu),symbol:"exclamationmark.shield"))
                continue
            }
            let request:MonitorBotMenuRequest=entry.recordID.map{.incident($0)} ?? .destination(entry.destination)
            attentionMenu.addItem(routeItem(entry.title,request,symbol:"exclamationmark.circle"))
        }
        if let line=summary.securityLine {attentionMenu.addItem(menuNote(line))}
        attentionMenu.addItem(routeItem(summary.items.count>8 ? "View all attention items…":"View overview…",.destination(.overview),symbol:"square.grid.2x2"))
        if monitoringModel.selected==nil {attentionMenu.addItem(routeItem("Add Status Page…",.connect,symbol:"plus"))}
        else {attentionMenu.addItem(menuCommand("Refresh Status",#selector(refresh(_:)),symbol:"arrow.clockwise"))}
        postIncidentItem.isHidden = !monitoringModel.permits("write")
        postIncidentItem.isEnabled = !monitoringModel.busy

        networkMenu.addItem(menuNote("This Mac: "+networkAvailability.status.title))
        networkMenu.addItem(menuNote(summary.connectionTitle))
        networkMenu.addItem(.separator())
        if monitoringModel.selected?.mode == .staticPage {
            networkMenu.addItem(routeItem("Components…",.destination(.components),symbol:"square.stack.3d.up"))
        } else {
            networkMenu.addItem(routeItem("Monitors…",.destination(.monitors),symbol:"waveform.path.ecg"))
        }
        networkMenu.addItem(routeItem("Incidents & updates…",.destination(monitoringModel.selected?.mode == .staticPage ? .records:.incidents),symbol:"exclamationmark.circle"))
        if let connection=monitoringModel.selected {
            let item=menuCommand(connection.mode == .staticPage || CSDesk.shared.page(connection.id.uuidString) != nil ? "Open status page":"Open dashboard",#selector(openConnectionFromMenu),symbol:"arrow.up.right.square")
            networkMenu.addItem(item)
        }
        networkMenu.addItem(routeItem("Add Status Page…",.connect,symbol:"plus"))

        personalItem.title="My status: "+summary.personalTitle
        personalMenu.addItem(menuNote(summary.personalTitle))
        for shift in summary.currentShifts {personalMenu.addItem(menuNote(shift.title));personalMenu.addItem(menuNote("Until "+CStateMenuSummary.time(shift.end)))}
        personalMenu.addItem(.separator())
        let oncall=routeItem("On-call schedules & pages…",.destination(.oncall),symbol:"calendar")
        oncall.isEnabled=monitoringModel.selected?.mode == .monitorbot
        personalMenu.addItem(oncall)
        if monitoringModel.permits("respond") {
            let cover=routeItem("Request cover…",.cover,symbol:"person.2");cover.isEnabled = !monitoringModel.busy;personalMenu.addItem(cover)
        }
        updatePresentation()
    }
    @objc private func newIncidentFromMenu() {
        showMonitorBot()
        DispatchQueue.main.async {NotificationCenter.default.post(name:Notification.Name("cstateNewIncident"),object:nil)}
    }
    @objc private func addMonitorFromMenu() {
        showMonitorBot()
        DispatchQueue.main.async {NotificationCenter.default.post(name:Notification.Name("cstateAddMonitor"),object:nil)}
    }
    private func navigateFromMenu(_ request:MonitorBotMenuRequest) {
        showMonitorBot()
        monitoringModel.menuRequest=request
    }
    @objc private func openSecurityFromMenu() {
        showMonitorBot()
        CSMacSecurityBrief.shared.open(finding:nil)
    }
    @objc private func selectMenuDestination(_ sender:NSMenuItem) {
        if let request=sender.representedObject as? MonitorBotMenuRequest {navigateFromMenu(request)}
    }
    @objc private func composeFromMenu(){navigateFromMenu(.compose)}
    @objc private func showThisMacFromMenu(){navigateFromMenu(.destination(.thisMac))}
    @objc private func showAIFromMenu(){navigateFromMenu(.destination(.ai))}
    @objc private func openConnectionFromMenu(){
        guard let connection=monitoringModel.selected else{return}
        if let page=CSDesk.shared.page(connection.id.uuidString) {
            if let site=page.site {NSWorkspace.shared.open(site)} else if let folder=page.folder {NSWorkspace.shared.open(URL(fileURLWithPath:folder))}
            return
        }
        NSWorkspace.shared.open(connection.mode == .staticPage ? connection.baseURL:connection.baseURL.appendingPathComponent("dashboard"))
    }

    private func configureDurationMenu() {
        let indefiniteItem = NSMenuItem(
            title: "Indefinitely",
            action: #selector(startPresetDuration(_:)),
            keyEquivalent: ""
        )
        indefiniteItem.target = self
        indefiniteItem.representedObject = 0
        durationMenu.addItem(indefiniteItem)
        durationMenu.addItem(.separator())

        for seconds in AwakeTimeText.presetSeconds {
            let item = NSMenuItem(
                title: AwakeTimeText.duration(seconds: seconds),
                action: #selector(startPresetDuration(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = seconds
            durationMenu.addItem(item)
        }

        durationMenu.addItem(.separator())
        let customItem = NSMenuItem(
            title: "Custom…",
            action: #selector(startCustomDuration),
            keyEquivalent: ""
        )
        customItem.target = self
        durationMenu.addItem(customItem)
    }

    private func configureAwakeModeMenu() {
        let modes: [KeepAwakeMode] = AppDistribution.supportsLidClosedAwake
            ? KeepAwakeMode.allCases
            : [.preventSleep]

        for mode in modes {
            let item = NSMenuItem(
                title: mode.menuTitle,
                action: #selector(selectAwakeMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.toolTip = mode.toolTip
            item.image = NSImage(
                systemSymbolName: mode == .preventSleep
                    ? "cup.and.saucer"
                    : "laptopcomputer",
                accessibilityDescription: mode.menuTitle
            )
            awakeModeItems.append(item)
            awakeModeMenu.addItem(item)
        }
#if !APP_STORE
        awakeModeMenu.addItem(.separator())
        powerHelperSetupItem.target = self
        powerHelperSetupItem.action = #selector(setUpPowerHelper)
        awakeModeMenu.addItem(powerHelperSetupItem)
#endif
    }

#if !APP_STORE
    @objc private func setUpPowerHelper() {
        let client = PowerHelperClient()
        AppServiceStatus.powerHelper.reload()
        do {
            try client.register()
            if client.needsApproval { SMAppService.openSystemSettingsLoginItems() }
            lidClosedSleep.retry()
            reconcileAndUpdatePresentation()
        } catch { presentAssertionError(error) }
    }
#endif

#if !APP_STORE
    private func configureCoolingMenu() {
        coolingStatusItem.target = self
        coolingStatusItem.action = #selector(showCoolingInThisMac)
        coolingStatusItem.image = NSImage(
            systemSymbolName: "fan",
            accessibilityDescription: "Verified cooling state"
        )
        coolingMenu.addItem(coolingStatusItem)
        coolingMenu.addItem(.separator())

        for profile in CoolingProfile.allCases {
            let item = NSMenuItem(
                title: profile.menuTitle,
                action: #selector(selectCoolingProfile(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = profile.rawValue
            item.image = NSImage(
                systemSymbolName: coolingSymbol(for: profile),
                accessibilityDescription: profile.menuTitle
            )
            coolingProfileItems.append(item)
            coolingMenu.addItem(item)
        }

        coolingMenu.addItem(.separator())
        coolingAgentsOnlyItem.target = self
        coolingAgentsOnlyItem.image = NSImage(
            systemSymbolName: "terminal",
            accessibilityDescription: "Limit cooling control to active agents"
        )
        coolingAgentsOnlyItem.toolTip =
            "When off, the selected cooling profile stays active whether or not an agent is running"
        coolingMenu.addItem(coolingAgentsOnlyItem)

        coolingMenu.addItem(.separator())
        coolingHelperItem.target = self
        coolingHelperItem.image = NSImage(
            systemSymbolName: "wrench.and.screwdriver",
            accessibilityDescription: "Cooling helper settings"
        )
        coolingMenu.addItem(coolingHelperItem)

        coolingDetailsItem.target = self
        coolingDetailsItem.image = NSImage(
            systemSymbolName: "gauge.with.dots.needle.50percent",
            accessibilityDescription: "Cooling details"
        )
        coolingMenu.addItem(coolingDetailsItem)
    }
#endif

    private func configureSettingsMenu() {
        keepDisplayAwakeItem.target = self
        activateOnLaunchItem.target = self
        launchAtLoginItem.target = self
        codexFolderItem.target = self
        saveHistoryItem.target = self
        deleteHistoryItem.target = self
        saveHistoryItem.image = NSImage(
            systemSymbolName: "internaldrive",
            accessibilityDescription: "Save local history"
        )
        deleteHistoryItem.image = NSImage(
            systemSymbolName: "trash",
            accessibilityDescription: "Delete local history"
        )
        companionStatusItem.isEnabled = false
        companionStatusItem.image = NSImage(
            systemSymbolName: "icloud",
            accessibilityDescription: "iCloud companion status"
        )

        let defaultDurationItem = NSMenuItem(
            title: "Default Duration",
            action: nil,
            keyEquivalent: ""
        )
        defaultDurationItem.submenu = defaultDurationMenu
        configureDefaultDurationMenu()

        settingsMenu.addItem(keepDisplayAwakeItem)
        settingsMenu.addItem(activateOnLaunchItem)
        settingsMenu.addItem(defaultDurationItem)
        settingsMenu.addItem(saveHistoryItem)
        settingsMenu.addItem(deleteHistoryItem)
        settingsMenu.addItem(companionStatusItem)
        settingsMenu.addItem(.separator())
        settingsMenu.addItem(launchAtLoginItem)
    }

    private func configureSupportMenu() {
        supportMenu.removeAllItems()
        let groups: [[AppLink]]
#if APP_STORE
        groups = AppLinks.groups(includingSponsor: isUSStorefront)
#else
        groups = AppLinks.groups
#endif
        for (groupIndex, group) in groups.enumerated() {
            if groupIndex > 0 {
                supportMenu.addItem(.separator())
            }

            for link in group {
                let item = NSMenuItem(
                    title: link.title,
                    action: #selector(openAppLink(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = link
                item.image = NSImage(
                    systemSymbolName: link.symbolName,
                    accessibilityDescription: link.title
                )
                supportMenu.addItem(item)
            }
        }

        supportMenu.addItem(.separator())
        let versionItem = NSMenuItem(
            title: AppLinks.currentVersionTitle,
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        versionItem.image = NSImage(
            systemSymbolName: "info.circle",
            accessibilityDescription: AppLinks.currentVersionTitle
        )
        supportMenu.addItem(versionItem)
    }

#if APP_STORE
    private func observeStorefrontForSupportLinks() {
        storefrontObservationTask?.cancel()
        storefrontObservationTask = Task { [weak self] in
            let currentStorefront = await Storefront.current
            self?.setUSStorefront(currentStorefront?.countryCode == "USA")

            for await storefront in Storefront.updates {
                guard !Task.isCancelled else { return }
                self?.setUSStorefront(storefront.countryCode == "USA")
            }
        }
    }

    private func setUSStorefront(_ isUSStorefront: Bool) {
        guard self.isUSStorefront != isUSStorefront else { return }
        self.isUSStorefront = isUSStorefront
        configureSupportMenu()
    }
#endif

    private func configureDefaultDurationMenu() {
        let durations: [Int?] = [nil] + AwakeTimeText.presetSeconds.map(Optional.some)

        for durationSeconds in durations {
            let item = NSMenuItem(
                title: AwakeTimeText.duration(seconds: durationSeconds),
                action: #selector(setDefaultDuration(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = durationSeconds ?? 0
            defaultDurationMenu.addItem(item)
        }
    }

    /// The last moment to change the items before macOS measures the menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu, !menuIsOpen else { return }
        menuIsOpen = true
        updateMenuItems()
        menuIsOpen = false
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === self.menu { menuIsOpen = false }
    }

    private func updateMenuItems() {
        updateStatusMenu()
        updateAgentPresentation()
        updateDisplayPresentation()
        updateSettingsPresentation()
#if !APP_STORE
        updateCoolingPresentation()
#endif
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menuIsOpen = true
        // The prompt list is built before the menu opens, so Command-1 to Command-9 work at once.
        buildPromptsMenu()
        Task { await CSPromptStore.shared.refresh() }
        recheckServices()
        if displaySleepOverride {
            displaySleepOverride = false
            _ = reconcilePowerAssertion()
        }
#if !APP_STORE
        coolingCoordinator.refreshStatus()
#endif
        refreshState()
    }

    @objc func refresh(_ sender:Any?){lastMenuRefreshAttempt=nil;refreshState()}

    @objc private func refreshState() {
        if manualAwakeSession?.hasExpired() == true {
            clearManualAwakeSession()
        }

        reconcileAndUpdatePresentation()
        requestAgentScan()
        checkMonitorRuns()
        requestOperatorRefresh()
        refreshMonitoring()
    }

    private func requestOperatorRefresh(force: Bool = false) {
        guard !operatorRefreshInFlight else { return }
        if !force,
           let lastOperatorRefreshAt,
           Date().timeIntervalSince(lastOperatorRefreshAt) < 60 {
            return
        }
        operatorRefreshInFlight = true
        let coordinator = operatorCoordinator
        // A person can wait for the first refresh and for one they ask for. The others are not urgent.
        let isFirst = lastOperatorRefreshResult == nil
        operatorQueue.async(qos: isFirst || force ? .userInitiated : .utility, flags: .enforceQoS) { [weak self] in
            let result = coordinator.refresh(force: force, early: !isFirst ? nil : { threads in
                DispatchQueue.main.async {
                    self?.earlyBoardThreads = threads
                    self?.sharedOperatorViewModel?.reloadAfterBackgroundRefresh()
                }
            })
            DispatchQueue.main.async { [weak self] in
                self?.operatorRefreshInFlight = false
                self?.earlyBoardThreads = []
                self?.lastOperatorRefreshAt = result.refreshedAt
                self?.lastOperatorRefreshResult = result
                UsageCenter.shared.chatsChanged(result.boardThreads)
                self?.sharedOperatorViewModel?.reloadAfterBackgroundRefresh()
                if self?.companionBridgeEnabled == true {
                    self?.companionBridge.publishStatusChange()
                }
            }
        }
    }

    /// Token counts, limits and the messages about agents.
    private func startUsage() {
        #if APP_STORE
        let access = codexDirectoryAccess
        UsageCenter.shared.start(codex: { access.rootDirectory })
        #else
        UsageCenter.shared.start(codex: { ClaudeTranscriptFiles.home.appendingPathComponent(".codex", isDirectory: true) })
        #endif
        if companionBridgeEnabled {
            AgentNotices.shared.sendThroughICloud = { notice in
                guard UserDefaults.standard.object(forKey: CompanionMacBridge.iCloudKey) as? Bool ?? true else { return }
                try await CompanionCloudStore().send(noticeID: notice.id, title: notice.title, message: notice.message)
            }
            MonitorPhoneAlerts.shared.send = { id, notice in
                // The person turned iCloud off on this Mac. That is a choice, so nothing is left to try again.
                guard UserDefaults.standard.object(forKey: CompanionMacBridge.iCloudKey) as? Bool ?? true else { return }
                try await CompanionCloudStore().send(noticeID: id, notice)
            }
            MonitorPhoneAlerts.shared.start()
        }
        CSMacPageAlerts.own = { [weak self] response in
            let info = response.notification.request.content.userInfo
            // A Security push from cState Cloud opens the finding, or the Security brief.
            let category = response.notification.request.content.categoryIdentifier
            if category == "CS_SECURITY" || (info["event"] as? String)?.hasPrefix("security.") == true {
                let finding = (info["findingId"] as? String).flatMap { $0.range(of: "^[a-z0-9][a-z0-9-]{0,80}$", options: .regularExpression) != nil ? $0 : nil }
                self?.showMonitorBot()
                CSMacSecurityBrief.shared.open(finding: finding)
                return true
            }
            guard let kind = (info["agentNotice"] as? String).flatMap(AgentNotice.Kind.init(rawValue:)) else { return false }
            self?.showMonitorBot()
            DispatchQueue.main.async { self?.localWorkspaceModel.open(noticeOf: kind, chat: (info["chat"] as? String).flatMap { $0.isEmpty ? nil : $0 }) }
            return true
        }
    }

    /// Looks only when the person chose to stay awake for Monitor.
    private func checkMonitorRuns() {
#if !APP_STORE
        guard UserDefaults.standard.bool(forKey: AwakeReason.monitor.key) else { return }
        let watch = monitorWatch
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // Without an answer from macOS the last one stays.
            guard let runs = watch.isRunning() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, runs != self.monitorRuns else { return }
                self.monitorRuns = runs
                self.reconcileAndUpdatePresentation()
                self.sharedOperatorViewModel?.reloadAfterBackgroundRefresh()
            }
        }
#endif
    }

    private func requestAgentScan() {
        guard !agentScanInFlight else { return }
        agentScanInFlight = true
        let tracker = agentTracker

        agentScanQueue.async { [weak self] in
            // Reads the session logs from disk, so it stays off the main thread and happens once.
            let codexChats = tracker.codexSessionTracker.activeSessions(), claudeWork = tracker.claudeSessionTracker.scan()
            let codexSessionCount = codexChats?.count
            let latestAgents = tracker.scan(codexSessionCount: .some(codexSessionCount), claudeWork: .some(claudeWork))
            DispatchQueue.main.async { [weak self] in
                self?.completeAgentScan(latestAgents, codexSessionCount: codexSessionCount)
                if let latestAgents { UsageCenter.shared.agentsScanned(AgentTracker.working(latestAgents, codex: codexChats, claude: claudeWork)) }
            }
        }
    }

    private func completeAgentScan(_ latestAgents: [DetectedAgent]?, codexSessionCount: Int?) {
        agentScanInFlight = false
        guard let latestAgents else { return }

        let previousAgents = detectedAgents
        let agentsChanged = previousAgents != latestAgents
        let previousAgentCount = previousAgents.count
        detectedAgents = latestAgents
        lastAgentScanAt = Date()
        lastCodexSessionCount = codexSessionCount
        if previousAgentCount == 0, !latestAgents.isEmpty {
            triggerRunner.run(
                event: .started,
                agents: latestAgents,
                configuration: agentTriggerConfiguration
            )
        } else if previousAgentCount > 0, latestAgents.isEmpty {
            triggerRunner.run(
                event: .finished,
                agents: previousAgents,
                configuration: agentTriggerConfiguration
            )
        }
        updateAgentIdleGrace(
            previousAgentCount: previousAgentCount,
            currentAgentCount: latestAgents.count
        )
        insightsRecorder.recordAgents(latestAgents)
#if !APP_STORE
        if detectedAgents.isEmpty,
           ProcessInfoThermalMonitor().currentLevel != .critical {
            coolingThermalAbortSuppressesAwake = false
        }
#endif
        attemptQueuedDisplayWakeIfNeeded()
        updateQueuedAgentFinishAction(previousAgentCount: previousAgentCount)
        reconcileAndUpdatePresentation()
        if companionBridgeEnabled {
            // The bridge has its own timer for the rest.
            if agentsChanged { companionBridge.publishStatusChange() } else { companionBridge.synchronize() }
        }
    }

    private let systemLoadSampler = SystemLoadSampler()

    private func companionStatus() -> CompanionMacStatus {
        let reading = IOKitPowerTelemetryProvider().read()
        let defaults = UserDefaults.standard
        let sessionCount = detectedAgents.reduce(0) { $0 + $1.processCount }
        let agentStatuses = detectedAgents.map {
            CompanionAgentStatus(
                id: $0.definition.id,
                name: $0.definition.name,
                sessionCount: $0.processCount
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let coolingStatus = companionCoolingStatus()
        var capabilities = RemoteEnergyController.capabilities
#if !APP_STORE
        capabilities.canSetCoolingProfile = (coolingStatus?.availableProfiles?.count ?? 0) > 1
#endif
        capabilities.canSetSafetyPreferences = AppDistribution.supportsLidClosedAwake
        capabilities.canReceiveContextTransfers = capabilities.supportsCloudKit || CSLink.takesDirect
        capabilities.canUseOperator = true
        // This Mac can send a wake packet for another Mac on its network.
        capabilities.canWakeMac = true
        let thermalState: String = switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            "nominal"
        case .fair:
            "fair"
        case .serious:
            "serious"
        case .critical:
            "critical"
        @unknown default:
            "unknown"
        }

        var status = CompanionMacStatus(
            deviceID: companionBridge.deviceID,
            machineFingerprint: machineFingerprint,
            displayName: MacName.current ?? "This Mac",
            build: AppLinks.currentVersionTitle,
            lastSeen: Date(),
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            powerSource: reading.source,
            batteryPercent: reading.batteryPercent,
            thermalState: thermalState,
            activeAgentCount: detectedAgents.count,
            activeSessionCount: sessionCount,
            awakeMode: selectedAwakeMode.rawValue,
            displayAsleep: displaySleepOverride,
            isKeepingAwake: powerAssertions.isActive || lidClosedSleep.isActive,
            keepDisplayAwake: shouldKeepDisplayAwake,
            automaticAgentAwakeEnabled: automaticAgentAwakeEnabled,
            wakeDisplayWhenAgentsFinish: wakeDisplayWhenAgentsFinish,
            estimatedWatts: reading.watts,
            energySource: reading.source,
            energyConfidence: reading.confidence,
            isCharging: reading.isCharging,
            chargingWatts: reading.chargingWatts,
            network: networkAvailability.status,
            capabilities: capabilities,
            agents: agentStatuses,
            manualSession: manualAwakeSession.map {
                CompanionManualSessionStatus(
                    startedAt: $0.startedAt,
                    endsAt: $0.endDate
                )
            },
            cooling: coolingStatus,
            safety: CompanionSafetySettings(
                lidClosedMinimumBatteryPercent: lidClosedSafetyConfiguration.minimumBatteryPercent,
                lidClosedRequiresExternalPower: lidClosedSafetyConfiguration.requiresExternalPower,
                lidClosedAllowedNow: lidClosedSafetyDecision == .allowed,
                lidClosedBlockReason: lidClosedSafetyDecision.message
            ),
            operatorSummary: operatorCoordinator.companionSummary(
                finishAction: queuedAgentFinishAction,
                alerts: operatorAlertCodes
            ),
            remoteWork: defaults.bool(forKey: CStatePreferenceKey.remoteWorkSharingEnabled)
                ? RemoteWorkProjection.make(
                    sessions: operatorCoordinator.sessions(),
                    codexThreads: lastOperatorRefreshResult?.codexMirror.threads ?? [],
                    includeTitles: defaults.bool(
                        forKey: CStatePreferenceKey.remoteWorkTitlesEnabled
                    ),
                    includeProjectNames: defaults.bool(
                        forKey: CStatePreferenceKey.remoteWorkProjectNamesEnabled
                    )
                )
                : nil,
            operatorSnapshot: companionOperatorSnapshot(),
            systemLoad: systemLoadSampler.sample()
        )
        status.chargerIsTooWeak = CStateChargerWatch.shared.isDraining
        status.usage = UsageCenter.shared.companion(sharesProjects: defaults.bool(forKey: CStatePreferenceKey.remoteWorkSharingEnabled) && defaults.bool(forKey: CStatePreferenceKey.remoteWorkProjectNamesEnabled))
        status.wake = CStateWake.info()
#if !APP_STORE
        status.power = CStatePowerDown.shared.report
#endif
        CStateMacWidgetFeed.update(thisMac: status)
        return status
    }

    /// It holds up to 180 chats, so it is made again only when a refresh, a move or a setting changed it.
    private func companionOperatorSnapshot() -> CompanionOperatorSnapshot {
        let sharing = UserDefaults.standard.bool(forKey: CompanionOperatorProjection.sharingKey)
        let triggers = agentTriggerConfiguration.isEnabled, history = insightsRecorder.historyEnabled
        let boardThreads = lastOperatorRefreshResult?.boardThreads ?? []
        let answered = Set(boardThreads.lazy.filter { AgentChats.shared.isAnswered($0) }.map(\.id))
        let key = "\(operatorCoordinator.revision) \(lastOperatorRefreshResult?.refreshedAt.timeIntervalSince1970 ?? 0) \(sharing) \(triggers) \(history) \(answered.sorted())"
        if let operatorSnapshotCache, operatorSnapshotCache.key == key { return operatorSnapshotCache.snapshot }
        let snapshot = CompanionOperatorProjection.make(
            sessions: operatorCoordinator.sessions(), threads: boardThreads,
            sources: lastOperatorRefreshResult?.adapters ?? [],
            workflowLanes: operatorCoordinator.threadWorkflowLanes(),
            sharingEnabled: sharing,
            triggersEnabled: triggers,
            historyEnabled: history,
            answered: answered
        )
        operatorSnapshotCache = (key, snapshot)
        return snapshot
    }

    private var operatorAlertCodes: [String] {
        guard let result = lastOperatorRefreshResult else { return ["operator.refreshing"] }
        var codes = result.adapters.compactMap { snapshot -> String? in
            switch snapshot.availability {
            case .available:
                nil
            case .permissionRequired:
                "operator.\(snapshot.harnessID).permission_required"
            case .malformedSource:
                "operator.\(snapshot.harnessID).unreadable"
            case .unavailable:
                "operator.\(snapshot.harnessID).unavailable"
            }
        }
        if result.persistenceError != nil { codes.append("operator.store.unavailable") }
        return Array(Set(codes)).sorted()
    }

    private func companionCoolingStatus() -> CompanionCoolingStatus? {
#if APP_STORE
        return nil
#else
        let presentation = coolingCoordinator.presentation
        guard let snapshot = presentation.helperSnapshot else {
            return CompanionCoolingStatus(
                profile: presentation.selectedProfile.rawValue,
                state: presentation.effectiveTitle,
                temperatureCelsius: nil,
                verifiedDemand: nil,
                fans: [],
                message: presentation.message,
                availableProfiles: nil
            )
        }
        let availableProfiles: [String] = switch snapshot.qualification {
        case .monitoringOnly:
            [CoolingProfile.systemControl.rawValue]
        case .maximumQualified:
            [CoolingProfile.systemControl.rawValue, CoolingProfile.maximum.rawValue]
        case .adaptiveQualified:
            CoolingProfile.allCases.map(\.rawValue)
        }
        return CompanionCoolingStatus(
            profile: presentation.selectedProfile.rawValue,
            state: presentation.effectiveTitle,
            temperatureCelsius: snapshot.optionalAggregateTemperatureCelsius,
            verifiedDemand: snapshot.optionalVerifiedDemand,
            fans: snapshot.fans.map {
                CompanionFanStatus(
                    id: $0.index,
                    actualRPM: $0.actualRPM,
                    targetRPM: $0.optionalTargetRPM,
                    maximumRPM: $0.optionalMaximumRPM
                )
            },
            message: presentation.message ?? snapshot.detail,
            availableProfiles: availableProfiles,
            sensors: CompanionTemperatureParser.sensors(
                from: snapshot.diagnosticMetadata
            )
        )
#endif
    }

    private func companionHistory() -> CompanionHistorySnapshot {
        CompanionHistoryBuilder.make(
            deviceID: companionBridge.deviceID,
            snapshot: insightsRecorder.snapshot(for: .month)
        )
    }

    private func handleRemoteCommand(
        _ command: CompanionRemoteCommand
    ) async -> CompanionRemoteResult {
        let now = Date()
        var capabilities = RemoteEnergyController.capabilities
        capabilities.canSetSafetyPreferences = AppDistribution.supportsLidClosedAwake
        capabilities.canUseOperator = true
        capabilities.canWakeMac = true
        let validation = CompanionCommandPolicy.validate(
            command,
            targetDeviceID: companionBridge.deviceID,
            capabilities: capabilities,
            now: now
        )

        guard case .success = validation else {
            let message: String? = switch validation {
            case .success:
                nil
            case .failure(let error):
                "Remote action rejected: \(String(describing: error))."
            }
            return CompanionRemoteResult(
                commandID: command.id,
                accepted: false,
                executed: false,
                completedAt: now,
                message: message
            )
        }

        do {
            var operatorContent: CompanionOperatorContent?
            var said: String?
            switch command.action {
            case .operatorRequest:
                operatorContent = try await handleOperatorRequest(command.parameters)
            case .sleepMac:
                // A Mac that sleeps cannot answer, so the answer goes first.
                said = "The Mac goes to sleep now."
                companionBridge.afterAnswer { [weak self] in
                    do { try RemoteEnergyController.sleepMac() } catch { self?.presentAssertionError(error) }
                }
            case .sleepDisplay:
                try sleepDisplayForRemote()
            case .wakeDisplay:
                try RemoteEnergyController.wakeDisplay(using: displayPower)
                displaySleepOverride = false
                reconcileAndUpdatePresentation()
            case .wakeMac:
                // The command comes to an awake Mac, which wakes another Mac on its network.
                guard let hardware = command.parameters["hardwareAddress"], let broadcast = command.parameters["broadcast"] else {
                    throw RemoteEnergyError.unavailable("A sleeping Mac cannot read commands. Ask an awake Mac on the same network to wake it.")
                }
                try CStateWake.send(hardwareAddress: hardware, broadcast: broadcast)
            case .lockMac:
#if !APP_STORE
                try RemoteEnergyController.lockMac()
#else
                throw RemoteEnergyError.unavailable("Locking is not available in the Mac App Store build.")
#endif
            case .restartMac, .shutdownMac:
#if !APP_STORE
                let action = command.action
                let forceQuit = Set((command.parameters["forceQuit"] ?? "").split(separator: ",").map(String.init))
                if let report = await CStatePowerDown.shared.closeApps(for: action, force: command.parameters["force"] == "true", forceQuit: forceQuit) {
                    return CompanionRemoteResult(commandID: command.id, accepted: true, executed: false, completedAt: Date(), message: report.message, power: report)
                }
                said = action == .restartMac ? "All apps have quit. The Mac restarts now." : "All apps have quit. The Mac shuts down now."
                companionBridge.afterAnswer { CStatePowerDown.shared.leave(action) }
#else
                throw RemoteEnergyError.unavailable("The Mac App Store version cannot restart or shut down a Mac.")
#endif
            case .sleepDisplayUntilAgentsFinish:
#if !APP_STORE
                try sleepDisplayForRemote(wakeWhenAgentsFinish: true)
#else
                throw RemoteEnergyError.unavailable("Blackout is not available in the Mac App Store build.")
#endif
            case .sleepMacWhenAgentsFinish:
                try queueAgentFinishAction(.sleepMacWhenAgentsFinish)
            case .shutdownMacWhenAgentsFinish:
#if !APP_STORE
                try queueAgentFinishAction(.shutdownMacWhenAgentsFinish)
#else
                throw RemoteEnergyError.unavailable("Shutdown is not available in the Mac App Store build.")
#endif
            case .setKeepAwake:
                if let error = applyRemoteKeepAwake(command.parameters) { throw error }
            case .startManualSession:
                let duration = command.parameters["durationSeconds"].flatMap(Int.init)
                if let duration,
                   !(1...AwakeSession.maximumDurationSeconds).contains(duration) {
                    throw RemoteEnergyError.unavailable("The requested manual-session duration is invalid.")
                }
                guard startKeepingAwake(durationSeconds: duration) else {
                    throw RemoteEnergyError.unavailable("cState could not start the manual session.")
                }
            case .stopManualSession:
                stopKeepingAwake()
            case .setCoolingProfile:
#if APP_STORE
                throw RemoteEnergyError.unavailable("Fan control is not available in the Mac App Store build.")
#else
                guard let rawProfile = command.parameters["profile"],
                      let profile = CoolingProfile(rawValue: rawProfile) else {
                    throw RemoteEnergyError.unavailable("The requested cooling profile is invalid.")
                }
                coolingCoordinator.selectProfile(profile)
                said = try await coolingOutcome(of: profile)
#endif
            case .setSafetyPreferences:
                applyRemoteSafetyPreferences(command.parameters)
            case .panicStop:
                clearManualAwakeSession()
                clearAgentIdleGrace()
                wakeDisplayWhenAgentsFinish = false
                clearQueuedAgentFinishAction()
                displaySleepOverride = false
                AwakeReason.allCases.forEach { UserDefaults.standard.set(false, forKey: $0.key) }
                _ = reconcilePowerAssertion(forceRestart: true)
                reconcileAndUpdatePresentation()
            }

            return CompanionRemoteResult(
                commandID: command.id,
                accepted: true,
                executed: true,
                completedAt: Date(),
                message: said ?? "\(command.action.title) completed.",
                operatorContent: operatorContent
            )
        } catch {
            return CompanionRemoteResult(
                commandID: command.id,
                accepted: true,
                executed: false,
                completedAt: Date(),
                message: error.localizedDescription
            )
        }
    }

    private func handleOperatorRequest(_ parameters: [String: String]) async throws -> CompanionOperatorContent? {
        try await CompanionOperatorRequestHandler(
            threads: { self.lastOperatorRefreshResult?.boardThreads ?? [] },
            defaults: .standard, refresh: { self.requestOperatorRefresh(force: true) },
            open: { thread in
                // Two programs in one chat can lose messages.
                guard AgentChats.shared.chat(thread).sending == .no else {
                    throw CompanionOperatorRequestError.unavailable("cState works in this chat now. Open it when the reply is there.")
                }
                DispatchQueue.main.async { self.operatorViewModel().openInApp(thread) }
            },
            read: { await AgentChats.shared.chat($0).remoteContent() },
            answer: { try await AgentChats.shared.chat($0).answer($1) }
        ).handle(parameters)
    }

#if !APP_STORE
    /// Waits until the fans follow the new profile. The helper does that a moment after the choice, and it can fail.
    private func coolingOutcome(of profile: CoolingProfile) async throws -> String {
        let end = Date().addingTimeInterval(10)
        while true {
            let now = coolingCoordinator.presentation
            guard now.selectedProfile == profile else { throw RemoteEnergyError.commandFailed("Another change came in between. The cooling is now on \(now.selectedProfile.menuTitle).") }
            if profile == .systemControl {
                if !now.hasActiveLease, now.helperSnapshot?.state != .cooling { return "macOS controls the fans again." }
            } else if !now.controlEnabled {
                return "\(profile.menuTitle) is set. It starts when an agent runs."
            } else if now.hasActiveLease, now.helperSnapshot?.state == .cooling {
                return "The fans are on \(profile.menuTitle)."
            }
            if Date() >= end {
                throw RemoteEnergyError.commandFailed(now.failureReason ?? "The cooling helper did not confirm \(profile.menuTitle) in 10 seconds.")
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }
#endif

    /// Gives back why macOS did not take it.
    private func applyRemoteKeepAwake(_ parameters: [String: String]) -> Error? {
        let defaults = UserDefaults.standard
        if let enabled = parameters["enabled"].flatMap(Bool.init) {
            defaults.set(enabled, forKey: automaticAgentAwakeKey)
            if !enabled {
                clearAgentIdleGrace()
            }
        }
        if let keepDisplayAwake = parameters["keepDisplayAwake"].flatMap(Bool.init) {
            defaults.set(keepDisplayAwake, forKey: keepDisplayAwakeKey)
        }
        if let wakeWhenAgentsFinish = parameters["wakeWhenAgentsFinish"].flatMap(Bool.init) {
            self.wakeDisplayWhenAgentsFinish = wakeWhenAgentsFinish
        }
        if let rawAwakeMode = parameters["awakeMode"],
           let awakeMode = KeepAwakeMode(rawValue: rawAwakeMode) {
#if APP_STORE
            if awakeMode == .preventSleep {
                defaults.set(awakeMode.rawValue, forKey: awakeModeKey)
            }
#else
            defaults.set(awakeMode.rawValue, forKey: awakeModeKey)
#endif
        }
        let error = reconcilePowerAssertion()
        reconcileAndUpdatePresentation()
        return error
    }

    private func applyRemoteSafetyPreferences(_ parameters: [String: String]) {
        let defaults = UserDefaults.standard
        if let floor = parameters["lidClosedMinimumBatteryPercent"].flatMap(Int.init) {
            defaults.set(min(max(floor, 1), 50), forKey: CStatePreferenceKey.lidClosedMinimumBatteryPercent)
        }
        if let requiresExternalPower = parameters["lidClosedRequiresExternalPower"].flatMap(Bool.init) {
            defaults.set(requiresExternalPower, forKey: CStatePreferenceKey.lidClosedRequiresExternalPower)
        }
        reconcileAndUpdatePresentation()
    }

    private func sleepDisplayForRemote(wakeWhenAgentsFinish: Bool = false) throws {
#if APP_STORE
        _ = wakeWhenAgentsFinish
        throw RemoteEnergyError.unavailable("Blackout is not available in the Mac App Store build.")
#else
        try blackOut(wakeWhenAgentsFinish: wakeWhenAgentsFinish)
        updatePresentation()
        updateDisplayPresentation()
#endif
    }

    private func reconcileAndUpdatePresentation() {
        // Helper readiness and recovery are shown inline. Background scans never
        // prompt for administrator access or rewrite the chosen awake mode.
        _ = reconcilePowerAssertion()
        updatePresentation()
        updateAgentPresentation()
        updateDisplayPresentation()
        updateSettingsPresentation()
#if !APP_STORE
        synchronizeCoolingOwnership()
        updateCoolingPresentation()
#endif
    }

    private var defaultDurationSeconds: Int? {
        let storedValue = UserDefaults.standard.integer(forKey: defaultDurationSecondsKey)
        return storedValue == 0 ? nil : storedValue
    }

    private var shouldKeepDisplayAwake: Bool {
        UserDefaults.standard.bool(forKey: keepDisplayAwakeKey)
    }

    private var automaticAgentAwakeEnabled: Bool {
        UserDefaults.standard.bool(forKey: automaticAgentAwakeKey)
    }

    private var chosenAwakeReasons: Set<AwakeReason> {
        Set(AwakeReason.offered(hasBattery: recentPowerReading.batteryPercent != nil).filter { UserDefaults.standard.bool(forKey: $0.key) })
    }

    /// The automatic reasons that hold at this moment, without the agents. Those have a cooldown of their own.
    private var otherAwakeReasons: Set<AwakeReason> {
        chosenAwakeReasons.filter { $0 == .monitor ? monitorRuns : $0 == .power ? [.ac, .ups].contains(recentPowerReading.source) : false }
    }

    private var awakeStatus: AwakeStatus {
        AwakeStatus(session: manualAwakeSession, chosen: chosenAwakeReasons,
                    active: automaticAgentAwakeEnabled && !detectedAgents.isEmpty ? otherAwakeReasons.union([.agents]) : otherAwakeReasons,
                    isAwake: powerAssertions.isActive || lidClosedSleep.isActive)
    }

    /// One pass over the menu asks many times, so one reading stands for a second.
    private var recentPowerReading: EnergyReading {
        let now = Date()
        if let old = lidPowerReading, (0..<1).contains(now.timeIntervalSince(old.recordedAt)) { return old }
        let reading = IOKitPowerTelemetryProvider().read(at: now, watts: false)
        lidPowerReading = reading
        return reading
    }

    private func chooseAwake(_ choice: AwakeChoice) {
        switch choice {
        case .off:
            AwakeReason.allCases.forEach { UserDefaults.standard.set(false, forKey: $0.key) }
            clearAgentIdleGrace()
            stopKeepingAwake()
            reconcileAndUpdatePresentation()
        case .endNow: stopKeepingAwake()
        case .lasting(let seconds): startKeepingAwake(durationSeconds: seconds)
        case .custom: startCustomDuration()
        case .reason(.agents, let isOn): if isOn != automaticAgentAwakeEnabled { toggleAutomaticAgentAwake() }
        case .reason(let reason, let isOn): setAwakeReason(reason, isOn)
        }
    }

    private func setAwakeReason(_ reason: AwakeReason, _ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: reason.key)
#if !APP_STORE
        if isOn { coolingThermalAbortSuppressesAwake = false }
#endif
        if let error = reconcilePowerAssertion() {
            UserDefaults.standard.set(!isOn, forKey: reason.key)
            _ = reconcilePowerAssertion()
            presentAssertionError(error)
        }
        if isOn, reason == .monitor { checkMonitorRuns() }
        reconcileAndUpdatePresentation()
    }

    @objc private func toggleAwakeReason(_ sender: NSMenuItem) {
        guard let reason = (sender.representedObject as? String).flatMap(AwakeReason.init) else { return }
        setAwakeReason(reason, !UserDefaults.standard.bool(forKey: reason.key))
        sharedOperatorViewModel?.reloadAfterBackgroundRefresh()
    }

    private var selectedAwakeMode: KeepAwakeMode {
        guard AppDistribution.supportsLidClosedAwake else {
            return .preventSleep
        }
        let storedValue = UserDefaults.standard.string(forKey: awakeModeKey)
        return KeepAwakeMode.persistedMode(from: storedValue)
    }

    private var lidClosedSafetyConfiguration: LidClosedSafetyConfiguration {
        LidClosedSafetyConfiguration()
    }

    private var lidClosedSafetyDecision: LidClosedSafetyPolicy.Decision {
#if APP_STORE
        return .allowed
#else
        return lidClosedSafetyConfiguration.decision(for: recentPowerReading)
#endif
    }

    private var requestedAwakeMode: KeepAwakeMode {
        guard selectedAwakeMode == .lidClosed,
              lidClosedSafetyDecision == .allowed else {
            return selectedAwakeMode == .lidClosed ? .preventSleep : selectedAwakeMode
        }
        return .lidClosed
    }

    private var effectiveAwakeMode: KeepAwakeMode {
#if !APP_STORE
        if requestedAwakeMode == .lidClosed, !lidClosedSleep.isActive { return .preventSleep }
#endif
        return requestedAwakeMode
    }

    private var agentTriggerConfiguration: AgentTriggerConfiguration {
        let defaults = UserDefaults.standard
        return AgentTriggerConfiguration(
            isEnabled: defaults.bool(forKey: CStatePreferenceKey.agentTriggerEnabled),
            whenAgentsStartCommand: defaults.string(forKey: CStatePreferenceKey.agentStartedTriggerCommand) ?? "",
            whenAgentsFinishCommand: defaults.string(forKey: CStatePreferenceKey.agentFinishedTriggerCommand) ?? ""
        )
    }

    private var codexActiveWindowSeconds: Int {
        min(
            max(
                UserDefaults.standard.integer(
                    forKey: CStatePreferenceKey.codexActiveWindowSeconds
                ),
                60
            ),
            15 * 60
        )
    }

    /// Agents at work, or a session started by hand, need an unlocked Mac. Then Blackout
    /// only turns the screen black and keeps the display on, because macOS locks the Mac
    /// some time after the display sleeps. The idle grace covers agent scans that miss
    /// an agent for a moment, which would otherwise let the display sleep.
    private var blackoutKeepsMacUnlocked: Bool {
        shouldKeepAwake && (
            agentAwakeRequested
                || (automaticAgentAwakeEnabled && agentIdleGraceActive)
                || (manualAwakeSession != nil && shouldKeepDisplayAwake)
        )
    }

    private var shouldKeepDisplayAwakeNow: Bool {
        guard !displaySleepOverride else { return displayPower.isDark && blackoutKeepsMacUnlocked }
        let manualDisplayAwake = manualAwakeSession != nil && shouldKeepDisplayAwake
        let agentDisplayAwake = automaticAgentAwakeEnabled && !detectedAgents.isEmpty
        return manualDisplayAwake || agentDisplayAwake
    }

    private var agentIdleGraceActive: Bool {
        AgentIdleGracePolicy.isActive(deadline: agentIdleGraceDeadline)
    }

    private var agentAwakeRequested: Bool {
        (automaticAgentAwakeEnabled || wakeDisplayWhenAgentsFinish)
            && !detectedAgents.isEmpty
    }

    private var shouldKeepAwake: Bool {
#if !APP_STORE
        guard !coolingThermalAbortSuppressesAwake else {
            return false
        }
#endif
        return AwakePolicy.shouldKeepAwake(
            manualSession: manualAwakeSession,
            automaticAgentAwakeEnabled: automaticAgentAwakeEnabled,
            wakeWhenAgentsFinishArmed: wakeDisplayWhenAgentsFinish,
            detectedAgents: detectedAgents,
            agentIdleGraceActive: agentIdleGraceActive,
            otherReasonActive: !otherAwakeReasons.isEmpty
        )
    }

    private func updateAgentIdleGrace(
        previousAgentCount: Int,
        currentAgentCount: Int
    ) {
        if currentAgentCount > 0 || !automaticAgentAwakeEnabled || manualAwakeSession != nil {
            clearAgentIdleGrace()
            return
        }

        guard let deadline = AgentIdleGracePolicy.deadline(
            previousAgentCount: previousAgentCount,
            currentAgentCount: currentAgentCount,
            automaticAgentAwakeEnabled: automaticAgentAwakeEnabled,
            hasManualSession: manualAwakeSession != nil
        ) else { return }

        scheduleAgentIdleGrace(deadline: deadline)
    }

    private func scheduleAgentIdleGrace(deadline: Date) {
        agentIdleGraceDeadline = deadline
        agentIdleGraceTimer?.invalidate()
        let timer = Timer(
            fireAt: deadline,
            interval: 0,
            target: self,
            selector: #selector(agentIdleGraceExpired),
            userInfo: nil,
            repeats: false
        )
        RunLoop.main.add(timer, forMode: .common)
        agentIdleGraceTimer = timer
    }

    private func clearAgentIdleGrace() {
        agentIdleGraceTimer?.invalidate()
        agentIdleGraceTimer = nil
        agentIdleGraceDeadline = nil
    }

    @objc private func agentIdleGraceExpired() {
        guard automaticAgentAwakeEnabled,
              manualAwakeSession == nil,
              otherAwakeReasons.isEmpty,
              detectedAgents.isEmpty else {
            clearAgentIdleGrace()
            reconcileAndUpdatePresentation()
            return
        }

        let anyInputEventType = CGEventType(rawValue: UInt32.max)!
        let userIdleSeconds = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: anyInputEventType
        )
        let remainingIdleDelay = AgentIdleGracePolicy.remainingUserIdleDelay(
            userIdleSeconds: userIdleSeconds
        )
        if remainingIdleDelay > 0 {
            scheduleAgentIdleGrace(
                deadline: Date().addingTimeInterval(remainingIdleDelay)
            )
            reconcileAndUpdatePresentation()
            return
        }

        clearAgentIdleGrace()
        reconcileAndUpdatePresentation()
        if companionBridgeEnabled {
            companionBridge.synchronize(force: true)
        }
        do {
            try RemoteEnergyController.sleepMac()
        } catch {
            NSLog("cState automatic sleep failed: %@", error.localizedDescription)
        }
    }

    private func updateStatusButton() {
        let appearance = StatusBarAppearance()
        let summary=menuSummary
        let statusIndicator:StatusBarIndicator = summary.hasAttention ? .attention : summary.isUncertain ? .statusUnknown : summary.onCall ? .onCall : .idle
        let adaptiveSymbol = summary.hasAttention ? "exclamationmark.circle.fill" : summary.isUncertain ? "questionmark.circle" : "waveform.path.ecg"
        let look=StatusButtonLook(isVisible:UserDefaults.standard.bool(forKey:CStatePreferenceKey.showsMenuBarIcon),appearance:appearance,indicator:statusIndicator,symbol:adaptiveSymbol,title:summary.title,
            toolTip:"cState: "+summary.title+"\n"+summary.connectionTitle+", "+summary.personalTitle)
        guard look != statusButtonLook else{return}
        statusButtonLook=look
        if statusItem.isVisible != look.isVisible {statusItem.isVisible=look.isVisible}
        let statusImage: NSImage?
        switch appearance.iconKind {
        case .logo, .logoColor:
            statusImage = StatusBarLogo.image(
                height: appearance.iconScale.logoHeight,
                dot: appearance.iconKind == .logoColor ? statusIndicator.dotColor?.nsColor : nil,
                description: "cState: "+summary.title
            )
        case .adaptive, .custom:
            let symbol = appearance.iconKind == .adaptive ? adaptiveSymbol : appearance.customStyle.previewSymbolName
            statusImage = NSImage(systemSymbolName: symbol, accessibilityDescription: "cState: "+summary.title)?
                .withSymbolConfiguration(appearance.iconScale.symbolConfiguration)
            statusImage?.isTemplate = true
        }
        // A dot beside the icon needs room. Otherwise Compact fits the icon, as most menu bar icons do,
        // and Wide keeps the square slot, which is as wide as the menu bar is tall.
        statusItem.length = appearance.showsStatusDot && statusIndicator.dotColor != nil
            ? NSStatusItem.variableLength
            : appearance.isWide ? NSStatusItem.squareLength : NSStatusItem.variableLength
        statusItem.button?.image = statusImage
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.attributedTitle = appearance.dotTitle(for: statusIndicator)
        statusItem.button?.toolTip=look.toolTip
    }

    private func updatePresentation() {
        CStateMacWidgetFeed.publish(keepAwake: manualAwakeSession != nil)
        updateStatusButton()
        guard menuIsOpen else { return }
        let presentation = awakePresentation
        stateItem.title = presentation.stateTitle
        stateItem.image = NSImage(
            systemSymbolName: presentation.symbolName,
            accessibilityDescription: presentation.accessibilityDescription
        )
        toggleItem.title = manualAwakeSession == nil
            ? "Keep This Mac Awake"
            : "Stop Keeping This Mac Awake"
        toggleItem.toolTip = effectiveAwakeMode == selectedAwakeMode
            ? "Uses \(selectedAwakeMode.menuTitle)"
            : (lidClosedSafetyDecision.message ?? "Uses \(effectiveAwakeMode.menuTitle)")
        toggleItem.image = NSImage(
            systemSymbolName: manualAwakeSession == nil
                ? "cup.and.saucer.fill"
                : "stop.circle",
            accessibilityDescription: toggleItem.title
        )
        awakeModeItem.title = effectiveAwakeMode == selectedAwakeMode
            ? "Awake Mode: \(selectedAwakeMode.shortTitle)"
            : "Awake Mode: Lid Closed, Paused"
        awakeModeItem.toolTip = effectiveAwakeMode == selectedAwakeMode
            ? selectedAwakeMode.toolTip
            : (lidClosedSafetyDecision.message ?? selectedAwakeMode.toolTip)
#if !APP_STORE
        let helperMessage = lidClosedSleep.setupMessage ?? lidClosedSleep.issue
        powerHelperSetupItem.isHidden = helperMessage == nil
        powerHelperSetupItem.title = PowerHelperClient().needsApproval
            ? "Approve Lid-Closed Mode in System Settings…"
            : (lidClosedSleep.setupMessage == nil ? "Retry Lid-Closed Mode" : "Set Up Lid-Closed Mode…")
        powerHelperSetupItem.toolTip = helperMessage
        if selectedAwakeMode == .lidClosed, let helperMessage {
            awakeModeItem.title = lidClosedSleep.setupMessage == nil
                ? "Awake Mode: Lid Closed, Unavailable" : "Awake Mode: Lid Closed, Needs Setup"
            awakeModeItem.toolTip = helperMessage
            toggleItem.toolTip = helperMessage
        }
#endif
        updateAwakeModeChecks()
        updateDurationChecks()
        updateAgentFinishActionPresentation()
    }

    private func statusBarIndicator(
        for presentationIndicator: StatusBarIndicator
    ) -> StatusBarIndicator {
        // A live automatic agent session is more useful than the manual-session
        // state when both are true: it answers why the Mac is being kept awake.
        if agentAwakeRequested && powerAssertions.isActive {
            return .agentsRunning
        }
        return presentationIndicator
    }

    private var awakePresentation: (
        symbolName: String,
        accessibilityDescription: String,
        toolTip: String,
        stateTitle: String,
        indicator: StatusBarIndicator
    ) {
        if lidClosedSleep.isRestoring {
            return (
                "arrow.clockwise",
                "cState is restoring normal lid sleep",
                "Restoring normal lid sleep…",
                "Restoring normal lid sleep…",
                .restoringLidSleep
            )
        }

        if wakeDisplayWhenAgentsFinish {
            if detectedAgents.isEmpty {
                return (
                    "exclamationmark.triangle",
                    "cState is still trying to wake the display",
                    "Display wake pending. Click for controls.",
                    "Display wake pending, \(selectedAwakeMode.stateTitle.lowercased())",
                    .unavailable
                )
            }

            let agentName = detectedAgents.count == 1
                ? detectedAgents[0].definition.name
                : "\(detectedAgents.count) agents"
            return (
                "moon.zzz.fill",
                "cState will wake the display when \(agentName) finishes",
                "Wake queued for \(agentName). Click for controls.",
                "Wake queued for \(agentName), \(selectedAwakeMode.stateTitle.lowercased())",
                .finishActionQueued
            )
        }

        if let manualAwakeSession {
            guard let remainingSeconds = manualAwakeSession.remainingSeconds() else {
                return (
                    "cup.and.saucer.fill",
                "cState keeping this Mac awake manually in \(effectiveAwakeMode.menuTitle) mode",
                "Awake manually, \(effectiveAwakeMode.stateTitle.lowercased()). Click for controls.",
                "Awake manually, \(effectiveAwakeMode.stateTitle.lowercased())",
                .manualSession
                )
            }

            let remainingText = AwakeTimeText.remaining(seconds: remainingSeconds)
            return (
                "timer",
                "cState keeping this Mac awake for \(remainingText) in \(effectiveAwakeMode.menuTitle) mode",
                "Awake, \(remainingText), \(effectiveAwakeMode.stateTitle.lowercased()). Click for controls.",
                "Awake, \(remainingText), \(effectiveAwakeMode.stateTitle.lowercased())",
                .timedManualSession
            )
        }

        if agentIdleGraceActive, let deadline = agentIdleGraceDeadline {
            let remaining = max(1, Int(ceil(deadline.timeIntervalSinceNow / 60)))
            return (
                "timer",
                "cState will return sleep control to macOS after the agent cooldown",
                "No agents, sleep resumes in \(remaining)m. Click for controls.",
                "No agents, sleep resumes in \(remaining)m",
                .agentCooldown
            )
        }

        if agentAwakeRequested && powerAssertions.isActive {
            let agentName = detectedAgents.count == 1
                ? detectedAgents[0].definition.name
                : "\(detectedAgents.count) agents"
            return (
                "terminal.fill",
                "cState keeping this Mac awake for \(agentName) in \(effectiveAwakeMode.menuTitle) mode",
                "Awake for \(agentName), \(effectiveAwakeMode.stateTitle.lowercased()). Click for controls.",
                "Awake for \(agentName), \(effectiveAwakeMode.stateTitle.lowercased())",
                .agentsRunning
            )
        }

        if powerAssertions.isActive, !otherAwakeReasons.isEmpty {
            let reason = otherAwakeReasons.contains(.monitor) ? "Monitor runs here" : "Plugged in"
            return (
                "cup.and.saucer.fill",
                "cState keeping this Mac awake. \(reason).",
                "Awake, \(reason.prefix(1).lowercased() + reason.dropFirst()), \(effectiveAwakeMode.stateTitle.lowercased()). Click for controls.",
                "Awake, \(reason.prefix(1).lowercased() + reason.dropFirst()), \(effectiveAwakeMode.stateTitle.lowercased())",
                .manualSession
            )
        }

        if agentAwakeRequested {
            return (
                "exclamationmark.triangle",
                "cState could not keep this Mac awake",
                "An agent is running, but the awake assertion is unavailable",
                "Agent detected, awake unavailable",
                .unavailable
            )
        }

        return (
            "cup.and.saucer",
            "cState inactive",
            "Sleep follows macOS settings. Click for controls.",
            "Sleep follows macOS settings",
            .idle
        )
    }

    private func updateDurationChecks() {
        let activeDuration = manualAwakeSession.map { $0.durationSeconds ?? 0 }
        for item in durationMenu.items {
            guard let seconds = item.representedObject as? Int else { continue }
            item.state = activeDuration == seconds ? .on : .off
        }
    }

    private func updateAwakeModeChecks() {
        for item in awakeModeItems {
            guard let rawValue = item.representedObject as? String else { continue }
            item.state = rawValue == selectedAwakeMode.rawValue ? .on : .off
        }
    }

    private func agentTitle(_ agent: DetectedAgent) -> String {
        "\(agent.definition.name), " + (agent.processCount == 1 ? "1 session" : "\(agent.processCount) sessions")
    }

    private func updateAgentPresentation() {
        guard menuIsOpen else { return }
        // The rows change only when their text does, so an open menu keeps its highlight.
        let agentTitles = detectedAgents.count > 1 ? detectedAgents.map(agentTitle) : []
        let agentRowsAreCurrent = agentItems.map(\.title) == agentTitles
        if !agentRowsAreCurrent {
            agentItems.forEach(aiMenu.removeItem)
            agentItems.removeAll()
        }

#if APP_STORE
        if !codexDirectoryAccess.isConnected {
            agentsHeaderItem.title = "Connect Codex…"
            agentsHeaderItem.image = NSImage(
                systemSymbolName: "folder.badge.plus",
                accessibilityDescription: "Connect the Codex folder"
            )
            agentsHeaderItem.isEnabled = true
            return
        }
        agentsHeaderItem.isEnabled = false
#endif

        let sessionCount = detectedAgents.reduce(0) { $0 + $1.processCount }
        if sessionCount == 0 {
#if APP_STORE
            agentsHeaderItem.title = "No Codex tasks running"
#else
            agentsHeaderItem.title = "No supported agents running"
#endif
            agentsHeaderItem.image = NSImage(
                systemSymbolName: "terminal",
                accessibilityDescription: "No supported agents running"
            )
            return
        }

        if detectedAgents.count == 1, let agent = detectedAgents.first {
            agentsHeaderItem.title = agentTitle(agent)
        } else {
            agentsHeaderItem.title = "\(detectedAgents.count) agents, \(sessionCount) sessions"
        }
        agentsHeaderItem.image = NSImage(
            systemSymbolName: "terminal.fill",
            accessibilityDescription: "\(sessionCount) agent sessions running"
        )

        guard detectedAgents.count > 1, !agentRowsAreCurrent else {
            return
        }

        guard let separatorIndex = aiMenu.items.firstIndex(of: agentsSeparator) else {
            return
        }

        for (offset, agent) in detectedAgents.enumerated() {
            let item = NSMenuItem(
                title: agentTitle(agent),
                action: nil,
                keyEquivalent: ""
            )
            item.isEnabled = false
            item.indentationLevel = 1
            item.image = NSImage(
                systemSymbolName: "circle.fill",
                accessibilityDescription: "\(agent.definition.name) running"
            )
            agentItems.append(item)
            aiMenu.insertItem(item, at: separatorIndex + offset)
        }
    }

    private func updateDisplayPresentation() {
        guard menuIsOpen else { return }
#if APP_STORE
        if wakeDisplayWhenAgentsFinish {
            sleepUntilAgentsFinishItem.title = "Cancel Wake When Codex Finishes"
            sleepUntilAgentsFinishItem.state = .on
            sleepUntilAgentsFinishItem.isEnabled = true
            sleepUntilAgentsFinishItem.image = NSImage(
                systemSymbolName: "moon.zzz.fill",
                accessibilityDescription: "Display wake queued"
            )
            sleepUntilAgentsFinishItem.toolTip = "The display will wake after every Codex task ends"
            return
        }

        sleepUntilAgentsFinishItem.title = "Wake Display When Codex Finishes"
        sleepUntilAgentsFinishItem.state = .off
        sleepUntilAgentsFinishItem.isEnabled = !detectedAgents.isEmpty
        sleepUntilAgentsFinishItem.image = NSImage(
            systemSymbolName: "sunrise",
            accessibilityDescription: "Wake the display when Codex finishes"
        )
        sleepUntilAgentsFinishItem.toolTip = detectedAgents.isEmpty
            ? "Available while a Codex task is running"
            : "Wake the display after every Codex task ends"
#else
        sleepDisplayItem.state = .off
        sleepDisplayItem.toolTip = blackoutKeepsMacUnlocked
            ? "Turn the screen black. The display stays on, so the Mac does not lock while agents work."
            : "Turn off the display. The Mac keeps running, and macOS locks it as usual."

        if wakeDisplayWhenAgentsFinish {
            sleepUntilAgentsFinishItem.title = "Cancel Wake When Agents Finish"
            sleepUntilAgentsFinishItem.state = .on
            sleepUntilAgentsFinishItem.isEnabled = true
            sleepUntilAgentsFinishItem.image = NSImage(
                systemSymbolName: "moon.zzz.fill",
                accessibilityDescription: "Wake queued"
            )
            sleepUntilAgentsFinishItem.toolTip = "The display will wake after every detected agent session ends"
            return
        }

        sleepUntilAgentsFinishItem.title = "Blackout Until Agents Finish"
        sleepUntilAgentsFinishItem.state = .off
        sleepUntilAgentsFinishItem.isEnabled = !detectedAgents.isEmpty
        sleepUntilAgentsFinishItem.image = NSImage(
            systemSymbolName: "moon.zzz",
            accessibilityDescription: "Blackout until agents finish"
        )
        sleepUntilAgentsFinishItem.toolTip = detectedAgents.isEmpty
            ? "Available while a supported agent is running"
            : "Turn the screen black and keep the Mac unlocked, then light the screen after every detected agent session ends"
#endif
    }

    private func updateSettingsPresentation() {
        guard menuIsOpen else { return }
        let defaults = UserDefaults.standard
        automaticAgentAwakeItem.state = automaticAgentAwakeEnabled ? .on : .off
        for item in awakeReasonItems { item.state = (item.representedObject as? String).flatMap(AwakeReason.init).map { defaults.bool(forKey: $0.key) } == true ? .on : .off }
        keepDisplayAwakeItem.state = shouldKeepDisplayAwake ? .on : .off
        activateOnLaunchItem.state = defaults.bool(forKey: activateOnLaunchKey) ? .on : .off
        saveHistoryItem.state = insightsRecorder.historyEnabled ? .on : .off
        deleteHistoryItem.isEnabled = insightsRecorder.storageBytes > 0

        let selectedDefault = defaults.integer(forKey: defaultDurationSecondsKey)
        for item in defaultDurationMenu.items {
            guard let seconds = item.representedObject as? Int else { continue }
            item.state = seconds == selectedDefault ? .on : .off
        }

#if APP_STORE
        let isCodexConnected = codexDirectoryAccess.isConnected
        codexFolderItem.title = "Change Codex Folder…"

        let hasCodexFolderItem = settingsMenu.items.contains { $0 === codexFolderItem }
        if isCodexConnected && !hasCodexFolderItem {
            settingsMenu.insertItem(codexFolderItem, at: 0)
            settingsMenu.insertItem(codexFolderSeparatorItem, at: 1)
        } else if !isCodexConnected && hasCodexFolderItem {
            settingsMenu.removeItem(codexFolderItem)
            settingsMenu.removeItem(codexFolderSeparatorItem)
        }
#endif
        updateLaunchAtLoginPresentation()
    }

    private func updateCompanionDiagnostics(_ diagnostics: CompanionSyncDiagnostics) {
        let title: String
        let symbol: String
        switch diagnostics.state {
        case .idle, .syncing:
            title = "iCloud Companion: Checking…"
            symbol = "icloud"
        case .off:
            title = "iCloud Companion: Off"
            symbol = "icloud.slash"
        case .unavailable:
            title = "iCloud Companion: Unavailable"
            symbol = "icloud.slash"
        case .succeeded:
            title = "iCloud Companion: Connected"
            symbol = "checkmark.icloud"
        case .failed:
            title = "iCloud Companion: Needs attention"
            symbol = "exclamationmark.icloud"
        }
        let toolTip = diagnostics.lastError
            ?? diagnostics.lastWarning
            ?? "CloudKit sync is pull-based while this Mac is awake."
        // The bridge reports each poll. Only a new state needs a new title and image.
        guard companionStatusItem.title != title || companionStatusItem.toolTip != toolTip else { return }
        companionStatusItem.title = title
        companionStatusItem.toolTip = toolTip
        companionStatusItem.image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: title
        )
    }

    private func startRefreshTimer() {
        let timer = Timer.scheduledTimer(
            timeInterval: 15,
            target: self,
            selector: #selector(refreshState),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = 3
        refreshTimer = timer
    }

    private func attemptQueuedDisplayWakeIfNeeded() {
        guard DisplayWakePolicy.shouldAttemptWake(
            isArmed: wakeDisplayWhenAgentsFinish,
            detectedAgents: detectedAgents
        ) else {
            return
        }

        do {
            try displayPower.wakeDisplay()
            wakeDisplayWhenAgentsFinish = false
            displaySleepOverride = false
        } catch {
            // Keep the one-shot mode armed so the next agent refresh can retry.
        }
    }

    /// A one-shot finish action gets a short confirmation window. Agent scans
    /// occasionally fluctuate while a harness is handing work to a child
    /// process, so the Mac must still be idle when the timer fires.
    private func updateQueuedAgentFinishAction(previousAgentCount: Int) {
        guard let action = queuedAgentFinishAction else { return }

        if !detectedAgents.isEmpty {
            queuedAgentFinishTimer?.invalidate()
            queuedAgentFinishTimer = nil
            if queuedAgentFinishObservedIdle {
                // A new job started during the safety window. Disarm rather
                // than carrying a destructive request into a later workload.
                clearQueuedAgentFinishAction()
                reconcileAndUpdatePresentation()
            }
            return
        }

        guard previousAgentCount > 0, queuedAgentFinishTimer == nil else { return }
        queuedAgentFinishObservedIdle = true
        queuedAgentFinishTimer = Timer.scheduledTimer(
            withTimeInterval: 15,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performQueuedAgentFinishActionIfStillIdle(action)
            }
        }
        reconcileAndUpdatePresentation()
    }

    private func performQueuedAgentFinishActionIfStillIdle(_ action: CompanionRemoteAction) {
        queuedAgentFinishTimer?.invalidate()
        queuedAgentFinishTimer = nil
        guard detectedAgents.isEmpty, queuedAgentFinishAction == action else { return }

        queuedAgentFinishAction = nil
        reconcileAndUpdatePresentation()
        if companionBridgeEnabled {
            companionBridge.synchronize(force: true)
        }

        do {
            switch action {
            case .sleepMacWhenAgentsFinish:
                try RemoteEnergyController.sleepMac()
            case .shutdownMacWhenAgentsFinish:
#if !APP_STORE
                // An app that stays open shows in the status of this Mac, and so on the phone.
                Task {
                    if await CStatePowerDown.shared.closeApps(for: .shutdownMac, force: false, forceQuit: []) == nil { CStatePowerDown.shared.leave(.shutdownMac) }
                }
#endif
            default:
                return
            }
        } catch {
            presentAssertionError(error)
        }
    }

    private func queueAgentFinishAction(_ action: CompanionRemoteAction) throws {
        guard action == .sleepMacWhenAgentsFinish || action == .shutdownMacWhenAgentsFinish else {
            return
        }
        guard !detectedAgents.isEmpty else {
            throw RemoteEnergyError.unavailable("Start this while at least one agent session is running.")
        }
        queuedAgentFinishTimer?.invalidate()
        queuedAgentFinishTimer = nil
        queuedAgentFinishObservedIdle = false
        queuedAgentFinishAction = action
        reconcileAndUpdatePresentation()
        if companionBridgeEnabled {
            companionBridge.synchronize(force: true)
        }
    }

    private func clearQueuedAgentFinishAction() {
        queuedAgentFinishTimer?.invalidate()
        queuedAgentFinishTimer = nil
        queuedAgentFinishObservedIdle = false
        queuedAgentFinishAction = nil
    }

    private func updateAgentFinishActionPresentation() {
        let hasRunningAgents = !detectedAgents.isEmpty
        let isSleepingQueued = queuedAgentFinishAction == .sleepMacWhenAgentsFinish
        sleepMacWhenAgentsFinishItem.title = isSleepingQueued
            ? "Cancel Sleep When Agents Finish"
            : "Sleep Mac When Agents Finish"
        sleepMacWhenAgentsFinishItem.state = isSleepingQueued ? .on : .off
        sleepMacWhenAgentsFinishItem.isEnabled = isSleepingQueued || hasRunningAgents
        sleepMacWhenAgentsFinishItem.toolTip = isSleepingQueued
            ? "Cancels the queued one-time Mac sleep action"
            : "Sleeps this Mac 15 seconds after all current agent sessions finish"

#if !APP_STORE
        let isShutdownQueued = queuedAgentFinishAction == .shutdownMacWhenAgentsFinish
        shutdownMacWhenAgentsFinishItem.title = isShutdownQueued
            ? "Cancel Shut Down When Agents Finish"
            : "Shut Down Mac When Agents Finish"
        shutdownMacWhenAgentsFinishItem.state = isShutdownQueued ? .on : .off
        shutdownMacWhenAgentsFinishItem.isEnabled = isShutdownQueued || hasRunningAgents
        shutdownMacWhenAgentsFinishItem.toolTip = isShutdownQueued
            ? "Cancels the queued one-time Mac shutdown action"
            : "Shuts down this Mac 15 seconds after all current agent sessions finish"
#endif
    }

    @objc private func sleepDisplayNow() {
        sleepDisplay(wakeWhenAgentsFinish: false)
    }

    /// Audio crackling hotfix. Restarts coreaudiod, which launchd relaunches at once.
    @objc private func fixAudioCrackling() {
        guard !audioRestartRunning else { return }
        audioRestartRunning = true
        let controller = audioRestart
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try controller.restartCoreAudio() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.audioRestartRunning = false
                if case .failure(let error) = result { self.presentAssertionError(error) }
            }
        }
    }

    /// SSH post-quantum hotfix. Checks first, asks, then edits ~/.ssh/config.
    @objc private func fixSSHPostQuantum() {
        guard !sshPostQuantumRunning else { return }
        sshPostQuantumRunning = true
        let hotfix = sshPostQuantum
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let current = Result { try hotfix.status() }
            DispatchQueue.main.async {
                guard let self else { return }
                switch current {
                case .failure(let error):
                    self.sshPostQuantumRunning = false
                    self.presentAssertionError(error)
                case .success(.enabled(let algorithm)):
                    self.sshPostQuantumRunning = false
                    self.showSSHPostQuantumResult("SSH already uses post-quantum key exchange", algorithm: algorithm)
                case .success(.disabled(let algorithm)):
                    let alert = NSAlert()
                    alert.messageText = "Use post-quantum key exchange for SSH?"
                    alert.informativeText = "ssh on this Mac prefers \(algorithm), which is not post-quantum. cState will add a KexAlgorithms line to the top of ~/.ssh/config. Older servers still connect with the classic algorithms."
                    alert.addButton(withTitle: "Update SSH Config")
                    alert.addButton(withTitle: "Cancel")
                    NSApp.activate(ignoringOtherApps: true)
                    guard alert.runModal() == .alertFirstButtonReturn else {
                        self.sshPostQuantumRunning = false
                        return
                    }
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        let result = Result { try hotfix.apply() }
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.sshPostQuantumRunning = false
                            switch result {
                            case .failure(let error): self.presentAssertionError(error)
                            case .success(.enabled(let algorithm)), .success(.disabled(let algorithm)):
                                self.showSSHPostQuantumResult("SSH now uses post-quantum key exchange", algorithm: algorithm)
                            }
                        }
                    }
                }
            }
        }
    }

    private func showSSHPostQuantumResult(_ title: String, algorithm: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "New SSH connections prefer \(algorithm). Servers without it fall back to classic key exchange."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func showPower() {
        openPane(.thisMac, returns: true)
        localWorkspaceModel.showsStorage = false
        localWorkspaceModel.showsNetwork = false
        localWorkspaceModel.showsPower = true
    }

    private func showStorage() {
        openPane(.thisMac, returns: true)
        localWorkspaceModel.showsPower = false
        localWorkspaceModel.showsNetwork = false
        localWorkspaceModel.showsStorage = true
    }
    @objc private func showNetwork() {
        openPane(.thisMac, returns: true)
        localWorkspaceModel.showsPower = false
        localWorkspaceModel.showsStorage = false
        localWorkspaceModel.showsNetwork = true
    }

    /// Opens the main window on one pane. With `returns`, the back button goes to the pane that was open, when the window was open.
    private func openPane(_ pane: CSMacPane, returns: Bool = false) {
        let wasOpen = monitorBotWindowController?.window?.isVisible == true
        showMonitorBot()
        // A window that just opened does not listen yet, so the page is set here too. The message also closes a form or the Go to panel.
        if returns && wasOpen { CSMacNavigation.main.visit(pane) } else { CSMacNavigation.main.go(pane) }
        DispatchQueue.main.async { NotificationCenter.default.post(name: CSMacCommands.go, object: pane.rawValue, userInfo: ["returns": returns && wasOpen]) }
    }

    /// What this Mac holds: chats, files and readings. The main window and the floating panel share it, so a mark in one shows in the other.
    private lazy var localWorkspaceModel:CStateLocalWorkspaceModel={
        let model=CStateLocalWorkspaceModel(operatorModel:operatorViewModel(),deviceProvider:{[weak self] in self?.localDeviceSnapshot})
        model.history=insightsModel
        if companionBridgeEnabled {model.cloudMacs=CStateCloudMacs()}
        #if !APP_STORE
        model.coolingHelpProvider={[weak self] in self?.coolingHelp}
        model.coolingReport={[weak self] in
            guard let self else {return nil}
            return CoolingDiagnosticReport.text(presentation:self.coolingCoordinator.presentation,thermalLevel:ProcessInfoThermalMonitor().currentLevel)
        }
        model.manageCoolingHelper={[weak self] in self?.manageCoolingHelper()}
        #endif
        return model
    }()

    @objc private func toggleFloatingPanel(){CStateFloatingPanel.shared.toggle()}

    @objc private func showMonitorBot(){
        if monitorBotWindowController==nil {
            let controller=MonitorBotWindowController(model:monitoringModel,local:localWorkspaceModel,settings:preferences.settings)
            if let monitorBotWindowFrame {controller.window?.setFrame(monitorBotWindowFrame,display:false)}
            controller.whenUnused{[weak self] frame in self?.monitorBotWindowFrame=frame;self?.monitorBotWindowController=nil}
            monitorBotWindowController=controller
        }
        monitorBotWindowController?.show()
    }

    private func operatorViewModel()->OperatorViewModel {
        if let sharedOperatorViewModel{return sharedOperatorViewModel}
            let coordinator = operatorCoordinator
            let viewModel = OperatorViewModel(
                snapshotProvider: { [weak self] in
                    self?.operatorWindowSnapshot ?? .empty
                },
                refreshAction: { [weak self] in
                    self?.requestOperatorRefresh(force: true)
                },
                setFavourite: { favourite, skillID in
                    try coordinator.setFavourite(favourite, skillID: skillID)
                },
                replaceTags: { tags, skillID in
                    try coordinator.replaceTags(tags, skillID: skillID)
                },
                recordUse: { event in
                    try coordinator.recordSkillUse(event)
                },
                setThreadWorkflowLane: { lane, threadID in
                    try coordinator.setThreadWorkflowLane(lane, threadID: threadID)
                },
                moveCodexThread: { threadID, sectionID in
                    try coordinator.moveCodexThread(threadID, toSectionID: sectionID)
                },
                actions: OperatorActionHandlers(
                    connectCodex: { [weak self] in self?.connectCodex() },
                    toggleManualAwake: { [weak self] in self?.toggleKeepAwake() },
                    chooseAwake: { [weak self] in self?.chooseAwake($0) },
                    sleepDisplay: { [weak self] in self?.sleepDisplayNow() },
                    toggleAgentAwake: { [weak self] in self?.toggleAutomaticAgentAwake() },
                    toggleWakeWhenFinished: { [weak self] in
#if APP_STORE
                        self?.toggleWakeWhenAgentsFinish()
#else
                        self?.sleepUntilAgentsFinish()
#endif
                    },
                    toggleSleepWhenFinished: { [weak self] in self?.toggleSleepMacWhenAgentsFinish() },
                    toggleShutdownWhenFinished: { [weak self] in
#if APP_STORE
                        NSSound.beep()
#else
                        self?.toggleShutdownMacWhenAgentsFinish()
#endif
                    },
                    toggleKeepDisplayAwake: { [weak self] in
                        guard let self else { return }
                        UserDefaults.standard.set(!self.shouldKeepDisplayAwake, forKey: keepDisplayAwakeKey)
                        self.reconcileAndUpdatePresentation()
                    },
                    setAwakeMode: { [weak self] rawValue in
                        guard let self, KeepAwakeMode(rawValue: rawValue) != nil else { return }
                        UserDefaults.standard.set(rawValue, forKey: awakeModeKey)
                        self.reconcileAndUpdatePresentation()
                    },
                    setCoolingProfile: { [weak self] rawValue in
#if APP_STORE
                        _ = rawValue
                        NSSound.beep()
#else
                        let item = NSMenuItem()
                        item.representedObject = rawValue
                        self?.selectCoolingProfile(item)
#endif
                    },
                    toggleAgentTriggers: { [weak self] in
                        guard let self else { return }
                        var configuration = self.agentTriggerConfiguration
                        configuration.isEnabled.toggle()
                        self.applyPreferencesMutation(.agentTriggers(configuration))
                    },
                    toggleHistory: { [weak self] in self?.toggleHistorySaving() },
                    showSettings: { [weak self] in self?.showPreferences() }
                )
            )
        sharedOperatorViewModel=viewModel
        return viewModel
    }

    private var operatorWindowSnapshot: OperatorWindowSnapshot {
        return OperatorWindowSnapshot(
            refreshedAt: lastOperatorRefreshResult?.refreshedAt,
            adapterSnapshots: lastOperatorRefreshResult?.adapters ?? [],
            sessions: operatorCoordinator.sessions(),
            codexThreads: lastOperatorRefreshResult?.boardThreads ?? earlyBoardThreads,
            threadWorkflowLanes: operatorCoordinator.threadWorkflowLanes(),
            skills: operatorCoordinator.skills(),
            machine: localMachineSnapshot,
            automations: OperatorAutomationSnapshot(
                keepsAwakeForAgents: automaticAgentAwakeEnabled,
                wakeDisplayWhenFinished: wakeDisplayWhenAgentsFinish,
                finishAction: queuedAgentFinishAction?.rawValue,
                activeAgentCount: detectedAgents.count,
                activeSessionCount: detectedAgents.reduce(0) { $0 + $1.processCount },
                agentNames: detectedAgents.map(\.definition.name).sorted(),
                triggersEnabled: agentTriggerConfiguration.isEnabled,
                historyEnabled: insightsRecorder.historyEnabled
            ),
            persistenceError: lastOperatorRefreshResult?.persistenceError
        )
    }

    private var localMachineSnapshot:OperatorMachineSnapshot {
        let reading = IOKitPowerTelemetryProvider().read()
        let cooling = companionCoolingStatus()
        let thermalState: String = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        return OperatorMachineSnapshot(
                name: MacName.current ?? "This Mac",
                batteryPercent: reading.batteryPercent,
                powerSource: reading.source.title,
                estimatedWatts: reading.watts,
                isCharging: reading.isCharging,
                chargingWatts: reading.chargingWatts,
                thermalState: thermalState,
                temperatureCelsius: cooling?.temperatureCelsius,
                isKeepingAwake: powerAssertions.isActive || lidClosedSleep.isActive,
                keepsDisplayAwake: shouldKeepDisplayAwakeNow,
                keepDisplayAwakePreference: shouldKeepDisplayAwake,
                awakeMode: effectiveAwakeMode.menuTitle,
                awakeModeRaw: effectiveAwakeMode.rawValue,
                displayAsleep: displaySleepOverride,
                coolingProfile: cooling?.profile,
                availableCoolingProfiles: cooling?.availableProfiles ?? [],
                coolingState: cooling?.state,
                coolingMessage: cooling?.message,
                fanCount: cooling?.fans.count ?? 0,
                activeFanRPM: cooling?.fans.map(\.actualRPM).max().map { Int($0.rounded()) },
                lidSafetyMessage: lidClosedSafetyDecision.message ?? "Lid-closed mode is ready",
                manualSessionEndsAt: manualAwakeSession?.endDate,
                awake: awakeStatus
            )
    }

    private var localDeviceSnapshot:CStateDeviceSnapshot {
        let cooling=companionCoolingStatus()
        return CStateDeviceSnapshot(machine:localMachineSnapshot,load:systemLoadSampler.sample(),fans:cooling?.fans ?? [],sensors:cooling?.sensors ?? [],storage:CSMacTracking.shared.isOn(.storage) ? CStateStorageSnapshot.read():nil,sampledAt:Date(),processorCount:ProcessInfo.processInfo.processorCount,uptime:ProcessInfo.processInfo.systemUptime)
    }

    /// Settings is one page of the main window. The menu, the menu bar and Command-comma all open it.
    @objc private func showPreferences() { openPane(.settings) }

    private lazy var preferences = CStatePreferences(
        snapshotProvider: { [weak self] in
            self?.preferencesSnapshot ?? .empty
        },
        apply: { [weak self] mutation in
            self?.applyPreferencesMutation(mutation)
        },
        detection: { [weak self] in
            guard let self else { return .empty }
            return AgentDetectionSnapshot(scannedAt: self.lastAgentScanAt, agents: self.detectedAgents, codexSessionCount: self.lastCodexSessionCount)
        },
        scanAgents: { [weak self] in self?.requestAgentScan() },
        showCooling: { [weak self] in self?.showCoolingInThisMac() },
        showDevices: { [weak self] in self?.openPane(.devices) }
    )

    private var preferencesSnapshot: CStatePreferencesSnapshot {
        let defaults = UserDefaults.standard
#if APP_STORE
        let coolingDescription: String? = nil
        let aggressiveComfortTargetCelsius: Double? = nil
        let aggressiveLaunchBoostDemand: Double? = nil
#else
        let coolingDescription = coolingCoordinator.presentation.message
            ?? coolingCoordinator.presentation.effectiveTitle
        let aggressiveCooling = AggressiveCoolingConfiguration(defaults: defaults)
        let aggressiveComfortTargetCelsius: Double? = aggressiveCooling.comfortTargetCelsius
        let aggressiveLaunchBoostDemand: Double? = aggressiveCooling.launchBoostDemand
#endif
        return CStatePreferencesSnapshot(
            keepDisplayAwake: shouldKeepDisplayAwake,
            activateOnLaunch: defaults.bool(forKey: activateOnLaunchKey),
            defaultDurationSeconds: defaults.integer(forKey: defaultDurationSecondsKey),
            automaticAgentAwake: automaticAgentAwakeEnabled,
            launchAtLoginTitle: launchAtLoginPreferencesTitle,
            historyEnabled: insightsRecorder.historyEnabled,
            companionStatus: companionStatusItem.title,
            isDirectBuild: AppDistribution.supportsLidClosedAwake,
            lidClosedMinimumBatteryPercent: lidClosedSafetyConfiguration.minimumBatteryPercent,
            lidClosedRequiresExternalPower: lidClosedSafetyConfiguration.requiresExternalPower,
            lidClosedSafetyMessage: lidClosedSafetyDecision.message,
            lidClosedDiagnostics: lidClosedSleep.diagnosticReport,
            agentTriggers: agentTriggerConfiguration,
            codexActiveWindowSeconds: codexActiveWindowSeconds,
            coolingDescription: coolingDescription,
            aggressiveComfortTargetCelsius: aggressiveComfortTargetCelsius,
            aggressiveLaunchBoostDemand: aggressiveLaunchBoostDemand,
            statusBarAppearance: StatusBarAppearance(defaults: defaults),
            showsDockIcon: defaults.bool(forKey: showsDockIconKey),
            showsMenuBarIcon: defaults.bool(forKey:CStatePreferenceKey.showsMenuBarIcon),
            remoteWorkSharingEnabled: defaults.bool(forKey: CStatePreferenceKey.remoteWorkSharingEnabled),
            remoteWorkTitlesEnabled: defaults.bool(forKey: CStatePreferenceKey.remoteWorkTitlesEnabled),
            remoteWorkProjectNamesEnabled: defaults.bool(
                forKey: CStatePreferenceKey.remoteWorkProjectNamesEnabled
            ),
            companionOperatorSharingEnabled: defaults.bool(forKey: CompanionOperatorProjection.sharingKey)
        )
    }

    private var launchAtLoginPreferencesTitle: String {
        switch AppServiceStatus.mainApp.status {
        case .enabled: "Disable Launch at Login"
        case .requiresApproval: "Finish Launch at Login Setup…"
        default: "Enable Launch at Login"
        }
    }

    private func applyPreferencesMutation(_ mutation: CStatePreferencesMutation) {
        let defaults = UserDefaults.standard
        switch mutation {
        case .companionOperatorSharingEnabled(let enabled):
            defaults.set(enabled, forKey: CompanionOperatorProjection.sharingKey)
            companionBridge.publishStatusChange()
        case .keepDisplayAwake(let enabled):
            defaults.set(enabled, forKey: keepDisplayAwakeKey)
        case .activateOnLaunch(let enabled):
            defaults.set(enabled, forKey: activateOnLaunchKey)
        case .defaultDuration(let seconds):
            defaults.set(seconds, forKey: defaultDurationSecondsKey)
        case .automaticAgentAwake(let enabled):
            defaults.set(enabled, forKey: automaticAgentAwakeKey)
            if !enabled { clearAgentIdleGrace() }
        case .historyEnabled(let enabled):
            insightsRecorder.setHistoryEnabled(enabled)
        case .launchAtLogin:
            toggleLaunchAtLogin()
            return
        case .lidClosedMinimumBatteryPercent(let percent):
            defaults.set(min(max(percent, 1), 50), forKey: CStatePreferenceKey.lidClosedMinimumBatteryPercent)
        case .lidClosedRequiresExternalPower(let required):
            defaults.set(required, forKey: CStatePreferenceKey.lidClosedRequiresExternalPower)
        case .agentTriggers(let configuration):
            defaults.set(configuration.isEnabled, forKey: CStatePreferenceKey.agentTriggerEnabled)
            defaults.set(configuration.whenAgentsStartCommand, forKey: CStatePreferenceKey.agentStartedTriggerCommand)
            defaults.set(configuration.whenAgentsFinishCommand, forKey: CStatePreferenceKey.agentFinishedTriggerCommand)
        case .codexActiveWindowSeconds(let seconds):
            defaults.set(min(max(seconds, 60), 15 * 60), forKey: CStatePreferenceKey.codexActiveWindowSeconds)
            // The tracker captures its window when first used. Recreate it so
            // Settings changes apply to the next scan without relaunching.
            agentTracker = {
                let tracker = CodexSessionTracker(activeFileWindow: TimeInterval(codexActiveWindowSeconds))
#if APP_STORE
                let access = codexDirectoryAccess
                return AgentTracker(codexSessionTracker: tracker, codexSessionsDirectory: { access.sessionsDirectory })
#else
                return AgentTracker(codexSessionTracker: tracker)
#endif
            }()
        case .statusBarIconKind(let kind):
            defaults.set(kind.rawValue, forKey: CStatePreferenceKey.statusBarIconKind)
            updatePresentation()
            return
        case .statusBarIconWide(let wide):
            defaults.set(wide, forKey: CStatePreferenceKey.statusBarIconWide)
            updatePresentation()
            return
        case .statusBarIconStyle(let style):
            defaults.set(style.rawValue, forKey: CStatePreferenceKey.statusBarIconStyle)
            updatePresentation()
            return
        case .statusBarIconScale(let scale):
            defaults.set(scale.rawValue, forKey: CStatePreferenceKey.statusBarIconScale)
            updatePresentation()
            return
        case .showsColoredStatusDots(let enabled):
            defaults.set(enabled, forKey: CStatePreferenceKey.showsColoredStatusDots)
            updatePresentation()
            return
        case .statusBarDotEmphasis(let emphasis):
            defaults.set(emphasis.rawValue, forKey: CStatePreferenceKey.statusBarDotEmphasis)
            updatePresentation()
            return
        case .showsMenuBarIcon(let enabled):
            defaults.set(enabled,forKey:CStatePreferenceKey.showsMenuBarIcon)
            statusItem.isVisible=enabled
            return
        case .showsDockIcon(let enabled):
            defaults.set(enabled, forKey: showsDockIconKey)
            defaults.set((enabled ? CStateDockMode.always : .whileOpen).rawValue, forKey: CStateDockMode.key)
            CStateDock.apply()
            return
        case .remoteWorkSharingEnabled(let enabled):
            defaults.set(enabled, forKey: CStatePreferenceKey.remoteWorkSharingEnabled)
            companionBridge.publishStatusChange()
        case .remoteWorkTitlesEnabled(let enabled):
            defaults.set(enabled, forKey: CStatePreferenceKey.remoteWorkTitlesEnabled)
            companionBridge.publishStatusChange()
        case .remoteWorkProjectNamesEnabled(let enabled):
            defaults.set(enabled, forKey: CStatePreferenceKey.remoteWorkProjectNamesEnabled)
            companionBridge.publishStatusChange()
        case .aggressiveComfortTarget(let celsius):
#if !APP_STORE
            defaults.set(
                AggressiveCoolingConfiguration(
                    comfortTargetCelsius: celsius,
                    launchBoostDemand: AggressiveCoolingConfiguration(defaults: defaults).launchBoostDemand
                ).comfortTargetCelsius,
                forKey: AggressiveCoolingConfiguration.comfortTargetDefaultsKey
            )
#else
            _ = celsius
#endif
        case .aggressiveLaunchBoost(let demand):
#if !APP_STORE
            defaults.set(
                AggressiveCoolingConfiguration(
                    comfortTargetCelsius: AggressiveCoolingConfiguration(defaults: defaults).comfortTargetCelsius,
                    launchBoostDemand: demand
                ).launchBoostDemand,
                forKey: AggressiveCoolingConfiguration.launchBoostDefaultsKey
            )
#else
            _ = demand
#endif
        }
        _ = reconcilePowerAssertion(forceRestart: true)
        reconcileAndUpdatePresentation()
        companionBridge.publishStatusChange()
    }

    @objc private func showCoolingInThisMac() {
        localWorkspaceModel.showsPower = false
        localWorkspaceModel.showsStorage = false
        localWorkspaceModel.showsNetwork = false
        openPane(.thisMac)
        localWorkspaceModel.showsCooling = true
    }

    @objc private func toggleHistorySaving() {
        insightsRecorder.setHistoryEnabled(!insightsRecorder.historyEnabled)
        updateSettingsPresentation()
    }

    @objc private func deleteHistory() {
        let alert = NSAlert()
        alert.messageText = "Delete local history?"
        alert.informativeText = "Energy buckets and agent activity intervals will be removed from this Mac."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try insightsRecorder.deleteHistory()
            updateSettingsPresentation()
        } catch {
            presentAssertionError(error)
        }
    }

#if APP_STORE
    @objc private func toggleWakeWhenAgentsFinish() {
        if wakeDisplayWhenAgentsFinish {
            wakeDisplayWhenAgentsFinish = false
            _ = reconcilePowerAssertion()
            reconcileAndUpdatePresentation()
            return
        }

        guard !detectedAgents.isEmpty else {
            NSSound.beep()
            return
        }

        wakeDisplayWhenAgentsFinish = true
        if let error = reconcilePowerAssertion() {
            wakeDisplayWhenAgentsFinish = false
            presentAssertionError(error)
        }
        reconcileAndUpdatePresentation()
    }
#else
    @objc private func sleepUntilAgentsFinish() {
        if wakeDisplayWhenAgentsFinish {
            wakeDisplayWhenAgentsFinish = false
            displaySleepOverride = false
            _ = reconcilePowerAssertion()
            updatePresentation()
            updateDisplayPresentation()
            return
        }

        guard !detectedAgents.isEmpty else {
            NSSound.beep()
            return
        }
        sleepDisplay(wakeWhenAgentsFinish: true)
    }
#endif

    @objc private func toggleSleepMacWhenAgentsFinish() {
        if queuedAgentFinishAction == .sleepMacWhenAgentsFinish {
            clearQueuedAgentFinishAction()
            reconcileAndUpdatePresentation()
            return
        }
        do {
            try queueAgentFinishAction(.sleepMacWhenAgentsFinish)
        } catch {
            NSSound.beep()
        }
    }

#if !APP_STORE
    @objc private func toggleShutdownMacWhenAgentsFinish() {
        if queuedAgentFinishAction == .shutdownMacWhenAgentsFinish {
            clearQueuedAgentFinishAction()
            reconcileAndUpdatePresentation()
            return
        }

        guard !detectedAgents.isEmpty else {
            NSSound.beep()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Shut down when agents finish?"
        alert.informativeText = "cState will wait for the current agent sessions to finish, verify they stay idle for 15 seconds, then shut down this Mac."
        alert.addButton(withTitle: "Queue Shutdown")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try queueAgentFinishAction(.shutdownMacWhenAgentsFinish)
        } catch {
            presentAssertionError(error)
        }
    }
#endif

    private func sleepDisplay(wakeWhenAgentsFinish: Bool) {
        do {
            try blackOut(wakeWhenAgentsFinish: wakeWhenAgentsFinish)
        } catch {
            presentAssertionError(error)
        }
        updatePresentation()
        updateDisplayPresentation()
    }

    /// With agents at work the screen turns black and the Mac stays unlocked.
    /// Otherwise the display sleeps, and macOS locks the Mac as usual.
    private func blackOut(wakeWhenAgentsFinish: Bool) throws {
        let previousWakeState = wakeDisplayWhenAgentsFinish
        let previousDisplaySleepOverride = displaySleepOverride
        let undo = { [self] in
            wakeDisplayWhenAgentsFinish = previousWakeState
            displaySleepOverride = previousDisplaySleepOverride
            _ = reconcilePowerAssertion(forceRestart: true)
        }

        wakeDisplayWhenAgentsFinish = wakeWhenAgentsFinish

        // Darken first, so the display assertion is never let go on the way. If macOS
        // refuses to darken, the display sleeps as before.
        if blackoutKeepsMacUnlocked, (try? displayPower.darkenDisplays()) != nil {
            displaySleepOverride = true
            if let error = reconcilePowerAssertion() {
                undo()
                throw error
            }
            return
        }

        displaySleepOverride = true
        if let error = reconcilePowerAssertion(forceRestart: true) {
            undo()
            throw error
        }
        do {
            try displayPower.sleepDisplay()
        } catch {
            undo()
            throw error
        }
    }

    @objc private func toggleKeepAwake() {
        if manualAwakeSession == nil {
            startKeepingAwake(durationSeconds: defaultDurationSeconds)
        } else {
            stopKeepingAwake()
        }
    }

    @objc private func startPresetDuration(_ sender: NSMenuItem) {
        guard let storedSeconds = sender.representedObject as? Int else { return }
        let durationSeconds = storedSeconds == 0 ? nil : storedSeconds
        startKeepingAwake(durationSeconds: durationSeconds)
    }

    @objc private func startCustomDuration() {
        guard let durationSeconds = requestCustomDuration() else { return }
        startKeepingAwake(durationSeconds: durationSeconds)
    }

    @discardableResult
    private func startKeepingAwake(durationSeconds: Int?) -> Bool {
#if !APP_STORE
        coolingThermalAbortSuppressesAwake = false
#endif
        expiryTimer?.invalidate()
        clearAgentIdleGrace()

        let session = AwakeSession(startedAt: Date(), durationSeconds: durationSeconds)
        manualAwakeSession = session

        if let error = reconcilePowerAssertion() {
            manualAwakeSession = nil
            presentAssertionError(error)
            updatePresentation()
#if !APP_STORE
            synchronizeCoolingOwnership()
#endif
            return false
        }

        if let endDate = session.endDate {
            let timer = Timer(
                fireAt: endDate,
                interval: 0,
                target: self,
                selector: #selector(awakeSessionExpired),
                userInfo: nil,
                repeats: false
            )
            RunLoop.main.add(timer, forMode: .common)
            expiryTimer = timer
        }

        updatePresentation()
#if !APP_STORE
        synchronizeCoolingOwnership()
#endif
        return true
    }

    private func stopKeepingAwake() {
        clearManualAwakeSession()
        if let error = reconcilePowerAssertion() {
            presentAssertionError(error)
        }
        updatePresentation()
#if !APP_STORE
        synchronizeCoolingOwnership()
#endif
    }

    private func clearManualAwakeSession() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        manualAwakeSession = nil
    }

    @objc private func awakeSessionExpired() {
        stopKeepingAwake()
    }

    @discardableResult
    private func reconcilePowerAssertion(forceRestart: Bool = false) -> Error? {
        // Every path that ends Blackout clears the override; the screen comes back here.
        if displayPower.isDark && !displaySleepOverride {
            displayPower.restoreDisplays()
        }
        guard shouldKeepAwake else {
            powerAssertions.stop()
            do {
                try lidClosedSleep.stop(waitForRestoration: false)
                return nil
            } catch {
                return error
            }
        }

        do {
            switch requestedAwakeMode {
            case .preventSleep:
                try lidClosedSleep.stop(waitForRestoration: false)
            case .lidClosed:
                try lidClosedSleep.start()
            }
        } catch {
            return error
        }

        if powerAssertions.isActive,
           powerAssertions.isKeepingDisplayAwake == shouldKeepDisplayAwakeNow,
           !forceRestart {
            return nil
        }

        do {
            try powerAssertions.start(keepDisplayAwake: shouldKeepDisplayAwakeNow)
            return nil
        } catch {
            powerAssertions.stop()
            if selectedAwakeMode == .lidClosed {
                try? lidClosedSleep.stop(waitForRestoration: false)
            }
            return error
        }
    }

    @objc private func selectAwakeMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = KeepAwakeMode(rawValue: rawValue),
              mode != selectedAwakeMode else {
            return
        }
        guard mode != .lidClosed || AppDistribution.supportsLidClosedAwake else {
            NSSound.beep()
            return
        }

        let defaults = UserDefaults.standard
        let previousMode = selectedAwakeMode
        defaults.set(mode.rawValue, forKey: awakeModeKey)

        if shouldKeepAwake,
           let error = reconcilePowerAssertion(forceRestart: true) {
            defaults.set(previousMode.rawValue, forKey: awakeModeKey)
            _ = reconcilePowerAssertion(forceRestart: true)
            presentAssertionError(error)
        }

        updatePresentation()
        updateSettingsPresentation()
    }

    @objc private func toggleAutomaticAgentAwake() {
        let defaults = UserDefaults.standard
        let previousValue = automaticAgentAwakeEnabled
        defaults.set(!previousValue, forKey: automaticAgentAwakeKey)
        if previousValue {
            clearAgentIdleGrace()
        }
#if !APP_STORE
        if !previousValue {
            coolingThermalAbortSuppressesAwake = false
        }
#endif

        if let error = reconcilePowerAssertion() {
            defaults.set(previousValue, forKey: automaticAgentAwakeKey)
            _ = reconcilePowerAssertion()
            presentAssertionError(error)
        }

        updatePresentation()
        updateSettingsPresentation()
#if !APP_STORE
        synchronizeCoolingOwnership()
#endif
    }

#if !APP_STORE
    private func synchronizeCoolingOwnership() {
        let agentsOnly = UserDefaults.standard.bool(
            forKey: coolingAgentsOnlyKey
        )
        coolingCoordinator.updateControlEnabled(
            !agentsOnly || !detectedAgents.isEmpty
        )
    }

    private func configureCoolingCoordinator() {
        // The menu, the pages of this Mac and the floating panel show the fans.
        coolingCoordinator.isWatched = { [weak self] in self?.menuIsOpen == true || CSMacStats.shared.isLive }
        coolingCoordinator.onChange = { [weak self] presentation in
            DispatchQueue.main.async {
                guard let self else { return }
                self.updateCoolingPresentation()
                if presentation.hasActiveLease
                    || (!presentation.controlEnabled && presentation.failureReason == nil) {
                    self.coolingProfileRequestPending = false
                }
            }
        }
        coolingCoordinator.onFailure = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.coolingProfileRequestPending else { return }
                self.coolingProfileRequestPending = false
                // The Cooling section says why, so there is no alert on top.
                self.showCoolingInThisMac()
            }
        }
        coolingCoordinator.onProfileApplicationChange = { [weak self] in
            DispatchQueue.main.async {
                // Profile transitions are actionable state, not telemetry.
                // Send them immediately so iPhone feedback does not wait for
                // the normal 15-second status/history cycle.
                self?.companionBridge.publishStatusChange()
            }
        }
        coolingCoordinator.onThermalAbort = { [weak self] reason in
            DispatchQueue.main.async {
                self?.handleCoolingThermalAbort(reason)
            }
        }
    }

    private func updateCoolingPresentation() {
        guard menuIsOpen else { return }
        let presentation = coolingCoordinator.presentation
        let profile = presentation.selectedProfile

        coolingItem.title = "Cooling: \(presentation.effectiveTitle)"
        coolingItem.image = NSImage(
            systemSymbolName: presentation.hasActiveLease
                ? "fan.fill"
                : "fan",
            accessibilityDescription: "Cooling controls"
        )
        coolingStatusItem.title = coolingStatusTitle(presentation)
        coolingStatusItem.toolTip = presentation.failureReason
        coolingItem.toolTip = presentation.failureReason
        coolingStatusItem.image = NSImage(
            systemSymbolName: coolingStatusSymbol(presentation),
            accessibilityDescription: coolingStatusItem.title
        )
        coolingAgentsOnlyItem.state = UserDefaults.standard.bool(
            forKey: coolingAgentsOnlyKey
        ) ? .on : .off

        for item in coolingProfileItems {
            guard let rawValue = item.representedObject as? String,
                  let itemProfile = CoolingProfile(rawValue: rawValue)
            else {
                continue
            }
            item.state = itemProfile != profile ? .off
                : (profile == .systemControl || presentation.hasActiveLease ? .on : .mixed)
            // Failed choices remain actionable so selecting one explains the cause.
            item.isEnabled = true
            item.toolTip = itemProfile == profile && item.state == .mixed
                ? "Selected, but not active. \(presentation.failureReason ?? "Waiting for agents.")"
                : nil
        }

        coolingHelperItem.title = switch presentation.registrationState {
        case .requiresSignedBuild:
            "Signed Build Required…"
        // macOS reports notFound for a helper that was never registered.
        case .notRegistered, .notFound:
            "Install Cooling Helper…"
        case .requiresApproval:
            "Allow Cooling Helper…"
        case .enabled:
            "Cooling Helper Settings…"
        }
        coolingDetailsItem.isEnabled = true
    }

    private func coolingStatusTitle(
        _ presentation: CoolingPresentationSnapshot
    ) -> String {
        guard let snapshot = presentation.helperSnapshot else {
            return switch presentation.registrationState {
            case .requiresSignedBuild:
                "Signed Build Required"
            case .notRegistered, .notFound:
                "Helper Not Installed"
            case .requiresApproval:
                "Approval Needed"
            case .enabled:
                "Connecting…"
            }
        }

        let temperature = snapshot.optionalAggregateTemperatureCelsius.map {
            ", \(Int($0.rounded()))°"
        } ?? ""
        return switch snapshot.state {
        case .systemControl:
            "System Control\(temperature)"
        case .cooling:
            "\(presentation.selectedProfile.menuTitle)\(temperature)"
        case .monitoringOnly:
            "Monitoring Only\(temperature)"
        case .unsupported:
            "No Supported Fans"
        case .externalControllerConflict:
            "Set by Another App\(temperature)"
        case .unavailable:
            "Cooling Failed, Details…"
        case .restoreFailed:
            "Restoration Needs Attention"
        }
    }

    private func coolingStatusSymbol(
        _ presentation: CoolingPresentationSnapshot
    ) -> String {
        guard let state = presentation.helperSnapshot?.state else {
            return switch presentation.registrationState {
            case .requiresSignedBuild:
                "lock"
            case .notRegistered, .requiresApproval, .enabled, .notFound:
                "fan"
            }
        }
        return switch state {
        case .cooling:
            "fan.fill"
        case .restoreFailed:
            "exclamationmark.triangle"
        case .systemControl, .externalControllerConflict, .monitoringOnly, .unsupported, .unavailable:
            "fan"
        }
    }

    private func coolingSymbol(for profile: CoolingProfile) -> String {
        switch profile {
        case .systemControl:
            return "apple.logo"
        case .aggressive:
            return "fan"
        case .maximum:
            return "fan.fill"
        }
    }

    @objc private func selectCoolingProfile(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let profile = CoolingProfile(rawValue: rawValue)
        else {
            return
        }

        if profile != .systemControl,
           fanHelperClient.registrationState == .requiresSignedBuild {
            presentAssertionError(
                FanHelperClientError.requiresSignedBuild
            )
            return
        }

        coolingProfileRequestPending = profile != .systemControl
            && fanHelperClient.registrationState == .enabled
        coolingCoordinator.selectProfile(profile)
        guard profile != .systemControl else {
            coolingThermalAbortSuppressesAwake = false
            reconcileAndUpdatePresentation()
            return
        }

        switch fanHelperClient.registrationState {
        case .requiresSignedBuild:
            presentAssertionError(
                FanHelperClientError.requiresSignedBuild
            )
        case .notRegistered, .notFound:
            installCoolingHelper()
        case .requiresApproval:
            fanHelperClient.openLoginItemsSettings()
        case .enabled:
            coolingCoordinator.refreshStatus()
        }
        updateCoolingPresentation()
    }

    @objc private func toggleCoolingAgentsOnly() {
        let defaults = UserDefaults.standard
        defaults.set(
            !defaults.bool(forKey: coolingAgentsOnlyKey),
            forKey: coolingAgentsOnlyKey
        )
        synchronizeCoolingOwnership()
        updateCoolingPresentation()
    }

    @objc private func manageCoolingHelper() {
        switch fanHelperClient.registrationState {
        case .requiresSignedBuild:
            presentAssertionError(
                FanHelperClientError.requiresSignedBuild
            )
        case .notRegistered, .notFound:
            installCoolingHelper()
        case .requiresApproval:
            fanHelperClient.openLoginItemsSettings()
        case .enabled:
            let alert = NSAlert()
            alert.messageText = "Cooling Helper"
            alert.informativeText =
                "The helper is enabled and restores macOS control whenever "
                + "its cooling lease ends."
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Remove Helper")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                fanHelperClient.openLoginItemsSettings()
            case .alertSecondButtonReturn:
                fanHelperClient.unregister { [weak self] error in
                    DispatchQueue.main.async {
                        if let error {
                            self?.presentAssertionError(error)
                        }
                        self?.coolingCoordinator.refreshStatus()
                    }
                }
            default:
                break
            }
        }
    }

    private func installCoolingHelper() {
        do {
            try fanHelperClient.register()
            if fanHelperClient.registrationState == .requiresApproval {
                fanHelperClient.openLoginItemsSettings()
            }
            coolingCoordinator.refreshStatus()
        } catch {
            presentAssertionError(error)
        }
    }

    /// The Cooling section of This Mac shows this under the readings.
    private var coolingHelp: CStateCoolingHelp {
        let presentation = coolingCoordinator.presentation
        // The person may have just allowed the helper in System Settings.
        if presentation.registrationState != .enabled { AppServiceStatus.fanHelper.recheck() }
        let (helper, action): (String, CStateCoolingHelp.Action?) = switch presentation.registrationState {
        case .requiresSignedBuild: ("Needs the signed app", .learnMore)
        case .notRegistered, .notFound: ("Not installed", .install)
        case .requiresApproval: ("Waits for your approval", .allow)
        case .enabled: ("On", nil)
        }
        return CStateCoolingHelp(helper: helper, problem: presentation.failureReason, advice: presentation.failureReason == nil ? nil : presentation.recoverySuggestion, action: action)
    }

    private func handleCoolingThermalAbort(
        _ reason: CoolingAbortReason
    ) {
        guard !coolingThermalAbortSuppressesAwake else { return }
        coolingThermalAbortSuppressesAwake = true
        clearManualAwakeSession()
        wakeDisplayWhenAgentsFinish = false
        displaySleepOverride = false
        powerAssertions.stop()
        try? lidClosedSleep.stop(waitForRestoration: false)
        coolingCoordinator.selectProfile(.systemControl)
        reconcileAndUpdatePresentation()

        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Cooling stopped the awake session"
        alert.informativeText = switch reason {
        case .criticalSystemThermalState:
            "macOS reported critical thermal pressure. cState restored system fan control and released its awake request."
        case .invalidTemperature, .missingTemperature, .staleTemperature:
            "Reliable temperature feedback was lost. cState restored system fan control and released its awake request."
        case .sustainedHighTemperature:
            "The Mac stayed above 80° while maximum cooling was verified. cState restored system fan control and released its awake request."
        }
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
#endif

    private func requestCustomDuration() -> Int? {
        let alert = NSAlert()
        alert.messageText = "Keep Awake"
        alert.informativeText = "Choose a duration up to 23 hours 59 minutes."
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")

        let hoursField = NSTextField(string: "0")
        hoursField.alignment = .right
        hoursField.frame.size.width = 48
        let minutesField = NSTextField(string: "30")
        minutesField.alignment = .right
        minutesField.frame.size.width = 48

        let stack = NSStackView(views: [
            hoursField,
            NSTextField(labelWithString: "hours"),
            minutesField,
            NSTextField(labelWithString: "minutes")
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        alert.accessoryView = stack

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return nil
        }

        let hours = hoursField.integerValue
        let minutes = minutesField.integerValue
        let seconds = (hours * 60 * 60) + (minutes * 60)

        guard (0...23).contains(hours),
              (0...59).contains(minutes),
              seconds > 0,
              seconds <= AwakeSession.maximumDurationSeconds else {
            NSSound.beep()
            return nil
        }
        return seconds
    }

    private func presentAssertionError(_ error: Error) {
        if let lidError = error as? LidClosedSleepError,
           case .authorizationCancelled = lidError {
            return
        }
        let alert = NSAlert(error: error)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func toggleKeepDisplayAwake() {
        let defaults = UserDefaults.standard
        let previousValue = shouldKeepDisplayAwake
        let newValue = !shouldKeepDisplayAwake

        defaults.set(newValue, forKey: keepDisplayAwakeKey)
        if shouldKeepAwake, let error = reconcilePowerAssertion(forceRestart: true) {
            defaults.set(previousValue, forKey: keepDisplayAwakeKey)
            _ = reconcilePowerAssertion(forceRestart: true)
            presentAssertionError(error)
        }

        updatePresentation()
        updateSettingsPresentation()
    }

    @objc private func openAppLink(_ sender: NSMenuItem) {
        guard let link = sender.representedObject as? AppLink else { return }
        NSWorkspace.shared.open(link.url)
    }

    /// Puts a file in the Inbox of the iPhone or iPad, through the private iCloud.
    @objc private func sendFileToPhone() {
        let panel = NSOpenPanel()
        panel.message = "Choose a file up to 25 MB. It appears in the cState Inbox on your iPhone."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Send"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .nameKey, .typeIdentifierKey]),
              values.isRegularFile == true,
              CompanionArtifactOfferPolicy.isAllowed(byteCount: Int64(values.fileSize ?? 0))
        else {
            presentSendFileAlert(title: "The file was not sent", message: "Choose one file up to 25 MB.")
            return
        }

        let now = Date()
        let offer = CompanionArtifactOffer(
            id: UUID(), sourceDeviceID: companionBridge.deviceID,
            filename: values.name ?? url.lastPathComponent,
            typeIdentifier: values.typeIdentifier,
            byteCount: Int64(values.fileSize ?? 0),
            createdAt: now,
            expiresAt: now.addingTimeInterval(CompanionArtifactOfferPolicy.lifetime)
        )
        let stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CState-ArtifactOffers", isDirectory: true)
            .appendingPathComponent(offer.id.uuidString, isDirectory: true)
        let stagingFile = stagingDirectory.appendingPathComponent(offer.filename)
        do {
            try FileManager.default.createDirectory(
                at: stagingDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.copyItem(at: url, to: stagingFile)
        } catch {
            presentSendFileAlert(title: "The file was not sent", message: "cState could not read that file.")
            return
        }
        Task { @MainActor in
            defer { try? FileManager.default.removeItem(at: stagingDirectory) }
            do {
                try await companionBridge.send(offer, file: stagingFile)
                presentSendFileAlert(title: "The file is in the Inbox of your iPhone", message: "You can open it there for 24 hours.")
            } catch {
                presentSendFileAlert(title: "The file was not sent", message: (error as? CSDirectError)?.text ?? "cState could not reach your private iCloud. Check that this Mac is signed in to iCloud, then try again.")
            }
        }
    }

    private func presentSendFileAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func connectCodex() {
#if APP_STORE
        guard codexDirectoryAccess.requestAccess() else { return }
        detectedAgents = []
        updateAgentPresentation()
        updateSettingsPresentation()
        requestAgentScan()
#endif
    }

    @objc private func toggleActivateOnLaunch() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: activateOnLaunchKey), forKey: activateOnLaunchKey)
        updateSettingsPresentation()
    }

    @objc private func setDefaultDuration(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Int else { return }
        UserDefaults.standard.set(seconds, forKey: defaultDurationSecondsKey)
        updateSettingsPresentation()
    }

    private func enableLaunchAtLoginByDefault() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: launchAtLoginConfiguredKey) else { return }
        guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") else { return }

        do {
            if AppServiceStatus.mainApp.status == .notRegistered {
                try AppServiceStatus.mainApp.register()
            }
            defaults.set(true, forKey: launchAtLoginConfiguredKey)
        } catch {
            // Leave the preference unset so the app can try again on its next launch.
        }
    }

    private func updateLaunchAtLoginPresentation() {
        switch AppServiceStatus.mainApp.status {
        case .enabled:
            launchAtLoginItem.state = .on
        case .requiresApproval:
            launchAtLoginItem.state = .mixed
        default:
            launchAtLoginItem.state = .off
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if AppServiceStatus.mainApp.reload() == .enabled {
                try AppServiceStatus.mainApp.unregister()
            } else {
                try AppServiceStatus.mainApp.register()
            }
            UserDefaults.standard.set(true, forKey: launchAtLoginConfiguredKey)
            updateLaunchAtLoginPresentation()
        } catch {
            NSSound.beep()
        }
    }
}

@main
@MainActor
struct CStateApplication {
    static func main() {
#if !APP_STORE
        if PowerHelperMaintenance.arguments.contains(where: CommandLine.arguments.contains) {
            let app = NSApplication.shared
            let delegate = PowerHelperMaintenance()
            app.delegate = delegate
            app.setActivationPolicy(.prohibited)
            app.run()
            exit(delegate.exitCode)
        }
        if CoolingHelperMaintenance.arguments.contains(where: CommandLine.arguments.contains) {
            let app = NSApplication.shared
            let delegate = CoolingHelperMaintenance()
            app.delegate = delegate
            app.setActivationPolicy(.prohibited)
            app.run()
            exit(Int32(delegate.exitCode))
        }
#endif

        let app = NSApplication.shared
        #if CSTATE_PREVIEW_INCREASED_CONTRAST && CSTATE_PREVIEW_DARK
        app.appearance=NSAppearance(named:.accessibilityHighContrastDarkAqua)
        #elseif CSTATE_PREVIEW_INCREASED_CONTRAST
        app.appearance=NSAppearance(named:.accessibilityHighContrastAqua)
        #elseif CSTATE_PREVIEW_DARK
        app.appearance=NSAppearance(named:.darkAqua)
        #elseif CSTATE_UI_PREVIEW
        app.appearance=NSAppearance(named:.aqua)
        #endif
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(CStateDockMode.current == .always ? .regular : .accessory)
        CSTypeface.registerFonts()
        CSContrast.start()
        CStateDock.start()
        CStateDockIcon.apply()
        app.run()
    }
}
