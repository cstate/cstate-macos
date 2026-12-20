import AppKit
import SwiftUI

// What this Mac itself holds for the person: Codex chats and Claude app sessions that wait, and files sent from an iPhone or iPad.
// The Inbox pane shows these sections under the requests of the server. Without a status page they are the whole inbox.

struct CStateLocalInbox: View {
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject var viewModel: OperatorViewModel
    @State private var removing: RemoteContextInboxItem?

    var body: some View {
        let threads = model.waitingThreads
        VStack(alignment: .leading, spacing: 0) {
            if !threads.isEmpty {
                CSMacSection("Agents")
                VStack(spacing: 0) {
                    ForEach(Array(threads.enumerated()), id: \.element.id) { index, thread in
                        if index > 0 { CSMacLine() }
                        let state = viewModel.workState(for: thread)
                        if let question = thread.question {
                            // A question of a Claude app session. It leaves the inbox once the app drops the ask.
                            HStack(spacing: 10) {
                                Button { viewModel.selectedCodexThread = thread } label: {
                                    CSMacItem(title: thread.title, note: question.summary) {
                                        AIAgentLogo(id: thread.source.agentID, size: 18).foregroundStyle(CSMac.icon)
                                    } trail: {
                                        Text(relativeTime(thread.updatedAt)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit()
                                    }
                                }.buttonStyle(CSMacRowStyle()).help(question.summary)
                                Button { viewModel.openInApp(thread) } label: { CSLabel("Answer in \(thread.source.appName)", icon: "arrow-square-out") }.csButton(.primary)
                            }
                        } else {
                            Button { viewModel.selectedCodexThread = thread } label: {
                                CSMacItem(title: thread.title, note: [viewModel.boardProjectName(thread), thread.remoteWorkNote ?? state.title].joined(separator: " · "), chevron: true) {
                                    CSIcon("robot", size: 20).foregroundStyle(CSMac.icon)
                                } trail: {
                                    CSBadge(text: state.title, tone: aiTone(state))
                                    Text(relativeTime(thread.updatedAt)).csFont(.body).foregroundStyle(CSColor.secondary).monospacedDigit()
                                }
                            }.buttonStyle(CSMacRowStyle())
                        }
                    }
                }
            }
            if !model.received.isEmpty {
                CSMacSection("Received")
                VStack(spacing: 0) {
                    ForEach(Array(model.received.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { CSMacLine() }
                        CSMacItem(title: item.filename, note: "\(ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file)) · \(item.receivedAt.formatted(date: .abbreviated, time: .shortened))") {
                            CSIcon("tray", size: 20).foregroundStyle(CSMac.icon)
                        } trail: {
                            Button { model.reveal(item) } label: { Text("Show in Finder") }.csButton()
                            Button { model.place(item) } label: { CSLabel("Copy to…", icon: "copy") }.csButton()
                            Button { removing = item } label: { CSIcon("trash", size: 15) }
                                .buttonStyle(CSMacIconButtonStyle()).foregroundStyle(CSTone.red.text).help("Remove \(item.filename)").accessibilityLabel("Remove \(item.filename)")
                        }
                    }
                }
                if let note = model.inboxNote { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8) }
            }
        }
        .onAppear { model.reloadInbox() }
        .onChange(of: viewModel.snapshot.refreshedAt) { _ in model.reloadInbox() }
        .sheet(item: $viewModel.selectedCodexThread) { thread in AIThreadSheet(thread: thread, viewModel: viewModel) }
        .confirmationDialog("Remove this file from the inbox?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Remove", role: .destructive) { model.remove(item); removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { item in Text(item.filename) }
    }
}

/// The controls of this Mac: stay awake, the lid, the display and the fans.
struct CStateMacControls: View {
    @ObservedObject var viewModel: OperatorViewModel
    private var machine: OperatorMachineSnapshot { viewModel.snapshot.machine }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSection("Keep awake", first: true)
            VStack(spacing: 0) {
                AISwitch(title: "Keep this Mac awake", note: awakeNote, isOn: machine.isKeepingAwake) { viewModel.perform(viewModel.actions.toggleManualAwake) }
                CSMacLine()
                AISwitch(title: "Also with the lid closed", note: machine.lidSafetyMessage ?? "Applies while this Mac is kept awake", isOn: machine.awakeModeRaw == "lidClosed") {
                    viewModel.perform { viewModel.actions.setAwakeMode(machine.awakeModeRaw == "lidClosed" ? "preventSleep" : "lidClosed") }
                }
                CSMacLine()
                AISwitch(title: "Keep the display awake", note: "Applies while this Mac is kept awake", isOn: machine.keepDisplayAwakePreference) { viewModel.perform(viewModel.actions.toggleKeepDisplayAwake) }
            }
            HStack(spacing: 8) {
                Button { viewModel.perform(viewModel.actions.sleepDisplay) } label: { CSLabel("Sleep display", icon: "moon") }.csButton()
                if machine.availableCoolingProfiles.count > 1 {
                    CSMacMenuButton(title: "Cooling: \(Self.cooling(machine.coolingProfile))", icon: "fan") {
                        machine.availableCoolingProfiles.map { profile in
                            let item = CSMenuItem(Self.cooling(profile)) { viewModel.perform { viewModel.actions.setCoolingProfile(profile) } }
                            item.state = profile == (machine.coolingProfile ?? "systemControl") ? .on : .off
                            return item
                        }
                    }
                }
            }.padding(.top, 12)
        }
        .frame(maxWidth: 760, alignment: .leading)
    }

    private var awakeNote: String? {
        if let end = machine.manualSessionEndsAt { return "Until \(end.formatted(date: .omitted, time: .shortened))" }
        return machine.isKeepingAwake ? "Awake now" : "Stops sleep until you turn it off"
    }
    private static func cooling(_ profile: String?) -> String {
        switch profile { case "aggressive": "Aggressive"; case "maximum": "Maximum"; case nil, "systemControl": "System"; default: profile?.capitalized ?? "System" }
    }
}
