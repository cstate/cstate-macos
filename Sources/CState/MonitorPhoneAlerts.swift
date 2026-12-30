import Foundation

// Brings the alerts of the monitors on this Mac to the iPhone and iPad through the private iCloud of the person.
// cState Cloud normally does that. This way is for a Mac without an account, and for the time when Cloud cannot notify a phone.
// The text is locked on this Mac and opened on the phone.

@MainActor final class MonitorPhoneAlerts {
    static let shared = MonitorPhoneAlerts()
    private static let key = "monitorPhoneAlerts.v1"
    /// An alert that is older than this when cState first sees it is no news.
    private static let fresh: TimeInterval = 3600

    /// An alert that this Mac knows. `sent` is false when Cloud brings it, or when it was old already.
    private struct Known: Codable { var title: String; var sent: Bool; var tries = 0 }
    private struct Wire: Decodable { var id: String; var title: String; var message: String?; var level: String; var state: String; var createdAt: String? }
    private struct Alerts: Decodable { var alerts: [Wire] }
    private struct Channels: Decodable { struct Item: Decodable { var kind: String; var enabled: Bool; var push: Bool? }; var connectors: [Item] }

    /// The app sets it. It sends one message through iCloud.
    var send: ((_ id: String, CompanionNotice) async throws -> Void)?
    private var known: [String: Known]
    private var task: Task<Void, Never>?

    private init() { known = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Known].self, from: $0) } ?? [:] }

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor in
            while !Task.isCancelled {
                await look()
                try? await Task.sleep(for: .seconds(20), tolerance: .seconds(3))
            }
        }
    }

    private func look() async {
        guard let send, CSEngine.isUsed else { return }
        let client = CSLocations.shared.clientForEverything(CSLocation(id: CSLocation.hereID, name: "This Mac", kind: "mac"))
        // No answer is not "no alerts".
        guard let open: Alerts = try? await client.request("alerts") else { return }
        let now = Dictionary(open.alerts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard now.keys.contains(where: { known[$0] == nil || known[$0]?.tries ?? 0 > 0 }) || known.keys.contains(where: { now[$0] == nil }) else { return }
        // Only a clear yes counts. An older cState Cloud says nothing, and then two messages are better than none.
        let channels: Channels? = try? await client.request("connectors")
        let cloudTells = channels?.connectors.contains { $0.kind == "cstate" && $0.enabled && $0.push == true } == true
        let mac = CSLocations.shared.hereDevice.map { "at:" + $0 }

        for alert in open.alerts where known[alert.id].map({ $0.tries > 0 }) ?? true {
            let old = alert.createdAt.flatMap(MonitorBotIncidentDraft.parseDate).map { $0.timeIntervalSinceNow < -Self.fresh } ?? false
            guard known[alert.id] != nil || !old, alert.level != "quiet", alert.state == "open", !cloudTells else { known[alert.id] = Known(title: alert.title, sent: false); continue }
            let tries = known[alert.id]?.tries ?? 0
            do {
                try await send("alert-" + alert.id, CompanionNotice(title: alert.title, message: alert.message ?? "From \(AgentNotices.macName)", alert: alert.id, level: alert.level, source: mac))
                known[alert.id] = Known(title: alert.title, sent: true)
            } catch {
                // Without a network it tries again for about an hour.
                known[alert.id] = Known(title: alert.title, sent: false, tries: tries < 180 ? tries + 1 : 0)
                if tries == 0 { NSLog("cState could not send an alert through iCloud: %@", error.localizedDescription) }
            }
        }
        for (id, old) in known where now[id] == nil {
            if old.sent {
                let title = old.title.hasSuffix(" is down") ? old.title.dropLast(8) + " is up again" : "Over: " + old.title
                do { try await send("alert-" + id, CompanionNotice(title: String(title), message: "From \(AgentNotices.macName)")) } catch { continue }
            }
            known[id] = nil
        }
        if let data = try? JSONEncoder().encode(known) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
