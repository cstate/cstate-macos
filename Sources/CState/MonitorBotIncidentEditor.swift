import SwiftUI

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
    private static let exact: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain = ISO8601DateFormatter()
    static func parseDate(_ value: String) -> Date? { exact.date(from: value) ?? plain.date(from: value) }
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
