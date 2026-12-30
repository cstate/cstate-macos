import AppKit
import SwiftUI

// What this Mac itself holds for the person: Codex chats and Claude app sessions that wait, and files sent from an iPhone or iPad.
// The Inbox pane shows these sections under the requests of the server. `InboxRules` decides what is here and in which group.

struct CStateLocalInbox: View {
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject var viewModel: OperatorViewModel
    @ObservedObject private var bar = CSLocalInbox.shared
    @Environment(\.csInboxHasMore) private var hasMore
    @State private var removing: RemoteContextInboxItem?

    private struct Group: Identifiable { let id: String; let items: [InboxItem] }

    var body: some View {
        let shown = model.shownInbox
        let groups = Self.groups(shown)
        VStack(alignment: .leading, spacing: 0) {
            CStateInboxPhoneOffer(asks: model.inboxItems.contains { $0.needsYou && $0.kind == .question }).padding(.top, hasMore ? 14 : 0)
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                CSMacSection(group.id, first: index == 0 && !hasMore, corner: "\(group.items.count)")
                CSMacRows(data: group.items) { row($0) }
            }
            if shown.isEmpty && !hasMore { empty }
            if let note = model.inboxNote { Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).padding(.top, 8) }
        }
        .onAppear { model.reloadInbox() }
        .onChange(of: viewModel.snapshot.refreshedAt) { _ in model.reloadInbox() }
        .agentChatSide(viewModel)
        .confirmationDialog("Remove this file from the inbox?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Remove", role: .destructive) { model.remove(item); removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { item in Text(item.filename) }
    }

    /// What is current by kind, then what waits no longer, then what the person put away.
    private static func groups(_ items: [InboxItem]) -> [Group] {
        InboxKind.allCases.map { kind in Group(id: kind.title, items: items.filter { $0.isCurrent && $0.kind == kind }) }.filter { !$0.items.isEmpty }
            + [Group(id: "Earlier", items: items.filter { $0.isActive && $0.standing == .earlier }), Group(id: "Session ended", items: items.filter { $0.isActive && $0.standing == .ended }),
               Group(id: "Snoozed", items: items.filter { !$0.isDone && $0.snoozedUntil != nil }), Group(id: "Done", items: items.filter(\.isDone))].filter { !$0.items.isEmpty }
    }

    @ViewBuilder private var empty: some View {
        if viewModel.snapshot.refreshedAt == nil {
            // The first read after launch takes a few seconds. An empty list says nothing yet.
            CSMacLoading("Reading your chats…")
        } else if let project = bar.project {
            CSMacEmpty(icon: "funnel", title: "Nothing in \(project)") { Button { bar.project = nil } label: { Text("Show all projects") }.csButton() }
        } else if bar.sourcesOff {
            CSMacEmpty(icon: "tray", title: "Agent chats are off", text: "Files from your iPhone still appear here.") {
                Button { for source in bar.sources { bar.toggleSource(source.id) } } label: { Text("Show agent chats") }.csButton()
            }
        } else {
            switch bar.view {
            case .needsYou: CSMacClear("All clear")
            case .unread: CSMacClear("All read")
            case .all: CSMacEmpty("tray", "Inbox is empty", "Questions from your agents and files sent from your iPhone appear here.")
            }
        }
    }

    @ViewBuilder private func row(_ item: InboxItem) -> some View {
        switch item.content {
        case .chat(let thread):
            InboxRow(item: item, title: thread.title, note: [item.project, item.note].compactMap { $0 }.joined(separator: ": "), model: model) {
                CSAgentMark(id: thread.source.agentID)
            } open: {
                model.setRead(item); viewModel.selectedCodexThread = thread
            } action: {
                if item.kind == .question { Button { model.setRead(item); viewModel.selectedCodexThread = thread } label: { Text("Answer") }.csButton().help("Read the chat and answer it here") }
            } more: {
                [CSMenuItem("Open in \(thread.source.appName)") { model.setRead(item); viewModel.openInApp(thread) }]
            }
        case .file(let file):
            InboxRow(item: item, title: file.filename, note: item.note, model: model, remove: { removing = $0 }) {
                CSIcon("tray", size: 20)
            } open: {
                model.setRead(item); model.reveal(file)
            } action: {
                Button { model.setRead(item); model.place(file) } label: { Text("Copy to…") }.csButton()
            } more: {
                [CSMenuItem("Show in Finder") { model.setRead(item); model.reveal(file) }]
            }
        case .notice(let notice):
            InboxRow(item: item, title: notice.title, note: item.note, model: model) {
                CSIcon(notice.kind.icon, size: 20)
            } open: {
                model.setRead(item); model.open(notice)
            } action: { EmptyView() } more: {
                [CSMenuItem("Open") { model.setRead(item); model.open(notice) }]
            }
        }
    }
}

/// The right-click menu of an Inbox item, in the Inbox and in the floating panel.
struct InboxMenu: View {
    let item: InboxItem
    let model: CStateLocalWorkspaceModel
    let viewModel: OperatorViewModel
    /// Asks first, and then removes the file. The floating panel has no place for the question.
    var remove: ((RemoteContextInboxItem) -> Void)? = nil
    let read: (CodexThreadMirror) -> Void

    var body: some View {
        switch item.content {
        case .chat(let thread):
            Button(item.kind == .question ? "Read and Answer" : "Read Chat") { model.setRead(item); read(thread) }
            Button("Open in \(thread.source.appName)") { model.setRead(item); viewModel.openInApp(thread) }
            Divider()
            Button("Copy Title") { CSClipboard.copy(thread.title) }
        case .file(let file):
            Button("Show in Finder") { model.setRead(item); model.reveal(file) }
            Button("Copy to…") { model.setRead(item); model.place(file) }
            Divider()
            Button("Copy Name") { CSClipboard.copy(file.filename) }
            ShareLink("Share…", item: file.fileURL)
        case .notice(let notice):
            Button("Open") { model.setRead(item); model.open(notice) }
            Divider()
            Button("Copy Text") { CSClipboard.copy(notice.title + "\n" + notice.message) }
        }
        Divider()
        Button(item.isUnread ? "Mark as Read" : "Mark as Unread") { model.setRead(item, item.isUnread) }
        if item.isActive {
            Menu("Snooze") { ForEach(Self.snoozes(), id: \.title) { one in Button(one.title) { model.snooze(item, until: one.until) } } }
            Button("Mark as Done") { model.setDone(item) }
        } else {
            Button("Move Back to Inbox") { if item.isDone { model.setDone(item, false) } else { model.snooze(item, until: nil) } }
        }
        if case .file(let file) = item.content, let remove { Divider(); Button("Remove…", role: .destructive) { remove(file) } }
    }

    /// The times that the menus offer.
    static func snoozes(now: Date = Date()) -> [(title: String, until: Date)] {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now).flatMap { calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0) }
        let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 9, weekday: 2), matchingPolicy: .nextTime)
        return [("For 1 hour", now.addingTimeInterval(3_600))] + (tomorrow.map { [("Until tomorrow, 9:00", $0)] } ?? []) + (monday.map { [("Until Monday, 9:00", $0)] } ?? [])
    }
}

/// One row: a dot while it is unread, what it is about, its age, its main action, and a menu with the others.
private struct InboxRow<Lead: View, Action: View>: View {
    let item: InboxItem
    let title: String
    let note: String
    let model: CStateLocalWorkspaceModel
    var remove: ((RemoteContextInboxItem) -> Void)? = nil
    @ViewBuilder var lead: Lead
    let open: () -> Void
    @ViewBuilder var action: Action
    /// The first items of the menu.
    let more: () -> [NSMenuItem]

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    lead.foregroundStyle(CSMac.icon).csMinWidth(22)
                        .overlay(alignment: .topTrailing) { if isUnread { CSMacUnreadDot() } }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).csFont(.body, isUnread ? .semibold : .regular).lineLimit(1)
                        Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(age).csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit().lineLimit(1).fixedSize()
                }
                .padding(.vertical, 7).csHeight(50).contentShape(Rectangle())
            }
            .buttonStyle(CSMacRowStyle()).help(note)
            .accessibilityLabel("\(isUnread ? "Unread. " : "")\(title). \(note)").accessibilityValue(age)
            if item.isActive {
                action
                CSMacMoreButton(label: "More actions for \(title)", items: menu)
            } else {
                Button { if item.isDone { model.setDone(item, false) } else { model.snooze(item, until: nil) } } label: { Text("Move back") }.csButton()
            }
        }
        .contentShape(Rectangle())
        .contextMenu { InboxMenu(item: item, model: model, viewModel: model.operatorModel, remove: remove) { _ in open() } }
    }

    private var isUnread: Bool { item.isUnread && item.isCurrent }
    private var age: String {
        if !item.isDone, let until = item.snoozedUntil { return "Until \(until.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" }
        return relativeTime(item.date)
    }

    /// The same words as in the right-click menu.
    private func menu() -> [NSMenuItem] {
        let snooze = NSMenuItem(title: "Snooze", action: nil, keyEquivalent: ""), times = NSMenu()
        for one in InboxMenu.snoozes() { times.addItem(CSMenuItem(one.title) { model.snooze(item, until: one.until) }) }
        snooze.submenu = times
        var items = more() + [.separator(), CSMenuItem(item.isUnread ? "Mark as Read" : "Mark as Unread") { model.setRead(item, item.isUnread) }, snooze, CSMenuItem("Mark as Done") { model.setDone(item) }]
        if case .file(let file) = item.content, let remove { items += [.separator(), CSMenuItem("Remove…") { remove(file) }] }
        return items
    }
}

/// One line, once: the iPhone app can take these questions too. It leads to the iPhones and iPads in Devices.
private struct CStateInboxPhoneOffer: View {
    /// An agent waits for the person now.
    let asks: Bool
    @ObservedObject private var devices = CSDevicesModel.shared
    @AppStorage("csInboxPhoneOfferClosedV1") private var closed = false
    var body: some View {
        ZStack {
            // Without an answer about the phones, the line says nothing.
            if asks, !closed, devices.loaded, devices.error == nil, devices.phones.isEmpty {
                HStack(spacing: 12) {
                    CSIcon("device-mobile", size: 20).foregroundStyle(CSMac.icon).csMinWidth(22)
                    Text("Get these questions on your iPhone").csFont(.body, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Set up iPhone") {
                        closed = true
                        NotificationCenter.default.post(name: CSMacCommands.go, object: CSMacPane.devices.rawValue)
                    }.csButton()
                    Button { withAnimation(CSMac.ease(0.22)) { closed = true } } label: { CSIcon("x", size: 14) }.buttonStyle(CSMacIconButtonStyle())
                        .help("Close and do not show again").accessibilityLabel("Close and do not show again")
                }
                .padding(.horizontal, 12).padding(.vertical, 10).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.bottom, 14)
                .accessibilityElement(children: .contain).transition(.opacity)
            }
        }
        .task(id: asks) { if asks, !closed, !devices.loaded { await devices.refresh() } }
    }
}

/// The controls of this Mac: stay awake, the lid, the display and the fans.
struct CStateMacControls: View {
    @ObservedObject var viewModel: OperatorViewModel
    /// The floating panel has a tab title already.
    var titled = true
    var shown = CSPanelLayout.Control.allCases
    /// Only the floating panel has it: a right click there can take a control out or open Customize.
    var customize: (() -> Void)? = nil
    private var machine: OperatorMachineSnapshot { viewModel.snapshot.machine }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if titled { CSMacSection("Keep awake", first: true) }
            VStack(spacing: 0) {
                let rows = shown.filter { $0 != .cooling || machine.availableCoolingProfiles.count > 1 }
                ForEach(rows, id: \.self) { control in
                    if control != rows.first { CSMacLine() }
                    row(control).contentShape(Rectangle()).contextMenu {
                        if let customize {
                            Button("Remove from Panel") { CSPanelStore.shared.layout.controls.removeAll { $0 == control } }
                            Divider()
                            Button("Customize…", action: customize)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ control: CSPanelLayout.Control) -> some View {
        switch control {
        case .keepAwake:
            CStateAwakeRow(title: control.title, awake: machine.awake, hasBattery: machine.batteryPercent != nil) { choice in viewModel.perform { viewModel.actions.chooseAwake(choice) } }
        case .lid:
            CSMacSwitchRow(title: control.title, note: machine.lidSafetyMessage ?? "Applies while this Mac is kept awake", isOn: machine.awakeModeRaw == "lidClosed") {
                viewModel.perform { viewModel.actions.setAwakeMode(machine.awakeModeRaw == "lidClosed" ? "preventSleep" : "lidClosed") }
            }
        case .displayAwake:
            CSMacSwitchRow(title: control.title, note: "Not used for the automatic choices", isOn: machine.keepDisplayAwakePreference) { viewModel.perform(viewModel.actions.toggleKeepDisplayAwake) }
        case .sleepDisplay:
            CSMacControlRow(title: control.title, note: "The screen turns off. This Mac keeps running.") {
                Button { viewModel.perform(viewModel.actions.sleepDisplay) } label: { CSLabel("Blackout", icon: "moon") }.csButton().accessibilityLabel("Blackout display")
            }
        case .cooling:
            CSMacControlRow(title: control.title, note: "How fast the fans react to heat") {
                CSMacMenuButton(title: Self.cooling(machine.coolingProfile), icon: "fan") {
                    machine.availableCoolingProfiles.map { profile in
                        let item = CSMenuItem(Self.cooling(profile)) { viewModel.perform { viewModel.actions.setCoolingProfile(profile) } }
                        item.state = profile == (machine.coolingProfile ?? "systemControl") ? .on : .off
                        return item
                    }
                }
            }
        }
    }

    private static func cooling(_ profile: String?) -> String {
        switch profile { case "aggressive": "Aggressive"; case "maximum": "Maximum"; case nil, "systemControl": "System"; default: profile?.capitalized ?? "System" }
    }
}
