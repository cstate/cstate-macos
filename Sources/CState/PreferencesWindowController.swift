import AppKit
import SwiftUI

struct CStatePreferencesSnapshot: Equatable {
    var keepDisplayAwake: Bool
    var activateOnLaunch: Bool
    var defaultDurationSeconds: Int
    var automaticAgentAwake: Bool
    var launchAtLoginTitle: String
    var historyEnabled: Bool
    var companionStatus: String
    var isDirectBuild: Bool
    var lidClosedMinimumBatteryPercent: Int
    var lidClosedRequiresExternalPower: Bool
    var lidClosedSafetyMessage: String?
    var lidClosedDiagnostics: String
    var agentTriggers: AgentTriggerConfiguration
    var codexActiveWindowSeconds: Int
    var coolingDescription: String?
    var aggressiveComfortTargetCelsius: Double?
    var aggressiveLaunchBoostDemand: Double?
    var statusBarAppearance: StatusBarAppearance
    var showsDockIcon: Bool
    var showsMenuBarIcon = true
    var remoteWorkSharingEnabled: Bool
    var remoteWorkTitlesEnabled: Bool
    var remoteWorkProjectNamesEnabled: Bool
    var companionOperatorSharingEnabled = false

    static let empty = CStatePreferencesSnapshot(
        keepDisplayAwake: true, activateOnLaunch: false, defaultDurationSeconds: 0,
        automaticAgentAwake: true, launchAtLoginTitle: "Enable Launch at Login",
        historyEnabled: true, companionStatus: "Unavailable", isDirectBuild: false,
        lidClosedMinimumBatteryPercent: 11, lidClosedRequiresExternalPower: true,
        lidClosedSafetyMessage: nil,
        lidClosedDiagnostics: "Lid-closed diagnostics are unavailable.",
        agentTriggers: .disabled,
        codexActiveWindowSeconds: 180, coolingDescription: nil,
        aggressiveComfortTargetCelsius: nil, aggressiveLaunchBoostDemand: nil,
        statusBarAppearance: StatusBarAppearance(iconStyle: .adaptive, showsColoredStatusDots: true),
        showsDockIcon: false,
        remoteWorkSharingEnabled: false,
        remoteWorkTitlesEnabled: false,
        remoteWorkProjectNamesEnabled: false
    )
}

enum CStatePreferencesMutation {
    case companionOperatorSharingEnabled(Bool)
    case keepDisplayAwake(Bool)
    case activateOnLaunch(Bool)
    case defaultDuration(Int)
    case automaticAgentAwake(Bool)
    case historyEnabled(Bool)
    case launchAtLogin
    case lidClosedMinimumBatteryPercent(Int)
    case lidClosedRequiresExternalPower(Bool)
    case agentTriggers(AgentTriggerConfiguration)
    case codexActiveWindowSeconds(Int)
    case aggressiveComfortTarget(Double)
    case aggressiveLaunchBoost(Double)
    case statusBarIconKind(StatusBarIconKind)
    case statusBarIconWide(Bool)
    case statusBarIconStyle(StatusBarIconStyle)
    case statusBarIconScale(StatusBarIconScale)
    case showsColoredStatusDots(Bool)
    case statusBarDotEmphasis(StatusBarDotEmphasis)
    case showsDockIcon(Bool)
    case showsMenuBarIcon(Bool)
    case remoteWorkSharingEnabled(Bool)
    case remoteWorkTitlesEnabled(Bool)
    case remoteWorkProjectNamesEnabled(Bool)
}

@MainActor
final class CStatePreferencesWindowController: NSWindowController {
    private let viewModel: PreferencesViewModel

    init(
        snapshotProvider: @escaping () -> CStatePreferencesSnapshot,
        apply: @escaping (CStatePreferencesMutation) -> Void,
        detection: @escaping () -> AgentDetectionSnapshot,
        scanAgents: @escaping () -> Void,
        showCooling: @escaping () -> Void,
        showDevices: @escaping () -> Void
    ) {
        viewModel = PreferencesViewModel(
            snapshotProvider: snapshotProvider,
            apply: apply,
            detection: detection,
            scanAgents: scanAgents,
            showCooling: showCooling,
            showDevices: showDevices
        )
        let host = NSHostingController(rootView: PreferencesWindowView(viewModel: viewModel).modifier(CStateControls()))
        let window = NSWindow(contentViewController: host)
        window.title = "Settings · cState"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 640, height: 630))
        window.minSize = NSSize(width: 560, height: 530)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        shouldCascadeWindows = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        viewModel.reload()
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private final class PreferencesViewModel: ObservableObject {
    @Published private(set) var snapshot: CStatePreferencesSnapshot
    private let snapshotProvider: () -> CStatePreferencesSnapshot
    private let applyAction: (CStatePreferencesMutation) -> Void
    let detection: () -> AgentDetectionSnapshot
    let scanAgents: () -> Void
    let showCooling: () -> Void
    let showDevices: () -> Void

    init(
        snapshotProvider: @escaping () -> CStatePreferencesSnapshot,
        apply: @escaping (CStatePreferencesMutation) -> Void,
        detection: @escaping () -> AgentDetectionSnapshot,
        scanAgents: @escaping () -> Void,
        showCooling: @escaping () -> Void,
        showDevices: @escaping () -> Void
    ) {
        self.snapshotProvider = snapshotProvider
        applyAction = apply
        self.detection = detection
        self.scanAgents = scanAgents
        self.showCooling = showCooling
        self.showDevices = showDevices
        snapshot = snapshotProvider()
    }

    func reload() { snapshot = snapshotProvider() }

    func apply(_ mutation: CStatePreferencesMutation) {
        applyAction(mutation)
        reload()
    }


    func copyLidClosedDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            snapshot.lidClosedDiagnostics,
            forType: .string
        )
    }
}

private struct PreferencesWindowView: View {
    @ObservedObject var viewModel: PreferencesViewModel
    @ObservedObject private var tracking = CSMacTracking.shared
    @AppStorage(CSTextSize.key) private var interfaceTextSize=0
    @AppStorage(CSTypeface.key) private var typeface=CSTypeface.acari.rawValue
    @AppStorage(CSContrast.key) private var increaseContrast=false
    @AppStorage(CSMac.insetSidebarKey) private var insetSidebar=false
    @AppStorage(CSSkillStore.enabledKey) private var skillsOn=true
    @AppStorage(CStateDockMode.key) private var dockMode=CStateDockMode.current.rawValue
    @AppStorage(CSAppIcon.key) private var dockIcon=CSAppIcon.current.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject private var floatingPanel = CStateFloatingPanel.shared
    @AppStorage("csSettingsTabV1") private var tab = "appearance"
    private static let tabs: [(id: String, title: String)] = [("appearance", "Appearance"), ("general", "General"), ("panel", "Panel"), ("automation", "Automation"), ("agents", "Agents"), ("safety", "Safety"), ("data", "Data & iPhone")]

    /// The app's own tab bar: the system one keeps its small text at every text size.
    var body: some View {
        VStack(spacing: 0) {
            CSMacSegmented(options: Self.tabs, selection: $tab, label: "Settings")
                .padding(.top, 14).padding(.bottom, 6).padding(.horizontal, 20)
            Group {
                switch tab {
                case "general": generalTab
                case "panel": panelTab
                case "automation": automationTab
                case "agents": AgentPreferenceView()
                case "safety": safetyTab
                case "data": dataTab
                default: appearanceTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: tab)
        }
        .tint(CStatePalette.action)
        .frame(minWidth: 560, minHeight: 530)
        .csTypefaceRoot()
    }

    /// The same options as the gear of the floating panel.
    private var panelTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CSMacSwitchRow(title: "Floating Panel", note: "A small window that stays over every app", isOn: floatingPanel.isOpen) { floatingPanel.toggle() }
                CSPanelCustomize()
            }.padding(.horizontal, 28).padding(.vertical, 14)
        }
    }

    private var appearanceTab: some View {
        Form {
            Section("Show cState in") {
                Picker("Dock",selection:$dockMode){ForEach(CStateDockMode.allCases){Text($0.label).tag($0.rawValue)}}
                    .onChange(of:dockMode){_ in CStateDock.apply()}.accessibilityLabel("Show cState in Dock")
                Toggle("Menu bar",isOn:binding(get:{viewModel.snapshot.showsMenuBarIcon},set:{.showsMenuBarIcon($0)})).accessibilityLabel("Show cState in menu bar")
            }
            Section {
                DockIconPicker(selection: CSAppIcon(rawValue: dockIcon) ?? .orange) { dockIcon = $0.rawValue; CStateDockIcon.apply() }
                    .padding(.vertical, 2)
            } header: {Text("Dock icon")} footer: {Text("cState shows this icon while it runs. When cState is quit, the Dock and Finder show Orange.")}
            Section {
                CSSegmentedPicker("Sidebar", selection: $insetSidebar, options: [(value: false, title: "Edge to edge"), (value: true, title: "Rounded panel")])
            } header: {Text("Main window")} footer: {Text("Edge to edge is the standard sidebar. Rounded panel draws it with a margin, as macOS 26 does.")}
            Section {
                Toggle("Skills",isOn:$skillsOn)
            } footer: {Text("Shows the Skills pane: the skills of your team, of your server and of this Mac. When this is off, cState reads no skills folder and asks no server for skills.")}
            Section("Text and contrast") {
                Toggle("Increase contrast",isOn:Binding(get:{increaseContrast},set:{increaseContrast=$0;CSContrast.apply()}))
                Picker("Font",selection:$typeface){ForEach(CSTypeface.allCases){Text($0.label).tag($0.rawValue)}}
                Picker("Text size",selection:Binding(get:{CSTextSize.clamp(interfaceTextSize)},set:{interfaceTextSize=$0})){ForEach(Array(CSTextSize.range),id:\.self){Text(CSTextSize.label($0)).tag($0)}}
            }
            menuBarIconSections
        }
        .formStyle(.grouped)
        .animation(reduceMotion ? nil : CSMac.ease(0.22), value: viewModel.snapshot.statusBarAppearance.iconKind)
    }

    // MARK: Menu bar icon

    /// One choice of four first. The symbol gallery shows only for Custom, the status dot only beside a symbol:
    /// the cState mark shows the status inside its own dot.
    @ViewBuilder private var menuBarIconSections: some View {
        let look = viewModel.snapshot.statusBarAppearance
        Section {
            StatusBarKindPicker(selection: look.iconKind, customStyle: look.customStyle) { kind in
                if kind == .custom && look.iconStyle == .adaptive { viewModel.apply(.statusBarIconStyle(look.customStyle)) }
                viewModel.apply(.statusBarIconKind(kind))
            }
            .padding(.vertical, 2)
            if look.iconKind == .adaptive {
                HStack(spacing: 16) {
                    adaptiveState("waveform.path.ecg", "All well")
                    adaptiveState("exclamationmark.circle.fill", "Needs you")
                    adaptiveState("questionmark.circle", "Unknown")
                }
            }
            if look.iconKind == .custom {
                StatusBarSymbolGrid(selection: look.customStyle) { viewModel.apply(.statusBarIconStyle($0)) }
            }
            CSSegmentedPicker("Size", selection: binding(
                get: { viewModel.snapshot.statusBarAppearance.iconScale },
                set: { .statusBarIconScale($0) }
            ), options: StatusBarIconScale.allCases.map { (value: $0, title: $0.title) })
            CSSegmentedPicker("Spacing", selection: binding(
                get: { viewModel.snapshot.statusBarAppearance.isWide },
                set: { .statusBarIconWide($0) }
            ), options: [(value: false, title: "Compact"), (value: true, title: "Wide")])
        } header: { Text("Menu bar icon") } footer: { Text(look.iconKind.note) }

        if !look.iconKind.isLogo {
            Section("Status dot") {
                Toggle("Show a colored dot beside the icon", isOn: binding(
                    get: { viewModel.snapshot.statusBarAppearance.showsColoredStatusDots },
                    set: { .showsColoredStatusDots($0) }
                ))
                if look.showsColoredStatusDots {
                    CSSegmentedPicker("Dot size", selection: binding(
                        get: { viewModel.snapshot.statusBarAppearance.dotEmphasis },
                        set: { .statusBarDotEmphasis($0) }
                    ), options: StatusBarDotEmphasis.allCases.map { (value: $0, title: $0.title) })
                    HStack(spacing: 14) {
                        statusDotPreview("Needs you", color: Color(nsColor: .systemRed))
                        statusDotPreview("Unknown", color: Color(nsColor: .systemYellow))
                        statusDotPreview("On call", color: Color(nsColor: .systemOrange))
                    }
                }
            }
        }
    }

    private func adaptiveState(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).csSystemFont(13, .semibold)
            Text(title).cStateFont(.caption)
        }
        .foregroundStyle(CStatePalette.secondary)
        .accessibilityElement(children: .combine)
    }

    private func statusDotPreview(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .cStateFont(.caption)
        }
    }

    private var generalTab: some View {
        Form {
            Section {
                LabeledContent("Welcome") {
                    Button("Show the welcome again") { CSWelcomeState.ask() }.csButton()
                }
            } footer: {
                Text("Pick again what cState shows on this Mac.").csFont(.footnote).foregroundStyle(CSColor.secondary)
            }
            Section("Manual sessions") {
                Toggle("Keep the display awake during manual sessions", isOn: binding(
                    get: { viewModel.snapshot.keepDisplayAwake },
                    set: { .keepDisplayAwake($0) }
                ))
                Picker("Default duration", selection: binding(
                    get: { viewModel.snapshot.defaultDurationSeconds },
                    set: { .defaultDuration($0) }
                )) {
                    Text("Indefinitely").tag(0)
                    ForEach(AwakeTimeText.presetSeconds, id: \.self) { seconds in
                        Text(AwakeTimeText.duration(seconds: seconds)).tag(seconds)
                    }
                }
                Toggle("Start the default session when cState opens", isOn: binding(
                    get: { viewModel.snapshot.activateOnLaunch },
                    set: { .activateOnLaunch($0) }
                ))
            }

            Section("Startup") {
                Button(viewModel.snapshot.launchAtLoginTitle, action: {
                    viewModel.apply(.launchAtLogin)
                })
                Text("cState runs as a menu-bar app after you sign in.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var automationTab: some View {
        Form {
            Section("Agent automation") {
                Toggle("Keep the Mac awake while supported agents run", isOn: binding(
                    get: { viewModel.snapshot.automaticAgentAwake },
                    set: { .automaticAgentAwake($0) }
                ))
                Text("cState releases its power assertion after the last detected session ends. Manual sessions stay independent.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
                Text("Messages about agents, limits and credits are in the main window: AI, Automation, Tell me.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }

            Section("Custom local triggers") {
                Toggle("Run custom commands on agent transitions", isOn: triggerEnabledBinding)
                TextField("When agents start", text: triggerCommandBinding(\.whenAgentsStartCommand))
                TextField("When agents finish", text: triggerCommandBinding(\.whenAgentsFinishCommand))
                Text("Commands run locally through zsh only when the detected session count changes between zero and non-zero. They receive event, agent-name, and session-count environment variables; no prompts or paths are passed.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }

            Section("Detection") {
                Picker("Codex quiet-window", selection: binding(
                    get: { viewModel.snapshot.codexActiveWindowSeconds },
                    set: { .codexActiveWindowSeconds($0) }
                )) {
                    Text("1 minute").tag(60)
                    Text("3 minutes (default)").tag(180)
                    Text("5 minutes").tag(300)
                    Text("10 minutes").tag(600)
                    Text("15 minutes").tag(900)
                }
                Text("A Codex task without a local session-log update for this long is treated as idle. Shorter windows clear stale tasks sooner; longer windows tolerate quiet network waits.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }

            AgentDetectionSection(read: viewModel.detection, scan: viewModel.scanAgents)
        }
        .formStyle(.grouped)
    }

    private var safetyTab: some View {
        Form {
            if viewModel.snapshot.isDirectBuild {
                Section("Lid-closed protection") {
                    Stepper(
                        "Stop lid-closed mode at or below \(viewModel.snapshot.lidClosedMinimumBatteryPercent)% battery",
                        value: binding(
                            get: { viewModel.snapshot.lidClosedMinimumBatteryPercent },
                            set: { .lidClosedMinimumBatteryPercent($0) }
                        ),
                        in: 1...50
                    )
                    Toggle("Only allow lid-closed mode on external power", isOn: binding(
                        get: { viewModel.snapshot.lidClosedRequiresExternalPower },
                        set: { .lidClosedRequiresExternalPower($0) }
                    ))
                    if let message = viewModel.snapshot.lidClosedSafetyMessage {
                        Label(message, systemImage: "exclamationmark.shield")
                            .foregroundStyle(.orange)
                    } else {
                        Label("Lid-closed mode is currently allowed", systemImage: "checkmark.shield")
                            .foregroundStyle(.green)
                    }
                    Text("When this protection applies, cState immediately restores normal lid behavior and keeps only standard idle-sleep prevention if a session is active.")
                        .cStateFont(.caption)
                        .foregroundStyle(CStatePalette.secondary)
                    Divider()
                    Text("Lid-closed diagnostics")
                        .cStateFont(.subheadline,weight:.semibold)
                    Text(viewModel.snapshot.lidClosedDiagnostics)
                        .csSystemFont(CSTypeface.size(.caption), .regular, .monospaced)
                        .textSelection(.enabled)
                        .lineLimit(8)
                    Button("Copy Lid-Closed Diagnostics") {
                        viewModel.copyLidClosedDiagnostics()
                    }
                }

                Section("Cooling") {
                    Text(viewModel.snapshot.coolingDescription ?? "Cooling is unavailable in this build.")
                    if let target = viewModel.snapshot.aggressiveComfortTargetCelsius,
                       let launchBoost = viewModel.snapshot.aggressiveLaunchBoostDemand {
                        Stepper(
                            "Comfort target \(Int(target.rounded()))°C",
                            value: binding(
                                get: { target },
                                set: { .aggressiveComfortTarget($0) }
                            ),
                            in: 45...65,
                            step: 1
                        )
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Launch boost")
                                Spacer()
                                Text("\(Int((launchBoost * 100).rounded()))%")
                                    .monospacedDigit()
                                    .foregroundStyle(CStatePalette.secondary)
                            }
                            Slider(
                                value: binding(
                                    get: { launchBoost },
                                    set: { .aggressiveLaunchBoost($0) }
                                ),
                                in: 0.70...1,
                                step: 0.05
                            )
                        }
                    }
                    Text("Aggressive gives every qualified fan a brief launch boost, then follows the hottest live temperature every three seconds with a cubic comfort curve. At the comfort target it eases down; 15°C above it it reaches full demand again. A rise in temperature always raises demand immediately. Maximum asks every qualified fan for full demand. cState restores macOS fan control when cooling ends, temperature feedback is unreliable, macOS reports critical thermal pressure, or a verified maximum profile stays at or above 80°C for 30 seconds.")
                        .cStateFont(.caption)
                        .foregroundStyle(CStatePalette.secondary)
                    Button("Show cooling in This Mac") { viewModel.showCooling() }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Direct-build safety controls", systemImage: "lock.shield")
                        .cStateFont(.headline)
                    Text("The App Store build uses standard macOS sleep prevention and cannot change lid behavior or fan control.")
                        .foregroundStyle(CStatePalette.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var dataTab: some View {
        Form {
            Section("Readings of this Mac") {
                ForEach(CSMacTracking.Reading.allCases) { reading in
                    Toggle(isOn: Binding(get: { tracking.isOn(reading) }, set: { tracking.set(reading, on: $0) })) {
                        Text(reading.title)
                        Text(reading.promise).cStateFont(.caption).foregroundStyle(CStatePalette.secondary)
                    }
                }
                Text("When you turn one off, cState stops reading it and drops what it has. You can also right-click its tile in This Mac.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }
            Section("Local history") {
                Toggle("Save energy and agent history on this Mac", isOn: binding(
                    get: { viewModel.snapshot.historyEnabled },
                    set: { .historyEnabled($0) }
                ))
                Text("History stays on this Mac. The iPhone companion receives only bounded, coarse summaries through your private iCloud database.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }
            Section("iPhone companion") {
                LabeledContent("Connection", value: viewModel.snapshot.companionStatus)
                Button("Show your Macs in Devices") { viewModel.showDevices() }
                Text("The iPhone needs the same Apple Account with iCloud on, or the same cState account with a paid workspace. A Mac must be awake, online, and running cState to receive remote actions.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }
            Section("Agent questions on iPhone") {
                Toggle("Show agent questions in the iPhone Inbox", isOn: binding(
                    get: { viewModel.snapshot.companionOperatorSharingEnabled },
                    set: { .companionOperatorSharingEnabled($0) }
                ))
                Text("Chat titles and open questions go through your private iCloud. The iPhone gets the messages of a chat when you open that chat.")
                    .cStateFont(.caption).foregroundStyle(CStatePalette.secondary)
            }
            Section("Agent status on iPhone") {
                Toggle("Share which agents work or wait", isOn: binding(
                    get: { viewModel.snapshot.remoteWorkSharingEnabled },
                    set: { .remoteWorkSharingEnabled($0) }
                ))
                Toggle("Include Codex chat titles", isOn: binding(
                    get: { viewModel.snapshot.remoteWorkTitlesEnabled },
                    set: { .remoteWorkTitlesEnabled($0) }
                ))
                .disabled(!viewModel.snapshot.remoteWorkSharingEnabled)
                Toggle("Include Codex project labels", isOn: binding(
                    get: { viewModel.snapshot.remoteWorkProjectNamesEnabled },
                    set: { .remoteWorkProjectNamesEnabled($0) }
                ))
                .disabled(!viewModel.snapshot.remoteWorkSharingEnabled)
                Text("State, timing, and harness names go through your private iCloud database. Titles and project labels are separate choices. Prompts, message text, paths, commands, files, and logs stay on this Mac.")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var triggerEnabledBinding: Binding<Bool> {
        binding(
            get: { viewModel.snapshot.agentTriggers.isEnabled },
            set: { enabled in
                var config = viewModel.snapshot.agentTriggers
                config.isEnabled = enabled
                return .agentTriggers(config)
            }
        )
    }

    private func triggerCommandBinding(
        _ keyPath: WritableKeyPath<AgentTriggerConfiguration, String>
    ) -> Binding<String> {
        binding(
            get: { viewModel.snapshot.agentTriggers[keyPath: keyPath] },
            set: { command in
                var config = viewModel.snapshot.agentTriggers
                config[keyPath: keyPath] = command
                return .agentTriggers(config)
            }
        )
    }

    private func binding<Value>(
        get: @escaping () -> Value,
        set: @escaping (Value) -> CStatePreferencesMutation
    ) -> Binding<Value> {
        Binding(
            get: get,
            set: { viewModel.apply(set($0)) }
        )
    }
}

// MARK: Menu bar icon parts

/// The four kinds of menu bar icon as one row of cards. Each card shows the icon as the menu bar draws it.
private struct StatusBarKindPicker: View {
    let selection: StatusBarIconKind
    let customStyle: StatusBarIconStyle
    let choose: (StatusBarIconKind) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(StatusBarIconKind.allCases, id: \.self) { kind in
                let on = selection == kind
                Button { choose(kind) } label: {
                    VStack(spacing: 7) {
                        preview(kind).frame(height: 22)
                        // The bold copy keeps the width, so the row does not shift when the weight changes.
                        Text(kind.title).cStateFont(.caption).fontWeight(.semibold).lineLimit(1).opacity(0)
                            .overlay { Text(kind.title).cStateFont(.caption).fontWeight(on ? .semibold : .regular).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background {
                        if on { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(CSMac.thumb).matchedGeometryEffect(id: "thumb", in: space) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind == .logoColor ? "cState color, default" : kind.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .animation(reduceMotion ? nil : CSMac.ease(0.2), value: selection)
    }

    @ViewBuilder private func preview(_ kind: StatusBarIconKind) -> some View {
        switch kind {
        case .logo: CSLogoMark(height: 20, dot: .primary)
        case .logoColor: CSLogoMark(height: 20, dot: Color(nsColor: .systemRed))
        case .adaptive: Image(systemName: "waveform.path.ecg").csSystemFont(16, .semibold)
        case .custom: Image(systemName: customStyle.previewSymbolName).csSystemFont(16, .semibold)
        }
    }
}

/// The Dock icons, as tiles in one row, like the menu bar icon kinds.
private struct DockIconPicker: View {
    let selection: CSAppIcon
    let choose: (CSAppIcon) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(CSAppIcon.allCases) { icon in
                let on = selection == icon
                Button { choose(icon) } label: {
                    VStack(spacing: 7) {
                        CSAppIconPreview(icon: icon, size: 32)
                        Text(icon.label).cStateFont(.caption).fontWeight(.semibold).lineLimit(1).opacity(0)
                            .overlay { Text(icon.label).cStateFont(.caption).fontWeight(on ? .semibold : .regular).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background {
                        if on { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(CSMac.thumb).matchedGeometryEffect(id: "thumb", in: space) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(icon.detail)
                .accessibilityLabel(icon == .orange ? "Orange, default" : icon.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .animation(reduceMotion ? nil : CSMac.ease(0.2), value: selection)
    }
}

/// The symbols of the Custom kind, small and in groups. The picked one is ink on orange.
private struct StatusBarSymbolGrid: View {
    let selection: StatusBarIconStyle
    let choose: (StatusBarIconStyle) -> Void
    @CSScale private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(StatusBarIconStyle.galleryGroups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title).cStateFont(.caption).foregroundStyle(CStatePalette.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38 * scale, maximum: 38 * scale), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(group.styles.filter { $0 != .adaptive }, id: \.self) { style in
                            let on = selection == style
                            Button { choose(style) } label: {
                                Image(systemName: style.previewSymbolName).csSystemFont(15, .semibold)
                                    .csWidth(38).csHeight(32)
                                    .foregroundStyle(on ? CSColor.onAction : Color.primary)
                                    .background(on ? CSColor.action : CSMac.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(style.title)
                            .accessibilityLabel(style.title)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
