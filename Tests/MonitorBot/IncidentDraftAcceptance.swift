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
        print("Incident draft: metadata/history preservation, limits and maintenance passed.")
    }
}
