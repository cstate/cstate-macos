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
    /// The energy and the agent work that cState saved on this Mac.
    var history: InsightsViewModel?
    /// The Power page of This Mac.
    @Published var showsPower = false
    /// The Storage page of This Mac.
    @Published var showsStorage = false
    /// The Network page of This Mac.
    @Published var showsNetwork = false
    private var thisMacViews = 0
    func thisMacAppeared() { thisMacViews += 1 }
    /// Closes the pages of This Mac when the person goes to another pane. A window that opens can build its views twice, so a short wait tells the two apart.
    func thisMacLeft() {
        thisMacViews -= 1
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, self.thisMacViews <= 0 else { return }
            self.showsPower = false; self.showsStorage = false; self.showsNetwork = false
        }
    }
    /// The menu asks This Mac to show its Cooling section.
    @Published var showsCooling = false
    @Published private(set) var coolingHelp: CStateCoolingHelp?
    /// The app sets these after it creates the model.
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
        #if DEBUG
        showsStorage = ProcessInfo.processInfo.arguments.contains("--cs-storage")
        showsNetwork = ProcessInfo.processInfo.arguments.contains("--cs-network")
        // Such as --cs-scan disk, or --cs-scan with the path of a folder.
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "--cs-scan"), ProcessInfo.processInfo.arguments.count > i + 1 {
            let place = ProcessInfo.processInfo.arguments[i + 1]
            StorageModel.shared.start(folder: place == "disk" ? nil : URL(fileURLWithPath: place))
        }
        #endif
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
        let items = InboxRules.items(threads: threads, files: received, notices: AgentNotices.shared.notices, marks: marks, project: operatorModel.boardProjectName, firstStart: InboxFirstStart.date, now: Date())
        if items != inboxItems { inboxItems = items }
        let present = Set(threads.map(\.source))
        let bar = CSLocalInbox.shared, needsYou = InboxRules.shown(items, view: .needsYou, project: nil).count
        bar.update(badge: needsYou,
                   unread: InboxRules.shown(items, view: .unread, project: nil).count,
                   needsYou: needsYou,
                   projects: Set(items.compactMap(\.project)).sorted(),
                   sources: BoardChatSource.allCases.filter(present.contains).map { .init(id: $0.rawValue, name: $0.appName, isOn: !marks.hidden.contains($0.rawValue)) })
        bar.toggleSource = { [weak self] id in self?.change { $0.toggle(app: id) } }
        bar.markAll = { [weak self] done in
            guard let self else { return }
            let shown = self.shownInbox.filter(\.isActive)
            self.change { marks in for item in shown { marks.edit(item) { $0.read = true; if done { $0.done = true } } } }
        }
    }

    /// A message about a chat opens the chat. The others open the page they are about.
    func open(_ notice: AgentNotice) {
        open(noticeOf: notice.kind, chat: notice.chat)
    }
    func open(noticeOf kind: AgentNotice.Kind, chat: String?) {
        if let chat, let id = UsageCenter.shared.thread(chat) ?? Optional(chat), let thread = operatorModel.snapshot.codexThreads.first(where: { $0.id == id }) { operatorModel.openInApp(thread); return }
        UserDefaults.standard.set(kind == .finished || kind == .waiting ? "agents" : "usage", forKey: "csAITabV1")
        NotificationCenter.default.post(name: CSMacCommands.go, object: CSMacPane.ai.rawValue)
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
        let new = deviceProvider()
        // The page asks every five seconds. It draws again only when it has something new to show.
        if new.map(Shown.init) != device.map(Shown.init) { device = new }
        let help = AppDistribution.supportsFanControl ? coolingHelpProvider() : .appStore
        if help != coolingHelp { coolingHelp = help }
    }
}

/// What the pages show of a reading. The load has its own tiles, and the time since the start shows no seconds.
private struct Shown: Equatable {
    let name: String, battery: Int?, isCharging: Bool, isAwake: Bool, awake: String, displayAsleep: Bool, heat: String, temperature: Int?
    let fans: [CompanionFanStatus], sensors: [CompanionTemperatureSensor], disk: Int64?, minutes: Int
    init(_ d: CStateDeviceSnapshot) {
        name = d.machine.name; battery = d.machine.batteryPercent.map { Int($0.rounded()) }; isCharging = d.machine.isCharging
        isAwake = d.machine.isKeepingAwake; awake = "\(d.machine.awakeModeRaw)"; displayAsleep = d.machine.displayAsleep
        heat = "\(d.machine.thermalState)"; temperature = d.machine.temperatureCelsius.map { Int($0.rounded()) }
        fans = d.fans; sensors = d.sensors; disk = d.storage.map { $0.availableBytes / 100_000_000 }; minutes = Int(d.uptime / 60)
    }
}

struct CStateLocalWorkspaceView: View {
    let navigation: CStateLocalNavigation
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject private var tracking = CSMacTracking.shared

    private var parent: String { navigation.origin?.title ?? "This Mac" }
    /// Goes back to the pane the person came from. A page that opened from This Mac closes in its place.
    private func leave(_ close: () -> Void) { if let origin = navigation.origin { origin.open() } else { close() } }

    var body: some View {
        switch navigation.destination {
        case .ai:
            OperatorAIWorkspace(viewModel: model.operatorModel, history: model.history)
        case .devices:
            CStateDevicesPane(navigation: navigation, model: model)
        case .thisMac:
            Group {
                if model.showsPower {
                    CStatePowerPage(parent: parent, history: model.history) { leave { model.showsPower = false } }.csPageReopens { model.showsPower = true }
                } else if model.showsStorage, !tracking.isOn(.storage) {
                    CStateReadingsOff(reading: .storage, parent: parent) { leave { model.showsStorage = false } }.csPageReopens { model.showsStorage = true }
                } else if model.showsStorage {
                    CStateStoragePage(parent: parent) { leave { model.showsStorage = false } }.csPageReopens { model.showsStorage = true }
                } else if model.showsNetwork, !tracking.isOn(.network) {
                    CStateReadingsOff(reading: .network, parent: parent) { leave { model.showsNetwork = false } }.csPageReopens { model.showsNetwork = true }
                } else if model.showsNetwork {
                    CStateNetworkPage(parent: parent) { leave { model.showsNetwork = false } }.csPageReopens { model.showsNetwork = true }
                } else {
                    // This Mac opens from Devices, so that is the way back.
                    CStateThisMacView(model: model).csPageBack("This Mac", to: "Devices") { navigation.select(.devices) }.csPageReopens {}
                }
            }.onAppear { model.thisMacAppeared() }.onDisappear { model.thisMacLeft() }
        case .inbox:
            CStateLocalInbox(model: model, viewModel: model.operatorModel)
        }
    }
}

private struct CStateThisMacView: View {
    @ObservedObject var model: CStateLocalWorkspaceModel
    /// Each copy of the page asks for its own readings, so one that leaves does not stop the other.
    @State private var reader = "thisMac " + UUID().uuidString
    /// The window is on the screen.
    @State private var isSeen = false
    // CompanionMacBridge follows the switch.
    @AppStorage(CompanionMacBridge.iCloudKey) private var iCloud = true
    @AppStorage(CompanionMacBridge.iCloudRemovalKey) private var removesFromICloud = false

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let data = model.device {
                    head(data).modifier(CSMacStagger(index: 0))
                    CSMacColumns {
                        VStack(alignment: .leading, spacing: 22) {
                            CStateMacControls(viewModel: model.operatorModel)
                        }.frame(maxWidth: .infinity, alignment: .leading).modifier(CSMacStagger(index: 2))
                        VStack(alignment: .leading, spacing: 22) {
                            MonitorBotSection(title: "Activity") {
                                CStateMacTiles(tiles: [.cpu, .memory, .swap, .storage, .network, .battery], style: .graph, sizes: [.network: .wide]).padding(.top, 4)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).modifier(CSMacStagger(index: 4))
                        VStack(alignment: .leading, spacing: 22) {
                            CSMacSyncSection(device: CompanionMachineFingerprint.deviceID(), iCloud: $iCloud, isRemoving: !iCloud && removesFromICloud, first: true)
                            VStack(alignment: .leading, spacing: 0) {
                                CSMacSection("Cooling", first: true)
                                CStateCoolingCard(data: data, help: model.coolingHelp, act: model.act, report: model.coolingReport)
                            }.id("cooling")
                            VStack(alignment: .leading, spacing: 0) {
                                CSMacSection("About this Mac", first: true)
                                CStateAboutMacCard(data: data)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).modifier(CSMacStagger(index: 6))
                    }
                } else {
                    Text("Device information unavailable").foregroundStyle(CStatePalette.secondary)
                }
            }
            .padding(.horizontal, CSMac.margin).padding(.vertical, 20)
            .frame(maxWidth: CSMacColumns.maxPage, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onChange(of: model.showsCooling) { if $0 { showCooling(scroll) } }
        .onAppear { if model.showsCooling { showCooling(scroll) } }
        }
        .csMacSeen { seen in isSeen = seen; CSMacStats.shared.want(seen ? 2 : nil, for: reader) }
        .onDisappear { CSMacStats.shared.want(nil, for: reader) }
        .onAppear { model.refreshDevice() }
        .task(id: isSeen) {
            while isSeen, !Task.isCancelled {
                if NSApp.isActive { model.refreshDevice() }
                do { try await Task.sleep(for: .seconds(5), tolerance: .seconds(1)) } catch { return }
            }
        }
    }

    /// The sections appear with the first reading, so the scroll waits for one turn.
    private func showCooling(_ scroll: ScrollViewProxy) {
        model.refreshDevice()
        DispatchQueue.main.async { scroll.scrollTo("cooling", anchor: .top); model.showsCooling = false }
    }

    /// The name of this Mac beside its picture. The picture follows the switches under it.
    private func head(_ data: CStateDeviceSnapshot) -> some View {
        let machine = data.machine
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(machine.name).csFont(.largeTitle, .bold).lineLimit(2)
                if let name = MacProduct.name { Text(name).csFont(.body).foregroundStyle(CSColor.secondary) }
                Text("macOS \(operatingSystemVersion)").csFont(.body).foregroundStyle(CSColor.secondary)
                HStack(spacing: 6) {
                    CSMacSwapIcon("moon", "sun", on: machine.isKeepingAwake, weight: .bold, size: 13).foregroundStyle(CSMac.icon)
                    Text(machine.isKeepingAwake ? machine.awakeModeRaw == "lidClosed" ? "Stays awake, also with the lid closed" : "Stays awake" : "Sleeps when it is idle").csFont(.body, .medium)
                }.padding(.top, 8).modifier(CSMacReveal(id: machine.isKeepingAwake, rises: false))
            }.frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
            MacModelScene(look: .init(isLaptop: machine.batteryPercent != nil, isAwake: machine.isKeepingAwake, lidCanClose: machine.awakeModeRaw == "lidClosed", isScreenOff: machine.displayAsleep),
                          facts: .init(name: machine.name, battery: machine.batteryPercent.map { Int($0.rounded()) }, isCharging: machine.isCharging, isOn: machine.isKeepingAwake, home: .mac)) { model.operatorModel.perform(model.operatorModel.actions.toggleManualAwake) }
                .aspectRatio(1.5, contentMode: .fit).frame(minWidth: 250, maxWidth: 400).layoutPriority(1).help("The screen works. Drag the Mac to turn it.").accessibilityHidden(true)
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 8)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private var operatingSystemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)\(v.patchVersion == 0 ? "" : ".\(v.patchVersion)")"
    }
}
