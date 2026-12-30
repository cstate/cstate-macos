import AppKit
import Foundation
import UserNotifications

// What cState tells the person about the agents and their limits: on this Mac, in the Inbox, and on the iPhone and iPad.

/// One message. It holds counts, names of limits and the name of the Mac. A chat title is in it only when it stays on this Mac.
struct AgentNotice: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case finished, waiting, limitClose, limitNew, leftover, runaway, credits, night, report
        var id: String { rawValue }

        /// The switch in AI, Automation.
        var title: String {
            switch self {
            case .finished: "All agents finished"
            case .waiting: "An agent waits for me"
            case .limitClose: "A limit is close"
            case .limitNew: "A limit is new again"
            case .leftover: "Quota is left over"
            case .runaway: "A chat uses far more than usual"
            case .credits: "Credits end soon"
            case .night: "A run for the night"
            case .report: "Monday report"
            }
        }
        var note: String {
            switch self {
            case .finished: "One message when the last agent stops for a minute"
            case .waiting: "On this Mac only. Your iPhone has its own switch"
            case .limitClose: "At 80% and at 95%"
            case .limitNew: "When a limit that was nearly used starts again"
            case .leftover: "More than 30% left, and a day or less to use it"
            case .runaway: "Five times a normal hour, within 10 minutes"
            case .credits: "A week before they run out or expire"
            case .night: "When it waits or stops, and once in the morning"
            case .report: "Last week in one Inbox row"
            }
        }
        var icon: String {
            switch self {
            case .finished: "check-circle"
            case .waiting: "chat-circle-text"
            case .limitClose: "warning-circle"
            case .limitNew: "arrow-clockwise"
            case .leftover: "hourglass-medium"
            case .runaway: "lightning"
            case .credits: "coins"
            case .night: "moon"
            case .report: "calendar-blank"
            }
        }
        var key: String { "agentNotice." + rawValue }
        /// The report waits in the Inbox. The question stays on this Mac, because the iPhone tells about it already.
        var reachesPhone: Bool { self != .report && self != .waiting }
    }
    /// The same id again replaces the older message.
    let id: String
    let kind: Kind
    let title: String
    let message: String
    let date: Date
    /// The chat that a click opens, with the name its agent gives it.
    var chat: String? = nil
}

@MainActor final class AgentNotices: ObservableObject {
    static let shared = AgentNotices()
    static let macKey = "agentNotice.onMac", phoneKey = "agentNotice.onPhone", awayKey = "agentNotice.onlyAway"
    private static let savedKey = "agentNotices.v1"
    /// A push stays away while the person used the keyboard or the mouse this recently.
    static let presence: TimeInterval = 120

    @Published private(set) var notices: [AgentNotice]
    /// The app sets it. It sends one visible message through the private iCloud of the person.
    var sendThroughICloud: ((AgentNotice) async throws -> Void)?
    /// Why the last message did not reach the iPhone.
    @Published private(set) var phoneProblem: String?
    private let defaults = UserDefaults.standard

    private init() {
        notices = defaults.data(forKey: Self.savedKey).flatMap { try? JSONDecoder().decode([AgentNotice].self, from: $0) } ?? []
        defaults.register(defaults: [Self.macKey: true, Self.phoneKey: true, Self.awayKey: true])
        CSAlertStore.ownSource = Self.source
    }

    static var macName: String { MacName.current ?? "this Mac" }
    /// The sender that the iPhone shows. This Mac leaves its own messages out of the list from the server.
    static var source: String { "cState on " + macName }

    func isOn(_ kind: AgentNotice.Kind) -> Bool { defaults.bool(forKey: kind.key) }

    /// Turning a message on asks macOS for permission once. The Inbox works without it.
    func set(_ kind: AgentNotice.Kind, _ on: Bool) {
        objectWillChange.send()
        defaults.set(on, forKey: kind.key)
        if on, kind != .report { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
    }

    /// Tells the person, when the switch of this kind is on. `always` is for something the person asked for in another place.
    func tell(_ notice: AgentNotice, always: Bool = false) {
        guard always || isOn(notice.kind) else { return }
        // A question has its own row in the Inbox.
        if notice.kind != .waiting {
            notices.removeAll { $0.id == notice.id }
            notices.insert(notice, at: 0)
            notices = Array(notices.prefix(60))
            save()
        }
        if defaults.bool(forKey: Self.macKey), notice.kind != .report {
            let content = UNMutableNotificationContent()
            content.title = notice.title; content.body = notice.message; content.sound = .default
            content.userInfo = ["agentNotice": notice.kind.rawValue, "chat": notice.chat ?? ""]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "agent-" + notice.id, content: content, trigger: nil))
        }
        guard notice.kind.reachesPhone, defaults.bool(forKey: Self.phoneKey), !(defaults.bool(forKey: Self.awayKey) && Self.isHere) else { return }
        Task { await push(notice) }
    }

    /// Somebody used the keyboard or the mouse of this Mac a moment ago.
    static var isHere: Bool {
        guard let any = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) < presence
    }

    /// The account brings it when there is one. Without an account, the private iCloud does.
    private func push(_ notice: AgentNotice) async {
        do {
            if CSCloud.shared.signedIn {
                let level = notice.kind == .finished || notice.kind == .runaway || notice.kind == .night ? "time-sensitive" : "normal"
                try await CSCloud.shared.raw("me/alerts", method: "POST", body: ["title": notice.title, "message": notice.message, "level": level, "key": notice.id, "source": Self.source], token: CSKeychain.read())
            } else if let sendThroughICloud { try await sendThroughICloud(notice) } else { return }
            phoneProblem = nil
        } catch { phoneProblem = "The last message did not reach your iPhone. \(error.localizedDescription)" }
    }

    func remove(_ notice: AgentNotice) { notices.removeAll { $0.id == notice.id }; save() }
    func removeAll() { notices = []; save() }
    private func save() { if let data = try? JSONEncoder().encode(notices) { defaults.set(data, forKey: Self.savedKey) } }

    #if DEBUG
    /// Fills the Inbox of a preview. Nothing is saved.
    func preview(_ list: [AgentNotice]) { notices = list }
    #endif
}
