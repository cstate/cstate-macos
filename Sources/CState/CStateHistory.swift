import AppKit
import SwiftUI

// What cState keeps over time. The energy shows on the Power page, and the work of the agents shows in AI.

@MainActor
final class InsightsViewModel: ObservableObject {
    /// Both pages show the same time, so a choice on one holds on the other.
    static let ranges: [(id: InsightsRange, title: String)] = [(.day, "24 h"), (.week, "7 d"), (.month, "30 d")]
    @Published var range = InsightsRange.day { didSet { if range != oldValue { refresh() } } }
    @Published private(set) var snapshot: InsightsSnapshot

    private let recorder: InsightsRecorder
    private var viewers = 0
    private var readAt = Date.distantPast

    init(recorder: InsightsRecorder) {
        self.recorder = recorder
        snapshot = recorder.snapshot(for: .day)
    }

    /// Only a page that shows the history reads it again.
    func appeared() {
        viewers += 1
        refresh()
        recorder.onChange = { [weak self] in
            guard let self, self.recorder.historyEnabled != self.snapshot.historyEnabled || self.isSeen && Date().timeIntervalSince(self.readAt) >= 30 else { return }
            self.refresh()
        }
    }
    func left() {
        viewers -= 1
        if viewers <= 0 { recorder.onChange = nil }
    }
    /// The window of the page is on the screen. A page that comes back reads what it missed.
    var isSeen = false { didSet { if isSeen, !oldValue, Date().timeIntervalSince(readAt) >= 30 { refresh() } } }
    func refresh() { snapshot = recorder.snapshot(for: range); readAt = Date() }
    func setHistoryEnabled(_ enabled: Bool) { recorder.setHistoryEnabled(enabled); refresh() }
    func deleteHistory() { try? recorder.deleteHistory(); refresh() }
}

// MARK: Shared parts

/// The number of a history card, with the choice of time at its right. It shows the part under the pointer while there is one.
private struct HistoryHead: View {
    let value: String
    let note: String
    @ObservedObject var model: InsightsViewModel
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).monospacedDigit().csFont(.title2, .bold)
                Text(note).monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            CSMacSegmented(options: InsightsViewModel.ranges, selection: $model.range, label: "Time").fixedSize()
        }
    }
}

/// The start, the middle and the end of the time that a card shows.
private struct HistoryAxis: View {
    let from: Date, to: Date
    var body: some View {
        HStack { Text(text(from)); Spacer(); Text(text(from.addingTimeInterval(to.timeIntervalSince(from) / 2))); Spacer(); Text("Now") }
            .monospacedDigit().csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).accessibilityHidden(true)
    }
    private func text(_ date: Date) -> String {
        to.timeIntervalSince(from) > 100_000 ? date.formatted(.dateTime.day().month(.abbreviated)) : date.formatted(date: .omitted, time: .shortened)
    }
}

/// Where the history is, and the way to stop or delete it.
private struct HistoryKeeping: View {
    @ObservedObject var model: InsightsViewModel
    @State private var asks = false
    private var size: String { model.snapshot.storageBytes > 0 ? ", \(StorageFormat.size(model.snapshot.storageBytes))" : "" }
    var body: some View {
        HStack(spacing: 12) {
            Text(model.snapshot.historyError ?? (model.snapshot.historyEnabled ? "Kept on this Mac only\(size)" : "Saving is off")).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            CSMacMenuButton(title: "History", icon: "clock") {
                let save = CSMenuItem("Save Energy and Agent History") { model.setHistoryEnabled(!model.snapshot.historyEnabled) }
                save.state = model.snapshot.historyEnabled ? .on : .off
                return [save, .separator(), CSMenuItem("Delete History…") { asks = true }]
            }
        }
        .alert("Delete the history on this Mac?", isPresented: $asks) {
            Button("Delete", role: .destructive) { model.deleteHistory() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("cState deletes the saved energy and agent history of this Mac. This cannot be undone.") }
    }
}

private struct HistoryCard<Content: View>: View {
    @ObservedObject var model: InsightsViewModel
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
            HistoryKeeping(model: model)
        }
        .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .csMacSeen { model.isSeen = $0 }
        .onAppear { model.appeared() }.onDisappear { model.left() }
    }
}

/// The room of a chart that has nothing to show yet.
private struct HistoryNothing: View {
    @ObservedObject var model: InsightsViewModel
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Text(model.snapshot.historyEnabled ? text : "cState saves no history now.").csFont(.body).foregroundStyle(CSColor.secondary).multilineTextAlignment(.center)
            if !model.snapshot.historyEnabled { Button("Save history") { model.setHistoryEnabled(true) }.csButton(onCard: true) }
        }.frame(maxWidth: .infinity, minHeight: 116)
    }
}

// MARK: Energy

/// The energy of each hour or day as bars. Point at a bar to read it.
struct EnergyHistory: View {
    @ObservedObject var model: InsightsViewModel
    @State private var seen: Int?
    @State private var kept = Kept()
    /// The bars of one reading. A month has 8,640 parts, and the pointer over the chart draws it again and again.
    private final class Kept { var at: Date?, range: InsightsRange?, bars: [Bar] = [] }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Bar { let start: Date, end: Date; var kilowattHours = 0.0 }
    private var bars: [Bar] {
        if kept.at != model.snapshot.updatedAt || kept.range != model.range { kept.bars = made; kept.at = model.snapshot.updatedAt; kept.range = model.range }
        return kept.bars
    }
    private var made: [Bar] {
        let calendar = Calendar.current, isDay = model.range == .day, unit: Calendar.Component = isDay ? .hour : .day
        let count = isDay ? 24 : Int(model.range.duration / 86_400)
        guard let last = calendar.dateInterval(of: unit, for: model.snapshot.updatedAt)?.start else { return [] }
        var bars: [Bar] = (0..<count).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: unit, value: -back, to: last), let end = calendar.date(byAdding: unit, value: 1, to: start) else { return nil }
            return Bar(start: start, end: end)
        }
        // Both lists run forward in time.
        var place = 0
        for bucket in model.snapshot.buckets.sorted(by: { $0.bucketStart < $1.bucketStart }) {
            guard let energy = bucket.kilowattHours, energy.isFinite, energy > 0 else { continue }
            while place < bars.count, bars[place].end <= bucket.bucketStart { place += 1 }
            guard place < bars.count else { break }
            if bars[place].start <= bucket.bucketStart { bars[place].kilowattHours += energy }
        }
        return bars
    }

    var body: some View {
        let bars = bars, total = bars.reduce(0) { $0 + $1.kilowattHours }
        let one = seen.flatMap { bars.indices.contains($0) ? bars[$0] : nil }
        HistoryCard(model: model) {
            HistoryHead(value: total > 0 ? Self.text(one?.kilowattHours ?? total) : "No energy yet", note: one.map(time) ?? "Estimate for the last " + model.range.title, model: model)
            if total > 0, let first = bars.first {
                VStack(spacing: 6) {
                    chart(bars).frame(height: 96).modifier(CSMacReveal(id: model.range, rises: false))
                    CSMacLine()
                    HistoryAxis(from: first.start, to: model.snapshot.updatedAt)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Energy over time").accessibilityValue("\(Self.text(total)) in the last \(model.range.title)")
            } else { HistoryNothing(model: model, text: "The first bar comes after about 5 minutes.") }
        }
        .onChange(of: model.range) { _ in seen = nil }
    }

    private func chart(_ bars: [Bar]) -> some View {
        let top = max(bars.map(\.kilowattHours).max() ?? 0, 0.000_001)
        return GeometryReader { g in
            let step = g.size.width / CGFloat(max(bars.count, 1))
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(bars.indices, id: \.self) { i in
                    let part = bars[i].kilowattHours / top
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(part == 0 ? CSMac.fillPress : seen == i ? CSColor.action : Color.primary)
                        .frame(width: max(step - 3, 2), height: part == 0 ? 2 : max(g.size.height * part, 4))
                        .animation(reduceMotion ? nil : CSMac.ease(0.3), value: part)
                        .frame(width: step, height: g.size.height, alignment: .bottom)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): seen = min(max(Int(point.x / step), 0), bars.count - 1)
                case .ended: seen = nil
                }
            }
        }
    }

    private func time(_ bar: Bar) -> String {
        model.range == .day ? "\(bar.start.formatted(date: .omitted, time: .shortened)) to \(bar.end.formatted(date: .omitted, time: .shortened))" : bar.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    static func text(_ kilowattHours: Double) -> String {
        kilowattHours < 0.9995 ? "\((kilowattHours * 1_000).formatted(.number.precision(.fractionLength(kilowattHours < 0.01 ? 1 : 0)))) Wh" : "\(kilowattHours.formatted(.number.precision(.fractionLength(2)))) kWh"
    }
}

// MARK: Agents

/// When each agent worked, on one line for each. Point at a block to read it.
struct AgentHistory: View {
    @ObservedObject var model: InsightsViewModel
    @State private var seen: UUID?

    private struct Lane: Identifiable { let id: String, name: String; var spans: [AgentActivityInterval]; var seconds = 0.0 }
    private var end: Date { model.snapshot.updatedAt }
    private var start: Date { end.addingTimeInterval(-model.range.duration) }

    @State private var kept = Kept()
    private final class Kept { var at: Date?, range: InsightsRange?, lanes: [Lane] = [] }
    private var lanes: [Lane] {
        if kept.at != model.snapshot.updatedAt || kept.range != model.range { kept.lanes = made; kept.at = model.snapshot.updatedAt; kept.range = model.range }
        return kept.lanes
    }
    private var made: [Lane] {
        let spans = model.snapshot.activities.filter { $0.effectiveEnd > start && $0.startedAt < end }
        return Dictionary(grouping: spans, by: \.agentID).map { id, spans in
            Lane(id: id, name: spans[0].agentName, spans: spans, seconds: Self.covered(spans, start, end))
        }.sorted { ($1.seconds, $0.name) < ($0.seconds, $1.name) }
    }
    /// The time with at least one of the spans, so two at once count once.
    private static func covered(_ spans: [AgentActivityInterval], _ start: Date, _ end: Date) -> TimeInterval {
        var sum = 0.0, last = start
        for span in spans.sorted(by: { $0.startedAt < $1.startedAt }) {
            let from = max(span.startedAt, last), to = min(span.effectiveEnd, end)
            if to > from { sum += to.timeIntervalSince(from); last = to }
        }
        return sum
    }

    var body: some View {
        let lanes = lanes, all = lanes.flatMap(\.spans)
        let one = seen.flatMap { id in all.first { $0.id == id } }
        HistoryCard(model: model) {
            HistoryHead(value: lanes.isEmpty ? "No agent yet" : Self.time(one?.duration ?? Self.covered(all, start, end)), note: one.map(note) ?? (lanes.isEmpty ? "In the last " + model.range.title : "With an agent open in the last " + model.range.title), model: model)
            if lanes.isEmpty { HistoryNothing(model: model, text: "Start an agent. Its time shows here.") } else {
                VStack(spacing: 6) {
                    VStack(spacing: 0) {
                        ForEach(lanes) { lane in
                            HStack(spacing: 12) {
                                CSAgentMark(id: lane.id).foregroundStyle(CSMac.icon).csWidth(20)
                                Text(lane.name).csFont(.body, .medium).lineLimit(1).csWidth(120, alignment: .leading)
                                AgentLane(spans: lane.spans, start: start, end: end, seen: $seen).frame(height: 18)
                                Text(Self.time(lane.seconds)).monospacedDigit().csFont(.body, .semibold).lineLimit(1).csWidth(72, alignment: .trailing)
                            }
                            .csHeight(34).accessibilityElement(children: .ignore).accessibilityLabel(lane.name)
                            .accessibilityValue("\(Self.time(lane.seconds)) in the last \(model.range.title)" + (lane.spans.contains { $0.state == .running } ? ", open now" : ""))
                        }
                    }.modifier(CSMacReveal(id: model.range, rises: false))
                    HStack(spacing: 12) {
                        Color.clear.csWidth(20); Color.clear.csWidth(120)
                        HistoryAxis(from: start, to: end)
                        Color.clear.csWidth(72)
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .help("A gap means that cState saw no agent. Orange is an agent that is open now.")
        .onChange(of: model.range) { _ in seen = nil }
    }

    private func note(_ span: AgentActivityInterval) -> String {
        let day: Date.FormatStyle.DateStyle = model.range == .day ? .omitted : .abbreviated
        let until = span.state == .running ? "now" : span.effectiveEnd.formatted(date: .omitted, time: .shortened)
        return "\(span.agentName), \(span.startedAt.formatted(date: day, time: .shortened)) to \(until)" + (span.peakSessionCount > 1 ? ", up to \(span.peakSessionCount) sessions" : "")
    }
    static func time(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 1 ? "< 1m" : minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// One line of time with a block for each time that an agent worked.
private struct AgentLane: View {
    let spans: [AgentActivityInterval]
    let start: Date, end: Date
    @Binding var seen: UUID?

    var body: some View {
        GeometryReader { g in
            Canvas { context, size in
                context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(CSMac.fill))
                for span in spans {
                    let box = box(span, size.width)
                    let color = span.id == seen || span.state == .running ? CSColor.action : Color.primary
                    context.fill(Path(roundedRect: CGRect(x: box.lowerBound, y: 0, width: box.upperBound - box.lowerBound, height: size.height), cornerRadius: min(3, (box.upperBound - box.lowerBound) / 2)), with: .color(color))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    // A short time is only 2 points wide, so the pointer may be a little beside it.
                    seen = spans.map { ($0.id, away(box($0, g.size.width), point.x)) }.filter { $0.1 <= 4 }.min { $0.1 < $1.1 }?.0
                case .ended: seen = nil
                }
            }
        }
    }
    private func box(_ span: AgentActivityInterval, _ width: CGFloat) -> ClosedRange<CGFloat> {
        let whole = max(end.timeIntervalSince(start), 1)
        let from = width * max(span.startedAt.timeIntervalSince(start), 0) / whole, to = width * min(span.effectiveEnd.timeIntervalSince(start), whole) / whole
        let left = min(from, width - 2)
        return left...max(to, left + 2)
    }
    private func away(_ box: ClosedRange<CGFloat>, _ x: CGFloat) -> CGFloat { box.contains(x) ? 0 : min(abs(box.lowerBound - x), abs(box.upperBound - x)) }
}
