import Foundation
@main struct IncidentDraftAcceptance {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var draft = MonitorBotIncidentDraft(now: now)
        draft.title = "API \"requests\" delayed"; draft.body = "## Investigating\n\nWe are **checking** the API."
        draft.affected = ["API", "Dashboard"]; draft.severity = "down"; draft.summary = "Requests are failing."; draft.pin = true
        precondition(draft.validation(record: nil) == nil)
        let values = draft.values(record: nil)
        precondition(values["affected"] as? [String] == ["API", "Dashboard"])
        precondition(values["severity"] as? String == "down" && values["pin"] as? Bool == true)
        let data = try JSONSerialization.data(withJSONObject: values.merging(["id":"fixture", "recordType":"incident", "revision":1]) { _,new in new })
        let record = try JSONDecoder().decode(MonitorBotRecord.self, from: data)
        precondition(record.affectsStatus)
        var informational = record; informational.kind = "maintenance"; precondition(!informational.affectsStatus)
        var update = MonitorBotIncidentDraft(record: record, now: now)
        update.body = "### Monitoring\n\nA fix is live."; update.state = "completed"
        let patch = update.values(record: record)
        precondition(patch["date"] == nil && patch["id"] == nil)
        precondition(patch["body"] as? String == draft.body + "\n\n" + update.body)
        precondition(patch["severity"] as? String == "down" && patch["pin"] as? Bool == true)
        precondition(patch["summary"] as? String == draft.summary && patch["affected"] as? [String] == ["API", "Dashboard"])
        update.body = ""; precondition(update.publicBody(record: record) == record.body)
        draft.kind = "maintenance"; draft.usesSchedule = true; draft.scheduledEnd = draft.scheduledStart
        precondition(draft.validation(record: nil) != nil)
        draft.scheduledEnd = draft.scheduledStart.addingTimeInterval(60)
        precondition(draft.validation(record: nil) == nil && draft.values(record: nil)["scheduledEnd"] != nil)
        draft.title = String(repeating: "😀", count: 151); precondition(draft.validation(record: nil) != nil)
        var resolved = record; resolved.id = "resolved"; resolved.state = "completed"; resolved.title = "Fixed dashboard"; resolved.date = "2026-10-30T12:00:00Z"; resolved.affected = ["Dashboard"]
        var filter = MonitorBotIncidentFilter(); filter.state = "completed"
        precondition(filter.apply([record, resolved]).map(\.id) == ["resolved"])
        filter.state = "all"; filter.query = "API"; precondition(filter.apply([record,resolved]).map(\.id) == [record.id])
        filter.query = ""; filter.component = "Dashboard"; filter.severity = "notice"; precondition(filter.apply([record,resolved]).isEmpty)
        filter = MonitorBotIncidentFilter(); filter.pinnedOnly = true; resolved.pin = false; precondition(filter.apply([resolved,record]).map(\.id) == [record.id])
        let text = "Hello café 😀!", range = ("Hello café 😀!" as NSString).range(of: "café 😀")
        let bold = MonitorBotMarkdownCommand.bold.apply(to: text, selection: range)
        precondition(bold.text == "Hello **café 😀**!")
        let unbold = MonitorBotMarkdownCommand.bold.apply(to: bold.text, selection: bold.selection)
        precondition(unbold.text == text)
        let italic = MonitorBotMarkdownCommand.italic.apply(to: bold.text, selection: bold.selection)
        precondition(italic.text == "Hello ***café 😀***!")
        let link = MonitorBotMarkdownCommand.link.apply(to: text, selection: range)
        precondition((link.text as NSString).substring(with: link.selection) == "https://example.com")
        let list = MonitorBotMarkdownCommand.numbered.apply(to: "One\nTwo\n", selection: NSRange(location:0,length:8))
        precondition(list.text == "1. One\n2. Two\n")
        precondition(MonitorBotMarkdownCommand.numbered.apply(to:list.text,selection:list.selection).text == "One\nTwo\n")
        let code = MonitorBotMarkdownCommand.codeBlock.apply(to:"line",selection:NSRange(location:0,length:4))
        precondition(code.text == "```\nline\n```\n" && (code.text as NSString).substring(with:code.selection) == "line")
        print("Incident draft: metadata/history preservation, limits, maintenance and Unicode selection formatting passed.")
    }
}
