import AppKit
import SwiftUI

/// Network is a page of This Mac: which app talks to which company, and how much. It shows apps first and connections one click deeper.
/// It never sees what is in the traffic.
struct CStateNetworkPage: View {
    /// The page that the back button names.
    var parent = "This Mac"
    let back: () -> Void
    @ObservedObject private var model = NetworkModel.shared
    #if !APP_STORE
    @ObservedObject private var sites = SiteNames.shared
    #endif
    @State private var reader = "network " + UUID().uuidString
    @State private var pick: Pick?
    /// What the pointer is on in the picture.
    @State private var pointed: Pointed?
    @State private var showsQuiet = false
    /// The rows keep their order while the pointer is over them, so nobody clicks the wrong one.
    @State private var isOverList = false
    @State private var order: [String] = []
    @State private var openLinks: Set<String> = []
    @State private var showsPorts = false
    @State private var asks: Ask?
    @State private var keys: Any?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Pick: Equatable { case app(String), party(NetworkParty) }
    private enum Pointed: Equatable { case link(String), app(String), party(String) }
    private enum Ask: Identifiable { case forget, sites; var id: Int { self == .forget ? 0 : 1 } }
    private typealias App = NetworkSnapshot.Side<AppOwner>
    private typealias Party = NetworkSnapshot.Side<NetworkParty>

    var body: some View {
        let shown = shown, apps = shown.map { sorted($0.apps) } ?? []
        CSMacPage(maxWidth: CSMacColumns.maxPage) {
            CSMacColumns {
                VStack(alignment: .leading, spacing: 0) { head(shown); picture(shown) }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) { list(shown, apps); keeping }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) { detail(shown); portList; credit }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background { NetworkWindowWatch() }
        .csMacSeen { CSMacStats.shared.want($0 ? 2 : nil, for: reader) }
        .csPageBack("Network", to: parent, action: back)
        .onAppear {
            model.start(); listen()
            #if DEBUG
            // Such as --cs-network-app claude-code.
            let arguments = ProcessInfo.processInfo.arguments
            if let i = arguments.firstIndex(of: "--cs-network-app"), arguments.count > i + 1 { pick = .app(arguments[i + 1]) }
            #endif
        }
        .onDisappear { model.stop(); CSMacStats.shared.want(nil, for: reader); if let keys { NSEvent.removeMonitor(keys) }; keys = nil }
        .onChange(of: shown?.apps.map(\.id.id) ?? []) { ids in if !isOverList { order = ids } }
        .alert(asks == .sites ? "Show site names?" : "Forget everything now?", isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } }), presenting: asks) { ask in
            switch ask {
            case .forget: Button("Forget", role: .destructive) { model.forgetAll() }
            case .sites: Button("Continue") { turnOnSites() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { ask in
            switch ask {
            case .forget: Text("This also deletes the daily totals of each app. You cannot get them back.")
            case .sites: Text("macOS gives site names only to an extension that you allow in System Settings. The extension reads the name at the start of each connection. It keeps names in memory for one hour, writes nothing down and stops no connection.")
            }
        }
    }

    /// Without the apps that the person does not want to see.
    private var shown: NetworkSnapshot? {
        guard var snapshot = model.snapshot, snapshot.isReady else { return nil }
        if !model.hidden.isEmpty { snapshot.links.removeAll { model.hidden[$0.app.id] != nil } }
        return snapshot
    }
    private func sorted(_ apps: [App]) -> [App] {
        guard isOverList else { return apps }
        let places = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { $1 })
        return apps.enumerated().sorted { (places[$0.element.id.id] ?? 10_000 + $0.offset) < (places[$1.element.id.id] ?? 10_000 + $1.offset) }.map(\.element)
    }
    private func turnOnSites() {
        #if !APP_STORE
        sites.turnOn()
        #endif
    }

    // MARK: Now

    private func head(_ shown: NetworkSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Network").csFont(.title3, .bold)
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                if model.range != nil, let shown {
                    NetworkCount("↓ " + NetworkFormat.bytes(shown.links.reduce(0) { $0 + $1.received })).csFont(.largeTitle, .bold)
                    NetworkCount("↑ " + NetworkFormat.bytes(shown.links.reduce(0) { $0 + $1.sent })).csFont(.largeTitle, .bold).foregroundStyle(CSColor.secondary)
                } else {
                    NetworkSpeed(pace: model.pace)
                }
            }.lineLimit(1).minimumScaleFactor(0.7).padding(.top, 2).accessibilityElement(children: .combine)
            Text(status).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).padding(.top, 2)
            NetworkTimeline(pace: model.pace, since: model.snapshot?.since, range: model.range) { model.pick($0) }.frame(height: 124).padding(.top, 10)
            HStack(spacing: 8) {
                if model.range != nil { Button("Show all") { model.pick(nil) }.csButton(.primary) }
                Button { model.setPaused(!model.isPaused) } label: { CSLabel(model.isPaused ? "Resume" : "Pause", icon: model.isPaused ? "play" : "pause") }
                    .csButton().help(model.isPaused ? "Read the network again" : "cState stops reading until you resume")
                Button { copyList() } label: { CSLabel("Copy list", icon: "copy") }.csButton().disabled(shown == nil).help("Copies the apps, companies and connections as a table")
                CSMacMoreButton(label: "More for Network") { menu }
                Spacer(minLength: 0)
            }.padding(.top, 12)
            siteStatus
        }
    }
    private var status: String {
        if let range = model.range { return "\(NetworkTimeline.time(range.lowerBound, seconds: true)) to \(NetworkTimeline.time(range.upperBound, seconds: true))" }
        if model.isPaused { return "Paused. cState does not read the network now." }
        return model.link.isOffline ? "This Mac is offline." : model.link.name.isEmpty ? " " : model.link.name
    }

    @ViewBuilder private var siteStatus: some View {
        #if !APP_STORE
        switch sites.state {
        case .needsApproval:
            HStack(spacing: 12) {
                Text("Allow cState in System Settings to see site names.").csFont(.callout).foregroundStyle(CSColor.secondary)
                Button("Open System Settings") { if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) } }.csButton()
            }.padding(.top, 10)
        case .failed(let why): Text("Site names did not start. \(why)").csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        default: EmptyView()
        }
        #endif
    }

    private var menu: [NSMenuItem] {
        var items: [NSMenuItem] = [CSMenuItem.header("Keep a total of each app for")]
        for (days, title) in [(0, "No Time"), (7, "7 Days"), (30, "30 Days")] {
            let item = CSMenuItem(title) { model.keep(days) }
            item.state = model.keepsDays == days ? .on : .off
            items.append(item)
        }
        if !model.hidden.isEmpty {
            items.append(CSMenuItem.header("Hidden apps"))
            items += model.hidden.sorted { $0.value.lowercased() < $1.value.lowercased() }.map { id, name in CSMenuItem("Show \(name)") { model.show(id) } }
        }
        items.append(.separator())
        #if APP_STORE
        let none = NSMenuItem(title: "Site Names Are Not in the App Store Version", action: nil, keyEquivalent: "")
        none.isEnabled = false
        items.append(none)
        #else
        if sites.isAvailable {
            let isOn = sites.state == .on
            let item = CSMenuItem("Show Site Names") { if isOn { sites.turnOff() } else { asks = .sites } }
            item.state = isOn ? .on : .off
            items.append(item)
        }
        #endif
        items.append(CSMenuItem("Forget Everything Now") { if model.keepsDays > 0 { asks = .forget } else { model.forgetAll() } })
        items.append(CSMenuItem("Turn Off Network Readings") { CSMacTracking.shared.set(.network, on: false) })
        return items
    }

    // MARK: Who talks to whom

    /// One row on a side of the picture. The last one can stand for all others.
    private struct Node: Identifiable { let id: String, name: String; var app: AppOwner? = nil, party: NetworkParty? = nil, bytes: UInt64 }
    private static let rows = 5

    private func picture(_ shown: NetworkSnapshot?) -> some View {
        let apps = shown?.apps ?? [], parties = shown?.parties ?? []
        var left = apps.prefix(Self.rows).map { Node(id: $0.id.id, name: $0.id.name, app: $0.id, bytes: $0.bytes) }
        var right = parties.prefix(Self.rows).map { Node(id: $0.id.title, name: $0.id.title, party: $0.id, bytes: $0.bytes) }
        if apps.count > Self.rows { left.append(Node(id: "other", name: "\(apps.count - Self.rows) others", bytes: apps.dropFirst(Self.rows).reduce(0) { $0 + $1.bytes })) }
        if parties.count > Self.rows { right.append(Node(id: "other", name: "\(parties.count - Self.rows) others", bytes: parties.dropFirst(Self.rows).reduce(0) { $0 + $1.bytes })) }
        let bands = bands(shown?.links ?? [], left, right), lit = lit(bands, left, right)
        return VStack(alignment: .leading, spacing: 0) {
            CSMacSection("Who talks to whom")
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    side(left, isLeft: true, lit: Set(bands.filter { lit.contains($0.id) }.map(\.left)), isLit: !lit.isEmpty)
                    NetworkRibbons(bands: bands, row: 42, lit: lit, onPoint: { pointed = $0.map(Pointed.link) }, onPick: { id in
                        if let band = bands.first(where: { $0.id == id }), let app = left[band.left].app { choose(.app(app.id)) }
                    }).frame(maxWidth: .infinity).frame(height: CGFloat(max(left.count, right.count, 3)) * 42)
                    side(right, isLeft: false, lit: Set(bands.filter { lit.contains($0.id) }.map(\.right)), isLit: !lit.isEmpty)
                }
                Text(caption(bands, left, right)).monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).frame(maxWidth: .infinity)
            }
            .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel("Who talks to whom")
            .accessibilityChildren { ForEach(bands) { band in Text("\(left[band.left].name) to \(right[band.right].name), \(NetworkFormat.bytes(band.bytes))") } }
        }
    }
    private func bands(_ links: [NetworkSnapshot.Link], _ left: [Node], _ right: [Node]) -> [NetworkRibbons.Band] {
        let lefts = Dictionary(left.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { $1 }), rights = Dictionary(right.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { $1 })
        var bands: [String: NetworkRibbons.Band] = [:], flows: [String: (Double, Double)] = [:]
        for link in links {
            guard let a = lefts[link.app.id] ?? lefts["other"], let b = rights[link.party.title] ?? rights["other"] else { continue }
            let id = left[a].id + "\u{1f}" + right[b].id
            bands[id, default: .init(id: id, left: a, right: b, bytes: 0, flow: 0)].bytes += link.bytes
            flows[id, default: (0, 0)].0 += link.down; flows[id]!.1 += link.up
        }
        for (id, flow) in flows where max(flow.0, flow.1) >= 200 && !model.isPaused { bands[id]?.flow = flow.0 > flow.1 ? -flow.0 : flow.1 }
        return bands.values.sorted { ($0.left, $0.right) < ($1.left, $1.right) }
    }
    /// The bands of what the pointer is on, or else of the choice.
    private func lit(_ bands: [NetworkRibbons.Band], _ left: [Node], _ right: [Node]) -> Set<String> {
        switch pointed {
        case .link(let id): return bands.contains { $0.id == id } ? [id] : []
        case .app(let id): return Set(bands.filter { left[$0.left].id == id }.map(\.id))
        case .party(let id): return Set(bands.filter { right[$0.right].id == id }.map(\.id))
        case nil:
            switch pick {
            case .app(let id): return Set(bands.filter { left[$0.left].id == id }.map(\.id))
            case .party(let party): return Set(bands.filter { right[$0.right].id == party.title }.map(\.id))
            case nil: return []
            }
        }
    }
    private func caption(_ bands: [NetworkRibbons.Band], _ left: [Node], _ right: [Node]) -> String {
        guard case .link(let id) = pointed, let band = bands.first(where: { $0.id == id }) else { return bands.isEmpty ? "Waiting for traffic" : bands.contains { $0.flow != 0 } && !reduceMotion ? "The width is the data, and the dots show its way." : "The width is the data." }
        let links = (shown?.links ?? []).filter { link in
            (left[band.left].app.map { $0.id == link.app.id } ?? !left.contains { $0.id == link.app.id }) && (right[band.right].party.map { $0 == link.party } ?? !right.contains { $0.id == link.party.title })
        }
        return "\(left[band.left].name) and \(right[band.right].name):  \(NetworkFormat.both(links.reduce(0) { $0 + $1.received }, links.reduce(0) { $0 + $1.sent }))"
    }

    private func side(_ nodes: [Node], isLeft: Bool, lit: Set<Int>, isLit: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                Button {
                    if let app = node.app { choose(.app(app.id)) } else if let party = node.party { choose(.party(party)) }
                } label: {
                    HStack(spacing: 9) {
                        if !isLeft { words(node, .leading) }
                        if let app = node.app { NetworkAppIcon(app: app) } else if isLeft { CSIcon("dots-three", .bold, size: 18).foregroundStyle(CSMac.icon).csWidth(20) }
                        if isLeft { words(node, .leading) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 42).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isLit && !lit.contains(index) ? 0.4 : 1)
                .onHover { inside in pointed = inside ? isLeft ? .app(node.id) : .party(node.id) : nil }
                .help(node.party?.help ?? "")
            }
        }
        .csWidth(isLeft ? 158 : 124).animation(.easeOut(duration: 0.12), value: lit)
    }
    private func words(_ node: Node, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(node.name).csFont(.body, .medium).lineLimit(1)
            NetworkCount(NetworkFormat.bytes(node.bytes)).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1)
        }
    }

    private func choose(_ new: Pick) { pick = pick == new ? nil : new; openLinks = [] }

    // MARK: Apps

    @ViewBuilder private func list(_ shown: NetworkSnapshot?, _ apps: [App]) -> some View {
        let busy = apps.filter { $0.bytes >= 1_000 }, quiet = apps.filter { $0.bytes < 1_000 }, top = Double(max(apps.map(\.bytes).max() ?? 1, 1))
        CSMacSection("Apps", first: true, corner: shown.map { model.range == nil ? "since " + NetworkTimeline.time($0.since) : "in the picked time" })
        VStack(spacing: 0) {
            if shown == nil {
                ForEach(0..<6, id: \.self) { NetworkAppRow(app: nil, part: 0, isPicked: false, wide: [0.3, 0.22, 0.34, 0.18, 0.26, 0.2][$0]) }
            } else {
                ForEach(busy) { app in row(app, top) }
                if busy.isEmpty { CSMacNone(model.range != nil ? "No app used the network in this time." : model.link.isOffline ? "This Mac is offline." : "No app used the network yet.") }
                if !quiet.isEmpty {
                    Button { showsQuiet.toggle() } label: {
                        HStack(spacing: 12) {
                            CSIcon("caret-right", .bold, size: 12).rotationEffect(.degrees(showsQuiet ? 90 : 0)).foregroundStyle(CSMac.icon).csWidth(20)
                            Text(quiet.count == 1 ? "1 quiet app" : "\(quiet.count) quiet apps").csFont(.body).foregroundStyle(CSColor.secondary)
                            Spacer(minLength: 0)
                        }.csHeight(34)
                    }.buttonStyle(CSMacRowStyle()).help("Apps with an open connection that moved less than 1 KB")
                    if showsQuiet { ForEach(quiet) { app in row(app, top) } }
                }
            }
        }
        .onHover { isOverList = $0 }
        .animation(reduceMotion ? nil : CSMac.ease(0.22), value: apps.map(\.id)).animation(reduceMotion ? nil : CSMac.ease(0.2), value: showsQuiet).animation(reduceMotion ? nil : CSMac.ease(0.2), value: pick)
    }

    @ViewBuilder private func row(_ app: App, _ top: Double) -> some View {
        let isPicked = pick == .app(app.id.id)
        Button { choose(.app(app.id.id)) } label: { NetworkAppRow(app: app, part: Double(app.bytes) / top, isPicked: isPicked) }
            .buttonStyle(CSMacRowStyle())
            .contextMenu {
                if let bundle = app.id.bundle { Button("Show in Finder") { reveal(bundle) } }
                Button("Copy") { CSClipboard.copy(table(app.links)) }
                Divider()
                Button("Do Not Show \(app.id.name)") { if isPicked { pick = nil }; model.hide(app.id) }
            }
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        if isPicked {
            VStack(spacing: 0) {
                ForEach(app.links.prefix(4)) { link in
                    HStack(spacing: 12) {
                        Color.clear.csWidth(20)
                        Text(link.party.title).csFont(.body).foregroundStyle(CSColor.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        NetworkCount(NetworkFormat.bytes(link.bytes)).csFont(.body).foregroundStyle(CSColor.secondary)
                    }.csHeight(26).help(link.party.help).accessibilityElement(children: .combine)
                }
                if app.links.count > 4 {
                    HStack(spacing: 12) { Color.clear.csWidth(20); Text("\(app.links.count - 4) more in the details").csFont(.body).foregroundStyle(CSColor.secondary); Spacer(minLength: 0) }.csHeight(26)
                }
            }.padding(.bottom, 6).transition(.opacity)
        }
    }
    private func reveal(_ bundle: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: bundle)]) }

    // MARK: Daily totals

    @ViewBuilder private var keeping: some View {
        if model.keepsDays > 0 {
            CSMacSection("Each day", corner: "last \(model.keepsDays) days")
            NetworkDaysCard(days: model.days, count: model.keepsDays, hidden: Set(model.hidden.keys))
        } else {
            HStack(spacing: 12) {
                Text("cState forgets this list when you leave the page.").csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button("Keep daily totals") { model.keep(7) }.csButton().help("Keeps one total for each app and day, for 7 days. No company, no address.")
            }.padding(.top, 14)
        }
    }

    // MARK: Details

    @ViewBuilder private func detail(_ shown: NetworkSnapshot?) -> some View {
        let apps = shown?.apps ?? [], parties = shown?.parties ?? []
        if case .app(let id) = pick, let app = apps.first(where: { $0.id.id == id }) {
            title(app.id.name, NetworkAppIcon(app: app.id), app.received, app.sent, app.open)
            ForEach(app.links) { link in group(link, name: link.party.title, help: link.party.help) }
            HStack(spacing: 8) {
                if let bundle = app.id.bundle { Button("Show in Finder") { reveal(bundle) }.csButton() }
                Button("Copy") { CSClipboard.copy(table(app.links)) }.csButton()
            }.padding(.top, 14)
        } else if case .party(let party) = pick, let side = parties.first(where: { $0.id == party }) {
            title(party.title, CSIcon(party.icon, size: 18).foregroundStyle(CSMac.icon).csWidth(20), side.received, side.sent, side.open)
            Text(party.help + (party == .unknown ? Self.unknownNote : "")).csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            ForEach(side.links) { link in group(link, name: link.app.name, help: "") }
        } else {
            CSMacSection("Details", first: true)
            HStack(alignment: .top, spacing: 16) {
                CSMacFigure(title: "Busiest app", value: apps.first { $0.bytes > 0 }?.id.name ?? "—")
                CSMacFigure(title: "Busiest company", value: parties.first { if case .company = $0.id { $0.bytes > 0 } else { false } }?.id.title ?? "—")
                CSMacFigure(title: "Open connections", value: shown == nil ? "—" : "\(apps.reduce(0) { $0 + $1.open })")
            }
            Text("Click an app or a company to see its connections.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 12)
        }
    }
    #if APP_STORE
    private static let unknownNote = " The App Store version often cannot name the other side of a connection that is shorter than three seconds."
    #else
    private static let unknownNote = ""
    #endif

    private func title(_ name: String, _ icon: some View, _ received: UInt64, _ sent: UInt64, _ open: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                icon
                Text(name).csFont(.title3, .bold).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                Button { pick = nil } label: { CSIcon("x", .bold, size: 14) }.buttonStyle(CSMacIconButtonStyle()).help("Close the details").accessibilityLabel("Close the details")
            }
            HStack(alignment: .top, spacing: 16) {
                CSMacFigure(title: "Received", value: NetworkFormat.bytes(received)); CSMacFigure(title: "Sent", value: NetworkFormat.bytes(sent)); CSMacFigure(title: "Open now", value: "\(open)")
            }
        }
    }

    /// The connections of one app to one company.
    @ViewBuilder private func group(_ link: NetworkSnapshot.Link, name: String, help: String) -> some View {
        let isOpen = openLinks.contains(link.id), lines = isOpen ? link.lines : Array(link.lines.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(name).csFont(.body, .semibold).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                NetworkCount(NetworkFormat.both(link.received, link.sent)).csFont(.callout).foregroundStyle(CSColor.secondary)
            }.csHeight(28).help(help)
            ForEach(lines) { NetworkLineRow(line: $0) }
            if link.lines.count > 5 {
                Button(isOpen ? "Show less" : "\(link.lines.count - 5) more") { if isOpen { openLinks.remove(link.id) } else { openLinks.insert(link.id) } }.csButton().padding(.top, 6)
            }
        }.padding(.top, 14)
    }

    // MARK: Open ports

    @ViewBuilder private var portList: some View {
        let ports = model.ports ?? [], visible = showsPorts ? ports : Array(ports.prefix(8))
        CSMacSection("Open ports", corner: model.ports == nil ? nil : "\(ports.reduce(0) { $0 + $1.numbers.count })").help("Apps that wait for others to connect to them")
        VStack(spacing: 0) {
            if model.ports == nil { ForEach(0..<3, id: \.self) { NetworkAppRow(app: nil, part: 0, isPicked: false, wide: [0.24, 0.3, 0.2][$0]) } }
            else if ports.isEmpty { CSMacNone("No app waits for a connection.") }
            ForEach(visible) { portRow($0) }
            if ports.count > 8 { Button(showsPorts ? "Show less" : "\(ports.count - 8) more") { showsPorts.toggle() }.csButton().frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6) }
        }
    }
    private func portRow(_ port: NetworkSnapshot.Port) -> some View {
        let all = port.numbers.map(String.init), reach = port.isLocal ? "This Mac only" : "Your network"
        return HStack(spacing: 12) {
            NetworkAppIcon(app: port.app)
            HStack(spacing: 6) {
                Text(port.app.name).csFont(.body, .medium)
                if let tool = port.tool { Text(tool).csFont(.body).foregroundStyle(CSColor.secondary) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(all.prefix(3).joined(separator: ", ") + (all.count > 3 ? " +\(all.count - 3)" : "")).monospacedDigit().csFont(.body, .semibold).lineLimit(1).fixedSize()
            HStack(spacing: 6) {
                Circle().fill(port.isTool ? CSColor.action : .clear).frame(width: 7, height: 7)
                Text(reach).csFont(.body).foregroundStyle(port.isTool ? Color.primary : CSColor.secondary).lineLimit(1)
            }.csWidth(116, alignment: .leading)
        }
        .csHeight(30).contentShape(Rectangle())
        .help((all.count > 3 ? all.joined(separator: ", ") + "\n" : "") + (port.isTool ? "Every device in your network can open this port. To keep it on this Mac, start the tool with the address 127.0.0.1." : port.isLocal ? "Only apps on this Mac can open this port." : "Devices in your network can open this port."))
        .contextMenu {
            Button("Copy") { CSClipboard.copy("\([port.app.name, port.tool].compactMap { $0 }.joined(separator: " ")): \(all.joined(separator: ", ")). \(reach).") }
            if port.app.id != "macos" { ForEach(port.numbers.prefix(8), id: \.self) { number in Button("Open localhost:\(String(number))") { if let url = URL(string: "http://localhost:\(number)") { NSWorkspace.shared.open(url) } } } }
        }
        .accessibilityElement(children: .combine)
    }

    /// The license of the list asks for this link.
    private var credit: some View {
        Link(destination: URL(string: "https://db-ip.com")!) { Text("Company names: IP to ASN Lite by DB-IP, CC BY 4.0").csFont(.callout).foregroundStyle(CSColor.secondary) }
            .buttonStyle(.plain).padding(.top, 20).help("The list is inside cState. No address leaves this Mac.")
    }

    // MARK: Copy and keys

    private func copyList() { CSClipboard.copy(table((shown?.apps ?? []).flatMap(\.links))) }
    /// A table that a bug report or an agent can read.
    private func table(_ links: [NetworkSnapshot.Link]) -> String {
        let time = model.range.map { "\(NetworkTimeline.time($0.lowerBound, seconds: true)) to \(NetworkTimeline.time($0.upperBound, seconds: true))" } ?? "since \(NetworkTimeline.time(model.snapshot?.since ?? Date(), seconds: true))"
        func safe(_ text: String) -> String { text.replacingOccurrences(of: "|", with: "/") }
        let rows = links.flatMap { link in link.lines.map { "| \(safe(link.app.name)) | \(safe(link.party.title)) | \($0.kind) | \([$0.place, $0.address ?? ""].filter { !$0.isEmpty }.joined(separator: " ")) | \($0.open) | \($0.received) | \($0.sent) |" } }
        return (["Network of this Mac, \(time)", "", "| App | Company | Connection | Address | Open | Bytes received | Bytes sent |", "|---|---|---|---|---|---|---|"] + rows).joined(separator: "\n")
    }

    /// The arrows go through the apps, Escape goes back one step, and Command-C copies the list.
    private func listen() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isDone = MainActor.assumeIsolated { () -> Bool in
                guard let window = event.window, window.isKeyWindow, window.attachedSheet == nil, !(window.firstResponder is NSText), asks == nil else { return false }
                let isCommand = event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
                switch event.keyCode {
                case 53 where model.range != nil: model.pick(nil); return true
                case 53 where pick != nil: pick = nil; return true
                case 8 where isCommand && shown != nil: copyList(); return true
                case 125, 126:
                    guard !event.modifierFlags.contains(.command), let apps = shown?.apps, !apps.isEmpty else { return false }
                    let ids = sorted(apps).filter { $0.bytes >= 1_000 || showsQuiet }.map(\.id.id), step = event.keyCode == 125 ? 1 : -1
                    guard !ids.isEmpty else { return false }
                    var now: Int?
                    if case .app(let id) = pick { now = ids.firstIndex(of: id) }
                    pick = .app(ids[min(max(now.map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1), 0), ids.count - 1)]); openLinks = []
                    return true
                default: return false
                }
            }
            return isDone ? nil : event
        }
    }
}

// MARK: Rows

/// The speed now.
private struct NetworkSpeed: View {
    @ObservedObject var pace: NetworkPace
    var body: some View {
        NetworkCount("↓ " + MacFormat.rate(pace.points.last?.down ?? 0)).csFont(.largeTitle, .bold)
        NetworkCount("↑ " + MacFormat.rate(pace.points.last?.up ?? 0)).csFont(.largeTitle, .bold).foregroundStyle(CSColor.secondary)
    }
}

/// A number that changes at once. Rolling digits are drawn frame by frame, and on this page they would cost a third of a core.
private struct NetworkCount: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).monospacedDigit() }
}

/// The icon of an app, the logo of an agent, or a symbol.
struct NetworkAppIcon: View {
    let app: AppOwner
    var body: some View {
        Group {
            if let agent = app.agent { CSAgentMark(id: agent) }
            // An app icon has a clear edge, so it needs more room to look as large as a symbol.
            else if let bundle = app.bundle { Image(nsImage: MacAppIcon.of(bundle)).resizable().scaledToFit().frame(width: 23, height: 23).padding(-2) }
            else { CSIcon(app.icon, size: 18).foregroundStyle(CSMac.icon) }
        }.csWidth(20).accessibilityHidden(true)
    }
}

/// One app, or a grey stand-in of the same size.
private struct NetworkAppRow: View {
    let app: NetworkSnapshot.Side<AppOwner>?
    let part: Double
    let isPicked: Bool
    var wide = 0.3
    var body: some View {
        HStack(spacing: 12) {
            if let app { NetworkAppIcon(app: app.id) } else { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(CSMac.fill).frame(width: 18, height: 18).csWidth(20) }
            if let app { Text(app.id.name).csFont(.body, isPicked ? .semibold : .medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            else { GeometryReader { g in Capsule().fill(CSMac.fill).frame(width: g.size.width * wide, height: 8).frame(maxHeight: .infinity) } }
            // CSMacMeter moves with a spring, which would redraw all bars at each reading.
            Capsule().fill(CSMac.fillPress).frame(width: 150, height: 5)
                .overlay(alignment: .leading) { Capsule().fill(isPicked ? CSColor.action : .primary).frame(width: part > 0 ? max(150 * min(part, 1), 5) : 0, height: 5) }
                .opacity(app == nil ? 0.5 : 1).accessibilityHidden(true)
            Group { if let app { NetworkCount(NetworkFormat.bytes(app.bytes)).csFont(.body, .semibold).lineLimit(1) } else { Color.clear } }.csWidth(64, alignment: .trailing)
        }
        .csHeight(34).contentShape(Rectangle())
        .help(app.map { "\(NetworkFormat.both($0.received, $0.sent)) · \($0.open) open" } ?? "")
        .accessibilityElement(children: .combine).accessibilityHidden(app == nil)
    }
}

/// Connections of one kind to one place.
private struct NetworkLineRow: View {
    let line: NetworkSnapshot.Line
    private var facts: String {
        var facts = [line.place, line.address ?? ""].filter { !$0.isEmpty }
        if line.kind != "Bytes without a connection", line.kind != "Connections of before" {
            facts.append(line.open > 1 ? "\(line.open) open" : line.open == 0 ? "ended" : line.state == .waiting ? "no answer yet" : line.state == .closing ? "closing" : "open")
        }
        if let delay = line.delay, line.open > 0 { facts.append(NetworkFormat.delay(delay)) }
        return facts.joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(line.kind).csFont(.body).lineLimit(1)
                if !facts.isEmpty { Text(facts).monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).truncationMode(.middle) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            NetworkCount(NetworkFormat.both(line.received, line.sent)).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).fixedSize()
        }
        .csHeight(facts.isEmpty ? 26 : 38).contentShape(Rectangle())
        .contextMenu {
            if !line.place.isEmpty { Button("Copy \(line.address == nil ? "Address" : "Site Name")") { CSClipboard.copy(line.place) } }
            if let address = line.address { Button("Copy Address") { CSClipboard.copy(address) } }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The data of each day as bars, with the busiest apps of all days or of the day under the pointer.
private struct NetworkDaysCard: View {
    let days: [HistoryStore.NetworkDay]
    let count: Int
    let hidden: Set<String>
    @State private var seen: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let keys = (0..<count).reversed().map { NetworkDays.key(Date(), back: $0) }, rows = days.filter { !hidden.contains($0.app) }
        let totals = keys.map { key in rows.filter { $0.day == key }.reduce(0) { $0 + $1.received + $1.sent } }, top = Double(max(totals.max() ?? 1, 1))
        let one = seen.flatMap { keys.indices.contains($0) ? $0 : nil }
        let apps = Dictionary(grouping: rows.filter { one == nil || $0.day == keys[one!] }, by: \.app).map { (id: $0.key, name: $0.value[0].name, bytes: $0.value.reduce(0) { $0 + $1.received + $1.sent }) }.sorted { ($1.bytes, $0.id) < ($0.bytes, $1.id) }
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(NetworkFormat.bytes(UInt64(clamping: one.map { totals[$0] } ?? totals.reduce(0, +)))).monospacedDigit().csFont(.title2, .bold)
                Text(one.map { Self.name($0, count) } ?? "All apps in the last \(count) days").csFont(.callout).foregroundStyle(CSColor.secondary)
            }
            VStack(spacing: 6) {
                GeometryReader { g in
                    let step = g.size.width / CGFloat(max(count, 1))
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(totals.indices, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(totals[i] == 0 ? CSMac.fillPress : seen == i ? CSColor.action : Color.primary)
                                .frame(width: max(min(step - 4, 40), 2), height: totals[i] == 0 ? 2 : max(g.size.height * Double(totals[i]) / top, 4)).animation(reduceMotion ? nil : CSMac.ease(0.3), value: totals[i])
                                .frame(width: step, height: g.size.height, alignment: .bottom)
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in if case .active(let point) = phase { seen = min(max(Int(point.x / step), 0), count - 1) } else { seen = nil } }
                }.frame(height: 72)
                CSMacLine()
                HStack { Text(Self.name(0, count)); Spacer(); Text("Today") }.csFont(.callout).foregroundStyle(CSColor.secondary)
            }.accessibilityElement(children: .ignore).accessibilityLabel("Data of each day").accessibilityValue(zip(totals.indices, totals).filter { $0.1 > 0 }.map { "\(Self.name($0.0, count)): \(NetworkFormat.bytes(UInt64(clamping: $0.1)))" }.joined(separator: ", "))
            VStack(spacing: 0) {
                ForEach(0..<min(max(apps.count, seen == nil ? 0 : 5), 5), id: \.self) { i in
                    HStack { Text(apps.indices.contains(i) ? apps[i].name : " ").csFont(.body, .medium).lineLimit(1); Spacer(minLength: 12); if apps.indices.contains(i) { Text(NetworkFormat.bytes(UInt64(clamping: apps[i].bytes))).monospacedDigit().csFont(.body, .semibold) } }.csHeight(26).accessibilityElement(children: .combine)
                }
                if apps.isEmpty, seen == nil { Text("The first total comes within a minute.").csFont(.body).foregroundStyle(CSColor.secondary) }
            }
            Text("Kept on this Mac only: the app, the day and two numbers.").csFont(.callout).foregroundStyle(CSColor.secondary)
        }
        .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private static func name(_ index: Int, _ count: Int) -> String {
        let back = count - 1 - index
        return back == 0 ? "Today" : back == 1 ? "Yesterday" : (Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date()).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
