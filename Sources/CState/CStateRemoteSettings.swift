import LocalAuthentication
import SwiftUI

// Settings, Remote control: what each iPhone and iPad may do on this Mac, what macOS still needs, and every session.
// The rights for the screen live in cState Remote, which asks for Touch ID itself. This page asks for the other ones.

#if !APP_STORE
@MainActor final class CStateRemoteModel: ObservableObject {
    struct Device: Decodable, Identifiable, Equatable { var id: String, name: String, levels: [String], key: Bool, lastUsed: String? }
    struct Session: Decodable, Identifiable, Equatable { var id: String, device: String, name: String, level: String, started: String, ended: String?, path: String?, reason: String? }
    struct Report: Decodable, Equatable { var devices: [Device], offers: [String], missing: [String: String], unlock: Bool, sessions: [Session] }
    struct Shell: Decodable, Identifiable, Equatable { var id: String, title: String?, folder: String?, started: Double?, busy: Bool?, attached: Bool?, on: String? }
    private struct Sessions: Decodable { var sessions: [Session] }
    private struct Shells: Decodable { var terminals: [Shell] }

    @Published private(set) var report: Report?
    @Published private(set) var past: [Session] = []
    @Published private(set) var shells: [Shell] = []
    @Published private(set) var problem: String?
    @Published private(set) var busy = false

    func load() async {
        guard CSEngine.isUsed else { return }
        do {
            let new = try JSONDecoder().decode(Report.self, from: await CSLink.send(CSLocation.hereID, "GET", "v1/remote"))
            if new != report { report = new }
            let all = try JSONDecoder().decode(Sessions.self, from: await CSLink.send(CSLocation.hereID, "GET", "v1/remote/sessions")).sessions.filter { $0.ended != nil }
            if all != past { past = all }
            let open = try JSONDecoder().decode(Shells.self, from: await CSLink.send(CSLocation.hereID, "GET", "v1/remote/terminals")).terminals
            if open != shells { shells = open }
            if !busy { problem = nil }
        } catch is CancellationError {} catch { if report == nil { problem = error.localizedDescription } }
    }
    func set(_ level: CStateRemoteLevel, _ on: Bool, for device: Device) async {
        var levels = Set(device.levels)
        if on { levels.insert(level.rawValue) } else { levels.remove(level.rawValue) }
        // Control shows the screen too.
        if on, level == .control { levels.insert(CStateRemoteLevel.look.rawValue) }
        if !on, level == .look { levels.remove(CStateRemoteLevel.control.rawValue) }
        await change {
            if on, !level.isScreen { try await Self.confirm("allow \(device.name) to use \(level.title.lowercased()) on this Mac") }
            try await CSLink.send(CSLocation.hereID, "PUT", "v1/remote/devices/\(device.id)", json: CSLink.body(["levels": levels.sorted()]), timeout: 95)
        }
        // The switch alone does nothing while macOS blocks it, so the way to System Settings opens at once.
        if on, level.isScreen, problem == nil, let need = [CStateRemoteLevel.look, .control].first(where: { levels.contains($0.rawValue) && isBlocked($0) }) { await permission(need.rawValue) }
    }
    func isBlocked(_ level: CStateRemoteLevel) -> Bool { report?.missing[level.rawValue] == "permission" }
    func setUnlock(_ on: Bool) async { await change { try await CSLink.send(CSLocation.hereID, "PUT", "v1/remote/unlock", json: CSLink.body(["on": on]), timeout: 95) } }
    func permission(_ level: String) async { await change { try await CSLink.send(CSLocation.hereID, "POST", "v1/remote/permission", json: CSLink.body(["level": level]), timeout: 95) } }
    /// The terminal comes to a window here. The phone sees where it went and can take it back.
    func open(_ shell: Shell) async { await change { try await CSLink.send(CSLocation.hereID, "POST", "v1/remote/terminals/\(shell.id)/open", timeout: 20) } }
    func end(_ shell: Shell) async { await change { try await CSLink.send(CSLocation.hereID, "DELETE", "v1/remote/terminals/\(shell.id)") } }
    func stop() async { await change { try await CSLink.send(CSLocation.hereID, "DELETE", "v1/remote/sessions") } }

    private func change(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true; problem = nil
        var said: String?
        do { try await work() } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {} catch { said = error.localizedDescription }
        await load()
        busy = false; problem = said
    }
    /// Somebody at the open Mac must not be able to give a phone a terminal.
    private static func confirm(_ reason: String) async throws { _ = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) }
}

enum CStateRemoteLevel: String, CaseIterable, Identifiable {
    case actions, terminal, ports, look, control
    var id: String { rawValue }
    var title: String {
        switch self { case .actions: "Shortcuts and apps"; case .terminal: "Terminal"; case .ports: "Local sites"; case .look: "Screen"; case .control: "Control" }
    }
    var note: String {
        switch self {
        case .actions: "Run shortcuts, open and quit apps, change the volume, use the clipboard"
        case .terminal: "Run any command as you. It asks for Face ID."
        case .ports: "Open what runs on localhost. It asks for Face ID."
        case .look: "See the screen, a window or a virtual desktop"
        case .control: "Click and type on this Mac. It asks for Face ID."
        }
    }
    var icon: String {
        switch self { case .actions: "lightning"; case .terminal: "terminal-window"; case .ports: "globe"; case .look: "monitor"; case .control: "cursor-click" }
    }
    var isScreen: Bool { self == .look || self == .control }
}

/// Restart and shut down from another device need one answer to macOS. Here the person gives it while they sit at the Mac.
private struct CStatePowerPermission: View {
    @ObservedObject private var power = CStatePowerDown.shared
    @State private var asks = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSection("Restart and shut down")
            CSMacItem(title: "From your other devices", note: note) { CSIcon("power").foregroundStyle(CSMac.icon) } trail: {
                switch power.permission {
                case .allowed: CSBadge(text: "Allowed", tone: .green)
                case .refused:
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
                    }.csButton()
                case .notAsked, .unknown:
                    Button(asks ? "Waiting for macOS…" : "Allow…") { asks = true; Task { await power.askPermission(); asks = false } }.csButton(.primary).disabled(asks)
                }
            }
        }
        .task { while !Task.isCancelled { if !asks { await power.loadPermission() }; try? await Task.sleep(for: .seconds(3)) } }
    }
    private var note: String {
        switch power.permission {
        case .allowed: "cState closes your apps, and names each one that stays open."
        case .refused: "macOS blocks it. Under Automation, cState, turn on loginwindow."
        case .notAsked, .unknown: "macOS asks one time if cState may control loginwindow. Without it, this Mac stays on."
        }
    }
}

struct CStateRemoteSettings: View {
    let showDevices: () -> Void
    @StateObject private var model = CStateRemoteModel()
    @AppStorage(CSLink.directKey) private var direct = true
    @State private var showsAll = false
    @State private var ending: CStateRemoteModel.Shell?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !CSEngine.isUsed { none("Connect an iPhone or iPad first", "Open Devices on this Mac and scan the code with cState on the iPhone.", button: "Open Devices", showDevices) }
                else if let report = model.report { content(report) }
                else if let problem = model.problem { none("Remote control did not load", problem, button: "Try again") { Task { await model.load() } } }
                else { CSMacNone("Loading…") }
                CStatePowerPermission()
            }.padding(.horizontal, 28).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
                .animation(reduceMotion ? nil : CSMac.ease(0.22), value: model.report)
        }
        // The list follows what a phone does now.
        .task { while !Task.isCancelled { await model.load(); try? await Task.sleep(for: .seconds(3)) } }
    }

    @ViewBuilder private func content(_ report: CStateRemoteModel.Report) -> some View {
        if let problem = model.problem { Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.bottom, 10) }
        if !report.sessions.isEmpty {
            CSMacSection("Open now", first: true)
            ForEach(report.sessions) { row($0); CSMacLine() }
            Button("Stop everything") { Task { await model.stop() } }.csButton(.primary).padding(.top, 10)
        }
        if !model.shells.isEmpty { terminals }
        if !direct { CSMacItem("Direct is off", note: "Your iPhone cannot reach this Mac itself. Turn on Direct in This Mac.") { CSIcon("warning-circle").foregroundStyle(CSTone.amber.text) } }
        if report.devices.isEmpty { none("No iPhone or iPad of yours is connected", "Scan the code in Devices with cState on the iPhone.", button: "Open Devices", showDevices) }
        if report.offers.contains("look"), !report.devices.isEmpty { permissions }
        ForEach(report.devices) { device in
            CSMacSection(device.name)
            if !device.key {
                CSMacItem("Open this Mac in cState on \(device.name)", note: "It then sends its key, and you can allow more than actions here.") { CSIcon("key").foregroundStyle(CSMac.icon) }
                CSMacLine()
            }
            ForEach(CStateRemoteLevel.allCases.filter { report.offers.contains($0.rawValue) }) { level in
                let on = device.levels.contains(level.rawValue)
                CSMacSwitchRow(title: level.title, note: on && model.isBlocked(level) ? "On, but macOS still blocks it. Press Set up under macOS permissions." : level.note, icon: level.icon, isOn: on) { Task { await model.set(level, !on, for: device) } }
                    .disabled(model.busy || !device.key && level != .actions && !on)
                CSMacLine()
            }
        }
        if report.offers.contains("look"), report.devices.contains(where: { $0.levels.contains("control") }) {
            CSMacSection("Lock screen")
            CSMacSwitchRow(title: "Unlock from the phone", note: "You type the password of this Mac on the phone. cState does not keep it.", icon: "lock-key", isOn: report.unlock) { Task { await model.setUnlock(!report.unlock) } }.disabled(model.busy)
        }
        if !model.past.isEmpty {
            CSMacSection("Last 90 days", corner: String(model.past.count))
            ForEach(model.past.prefix(showsAll ? 500 : 5)) { row($0); CSMacLine() }
            if model.past.count > 5, !showsAll { Button("Show all") { showsAll = true }.csButton().padding(.top, 10) }
        }
        Text("cState keeps who, when and which way. It keeps no picture, no key and no command. A terminal can do everything that you can do on this Mac, so allow it only on a device with a passcode.")
            .csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
    }

    /// The shells that a phone started. They go on without it, so this is the place to pick one up or to end it.
    @ViewBuilder private var terminals: some View {
        CSMacSection("Terminals", first: model.report?.sessions.isEmpty ?? true)
        ForEach(model.shells) { shell in
            CSMacItem(title: shell.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Terminal", note: note(shell), noteTone: shell.busy == true ? .green : nil) {
                CSIcon("terminal-window").foregroundStyle(CSMac.icon)
            } trail: {
                Button("Continue here") { Task { await model.open(shell) } }.csButton(.primary).disabled(model.busy).help("Opens this terminal in a window on this Mac")
                Button("End…") { ending = shell }.csButton().disabled(model.busy)
            }
            CSMacLine()
        }
        .confirmationDialog("End this terminal?", isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }), presenting: ending) { shell in
            Button("End terminal", role: .destructive) { Task { await model.end(shell) } }
        } message: { Text($0.busy == true ? "A program still runs in it. It stops too." : "The shell stops, also on the phone.") }
    }
    private func note(_ shell: CStateRemoteModel.Shell) -> String {
        [shell.busy == true ? "Busy" : "Idle", shell.folder.map { ($0 as NSString).abbreviatingWithTildeInPath }, shell.on.flatMap { $0.isEmpty ? nil : "open on \($0)" }].compactMap { $0 }.joined(separator: ", ")
    }

    /// Always here, also when all is well: the phone sends people to this place.
    @ViewBuilder private var permissions: some View {
        CSMacSection("macOS permissions", first: model.report?.sessions.isEmpty ?? true && model.shells.isEmpty && direct)
        permission(.look, "See the screen", allowed: "macOS lets cState show this Mac on your phone.")
        CSMacLine()
        permission(.control, "Click and type", allowed: "macOS lets cState Remote use the pointer and the keyboard.")
        CSMacLine()
        Text("cState does not use Remote Management or Screen Sharing of macOS. You can leave both off.")
            .csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
    }
    private func permission(_ level: CStateRemoteLevel, _ title: String, allowed: String) -> some View {
        let blocked = model.isBlocked(level)
        return CSMacItem(title: title, note: blocked ? "macOS blocks it. cState shows you the steps." : allowed, noteTone: blocked ? .amber : nil) { CSIcon(level.icon).foregroundStyle(CSMac.icon) } trail: {
            if blocked { Button("Set up…") { Task { await model.permission(level.rawValue) } }.csButton(.primary).disabled(model.busy).transition(.opacity) }
            else { CSBadge(text: "Allowed", tone: .green).transition(.opacity) }
        }
    }

    private func row(_ session: CStateRemoteModel.Session) -> some View {
        let level = CStateRemoteLevel(rawValue: session.level), started = CSCloudDate.parse(session.started), ended = CSCloudDate.parse(session.ended)
        let way = session.path == "relay" ? "through a relay" : session.path == "direct" ? "direct" : nil
        let time = ended == nil ? "Since \(started?.formatted(date: .omitted, time: .shortened) ?? "")" : [started?.formatted(date: .abbreviated, time: .shortened), started.flatMap { from in ended.map { Self.length($0.timeIntervalSince(from)) } }].compactMap { $0 }.joined(separator: ", ")
        return CSMacItem(title: "\(session.name), \((level?.title ?? session.level).lowercased())", note: [time, way, session.reason == "stopped" ? "you stopped it" : nil].compactMap { $0 }.joined(separator: ", "), noteTone: ended == nil ? .green : nil) {
            CSIcon(level?.icon ?? "monitor").foregroundStyle(CSMac.icon)
        } trail: { EmptyView() }
    }
    private static func length(_ seconds: TimeInterval) -> String { Duration.seconds(max(1, seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)) }

    private func none(_ title: String, _ note: String, button: String, _ action: @escaping () -> Void) -> some View {
        CSMacItem(title: title, note: note) { CSIcon("devices").foregroundStyle(CSMac.icon) } trail: { Button(button, action: action).csButton(.primary) }
    }
}
#endif
