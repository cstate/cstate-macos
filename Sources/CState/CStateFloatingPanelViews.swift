import AppKit
import SwiftUI

// What the floating panel shows. The window, its place and its drag are in CStateFloatingPanel.swift.

struct FloatingPanelView: View {
    @ObservedObject var panel: CStateFloatingPanel
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject var viewModel: OperatorViewModel
    @ObservedObject private var store = CSPanelStore.shared
    @ObservedObject private var alerts = CSMacAlerts.shared
    @CSScale private var scale

    /// Half the height of the pill, so the corners stay the same while the panel opens.
    private let radius: CGFloat = 18
    private var layout: CSPanelLayout { store.layout }
    /// An open panel hangs from its top edge, so the header never slides inside it.
    private var alignment: Alignment { panel.isCollapsed ? panel.corner.alignment : panel.corner.right ? .topTrailing : .topLeading }

    var body: some View {
        let count = InboxRules.panel(model.inboxItems, layout.inboxShow).count
        ZStack(alignment: alignment) {
            if panel.isCollapsed { FloatingPill(panel: panel, layout: layout, count: count).modifier(Measured { panel.fit($0, collapsed: true) }).transition(.opacity) }
            else { open(count).modifier(Measured { panel.fit($0, collapsed: false) }).transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .background(panel.isCollapsed ? CSColor.ink : CSMac.page)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .ignoresSafeArea()
        .onHover { panel.hover($0) }
        .onAppear { model.reloadInbox() }
        .onChange(of: viewModel.snapshot.refreshedAt) { _ in model.reloadInbox() }
    }

    private func open(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if panel.isCustomizing {
                ScrollView {
                    CSPanelCustomize(openMenu: panel.openMenu).padding(.horizontal, 14).padding(.bottom, 14)
                }.frame(height: min(480 * scale, (NSScreen.main?.visibleFrame.height ?? 800) - 90)).modifier(CSMacReveal(id: "customize", rises: false))
            } else {
                if layout.tabs.count > 1 {
                    CSMacSegmented(options: layout.tabs.map { ($0, $0 == .inbox && count > 0 ? "Inbox \(count)" : $0.title) }, selection: Binding(get: { panel.shownTab }, set: { panel.tab = $0 }), label: "Panel", fills: true, dots: alerts.now.isEmpty ? [] : [.mac])
                        .padding(.horizontal, 10)
                }
                Group {
                    switch panel.shownTab {
                    case .prompts: FloatingPrompts(panel: panel, layout: layout)
                    case .inbox: FloatingInbox(panel: panel, model: model, viewModel: viewModel)
                    case .notes: FloatingNotes(panel: panel, layout: layout)
                    case .mac: FloatingMac(panel: panel, viewModel: viewModel, layout: layout)
                    }
                }
                // Only the content fades. The header and the tabs stay where they are.
                .modifier(CSMacReveal(id: panel.shownTab, rises: false))
                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 12)
            }
        }
        .frame(width: layout.width.points * scale).fixedSize(horizontal: false, vertical: true)
        // The empty parts of the panel move it too.
        .background { PanelHandle(panel: panel).accessibilityHidden(true) }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Group {
                if panel.isCustomizing { Text("Customize").csFont(.body, .semibold).accessibilityAddTraits(.isHeader) }
                else { Image("CStateWordmark").resizable().scaledToFit().frame(width: 58 * scale, height: 15 * scale).accessibilityLabel("cState") }
            }
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .overlay { PanelHandle(panel: panel).accessibilityHidden(true) }
            if panel.isCustomizing {
                Button("Done") { panel.isCustomizing = false }.csButton()
            } else {
                icon("gear", "Customize the panel", weight: .regular, size: 17) { panel.isCustomizing = true }
                icon("corners-out", "Open the cState window") { panel.openMain() }
                icon("minus", "Collapse to the pill") { panel.setCollapsed(true) }
                icon("x", "Close. The cState menu opens it again.") { panel.close() }
            }
        }.padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
    }
    private func icon(_ name: String, _ label: String, weight: CSIcon.Weight = .bold, size: CGFloat = 14, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { CSIcon(name, weight, size: size) }.buttonStyle(CSMacIconButtonStyle()).help(label).accessibilityLabel(label)
    }
}

/// Reports the size of a view now and after each change.
private struct Measured: ViewModifier {
    let report: (CGSize) -> Void
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { g in
                Color.clear
                    .onAppear { let size = g.size; DispatchQueue.main.async { report(size) } }
                    .onChange(of: g.size) { size in DispatchQueue.main.async { report(size) } }
            }
        }
    }
}

// MARK: Pill

/// The collapsed panel. A click opens it, a drag moves it and a right-click opens the cState menu.
private struct FloatingPill: View {
    let panel: CStateFloatingPanel
    let layout: CSPanelLayout
    let count: Int
    @ObservedObject private var stats = CSMacStats.shared
    @ObservedObject private var alerts = CSMacAlerts.shared
    private var text: String? {
        switch layout.pillShows {
        case .needsYou: count == 0 ? nil : layout.inboxShow == .unread ? "\(count) unread" : count == 1 ? "1 needs you" : "\(count) need you"
        case .cpu: stats.reading?.cpu.map { "CPU \(Int($0.rounded()))%" }
        case .memory: stats.reading?.memoryUsed.map { "Memory \(MacFormat.memory($0))" }
        case .logo: nil
        }
    }
    var body: some View {
        let alert = layout.pillDot ? alerts.now.first?.title : nil
        HStack(spacing: 8) {
            CSMacMark(size: 18, color: .white)
            if let text { Text(text).csFont(.body, .semibold).monospacedDigit().foregroundStyle(.white).lineLimit(1).contentTransition(.numericText()) }
            if alert != nil { CSMacAttentionDot() }
        }
        .padding(.leading, 10).padding(.trailing, text != nil || alert != nil ? 14 : 10).csHeight(36).fixedSize()
        .overlay { PanelHandle(panel: panel) { panel.setCollapsed(false) } }
        .help([alert, "Click to open the panel"].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore).accessibilityLabel("cState panel").accessibilityValue([text ?? "Nothing needs you", alert].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton).accessibilityAction { panel.setCollapsed(false) }
    }
}

/// The mark in the color of its place. The dot stays orange, as the brand asks.
private struct CSMacMark: View {
    let size: CGFloat
    let color: Color
    @CSScale private var scale
    var body: some View {
        Canvas { context, area in
            let transform = CSLogoGeometry.transform(into: CGRect(origin: .zero, size: area))
            context.fill(Path(CSLogoGeometry.c).applying(transform), with: .color(color))
            context.fill(Path(CSLogoGeometry.dot).applying(transform), with: .color(Color(cgColor: CSAppIconArt.orange)))
        }
        .frame(width: size * scale * CSLogoGeometry.aspect, height: size * scale).accessibilityHidden(true)
    }
}

/// Moves the panel. It tells a click from a drag, and a right-click opens the cState menu.
private struct PanelHandle: NSViewRepresentable {
    let panel: CStateFloatingPanel
    var click: () -> Void = {}
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.panel = panel; view.click = click }
    final class Handle: NSView {
        weak var panel: CStateFloatingPanel?
        var click: () -> Void = {}
        private var start: NSPoint?
        private var dragging = false
        /// The pointer on the screen. A point in the window would shake, because the window moves with the pointer.
        private static func point(_ event: NSEvent) -> NSPoint {
            guard let place = event.cgEvent?.location, let main = NSScreen.screens.first else { return NSEvent.mouseLocation }
            return NSPoint(x: place.x, y: main.frame.maxY - place.y)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { start = Self.point(event); dragging = false }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let mouse = Self.point(event)
            if !dragging {
                guard hypot(mouse.x - start.x, mouse.y - start.y) > 3 else { return }
                dragging = true; panel?.dragBegan(at: start)
            }
            panel?.dragMoved(to: mouse)
        }
        override func mouseUp(with event: NSEvent) {
            if dragging { panel?.dragEnded(at: Self.point(event)) } else if start != nil { click() }
            start = nil; dragging = false
        }
        override func rightMouseDown(with event: NSEvent) { panel?.openMenu() }
    }
}

// MARK: Prompts

private struct FloatingPrompts: View {
    let panel: CStateFloatingPanel
    let layout: CSPanelLayout
    @ObservedObject private var prompts = CSPromptStore.shared
    @ObservedObject private var notes = CSNoteStore.shared
    @State private var query = ""

    private var shown: [CSPrompt] {
        switch layout.promptOrder {
        case .favoritesFirst: prompts.ranked
        case .favoritesOnly: prompts.ranked.filter(prompts.isFavorite)
        // The rank keeps the order of prompts with the same count.
        case .mostUsed: prompts.ranked.enumerated().sorted { (prompts.count($0.element), -$0.offset) > (prompts.count($1.element), -$1.offset) }.map(\.element)
        }
    }
    private var hasNotes: Bool { layout.notesInPrompts && !layout.tabs.contains(.notes) }

    var body: some View {
        if hasNotes, let note = notes.opened { FloatingNote(panel: panel, note: note).modifier(CSMacReveal(id: note.id, rises: false)) } else { list }
    }

    private var list: some View {
        let all = shown, found = query.isEmpty ? all : all.filter { $0.matches(query) }
        return VStack(alignment: .leading, spacing: 0) {
            if prompts.all.isEmpty {
                CSMacEmpty(icon: "chat-text", title: "No prompts yet", text: "Add the text you paste often. One click here then copies it.") {
                    Button { panel.openPane(.prompts); prompts.wantsNew = true } label: { CSLabel("New prompt", icon: "plus") }.csButton(.primary)
                }
            } else {
                if all.count > layout.promptsPerPage { CSMacSearchField(text: $query, prompt: "Search \(all.count) prompts", fills: true).padding(.bottom, 4) }
                if all.isEmpty { Text("No favorites yet. Star a prompt to see it here.").csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8) }
                else if found.isEmpty { Text("No prompt has these words.").csFont(.body).foregroundStyle(CSColor.secondary).padding(.vertical, 8) }
                else {
                    CSMacPages(items: found, size: layout.promptsPerPage, name: "prompts", rowHeight: 32) { prompt in
                        CSMacCopyRow(title: prompt.title, help: "Click to copy:\n" + prompt.text.prefix(300), starred: prompts.isFavorite(prompt)) { prompts.copy(prompt) }
                    }
                }
                CSMacWideButton(title: "Open Prompts") { panel.openPane(.prompts) }.padding(.top, 8)
            }
            if hasNotes { CSMacSection("Notes"); FloatingNoteList(panel: panel, size: 4) }
        }
    }
}

// MARK: Notes

private struct FloatingNotes: View {
    let panel: CStateFloatingPanel
    let layout: CSPanelLayout
    @ObservedObject private var notes = CSNoteStore.shared
    var body: some View {
        if let note = notes.opened { FloatingNote(panel: panel, note: note).modifier(CSMacReveal(id: note.id, rises: false)) } else { FloatingNoteList(panel: panel, size: layout.promptsPerPage) }
    }
}

private struct FloatingNoteList: View {
    let panel: CStateFloatingPanel
    let size: Int
    @ObservedObject private var store = CSNoteStore.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacPages(items: store.notes.filter { !$0.isBlank }, size: size, name: "notes", rowHeight: 32, keys: false) { note in
                CSMacCopyRow(title: note.title, help: "Click to open:\n" + note.text.prefix(300), open: { store.open(note) }) { FloatingNote.copy(note) }
            }
            if store.deleted != nil {
                HStack { Text("Note deleted").csFont(.body).foregroundStyle(CSColor.secondary); Spacer(); Button("Undo") { store.undo() }.csButton() }.padding(.top, 8)
            } else {
                CSMacWideButton(title: "New note", icon: "plus") { store.add() }.padding(.top, store.notes.isEmpty ? 0 : 8)
            }
        }
    }
}

/// One open note: its text, and buttons that say what they do.
private struct FloatingNote: View {
    let panel: CStateFloatingPanel
    let note: CSNote
    @ObservedObject private var store = CSNoteStore.shared
    @ObservedObject private var prompts = CSPromptStore.shared
    @StateObject private var copied = CSMacFlash()
    @State private var message: (text: String, failed: Bool)?
    @FocusState private var writing: Bool
    @CSScale private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { store.close() } label: { HStack(spacing: 4) { CSIcon("caret-left", .bold, size: 12); Text("Back") } }.csButton()
                Spacer()
                CSMacMoreButton(label: "More for this note") {
                    [CSMenuItem("Save as prompt") { keep() }, CSMenuItem("Delete note") { store.delete(note) }]
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { note.text }, set: { store.write($0) }))
                    .csFont(.body).scrollContentBackground(.hidden).focused($writing).accessibilityLabel("Note")
                if note.text.isEmpty {
                    Text("Write a note…").csFont(.body).foregroundStyle(CSColor.secondary).padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 10).frame(height: 180 * scale)
            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 8) {
                CSMacWideButton(title: copied.on ? "Copied" : "Copy", icon: copied.on ? "check" : "copy") { Self.copy(note); copied.fire("Copied the note") }.disabled(note.isBlank)
                CSMacWideButton(title: "Done") { store.close() }
            }
            if let message { Text(message.text).csFont(.callout).foregroundStyle(message.failed ? CSTone.red.text : CSColor.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .modifier(CStateBackSwipeSurface(back: { store.close() }))
        .onAppear { if note.text.isEmpty { panel.takeKeyboard(); DispatchQueue.main.async { writing = true } } }
    }

    static func copy(_ note: CSNote) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CSPromptRules.clean(note.text), forType: .string)
    }
    /// The first line becomes the title of the prompt.
    private func keep() {
        guard !note.isBlank else { return }
        let text = CSPromptRules.clean(note.text)
        Task {
            do { try await prompts.save(nil, title: String(note.title.prefix(60)), body: text, labels: [], toTeam: false); message = ("Saved as a prompt", false) }
            catch { message = ((error as? LocalizedError)?.errorDescription ?? "The prompt was not saved.", true) }
        }
    }
}

// MARK: Inbox

private struct FloatingInbox: View {
    let panel: CStateFloatingPanel
    @ObservedObject var model: CStateLocalWorkspaceModel
    @ObservedObject var viewModel: OperatorViewModel
    @ObservedObject private var store = CSPanelStore.shared

    var body: some View {
        let items = InboxRules.panel(model.inboxItems, store.layout.inboxShow)
        VStack(alignment: .leading, spacing: 0) {
            CSMacMenuButton(title: store.layout.inboxShow.title, icon: "funnel") { CSPanelCustomize.items(store.layout.inboxShow, \.title) { store.layout.inboxShow = $0 } }
                .help("Choose what the Inbox tab shows").padding(.bottom, 4)
            if items.isEmpty {
                if viewModel.snapshot.refreshedAt == nil { CSMacLoading("Reading your chats…") } else { CSMacQuiet(text: "All clear") }
            } else {
                CSMacPages(items: items, size: 5, name: "items", rowHeight: store.layout.inboxNote ? 44 : 32) { row($0) }
            }
            CSMacWideButton(title: "Open Inbox") { panel.openPane(.inbox) }.padding(.top, 8)
        }
    }

    private func row(_ item: InboxItem) -> some View {
        HStack(spacing: 4) {
            Button { open(item) } label: {
                HStack(spacing: 10) {
                    lead(item).foregroundStyle(CSMac.icon).csMinWidth(20)
                        .overlay(alignment: .topTrailing) { if item.isUnread { CSMacUnreadDot() } }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(title(item)).csFont(.body, item.isUnread ? .semibold : .regular).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(CSFormat.ago(item.date)).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).fixedSize()
                        }
                        if store.layout.inboxNote { Text(item.note).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1) }
                    }
                }.csHeight(store.layout.inboxNote ? 44 : 32).contentShape(Rectangle())
            }
            .buttonStyle(CSMacRowStyle()).help(title(item) + "\n" + item.note).accessibilityLabel("\(item.isUnread ? "Unread. " : "")\(title(item)). \(item.note)")
            Button { model.setDone(item) } label: { CSIcon("check", size: 16) }.buttonStyle(CSMacIconButtonStyle()).help("Mark as done").accessibilityLabel("Mark \(title(item)) as done")
        }
    }
    @ViewBuilder private func lead(_ item: InboxItem) -> some View {
        switch item.content {
        case .chat(let thread): CSAgentMark(id: thread.source.agentID, size: 17)
        case .file: CSIcon("tray", size: 18)
        }
    }
    private func title(_ item: InboxItem) -> String {
        switch item.content { case .chat(let thread): thread.title; case .file(let file): file.filename }
    }
    private func open(_ item: InboxItem) {
        model.setRead(item)
        switch item.content { case .chat(let thread): viewModel.openInApp(thread); case .file(let file): model.reveal(file) }
    }
}

// MARK: Mac

private struct FloatingMac: View {
    let panel: CStateFloatingPanel
    @ObservedObject var viewModel: OperatorViewModel
    let layout: CSPanelLayout
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CStateMacTiles(tiles: layout.tiles, style: layout.drawnStyle) { panel.openPane(.thisMac) }
            if !layout.controls.isEmpty { CStateMacControls(viewModel: viewModel, titled: false, shown: layout.controls) }
        }
    }
}

// MARK: Customize

/// Every option of the floating panel. The gear of the panel and Settings show the same list, and a change shows at once.
struct CSPanelCustomize: View {
    var openMenu: (() -> Void)? = nil
    @ObservedObject private var store = CSPanelStore.shared
    @ObservedObject private var stats = CSMacStats.shared

    /// The choices of a menu, with a check at the current one.
    static func items<T: CaseIterable & Equatable>(_ now: T, _ title: KeyPath<T, String>, set: @escaping (T) -> Void) -> [NSMenuItem] {
        T.allCases.map { option in
            let item = CSMenuItem(option[keyPath: title]) { set(option) }
            item.state = option == now ? .on : .off
            return item
        }
    }
    private func pick<T: CaseIterable & Equatable>(_ title: String, _ path: WritableKeyPath<CSPanelLayout, T>, _ name: KeyPath<T, String>) -> some View {
        CSMacControlRow(title: title) { CSMacMenuButton(title: store.layout[keyPath: path][keyPath: name]) { Self.items(store.layout[keyPath: path], name) { store.layout[keyPath: path] = $0 } } }
    }
    private func flag(_ title: String, _ path: WritableKeyPath<CSPanelLayout, Bool>, note: String? = nil) -> some View {
        CSMacSwitchRow(title: title, note: note, isOn: store.layout[keyPath: path]) { store.layout[keyPath: path].toggle() }
    }
    /// The tiles this Mac has a reading for.
    private var tiles: [CSPanelLayout.Tile] {
        guard let r = stats.reading else { return CSPanelLayout.Tile.allCases }
        return CSPanelLayout.Tile.allCases.filter { tile in
            switch tile {
            case .temperature: r.temperature != nil
            case .fans: r.fanRPM != nil
            case .battery: r.battery != nil
            default: true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSection("Tabs", first: openMenu != nil)
            CSMacReorderList(all: CSPanelLayout.Tab.allCases, on: $store.layout.tabs, keepsOne: true) { $0.title }

            CSMacSection("Prompts and notes")
            pick("Show", \.promptOrder, \.title)
            CSMacControlRow(title: "Rows on a page") {
                CSMacSegmented(options: CSPanelLayout.pageSizes.map { ($0, "\($0)") }, selection: $store.layout.promptsPerPage, label: "Rows on a page")
            }
            if !store.layout.tabs.contains(.notes) { flag("Notes under the prompts", \.notesInPrompts) }

            CSMacSection("Inbox")
            pick("Show", \.inboxShow, \.title)
            flag("Show the question", \.inboxNote)

            CSMacSection("Mac tiles")
            pick("Style", \.tileStyle, \.title)
            // A tile that this Mac cannot read keeps its place in the saved list.
            CSMacReorderList(all: tiles, on: Binding(get: { store.layout.tiles.filter(tiles.contains) }, set: { new in store.layout.tiles = new + store.layout.tiles.filter { !tiles.contains($0) } })) { $0.title }

            CSMacSection("Mac controls")
            CSMacReorderList(all: CSPanelLayout.Control.allCases, on: $store.layout.controls) { $0.title }

            CSMacSection("Orange dot for")
            ForEach(MacAlert.allCases) { alert in
                CSMacSwitchRow(title: alert.title, isOn: !store.layout.alertsOff.contains(alert)) {
                    if store.layout.alertsOff.contains(alert) { store.layout.alertsOff.removeAll { $0 == alert } } else { store.layout.alertsOff.append(alert) }
                }
            }

            CSMacSection("Pill")
            pick("Show", \.pillShows, \.title)
            flag("Orange dot", \.pillDot, note: "When this Mac needs attention")

            CSMacSection("Panel")
            CSMacControlRow(title: "Width") { CSMacSegmented(options: CSPanelLayout.Width.allCases.map { ($0, $0.title) }, selection: $store.layout.width, label: "Width") }
            flag("Stay on top", \.onTop)
            flag("Show over full-screen apps", \.fullScreen)
            flag("Snap to edges", \.snap, note: "Hold Command to place it freely")
            flag("Fade while not in use", \.fade)
            CSMacControlRow(title: "Shortcut", note: CSHotKey.isRefused ? "Another app uses this key" : "Shows or hides the panel") { CSShortcutButton(shortcut: $store.layout.shortcut) }

            VStack(spacing: 8) {
                if store.beforeReset != nil { CSMacWideButton(title: "Undo reset", icon: "arrow-counter-clockwise") { store.undoReset() } }
                else { CSMacWideButton(title: "Reset to default") { store.reset() }.disabled(store.layout == CSPanelLayout()) }
                if let openMenu { CSMacWideButton(title: "Whole cState menu", action: openMenu) }
            }.padding(.top, 18)
        }
    }
}
