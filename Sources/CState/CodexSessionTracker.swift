import Foundation

/// The date and the size of a file. While both stay, the content is the same.
struct LocalFileStamp: Equatable {
    let modified: Date
    let size: Int
    static func of(_ url: URL) -> LocalFileStamp? {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
        return LocalFileStamp(modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0)
    }
}

/// What the last reading of each file gave. A file that did not change is not read again.
final class LocalFileCache<Value> {
    private let lock = NSLock()
    private var known: [String: (stamp: LocalFileStamp, value: Value)] = [:]

    func value(for path: String, stamp: LocalFileStamp, read: () -> Value) -> Value {
        lock.lock()
        let old = known[path]
        lock.unlock()
        if let old, old.stamp == stamp { return old.value }
        let value = read()
        lock.lock()
        known[path] = (stamp, value)
        lock.unlock()
        return value
    }

    /// Drops the files that no longer count.
    func keep(_ paths: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        if known.count > paths.count { known = known.filter { paths.contains($0.key) } }
    }
}

struct CodexSessionTracker {
    private static let taskStartedMarker = Data("\"type\":\"task_started\"".utf8)
    private static let taskCompleteMarker = Data("\"type\":\"task_complete\"".utf8)
    private static let turnAbortedMarker = Data("\"type\":\"turn_aborted\"".utf8)
    private let answers = LocalFileCache<Bool>()

    let sessionsDirectory: URL
    let activeFileWindow: TimeInterval
    let tailByteCount: Int
    let now: () -> Date

    init(
        sessionsDirectory: URL = CodexSessionTracker.defaultSessionsDirectory,
        // A task log can remain incomplete after a crash. Treating every log
        // touched in the last half-day as live kept Macs awake long after
        // Codex had finished. Fifteen minutes leaves room for a quiet tool
        // call while making a stale log self-clearing.
        activeFileWindow: TimeInterval = 15 * 60,
        tailByteCount: Int = 512 * 1024,
        now: @escaping () -> Date = Date.init
    ) {
        self.sessionsDirectory = sessionsDirectory
        self.activeFileWindow = activeFileWindow
        self.tailByteCount = tailByteCount
        self.now = now
    }

    func scan() -> Int? { activeSessions()?.count }

    /// The chats with a turn that started and did not end. Each has the id that Codex put in the name of its log.
    func activeSessions() -> Set<String>? {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(
            atPath: sessionsDirectory.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            return nil
        }

        let resourceKeys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .fileSizeKey,
            .isRegularFileKey
        ]
        guard let enumerator = fileManager.enumerator(
            at: sessionsDirectory,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return nil
        }

        let cutoff = now().addingTimeInterval(-activeFileWindow)
        var active: Set<String> = []
        var recent: Set<String> = []

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl",
                  fileURL.lastPathComponent.hasPrefix("rollout-"),
                  let values = try? fileURL.resourceValues(forKeys: resourceKeys),
                  values.isRegularFile == true,
                  let modificationDate = values.contentModificationDate,
                  modificationDate >= cutoff else {
                continue
            }

            recent.insert(fileURL.path)
            let stamp = LocalFileStamp(modified: modificationDate, size: values.fileSize ?? 0)
            if answers.value(for: fileURL.path, stamp: stamp, read: { autoreleasepool { isTaskActive(in: fileURL) } }) {
                active.insert(Self.sessionID(fileURL))
            }
        }
        answers.keep(recent)

        return active
    }

    /// "rollout-2026-12-24T10-00-00-<id>.jsonl"
    static func sessionID(_ url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent, id = String(name.suffix(36))
        return UUID(uuidString: id) == nil ? name : id
    }

    private func isTaskActive(in fileURL: URL) -> Bool {
        guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            return false
        }
        defer {
            try? fileHandle.close()
        }

        guard let fileSize = try? fileHandle.seekToEnd() else {
            return false
        }

        let tailSize = min(UInt64(tailByteCount), fileSize)
        guard (try? fileHandle.seek(toOffset: fileSize - tailSize)) != nil,
              let tailData = try? fileHandle.read(upToCount: Int(tailSize)) else {
            return false
        }

        let tail = tailData
        let lastStarted = tail.range(
            of: Self.taskStartedMarker,
            options: .backwards
        )?.lowerBound
        let lastCompleted = tail.range(
            of: Self.taskCompleteMarker,
            options: .backwards
        )?.lowerBound
        let lastAborted = tail.range(
            of: Self.turnAbortedMarker,
            options: .backwards
        )?.lowerBound
        let lastTerminal = [lastCompleted, lastAborted].compactMap { $0 }.max()

        switch (lastStarted, lastTerminal) {
        case (.some(let started), .some(let terminal)):
            return started > terminal
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            // Active turns can write far more than the tail window after their
            // task_started event. Completed turns end with task_complete, so a
            // large recent file without either marker is still in progress.
            return fileSize > tailSize
        }
    }

    private static var defaultSessionsDirectory: URL {
        let environment = ProcessInfo.processInfo.environment
        let codexHome = environment["CODEX_HOME"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)

        return codexHome.appendingPathComponent("sessions", isDirectory: true)
    }
}
