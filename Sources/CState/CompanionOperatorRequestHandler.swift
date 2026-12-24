import Foundation

enum CompanionOperatorRequestError: Error, LocalizedError {
    case unavailable(String)
    var errorDescription: String? { switch self { case .unavailable(let message): message } }
}

/// The requests an iPhone can send about the agents of this Mac: share the chats, read one, answer one, open one here.
@MainActor struct CompanionOperatorRequestHandler {
    let threads: () -> [CodexThreadMirror]
    let defaults: UserDefaults
    let refresh: () -> Void
    /// Opens a chat in the app that keeps it. The iPhone names only the chat, never a link or a path.
    let open: (CodexThreadMirror) throws -> Void
    /// The newest messages of a chat, and how an answer gets to its agent.
    let read: (CodexThreadMirror) async -> CompanionOperatorContent
    /// Gives the words of the person to the agent of the chat, as the chat window on this Mac does.
    let answer: (CodexThreadMirror, String) async throws -> Void

    func handle(_ parameters: [String: String]) async throws -> CompanionOperatorContent? {
        let operation = parameters["operation"] ?? ""
        if operation == "sharing", let enabled = parameters["enabled"].flatMap(Bool.init) {
            defaults.set(enabled, forKey: CompanionOperatorProjection.sharingKey)
            return nil
        }
        if operation == "refresh" {
            refresh()
            return nil
        }
        guard ["readThread", "openInApp", "reply"].contains(operation) else {
            throw CompanionOperatorRequestError.unavailable("This Mac does not support that action. Update cState on the iPhone.")
        }
        guard defaults.bool(forKey: CompanionOperatorProjection.sharingKey) else {
            throw CompanionOperatorRequestError.unavailable("This Mac does not share its agent chats. Turn that on in Settings on the Mac.")
        }
        let itemID = parameters["itemID"] ?? ""
        guard let thread = threads().first(where: { CompanionOperatorProjection.key("thread", $0.id) == itemID }) else {
            throw CompanionOperatorRequestError.unavailable("This chat is no longer on the Mac.")
        }
        if operation == "readThread" { return await read(thread) }
        if operation == "reply" {
            let text = (parameters["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw CompanionOperatorRequestError.unavailable("The answer is empty.") }
            guard text.count <= CompanionOperatorAnswer.limit else { throw CompanionOperatorRequestError.unavailable("The answer is too long. Send at most \(CompanionOperatorAnswer.limit.formatted()) characters.") }
            try await answer(thread, text)
            return await read(thread)
        }
        try open(thread)
        return nil
    }
}
