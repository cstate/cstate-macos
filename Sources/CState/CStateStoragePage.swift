import AppKit
import SwiftUI

/// Storage is a page of This Mac: what fills the disk, what can go, and one agent to ask about the code.
struct CStateStoragePage: View {
    /// The page that the back button names.
    var parent = "This Mac"
    let back: () -> Void
    @ObservedObject private var model = StorageModel.shared
    /// The map and the list follow it. The page only keeps it, so a move of the pointer does not draw the page again.
    @State private var hover = StorageHover()
    @State private var reader = "storage " + UUID().uuidString
    @AppStorage("csStorageTabV1") private var tab = Tab.go
    @State private var asks: Ask?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Tab: String { case go, code, large }
    private enum Ask: Identifiable { case delete, trash(String), deleteMoved; var id: String { switch self { case .delete: "delete"; case .trash: "trash"; case .deleteMoved: "moved" } } }
    /// Wide enough for the map beside its list, and for two columns of rows.
    private static let width: CGFloat = 1_120

    var body: some View {
        CSMacPage(maxWidth: Self.width, rowWidth: 600) {
            head.modifier(CSMacStagger(index: 0))
            Group {
                switch model.phase {
                case .idle: start
                case .scanning: live
                case .ready: if let scan = model.scan, let place = model.place, let volume = model.volume { map(scan, place, volume) }
                }
            }
            .padding(.top, 16).modifier(CSMacStagger(index: 2))
            if model.phase == .ready { lists.modifier(CSMacStagger(index: 4)) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { tray }
        .csPageBack("Storage", to: parent, action: back)
        .onAppear { model.look() }
        .csMacSeen { model.see($0, reader) }
        .onDisappear { model.see(false, reader) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.look() }
        .task { if AgentPreference.shared.installed == nil { await AgentPreference.shared.look() } }
        .confirmationDialog(askTitle, isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } }), titleVisibility: .visible, presenting: asks) { ask in
            switch ask {
            case .delete: Button("Delete \(StorageFormat.size(model.pickedBytes))", role: .destructive) { model.remove(forGood: true) }
            case .trash: Button("Move to Trash") { model.remove(forGood: false) }
            case .deleteMoved: Button("Delete", role: .destructive) { model.deleteMoved() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { ask in
            switch ask {
            case .delete: Text(names(model.picked) + "\n\nThey do not go to the Trash. Apps and tools make them again when they need them.")
            case .trash(let why): Text(names(model.picked) + "\n\n" + why)
            case .deleteMoved: Text("This deletes only what cState just moved to the Trash. You cannot get it back.")
            }
        }
    }

    private var askTitle: String {
        switch asks {
        case .delete: "Delete \(StorageFormat.size(model.pickedBytes)) now?"
        case .trash: "Move \(StorageFormat.size(model.pickedBytes)) to the Trash?"
        case .deleteMoved: "Delete \(StorageFormat.size(model.moved.reduce(0) { $0 + $1.bytes })) for good?"
        case nil: ""
        }
    }
    private func names(_ nodes: [StorageNode]) -> String {
        let sorted = nodes.sorted { $0.bytes > $1.bytes }
        return sorted.prefix(5).map { "\(StorageName.of($0)), \(StorageFormat.size($0.bytes))" }.joined(separator: "\n") + (nodes.count > 5 ? "\nand \(nodes.count - 5) more" : "")
    }

    // MARK: Head

    private var head: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                // The numbers are the point of this line, so they go under each other before they lose a digit.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { amounts }
                    VStack(alignment: .leading, spacing: 0) { amounts }
                }
                if model.phase == .ready, let date = model.scannedAt {
                    TimelineView(.periodic(from: date, by: 60)) { now in
                        Text(now.date.timeIntervalSince(date) < 60 ? "Scanned just now" : "Scanned " + date.formatted(.relative(presentation: .numeric))).csFont(.callout).foregroundStyle(CSColor.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if model.phase == .ready { Button { scan() } label: { CSLabel("Scan again", icon: "arrows-clockwise") }.csButton().fixedSize() }
        }
        .animation(reduceMotion ? nil : CSMac.ease(0.2), value: model.pickedBytes > 0)
    }
    @ViewBuilder private var amounts: some View {
        CSMacCount(model.volume.map { StorageFormat.size($0.free) } ?? "—").csFont(.largeTitle, .bold).fixedSize()
        if model.pickedBytes > 0, let volume = model.volume {
            CSMacCount("→ \(StorageFormat.size(volume.free + model.pickedBytes))").csFont(.title3, .semibold).foregroundStyle(CSColor.secondary).fixedSize().transition(.opacity.combined(with: .offset(x: -6)))
        } else if let volume = model.volume {
            Text("free of \(StorageFormat.size(volume.total))").csFont(.title3, .semibold).foregroundStyle(CSColor.secondary).fixedSize().transition(.opacity)
        }
    }

    private func scan() {
        guard StorageModel.canRemove else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.prompt = "Scan"; panel.message = "Pick the folder or disk to measure."
            if panel.runModal() == .OK, let url = panel.url { model.start(folder: url) }
            return
        }
        model.start()
    }

    // MARK: Before and during a scan

    private var start: some View {
        StorageCard(isCentered: true) { StorageEmptyMap(volume: model.volume, scan: scan) } side: {
            VStack(alignment: .leading, spacing: 12) {
                Text("What fills this disk?").csFont(.title2, .bold)
                Text("cState measures every folder, shows what can go, and tells you how it comes back. You decide what leaves.").csFont(.body).fixedSize(horizontal: false, vertical: true)
                if StorageModel.canRemove {
                    CSMacFlow {
                        if model.isFull { Button(action: scan) { CSLabel("Scan this Mac", icon: "magnifying-glass") }.csButton(.primary) } else {
                            Button { StorageAccess.openSettings() } label: { CSLabel("Allow Full Disk Access", icon: "gear-six") }.csButton(.primary)
                            Button(action: scan) { CSLabel("Scan without it", icon: "magnifying-glass") }.csButton()
                        }
                    }
                    if !model.isFull { Text("Without it, cState leaves out Desktop, Documents, Downloads and the data of other apps. macOS may ask to open cState again after you allow it.").csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true) }
                } else {
                    Button(action: scan) { CSLabel("Pick a folder", icon: "folder-open") }.csButton(.primary)
                    Text("The App Store version can measure a folder that you pick. It cannot delete.").csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
                }
                CSMacLine().padding(.vertical, 2)
                Text("cState reads names, sizes and dates, and the folder of each agent chat. Nothing leaves this Mac.").csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
                if let problem = model.problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text) }
            }.frame(maxWidth: 440, alignment: .leading)
        }
    }

    private var live: some View {
        StorageCard { StorageLiveMap(progress: model.progress, volume: model.volume) } side: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reading this Mac").csFont(.title3, .bold)
                        Text("\(model.progress.items.formatted()) files, \(StorageFormat.size(model.progress.bytes))").monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { model.stop() } label: { CSLabel("Stop", icon: "stop") }.csButton()
                }.padding(.bottom, 12)
                let tops = Array(model.progress.tops.filter { $0.bytes > 100_000_000 }.sorted { $0.bytes > $1.bytes }.prefix(7))
                ForEach(tops, id: \.name) { top in
                    CSMacLine()
                    HStack(spacing: 10) {
                        Text(top.name == "Users" ? "Home and other users" : top.name == "private" ? "macOS data" : top.name == "System" ? "macOS" : top.name).csFont(.body, .medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(StorageFormat.size(top.bytes)).monospacedDigit().csFont(.body, .semibold)
                    }.csHeight(34).transition(.opacity)
                }
                Spacer(minLength: 0)
            }.animation(reduceMotion ? nil : CSMac.ease(0.25), value: model.progress.tops.filter { $0.bytes > 100_000_000 }.count)
        }
    }

    // MARK: Map

    private func map(_ scan: StorageScan, _ place: StorageNode, _ volume: StorageVolume) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            StorageCard { StorageMap(model: model, hover: hover, top: scan.top, place: place, volume: volume) } side: { StorageFolderList(model: model, hover: hover, place: place) }
            if scan.isLimited {
                CSMacItem(title: model.isFull ? "cState can read the whole disk now" : "Some folders are hidden from cState",
                          note: model.isFull ? "Scan again to see everything" : "Desktop, Documents, Downloads and app data are not in this scan") {
                    CSIcon(model.isFull ? "check-circle" : "eye-slash", size: 20).foregroundStyle(CSMac.icon)
                } trail: {
                    if !model.isFull { Button("Allow Full Disk Access") { StorageAccess.openSettings() }.csButton().fixedSize() }
                }
            }
        }
    }

    // MARK: Lists

    private var lists: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSegmented(options: [(Tab.go, "Can go"), (.code, "Code"), (.large, "Large files")], selection: $tab, label: "List").padding(.top, 22).padding(.bottom, 14)
            Group {
                switch tab {
                case .go: StorageTips(model: model)
                case .code: StorageCode(model: model)
                case .large: StorageLarge(model: model)
                }
            }.modifier(CSMacReveal(id: tab))
        }
    }

    // MARK: Tray

    private var tray: some View {
        VStack(spacing: 0) {
            if model.isRemoving {
                CSMacTray { CSMacLoading("Freeing space…") } actions: { EmptyView() }.transition(.opacity)
            } else if !model.picked.isEmpty {
                CSMacTray {
                    VStack(alignment: .leading, spacing: 2) {
                        CSMacCount("\(model.picked.count) picked, \(StorageFormat.size(model.pickedBytes))").csFont(.body, .semibold)
                        Text(model.problem ?? (model.allComeBack ? "All of it comes back by itself" : "You can put it back from the Trash")).csFont(.callout).foregroundStyle(model.problem == nil ? CSColor.secondary : CSTone.red.text).lineLimit(2)
                    }
                } actions: {
                    Button("Clear") { model.clear() }.csButton()
                    Button { trash() } label: { CSLabel("Move to Trash", icon: "trash") }.csButton(model.allComeBack ? .quiet : .primary)
                    if model.allComeBack { Button { asks = .delete } label: { CSLabel("Delete now", icon: "broom") }.csButton(.primary) }
                }.transition(.move(edge: .bottom).combined(with: .opacity))
            } else if !model.moved.isEmpty {
                CSMacTray {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.moved.count == 1 ? "1 thing is in the Trash" : "\(model.moved.count) things are in the Trash").csFont(.body, .semibold)
                        Text("It still takes \(StorageFormat.size(model.moved.reduce(0) { $0 + $1.bytes })) until it leaves the Trash").csFont(.callout).foregroundStyle(CSColor.secondary)
                    }
                } actions: {
                    Button("Keep it there") { model.forgetMoved() }.csButton()
                    Button { model.putBack() } label: { CSLabel("Put back", icon: "arrow-counter-clockwise") }.csButton()
                    Button { asks = .deleteMoved } label: { CSLabel("Delete", icon: "trash") }.csButton(.primary)
                }.transition(.move(edge: .bottom).combined(with: .opacity))
            } else if model.phase == .ready, let problem = model.problem {
                CSMacTray { Text(problem).csFont(.body).foregroundStyle(CSTone.red.text) } actions: { Button("OK") { model.problem = nil }.csButton() }.transition(.opacity)
            }
        }
        .frame(maxWidth: Self.width).frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : CSMac.ease(0.28), value: [model.picked.isEmpty, model.moved.isEmpty, model.isRemoving, model.problem == nil])
    }

    /// The Trash has a way back, so it asks only when the pick holds something that has none, or a project.
    private func trash() {
        let repos = model.advice.repos.filter { model.isPicked($0.node) }.count
        if model.picked.contains(where: { StorageRemover.isSimulator($0.path) }) { asks = .trash("Xcode deletes simulators at once. They do not go to the Trash.") }
        else if repos > 0 { asks = .trash(repos == 1 ? "It holds a code project. Look for work that is not pushed." : "It holds \(repos) code projects. Look for work that is not pushed.") }
        else { model.remove(forGood: false) }
    }
}

/// The map with words or a list beside it, or above them in a narrow window.
private struct StorageCard<Map: View, Side: View>: View {
    /// Words sit in the middle beside the map. A list starts at the top.
    var isCentered = false
    @ViewBuilder var map: Map
    @ViewBuilder var side: Side
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 28) {
                map.frame(width: 390, height: 390)
                // The card grows with a long list and with larger text. A fixed height pushed the first and the last line out of it.
                side.frame(maxWidth: .infinity, minHeight: 390, alignment: isCentered ? .leading : .topLeading)
            }.frame(minWidth: 820, idealWidth: 820, maxWidth: .infinity)
            VStack(spacing: 18) {
                map.frame(maxWidth: 300)
                side.frame(maxWidth: .infinity, alignment: .topLeading)
            }.frame(maxWidth: .infinity)
        }
        .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The folder in the middle of the map, as a list. A row and its arc light up together.
private struct StorageFolderList: View {
    @ObservedObject var model: StorageModel
    @ObservedObject var hover: StorageHover
    let place: StorageNode
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shown = place.children.prefix(8), rest = place.children.dropFirst(8)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let parent = place.parent {
                    Button { model.up() } label: { CSLabel("Up", icon: "arrow-up") }.csButton().fixedSize()
                        .keyboardShortcut(.upArrow, modifiers: .command).help("Up to \(StorageName.of(parent)) (⌘↑)")
                }
                CSMacCrumbs(items: place.line, title: StorageName.of) { model.open($0) }
                Button(action: go) { CSLabel("Go to…", icon: "magnifying-glass") }.csButton().fixedSize().help("Show a folder by its path")
            }.padding(.bottom, 8)
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, node in
                    if index > 0 { CSMacLine() }
                    row(node)
                }
                if !rest.isEmpty {
                    CSMacLine()
                    HStack(spacing: 10) { swatch(StorageHue.color(nil, scheme)); Text("\(rest.count) more"); Spacer(); Text(StorageFormat.size(rest.reduce(0) { $0 + $1.bytes })).monospacedDigit() }
                        .csFont(.callout).foregroundStyle(CSColor.secondary).csHeight(30).padding(.leading, StorageModel.canRemove ? 32 : 0).padding(.trailing, 38)
                }
            }.modifier(CSMacReveal(id: place.id, rises: false))
            Spacer(minLength: 0)
        }
    }

    private func row(_ node: StorageNode) -> some View {
        let hues = model.hues(in: place), opens = node.kind == .folder && !node.children.isEmpty, isGo = model.tinted.contains(node.id) || model.canGo(node), isNear = hover.node?.line.contains { $0 === node } ?? false
        return HStack(spacing: 12) {
            if StorageModel.canRemove { CSMacCheck(title: "Pick \(StorageName.of(node))", isOn: model.isPicked(node), isLit: isNear) { model.toggle([node]) }.disabled(!node.isPlace).opacity(node.isPlace ? 1 : 0) }
            Button { opens ? model.open(node) : node.isPlace ? model.toggle([node]) : () } label: {
                HStack(spacing: 10) {
                    swatch(isGo ? CSColor.action : node.kind == .hidden ? CSMac.fillPress : StorageHue.color(hues[node.id], scheme))
                    Text(StorageName.of(node)).csFont(.body, .medium).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    CSMacCount(StorageFormat.size(node.bytes)).csFont(.body, .semibold).fixedSize()
                }
                .csHeight(36).contentShape(Rectangle())
            }.buttonStyle(CSPressStyle(scale: 1)).help(node.kind == .hidden ? "Snapshots, swap and files that cState may not read" : node.path)
            CSMacEnter(title: "Go into \(StorageName.of(node))", isLit: isNear) { model.open(node) }.opacity(opens ? 1 : 0).disabled(!opens).accessibilityHidden(!opens).padding(.leading, -2)
        }
        .modifier(CSMacCardRow(isLit: isNear))
        .onHover { if $0 { hover.set(node) } else if hover.node === node { hover.set(nil) } }
        .contextMenu { if node.isPlace { StorageMenu(model: model, node: node) } }
    }
    private func swatch(_ color: Color) -> some View { RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 10, height: 10) }

    private func go() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.showsHiddenFiles = true
        panel.prompt = "Show on the map"; panel.message = "Pick a folder. Press ⇧⌘G to type its path."
        panel.directoryURL = URL(fileURLWithPath: place.path)
        if panel.runModal() == .OK, let url = panel.url { model.go(to: url.path) }
    }
}

// MARK: Can go

private struct StorageTips: View {
    @ObservedObject var model: StorageModel
    @State private var opened: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let safe = model.advice.tips.filter { $0.kind == .comesBack }, look = model.advice.tips.filter { $0.kind == .look }
        // The Trash has its row on every scan of the whole disk, also when cState may not read it.
        let trash = look.first { $0.id == "trash" }, others = look.filter { $0.id != "trash" }, showsTrash = model.scan?.top.path == "/"
        if safe.isEmpty && others.isEmpty && !showsTrash {
            CSMacQuiet(text: "No suggestions for this place", note: "The map, Code and Large files show what is in it.")
        } else {
            CSMacColumns {
                VStack(alignment: .leading, spacing: 0) {
                    if !safe.isEmpty {
                        title("Comes back by itself") {
                            let all = model.safe.allSatisfy(model.isPicked)
                            if StorageModel.canRemove { Button { model.toggle(model.safe) } label: { CSMacCount(all ? "Clear" : "Pick all \(StorageFormat.size(model.safeBytes))") }.csButton(all ? .quiet : .primary) }
                        }
                        rows(safe)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                // The page has two groups. An empty one in the middle puts the second group in the right column.
                Color.clear.frame(height: 0)
                VStack(alignment: .leading, spacing: 0) {
                    if !others.isEmpty || showsTrash {
                        title("Look first") { EmptyView() }
                        if showsTrash {
                            if let trash { row(trash) } else { closedTrash }
                            if !others.isEmpty { CSMacLine() }
                        }
                        rows(others)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Both groups have the same height here, so their first rows start on one line.
    private func title<Trail: View>(_ text: String, @ViewBuilder trail: () -> Trail) -> some View {
        HStack(spacing: 8) {
            CSMacSection(text, first: true).padding(.bottom, -8)
            Spacer(minLength: 8)
            trail()
        }.csHeight(CSMetric.control).padding(.bottom, 6)
    }

    /// The Trash without a size: it is empty, or macOS keeps it closed.
    private var closedTrash: some View {
        let isClosed = model.scan?.isLimited ?? true
        return HStack(spacing: 8) {
            CSMacItem(title: "Trash", note: !isClosed ? "It is empty" : model.isFull ? "Scan again to see its size" : "Its size needs Full Disk Access") { CSIcon("trash", size: 20).foregroundStyle(CSMac.icon) } trail: { EmptyView() }
            if isClosed {
                openTrash
            }
        }.padding(.leading, StorageModel.canRemove ? 32 : 0)
    }
    private var openTrash: some View { Button("Open Trash") { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }.csButton().fixedSize() }

    private func rows(_ tips: [StorageTip]) -> some View {
        ForEach(Array(tips.enumerated()), id: \.element.id) { index, tip in
            if index > 0 { CSMacLine() }
            row(tip)
        }
    }

    private func row(_ tip: StorageTip) -> some View {
        let isOpen = opened == tip.id
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                if StorageModel.canRemove && tip.id != "trash" { CSMacCheck(title: "Pick \(tip.title)", isOn: tip.parts.allSatisfy(model.isPicked)) { model.toggle(tip.parts) } }
                Button { withAnimation(reduceMotion ? nil : CSMac.ease(0.22)) { opened = isOpen ? nil : tip.id } } label: {
                    CSMacItem(title: tip.title, note: tip.note) { CSIcon(tip.icon, size: 20).foregroundStyle(CSMac.icon) } trail: {
                        CSMacCount(StorageFormat.size(tip.bytes)).csFont(.body, .semibold).fixedSize()
                        CSIcon("caret-right", .bold, size: 10).foregroundStyle(CSMac.faint).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                }.buttonStyle(CSMacRowStyle()).accessibilityValue(isOpen ? "Open" : "Closed")
                if tip.id == "trash" { openTrash }
            }.padding(.leading, tip.id == "trash" && StorageModel.canRemove ? 32 : 0)
            if isOpen {
                VStack(spacing: 0) {
                    ForEach(tip.parts.prefix(12)) { StoragePartRow(model: model, node: $0, isPickable: tip.id != "trash") }
                    if tip.parts.count > 12 { Text("and \(tip.parts.count - 12) smaller ones").csFont(.callout).foregroundStyle(CSColor.secondary).csHeight(28).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 34) }
                }.padding(.leading, StorageModel.canRemove ? 32 : 0).padding(.bottom, 8).transition(.opacity)
            }
        }
    }
}

/// One thing in an open suggestion.
private struct StoragePartRow: View {
    @ObservedObject var model: StorageModel
    let node: StorageNode
    var isPickable = true
    var body: some View {
        HStack(spacing: 10) {
            if StorageModel.canRemove && isPickable { CSMacCheck(title: "Pick \(StorageName.of(node))", isOn: model.isPicked(node)) { model.toggle([node]) } }
            Text(name).csFont(.body).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text(StorageFormat.size(node.bytes)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit()
        }
        .csHeight(30).help(node.path).contextMenu { StorageMenu(model: model, node: node) }
    }
    /// "node_modules" alone says nothing, so the project comes with it.
    private var name: String {
        let own = StorageName.of(node)
        guard let repo = node.line.last(where: { one in model.advice.repos.contains { $0.node === one } }), repo !== node else { return own }
        return repo.name + " / " + own
    }
}

// MARK: Code

private struct StorageCode: View {
    @ObservedObject var model: StorageModel
    @ObservedObject private var preference = AgentPreference.shared
    @State private var showsAll = false
    @Environment(\.csMacNarrow) private var narrow

    var body: some View {
        let repos = model.advice.repos.filter { $0.node.bytes > 20_000_000 }, agents = preference.agents(for: .cleanup)
        if repos.isEmpty {
            CSMacQuiet(text: "No code projects", note: "A folder with a git repository shows here.")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let agent = agents.first {
                    let line = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
                    line {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Let an agent check what is safe").csFont(.body, .semibold)
                            Text("It reads your earlier chats and the git state of each project. It asks you before it deletes.").csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 8) {
                            if agents.count > 1 {
                                CSMacMenuButton(title: agent.name) {
                                    agents.map { other in
                                        let item = CSMenuItem(other.name) { preference.set(other.id, for: .cleanup) }
                                        item.state = other == agent ? .on : .off
                                        return item
                                    }
                                }.help("The agent for disk cleanup")
                            }
                            Button { model.ask(agent, about: repos) } label: {
                                HStack(spacing: 6) { CSAgentMark(id: agent.logo, size: 14, isInk: true); Text("Ask about all \(repos.count)") }
                            }.csButton(.primary)
                        }.fixedSize()
                    }.padding(.bottom, 14)
                } else if preference.installed != nil {
                    CSMacNone(CStateAgentLauncher.canStart ? "Install Claude Code, Codex or another agent, and it can check what is safe to delete." : "The App Store version of cState cannot start an agent.")
                }
                CSMacRows(data: showsAll ? repos : Array(repos.prefix(12)), lineFirst: true) { row($0, agents.first) }
                if repos.count > 12 { Button(showsAll ? "Show fewer" : "Show all \(repos.count)") { showsAll.toggle() }.csButton().padding(.top, 12) }
            }
        }
    }

    private func row(_ repo: StorageRepo, _ agent: CStateAgentLauncher.Agent?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CSMacItem(title: repo.name, note: note(repo), titleLines: 1) { CSIcon("git-branch", size: 20).foregroundStyle(CSMac.icon) } trail: {
                    if !narrow { leftovers(repo) }
                    CSMacCount(StorageFormat.size(repo.node.bytes)).csFont(.body, .semibold).fixedSize().frame(minWidth: 72, alignment: .trailing)
                }.truncationMode(.middle)
                if let agent {
                    Button { model.ask(agent, about: [repo]) } label: { HStack(spacing: 6) { CSAgentMark(id: agent.logo, size: 13); Text("Ask") } }.csButton().fixedSize()
                        .help("Opens \(agent.name) in this folder. It checks what can go and asks you first.").accessibilityLabel("Ask \(agent.name) about \(repo.name)")
                }
            }
            // A narrow row keeps its name whole, so the chip goes under it.
            if narrow { leftovers(repo).padding(.leading, 34).padding(.bottom, 10) }
        }
        .contextMenu { StorageMenu(model: model, node: repo.node) }.help(repo.node.path)
    }
    @ViewBuilder private func leftovers(_ repo: StorageRepo) -> some View {
        if StorageModel.canRemove, repo.leftoverBytes > 20_000_000 {
            CSMacPickChip(title: "\(StorageFormat.size(repo.leftoverBytes)) can go", isOn: repo.leftovers.allSatisfy(model.isPicked)) { model.toggle(repo.leftovers) } lead: { EmptyView() }.fixedSize()
                .help("Packages and build output that a tool makes again:\n" + repo.leftovers.prefix(8).map { $0.path.dropFirst(repo.node.path.count + 1) }.joined(separator: "\n"))
        }
    }
    private func note(_ repo: StorageRepo) -> String {
        let changed = repo.changed.map { "Changed " + $0.formatted(.relative(presentation: .named)) }
        let chats = repo.chats.count == 0 ? nil : repo.chats.count == 1 ? "1 agent chat" : "\(repo.chats.count) agent chats"
        return [changed, chats].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: Large files

private struct StorageLarge: View {
    @ObservedObject var model: StorageModel
    var body: some View {
        let files = model.advice.large
        if files.isEmpty { CSMacQuiet(text: "No large files", note: "Files over 200 MB outside code and app data show here.") } else {
            CSMacRows(data: files) { file in
                HStack(spacing: 12) {
                    if StorageModel.canRemove { CSMacCheck(title: "Pick \(file.node.name)", isOn: model.isPicked(file.node)) { model.toggle([file.node]) } }
                    CSMacItem(title: StorageName.of(file.node), note: note(file), titleLines: 1) { CSIcon(file.node.kind == .folder ? "package" : "file", size: 20).foregroundStyle(CSMac.icon) } trail: {
                        CSMacCount(StorageFormat.size(file.node.bytes)).csFont(.body, .semibold).fixedSize()
                    }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.node.path)]) } label: { CSIcon("folder-open", .bold, size: 14) }.csButton().help("Show in Finder").accessibilityLabel("Show \(file.node.name) in Finder")
                }.truncationMode(.middle).contextMenu { StorageMenu(model: model, node: file.node) }.help(file.node.path)
            }
        }
    }
    private func note(_ file: StorageFile) -> String {
        let folder = ((file.node.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
        let date = file.opened.map { "opened " + $0.formatted(.relative(presentation: .named)) } ?? file.node.changedDate.map { "changed " + $0.formatted(.relative(presentation: .named)) }
        return [date.map { $0.prefix(1).uppercased() + $0.dropFirst() }, folder].compactMap { $0 }.joined(separator: " · ")
    }
}
