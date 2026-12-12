import SwiftUI

struct MonitorBotIncidentFilter: Equatable {
    var query = ""
    var state = "all"
    var severity = "all"
    var kind = "all"
    var component = "all"
    var pinnedOnly = false
    var oldestFirst = false
    var optionCount: Int { [severity != "all", kind != "all", component != "all", pinnedOnly, oldestFirst].filter { $0 }.count }
    var isFiltered: Bool { !query.isEmpty || state != "all" || optionCount > 0 }
    func apply(_ records: [MonitorBotRecord]) -> [MonitorBotRecord] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.filter { record in
            (state == "all" || record.state == state) && (severity == "all" || record.severity == severity) &&
            (kind == "all" || record.kind == kind) && (component == "all" || record.affected.contains(component)) &&
            (!pinnedOnly || record.pin == true) &&
            (search.isEmpty || ([record.title, record.summary ?? ""] + record.affected).contains { $0.localizedCaseInsensitiveContains(search) })
        }.sorted { a, b in
            let first = a.date.flatMap(MonitorBotIncidentDraft.parseDate) ?? .distantPast
            let second = b.date.flatMap(MonitorBotIncidentDraft.parseDate) ?? .distantPast
            if first == second { return a.id < b.id }
            return oldestFirst ? first < second : first > second
        }
    }
}

struct MonitorBotIncidents: View {
    @ObservedObject var model: MonitorBotModel
    let records: [MonitorBotRecord]
    @State private var filter = MonitorBotIncidentFilter()
    private var components: [String] { Array(Set(records.flatMap(\.affected))).sorted() }
    private var kinds: [String] { Array(Set(records.map(\.kind))).sorted() }
    private var controlHeight: CGFloat {
        #if os(macOS)
        32
        #else
        44
        #endif
    }
    var body: some View {
        let matches = filter.apply(records)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                TextField("Search incidents", text: $filter.query, prompt: Text("Search incidents").foregroundColor(CStatePalette.secondary)).textFieldStyle(.roundedBorder).cStateFont(.body).autocorrectionDisabled().controlSize(.large).frame(minHeight: controlHeight)
                filterMenu
            }
            HStack {
                Picker("Incident state", selection: $filter.state) {
                    Text("All").tag("all"); Text("Active").tag("active"); Text("Resolved").tag("completed"); Text("Archived").tag("archived")
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(maxWidth: 400, minHeight: controlHeight, alignment: .leading)
                Spacer(minLength: 0)
            }
            HStack {
                Text("\(matches.count) \(matches.count == 1 ? "incident" : "incidents")").cStateFont(.caption).foregroundStyle(CStatePalette.secondary)
                Spacer()
                if filter.isFiltered { Button { filter = MonitorBotIncidentFilter() } label: { Text("Clear filters").cStateFont(.callout).frame(minHeight: controlHeight) }.buttonStyle(CStateActionButtonStyle()).foregroundStyle(CStatePalette.action) }
            }
            if matches.isEmpty {
                Text(records.isEmpty ? "No incidents yet" : "No incidents match these filters").cStateFont(.body).foregroundStyle(CStatePalette.secondary).padding(.vertical, 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(matches) { record in
                        NavigationLink { MonitorBotIncidentDetail(model: model, record: record) } label: { incidentRow(record) }.buttonStyle(MonitorBotRowStyle())
                        Divider().padding(.leading, 32)
                    }
                }
            }
        }
    }
    private var filterMenu: some View {
        Menu {
            Picker("Severity", selection: $filter.severity) { Text("All severities").tag("all"); Text("Notice").tag("notice"); Text("Disrupted").tag("disrupted"); Text("Major outage").tag("down") }
            Picker("Type", selection: $filter.kind) { Text("All types").tag("all"); ForEach(kinds, id: \.self) { Text($0.capitalized).tag($0) } }
            Picker("Component", selection: $filter.component) { Text("All components").tag("all"); ForEach(components, id: \.self) { Text($0).tag($0) } }
            Toggle("Pinned only", isOn: $filter.pinnedOnly)
            Picker("Sort", selection: $filter.oldestFirst) { Text("Newest first").tag(false); Text("Oldest first").tag(true) }
            if filter.isFiltered { Divider(); Button("Clear filters") { filter = MonitorBotIncidentFilter() } }
        } label: {
            Label(filter.optionCount == 0 ? "Filters" : "Filters (\(filter.optionCount))", systemImage: "line.3.horizontal.decrease.circle").cStateFont(.body, weight: .medium).frame(minHeight: controlHeight)
        }
        .menuStyle(.button).buttonStyle(CStateActionButtonStyle()).controlSize(.large).fixedSize().accessibilityLabel("Incident filters")
    }
    private func incidentRow(_ record: MonitorBotRecord) -> some View {
        let active = record.state == "active"
        let impact = active && record.affectsStatus
        let badge = impact ? monitorBotStatusLabel(record.severity ?? "notice") : record.state == "completed" ? "Resolved" : record.state.capitalized
        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: record.kind == "maintenance" ? "calendar" : record.kind == "announcement" ? "megaphone" : "exclamationmark.circle")
                .foregroundStyle(impact ? monitorBotStatusColor(record.severity ?? "notice") : CStatePalette.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(record.title).cStateFont(.body, weight: .semibold).multilineTextAlignment(.leading)
                    if record.pin == true { Image(systemName: "pin.fill").cStateFont(.caption2).foregroundStyle(CStatePalette.secondary).accessibilityLabel("Pinned") }
                }
                if let date = record.date.flatMap(MonitorBotIncidentDraft.parseDate) { Text(date.formatted(date: .abbreviated, time: .shortened)).cStateFont(.caption).foregroundStyle(CStatePalette.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            MonitorBotStatusBadge(text: badge, state: impact ? record.severity ?? "notice" : record.state)
            Image(systemName: "chevron.right").cStateFont(.caption2).foregroundStyle(CStatePalette.secondary)
        }.frame(minHeight: 44)
    }
}
