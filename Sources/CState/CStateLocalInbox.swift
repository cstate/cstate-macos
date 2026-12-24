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
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                CSMacSection("\(group.id) · \(group.items.count)", first: index == 0 && !hasMore)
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

    /// Active items by kind, then what the person put away.
    private static func groups(_ items: [InboxItem]) -> [Group] {
        InboxKind.allCases.map { kind in Group(id: kind.title, items: items.filter { $0.isActive && $0.kind == kind }) }.filter { !$0.items.isEmpty }
            + [Group(id: "Snoozed", items: items.filter { !$0.isDone && $0.snoozedUntil != nil }), Group(id: "Done", items: items.filter(\.isDone))].filter { !$0.items.isEmpty }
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
            case .needsYou: CSMacQuiet(text: "All clear")
            case .unread: CSMacQuiet(text: "All read")
            case .all: CSMacEmpty("tray", "Inbox is empty", "Questions from your agents and files sent from your iPhone appear here.")
            }
        }
    }

    @ViewBuilder private func row(_ item: InboxItem) -> some View {
        switch item.content {
        case .chat(let thread):
            InboxRow(item: item, title: thread.title, note: [item.project, item.note].compactMap { $0 }.joined(separator: " · "), model: model) {
                CSAgentMark(id: thread.source.agentID)
            } open: {
                model.setRead(item); viewModel.selectedCodexThread = thread
            } action: {
                if item.kind == .question { Button { model.setRead(item); viewModel.selectedCodexThread = thread } label: { Text("Answer") }.csButton().help("Read the chat and answer it here") }
                Button { model.setRead(item); viewModel.openInApp(thread) } label: { CSIcon("arrow-square-out", size: 16) }.buttonStyle(CSMacIconButtonStyle())
                    .help("Open in \(thread.source.appName)").accessibilityLabel("Open \(thread.title) in \(thread.source.appName)")
            }
        case .file(let file):
            InboxRow(item: item, title: file.filename, note: item.note, model: model, remove: { removing = $0 }) {
                CSIcon("tray", size: 20)
            } open: {
                model.setRead(item); model.reveal(file)
            } action: {
                Button { model.setRead(item); model.place(file) } label: { Text("Copy to…") }.csButton()
                Button { removing = file } label: { CSIcon("trash", size: 15) }
                    .buttonStyle(CSMacIconButtonStyle()).foregroundStyle(CSTone.red.text).help("Remove \(file.filename)").accessibilityLabel("Remove \(file.filename)")
            }
        case .notice(let notice):
            InboxRow(item: item, title: notice.title, note: item.note, model: model) {
                CSIcon(notice.kind.icon, size: 20)
            } open: {
                model.setRead(item); model.open(notice)
            } action: { EmptyView() }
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

    /// The times that the clock button and the menus offer.
    static func snoozes(now: Date = Date()) -> [(title: String, until: Date)] {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now).flatMap { calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0) }
        let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 9, weekday: 2), matchingPolicy: .nextTime)
        return [("For 1 hour", now.addingTimeInterval(3_600))] + (tomorrow.map { [("Until tomorrow, 9:00", $0)] } ?? []) + (monday.map { [("Until Monday, 9:00", $0)] } ?? [])
    }
}

/// One row: a dot while it is unread, what it is about, its age, then its actions.
private struct InboxRow<Lead: View, Action: View>: View {
    let item: InboxItem
    let title: String
    let note: String
    let model: CStateLocalWorkspaceModel
    var remove: ((RemoteContextInboxItem) -> Void)? = nil
    @ViewBuilder var lead: Lead
    let open: () -> Void
    @ViewBuilder var action: Action
    @StateObject private var anchor = CSAnchor()

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    lead.foregroundStyle(CSMac.icon).csMinWidth(22)
                        .overlay(alignment: .topTrailing) { if item.isUnread && item.isActive { CSMacUnreadDot() } }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).csFont(.body, item.isUnread && item.isActive ? .semibold : .regular).lineLimit(1)
                        Text(note).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(age).csFont(.callout).foregroundStyle(CSColor.secondary).monospacedDigit().lineLimit(1).fixedSize()
                }
                .padding(.vertical, 7).csHeight(50).contentShape(Rectangle())
            }
            .buttonStyle(CSMacRowStyle()).help(note)
            .accessibilityLabel("\(item.isUnread && item.isActive ? "Unread. " : "")\(title). \(note)").accessibilityValue(age)
            if item.isActive {
                action
                Button(action: snoozeMenu) { CSIcon("clock", size: 16) }.buttonStyle(CSMacIconButtonStyle()).background(CSAnchorView(anchor: anchor)).help("Snooze").accessibilityLabel("Snooze \(title)")
                Button { model.setDone(item) } label: { CSIcon("check", size: 16) }.buttonStyle(CSMacIconButtonStyle()).help("Mark as done").accessibilityLabel("Mark \(title) as done")
            } else {
                Button { if item.isDone { model.setDone(item, false) } else { model.snooze(item, until: nil) } } label: { Text("Move back") }.csButton()
            }
        }
        .contentShape(Rectangle())
        .contextMenu { InboxMenu(item: item, model: model, viewModel: model.operatorModel, remove: remove) { _ in open() } }
    }

    private var age: String {
        if !item.isDone, let until = item.snoozedUntil { return "Until \(until.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" }
        return relativeTime(item.date)
    }

    private func snoozeMenu() {
        guard let view = anchor.view else { return }
        let menu = NSMenu(), now = Date(), calendar = Calendar.current
        let nine = DateComponents(hour: 9, minute: 0)
        let tomorrow = calendar.nextDate(after: calendar.startOfDay(for: now).addingTimeInterval(86_399), matching: nine, matchingPolicy: .nextTime)
        let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0, weekday: 2), matchingPolicy: .nextTime)
        menu.addItem(CSMenuItem("For 1 hour") { model.snooze(item, until: now.addingTimeInterval(3_600)) })
        if let tomorrow { menu.addItem(CSMenuItem("Until tomorrow, 9:00") { model.snooze(item, until: tomorrow) }) }
        if let monday { menu.addItem(CSMenuItem("Until Monday, 9:00") { model.snooze(item, until: monday) }) }
        menu.csFit()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4), in: view)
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
