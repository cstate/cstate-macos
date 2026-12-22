import AppKit
import SwiftUI

struct CStateDeviceSnapshot {
    let machine: OperatorMachineSnapshot
    let load: CompanionSystemLoad
    let fans: [CompanionFanStatus]
    let sensors: [CompanionTemperatureSensor]
    let storage: CStateStorageSnapshot?
    let sampledAt: Date
    let processorCount: Int
    let uptime: TimeInterval
}

/// What keeps cooling from working, and the report for support.
struct CStateCoolingHelp: Equatable {
    let helper: String
    let problem: String?
    let advice: String?
    /// The one step that brings cooling closer.
    var action: Action?

    enum Action {
        case install, allow, learnMore
        var title: String {
            switch self {
            case .install: "Install Cooling Helper"
            case .allow: "Open System Settings"
            case .learnMore: "Learn more"
            }
        }
        var icon: String {
            switch self {
            case .install: "download-simple"
            case .allow: "gear-six"
            case .learnMore: "arrow-square-out"
            }
        }
    }

    /// Apple lets no App Store app ask for root rights (App Review Guideline 2.4.5), and the fans need them.
    static let appStore = CStateCoolingHelp(helper: "Not in this version", problem: "The App Store version of cState cannot read the sensors or control the fans, because Apple does not allow it.", advice: "The version from our website can.", action: .learnMore)
}

@MainActor
final class CStateLocalWorkspaceModel: ObservableObject {
    let operatorModel: OperatorViewModel
    /// The history page of This Mac. Nil shows the pane itself.
    @Published var insights: InsightsViewModel?
    /// The Power page of This Mac.
    @Published var showsPower = false
    private var thisMacViews = 0
    func thisMacAppeared() { thisMacViews += 1 }
    /// Closes the pages of This Mac when the person goes to another pane. A window that opens can build its views twice, so a short wait tells the two apart.
    func thisMacLeft() {
        thisMacViews -= 1
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, self.thisMacViews <= 0 else { return }
            self.insights = nil; self.showsPower = false
        }
    }
    /// The menu asks This Mac to show its Cooling section.
    @Published var showsCooling = false
    @Published private(set) var coolingHelp: CStateCoolingHelp?
    /// The app sets these after it creates the model.
    var openInsights: () -> Void = {}
    var coolingHelpProvider: () -> CStateCoolingHelp? = { nil }
    var coolingReport: () -> String? = { nil }
    var manageCoolingHelper: () -> Void = {}
    func act(on action: CStateCoolingHelp.Action) {
        if action == .learnMore { NSWorkspace.shared.open(AppLinks.cooling) } else { manageCoolingHelper() }
        refreshDevice()
    }
    /// The Macs in the private iCloud. Nil in a build that cannot use iCloud.
    var cloudMacs: CStateCloudMacs?
    @Published private(set) var device: CStateDeviceSnapshot?
    private let deviceProvider: () -> CStateDeviceSnapshot?

    init(operatorModel: OperatorViewModel, deviceProvider: @escaping () -> CStateDeviceSnapshot?) {
        self.operatorModel = operatorModel
        self.deviceProvider = deviceProvider
    }

    func refresh(_ destination: CStateLocalWorkspace) {
        if destination == .ai { operatorModel.refresh() }
        else if destination == .inbox { operatorModel.refresh(); reloadInbox() }
        else { refreshDevice() }
    }

    // MARK: Inbox of this Mac

    /// Files that an iPhone or iPad sent to this Mac.
    @Published private(set) var received: [RemoteContextInboxItem] = []
    @Published var inboxNote: String?
    /// Every item, also the done and snoozed ones. `InboxRules.shown` picks the ones of a view.
    @Published private(set) var inboxItems: [InboxItem] = []
    private let remoteInbox = RemoteContextInbox()
    private lazy var marks = InboxMarks(defaults: .standard)

    func reloadInbox() {
        let files = remoteInbox.items()
        if files != received { received = files }
        rebuildInbox()
    }

    private func rebuildInbox() {
        // A chat the person answered from here leaves the Inbox before its app writes the next record.
        let threads = operatorModel.snapshot.codexThreads.filter { !AgentChats.shared.isAnswered($0) }
        let items = InboxRules.items(threads: threads, files: received, marks: marks, project: operatorModel.boardProjectName, now: Date())
        if items != inboxItems { inboxItems = items }
        let present = Set(threads.map(\.source))
        let bar = CSLocalInbox.shared
        bar.update(badge: InboxRules.badge(items),
                   unread: InboxRules.shown(items, view: .unread, project: nil).count,
                   needsYou: InboxRules.shown(items, view: .needsYou, project: nil).count,
                   projects: Set(items.compactMap(\.project)).sorted(),
                   sources: BoardChatSource.allCases.filter(present.contains).map { .init(id: $0.rawValue, name: $0.appName, isOn: !marks.hidden.contains($0.rawValue)) })
        bar.toggleSource = { [weak self] id in self?.change { $0.toggle(app: id) } }
        bar.markAll = { [weak self] done in
            guard let self else { return }
            let shown = self.shownInbox.filter(\.isActive)
            self.change { marks in for item in shown { marks.edit(item) { $0.read = true; if done { $0.done = true } } } }
        }
    }

    /// The items the Inbox shows now, with its view and project.
    var shownInbox: [InboxItem] {
        let bar = CSLocalInbox.shared
        return InboxRules.shown(inboxItems, view: bar.view, project: bar.project)
    }

    private func change(_ edit: (inout InboxMarks) -> Void) {
        edit(&marks)
        marks.save(to: .standard, keeping: Set(inboxItems.map(\.id)))
        rebuildInbox()
    }
    func setRead(_ item: InboxItem, _ read: Bool = true) {
        // Reading an item that came back from a snooze ends the snooze.
        change { $0.edit(item) { $0.read = read; if let until = $0.until, until <= Date() { $0.until = nil } } }
    }
    func setDone(_ item: InboxItem, _ done: Bool = true) { change { $0.edit(item) { $0.done = done; $0.read = true; $0.until = nil } } }
    func snooze(_ item: InboxItem, until: Date?) { change { $0.edit(item) { $0.until = until; $0.done = false } } }

    func reveal(_ item: RemoteContextInboxItem) { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
    func place(_ item: RemoteContextInboxItem) {
        let panel = NSOpenPanel()
        panel.title = "Copy to a folder"; panel.message = "Choose the folder that gets a copy of this file."; panel.prompt = "Copy"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        do {
            let copy = try remoteInbox.place(item, in: directory)
            inboxNote = "Copied \(copy.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([copy])
        } catch { inboxNote = (error as? LocalizedError)?.errorDescription ?? "The file was not copied." }
    }
    func remove(_ item: RemoteContextInboxItem) {
        do { try remoteInbox.remove(item); inboxNote = nil } catch { inboxNote = (error as? LocalizedError)?.errorDescription ?? "The file was not removed." }
        reloadInbox()
    }

    func refreshDevice() {
        device = deviceProvider()
        let help = AppDistribution.supportsFanControl ? coolingHelpProvider() : .appStore
        if help != coolingHelp { coolingHelp = help }
    }
}

struct CStateLocalWorkspaceView: View {
    let navigation: CStateLocalNavigation
    @ObservedObject var model: CStateLocalWorkspaceModel

    var body: some View {
        switch navigation.destination {
        case .ai:
            OperatorAIWorkspace(viewModel: model.operatorModel)
        case .devices:
            CStateDevicesPane(navigation: navigation, model: model)
        case .thisMac:
            Group {
                if let insights = model.insights {
                    InsightsPage(viewModel: insights) { model.insights = nil }
                } else if model.showsPower {
                    CStatePowerPage { model.showsPower = false }
                } else {
                    CStateThisMacView(model: model)
                }
            }.onAppear { model.thisMacAppeared() }.onDisappear { model.thisMacLeft() }
        case .inbox:
            CStateLocalInbox(model: model, viewModel: model.operatorModel)
        }
    }
}

private struct CStateThisMacView: View {
    @ObservedObject var model: CStateLocalWorkspaceModel
    @State private var copied = false

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let data = model.device {
                    Text(data.machine.name).csFont(.title3, .bold)
                    CSMacColumns {
                        VStack(alignment: .leading, spacing: 22) {
                            CStateMacControls(viewModel: model.operatorModel)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 22) {
                            MonitorBotSection(title: "Activity") {
                                CStateMacTiles(tiles: [.cpu, .memory, .swap, .storage, .network, .battery], style: .graph).padding(.top, 4)
                            }
                            Button { model.showsPower = true } label: {
                                CSMacItem("Power", note: "Volts, amps and watts now, and what uses them", chevron: true) { CSIcon("lightning").foregroundStyle(CSMac.icon) }
                            }.buttonStyle(CSMacRowStyle())
                            Button { model.openInsights() } label: {
                                CSMacItem("Insights", note: "Energy use and agent activity over time", chevron: true) { CSIcon("chart-line-up").foregroundStyle(CSMac.icon) }
                            }.buttonStyle(CSMacRowStyle())
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 22) {
                            CSMacSyncSection(device: CompanionMachineFingerprint.deviceID(), first: true)
                            MonitorBotSection(title: "Storage") {
                                CStateDeviceMetric(title: data.storage?.name ?? "Local disk", icon: "hard-drive", percent: data.storage?.usedPercent, kind: .storage, detail: data.storage.map { "\(ByteCountFormatter.string(fromByteCount: $0.availableBytes, countStyle: .file)) available of \(ByteCountFormatter.string(fromByteCount: $0.totalBytes, countStyle: .file))" })
                            }
                            MonitorBotSection(title: "Power") {
                                CStateDeviceMetric(title: "Battery", icon: batteryIcon(data.machine), percent: data.machine.batteryPercent, kind: .battery)
                                CStateDeviceValue(title: "Power source", icon: "plug", value: data.machine.powerSource + (data.machine.isCharging ? " · Charging" : ""))
                            }
                            MonitorBotSection(title: "Cooling") {
                                if AppDistribution.supportsFanControl {
                                    CStateDeviceValue(title: "Temperature", icon: "thermometer", value: data.machine.temperatureCelsius.map { "\($0.formatted(.number.precision(.fractionLength(1))))°C" } ?? "Unavailable")
                                    if data.fans.isEmpty {
                                        CStateDeviceValue(title: "Fan speed", icon: "fan", value: "Unavailable")
                                    } else {
                                        ForEach(data.fans) { fan in
                                            CStateDeviceValue(title: "Fan \(fan.id + 1)", icon: "fan", value: "\(fan.actualRPM.formatted(.number.precision(.fractionLength(0)))) RPM")
                                        }
                                    }
                                    CStateDeviceValue(title: "Cooling", icon: "wind", value: data.machine.coolingState ?? "Unavailable")
                                }
                                if let help = model.coolingHelp {
                                    CStateDeviceValue(title: "Cooling helper", icon: "wrench", value: help.helper)
                                    if let problem = help.problem {
                                        Text([problem, help.advice].compactMap { $0 }.joined(separator: " ")).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    if let action = help.action {
                                        Button { model.act(on: action) } label: { CSLabel(action.title, icon: action.icon) }
                                            .csButton(action == .learnMore ? .quiet : .primary).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                if !data.sensors.isEmpty {
                                    DisclosureGroup("Sensors") {
                                        ForEach(data.sensors) { sensor in
                                            CStateDeviceValue(title: "\(sensor.group.title) · \(sensor.key)", icon: "thermometer", value: "\(sensor.celsius.formatted(.number.precision(.fractionLength(1))))°C")
                                        }
                                    }.cStateFont(.body).padding(.vertical, 6)
                                }
                                if model.coolingHelp != nil, AppDistribution.supportsFanControl {
                                    Button {
                                        guard let report = model.coolingReport() else { return }
                                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report, forType: .string)
                                        copied = true
                                    } label: { CSLabel(copied ? "Copied" : "Copy cooling report", icon: copied ? "check" : "copy") }
                                    .csButton().padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading).help("Copy the fan and sensor details for support")
                                }
                            }.id("cooling")
                            DisclosureGroup("About this Mac") {
                                CStateDeviceValue(title: "macOS", icon: "desktop", value: operatingSystemVersion)
                                CStateDeviceValue(title: "Processors", icon: "cpu", value: "\(data.processorCount) cores")
                                CStateDeviceValue(title: "Thermal state", icon: "thermometer", value: data.machine.thermalState.capitalized)
                                CStateDeviceValue(title: "Uptime", icon: "clock", value: uptime(data.uptime))
                            }.cStateFont(.body)
                            HStack(spacing: 5) {
                                CStatePhosphorIcon(name: "arrows-clockwise", size: 14)
                                Text("Updated \(data.sampledAt, style: .relative) ago").cStateFont(.caption)
                            }.foregroundStyle(CStatePalette.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text("Device information unavailable").foregroundStyle(CStatePalette.secondary)
                }
            }
            .padding(.horizontal, CSMac.margin).padding(.vertical, 20)
            .frame(maxWidth: CSMacColumns.maxPage, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onChange(of: model.showsCooling) { if $0 { showCooling(scroll) } }
        .onAppear { if model.showsCooling { showCooling(scroll) } }
        }
        .onAppear { CSMacStats.shared.want(2, for: "thisMac") }
        .onDisappear { CSMacStats.shared.want(nil, for: "thisMac") }
        .task {
            model.refreshDevice()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                if NSApp.isActive { model.refreshDevice() }
            }
        }
    }

    /// The sections appear with the first reading, so the scroll waits for one turn.
    private func showCooling(_ scroll: ScrollViewProxy) {
        model.refreshDevice()
        DispatchQueue.main.async { scroll.scrollTo("cooling", anchor: .top); model.showsCooling = false }
    }

    private func batteryIcon(_ machine: OperatorMachineSnapshot) -> String {
        if machine.isCharging { return "battery-charging" }
        guard let value = machine.batteryPercent else { return "battery-high" }
        if value <= 10 { return "battery-empty" }
        if value <= 20 { return "battery-low" }
        return value <= 60 ? "battery-medium" : "battery-high"
    }
    private var operatingSystemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)\(v.patchVersion == 0 ? "" : ".\(v.patchVersion)")"
    }
    private func uptime(_ seconds: TimeInterval) -> String {
        let format = DateComponentsFormatter(); format.allowedUnits = [.day, .hour, .minute]; format.unitsStyle = .abbreviated; format.maximumUnitCount = 2
        return format.string(from: seconds) ?? "—"
    }
}
