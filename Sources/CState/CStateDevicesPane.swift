import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

// The Devices pane: this Mac, the other Macs of the account and of the private iCloud, and the iPhones and iPads (plan 026).
// The phones report through the cState account, or through the private iCloud without one. iOS lets them report only while cState runs or when iOS wakes it,
// so every phone row shows the age of its report and never says "online".

struct CStateDevicesPane: View {
    @EnvironmentObject private var store: CSStore
    let navigation: CStateLocalNavigation
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject private var devices = CSDevicesModel.shared
    @ObservedObject private var cloud = CSCloud.shared
    @ObservedObject private var monitorAlerts = MonitorBotDeviceAlerts.shared
    @State private var signingIn = false
    @State private var removing: CSLinkedPhone?
    @State private var showsCode = false
    @AppStorage(CStatePhoneWatch.enabledKey) private var batteryAlerts = false
    @AppStorage(CStateChargerWatch.enabledKey) private var chargerAlerts = false
    @AppStorage(CStateDiskWatch.enabledKey) private var diskAlerts = false
    @AppStorage("csWidgetTipHiddenV1") private var hidesTip = false
    /// The switch that macOS did not allow.
    @State private var refusedAlert: String?
    @State private var isSeen = false

    var body: some View {
        Group {
            if let id = devices.opened, let phone = devices.phones.first(where: { $0.id == id }) {
                CStatePhoneDetail(phone: phone, devices: devices) { devices.opened = nil }.id(id)
                    .csPageBack(phone.name, to: "Devices") { devices.opened = nil }.csPageReopens { devices.opened = id }
            } else if let id = devices.openedMac, let found = otherMac(id) {
                CStateOtherMacPage(status: found.status, viaAccount: found.viaAccount, cloudMacs: model.cloudMacs) { devices.openedMac = nil }.id(id)
                    .csPageBack(found.status.displayName, to: "Devices") { devices.openedMac = nil }.csPageReopens { devices.openedMac = id }
            } else {
                list
            }
        }
        // Every 30 seconds while the pane is open. The phones themselves report less often.
        .csMacSeen { isSeen = $0 }
        .task(id: "\(cloud.signedIn) \(isSeen)") { if isSeen { await devices.poll(every: 30) } }
        .sheet(isPresented: $signingIn) { CSSignInSheet() }
    }

    /// The newest report of another Mac. A Mac on the account takes commands through it, as the iPhone does.
    private func otherMac(_ id: String) -> (status: CompanionMacStatus, viaAccount: Bool)? {
        if let linked = devices.macs.first(where: { $0.device_id == id }), let status = linked.companionStatus { return (status, true) }
        if let status = model.cloudMacs?.macs.first(where: { $0.deviceID == id }) { return (status, false) }
        return nil
    }

    private var otherMacs: [OtherMac] {
        let me = CompanionMachineFingerprint.deviceID()
        return devices.macs.filter { $0.device_id != me }.map(OtherMac.init)
    }

    private var list: some View {
        CSMacPage(maxWidth: CSMacColumns.maxPage) {
            CSMacSection("This Mac", first: true)
            CSMacGrid {
                Button { navigation.select(.thisMac) } label: {
                    CSMacItem(title: model.device?.machine.name ?? MacName.current ?? "This Mac", note: thisMacNote, chevron: true) {
                        CSIcon("laptop").foregroundStyle(CSMac.icon)
                    } trail: {
                        if let machine = model.device?.machine, let battery = machine.batteryPercent { CSMacBattery(percent: Int(battery.rounded()), charging: machine.isCharging) }
                    }
                }.buttonStyle(CSMacRowStyle())
                .contextMenu {
                    Button("Open This Mac") { navigation.select(.thisMac) }
                    Button("Copy Name") { CSClipboard.copy(model.device?.machine.name ?? MacName.current ?? "This Mac") }
                }
            }

            if let store = model.cloudMacs {
                CStateOtherMacs(linked: otherMacs, store: store, canOpen: { otherMac($0) != nil }) { CSMacNavigation.main.forget(); devices.openedMac = $0 }
            } else if !otherMacs.isEmpty {
                CSMacSection("Other Macs")
                CSMacRows(data: otherMacs) { mac in
                    Button { if otherMac(mac.id) != nil { CSMacNavigation.main.forget(); devices.openedMac = mac.id } } label: {
                        CSMacItem(title: mac.name, note: mac.note, noteTone: mac.tone, chevron: otherMac(mac.id) != nil) { CSIcon("laptop").foregroundStyle(CSMac.icon) } trail: { CStateMacWorkspaces(device: mac.id, name: mac.name) }
                    }.buttonStyle(CSMacRowStyle())
                    .contextMenu { Button("Copy Name") { CSClipboard.copy(mac.name) } }
                }
            }

            CSMacSection("iPhones and iPads")
            // The rows stay when a refresh fails. The error then says why they are old.
            CSMacRows(data: devices.phones) { phone in
                Button { CSMacNavigation.main.forget(); devices.opened = phone.id } label: {
                    CSMacItem(title: phone.name, note: phone.note(battery: false), noteTone: phone.tone, chevron: true) {
                        CSIcon(phone.icon).foregroundStyle(CSMac.icon)
                    } trail: {
                        if let status = phone.status, let percent = status.batteryPercent { CSMacBattery(percent: percent, charging: status.isCharging, isOld: phone.isStale) }
                    }
                    .foregroundStyle(phone.isStale ? CSColor.secondary : Color.primary)
                }.buttonStyle(CSMacRowStyle())
                .contextMenu { CSMacPhoneMenu(phone: phone, remove: { removing = phone }) { CSMacNavigation.main.forget(); devices.opened = phone.id } }
            }
            CSMacGrid { if !cloud.signedIn {
                CSMacItem(title: devices.phones.isEmpty ? "See your iPhone and iPad here" : "Ping and send from this Mac",
                          note: "Sign in to the same cState account on this Mac and on the iPhone or iPad.") {
                    CSIcon("user-circle").foregroundStyle(CSMac.icon)
                } trail: {
                    Button("Sign in") { signingIn = true }.csButton(devices.phones.isEmpty ? .primary : .quiet)
                }
            } else if let error = devices.error {
                CSMacItem(title: "The iPhones and iPads did not load", note: error) {
                    CSIcon("warning-circle").foregroundStyle(CSTone.red.text)
                } trail: {
                    Button("Try again") { Task { await devices.refresh() } }.csButton()
                }
            } else if !devices.loaded {
                CSMacNone("Loading…")
            } else if devices.phones.isEmpty {
                empty
            } }
            if !hidesTip, let phone = devices.needsWidget {
                let busy = devices.busy.contains(phone.id)
                CSTipCard(title: "Get more battery readings", text: "A cState widget on \(phone.name) reads its battery while cState is closed there.", close: { withAnimation(CSMotion.settle) { hidesTip = true } }) {
                    Button { Task { if await devices.send(.widget, to: phone, from: MacName.current ?? "your Mac") { withAnimation(CSMotion.settle) { hidesTip = true } } } } label: { CSTipLabel(text: "Send the steps", icon: "paper-plane-tilt") }
                        .buttonStyle(CSPressStyle()).disabled(busy).opacity(busy ? 0.6 : 1)
                } art: {
                    Color.clear.frame(width: 118).overlay(alignment: .top) { CSHomeStage(width: 118).padding(.top, 26) }.padding(.trailing, 32)
                }
                .frame(maxWidth: 520, alignment: .leading).padding(.top, 14).transition(.opacity)
            }
            if let note = devices.note { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 12) }
            if !store.isSample, let team = store.place.team, team.entitled { CSTeamDevicesSection(team: team) }
            alerts.padding(.top, 14)
        }
        .confirmationDialog("Remove \(removing?.name ?? "this device") from your account?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { phone in
            Button("Remove", role: .destructive) { Task { await devices.remove(phone) } }
            Button("Cancel", role: .cancel) {}
        } message: { phone in
            Text("It shows again when cState on the \(phone.deviceWord) reports. To stop that, turn off \"Show this \(phone.deviceWord) on my other devices\" on the \(phone.deviceWord).")
        }
        // The person comes back from System Settings: ask again, so the switch goes on without a second click.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if let refusedAlert { setAlerts(true, refusedAlert) } }
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSection("Alerts")
            CSMacGrid {
                if !devices.phones.isEmpty || !devices.otherMacs.isEmpty { CSMacSwitchRow(title: "Low battery", note: "When an iPhone, iPad or other Mac is at 20% or less", icon: "bell", isOn: batteryAlerts) { setAlerts(!batteryAlerts, CStatePhoneWatch.enabledKey) } }
                if CStateChargerWatch.hasBattery { CSMacSwitchRow(title: "Weak charger", note: "When the battery drains on the charger for 10 minutes", icon: "plug", isOn: chargerAlerts) { setAlerts(!chargerAlerts, CStateChargerWatch.enabledKey) } }
                CSMacSwitchRow(title: "Disk space", note: "When the disk is under your limit or fills fast", icon: "hard-drive", isOn: diskAlerts) { setAlerts(!diskAlerts, CStateDiskWatch.enabledKey) }
                CSMacItem(title: "Disk limit", note: "Counts space that macOS frees by itself, as Finder does") { CSIcon("sliders-horizontal").foregroundStyle(CSMac.icon) } trail: { CStateDiskLimitButton() }
                if refusedAlert != nil {
                    CSMacItem(title: "Notifications are off for cState", note: "macOS must allow them first.") {
                        CSIcon("warning-circle").foregroundStyle(CSMac.icon)
                    } trail: {
                        Button("Open System Settings") { NSWorkspace.shared.open(CStatePhoneWatch.settings) }.csButton()
                    }
                }
                CSMacSwitchRow(title: "Send problems to Monitor", note: monitorNote, icon: "paper-plane-tilt", isOn: monitorAlerts.isOn) { monitorAlerts.set(monitorAlerts.isOn ? nil : store.bot.selected) }
                    .disabled(!monitorAlerts.isOn && store.bot.deviceAlertsProblem != nil)
                    .help(monitorAlerts.server.map { "Goes to \($0.name)" } ?? "")
            }
        }
    }
    private var monitorNote: String {
        (monitorAlerts.isOn ? nil : store.bot.deviceAlertsProblem) ?? "Sends the device name, problem and value to your Monitor server and its chat channels"
    }
    private func setAlerts(_ on: Bool, _ key: String) { Task { refusedAlert = await CStatePhoneWatch.setEnabled(on, key: key) ? nil : key } }

    /// Signed in, and no phone has reported yet.
    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            CSMacItem(title: "No iPhone or iPad yet", note: "Open cState on your iPhone and sign in as \(cloud.user?.email ?? "the same account"). It shows here within a minute.") {
                CSIcon("device-mobile").foregroundStyle(CSMac.icon)
            } trail: {
                Button(showsCode ? "Hide QR code" : "Show QR code") { showsCode.toggle() }.csButton()
            }
            if showsCode, let code = Self.code {
                HStack(spacing: 14) {
                    // Black on white in both appearances: some cameras do not read an inverted code.
                    Image(nsImage: code).interpolation(.none).resizable().frame(width: 132, height: 132).padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityLabel("QR code for the iPhone app")
                    Text("Scan it with the iPhone camera to get cState.").csFont(.callout).foregroundStyle(CSColor.secondary)
                }.padding(.leading, 34)
            }
        }
    }
    private static let code: NSImage? = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("https://cstate.app/download/ios/".utf8)
        guard let image = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: image)
        let result = NSImage(size: rep.size)
        result.addRepresentation(rep)
        return result
    }()

    private var thisMacNote: String? {
        guard let machine = model.device?.machine else { return nil }
        var parts: [String] = []
        if machine.batteryPercent != nil, machine.isCharging { parts.append("Charging") }
        parts.append(machine.powerSource)
        return parts.joined(separator: ", ")
    }

    fileprivate struct OtherMac: Identifiable {
        let id: String
        let name: String
        let note: String
        let tone: CSTone
        init(_ mac: CompanionMacStatus) {
            id = mac.deviceID
            name = mac.displayName
            tone = mac.isStale ? .grey : .green
            var parts = [mac.isStale ? "Last seen " + CSFormat.ago(mac.lastSeen) : mac.manualSession?.isActive == true || mac.isKeepingAwake ? "Awake" : "Online"]
            if !mac.isStale, mac.activeSessionCount > 0 { parts.append(mac.activeSessionCount == 1 ? "1 agent session" : "\(mac.activeSessionCount) agent sessions") }
            if let battery = mac.batteryText { parts.append(battery) }
            if mac.chargerIsTooWeak == true { parts.append("Charger too weak") }
            note = parts.joined(separator: ", ")
        }
        private static let iso = ISO8601DateFormatter()
        init(_ mac: CSCloud.LinkedMac) {
            // The account keeps the whole status the Mac sent. It reads like a status from iCloud.
            if let text = mac.status?.data, let status = try? CompanionJSON.decoder.decode(CompanionMacStatus.self, from: Data(text.utf8)) {
                self = Self(status)
                return
            }
            id = mac.device_id
            name = mac.name
            let date = mac.updated_at.flatMap { Self.iso.date(from: $0) }
            if let date {
                let online = Date().timeIntervalSince(date) <= 300
                tone = online ? .green : .grey
                note = online ? "Online" : "Last seen " + CSFormat.ago(date)
            } else {
                tone = .grey
                note = "No report yet"
            }
        }
    }
}

/// Picks the free space at which cState warns. The notification, the orange dot and Monitor use the same limit.
struct CStateDiskLimitButton: View {
    @AppStorage(DiskLimit.key) private var chosen = 0
    @State private var total: Int64 = 0
    private static let sizes = [10, 20, 30, 50, 100, 200, 500]
    private var standard: Int { Int(DiskLimit.standard(total: total) / 1_000_000_000) }

    var body: some View {
        CSMacMenuButton(title: total == 0 ? "…" : "\(chosen > 0 ? chosen : standard) GB") {
            let now = chosen > 0 ? chosen : standard
            let sizes = Set(Self.sizes.filter { Int64($0) * 1_000_000_000 <= total / 2 } + [standard, now]).sorted()
            let items: [NSMenuItem] = sizes.map { size in
                let item = CSMenuItem(size == standard ? "\(size) GB (standard)" : "\(size) GB") { set(size) }
                item.state = size == now ? .on : .off
                return item
            }
            return items + [.separator(), CSMenuItem("Other…") { ask() }]
        }
        .disabled(total == 0)
        .accessibilityLabel("Disk limit")
        .onAppear { total = CStateStorageSnapshot.read()?.totalBytes ?? 0 }
    }
    private func set(_ size: Int) {
        chosen = size == standard ? 0 : size
        CStateDiskWatch.shared.limitChanged(total: total)
        CSMacStats.shared.diskLimitChanged()
    }
    private func ask() {
        let most = Int(total / 1_000_000_000) - 1
        let field = NSTextField(string: "\(chosen > 0 ? chosen : standard)"), alert = NSAlert()
        field.frame = NSRect(x: 0, y: 0, width: 120, height: 24); field.setAccessibilityLabel("Free space in GB")
        alert.messageText = "Warn when less than this is free"
        alert.informativeText = "A whole number of GB, from 1 to \(most)."
        alert.accessoryView = field; alert.addButton(withTitle: "Set"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            if let size = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), size >= 1, size <= most { set(size); return }
            NSSound.beep()
        }
    }
}

/// The other Macs: the ones of the cState Cloud account and the ones that report to the private iCloud, each once.
private struct CStateOtherMacs: View {
    let linked: [CStateDevicesPane.OtherMac]
    @ObservedObject var store: CStateCloudMacs
    let canOpen: (String) -> Bool
    let open: (String) -> Void
    @State private var confirmsOld = false

    private var rows: [CStateDevicesPane.OtherMac] {
        let me = CompanionMachineFingerprint.deviceID()
        let cloud = store.macs.filter { $0.deviceID != me }.map(CStateDevicesPane.OtherMac.init)
        let known = Set(cloud.map(\.id))
        return cloud + linked.filter { !known.contains($0.id) }
    }

    var body: some View {
        // A stack with no rows keeps the loading task alive.
        VStack(alignment: .leading, spacing: 0) {
            if !rows.isEmpty || store.issue != nil { CSMacSection("Other Macs") }
            CSMacRows(data: rows) { mac in
                Button { if canOpen(mac.id) { open(mac.id) } } label: {
                    CSMacItem(title: mac.name, note: mac.note, noteTone: mac.tone, chevron: canOpen(mac.id)) {
                        CSIcon("laptop").foregroundStyle(CSMac.icon)
                    } trail: {
                        CStateMacWorkspaces(device: mac.id, name: mac.name)
                        if let record = store.macs.first(where: { $0.deviceID == mac.id }) {
                            Button { store.pendingRemoval = record } label: { CSIcon("trash", size: 16) }
                                .buttonStyle(CSMacIconButtonStyle()).help("Remove from iCloud").accessibilityLabel("Remove \(mac.name) from iCloud")
                        }
                    }
                }
                .buttonStyle(CSMacRowStyle())
                .contextMenu {
                    if canOpen(mac.id) { Button("Open \(mac.name)") { open(mac.id) } }
                    Button("Copy Name") { CSClipboard.copy(mac.name) }
                    if let record = store.macs.first(where: { $0.deviceID == mac.id }) { Divider(); Button("Remove from iCloud…", role: .destructive) { store.pendingRemoval = record } }
                }
            }
            if store.hasDuplicateRecords {
                HStack(spacing: 12) {
                    Text("Some Macs are listed more than once.").csFont(.callout).foregroundStyle(CSColor.secondary)
                    Spacer(minLength: 0)
                    Button("Remove old records") { confirmsOld = true }.csButton()
                }.padding(.top, 8)
            }
            if let issue = store.issue { Text(issue).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8) }
        }
        .task { store.reload() }
        .confirmationDialog("Remove \(store.pendingRemoval?.displayName ?? "this Mac")?", isPresented: Binding(get: { store.pendingRemoval != nil }, set: { if !$0 { store.pendingRemoval = nil } }), titleVisibility: .visible, presenting: store.pendingRemoval) { mac in
            Button("Remove", role: .destructive) { store.remove(mac) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes its status, history and waiting commands from your private iCloud. The Mac itself does not change. It shows again when cState on that Mac reports.")
        }
        .confirmationDialog("Remove old records?", isPresented: $confirmsOld, titleVisibility: .visible) {
            Button("Remove old records", role: .destructive) { store.removeStaleDuplicates() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("cState keeps the newest record of each Mac. Records from old versions match by name only, so two Macs with the same name count as one.")
        }
    }
}

/// The workspaces another Mac syncs through. Only a Mac that reports to cState Cloud has them.
private struct CStateMacWorkspaces: View {
    @EnvironmentObject private var store: CSStore
    @ObservedObject private var cloud = CSCloud.shared
    let device: String
    let name: String
    var body: some View {
        if let chosen = cloud.deviceTeams[device], !cloud.syncTeams.isEmpty {
            Menu {
                ForEach(cloud.syncTeams) { team in
                    let id = team.id.value
                    Toggle(team.name, isOn: Binding(get: { chosen.contains(id) }, set: { on in
                        Task {
                            do { try await cloud.setTeams(on ? chosen + [id] : chosen.filter { $0 != id }, device: device, isPhone: false) }
                            catch { store.notice = CSNotice(text: error.localizedDescription, tone: .red) }
                        }
                    }))
                }
            } label: { CSLabel(chosen.isEmpty ? "No workspace" : chosen.count == 1 ? cloud.syncTeams.first { $0.id.value == chosen[0] }?.name ?? "1 workspace" : "\(chosen.count) workspaces", icon: "stack") }
            .menuStyle(.button).csButton().fixedSize().help("The workspaces \(name) syncs through")
        }
    }
}

/// One phone or tablet: its facts and the actions a Mac can send to it.
private struct CStatePhoneDetail: View {
    let phone: CSLinkedPhone
    @ObservedObject var devices: CSDevicesModel
    let back: () -> Void
    @State private var sending = false
    @State private var confirmRemove = false

    private var from: String { MacName.current ?? "your Mac" }
    private var busy: Bool { devices.busy.contains(phone.id) }

    var body: some View {
        CSMacPage(maxWidth: CSMacColumns.maxPage) {
            HStack(spacing: 12) {
                CSIcon(phone.icon, size: 22).foregroundStyle(CSMac.icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(phone.name).csFont(.title3, .bold)
                    CSStateText(text: phone.updatedText + (phone.isLost ? ". Open cState on it to update." : ". It reports when cState opens, or when iOS wakes it."), tone: phone.tone).csFont(.callout).foregroundStyle(CSColor.secondary)
                }
                Spacer(minLength: 0)
            }.padding(.bottom, 14)

            CSMacFlow {
                Group {
                    Button { Task { await devices.act(.ping, on: phone, from: from) } } label: { CSLabel("Ping", icon: "bell-ringing") }
                        .csButton(.primary).keyboardShortcut("p", modifiers: .command).help("Ping (⌘P)")
                    Button { sending = true } label: { CSLabel("Send link or text", icon: "paper-plane-tilt") }.csButton()
                    if phone.status?.canRing == true {
                        Button { Task { await devices.act(.ring, on: phone, from: from) } } label: { CSLabel("Ring", icon: "siren") }
                            .csButton().help("Sounds an alarm, in silent mode too")
                    }
                    if let actions = phone.status?.actions, !actions.isEmpty {
                        Menu {
                            ForEach(actions, id: \.self) { action in Button(action) { Task { await devices.act(.run, on: phone, from: from, name: action) } } }
                        } label: { CSLabel("Run shortcut", icon: "play") }
                        .menuStyle(.button).csButton().fixedSize()
                    }
                }.disabled(busy || !phone.canAlert)
                #if !APP_STORE
                Button { CSMacAppSettings.pick("remote"); NSApp.sendAction(Selector(("showPreferences")), to: nil, from: nil) } label: { CSLabel("Remote control…", icon: "cursor-click") }
                    .csButton().help("What this \(phone.deviceWord) may do on this Mac")
                #endif
                // A silent push needs no permission for alerts.
                TimelineView(.periodic(from: .now, by: 20)) { _ in
                    let wait = devices.refreshWait(phone)
                    Button { Task { await devices.act(.refresh, on: phone, from: from) } } label: {
                        CSLabel(wait.map { "Refresh at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Refresh", icon: "arrows-clockwise")
                    }
                    .csButton().keyboardShortcut("r", modifiers: .command).help("Ask for a new report (⌘R)")
                    .disabled(busy || !phone.canPush || wait != nil)
                }
            }
            if let problem = phone.alertProblem {
                Text(problem).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
            }
            if let note = devices.note { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8) }

            CSMacColumns {
                VStack(alignment: .leading, spacing: 0) {
                    if let s = phone.status {
                        MonitorBotSection(title: "Battery") {
                            CSBatteryDisclosure(phone: phone, insets: EdgeInsets(top: 4, leading: 30, bottom: 0, trailing: 0)) { checked, caret in
                                HStack(alignment: .top, spacing: 12) {
                                    CStateDeviceMetric(title: "Battery", icon: s.batteryIcon, percent: s.battery.map { $0 * 100 }, kind: .battery, detail: checked)
                                    caret.padding(.top, 4)
                                }.padding(.vertical, 6)
                            }
                            CStateDeviceValue(title: "Power", icon: "plug", value: s.batteryState == "full" ? "Full, on the charger" : s.isCharging ? "Charging" : s.batteryState == "unplugged" ? "On battery" : "Unknown")
                            CStateDeviceValue(title: "Low Power Mode", icon: "lightning", value: s.lowPower ? "On" : "Off")
                        }
                        MonitorBotSection(title: "Battery readings") { CSOtherReadings(phone: phone, from: from) }.padding(.top, 22)
                    } else {
                        CSMacNone("No report yet. Open cState on the \(phone.deviceWord).").padding(.top, 12)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    if let s = phone.status {
                        MonitorBotSection(title: "Device") {
                            CStateDeviceValue(title: "Model", icon: phone.icon, value: s.modelName.isEmpty ? s.model : s.modelName)
                            CStateDeviceValue(title: "System", icon: "gear", value: s.system)
                            CStateDeviceValue(title: "cState", icon: "info", value: s.appVersion)
                            CStateDeviceValue(title: "Network", icon: "wifi-high", value: s.networkText)
                            CStateDeviceValue(title: "Temperature", icon: "thermometer", value: s.thermalText)
                            CStateDeviceValue(title: "Notifications", icon: "bell-ringing", value: s.notificationsText)
                            CStateDeviceValue(title: "Shortcut", icon: "lightning", value: phone.shortcutAt.map { "Reported " + CSFormat.ago($0) } ?? "Not set up")
                            CStateDeviceValue(title: "Link", icon: "link-simple", value: phone.viaICloud ? "iCloud" : "cState account")
                            #if !APP_STORE
                            if CStateTailscale.command != nil { CStateTailscaleRow(phone: phone.id) }
                            #endif
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    CSMacSyncSection(device: phone.id, word: phone.deviceWord, isPhone: true, iCloudState: phone.viaICloud ? "On" : "Not used now", first: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.top, 18)

            if !phone.viaICloud {
                Button(role: .destructive) { confirmRemove = true } label: { CSLabel("Remove from account", icon: "trash") }
                    .csButton().foregroundStyle(CSTone.red.text).padding(.top, 24)
            }
        }
        .sheet(isPresented: $sending) { CStatePhoneSendSheet(phone: phone, devices: devices, from: from) }
        .confirmationDialog("Remove \(phone.name) from your account?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await devices.remove(phone); back() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It shows again when cState on the \(phone.deviceWord) reports. To stop that, turn off \"Show this \(phone.deviceWord) on my other devices\" on the \(phone.deviceWord).")
        }
    }
}

/// A link or a short text for the phone. It arrives as an alert with Open and Copy.
private struct CStatePhoneSendSheet: View {
    let phone: CSLinkedPhone
    @ObservedObject var devices: CSDevicesModel
    let from: String
    @Environment(\.dismiss) private var dismiss
    @State private var text = NSPasteboard.general.string(forType: .string) ?? ""

    /// A text that is one web address goes as a link: the alert then opens it.
    private var link: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send to \(phone.name)").csFont(.title3, .bold)
            Text("A link opens when you tap the notification. Text has a Copy button.").csFont(.callout).foregroundStyle(CSColor.secondary)
            TextEditor(text: $text).csFont(.body).csHeight(110).scrollContentBackground(.hidden).padding(6)
                .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Text("\(text.count) of 2000").csFont(.callout).foregroundStyle(text.count > 2000 ? CSTone.red.text : CSColor.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.csButton().keyboardShortcut(.cancelAction)
                Button {
                    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        if let link { await devices.act(.send, on: phone, from: from, url: link) }
                        else { await devices.act(.send, on: phone, from: from, text: body) }
                    }
                    dismiss()
                } label: { CSLabel("Send", icon: "paper-plane-tilt") }
                .csButton(.primary).keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 2000)
            }
        }
        .padding(20).csWidth(440)
    }
}
