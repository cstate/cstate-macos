import Foundation

// Going back in a chat: an earlier message and everything after it leave the chat, and the next message goes on from there.
// Each agent does this itself, with its own command. cState never edits the file or the database of a chat.

/// The earlier message that the person changes now.
struct AgentRewind: Equatable {
    let message: CodexThreadMessage
    let images: Int
    /// The messages after it, which leave the chat too.
    let later: Int
    /// The agent also puts the files back as they were before the message.
    var undoesFiles = false
}

extension BoardChatSource {
    /// OpenCode saves the files before each step, so it can put them back. The others change the chat only.
    var canUndoFiles: Bool { self == .openCode }
}

extension AgentChatSource {
    /// Why the chat cannot go back to before this message. Nil when it can. Runs outside the main thread.
    func block(before message: String) -> String? {
        switch thread.source {
        case .claudeApp:
            guard let file = transcript() else { return "cState did not find the file of this chat." }
            guard ClaudeTranscript.last(before: message, in: file) != nil else { return Self.isFirst }
            return ClaudeTranscript.isShortened(after: message, in: file) ? Self.isShortened : nil
        case .codex:
            guard let turn = CodexThreadMirrorAdapter().turn(of: message, in: thread.id) else { return "cState did not find this message in Codex." }
            return turn.isFirst ? nil : "This message went into a turn that was running. Edit the message that started the turn."
        case .openCode: return nil
        }
    }
    /// Takes the message and all after it out of the chat. The result holds what the command of the next turn needs for it.
    /// The agent must not have the chat open. Runs outside the main thread.
    func goBack(before message: String, undoesFiles: Bool) throws -> [String] {
        switch thread.source {
        case .claudeApp:
            // Claude does it as a part of the next turn, so a turn that does not start changes nothing.
            guard let file = transcript(), let id = ClaudeChatRecord.read(thread.id)?.transcriptIDs.first, file.deletingPathExtension().lastPathComponent == id else { throw AgentChatFailure.message("cState did not find the file of this chat.") }
            guard let last = ClaudeTranscript.last(before: message, in: file) else { throw AgentChatFailure.message(Self.isFirst) }
            return ["--resume-session-at", last]
        case .codex:
            // Codex takes the messages out at once. So everything that can stop the next turn is checked first.
            _ = try folder(thread.cwd)
            try goBackInCodex(before: message); return []
        case .openCode: try goBackInOpenCode(before: message, undoesFiles: undoesFiles); return []
        }
    }
    static let isFirst = "Claude cannot go back to before the first message. Start a new chat instead."
    static let isShortened = "Claude shortened this chat after that message, so it cannot go back that far."

    private func goBackInCodex(before message: String) throws {
        guard let codex = CStateAgentLauncher.executable("codex") else { throw AgentChatFailure.message("The codex command is not on this Mac.") }
        guard let turn = CodexThreadMirrorAdapter().turn(of: message, in: thread.id) else { throw AgentChatFailure.message("cState did not find this message in Codex.") }
        guard turn.isFirst else { throw AgentChatFailure.message("This message went into a turn that was running. Edit the message that started the turn.") }
        let helper = try AgentHelper(codex, ["app-server"], folder: FileManager.default.temporaryDirectory)
        // Codex ends when its input closes. Only then the next turn can open the chat.
        defer { helper.close() }
        func ask(_ id: Int, _ method: String, _ parameters: [String: Any]) throws {
            helper.write(json: ["id": id, "method": method, "params": parameters])
            guard let line = helper.line(within: 40, where: { line in
                let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
                return object?["id"] as? Int == id && object?["method"] == nil
            }), let answer = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { throw AgentChatFailure.message("Codex did not answer. The chat did not change.") }
            guard let error = answer["error"] as? [String: Any] else { return }
            // The code for a call that this version does not have.
            throw AgentChatFailure.message(error["code"] as? Int == -32601 ? "This version of Codex cannot go back. Update Codex." : (error["message"] as? String).map { "Codex: " + $0.prefix(200) } ?? "Codex could not go back.")
        }
        try ask(1, "initialize", ["clientInfo": ["name": "cstate", "title": "cState", "version": "1"], "capabilities": ["experimentalApi": true]])
        helper.write(json: ["method": "initialized"])
        try ask(2, "thread/resume", ["threadId": thread.id, "excludeTurns": true])
        try ask(3, "thread/revert", ["threadId": thread.id, "beforeTurnId": turn.id])
    }

    private func goBackInOpenCode(before message: String, undoesFiles: Bool) throws {
        guard let program = CStateAgentLauncher.executable("opencode") else { throw AgentChatFailure.message("The opencode command is not on this Mac.") }
        guard OpenCodeChats.isSession(thread.id), AgentTurnSettings.isSafe(message) else { throw AgentChatFailure.message("cState did not find this message in OpenCode.") }
        // Only this Mac can reach the server, only with this password, and only until the call is done.
        let password = UUID().uuidString + UUID().uuidString
        let helper = try AgentHelper(program, ["serve", "--hostname", "127.0.0.1", "--port", "0"], folder: try folder(thread.cwd), environment: ["OPENCODE_SERVER_PASSWORD": password, "OPENCODE_SERVER_USERNAME": "opencode"])
        defer { helper.close(now: true) }
        let address = "http://127.0.0.1:"
        guard let line = helper.line(within: 30, where: { $0.contains(address) }), let start = line.range(of: address),
              let base = URL(string: address + line[start.upperBound...].prefix(while: \.isNumber)) else { throw AgentChatFailure.message("OpenCode did not start. The chat did not change.") }
        func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> Data {
            var request = URLRequest(url: base.appendingPathComponent("session/" + thread.id + path), timeoutInterval: 60)
            request.httpMethod = method
            request.setValue("Basic " + Data("opencode:\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
            if let body { request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let done = DispatchSemaphore(value: 0)
            final class Answer: @unchecked Sendable { var data: Data?; var status = 0 }
            let answer = Answer()
            URLSession.shared.dataTask(with: request) { data, response, _ in answer.data = data; answer.status = (response as? HTTPURLResponse)?.statusCode ?? 0; done.signal() }.resume()
            done.wait()
            guard answer.status == 200, let data = answer.data else { throw AgentChatFailure.message("OpenCode could not go back (\(answer.status == 0 ? "no answer" : "error \(answer.status)")).") }
            return data
        }
        let list = (try JSONSerialization.jsonObject(with: ask("GET", "/message")) as? [[String: Any]] ?? []).compactMap { ($0["info"] as? [String: Any])?["id"] as? String }
        guard let place = list.firstIndex(of: message) else { throw AgentChatFailure.message("cState did not find this message in OpenCode.") }
        // The undo of OpenCode always takes the files with it, and it removes the messages with the next one that arrives.
        if undoesFiles { _ = try ask("POST", "/revert", ["messageID": message]); return }
        // The newest goes first, so a chat never has a hole.
        for id in list[place...].reversed() where AgentTurnSettings.isSafe(id) { _ = try ask("DELETE", "/message/" + id) }
    }
}

extension ClaudeTranscript {
    /// The last message that stays in the chat when `message` leaves it. Nil when nothing comes before it.
    static func last(before message: String, in url: URL) -> String? {
        guard UUID(uuidString: message) != nil, let data = try? Data(contentsOf: url, options: .alwaysMapped), let own = line(of: message, in: data, before: data.endIndex),
              case .line(let line) = before(own, in: data), isMessage(line) else { return nil }
        return id(of: line)
    }
    /// Claude replaced this message by a summary. Then it does not know the message any more, although the file still has it.
    static func isShortened(after message: String, in url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), let own = line(of: message, in: data, before: data.endIndex),
              data.range(of: boundary, in: own.endIndex..<data.endIndex) != nil else { return false }
        // The person can also have gone back to before the summary, so the way from the newest message counts.
        var end = data.endIndex, newest: Data?
        while newest == nil, end > own.endIndex {
            let start = data[..<(end - 1)].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex, line = data[start..<end]
            if isMessage(line), line.range(of: side) == nil { newest = line }
            end = start
        }
        while let line = newest {
            if line.startIndex <= own.startIndex { return line.startIndex != own.startIndex }
            guard let next = parent(in: line) else { return true }
            newest = self.line(of: next, in: data, before: line.startIndex)
        }
        return false
    }

    /// Where a message goes on from.
    enum Before { case line(Data), start, unknown }
    /// Between two messages Claude writes lines of its own, also after the person went back. Each line names the one before it.
    static func before(_ line: Data, in data: Data) -> Before {
        var line = line
        for _ in 0..<2_000 {
            guard let id = parent(in: line) else { return .start }
            guard let next = self.line(of: id, in: data, before: line.startIndex) else { return .unknown }
            if isMessage(next) || next.range(of: boundary) != nil || next.range(of: waiting) != nil { return .line(next) }
            line = next
        }
        return .unknown
    }
    private static let kinds = [Data("\"type\":\"assistant\"".utf8), Data("\"type\":\"user\"".utf8)]
    private static let boundary = Data("\"subtype\":\"compact_boundary\"".utf8), side = Data("\"isSidechain\":true".utf8), waiting = Data("\"type\":\"queued_command\"".utf8)
    private static func isMessage(_ line: Data) -> Bool { kinds.contains { line.range(of: $0) != nil } }
    private static func id(of line: Data) -> String? { ((try? JSONSerialization.jsonObject(with: line)) as? [String: Any])?["uuid"] as? String }

    /// The line that has this id. The quotes in the text of a message are escaped, so they never match.
    static func line(of id: String, in data: Data, before end: Data.Index) -> Data? {
        guard let found = data.range(of: Data("\"uuid\":\"\(id)\"".utf8), options: .backwards, in: data.startIndex..<end) else { return nil }
        let start = data[..<found.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
        return data[start..<(data[found.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex)]
    }
    private static let link = Data("\"parentUuid\":\"".utf8)
    /// The id of the line that this one goes on from.
    static func parent(in line: Data?) -> String? {
        guard let line, let start = line.range(of: link) else { return nil }
        return String(decoding: line[start.upperBound...].prefix(36), as: UTF8.self)
    }
}

/// A program of an agent that cState asks something and then closes.
final class AgentHelper: @unchecked Sendable {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let state = NSCondition()
    private var rest = Data(), lines: [String] = [], isOver = false

    init(_ program: URL, _ arguments: [String], folder: URL, environment: [String: String] = [:]) throws {
        process.executableURL = program; process.arguments = arguments; process.currentDirectoryURL = folder
        process.environment = AgentCommand.environment.merging(["PWD": folder.path]) { $1 }.merging(environment) { $1 }
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        // A write to a program that ended must not end cState.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.state.lock(); defer { self.state.broadcast(); self.state.unlock() }
            guard !data.isEmpty else { self.isOver = true; handle.readabilityHandler = nil; return }
            self.rest.append(data)
            while let end = self.rest.firstIndex(of: 0x0A) {
                self.lines.append(String(decoding: self.rest[..<end], as: UTF8.self))
                self.rest = Data(self.rest[(end + 1)...])
            }
        }
        try process.run()
    }
    func write(json: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: json) else { return }
        data.append(0x0A)
        try? input.fileHandleForWriting.write(contentsOf: data)
    }
    /// The first line that fits. The lines before it are dropped.
    func line(within seconds: Double, where fits: (String) -> Bool) -> String? {
        let limit = Date().addingTimeInterval(seconds)
        state.lock(); defer { state.unlock() }
        while true {
            if let index = lines.firstIndex(where: fits) { let line = lines[index]; lines.removeFirst(index + 1); return line }
            lines = []
            if isOver || !state.wait(until: limit) { return nil }
        }
    }
    /// All lines, once the program ended.
    func all(within seconds: Double) -> [String] {
        try? input.fileHandleForWriting.close()
        let limit = Date().addingTimeInterval(seconds)
        state.lock()
        while !isOver, state.wait(until: limit) {}
        let found = isOver ? lines : []
        state.unlock()
        close(now: true)
        return found
    }
    /// Most programs end when their input closes. One that does not is ended.
    func close(now: Bool = false) {
        try? input.fileHandleForWriting.close()
        let limit = Date().addingTimeInterval(now ? 0 : 6)
        while process.isRunning, Date() < limit { usleep(50_000) }
        if process.isRunning { process.terminate() }
        for _ in 0..<60 where process.isRunning { usleep(50_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
