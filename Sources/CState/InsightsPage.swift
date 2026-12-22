import AppKit
import Charts
import SwiftUI

@MainActor
final class InsightsViewModel: ObservableObject {
    @Published var range: InsightsRange = .live
    @Published var tab: InsightsTab = .energy
    @Published private(set) var snapshot: InsightsSnapshot
    @Published var showingDeleteConfirmation = false

    let recorder: InsightsRecorder

    init(recorder: InsightsRecorder) {
        self.recorder = recorder
        self.snapshot = recorder.snapshot(for: .live)
        recorder.onChange = { [weak self] snapshot in
            guard let self else { return }
            self.snapshot = snapshot
        }
    }

    var totalKilowattHours: Double {
        snapshot.buckets.compactMap(\.kilowattHours).reduce(0, +)
    }

    var latestReading: EnergyReading? {
        recorder.latestReading
    }

    func refresh() {
        snapshot = recorder.snapshot(for: range)
    }

    func setHistoryEnabled(_ enabled: Bool) {
        recorder.setHistoryEnabled(enabled)
        refresh()
    }

    func deleteHistory() {
        try? recorder.deleteHistory()
        refresh()
    }
}

enum InsightsTab: String, CaseIterable, Identifiable {
    case energy
    case agents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .energy:
            return "Energy"
        case .agents:
            return "Agent activity"
        }
    }
}

/// Insights is a page of This Mac: the energy this Mac used and the time its agents worked.
struct InsightsPage: View {
    @ObservedObject var viewModel: InsightsViewModel
    let back: () -> Void

    var body: some View {
        CSMacPage {
            CSMacBack("This Mac", action: back)
            HStack(spacing: 10) {
                Text("Insights").csFont(.title3, .bold)
                Spacer(minLength: 0)
                CSMacMenuButton(title: viewModel.range.title, icon: "calendar-blank") {
                    InsightsRange.allCases.map { range in
                        let item = CSMenuItem(range.title) { viewModel.range = range; viewModel.refresh() }
                        item.state = range == viewModel.range ? .on : .off
                        return item
                    }
                }.help("Choose the time range")
            }.padding(.bottom, 12)
            CSMacSegmented(options: InsightsTab.allCases.map { ($0, $0.title) }, selection: $viewModel.tab).padding(.bottom, 18)
            switch viewModel.tab {
            case .energy: EnergyInsightsView(viewModel: viewModel)
            case .agents: AgentInsightsView(viewModel: viewModel)
            }
        }
        .onAppear { viewModel.refresh() }
        .alert("Delete local history?", isPresented: $viewModel.showingDeleteConfirmation) {
            Button("Delete", role: .destructive) { viewModel.deleteHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("cState removes the saved energy and agent history from this Mac.")
        }
    }
}

/// The way back from a page inside a pane.
struct CSMacBack: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) { CSIcon("caret-left", .bold, size: 12); Text(title).csFont(.body, .medium) }
        }
        .buttonStyle(.plain).foregroundStyle(CSColor.secondary).padding(.bottom, 10)
        .keyboardShortcut(.cancelAction)
    }
}

/// One number with its name.
private struct InsightsFact: View {
    let title: String
    let value: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).csFont(.callout).foregroundStyle(CSColor.secondary)
            Text(value).csFont(.title3, .bold).monospacedDigit()
            if let detail { Text(detail).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct EnergyInsightsView: View {
    @ObservedObject var viewModel: InsightsViewModel
    @State private var focusedDate: Date?

    private var buckets: [EnergyBucket] { viewModel.snapshot.buckets }
    private var plottedPoints: [PowerPoint] {
        if viewModel.range == .live {
            return viewModel.snapshot.energy.compactMap { reading in
                guard let watts = reading.watts, watts.isFinite, watts >= 0 else { return nil }
                return PowerPoint(date: reading.recordedAt, watts: watts)
            }
        }
        return buckets.compactMap { bucket in
            guard let watts = bucket.averageWatts else { return nil }
            return PowerPoint(date: bucket.bucketStart, watts: watts)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                InsightsFact(title: "Estimated energy", value: energyText, detail: viewModel.range == .live ? "Last 24 hours" : viewModel.range.title)
                InsightsFact(title: "Power now", value: latestText, detail: sourceText)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Power over time")
                        .cStateFont(.headline)
                    Spacer()
                    Text("Watts")
                        .cStateFont(.caption,weight:.medium)
                        .foregroundStyle(CStatePalette.secondary)
                }

                if plottedPoints.isEmpty {
                    EmptyInsightsState(
                        symbol: "chart.xyaxis.line",
                        title: "Energy history is building",
                        message: "Keep cState open for a few minutes. The chart then shows the first readings."
                    )
                    .frame(height: 230)
                } else {
                    Chart {
                        ForEach(plottedPoints) { point in
                            AreaMark(
                                x: .value("Time", point.date),
                                y: .value("Power", point.watts)
                            )
                            .foregroundStyle(
                                .linearGradient(
                                    colors: [CSColor.action.opacity(0.30), CSColor.action.opacity(0.03)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            LineMark(
                                x: .value("Time", point.date),
                                y: .value("Power", point.watts)
                            )
                            .foregroundStyle(CSColor.action)
                            .interpolationMethod(.catmullRom)
                        }

                        if let focusedPoint {
                            RuleMark(x: .value("Selected time", focusedPoint.date))
                                .foregroundStyle(.secondary.opacity(0.7))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            PointMark(
                                x: .value("Selected time", focusedPoint.date),
                                y: .value("Selected power", focusedPoint.watts)
                            )
                            .foregroundStyle(CSColor.action)
                            .symbolSize(70)
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5))
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                                .foregroundStyle(.secondary.opacity(0.22))
                            AxisValueLabel()
                        }
                    }
                    .chartYScale(domain: 0...max(20, (plottedPoints.map(\.watts).max() ?? 20) * 1.15))
                    .chartPlotStyle { plotArea in
                        plotArea
                            .background(CSColor.action.opacity(0.035))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        focusedDate = pointDate(at: location, proxy: proxy, geometry: geometry)
                                    case .ended:
                                        focusedDate = nil
                                    }
                                }
                                .onTapGesture { location in
                                    focusedDate = pointDate(at: location, proxy: proxy, geometry: geometry)
                                }
                        }
                    }
                    .frame(height: 250)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Estimated power over time")

                    if let focusedPoint {
                        HStack(spacing: 8) {
                            Image(systemName: "cursorarrow.rays")
                                .foregroundStyle(CSColor.action)
                            Text(focusedPoint.date.formatted(date: .abbreviated, time: .shortened))
                            Text("•")
                                .foregroundStyle(.tertiary)
                            Text("\(Int(focusedPoint.watts.rounded())) W")
                                .fontWeight(.semibold)
                        }
                        .cStateFont(.caption)
                        .foregroundStyle(CStatePalette.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.quaternary.opacity(0.55), in: Capsule())
                    } else {
                        Text("Point at the chart for one reading")
                            .cStateFont(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(16)
            .background(CSMac.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if let historyError = viewModel.snapshot.historyError {
                Label(historyError, systemImage: "exclamationmark.triangle")
                    .cStateFont(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

            footer
        }
    }

    private var energyText: String {
        let total = viewModel.totalKilowattHours
        guard total > 0 else { return "—" }
        return String(format: "%.3f kWh", total)
    }

    private var latestText: String {
        guard let latest = viewModel.latestReading else { return "—" }
        return latest.displayWatts
    }

    private var sourceText: String {
        guard let latest = viewModel.latestReading else { return "Waiting" }
        return latest.confidence == .unavailable
            ? "\(latest.source.title)"
            : "\(latest.source.title) · \(latest.confidence.title.lowercased())"
    }

    private var updatedText: String {
        "Updated \(viewModel.snapshot.updatedAt.formatted(date: .omitted, time: .shortened))"
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 8) {
                Toggle(
                    "Save energy and agent history",
                    isOn: Binding(
                        get: { viewModel.snapshot.historyEnabled },
                        set: { viewModel.setHistoryEnabled($0) }
                    )
                )
                .toggleStyle(.checkbox)
                Text(storageText)
                    .foregroundStyle(CStatePalette.secondary)
                    .cStateFont(.caption)
            }
            Spacer()
            Button("Delete History…") {
                viewModel.showingDeleteConfirmation = true
            }
            .buttonStyle(CStateActionButtonStyle())
        }
        .cStateFont(.caption)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private var storageText: String {
        let bytes = viewModel.snapshot.storageBytes
        guard bytes > 0 else { return "Local history is empty" }
        return "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) on this Mac"
    }

    private var focusedPoint: PowerPoint? {
        guard let focusedDate else { return nil }
        return plottedPoints.min {
            abs($0.date.timeIntervalSince(focusedDate)) < abs($1.date.timeIntervalSince(focusedDate))
        }
    }

    private func pointDate(
        at location: CGPoint,
        proxy: ChartProxy,
        geometry: GeometryProxy
    ) -> Date? {
        let plotFrame = geometry[proxy.plotAreaFrame]
        let x = location.x - plotFrame.origin.x
        guard let date: Date = proxy.value(atX: x, as: Date.self) else { return nil }
        return plottedPoints.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }?.date
    }
}

private struct AgentInsightsView: View {
    @ObservedObject var viewModel: InsightsViewModel
    @State private var focusedIntervalID: UUID?
    @State private var selectedAgentID = "all"

    private var intervals: [AgentActivityInterval] {
        let all = AgentActivityWindow.overnight(viewModel.snapshot.activities)
        guard selectedAgentID != "all" else { return all }
        return all.filter { $0.agentID == selectedAgentID }
    }

    private var availableAgents: [(id: String, name: String)] {
        Dictionary(grouping: AgentActivityWindow.overnight(viewModel.snapshot.activities), by: \.agentID)
            .compactMap { id, intervals in intervals.first.map { (id, $0.agentName) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var agentNames: [String] {
        Array(Set(intervals.map(\.agentName))).sorted()
    }

    private var focusedInterval: AgentActivityInterval? {
        guard let focusedIntervalID else { return nil }
        return intervals.first { $0.id == focusedIntervalID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                InsightsFact(title: "Active time", value: activeTimeText, detail: "18:00–12:00, local time")
                InsightsFact(title: "Most sessions at once", value: peakSessionsText, detail: summaryText)
            }
            if availableAgents.count > 1 {
                CSMacMenuButton(title: availableAgents.first { $0.id == selectedAgentID }?.name ?? "All agents", icon: "funnel") {
                    ([("all", "All agents")] + availableAgents).map { agent in
                        let item = CSMenuItem(agent.1) { selectedAgentID = agent.0 }
                        item.state = agent.0 == selectedAgentID ? .on : .off
                        return item
                    }
                }
            }

            HStack(spacing: 14) {
                legend(color: CSColor.action, title: "Finished")
                legend(color: .orange, title: "Running")
                Spacer()
                Text("Point at a bar for its details")
                    .cStateFont(.caption)
                    .foregroundStyle(CStatePalette.secondary)
            }

            if intervals.isEmpty {
                EmptyInsightsState(
                    symbol: "terminal",
                    title: "No agent activity yet",
                    message: "Supported agents appear here when cState sees them working."
                )
                .frame(height: 220)
            } else {
                Chart(intervals) { interval in
                    RectangleMark(
                        xStart: .value("Start", interval.startedAt),
                        xEnd: .value("End", interval.effectiveEnd),
                        y: .value("Agent", interval.agentName)
                    )
                    .foregroundStyle(interval.state == .running ? Color.orange : CSColor.action)
                    .opacity(focusedIntervalID == nil || focusedIntervalID == interval.id ? 1 : 0.38)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .foregroundStyle(.secondary.opacity(0.22))
                        AxisTick()
                        AxisValueLabel()
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: agentNames) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .foregroundStyle(.secondary.opacity(0.16))
                        AxisValueLabel()
                    }
                }
                .chartYScale(domain: agentNames)
                .chartPlotStyle { plotArea in
                    plotArea
                        .background(Color.orange.opacity(0.025))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    focusedIntervalID = intervalID(at: location, proxy: proxy, geometry: geometry)
                                case .ended:
                                    focusedIntervalID = nil
                                }
                            }
                            .onTapGesture { location in
                                focusedIntervalID = intervalID(at: location, proxy: proxy, geometry: geometry)
                            }
                    }
                }
                .frame(height: max(210, min(310, CGFloat(agentNames.count) * 58 + 120)))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Agent activity intervals")
            }

            if let focusedInterval {
                HStack(spacing: 10) {
                    Image(systemName: focusedInterval.state == .running ? "circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(focusedInterval.state == .running ? Color.orange : CSColor.action)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(focusedInterval.agentName)
                            .cStateFont(.subheadline,weight:.semibold)
                        Text(intervalDetail(focusedInterval))
                            .cStateFont(.caption)
                            .foregroundStyle(CStatePalette.secondary)
                    }
                    Spacer()
                    Button("Clear") {
                        focusedIntervalID = nil
                    }
                    .buttonStyle(CStateActionButtonStyle())
                }
                .padding(12)
                .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                Text("A gap means cState saw no agent. The agent can still have worked.")
            }
            .cStateFont(.caption)
            .foregroundStyle(CStatePalette.secondary)
        }
    }

    private var summaryText: String {
        let sessions = intervals.count
        let agents = Set(intervals.map(\.agentID)).count
        return "\(agents) agent\(agents == 1 ? "" : "s") · \(sessions) work period\(sessions == 1 ? "" : "s")"
    }

    private var activeTimeText: String {
        let seconds = intervals.reduce(0) { $0 + $1.duration }
        let hours = Int(seconds) / 3_600
        let minutes = (Int(seconds) % 3_600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    private var peakSessionsText: String {
        let peak = intervals.map(\.peakSessionCount).max() ?? 0
        return "\(peak)"
    }

    private func legend(color: Color, title: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
        }
        .cStateFont(.caption)
        .foregroundStyle(CStatePalette.secondary)
    }

    private func intervalID(
        at location: CGPoint,
        proxy: ChartProxy,
        geometry: GeometryProxy
    ) -> UUID? {
        let plotFrame = geometry[proxy.plotAreaFrame]
        let x = location.x - plotFrame.origin.x
        guard let date: Date = proxy.value(atX: x, as: Date.self) else { return nil }
        let candidates = intervals.filter {
            $0.startedAt <= date && date <= $0.effectiveEnd
        }
        return candidates.sorted { $0.duration < $1.duration }.first?.id
    }

    private func intervalDetail(_ interval: AgentActivityInterval) -> String {
        let range = "\(interval.startedAt.formatted(date: .abbreviated, time: .shortened)) – \(interval.effectiveEnd.formatted(date: .omitted, time: .shortened))"
        let minutes = max(1, Int(interval.duration / 60))
        let sessions = "peak \(interval.peakSessionCount) session\(interval.peakSessionCount == 1 ? "" : "s")"
        return "\(range) · \(minutes) min · \(sessions)"
    }
}

private struct PowerPoint: Identifiable {
    let date: Date
    let watts: Double

    var id: Date { date }
}

private struct EmptyInsightsState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .csSystemFont(30)
                .foregroundStyle(CStatePalette.secondary)
            Text(title)
                .cStateFont(.headline)
            Text(message)
                .cStateFont(.callout)
                .foregroundStyle(CStatePalette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 390)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 40)
    }
}
