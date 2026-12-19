import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MonitorBotIncidentDraft: Equatable {
    var title = ""
    var body = ""
    var affected: Set<String> = []
    var kind = "incident"
    var state = "active"
    var severity = "notice"
    var summary = ""
    var pin = false
    var date: Date
    var scheduledStart: Date
    var scheduledEnd: Date
    var usesSchedule = false

    init(record: MonitorBotRecord? = nil, now: Date = Date()) {
        date = record?.date.flatMap(Self.parseDate) ?? now
        scheduledStart = record?.scheduledStart.flatMap(Self.parseDate) ?? now
        scheduledEnd = record?.scheduledEnd.flatMap(Self.parseDate) ?? now.addingTimeInterval(3600)
        guard let record else { return }
        title = record.title; affected = Set(record.affected); kind = record.kind
        state = record.state; severity = record.severity ?? (record.recordType == "incident" ? "notice" : "none")
        summary = record.summary ?? ""; pin = record.pin ?? false
        usesSchedule = record.scheduledStart != nil || record.scheduledEnd != nil
    }
    static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    func publicBody(record: MonitorBotRecord?) -> String {
        guard let record else { return body }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? record.body : record.body + (record.body.isEmpty ? "" : "\n\n") + body
    }
    func validation(record: MonitorBotRecord?) -> String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add a title." }
        if title.utf16.count > 300 { return "Use 300 characters or fewer for the title." }
        if record == nil && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write the first update." }
        if publicBody(record: record).utf16.count > 100_000 { return "The incident message is too long." }
        if summary.utf16.count > 2000 { return "Use 2,000 characters or fewer for the summary." }
        if affected.count > 100 || affected.contains(where: { $0.isEmpty || $0.utf16.count > 200 }) { return "Choose up to 100 component names, each under 201 characters." }
        if kind == "maintenance" && usesSchedule && scheduledEnd <= scheduledStart { return "Maintenance must end after it starts." }
        return nil
    }
    func values(record: MonitorBotRecord?) -> [String: Any] {
        var result: [String: Any] = ["title": title.trimmingCharacters(in: .whitespacesAndNewlines), "body": publicBody(record: record), "affected": affected.sorted(), "kind": kind, "state": state, "severity": severity, "summary": summary, "pin": pin]
        let format = ISO8601DateFormatter()
        if record == nil { result["date"] = format.string(from: date) }
        if kind == "maintenance" && usesSchedule {
            result["scheduledStart"] = format.string(from: scheduledStart)
            result["scheduledEnd"] = format.string(from: scheduledEnd)
        } else if record?.scheduledStart != nil || record?.scheduledEnd != nil {
            result["scheduledStart"] = NSNull(); result["scheduledEnd"] = NSNull()
        }
        return result
    }
}

@MainActor
final class MonitorBotComponentCatalog: ObservableObject {
    @Published private(set) var components: [MonitorBotComponent] = []
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    func load(_ client: MonitorBotClient?) async {
        loading = true; defer { loading = false }
        do { guard let client else { throw MonitorBotError.noCredential }; components = try await client.components(); message = nil }
        catch { message = error.localizedDescription }
    }
}

struct MonitorBotIncidentEditor: View {
    @ObservedObject var model: MonitorBotModel
    // Keep the edit base and If-Match revision fixed while background snapshots refresh.
    @State private var record: MonitorBotRecord?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MonitorBotIncidentDraft
    @State private var original: MonitorBotIncidentDraft
    @State private var requestID = UUID().uuidString
    @State private var confirmingDiscard = false
    @State private var choosingComponents = false
    @StateObject private var catalog = MonitorBotComponentCatalog()
    @State private var moreOptions = false
    @State private var publishing = false
    @State private var dryRunCompleted = false
    private var hasDraft: Bool { draft != original }
    private var isIncident: Bool { record == nil || record?.recordType == "incident" }
    private var affectsStatus:Bool {isIncident && !["maintenance", "announcement"].contains(draft.kind)}
    private var publishTitle: String { record == nil ? "Publish incident" : draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Save changes" : "Publish update" }

    init(model: MonitorBotModel, record: MonitorBotRecord?) {
        self.model = model; _record = State(initialValue: record)
        let seed = MonitorBotIncidentDraft(record: record)
        _draft = State(initialValue: seed); _original = State(initialValue: seed)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TextField("Title", text: $draft.title, prompt: Text("Title").foregroundColor(CStatePalette.secondary), axis: .vertical)
                        .cStateFont(.title3, weight: .semibold).textFieldStyle(.plain).accessibilityLabel("Title")
                    VStack(alignment: .leading, spacing: 12) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 20) { if isIncident { typePicker }; statePicker }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 12) { if isIncident { typePicker }; statePicker }
                        }
                        if affectsStatus {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) { Text("Severity").cStateFont(.body).csWidth(64, alignment: .leading); CSSegmentedPicker("Severity", selection: $draft.severity, options: Self.severities, showsTitle: false) }.fixedSize(horizontal: true, vertical: false)
                                HStack(spacing: 8) { Text("Severity").cStateFont(.body).csWidth(64, alignment: .leading); severityPicker.pickerStyle(.menu) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    componentSelection
                    MonitorBotMarkdownEditor(text: $draft.body)
                    DisclosureGroup("More options", isExpanded: $moreOptions) {
                        VStack(alignment: .leading, spacing: 14) {
                            TextField("Summary", text: $draft.summary, axis: .vertical).textFieldStyle(.roundedBorder).accessibilityLabel("Summary")
                            Toggle(isOn: $draft.pin) { Text("Pin to the status page").cStateFont(.body) }.controlSize(.large)
                            if record == nil { DatePicker(selection: $draft.date) { Text("Reported at").cStateFont(.body) }.controlSize(.large) }
                            if isIncident && draft.kind == "maintenance" {
                                Toggle(isOn: $draft.usesSchedule) { Text("Schedule a maintenance window").cStateFont(.body) }.controlSize(.large)
                                if draft.usesSchedule {
                                    DatePicker(selection: $draft.scheduledStart) { Text("Starts").cStateFont(.body) }.controlSize(.large)
                                    DatePicker(selection: $draft.scheduledEnd) { Text("Ends").cStateFont(.body) }.controlSize(.large)
                                }
                            }
                        }.padding(.top, 10)
                    }.cStateFont(.body)
                    if let message = model.message {
                        Label(message, systemImage: "exclamationmark.circle").cStateFont(.callout).foregroundStyle(CStatePalette.secondary).textSelection(.enabled)
                    }
                    if hasDraft, let validation = draft.validation(record: record) {
                        Text(validation).cStateFont(.callout).foregroundStyle(CStatePalette.secondary)
                    }
                }.padding(20).cStateFont(.body).disabled(publishing)
            }
            #if os(macOS)
            Divider()
            HStack(spacing: 10) {
                if dryRunCompleted { dryRunFeedback }
                Spacer()
                Button("Cancel") { cancel() }.keyboardShortcut(.cancelAction).cStateFont(.body).frame(minHeight: 32).buttonStyle(CStateActionButtonStyle()).controlSize(.large).disabled(publishing)
                Button { publish() } label: { publishLabel.frame(minWidth: 120, minHeight: 28) }.buttonStyle(CStateActionButtonStyle(prominent:true)).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command).disabled(!canPublish)
            }.padding(.horizontal, 20).padding(.vertical, 12)
            #endif
            }
            .navigationTitle(record == nil ? "Post an incident" : "Post an update")
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasDraft { confirmingDiscard = true } else { dismiss() } }.disabled(publishing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { publish() } label: {
                        HStack(spacing: 6) { if publishing { ProgressView().controlSize(.small) }; Text(publishTitle).cStateFont(.body, weight: .semibold) }
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canPublish)
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(width: 640, height: 620)
        #endif
        .tint(CStatePalette.action)
        #if os(iOS)
        .safeAreaInset(edge: .bottom) {
            if dryRunCompleted { dryRunFeedback.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(.bar) }
        }
        #endif
        .task { model.message = nil; await loadComponents() }
        .interactiveDismissDisabled(hasDraft || publishing)
        .confirmationDialog("Discard this update?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard update", role: .destructive) { dismiss() }; Button("Keep editing", role: .cancel) {}
        }
        .onChange(of: draft) { _ in requestID = UUID().uuidString }
        .onChange(of: draft.kind) { kind in
            if ["maintenance", "announcement"].contains(kind) { draft.severity = "notice" }
            if kind == "maintenance" && record == nil { draft.usesSchedule = true; moreOptions = true }
        }
    }
    private var typePicker: some View {
        HStack(spacing: 8) {
            Text("Type").cStateFont(.body).csWidth(64, alignment: .leading)
            Picker("Type", selection: $draft.kind) {
                Text("Incident").tag("incident"); Text("Maintenance").tag("maintenance"); Text("Announcement").tag("announcement")
                if !["incident", "maintenance", "announcement"].contains(draft.kind) { Text(draft.kind.capitalized).tag(draft.kind) }
            }.labelsHidden().controlSize(.large).frame(width: 150)
        }
    }
    private var statePicker: some View {
        HStack(spacing: 8) {
            Text("State").cStateFont(.body).csWidth(64, alignment: .leading)
            Picker("State", selection: $draft.state) {
                Text("Active").tag("active"); Text(affectsStatus ? "Resolved" : "Completed").tag("completed"); Text("Archived").tag("archived")
            }.labelsHidden().controlSize(.large).frame(width: 140)
        }
    }
    private static let severities: [(value: String, title: String)] = [(value: "notice", title: "Notice"), (value: "disrupted", title: "Disrupted"), (value: "down", title: "Major outage")]
    private var severityPicker: some View {
        Picker("Severity", selection: $draft.severity) { Text("Notice").tag("notice"); Text("Disrupted").tag("disrupted"); Text("Major outage").tag("down") }.labelsHidden().controlSize(.large)
    }
    private var canPublish: Bool { !publishing && !model.busy && hasDraft && draft.validation(record: record) == nil }
    private var dryRunFeedback: some View {
        Label("Nothing was published. Your draft is still here.", systemImage: "info.circle")
            .cStateFont(.callout).foregroundStyle(CStatePalette.secondary).fixedSize(horizontal:false,vertical:true)
    }
    private var publishLabel: some View {
        HStack(spacing: 6) { if publishing { ProgressView().controlSize(.small) }; Text(publishTitle).cStateFont(.body, weight: .semibold) }
    }
    private func cancel() { if hasDraft { confirmingDiscard = true } else { dismiss() } }
    private var componentSelection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Affected components").cStateFont(.subheadline, weight: .semibold)
                Spacer()
                Button(draft.affected.isEmpty ? "Choose…" : "\(draft.affected.count) selected") { choosingComponents = true }.buttonStyle(CStateActionButtonStyle()).controlSize(.large)
                    .popover(isPresented: $choosingComponents, arrowEdge: .leading) {
                        MonitorBotComponentPicker(catalog: catalog, selected: $draft.affected, retry: { Task { await loadComponents() } }, done: { choosingComponents = false })
                    }
            }
            if !draft.affected.isEmpty { Text(draft.affected.sorted().joined(separator: " · ")).cStateFont(.body).textSelection(.enabled) }
        }
    }
    private func loadComponents() async {
        await catalog.load(await model.client)
    }
    private func publish() {
        guard !publishing, !model.busy, hasDraft, draft.validation(record: record) == nil else { return }
        let values = draft.values(record: record)
        publishing = true
        dryRunCompleted = false
        Task {
            defer { publishing = false }
            let outcome = await model.mutate(record.map { "records/" + $0.id } ?? "incidents", method: record == nil ? "POST" : "PATCH", values: values, revision: record?.revision, requestID: requestID, successMessage: record == nil ? draft.kind.replacingOccurrences(of: "-", with: " ").capitalized + " published" : draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Details updated" : "Update published")
            if outcome == .applied { dismiss() }
            else if outcome == .dryRun { dryRunCompleted = true; requestID = UUID().uuidString }
        }
    }
}

private struct MonitorBotComponentPicker: View {
    @ObservedObject var catalog: MonitorBotComponentCatalog
    @Binding var selected: Set<String>
    private var components: [MonitorBotComponent] { catalog.components }
    let retry: () -> Void
    let done: () -> Void
    @State private var search = ""
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var choices: [MonitorBotComponent] {
        let known = Set(components.map(\.name))
        return (components + selected.subtracting(known).map { MonitorBotComponent(name: $0, category: "Other components") })
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || ($0.category ?? "").localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Components").cStateFont(.headline)
                Spacer()
                Button("Done", action: done).buttonStyle(CStateActionButtonStyle()).controlSize(.large)
            }.padding(12)
            VStack(spacing: 0) {
                TextField("Find components", text: $search, prompt: Text("Find components").foregroundColor(CStatePalette.secondary)).textFieldStyle(.roundedBorder).controlSize(.large).padding(.horizontal, 12).padding(.bottom, 8)
                if catalog.loading { ProgressView().controlSize(.small).padding() }
                if let message = catalog.message {
                    HStack { Text(message).cStateFont(.caption).foregroundStyle(CStatePalette.secondary); Button("Retry", action: retry) }.padding(.horizontal, 12)
                }
                List {
                    ForEach(Array(Set(choices.map { $0.category ?? "Systems" })).sorted(), id: \.self) { category in
                        Section {
                            ForEach(choices.filter { ($0.category ?? "Systems") == category }) { component in
                                Toggle(isOn: Binding(get: { selected.contains(component.name) }, set: { on in if on { selected.insert(component.name) } else { selected.remove(component.name) } })) { Text(component.name).cStateFont(.body) }
                                    #if os(macOS)
                                    .toggleStyle(.checkbox)
                                    #endif
                                    .controlSize(.large).frame(minHeight: 32).disabled(!selected.contains(component.name) && selected.count >= 100)
                            }
                        } header: { Text(category).foregroundStyle(CStatePalette.secondary) }
                    }
                    if choices.isEmpty && !query.isEmpty && query.utf16.count <= 200 && !components.contains(where: { $0.name == query }) && !selected.contains(query) {
                        Button("Use name \"\(query)\"") { selected.insert(query); search = "" }.disabled(selected.count >= 100)
                    }
                    if choices.isEmpty && query.isEmpty && !catalog.loading { Text("No components available").foregroundStyle(CStatePalette.secondary) }
                    if choices.isEmpty && !query.isEmpty && !catalog.loading { Text("No matching components").foregroundStyle(CStatePalette.secondary) }
                }.listStyle(.inset)
            }
            .cStateFont(.body)
        }
        #if os(macOS)
        .frame(width: 360, height: 360)
        #else
        .presentationDetents([.medium, .large])
        #endif
        .tint(CStatePalette.action)
    }
}

enum MonitorBotMarkdownCommand: String, CaseIterable {
    case bold, italic, heading, bullet, numbered, quote, link, code, codeBlock
    var title: String { switch self { case .bold: "Bold"; case .italic: "Italic"; case .heading: "Heading"; case .bullet: "Bulleted list"; case .numbered: "Numbered list"; case .quote: "Quote"; case .link: "Link"; case .code: "Inline code"; case .codeBlock: "Code block" } }
    var symbol: String { switch self { case .bold: "bold"; case .italic: "italic"; case .heading: "textformat.size"; case .bullet: "list.bullet"; case .numbered: "list.number"; case .quote: "text.quote"; case .link: "link"; case .code: "chevron.left.forwardslash.chevron.right"; case .codeBlock: "curlybraces" } }
    func apply(to source: String, selection: NSRange) -> (text: String, selection: NSRange) {
        let ns = source as NSString
        let range = selection.location == NSNotFound ? NSRange(location: ns.length, length: 0) : NSRange(location: min(ns.length, selection.location), length: min(selection.length, max(0, ns.length - selection.location)))
        let selected = ns.substring(with: range)
        func replace(_ value: String, innerOffset: Int = 0, innerLength: Int? = nil, at replacementRange: NSRange? = nil) -> (String, NSRange) {
            let r = replacementRange ?? range
            return (ns.replacingCharacters(in: r, with: value), NSRange(location: r.location + innerOffset, length: innerLength ?? (value as NSString).length))
        }
        switch self {
        case .bold, .italic, .code:
            let mark = self == .bold ? "**" : self == .italic ? "*" : "`"
            if selected.count >= mark.count * 2 && selected.hasPrefix(mark) && selected.hasSuffix(mark) { return replace(String(selected.dropFirst(mark.count).dropLast(mark.count))) }
            let before = ns.substring(to: range.location), after = ns.substring(from: range.location + range.length)
            let italicIsOn = before.reversed().prefix { $0 == "*" }.count % 2 == 1 && after.prefix { $0 == "*" }.count % 2 == 1
            if before.hasSuffix(mark) && after.hasPrefix(mark) && (self != .italic || italicIsOn) {
                return replace(selected, at: NSRange(location: range.location - mark.count, length: range.length + mark.count * 2))
            }
            let value = selected.isEmpty ? (self == .code ? "code" : "text") : selected
            return replace(mark + value + mark, innerOffset: mark.count, innerLength: (value as NSString).length)
        case .link:
            let label = selected.isEmpty ? "link text" : selected
            return replace("[" + label + "](https://example.com)", innerOffset: (label as NSString).length + 3, innerLength: 19)
        case .codeBlock:
            let value = selected.isEmpty ? "code" : selected
            let prefix = range.location > 0 && !ns.substring(to: range.location).hasSuffix("\n") ? "\n\n```\n" : "```\n"
            return replace(prefix + value + "\n```\n", innerOffset: (prefix as NSString).length, innerLength: (value as NSString).length)
        case .heading, .bullet, .numbered, .quote:
            let lineRange = ns.lineRange(for: range)
            let text = ns.substring(with: lineRange)
            var lines = text.components(separatedBy: "\n")
            let hasTrailingNewline = lines.last == "" && lines.count > 1
            if hasTrailingNewline { lines.removeLast() }
            if lines.isEmpty { lines = [""] }
            let prefix = self == .heading ? "## " : self == .bullet ? "- " : "> "
            let removing = lines.allSatisfy { line in self == .numbered ? line.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil : line.hasPrefix(prefix) }
            let output = lines.enumerated().map { index, line in
                if removing {
                    if self == .numbered, let range = line.range(of: #"^\d+\.\s+"#, options: .regularExpression) { return String(line[range.upperBound...]) }
                    return String(line.dropFirst(prefix.count))
                }
                return (self == .numbered ? "\(index + 1). " : prefix) + line
            }.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
            return replace(output, at: lineRange)
        }
    }
}

private struct MonitorBotMarkdownEditor: View {
    @Binding var text: String
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var preview = false
    @AppStorage("interfaceTextSize") private var textSize = 0
    private var formatTarget: CGFloat {
        44
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Update").cStateFont(.subheadline, weight: .semibold)
                Spacer()
                CSSegmentedPicker("Editor mode", selection: $preview, options: [(value: false, title: "Write"), (value: true, title: "Preview")], showsTitle: false).frame(height: formatTarget)
            }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(MonitorBotMarkdownCommand.allCases, id: \.self) { command in
                                Button { let edit = command.apply(to: text, selection: selection); text = edit.text; selection = edit.selection } label: {
                                    Image(systemName: command.symbol).csSystemFont(14, .semibold).csWidth(18).csHeight(18)
                                }.buttonStyle(CStateActionButtonStyle(iconOnly:true)).help(command.title).accessibilityLabel(command.title).disabled(preview)
                            }
                        }.modifier(CStateActionGroup(spacing:8))
                    }.frame(height: formatTarget + 8)
                }.padding(.horizontal, 8).padding(.vertical, 4)
                Divider()
                ZStack(alignment: .topLeading) {
                    MonitorBotMarkdownTextView(text: $text, selection: $selection, textSize: (CSTypeface.size(.body) * CSTextSize.factor(textSize)).rounded())
                        .frame(height: 200).opacity(preview ? 0 : 1).disabled(preview).allowsHitTesting(!preview).accessibilityHidden(preview)
                    if text.isEmpty && !preview { Text("Write an update…").cStateFont(.body).foregroundStyle(CStatePalette.secondary).padding(10).allowsHitTesting(false).accessibilityHidden(true) }
                    if preview {
                        ScrollView {
                            if text.isEmpty { Text("Nothing to preview yet").cStateFont(.body).foregroundStyle(CStatePalette.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
                            else { MonitorBotMarkdown(source: text).cStateFont(.body).padding(12) }
                        }.frame(height: 200)
                    }
                }
            }.background(.background).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary, lineWidth: 1))
        }
    }
}

#if os(macOS)
private struct MonitorBotMarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let textSize: CGFloat
    @Environment(\.isEnabled) private var enabled
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isRichText = false; view.allowsUndo = true; view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.delegate = context.coordinator; view.setAccessibilityLabel("Public update")
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        context.coordinator.updating = true; defer { context.coordinator.updating = false }
        view.isEditable = enabled; view.font = CSTypeface.nsFont(size: textSize); view.textColor = .labelColor; view.backgroundColor = .textBackgroundColor
        if view.string != text {
            let old = view.string; let oldRange = view.selectedRange()
            view.undoManager?.registerUndo(withTarget: context.coordinator) { coordinator in coordinator.restore(old, selection: oldRange, in: view) }
            view.string = text
        }
        if view.selectedRange() != selection { view.setSelectedRange(selection) }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MonitorBotMarkdownTextView
        var updating = false
        init(_ parent: MonitorBotMarkdownTextView) { self.parent = parent }
        func textDidChange(_ notification: Notification) { guard !updating, let view = notification.object as? NSTextView else { return }; parent.text = view.string; parent.selection = view.selectedRange() }
        func textViewDidChangeSelection(_ notification: Notification) { guard !updating, let view = notification.object as? NSTextView else { return }; if parent.selection != view.selectedRange() { parent.selection = view.selectedRange() } }
        func restore(_ text: String, selection: NSRange, in view: NSTextView) {
            let current = view.string; let range = view.selectedRange()
            view.undoManager?.registerUndo(withTarget: self) { $0.restore(current, selection: range, in: view) }
            view.string = text; view.setSelectedRange(selection); parent.text = text; parent.selection = selection
        }
    }
}
#else
private struct MonitorBotMarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let textSize: CGFloat
    @Environment(\.isEnabled) private var enabled
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(); view.delegate = context.coordinator; view.adjustsFontForContentSizeCategory = true
        view.smartQuotesType = .no; view.smartDashesType = .no; view.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8); view.accessibilityLabel = "Public update"
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updating = true; defer { context.coordinator.updating = false }
        view.isEditable = enabled; view.font = CSTypeface.uiFont(.body, size: CSTypeface.size(.body)); view.textColor = .label; view.backgroundColor = .systemBackground
        if view.text != text {
            let old = view.text ?? ""; let range = view.selectedRange
            view.undoManager?.registerUndo(withTarget: context.coordinator) { $0.restore(old, selection: range, in: view) }; view.text = text
        }
        if view.selectedRange != selection { view.selectedRange = selection }
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MonitorBotMarkdownTextView
        var updating = false
        init(_ parent: MonitorBotMarkdownTextView) { self.parent = parent }
        func textViewDidChange(_ view: UITextView) { guard !updating else { return }; parent.text = view.text; parent.selection = view.selectedRange }
        func textViewDidChangeSelection(_ view: UITextView) { guard !updating else { return }; if parent.selection != view.selectedRange { parent.selection = view.selectedRange } }
        func restore(_ text: String, selection: NSRange, in view: UITextView) {
            let current = view.text ?? ""; let range = view.selectedRange
            view.undoManager?.registerUndo(withTarget: self) { $0.restore(current, selection: range, in: view) }; view.text = text; view.selectedRange = selection; parent.text = text; parent.selection = selection
        }
    }
}
#endif

struct MonitorBotMarkdown: View {
    let source: String
    private struct Block: Identifiable {
        enum Kind { case text, heading(Int), list(String), quote, code, rule }
        let id: Int; let kind: Kind; let text: String
    }
    private var blocks: [Block] {
        var result: [Block] = [], code: [String]? = nil
        func add(_ kind: Block.Kind, _ text: String) { result.append(Block(id: result.count, kind: kind, text: text)) }
        for line in source.components(separatedBy: "\n") {
            if line.hasPrefix("```") { if let content = code { add(.code, content.joined(separator: "\n")); code = nil } else { code = [] }; continue }
            if code != nil { code?.append(line); continue }
            let hashes = line.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), line.dropFirst(hashes).hasPrefix(" ") { add(.heading(hashes), String(line.dropFirst(hashes + 1))) }
            else if line == "---" || line == "***" { add(.rule, "") }
            else if line.hasPrefix("> ") { add(.quote, String(line.dropFirst(2))) }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { add(.list("•"), String(line.dropFirst(2))) }
            else if let range = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) { add(.list(String(line[range]).trimmingCharacters(in: .whitespaces)), String(line[range.upperBound...])) }
            else { add(.text, line) }
        }
        if let code { add(.code, code.joined(separator: "\n")) }
        return result
    }
    private func inline(_ value: String) -> AttributedString {
        (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block.kind {
                case .heading(let level): Text(inline(block.text)).cStateFont(level == 1 ? .title2 : level == 2 ? .title3 : .headline, weight: .semibold).accessibilityAddTraits(.isHeader)
                case .list(let marker): HStack(alignment: .firstTextBaseline, spacing: 8) { Text(marker).foregroundStyle(CStatePalette.secondary); Text(inline(block.text)).frame(maxWidth: .infinity, alignment: .leading) }
                case .quote: HStack(alignment: .top, spacing: 8) { Image(systemName: "quote.opening").foregroundStyle(CStatePalette.secondary).accessibilityHidden(true); Text(inline(block.text)).foregroundStyle(CStatePalette.secondary) }
                case .code: Text(verbatim: block.text).cStateFont(.body).monospaced().frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                case .rule: Divider().padding(.vertical, 4)
                case .text: if block.text.isEmpty { Color.clear.frame(height: 4) } else { Text(inline(block.text)) }
                }
            }
        }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}
