import Darwin
import Foundation

// The usage database has no chat titles. The page asks the apps and the logs for them.

struct ChatName: Equatable {
    let title: String
    /// The chat of the board, when cState can open it.
    var thread: String? = nil
}

enum UsageNames {
    /// The names of the chats that the board knows. A chat of the Claude app has another id in its log.
    static func board(_ threads: [CodexThreadMirror]) -> [String: ChatName] {
        var names: [String: ChatName] = [:]
        for thread in threads {
            let name = ChatName(title: thread.title, thread: thread.id)
            switch thread.source {
            case .codex, .openCode: names[thread.id] = name
            case .claudeApp: for id in ClaudeChatRecord.read(thread.id)?.transcriptIDs ?? [] where names[id] == nil { names[id] = name }
            }
        }
        return names
    }

    /// The title that Claude Code wrote into the log of a chat. A title from the person wins.
    static func title(inLog chat: String, project: String) -> String? {
        guard let root = ClaudeCodeFolder.shared.root, UUID(uuidString: chat) != nil else { return nil }
        let projects = root.appendingPathComponent("projects", isDirectory: true), name = chat + ".jsonl"
        var url = projects.appendingPathComponent(ClaudeTranscriptFiles.folderName(project), isDirectory: true).appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            guard let found = folders.lazy.map({ $0.appendingPathComponent(name) }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
            url = found
        }
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return nil }
        defer { try? handle.close() }
        var own: String?, made: String?
        // Titles are near the start, and again near the end after a change.
        let part: UInt64 = 2 << 20
        for start in Set([0, size > part ? size - part : 0]).sorted() {
            guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.read(upToCount: Int(part)) else { continue }
            for line in data.split(separator: 0x0A) {
                let line = Data(line)
                guard line.count < 4_096, line.range(of: Data("-title\"".utf8)) != nil, let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if object["type"] as? String == "custom-title", let title = object["customTitle"] as? String, !title.isEmpty { own = title }
                if object["type"] as? String == "ai-title", let title = object["aiTitle"] as? String, !title.isEmpty { made = title }
            }
        }
        return own ?? made
    }

    /// The skills on this Mac, by the names that the agents use.
    static func installedSkills() -> Set<String> {
        var folders = [ClaudeCodeFolder.shared.root?.appendingPathComponent("skills", isDirectory: true)]
        if !ClaudeAppDirectoryAccess.isSandboxed { folders += [".agents/skills", ".codex/skills"].map { ClaudeTranscriptFiles.home.appendingPathComponent($0, isDirectory: true) } }
        var names: Set<String> = []
        for folder in folders.compactMap({ $0 }) {
            // Many of them are links to one shared folder.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !name.hasPrefix(".") && FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).appendingPathComponent("SKILL.md").path) { names.insert(name) }
        }
        return names
    }
}
