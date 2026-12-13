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

@MainActor
final class CStateLocalWorkspaceModel: ObservableObject {
    let operatorModel: OperatorViewModel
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
    private let remoteInbox = RemoteContextInbox()

    /// Codex chats that stopped and need the person: a question, a failed turn or a usage limit. Older than three days is history, not inbox.
    var waitingThreads: [CodexThreadMirror] {
        let now = operatorModel.snapshot.refreshedAt ?? Date()
        return operatorModel.snapshot.codexThreads
            .filter { !$0.isArchived && now.timeIntervalSince($0.updatedAt) < 3 * 86_400 && [.waiting, .blocked, .failed, .rateLimited, .reviewReady].contains($0.remoteWorkState(now: now)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    func reloadInbox() {
        received = remoteInbox.items()
        CSLocalInbox.shared.count = waitingThreads.count + received.count
    }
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

    func refreshDevice() { device = deviceProvider() }
}

struct CStateLocalWorkspaceView: View {
    let navigation: CStateLocalNavigation
    @ObservedObject var model: CStateLocalWorkspaceModel

    var body: some View {
        switch navigation.destination {
        case .ai:
            OperatorAIWorkspace(viewModel: model.operatorModel)
        case .devices:
            ScrollView {
                Button { navigation.select(.thisMac) } label: {
                    HStack(spacing: 10) {
                        CStatePhosphorIcon(name: "laptop").foregroundStyle(CStatePalette.secondary)
                        Text("This Mac").cStateFont(.body, weight: .medium)
                        Spacer()
                        Text(model.device?.machine.name ?? "").cStateFont(.caption).foregroundStyle(CStatePalette.secondary)
                        CStatePhosphorIcon(name: "caret-right", size: 16).foregroundStyle(CStatePalette.secondary)
                    }
                }
                .buttonStyle(MonitorBotRowStyle())
                .padding(.horizontal, CSMac.margin).padding(.vertical, 20)
            }
        case .thisMac:
            CStateThisMacView(model: model)
        case .inbox:
            CStateLocalInbox(model: model, viewModel: model.operatorModel)
        }
    }
}

private struct CStateThisMacView: View {
    @ObservedObject var model: CStateLocalWorkspaceModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let data = model.device {
                    Text(data.machine.name).cStateFont(.body, weight: .medium)
                    CStateMacControls(viewModel: model.operatorModel)
                    MonitorBotSection(title: "Activity") {
                        CStateDeviceMetric(title: "CPU", icon: "cpu", percent: data.load.cpuPercent, kind: .cpu)
                        CStateDeviceMetric(title: "Memory", icon: "memory", percent: data.load.memoryPercent, kind: .memory, detail: memoryValue(data.load))
                    }
                    MonitorBotSection(title: "Storage") {
                        CStateDeviceMetric(title: data.storage?.name ?? "Local disk", icon: "hard-drive", percent: data.storage?.usedPercent, kind: .storage, detail: data.storage.map { "\(ByteCountFormatter.string(fromByteCount: $0.availableBytes, countStyle: .file)) available of \(ByteCountFormatter.string(fromByteCount: $0.totalBytes, countStyle: .file))" })
                    }
                    MonitorBotSection(title: "Power") {
                        CStateDeviceMetric(title: "Battery", icon: batteryIcon(data.machine), percent: data.machine.batteryPercent, kind: .battery)
                        CStateDeviceValue(title: "Power source", icon: "plug", value: data.machine.powerSource + (data.machine.isCharging ? " · Charging" : ""))
                        CStateDeviceValue(title: "Estimated power", icon: "lightning", value: data.machine.estimatedWatts.map { "\($0.formatted(.number.precision(.fractionLength(1)))) W" } ?? "Unavailable")
                    }
                    MonitorBotSection(title: "Cooling") {
                        CStateDeviceValue(title: "Temperature", icon: "thermometer", value: data.machine.temperatureCelsius.map { "\($0.formatted(.number.precision(.fractionLength(1))))°C" } ?? "Unavailable")
                        if data.fans.isEmpty {
                            CStateDeviceValue(title: "Fan speed", icon: "fan", value: "Unavailable")
                        } else {
                            ForEach(data.fans) { fan in
                                CStateDeviceValue(title: "Fan \(fan.id + 1)", icon: "fan", value: "\(fan.actualRPM.formatted(.number.precision(.fractionLength(0)))) RPM")
                            }
                        }
                        CStateDeviceValue(title: "Cooling", icon: "wind", value: data.machine.coolingState ?? "Unavailable")
                        if !data.sensors.isEmpty {
                            DisclosureGroup("Sensors") {
                                ForEach(data.sensors) { sensor in
                                    CStateDeviceValue(title: "\(sensor.group.title) · \(sensor.key)", icon: "thermometer", value: "\(sensor.celsius.formatted(.number.precision(.fractionLength(1))))°C")
                                }
                            }.cStateFont(.body).padding(.vertical, 6)
                        }
                    }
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
                } else {
                    Text("Device information unavailable").foregroundStyle(CStatePalette.secondary)
                }
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(.horizontal, CSMac.margin).padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task {
            model.refreshDevice()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                if NSApp.isActive { model.refreshDevice() }
            }
        }
    }

    private func memoryValue(_ load: CompanionSystemLoad) -> String? {
        guard let used = load.memoryUsedBytes, let total = load.memoryTotalBytes else { return nil }
        return "\(ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .memory)) / \(ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .memory))"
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
