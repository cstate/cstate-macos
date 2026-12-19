import AppKit
import SwiftUI

// The Devices pane: this Mac, the other Macs of the account, and its iPhones and iPads (plan 026).
// The phones report through cState Cloud. iOS lets them report only while cState runs or when iOS wakes it,
// so every phone row shows the age of its report and never says "online".

struct CStateDevicesPane: View {
    let navigation: CStateLocalNavigation
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject private var devices = CSDevicesModel.shared
    @ObservedObject private var cloud = CSCloud.shared
    @State private var selected: String?

    var body: some View {
        Group {
            if let id = selected, let phone = devices.phones.first(where: { $0.id == id }) {
                CStatePhoneDetail(phone: phone, devices: devices) { selected = nil }
            } else {
                list
            }
        }
        // Every 30 seconds while the pane is open. The phones themselves report less often.
        .task(id: cloud.signedIn) { await devices.poll(every: 30) }
    }

    private var otherMacs: [CSCloud.LinkedMac] {
        let me = CompanionMachineFingerprint.deviceID()
        return devices.macs.filter { $0.device_id != me }
    }

    private var list: some View {
        CSMacPage {
            CSMacSection("This Mac", first: true)
            Button { navigation.select(.thisMac) } label: {
                CSMacItem(title: model.device?.machine.name ?? Host.current().localizedName ?? "This Mac", note: thisMacNote, chevron: true) {
                    CSIcon("laptop").foregroundStyle(CSMac.icon)
                } trail: { EmptyView() }
            }.buttonStyle(CSMacRowStyle())

            if !otherMacs.isEmpty {
                CSMacSection("Other Macs")
                CSMacRows(data: otherMacs.map(OtherMac.init)) { mac in
                    CSMacItem(mac.name, note: mac.note) { CSIcon("laptop").foregroundStyle(CSMac.icon) }
                }
            }

            CSMacSection("iPhones and iPads")
            if !cloud.signedIn {
                CSMacItem(title: "Sign in to see your iPhones and iPads", note: "Use the same cState Cloud account on this Mac and on the iPhone or iPad.") {
                    CSIcon("device-mobile").foregroundStyle(CSMac.icon)
                } trail: {
                    Button { NSApp.sendAction(Selector(("showPreferences")), to: nil, from: nil) } label: { CSLabel("Open Settings", icon: "gear") }.csButton()
                }
            } else if devices.phones.isEmpty {
                CSMacNone(devices.loaded ? (devices.error ?? "No iPhone or iPad yet. Open cState on the iPhone or iPad and sign in with the same account.") : "Loading…")
            } else {
                CSMacRows(data: devices.phones) { phone in
                    Button { selected = phone.id } label: {
                        CSMacItem(title: phone.name, note: phone.note, chevron: true) {
                            CSIcon(phone.icon).foregroundStyle(CSMac.icon)
                        } trail: {
                            if let status = phone.status, status.batteryPercent != nil {
                                CSIcon(status.batteryIcon, size: 18).foregroundStyle(phone.isStale ? CSMac.faint : CSMac.icon)
                            }
                        }
                        .foregroundStyle(phone.isStale ? CSColor.secondary : Color.primary)
                    }.buttonStyle(CSMacRowStyle())
                }
            }
            if let note = devices.note { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 12) }
        }
    }

    private var thisMacNote: String? {
        guard let machine = model.device?.machine else { return nil }
        var parts: [String] = []
        if let battery = machine.batteryPercent { parts.append("\(Int(battery.rounded()))%" + (machine.isCharging ? " · Charging" : "")) }
        parts.append(machine.powerSource)
        return parts.joined(separator: " · ")
    }

    private struct OtherMac: Identifiable {
        let id: String
        let name: String
        let note: String
        init(_ mac: CSCloud.LinkedMac) {
            id = mac.device_id
            name = mac.name
            let date = mac.updated_at.flatMap { ISO8601DateFormatter().date(from: $0) }
            if let date {
                note = (Date().timeIntervalSince(date) > 300 ? "Last seen " : "Updated ") + CSFormat.ago(date)
            } else {
                note = "No report yet"
            }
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

    private var from: String { Host.current().localizedName ?? "your Mac" }
    private var busy: Bool { devices.busy.contains(phone.id) }

    var body: some View {
        CSMacPage {
            Button(action: back) {
                HStack(spacing: 4) { CSIcon("caret-left", .bold, size: 12); Text("Devices").csFont(.body, .medium) }
            }.buttonStyle(.plain).foregroundStyle(CSColor.secondary).padding(.bottom, 10)
            .keyboardShortcut(.cancelAction)

            HStack(spacing: 12) {
                CSIcon(phone.icon, size: 22).foregroundStyle(CSMac.icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(phone.name).csFont(.title3, .bold)
                    Text(phone.updatedText + ". It reports when cState opens, or when iOS wakes it.").csFont(.callout).foregroundStyle(CSColor.secondary)
                }
                Spacer(minLength: 0)
            }.padding(.bottom, 14)

            CSMacFlow {
                Button { Task { await devices.act(.ping, on: phone, from: from) } } label: { CSLabel("Ping", icon: "bell-ringing") }
                    .csButton(.primary).keyboardShortcut("p", modifiers: .command).help("Ping (⌘P)")
                Button { sending = true } label: { CSLabel("Send link or text", icon: "paper-plane-tilt") }.csButton()
                Button { Task { await devices.act(.refresh, on: phone, from: from) } } label: { CSLabel("Refresh", icon: "arrows-clockwise") }
                    .csButton().keyboardShortcut("r", modifiers: .command).help("Ask for a new report (⌘R)")
            }
            .disabled(busy || !phone.canPush)
            if !phone.canPush {
                Text("Ping, Send link or text and Refresh need notifications. Allow notifications for cState on this \(phone.deviceWord), then open cState.").csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8)
            }
            if let note = devices.note { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8) }

            if let s = phone.status {
                MonitorBotSection(title: "Battery") {
                    CStateDeviceMetric(title: "Battery", icon: s.batteryIcon, percent: s.battery.map { $0 * 100 }, kind: .battery)
                    CStateDeviceValue(title: "Charge", icon: "plug", value: s.batteryText)
                    CStateDeviceValue(title: "Low Power Mode", icon: "lightning", value: s.lowPower ? "On" : "Off")
                }.padding(.top, 18)
                MonitorBotSection(title: "Storage") {
                    CStateDeviceMetric(title: "Storage", icon: "hard-drive", percent: s.storageUsed.map { $0 * 100 }, kind: .storage, detail: s.storageText)
                }.padding(.top, 18)
                MonitorBotSection(title: "Device") {
                    CStateDeviceValue(title: "Model", icon: phone.icon, value: s.modelName.isEmpty ? s.model : s.modelName)
                    CStateDeviceValue(title: "System", icon: "gear", value: s.system)
                    CStateDeviceValue(title: "cState", icon: "info", value: s.appVersion)
                    CStateDeviceValue(title: "Network", icon: "wifi-high", value: s.networkText)
                    CStateDeviceValue(title: "Temperature", icon: "thermometer", value: s.thermalText)
                    CStateDeviceValue(title: "Notifications", icon: "bell-ringing", value: s.notificationsText)
                }.padding(.top, 18)
            } else {
                CSMacNone("No report yet. Open cState on the \(phone.deviceWord).").padding(.top, 12)
            }

            Button(role: .destructive) { confirmRemove = true } label: { CSLabel("Remove from account", icon: "trash") }
                .csButton().foregroundStyle(CSTone.red.text).padding(.top, 24)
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
            TextEditor(text: $text).csFont(.body).frame(minHeight: 110).scrollContentBackground(.hidden).padding(6)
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
        .padding(20).frame(width: 440)
    }
}
