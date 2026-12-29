import Charts
import SwiftUI

// Another Mac of the person, opened from Devices: its figures, the commands an iPhone can send, and its history.
// A Mac reaches another Mac the way the iPhone does: through the cState account when that Mac reports there,
// otherwise through the private iCloud. The other Mac runs a command once, also when it arrives twice.

/// Sends commands from this Mac to another Mac, and waits for the answer.
@MainActor
final class CStateMacRemote: ObservableObject {
    static let shared = CStateMacRemote()
    /// The newest command of each Mac and how far it is.
    @Published private(set) var states: [String: CSCommandState] = [:]
    private var watches: [String: Task<Void, Never>] = [:]
    private let cloud = CompanionCloudStore()

    /// `newest` gives the last report of a Mac, after `refresh`.
    func send(_ action: CompanionRemoteAction, to mac: CompanionMacStatus, viaAccount: Bool, parameters: [String: String] = [:], refresh: @escaping () async -> Void, newest: @escaping () async -> CompanionMacStatus?) {
        let id = mac.deviceID
        guard states[id]?.holdsControls != true else { return }
        watches[id]?.cancel()
        let now = Date()
        let command = CompanionRemoteCommand(id: UUID(), targetDeviceID: id, action: action, parameters: parameters,
                                             requesterDeviceID: CompanionMachineFingerprint.deviceID(), nonce: UUID().uuidString,
                                             createdAt: now, expiresAt: now.addingTimeInterval(90), policyVersion: 1)
        states[id] = CSCommandState(id: command.id, device: id, name: mac.displayName, action: action, parameters: parameters, route: viaAccount ? .account : .iCloud)
        Task {
            do {
                let result: CompanionRemoteResult?
                if viaAccount {
                    let json = String(decoding: try CompanionJSON.encoder.encode(command), as: UTF8.self)
                    let queued = try await CSCloud.shared.queueMacCommand(mac: id, json: json)
                    follow(command, .waiting)
                    result = await waitForAccount(mac: id, id: queued)
                } else {
                    try await cloud.send(command)
                    follow(command, .waiting)
                    result = await waitForICloud(command.id)
                }
                follow(command, result.map { CSCommandState.answered($0, command, on: mac) } ?? CSCommandState.silent(mac.displayName))
                if let result, result.executed, action == .restartMac || action == .shutdownMac { watch(command, answeredAt: result.completedAt, newest: newest) }
            } catch {
                follow(command, .failed("The command did not leave this Mac. \(error.localizedDescription)"))
            }
            if ![.sleepMac, .restartMac, .shutdownMac].contains(action) { await refresh() }
        }
    }
    func close(_ id: String) { watches[id]?.cancel(); states[id] = nil }

    /// Changes the shown command, when it is still the newest one of its Mac. A command that worked leaves by itself.
    private func follow(_ command: CompanionRemoteCommand, _ phase: CSCommandState.Phase) {
        guard var state = states[command.targetDeviceID], state.id == command.id else { return }
        state.phase = phase
        states[state.device] = state
        guard case .done = phase, !state.isPower else { return }
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if states[state.device]?.id == state.id { states[state.device] = nil }
        }
    }

    /// The Mac cannot say that it is off. Its silence does, and a new report says that it is on again.
    private func watch(_ command: CompanionRemoteCommand, answeredAt: Date, newest: @escaping () async -> CompanionMacStatus?) {
        let id = command.targetDeviceID, start = Date()
        watches[id] = Task {
            while !Task.isCancelled, Date().timeIntervalSince(start) < 1_800 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let state = states[id], state.id == command.id else { return }
                let mac = await newest()
                guard !Task.isCancelled else { return }
                switch CSCommandState.verdict(answeredAt: answeredAt, elapsed: Date().timeIntervalSince(start), newest: mac) {
                case .unclear: continue
                case .back: follow(command, .done("\(state.name) is on again.")); return
                case .on(let report?): follow(command, .blocked(report)); return
                case .on(nil): follow(command, .failed("\(state.name) still reports. It did not go off.")); return
                case .off:
                    guard command.action == .restartMac else { follow(command, .done("\(state.name) is off. It stopped reporting.")); return }
                    if state.phase != .returning { follow(command, .returning) }
                }
            }
        }
    }

    private func waitForAccount(mac: String, id: Int) async -> CompanionRemoteResult? {
        let end = Date().addingTimeInterval(75)
        while Date() < end {
            // The command is on its way, so a short gap in the network does not end the wait.
            if let answer = try? await CSCloud.shared.macCommand(mac: mac, id: id) {
                switch answer.state {
                case "done":
                    guard let text = answer.result?.data else { return nil }
                    return try? CompanionJSON.decoder.decode(CompanionRemoteResult.self, from: Data(text.utf8))
                case "failed", "expired": return nil
                default: break
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return nil
    }

    private func waitForICloud(_ id: UUID) async -> CompanionRemoteResult? {
        let end = Date().addingTimeInterval(75)
        while Date() < end {
            if let result = try? await cloud.fetchCommandResult(for: id) { return result }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }

    /// The newest report of a Mac, from where its commands travel.
    func status(of id: String, viaAccount: Bool) async -> CompanionMacStatus? {
        if viaAccount { return (try? await CSCloud.shared.linkedMacs())?.compactMap(\.companionStatus).first { $0.deviceID == id } }
        return (try? await cloud.fetchMacs())?.first { $0.deviceID == id }
    }

    /// The history the other Mac publishes: energy and agent time. Nil when it keeps no history.
    func history(of id: String, viaAccount: Bool) async -> CompanionHistorySnapshot? {
        if viaAccount {
            guard let text = try? await CSCloud.shared.macHistory(id: id) else { return nil }
            return try? CompanionJSON.decoder.decode(CompanionHistorySnapshot.self, from: Data(text.utf8))
        }
        return try? await cloud.fetchHistory(for: id)
    }
}

/// One other Mac. `status` is the newest report; `viaAccount` says which way commands travel.
struct CStateOtherMacPage: View {
    let status: CompanionMacStatus
    let viaAccount: Bool
    let cloudMacs: CStateCloudMacs?
    let back: () -> Void
    @ObservedObject private var remote = CStateMacRemote.shared
    @AppStorage("csKeepAwakeDurationV1") private var duration = "1 h"
    @State private var asking: CompanionRemoteAction?
    /// Shut down asks a second time, because a Mac that is off cannot be woken from here.
    @State private var confirmOff = false
    @State private var isForced = false
    @State private var showsApps = false
    @State private var wakeNote: String?
    @State private var limits = false
    @State private var confirmRemove = false
    @State private var history: CompanionHistorySnapshot?
    private static let durations = ["30 min", "1 h", "2 h", "4 h", "No end"]
    private static let seconds: [String: Int] = ["30 min": 1800, "1 h": 3600, "2 h": 7200, "4 h": 14_400]

    private var mac: CompanionMacStatus { status }
    private var locked: Bool { mac.isStale || command?.holdsControls == true }
    private var command: CSCommandState? { remote.states[mac.deviceID] }

    private func send(_ action: CompanionRemoteAction, _ parameters: [String: String] = [:]) {
        let id = mac.deviceID, viaAccount = viaAccount
        remote.send(action, to: mac, viaAccount: viaAccount, parameters: parameters, refresh: { [cloudMacs] in
            await CSDevicesModel.shared.refresh()
            cloudMacs?.reload()
        }, newest: { await CStateMacRemote.shared.status(of: id, viaAccount: viaAccount) })
    }

    var body: some View {
        CSMacPage(maxWidth: CSMacColumns.maxPage) {
            header
            if mac.isStale { wake }
            if let command {
                CSCommandCard(state: command, again: { send(command.action, command.parameters) }, showApps: { showsApps = true }, close: { remote.close(command.device) })
                    .csWidth(460).padding(.top, 12)
            } else if let report = mac.power, Date().timeIntervalSince(report.at) < 900 {
                // A shutdown that stopped later, or whose answer did not reach this Mac.
                CSProblem(text: report.message).padding(.top, 8)
            }
            CSMacColumns {
                VStack(alignment: .leading, spacing: 0) { figures }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) { controls }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) { details }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.top, 18)
            if let history, history.historyEnabled { CStateOtherMacHistory(history: history).padding(.top, 24) }
            Button(role: .destructive) { confirmRemove = true } label: { CSLabel(viaAccount ? "Remove from account" : "Remove from iCloud", icon: "trash") }
                .csButton().foregroundStyle(CSTone.red.text).padding(.top, 24)
        }
        .task(id: mac.deviceID) { history = await remote.history(of: mac.deviceID, viaAccount: viaAccount) }
        .sheet(isPresented: $limits) {
            if let safety = mac.safety { CStateLidLimitsSheet(name: mac.displayName, safety: safety) { send(.setSafetyPreferences, $0) } }
        }
        .confirmationDialog(asking.map { "\(Self.title($0)) \(mac.displayName)?" } ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { action in
            Button(Self.title(action), role: action.isDestructive ? .destructive : nil) { if action == .shutdownMac { isForced = false; confirmOff = true } else { send(action) } }
            if mac.capabilities.canForcePower == true, action == .restartMac { Button("Force Restart", role: .destructive) { send(action, ["force": "true"]) } }
            if mac.capabilities.canForcePower == true, action == .shutdownMac { Button("Force Shut Down", role: .destructive) { isForced = true; confirmOff = true } }
            Button("Cancel", role: .cancel) {}
        } message: { action in Text(Self.warning(action) + (mac.capabilities.canForcePower == true && [.restartMac, .shutdownMac].contains(action) ? " An app with unsaved work can stop it. Force ends such an app after 5 seconds, and its unsaved work is lost." : "")) }
        .alert("Really shut down \(mac.displayName)?", isPresented: $confirmOff) {
            Button(isForced ? "Force Shut Down" : "Shut Down", role: .destructive) { send(.shutdownMac, isForced ? ["force": "true"] : [:]) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It stays off until someone presses its power button." + (isForced ? " Unsaved work is lost." : "")) }
        .modifier(CSOpenAppsHost(state: command, isShown: $showsApps) { send($0.action, $1) })
        .confirmationDialog("Remove \(mac.displayName)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(viaAccount ? "It leaves your account. It shows again when cState on that Mac reports." : "This removes its status, history and waiting commands from your private iCloud. It shows again when cState on that Mac reports.")
        }
    }

    /// A sleeping Mac cannot read a command. This Mac wakes it when both share a network; otherwise another awake Mac there does.
    @ViewBuilder private var wake: some View {
        let here = CStateWake.info()
        if let target = mac.wake, target.enabled != false {
            let local = here?.network == target.network
            let waker = local ? nil : mac.waker(in: CSDevicesModel.shared.otherMacs)
            if local || waker != nil {
                HStack(spacing: 10) {
                    Button { wakeNow(local: local, waker: waker) } label: { CSLabel("Wake", icon: "power") }.csButton(.primary).disabled(waker.map { remote.states[$0.deviceID]?.holdsControls == true } ?? false)
                    Text(local ? "This Mac sends a wake packet on your network." : "\(waker!.displayName) wakes it over its network.").csFont(.callout).foregroundStyle(CSColor.secondary)
                }.padding(.bottom, 8)
                if let wakeNote { Text(wakeNote).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.bottom, 8) }
                // The other Mac does the work, so its answer shows here.
                if let waker, let asked = remote.states[waker.deviceID], asked.action == .wakeMac {
                    CSCommandCard(state: asked, again: { wakeNow(local: false, waker: waker) }, showApps: {}, close: { remote.close(waker.deviceID) }).csWidth(460).padding(.bottom, 8)
                }
            }
        } else if mac.wake?.enabled == false {
            Text("To wake it from here, turn on Wake for network access in its System Settings, Battery or Energy.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.bottom, 8)
        }
    }

    private func wakeNow(local: Bool, waker: CompanionMacStatus?) {
        guard let target = mac.wake else { return }
        if local {
            do {
                try CStateWake.send(hardwareAddress: target.hardwareAddress, broadcast: target.broadcast)
                wakeNote = "Wake packet sent. \(mac.displayName) reports again once it is awake."
            } catch { wakeNote = error.localizedDescription }
        } else if let waker {
            remote.send(.wakeMac, to: waker, viaAccount: CSDevicesModel.shared.otherMacs.contains { $0.deviceID == waker.deviceID }, parameters: mac.wakeParameters,
                        refresh: { await CSDevicesModel.shared.refresh() }, newest: { nil })
        }
    }

    private func remove() {
        if viaAccount {
            Task { try? await CSCloud.shared.unlinkMac(id: mac.deviceID); await CSDevicesModel.shared.refresh(); back() }
        } else if let cloudMacs {
            cloudMacs.remove(mac); back()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            CSIcon("laptop", size: 22).foregroundStyle(CSMac.icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(mac.displayName).csFont(.title3, .bold)
                CSStateText(text: (mac.isStale ? "Last seen " : "Updated ") + CSFormat.ago(mac.lastSeen) + (viaAccount ? " · through your cState account" : " · through iCloud"), tone: mac.isStale ? .grey : .green)
                    .csFont(.callout).foregroundStyle(CSColor.secondary)
            }
            Spacer(minLength: 0)
            if let percent = mac.batteryPercent { CSMacBattery(percent: Int(percent.rounded()), charging: mac.isCharging, isOld: mac.isStale) }
        }.padding(.bottom, 14)
    }

    @ViewBuilder private var figures: some View {
        MonitorBotSection(title: "Now") {
            CStateDeviceValue(title: "Heat", icon: "thermometer", value: mac.cooling?.temperatureCelsius.map(Self.degrees) ?? mac.thermalState.capitalized)
            CStateDeviceValue(title: "Power", icon: "lightning", value: [mac.estimatedWatts.map { "\(Int($0.rounded())) W" }, mac.chargingWatts.map { "charging at \(Int($0.rounded())) W" }].compactMap { $0 }.joined(separator: ", ").ifEmpty("—"))
            if let battery = mac.batteryText { CStateDeviceValue(title: "Battery", icon: mac.batteryIcon, value: battery + (mac.chargerIsTooWeak == true ? " · Charger too weak" : ""), tone: mac.batteryIsLow ? .red : nil) }
            if let cpu = mac.systemLoad?.cpuPercent, cpu.isFinite { CStateDeviceValue(title: "CPU", icon: "cpu", value: "\(Int(cpu.rounded())) %") }
            if let memory = mac.systemLoad?.memoryPercent { CStateDeviceValue(title: "Memory", icon: "memory", value: "\(Int(memory.rounded())) %") }
            CStateDeviceValue(title: "Display", icon: "monitor", value: mac.displayAsleep ? "Asleep" : "Awake")
        }
        if let agents = mac.agents, !agents.isEmpty {
            MonitorBotSection(title: "Agents running") {
                ForEach(agents) { agent in CStateDeviceValue(title: agent.name, icon: "robot", value: agent.sessionCount == 1 ? "1 session" : "\(agent.sessionCount) sessions") }
            }.padding(.top, 22)
        }
        if let cooling = mac.cooling {
            MonitorBotSection(title: "Cooling") {
                CStateDeviceValue(title: "Control", icon: "fan", value: cooling.state)
                ForEach(cooling.fans, id: \.id) { fan in
                    CStateDeviceValue(title: "Fan \(fan.id + 1)", icon: "fan", value: "\(Int(fan.actualRPM.rounded())) rpm" + (fan.targetRPM.map { " of \(Int($0.rounded()))" } ?? "") + (fan.maximumRPM.map { ", max \(Int($0.rounded()))" } ?? ""))
                }
                if let message = cooling.message, !message.isEmpty { Text(message).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 6) }
            }.padding(.top, 22)
        }
    }

    @ViewBuilder private var controls: some View {
        let caps = mac.capabilities
        let session = mac.manualSession?.isActive == true
        if caps.canControlManualSession == true || caps.canSetKeepAwake {
            MonitorBotSection(title: "Keep awake") {
                if caps.canControlManualSession == true {
                    if session {
                        if let end = mac.manualSession?.endsAt { Text("Ends \(end.formatted(date: .omitted, time: .shortened))").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.vertical, 4) }
                        Button { send(.stopManualSession) } label: { CSLabel("End session", icon: "stop") }.csButton().padding(.vertical, 6)
                    } else {
                        CSMacSegmented(options: Self.durations.map { ($0, $0) }, selection: $duration, label: "Duration").padding(.vertical, 6)
                        Button {
                            send(.startManualSession, Self.seconds[duration].map { ["durationSeconds": String($0)] } ?? [:])
                        } label: { CSLabel("Start session", icon: "play") }.csButton(.primary).padding(.bottom, 6)
                    }
                }
                if caps.canSetKeepAwake {
                    if caps.canPreventSleepWithLidClosed == true {
                        CSMacSwitchRow(title: "With the lid closed", isOn: mac.awakeMode == "lidClosed") { send(.setKeepAwake, ["awakeMode": mac.awakeMode == "lidClosed" ? "preventSleep" : "lidClosed"]) }
                    }
                    CSMacSwitchRow(title: "While agents run", isOn: mac.automaticAgentAwakeEnabled) { send(.setKeepAwake, ["enabled": String(!mac.automaticAgentAwakeEnabled)]) }
                    CSMacSwitchRow(title: "Keep the display awake", isOn: mac.keepDisplayAwake) { send(.setKeepAwake, ["keepDisplayAwake": String(!mac.keepDisplayAwake)]) }
                    if caps.canSetSafetyPreferences == true, let safety = mac.safety {
                        CSMacControlRow(title: "Lid-closed limits", note: "Stops at \(safety.lidClosedMinimumBatteryPercent) % battery" + (safety.lidClosedRequiresExternalPower ? ", only while plugged in" : "")) {
                            Button("Change…") { limits = true }.csButton()
                        }
                    }
                }
            }.disabled(locked)
        }
        if caps.canSetCoolingProfile == true, let profiles = mac.cooling?.availableProfiles, profiles.count > 1 {
            MonitorBotSection(title: "Cooling profile") {
                CSMacSegmented(options: profiles.map { ($0, $0 == "aggressive" ? "Aggressive" : $0 == "maximum" ? "Maximum" : "System") },
                               selection: Binding(get: { command?.chosenCooling ?? mac.cooling?.profile ?? "systemControl" }, set: { send(.setCoolingProfile, ["profile": $0]) }), label: "Cooling").padding(.vertical, 6)
            }.padding(.top, 22).disabled(locked)
        }
        let display: [CompanionRemoteAction] = [.sleepDisplay, .wakeDisplay, .sleepDisplayUntilAgentsFinish, .lockMac, .panicStop].filter { caps.availableActions.contains($0) }
        if !display.isEmpty {
            MonitorBotSection(title: "Display") { actionButtons(display) }.padding(.top, 22).disabled(locked)
        }
        // The Mac refuses "when agents finish" while no agent runs, so the buttons wait for one.
        let agentsRun = (mac.confirmedActiveSessionCount ?? 0) > 0
        let power: [CompanionRemoteAction] = [
            caps.canSleepMac ? .sleepMac : nil, caps.canRestartMac ? .restartMac : nil, caps.canShutdownMac ? .shutdownMac : nil,
            agentsRun && caps.canSleepMacWhenAgentsFinish == true ? .sleepMacWhenAgentsFinish : nil,
            agentsRun && caps.canShutdownMacWhenAgentsFinish == true ? .shutdownMacWhenAgentsFinish : nil,
        ].compactMap { $0 }
        if !power.isEmpty {
            MonitorBotSection(title: "Power") {
                actionButtons(power)
                if let queued = mac.operatorSummary?.finishAction, let action = CompanionRemoteAction(rawValue: queued) {
                    Text("\(Self.title(action)): on").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 6)
                }
            }.padding(.top, 22).disabled(locked)
        }
    }

    private func actionButtons(_ actions: [CompanionRemoteAction]) -> some View {
        CSMacFlow {
            ForEach(actions, id: \.rawValue) { action in
                Button { if action.requiresConfirmation || action.isDestructive || Self.asks(action) { asking = action } else { send(action) } } label: {
                    CSLabel(Self.title(action), icon: Self.icon(action))
                }.csButton().foregroundStyle(action == .panicStop ? CSTone.red.text : Color.primary)
            }
        }.padding(.vertical, 6)
    }

    @ViewBuilder private var details: some View {
        MonitorBotSection(title: "Mac") {
            CStateDeviceValue(title: "cState", icon: "info", value: mac.build)
            CStateDeviceValue(title: "Uptime", icon: "clock", value: Self.uptime(mac.uptimeSeconds))
            CStateDeviceValue(title: "Power source", icon: "plug", value: mac.energySource.title)
            CStateDeviceValue(title: "Network", icon: "wifi-high", value: mac.network?.title ?? "Not reported")
            CStateDeviceValue(title: "Pressure", icon: "gauge", value: mac.thermalState.capitalized)
            if let start = mac.manualSession?.startedAt, mac.manualSession?.isActive == true { CStateDeviceValue(title: "Awake since", icon: "sun", value: start.formatted(date: .omitted, time: .shortened)) }
        }
        let sensors = mac.cooling?.sensors ?? []
        ForEach(CompanionTemperatureGroup.allCases, id: \.rawValue) { group in
            let list = sensors.filter { $0.group == group }
            if !list.isEmpty {
                MonitorBotSection(title: group.title) {
                    ForEach(list, id: \.key) { sensor in CStateDeviceValue(title: sensor.key, icon: "thermometer", value: Self.degrees(sensor.celsius), tone: sensor.celsius >= 85 ? .red : sensor.celsius >= 70 ? .amber : nil) }
                }.padding(.top, 22)
            }
        }
        if viaAccount {
            CSMacSyncSection(device: mac.deviceID, word: "Mac", isPhone: false, iCloudState: "Not used now").padding(.top, 22)
        }
    }

    private static func asks(_ action: CompanionRemoteAction) -> Bool { [.sleepMac, .sleepMacWhenAgentsFinish, .shutdownMacWhenAgentsFinish, .lockMac, .sleepDisplay].contains(action) }
    static func title(_ action: CompanionRemoteAction) -> String {
        switch action {
        case .sleepMac: "Sleep"
        case .restartMac: "Restart"
        case .shutdownMac: "Shut down"
        case .sleepMacWhenAgentsFinish: "Sleep when agents finish"
        case .shutdownMacWhenAgentsFinish: "Shut down when agents finish"
        case .sleepDisplay: "Blackout display"
        case .wakeDisplay: "Wake the display"
        case .sleepDisplayUntilAgentsFinish: "Blackout until agents finish"
        case .lockMac: "Lock"
        case .panicStop: "Stop all cState controls"
        case .wakeMac: "Wake"
        default: action.title
        }
    }
    private static func icon(_ action: CompanionRemoteAction) -> String {
        switch action {
        case .sleepMac: "moon"
        case .restartMac: "arrow-clockwise"
        case .shutdownMac: "power"
        case .sleepMacWhenAgentsFinish, .shutdownMacWhenAgentsFinish, .sleepDisplayUntilAgentsFinish: "clock"
        case .sleepDisplay: "moon"
        case .wakeDisplay: "monitor"
        case .lockMac: "lock-simple"
        case .wakeMac: "power"
        default: "stop"
        }
    }
    private static func warning(_ action: CompanionRemoteAction) -> String {
        switch action {
        case .sleepMac: "Agent work pauses until the Mac wakes."
        case .sleepMacWhenAgentsFinish: "The Mac sleeps when its last agent finishes."
        case .shutdownMacWhenAgentsFinish: "The Mac shuts down when its last agent finishes."
        case .panicStop: "Keep awake, display and cooling control end now. macOS decides again."
        case .lockMac: "The Mac asks for its password."
        case .sleepDisplay: "The screen turns off. The Mac keeps running."
        default: "Agent work on this Mac stops."
        }
    }
    private static func degrees(_ value: Double) -> String { "\(Int(value.rounded())) °C" }
    private static func uptime(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3_600
        return hours >= 24 ? "\(hours / 24) d \(hours % 24) h" : "\(hours) h"
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}

/// When the other Mac may stay awake with its lid closed.
private struct CStateLidLimitsSheet: View {
    let name: String
    let safety: CompanionSafetySettings
    let save: ([String: String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var floor: Int
    @State private var pluggedIn: Bool
    init(name: String, safety: CompanionSafetySettings, save: @escaping ([String: String]) -> Void) {
        self.name = name; self.safety = safety; self.save = save
        _floor = State(initialValue: safety.lidClosedMinimumBatteryPercent)
        _pluggedIn = State(initialValue: safety.lidClosedRequiresExternalPower)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lid-closed limits of \(name)").csFont(.title3, .bold)
            CSStepper("Stop at \(floor) % battery", value: $floor, in: 1...50)
            Toggle("Only while plugged in", isOn: $pluggedIn).csCheckbox()
            Text(safety.lidClosedAllowedNow ? "The Mac can stay awake with its lid closed now." : safety.lidClosedBlockReason ?? "The Mac sleeps now when its lid closes.")
                .csFont(.callout).foregroundStyle(CSColor.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.csButton().keyboardShortcut(.cancelAction)
                Button {
                    save(["lidClosedMinimumBatteryPercent": String(floor), "lidClosedRequiresExternalPower": String(pluggedIn)])
                    dismiss()
                } label: { CSLabel("Save", icon: "check") }
                .csButton(.primary).keyboardShortcut(.defaultAction)
                .disabled(floor == safety.lidClosedMinimumBatteryPercent && pluggedIn == safety.lidClosedRequiresExternalPower)
            }
        }
        .padding(20).csWidth(400)
    }
}

/// The other Mac's own history: power over the last day and agent hours per day.
private struct CStateOtherMacHistory: View {
    let history: CompanionHistorySnapshot
    var body: some View {
        let since = Date().addingTimeInterval(-86_400)
        let buckets = history.energyBuckets.filter { $0.bucketStart >= since && $0.averageWatts != nil }
        let days = history.agentDays.suffix(7)
        VStack(alignment: .leading, spacing: 18) {
            if !buckets.isEmpty {
                MonitorBotSection(title: "Power, last 24 hours") {
                    Chart(buckets) { bucket in
                        LineMark(x: .value("Time", bucket.bucketStart), y: .value("Watts", bucket.averageWatts ?? 0)).foregroundStyle(CSColor.ember)
                    }
                    .chartYAxisLabel("W").frame(height: 140).padding(.top, 6)
                }
            }
            if !days.isEmpty {
                MonitorBotSection(title: "Agent hours per day") {
                    Chart(Array(days)) { day in
                        BarMark(x: .value("Day", day.dayStart, unit: .day), y: .value("Hours", day.activeSeconds / 3_600)).foregroundStyle(CSColor.blue)
                    }
                    .chartYAxisLabel("h").frame(height: 140).padding(.top, 6)
                }
            }
        }
    }
}
