import AppKit
import SwiftUI

// The AI apps that may use cState: the ones on this Mac, and the ones that came through cState Cloud.
// `cstate connect` of the bundled command writes the settings of an app. The App Store build cannot start other programs, so it has only the Cloud part.

#if !APP_STORE
@MainActor final class CStateConnections: ObservableObject {
    static let shared = CStateConnections()

    /// One app of `cstate connect --json`.
    struct App: Decodable, Equatable, Identifiable {
        struct Agent: Decodable, Equatable { let id: String; var monitors: Bool?; var seenAt: String?; let ended: Bool }
        let id: String, name: String
        /// "none", "connected", or "other" when another server has the name cstate.
        let state: String
        /// The exact change that Connect makes.
        let change: String
        var agent: Agent?
        var works: Bool { state == "connected" && agent?.ended != true }
        var note: String {
            switch state {
            case "other": return "It has another server with the name cstate"
            case "connected" where agent?.ended == true: return "Its access ended"
            case "connected": return CSCloudDate.parse(agent?.seenAt).map { "Connected · last used \(CSFormat.ago($0))" } ?? "Connected · not used yet"
            default: return "Not connected"
            }
        }
        var logo: String { id == "claude" ? "claude-code" : id == "cursor" ? "cursor-agent" : id }
    }

    @Published private(set) var apps: [App]?
    @Published private(set) var doing: String?
    @Published private(set) var problem: String?

    func load() async {
        do { apps = try JSONDecoder().decode([App].self, from: Data(try await CStateCommand.shared.cli(["connect", "--json"]).utf8)) }
        catch { problem = error.localizedDescription }
    }
    /// Also replaces another server with this name, because the person saw the change first.
    func connect(_ app: App) async { await work(app, app.state == "other" ? ["connect", app.id, "--replace"] : ["connect", app.id]) }
    func disconnect(_ app: App) async { await work(app, ["disconnect", app.id]) }
    private func work(_ app: App, _ arguments: [String]) async {
        guard doing == nil else { return }
        doing = app.id; problem = nil
        defer { doing = nil }
        do { _ = try await CStateCommand.shared.cli(arguments) } catch { problem = error.localizedDescription }
        await load()
    }
}
#endif

/// The section on the Automation tab.
struct CStateConnectionsSection: View {
    @ObservedObject private var cloud = CSCloud.shared
    @State private var cloudList = false
    #if !APP_STORE
    @ObservedObject private var command = CStateCommand.shared
    @ObservedObject private var local = CStateConnections.shared
    @State private var asking: CStateConnections.App?
    #endif

    var body: some View {
        CSMacSection("Connections").padding(.top, 6)
        CSMacGrid {
            #if !APP_STORE
            if command.isBundled { apps }
            #endif
            row {
                item("Claude, ChatGPT and scripts", cloud.signedIn ? "They reach your account through cState Cloud" : "Sign in to cState to connect them", icon: "cloud") {
                    Button { if cloud.signedIn { cloudList = true } else { CSAccountUI.shared.signingIn = true } } label: { Text(cloud.signedIn ? "Show…" : "Sign in") }.csButton()
                        .sheet(isPresented: $cloudList) { CSConnectionsScreen() }
                }
            }
        }
        #if !APP_STORE
        .task { if command.isBundled { await local.load() } }
        .confirmationDialog(asking.map { "Connect \($0.name)?" } ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { app in
            Button(app.state == "other" ? "Replace and connect" : "Connect") { Task { await local.connect(app) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("\($0.name) can then use your prompts, ask you, and change the monitors on this Mac. cState makes this change:\n\n\($0.change)") }
        #endif
        #if !APP_STORE
        if command.isBundled, let problem = local.problem, case .ready = command.node {
            Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 8)
        }
        #endif
    }

    #if !APP_STORE
    @ViewBuilder private var apps: some View {
        switch command.node {
        case .missing, .old: row { item("AI apps on this Mac", "This needs Node.js 20 or later", icon: "robot") { EmptyView() } }
        case .unknown, .ready:
            if let apps = local.apps {
                if apps.isEmpty { row { item("No AI app found", "cState connects Claude Code, Codex, OpenCode, Claude and Cursor", icon: "robot") { EmptyView() } } }
                ForEach(apps) { app in
                    row {
                        CSMacItem(title: app.name, note: app.note, lead: {
                            CSAgentMark(id: app.logo, size: 20).foregroundStyle(CSMac.icon)
                        }, trail: {
                            if local.doing == app.id { ProgressView().controlSize(.small) }
                            else if app.works { Button { Task { await local.disconnect(app) } } label: { Text("Disconnect") }.csButton() }
                            else { Button { asking = app } label: { Text("Connect…") }.csButton() }
                        }).disabled(local.doing != nil)
                    }
                }
            } else if local.problem == nil { row { item("AI apps on this Mac", "Looking for them…", icon: "robot") { EmptyView() } } }
        }
    }
    #endif
    private func row<Row: View>(@ViewBuilder _ content: () -> Row) -> some View { VStack(spacing: 0) { CSMacLine(); content() } }
    private func item<Trail: View>(_ title: String, _ note: String, icon: String, @ViewBuilder trail: () -> Trail) -> some View {
        CSMacItem(title: title, note: note, lead: { CSIcon(icon, size: 20).foregroundStyle(CSMac.icon) }, trail: trail)
    }
}
