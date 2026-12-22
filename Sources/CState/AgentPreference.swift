import SwiftUI

// Which agent does which work. cState starts the first one on the list that is on this Mac.

/// A kind of work that can have an agent of its own.
enum AgentArea: String, CaseIterable, Identifiable {
    case code, long, data, security, cleanup, threeD, visuals, writing
    var id: String { rawValue }
    var title: String {
        switch self {
        case .code: "Everyday code"
        case .long: "Long jobs"
        case .data: "Large data"
        case .security: "Security fixes"
        case .cleanup: "Disk cleanup"
        case .threeD: "3D"
        case .visuals: "Images and visuals"
        case .writing: "Writing for people"
        }
    }
    var note: String {
        switch self {
        case .code: "Features, bugs and reviews"
        case .long: "Work that runs for hours"
        case .data: "Many files, logs and tables"
        case .security: "Send to agent, in Security"
        case .cleanup: "What can go, in Storage"
        case .threeD: "Models and scenes"
        case .visuals: "Pictures, icons and layouts"
        case .writing: "Emails, posts and pages"
        }
    }
    var icon: String {
        switch self {
        case .code: "code"
        case .long: "clock"
        case .data: "database"
        case .security: "shield-check"
        case .cleanup: "broom"
        case .threeD: "cube"
        case .visuals: "paint-brush"
        case .writing: "pen-nib"
        }
    }
}

@MainActor
final class AgentPreference: ObservableObject {
    static let shared = AgentPreference()
    nonisolated private static let orderKey = "csAgentOrderV1", areasKey = "csAgentAreasV1"

    /// The agents this person uses, the favorite first.
    @Published var order: [String] { didSet { if order != oldValue { UserDefaults.standard.set(order, forKey: Self.orderKey) } } }
    /// The agent of an area. An area without one follows the order.
    @Published private(set) var areas: [String: String]
    /// The agents on this Mac. Nil until cState has looked.
    @Published private(set) var installed: [CStateAgentLauncher.Agent]?

    private init() {
        order = Self.savedOrder
        areas = UserDefaults.standard.dictionary(forKey: Self.areasKey) as? [String: String] ?? [:]
    }

    func look() async { installed = await CStateAgentLauncher.installed() }

    func agent(for area: AgentArea) -> CStateAgentLauncher.Agent? { agents(for: area).first }
    func agents(for area: AgentArea) -> [CStateAgentLauncher.Agent] { Self.sort(installed ?? [], order: order, first: areas[area.rawValue]) }
    func set(_ agent: String?, for area: AgentArea) {
        areas[area.rawValue] = agent
        UserDefaults.standard.set(areas, forKey: Self.areasKey)
    }

    nonisolated static func name(_ id: String) -> String { CStateAgentLauncher.known.first { $0.id == id }?.name ?? id }
    nonisolated private static var savedOrder: [String] {
        let known = CStateAgentLauncher.known.map(\.id)
        let saved = (UserDefaults.standard.stringArray(forKey: orderKey) ?? known).filter(known.contains)
        return saved.isEmpty ? known : saved
    }
    /// An agent that is off in the list stays out, unless an area asks for it by name.
    nonisolated private static func sort(_ agents: [CStateAgentLauncher.Agent], order: [String], first: String?) -> [CStateAgentLauncher.Agent] {
        ([first].compactMap { $0 } + order.filter { $0 != first }).compactMap { id in agents.first { $0.id == id } }
    }
    nonisolated static func sort(_ agents: [CStateAgentLauncher.Agent], for area: AgentArea?) -> [CStateAgentLauncher.Agent] {
        let areas = UserDefaults.standard.dictionary(forKey: areasKey) as? [String: String] ?? [:]
        return sort(agents, order: savedOrder, first: area.flatMap { areas[$0.rawValue] })
    }
}

/// The Agents tab of Settings: one order for everything, and an own agent where another one is better.
struct AgentPreferenceView: View {
    @ObservedObject private var preference = AgentPreference.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if CStateAgentLauncher.canStart {
                    CSMacSection("Your order", first: true)
                    Text("cState starts the first agent on this list that is on this Mac. Drag to change the order.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.bottom, 8)
                    CSMacReorderList(all: CStateAgentLauncher.known.map(\.id), on: $preference.order, keepsOne: true) { id in
                        AgentPreference.name(id) + (preference.installed.map { list in list.contains { $0.id == id } ? "" : "  ·  not on this Mac" } ?? "")
                    }
                    CSMacSection("By kind of work")
                    ForEach(Array(AgentArea.allCases.enumerated()), id: \.element) { index, area in
                        if index > 0 { CSMacLine() }
                        row(area)
                    }
                    Text("To start an agent for a kind of work, open AI and go to Agents.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 12)
                } else {
                    CSMacEmpty("robot", "Not in this version", "The App Store version of cState cannot start another program. The version from our website can.")
                }
            }.padding(.horizontal, 28).padding(.vertical, 14)
        }
        .task { await preference.look() }
    }

    private func item(_ title: String, _ id: String?, _ area: AgentArea) -> NSMenuItem {
        let item = CSMenuItem(title) { preference.set(id, for: area) }
        item.state = preference.areas[area.rawValue] == id ? .on : .off
        return item
    }
    private func row(_ area: AgentArea) -> some View {
        let own = preference.areas[area.rawValue]
        return CSMacItem(title: area.title, note: area.note) { CSIcon(area.icon, size: 20).foregroundStyle(CSMac.icon) } trail: {
            CSMacMenuButton(title: own.map(AgentPreference.name) ?? "First on the list") {
                [item("First on the list", nil, area), .separator()] + CStateAgentLauncher.known.map { item($0.name, $0.id, area) }
            }
        }
    }
}

/// Starts the right agent for a piece of work, in a folder.
struct AgentStart: View {
    @ObservedObject private var preference = AgentPreference.shared
    @AppStorage("csAgentStartAreaV1") private var areaID = AgentArea.code.rawValue
    @AppStorage("csAgentStartFolderV1") private var folder = ""
    @State private var text = ""
    @State private var problem: String?
    private var area: AgentArea { AgentArea(rawValue: areaID) ?? .code }

    var body: some View {
        let agent = preference.agent(for: area)
        VStack(alignment: .leading, spacing: 10) {
            TextField("What should it do?", text: $text, axis: .vertical).textFieldStyle(.plain).csFont(.body).lineLimit(2...6)
                .padding(12).background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityLabel("What should the agent do?")
            HStack(spacing: 8) {
                // The menu says which agent each kind of work gets.
                CSMacMenuButton(title: area.title, icon: area.icon) {
                    AgentArea.allCases.map { one in
                        let item = CSMenuItem(one.title + (preference.agent(for: one).map { "  ·  " + $0.name } ?? "")) { areaID = one.rawValue }
                        item.state = one == area ? .on : .off
                        return item
                    }
                }.fixedSize().help("The kind of work")
                Button { pick() } label: { CSLabel(folder.isEmpty ? "Pick a folder" : (folder as NSString).lastPathComponent, icon: "folder-open").lineLimit(1).truncationMode(.middle) }.csButton().help(folder.isEmpty ? "The agent works in this folder" : folder)
                Spacer(minLength: 0)
                Button { start(agent) } label: {
                    HStack(spacing: 6) {
                        if let agent { CSAgentMark(id: agent.logo, size: 14, isInk: true) }
                        CSMacCount(agent.map { "Open \($0.name)" } ?? "No agent on this Mac")
                    }
                }.csButton(.primary).fixedSize().disabled(agent == nil || folder.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Opens the agent in Terminal with this text")
            }
            if let problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true) }
        }
        .task { if preference.installed == nil { await preference.look() } }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.prompt = "Use this folder"
        if !folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: folder) }
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
    private func start(_ agent: CStateAgentLauncher.Agent?) {
        guard let agent else { return }
        do { try CStateAgentLauncher.start(agent, prompt: text, directory: URL(fileURLWithPath: folder)); text = ""; problem = nil }
        catch { problem = error.localizedDescription }
    }
}
