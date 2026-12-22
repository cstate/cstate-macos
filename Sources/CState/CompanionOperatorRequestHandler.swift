import Foundation

enum CompanionOperatorRequestError: Error, LocalizedError {
    case unavailable(String)
    var errorDescription: String? { switch self { case .unavailable(let message): message } }
}

/// The requests an iPhone can send about the agents of this Mac: share the chats, read one, open one here.
struct CompanionOperatorRequestHandler {
    let threads: () -> [CodexThreadMirror]
    let defaults: UserDefaults
    let refresh: () -> Void
    /// Opens a chat in the app that keeps it. The iPhone names only the chat, never a link or a path.
    let open: (CodexThreadMirror) -> Void

    func handle(_ parameters: [String: String]) throws -> CompanionOperatorContent? {
        let operation = parameters["operation"] ?? ""
        if operation == "sharing", let enabled = parameters["enabled"].flatMap(Bool.init) {
            defaults.set(enabled, forKey: CompanionOperatorProjection.sharingKey)
            return nil
        }
        if operation == "refresh" {
            refresh()
            return nil
        }
        guard ["readThread", "openInApp"].contains(operation) else {
            throw CompanionOperatorRequestError.unavailable("This Mac does not support that action. Update cState on the iPhone.")
        }
        guard defaults.bool(forKey: CompanionOperatorProjection.sharingKey) else {
            throw CompanionOperatorRequestError.unavailable("This Mac does not share its agent chats. Turn that on in Settings on the Mac.")
        }
        let itemID = parameters["itemID"] ?? ""
        guard let thread = threads().first(where: { CompanionOperatorProjection.key("thread", $0.id) == itemID }) else {
            throw CompanionOperatorRequestError.unavailable("This chat is no longer on the Mac.")
        }
        if operation == "readThread" { return CompanionOperatorProjection.threadContent(thread) }
        open(thread)
        return nil
    }
}
