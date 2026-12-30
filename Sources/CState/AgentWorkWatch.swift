import Darwin
import Foundation

// Which agents work now, and when all of them are done.
// It holds no views and no timers, so the rules can run in a test.

/// Reads the small file that Claude Code keeps for each open chat in `~/.claude/sessions`.
/// The Claude app keeps a program for each chat that is open, also when nothing happens in it. The program alone says nothing about work.
struct ClaudeSessionTracker {
    struct Work: Equatable {
        /// The chats that work now.
        var working: Set<String>
        /// Every open chat, with the ones that wait.
        var open: Int
        /// The ids of the open chats, as Claude Code and as the Claude app name them.
        var chats: Set<String> = []
        /// False when a chat of the Claude app is open and its file does not name it.
        var namesChats = true
    }

    let directory: () -> URL?
    /// The programs that cState started itself, for example to read the limits. They are not the work of the person.
    private let own: () -> Set<Int32>
    private let start: (Int32) -> ProcessStart
    private let files = LocalFileCache<Record?>()

    enum ProcessStart: Equatable { case gone, at(Date), unknown }

    init(directory: @escaping () -> URL? = { ClaudeCodeFolder.shared.root?.appendingPathComponent("sessions", isDirectory: true) },
         own: @escaping () -> Set<Int32> = { AgentOwnPrograms.shared.all },
         start: @escaping (Int32) -> ProcessStart = ClaudeSessionTracker.processStart) {
        self.directory = directory
        self.own = own
        self.start = start
    }

    /// Nil when Claude Code keeps no such files here. The list of programs then has to do.
    func scan() -> Work? { read().flatMap { $0.open == 0 ? nil : $0 } }

    /// The chats that a running program holds open. Nil when Claude Code keeps no such files here.
    func openChats() -> Set<String>? { read().flatMap { $0.namesChats ? $0.chats : nil } }

    private func read() -> Work? {
        guard let directory = directory(),
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        let own = own()
        var work = Work(working: [], open: 0), paths: Set<String> = []
        for url in urls where url.pathExtension == "json" {
            guard let stamp = LocalFileStamp.of(url) else { continue }
            paths.insert(url.path)
            guard let record = files.value(for: url.path, stamp: stamp, read: { Self.record(at: url) }), !own.contains(record.pid) else { continue }
            switch start(record.pid) {
            case .gone: continue
            // Another program can have the number of a chat that crashed.
            case .at(let date): if let started = record.started, abs(started.timeIntervalSince(date)) > 5 { continue }
            case .unknown: break
            }
            work.open += 1
            work.chats.insert(record.chat)
            if let host = record.host { work.chats.insert(host) } else if record.isApp { work.namesChats = false }
            if record.isWorking { work.working.insert(record.chat) }
        }
        files.keep(paths)
        return work
    }

    struct Record: Equatable { let pid: Int32, chat: String, isWorking: Bool, started: Date?, host: String?, isApp: Bool }

    static func record(at url: URL) -> Record? {
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (object["pid"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        return Record(pid: pid, chat: object["sessionId"] as? String ?? url.lastPathComponent, isWorking: isWorking(object["status"] as? String),
                      started: (object["procStart"] as? String).flatMap(startFormat.date(from:)), host: object["hostSessionId"] as? String,
                      isApp: object["entrypoint"] as? String == "claude-desktop")
    }

    /// "busy" and "idle" are the words that Claude Code writes today. A chat that waits for the person does not work.
    /// Without a word, the version of Claude Code is older, and an open chat counts as work as it did before.
    static func isWorking(_ status: String?) -> Bool {
        guard let status = status?.lowercased() else { return true }
        return !["idle", "wait", "input", "permission", "done", "ended"].contains { status.contains($0) }
    }

    /// "Wed Dec 23 20:00:19 2026", in UTC.
    private static let startFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(identifier: "UTC"); format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return format
    }()

    static func processStart(_ pid: Int32) -> ProcessStart {
        guard kill(pid, 0) == 0 || errno == EPERM else { return .gone }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return .unknown }
        return .at(Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)))
    }
}

/// The numbers of the programs that cState runs for itself.
final class AgentOwnPrograms {
    static let shared = AgentOwnPrograms()
    private let lock = NSLock()
    private var running: Set<Int32> = []
    var all: Set<Int32> { lock.lock(); defer { lock.unlock() }; return running }
    func add(_ pid: Int32) { lock.lock(); running.insert(pid); lock.unlock() }
    func remove(_ pid: Int32) { lock.lock(); running.remove(pid); lock.unlock() }
}

/// One round of work: from the first agent that starts to the last one that ends.
/// Agents hand work to each other, so a round ends only after a quiet minute.
struct AgentRound: Equatable {
    static let quiet: TimeInterval = 60
    /// A shorter round is not worth a message.
    static let least: TimeInterval = 120

    struct Finished: Equatable {
        let startedAt: Date
        let endedAt: Date
        /// The names that the agents give their chats.
        let chats: Set<String>
        let agents: Set<String>
        var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }
    }

    private(set) var startedAt: Date?
    private var quietSince: Date?
    private var chats: Set<String> = []
    private var agents: Set<String> = []

    /// `working` has the chats that work now, by agent. Only agents whose end cState can see belong in it.
    mutating func update(_ now: Date, working: [String: Set<String>]) -> Finished? {
        let busy = working.filter { !$0.value.isEmpty }
        if !busy.isEmpty {
            if startedAt == nil { startedAt = now }
            quietSince = nil
            for (agent, ids) in busy { agents.insert(agent); chats.formUnion(ids) }
            return nil
        }
        guard let startedAt else { return nil }
        let since = quietSince ?? now
        quietSince = since
        guard now.timeIntervalSince(since) >= Self.quiet else { return nil }
        let finished = Finished(startedAt: startedAt, endedAt: since, chats: chats, agents: agents)
        self = AgentRound()
        return finished.duration >= Self.least ? finished : nil
    }

    /// "6 chats in 1 h 12 min. 2 wait for you."
    static func text(chats: Int, duration: TimeInterval, waiting: Int) -> String {
        let minutes = max(1, Int((duration / 60).rounded()))
        let time = minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
        return (chats == 1 ? "1 chat in \(time)." : "\(chats) chats in \(time).") + (waiting == 0 ? "" : waiting == 1 ? " 1 waits for you." : " \(waiting) wait for you.")
    }
}
