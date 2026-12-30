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

    /// The pill has round ends at every text size, so it is a true circle when it shows only the logo.
    private var shape: RoundedRectangle { panel.isCollapsed ? RoundedRectangle(cornerRadius: FloatingPill.height * scale / 2, style: .circular) : RoundedRectangle(cornerRadius: 18, style: .continuous) }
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
        .clipShape(shape)
        .ignoresSafeArea()
        .onHover { panel.hover($0) }
        .onAppear { model.reloadInbox() }
        // A closed panel keeps its content, and nobody reads it.
        .onChange(of: viewModel.snapshot.refreshedAt) { _ in if panel.isOpen { model.reloadInbox() } }
        .onChange(of: panel.isOpen) { isOpen in if isOpen { model.reloadInbox() } }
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
/// It is black and white while nothing needs you. The dot inside the c turns orange when something does.
private struct FloatingPill: View {
    static let height: CGFloat = 36
    let panel: CStateFloatingPanel
    let layout: CSPanelLayout
    let count: Int
    @ObservedObject private var stats = CSMacStats.shared
    @ObservedObject private var alerts = CSMacAlerts.shared
    @CSScale private var scale
    @State private var hover = false
    private var text: String? {
        switch layout.pillShows {
        case .needsYou: count == 0 ? nil : layout.inboxShow != .needsYou ? "\(count) unread" : count == 1 ? "1 needs you" : "\(count) need you"
        case .cpu: stats.reading?.cpu.map { "CPU \(Int($0.rounded()))%" }
        case .memory: stats.reading?.memoryUsed.map { "Memory \(MacFormat.memory($0))" }
        case .logo: nil
        }
    }
    var body: some View {
        let alert = layout.pillDot ? alerts.now.first?.title : nil
        let waiting = count == 0 ? nil : count == 1 ? "1 item in the inbox" : "\(count) items in the inbox"
        HStack(spacing: 8 * scale) {
            CSMacMark(size: 18, isLit: layout.pillDot && (count > 0 || alert != nil))
            if let text { Text(text).csFont(.body, .semibold).monospacedDigit().foregroundStyle(.white).lineLimit(1) }
        }
        .padding(.leading, text == nil ? 0 : 10 * scale).padding(.trailing, text == nil ? 0 : 14 * scale)
        .csMinWidth(Self.height).csHeight(Self.height).fixedSize()
        .background(.white.opacity(hover ? 0.14 : 0)).animation(.easeOut(duration: 0.12), value: hover)
        .overlay { PanelHandle(panel: panel) { panel.setCollapsed(false) } }
        .onHover { hover = $0 }
        .help([text == nil ? waiting : nil, alert, "Click to open the panel"].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore).accessibilityLabel("cState panel").accessibilityValue([text ?? waiting ?? (alert == nil ? "Nothing needs you" : nil), alert].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton).accessibilityAction { panel.setCollapsed(false) }
    }
}

/// The white mark of the pill. Only a lit dot has a color.
private struct CSMacMark: View {
    let size: CGFloat
    let isLit: Bool
    @CSScale private var scale
    var body: some View {
        ZStack { CSLogoC().fill(.white); CSLogoDot().fill(isLit ? CSColor.orange : .white) }
            .animation(.easeOut(duration: 0.2), value: isLit)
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
    /// Only to draw again when the order changes on the Prompts screen.
    @AppStorage(CSPromptSort.key) private var sort = CSPromptSort.used.rawValue
    @State private var query = ""

    private var shown: [CSPrompt] {
        let list = ordered
        guard let fresh = list.first(where: { $0.id == prompts.freshID }) else { return list }
        return [fresh] + list.filter { $0.id != fresh.id }
    }
    private var ordered: [CSPrompt] {
        // The order in each group is the one of the Prompts screen.
        _ = sort
        let ranked = prompts.ranked, favorites = ranked.filter(prompts.isFavorite)
        return switch layout.promptOrder {
        case .favoritesFirst: favorites + ranked.filter { !prompts.isFavorite($0) }
        case .favoritesOnly: favorites
        }
    }

    var body: some View {
        if let prompt = prompts.opened { FloatingPrompt(panel: panel, prompt: prompt).modifier(CSMacReveal(id: prompt.id, rises: false)) } else { list }
    }

    private var list: some View {
        let all = shown, found = query.isEmpty ? all : all.filter { $0.matches(query) }
        return VStack(alignment: .leading, spacing: 0) {
            if prompts.isEmpty {
                CSMacEmpty(icon: "chat-text", title: "No prompts yet", text: "Keep any text you need often. One click here then copies it.") {
                    Button { prompts.startNew() } label: { CSLabel("New prompt", icon: "plus") }.csButton(.primary)
                }
            } else {
                if all.count > layout.promptsPerPage { CSMacSearchField(text: $query, prompt: "Search \(all.count) prompts", fills: true).padding(.bottom, 4) }
                if all.isEmpty { Text("No favorites yet. Right-click a prompt to add it.").csFont(.body).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8) }
                else if found.isEmpty { Text("No prompt has these words.").csFont(.body).foregroundStyle(CSColor.secondary).padding(.vertical, 8) }
                else {
                    CSMacPages(items: found, size: layout.promptsPerPage, name: "prompts", rowHeight: 32) { prompt in
                        CSMacCopyRow(title: prompt.title, help: "Click to copy. Right-click for more.\n" + prompt.text.prefix(300), starred: prompts.isFavorite(prompt)) { prompts.copy(prompt) }
                            .contextMenu { menu(prompt) }
                    }
                }
                HStack(spacing: 8) {
                    CSMacWideButton(title: "Open all") { panel.openPane(.prompts) }.help("Open Prompts in the cState window")
                    CSMacWideButton(title: "New", icon: "plus") { prompts.startNew() }.help("Write a new prompt here").accessibilityLabel("New prompt")
                }.padding(.top, 8)
            }
            if let last = prompts.deleted {
                HStack(spacing: 8) {
                    Text("Deleted \(last.prompt.title)").csFont(.body).foregroundStyle(CSColor.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Undo") { prompts.undoDelete() }.csButton()
                }.padding(.top, 8)
            }
        }
    }

    @ViewBuilder private func menu(_ prompt: CSPrompt) -> some View {
        CSPromptMenuItems(prompt: prompt) { if prompt.isTeam { window(prompt, edits: true) } else { prompts.open(prompt) } }
        Button("Open in cState") { window(prompt, edits: false) }
        // To delete a team prompt asks first, and that question is in the window.
        if !prompt.isTeam { Divider(); Button("Delete", role: .destructive) { prompts.remove(prompt) } }
    }
    private func window(_ prompt: CSPrompt, edits: Bool) { panel.openPane(.prompts); prompts.wants = (prompt.id, edits) }
}

/// One open prompt: its title, its text, and buttons that say what they do. It saves while the person types.
private struct FloatingPrompt: View {
    let panel: CStateFloatingPanel
    let prompt: CSPrompt
    @ObservedObject private var prompts = CSPromptStore.shared
    @StateObject private var copied = CSMacFlash()
    @State private var title = ""
    @FocusState private var writing: Bool
    @CSScale private var scale

    var body: some View {
        let isBlank = prompt.preview.isEmpty
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { prompts.close() } label: { HStack(spacing: 4) { CSIcon("caret-left", .bold, size: 12); Text("Back") } }.csButton()
                Spacer()
                if !isBlank {
                    CSMacMoreButton(label: "More for this prompt") {
                        [CSMenuItem(prompts.isFavorite(prompt) ? "Remove from Favorites" : "Add to Favorites") { prompts.toggleFavorite(prompt) },
                         CSMenuItem("Open in cState") { let id = prompt.id; prompts.close(); panel.openPane(.prompts); prompts.wants = (id, false) },
                         .separator(), CSMenuItem("Delete") { prompts.remove(prompt) }]
                    }
                }
            }
            TextField("Title", text: $title, prompt: Text(isBlank ? "Title" : CSPromptRules.title(of: prompt.body)))
                .textFieldStyle(.plain).csFont(.body, .semibold).padding(.horizontal, 12)
                .onChange(of: title) { prompts.write(title: $0) }
                .help("Without a title, the first line of the text is the title")
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { prompt.body }, set: { prompts.write(text: $0) }))
                    .csFont(.body).scrollContentBackground(.hidden).focused($writing).accessibilityLabel("Text")
                if prompt.body.isEmpty {
                    Text("Write or paste a text…").csFont(.body).foregroundStyle(CSColor.secondary).padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 10).frame(height: 180 * scale)
            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if prompt.body.count > CSPromptRules.maxBody { Text("This text is too long to sync. It stays on this Mac.").csFont(.callout).foregroundStyle(CSColor.secondary) }
            HStack(spacing: 8) {
                CSMacWideButton(title: copied.on ? "Copied" : "Copy", icon: copied.on ? "check" : "copy") { prompts.copy(prompt); copied.fire("Copied \(prompt.title)") }.disabled(isBlank)
                CSMacWideButton(title: "Done") { prompts.close() }
            }
        }
        .modifier(CStateBackSwipeSurface(back: { prompts.close() }))
        .onAppear {
            title = CSPromptStore.followsText(prompt) ? "" : prompt.title
            if prompt.body.isEmpty { panel.takeKeyboard(); DispatchQueue.main.async { writing = true } }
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
                if viewModel.snapshot.refreshedAt == nil { CSMacLoading("Reading your chats…") } else if let store = CSStore.shared { CSMacClear("All clear").environmentObject(store) } else { CSMacQuiet(text: "All clear") }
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
        .contentShape(Rectangle())
        .contextMenu { InboxMenu(item: item, model: model, viewModel: viewModel) { panel.openPane(.inbox); viewModel.selectedCodexThread = $0 } }
    }
    @ViewBuilder private func lead(_ item: InboxItem) -> some View {
        switch item.content {
        case .chat(let thread): CSAgentMark(id: thread.source.agentID, size: 17)
        case .file: CSIcon("tray", size: 18)
        case .notice(let notice): CSIcon(notice.kind.icon, size: 18)
        }
    }
    private func title(_ item: InboxItem) -> String {
        switch item.content { case .chat(let thread): thread.title; case .file(let file): file.filename; case .notice(let notice): notice.title }
    }
    private func open(_ item: InboxItem) {
        model.setRead(item)
        switch item.content { case .chat(let thread): viewModel.openInApp(thread); case .file(let file): model.reveal(file); case .notice(let notice): panel.openPane(.ai); model.open(notice) }
    }
}

// MARK: Mac

private struct FloatingMac: View {
    let panel: CStateFloatingPanel
    @ObservedObject var viewModel: OperatorViewModel
    let layout: CSPanelLayout
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CStateMacTiles(tiles: layout.tiles, style: layout.drawnStyle, sizes: layout.tileSizes, customize: { panel.isCustomizing = true }) { panel.openPane(.thisMac) }
            if !layout.controls.isEmpty { CStateMacControls(viewModel: viewModel, titled: false, shown: layout.controls, customize: { panel.isCustomizing = true }) }
        }
    }
}

// MARK: Customize

/// Every option of the floating panel. The gear of the panel and Settings show the same list, and a change shows at once.
struct CSPanelCustomize: View {
    var openMenu: (() -> Void)? = nil
    @ObservedObject private var store = CSPanelStore.shared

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
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CSMacSection("Tabs", first: openMenu != nil)
            CSMacReorderList(all: CSPanelLayout.Tab.allCases, on: $store.layout.tabs, keepsOne: true) { $0.title }

            CSMacSection("Prompts")
            pick("Show", \.promptOrder, \.title)
            CSMacControlRow(title: "Rows on a page") {
                CSMacSegmented(options: CSPanelLayout.pageSizes.map { ($0, "\($0)") }, selection: $store.layout.promptsPerPage, label: "Rows on a page")
            }

            CSMacSection("Inbox")
            pick("Show", \.inboxShow, \.title)
            flag("Show the question", \.inboxNote)

            CSMacSection("Mac tiles")
            pick("Style", \.tileStyle, \.title)
            CSPanelTileEditor().padding(.top, 6)

            CSMacSection("Mac controls")
            CSMacReorderList(all: CSPanelLayout.Control.allCases, on: $store.layout.controls) { $0.title }

            CSMacSection("Orange dot for")
            ForEach(MacAlert.allCases) { alert in
                CSMacSwitchRow(title: alert.title, isOn: !store.layout.alertsOff.contains(alert)) {
                    if store.layout.alertsOff.contains(alert) { store.layout.alertsOff.removeAll { $0 == alert } } else { store.layout.alertsOff.append(alert) }
                }
                if alert == .storage { CSMacControlRow(title: "Disk limit", note: "Also for the notification in Devices") { CStateDiskLimitButton() } }
            }

            CSMacSection("Pill")
            pick("Show", \.pillShows, \.title)
            flag("Orange dot", \.pillDot, note: "When something needs you or this Mac needs attention")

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
