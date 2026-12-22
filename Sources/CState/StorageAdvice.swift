import CoreServices
import Foundation
import SQLite3

// What can go. Each rule names one kind of thing, says why it can go and how it comes back.

/// One suggestion: things of the same kind that can go together.
struct StorageTip: Identifiable {
    /// `comesBack`: an app or a tool makes it again by itself. `look`: only the person knows if it can go.
    enum Kind { case comesBack, look }
    let id: String
    let title: String
    let note: String
    let icon: String
    let kind: Kind
    var parts: [StorageNode]
    var bytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }
}

/// The chats that coding agents had in one folder.
struct StorageChats: Equatable {
    struct Source: Equatable { let agent: String, name: String; var count: Int; var files: [String] }
    var sources: [Source] = []
    var last: Date?
    var count: Int { sources.reduce(0) { $0 + $1.count } }
    mutating func add(_ agent: String, _ name: String, count: Int, files: [String], last date: Date?) {
        if let i = sources.firstIndex(where: { $0.agent == agent }) { sources[i].count += count; sources[i].files += files }
        else { sources.append(Source(agent: agent, name: name, count: count, files: files)) }
        if let date { last = max(last ?? .distantPast, date) }
    }
}

struct StorageRepo: Identifiable {
    let node: StorageNode
    /// What a tool in the project makes again: packages, build output, caches. Git ignores all of it.
    var leftovers: [StorageNode]
    var chats = StorageChats()
    /// The last change of a person: not of the packages or the build output.
    var changed: Date?
    var id: ObjectIdentifier { node.id }
    var name: String { node.name }
    var leftoverBytes: Int64 { leftovers.reduce(0) { $0 + $1.bytes } }
    /// Nobody worked here for two weeks.
    var isIdle: Bool { max(changed ?? .distantPast, chats.last ?? .distantPast) < Date().addingTimeInterval(-14 * 86_400) }
}

struct StorageFile: Identifiable {
    let node: StorageNode
    let opened: Date?
    var id: ObjectIdentifier { node.id }
}

enum StorageAdvice {
    struct Result { var tips: [StorageTip] = [], repos: [StorageRepo] = [], large: [StorageFile] = [] }

    private static let least: Int64 = 50_000_000

    /// Runs outside the main thread. The nodes do not change while it runs.
    static func read(_ scan: StorageScan, home: String = NSHomeDirectory()) -> Result {
        // A person can also pick one folder to measure.
        let place = scan.top.find(home) ?? scan.top, home = place.path
        var result = Result()
        result.repos = repos(scan, home: home)
        result.tips = tips(place, repos: result.repos, applications: scan.top.find("/Applications"))
        result.large = large(place, taken: Set(result.tips.flatMap(\.parts).map(\.id) + result.repos.map(\.id)))
        return result
    }

    // MARK: Known places

    private struct Rule { let id: String, title: String, note: String, icon: String, kind: StorageTip.Kind, places: [String]; var inside = false }
    /// `inside` offers each thing in the folder on its own, and keeps the folder.
    private static let rules: [Rule] = [
        Rule(id: "xcode", title: "Xcode build files", note: "Xcode makes them again at the next build", icon: "wrench", kind: .comesBack, places: ["Library/Developer/Xcode/DerivedData"], inside: true),
        Rule(id: "sim-cache", title: "Simulator caches", note: "The simulators make them again", icon: "device-mobile", kind: .comesBack, places: ["Library/Developer/CoreSimulator/Caches"], inside: true),
        Rule(id: "packages", title: "Package downloads", note: "Your package managers download them again when a project needs them", icon: "package", kind: .comesBack,
             places: [".npm/_cacache", ".npm/_npx", "Library/pnpm/store", "Library/Caches/pnpm", "Library/Caches/Yarn", ".yarn/berry/cache", ".bun/install/cache", "Library/Caches/pip", ".cache/pip", ".cache/uv", "Library/Caches/uv", ".cargo/registry",
                      "Library/Caches/Homebrew", "Library/Caches/CocoaPods", ".cocoapods/repos", "Library/Caches/org.swift.swiftpm", "Library/Caches/composer", ".composer/cache", "go/pkg/mod", "Library/Caches/go-build", ".gradle/caches", ".pub-cache",
                      "Library/Caches/ms-playwright", ".cache/puppeteer", "Library/Caches/deno", ".nuget/packages", ".android/cache"]),
        Rule(id: "logs", title: "Old logs", note: "Text that apps wrote for their makers", icon: "note", kind: .comesBack, places: ["Library/Logs"], inside: true),
        Rule(id: "trash", title: "Trash", note: "You threw these away already. Empty the Trash to get the space", icon: "trash", kind: .look, places: [".Trash"], inside: true),
        Rule(id: "models", title: "AI models", note: "Large downloads. You can get them again, but it takes time", icon: "brain", kind: .look, places: [".lmstudio/models", ".cache/lm-studio/models", ".ollama/models", ".cache/huggingface/hub", ".rembg", ".u2net"], inside: true),
        Rule(id: "simulators", title: "Simulators", note: "Each one holds the apps and data you tested on it", icon: "device-tablet", kind: .look, places: ["Library/Developer/CoreSimulator/Devices"], inside: true),
        Rule(id: "archives", title: "Xcode archives", note: "You need them to read crash reports of a released version", icon: "archive", kind: .look, places: ["Library/Developer/Xcode/Archives"], inside: true),
        Rule(id: "backups", title: "iPhone and iPad backups", note: "Keep the newest one, unless iCloud has it", icon: "device-mobile", kind: .look, places: ["Library/Application Support/MobileSync/Backup"], inside: true),
        Rule(id: "android", title: "Android emulators", note: "Android Studio downloads them again", icon: "device-mobile", kind: .look, places: [".android/avd", "Library/Android/sdk/system-images"], inside: true),
    ]

    private static func tips(_ home: StorageNode, repos: [StorageRepo], applications: StorageNode?) -> [StorageTip] {
        var tips: [StorageTip] = [], taken = Set<ObjectIdentifier>()
        for rule in rules {
            let found = rule.places.compactMap { home.find(home.path + "/" + $0) }
            let parts = (rule.inside ? found.flatMap { $0.children.filter(\.isPlace) } : found).filter { rule.id != "logs" || $0.bytes > 5_000_000 }
            taken.formUnion(found.map(\.id))
            if !parts.isEmpty { tips.append(StorageTip(id: rule.id, title: rule.title, note: rule.note, icon: rule.icon, kind: rule.kind, parts: parts.sorted { $0.bytes > $1.bytes })) }
        }
        // Xcode reads the files of a device again when it connects. The newest version stays.
        let support = ["iOS", "watchOS", "tvOS", "visionOS"].flatMap { system -> [StorageNode] in
            let all = home.find(home.path + "/Library/Developer/Xcode/\(system) DeviceSupport")?.children.filter { $0.kind == .folder } ?? []
            return Array(all.sorted { $0.changed > $1.changed }.dropFirst())
        }
        if !support.isEmpty { tips.append(StorageTip(id: "support", title: "Files of old iOS versions", note: "Xcode reads them again when you connect a device with that version", icon: "device-mobile", kind: .comesBack, parts: support)) }

        // The caches of macOS itself stay: some of its parts do not start well without them.
        let cached: [StorageNode] = home.find(home.path + "/Library/Caches")?.children ?? []
        let caches = cached.filter { node in
            node.kind == .folder && node.bytes > 20_000_000 && !taken.contains(node.id) && !node.name.hasPrefix("com.apple.") && !node.name.hasPrefix("com.uncascade.cstate")
        }
        if !caches.isEmpty { tips.append(StorageTip(id: "caches", title: "App caches", note: "Copies that apps keep for speed. Quit the app first", icon: "lightning", kind: .comesBack, parts: caches)) }

        let idle = repos.filter(\.isIdle).flatMap(\.leftovers)
        if !idle.isEmpty { tips.append(StorageTip(id: "projects", title: "Leftovers of idle projects", note: "Packages and build output in projects without a change for two weeks", icon: "code", kind: .comesBack, parts: idle.sorted { $0.bytes > $1.bytes })) }

        let month = Int(Date().timeIntervalSince1970) - 30 * 86_400
        let downloads = home.find(home.path + "/Downloads")?.children ?? []
        let installers = downloads.filter { $0.kind == .file && ["dmg", "pkg", "xip", "iso", "ipsw", "zip"].contains(($0.name as NSString).pathExtension.lowercased()) && $0.changed < month }
        if !installers.isEmpty { tips.append(StorageTip(id: "installers", title: "Old installers and archives", note: "In Downloads for more than a month", icon: "download-simple", kind: .look, parts: installers)) }

        let year = Date().addingTimeInterval(-365 * 86_400)
        let apps = (applications?.children ?? []).filter { $0.name.hasSuffix(".app") && $0.bytes > 100_000_000 && (opened($0.path).map { $0 < year } ?? false) }
        if !apps.isEmpty { tips.append(StorageTip(id: "apps", title: "Apps you do not open", note: "Not opened for more than a year", icon: "squares-four", kind: .look, parts: apps)) }

        return tips.filter { $0.bytes >= least }.sorted { ($0.kind == .comesBack ? 0 : 1, -$0.bytes) < ($1.kind == .comesBack ? 0 : 1, -$1.bytes) }
    }

    /// When a person last opened it, as Spotlight knows it. The file system does not keep a date to trust.
    private static func opened(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    // MARK: Large files

    private static func large(_ home: StorageNode, taken: Set<ObjectIdentifier>) -> [StorageFile] {
        var found: [StorageNode] = []
        func walk(_ node: StorageNode, _ depth: Int) {
            for child in node.children where child.bytes >= 200_000_000 && !taken.contains(child.id) {
                if depth == 0 && (child.name == "Library" || child.name.hasPrefix(".")) { continue }
                // A bundle is one thing to a person: a photo library, a virtual machine, a project of a video app.
                let isBundle = child.kind == .folder && ["photoslibrary", "app", "pvm", "utm", "vmwarevm", "fcpbundle", "imovielibrary", "logicx", "band", "tvlibrary", "musiclibrary"].contains((child.name as NSString).pathExtension.lowercased())
                if child.kind == .file || isBundle { found.append(child) } else { walk(child, depth + 1) }
            }
        }
        walk(home, 0)
        return found.sorted { $0.bytes > $1.bytes }.prefix(60).map { StorageFile(node: $0, opened: opened($0.path)) }
    }

    // MARK: Projects

    /// Folders that tools fill with repositories of others. They are no projects of this person.
    private static let foreign: Set<String> = ["Library", "node_modules", "vendor", "Pods", "DerivedData", "build", "checkouts", "third_party", "Applications"]

    private static func repos(_ scan: StorageScan, home: String) -> [StorageRepo] {
        let own = scan.repos.filter { path in
            guard path.hasPrefix(home + "/") else { return false }
            return !path.dropFirst(home.count + 1).split(separator: "/").contains { $0.hasPrefix(".") || foreign.contains(String($0)) }
        }
        let paths = Set(own), chats = StorageHistory.read(repos: own)
        var list: [StorageRepo?] = Array(repeating: nil, count: own.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: own.count) { i in
            guard let node = scan.top.find(own[i]) else { return }
            let made = leftovers(node, path: own[i], repos: paths), ids = Set(made.map(\.id))
            var newest = 0
            func walk(_ node: StorageNode) {
                if node.children.isEmpty { newest = max(newest, node.changed); return }
                for child in node.children where !ids.contains(child.id) && child.name != ".git" { walk(child) }
            }
            walk(node)
            // The log of the branch changes with each commit and checkout.
            let log = (try? FileManager.default.attributesOfItem(atPath: own[i] + "/.git/logs/HEAD"))?[.modificationDate] as? Date
            let edited = newest > 0 ? Date(timeIntervalSince1970: TimeInterval(newest)) : nil
            let repo = StorageRepo(node: node, leftovers: made, chats: chats[own[i]] ?? StorageChats(), changed: [log, edited].compactMap { $0 }.max())
            lock.lock(); list[i] = repo; lock.unlock()
        }
        return list.compactMap { $0 }.sorted { $0.node.bytes > $1.node.bytes }
    }

    /// Always made by a tool, whatever is beside them.
    private static let always: Set<String> = [".next", ".nuxt", ".svelte-kit", ".turbo", ".parcel-cache", ".angular", ".expo", ".dart_tool", ".gradle", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", ".astro", ".output", "DerivedData"]
    /// Made by a tool when the file that lists the contents is beside them.
    private static let withFile: [String: [String]] = ["node_modules": ["package.json"], "target": ["Cargo.toml", "pom.xml"], ".build": ["Package.swift"], "Pods": ["Podfile.lock"], "vendor": ["composer.lock"],
                                                       "build": ["package.json", "build.gradle", "build.gradle.kts", "CMakeLists.txt", "build.sh", "pubspec.yaml", "project.yml"], "dist": ["package.json", "pyproject.toml", "setup.py"], "out": ["package.json"]]

    private static func leftovers(_ repo: StorageNode, path: String, repos: Set<String>) -> [StorageNode] {
        var found: [(node: StorageNode, path: String)] = []
        func walk(_ node: StorageNode, _ at: String) {
            for child in node.children where child.kind == .folder && child.name != ".git" {
                let place = at + "/" + child.name
                if repos.contains(place) { continue }
                let isMade = always.contains(child.name)
                    || withFile[child.name].map { $0.contains { FileManager.default.fileExists(atPath: at + "/" + $0) } } == true
                    || ([".venv", "venv"].contains(child.name) && FileManager.default.fileExists(atPath: place + "/pyvenv.cfg"))
                if isMade { found.append((child, place)) } else if child.name != ".claude" && child.name != ".codex" { walk(child, place) }
            }
        }
        walk(repo, path)
        // Git has the last word. What it tracks is work of a person, whatever its name is.
        guard !found.isEmpty, let ignored = StorageGit.ignored(found.map(\.path), in: path) else { return [] }
        return found.filter { ignored.contains($0.path) }.map(\.node).sorted { $0.bytes > $1.bytes }
    }
}

/// Asks git. It only reads.
enum StorageGit {
    /// The command in `/usr/bin` opens an install dialog on a Mac without the developer tools, so it is not used.
    static let command: URL? = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }

    /// The paths that git ignores. Nil when git could not say.
    static func ignored(_ paths: [String], in repo: String) -> Set<String>? {
        #if APP_STORE
        return nil
        #else
        guard let command else { return nil }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = command
        // A repository can name a program to run in its settings. This keeps it from running.
        process.arguments = ["-c", "core.fsmonitor=false", "-C", repo, "check-ignore", "-z", "--stdin"]
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "GIT_OPTIONAL_LOCKS": "0"]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        DispatchQueue.global().async {
            try? input.fileHandleForWriting.write(contentsOf: Data(paths.joined(separator: "\0").utf8 + [0]))
            try? input.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // 1 means that it ignores none of them.
        guard process.terminationStatus <= 1 else { return nil }
        return Set(data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) })
        #endif
    }
}

/// Finds the chats of Claude Code, Codex and OpenCode for each project. It reads the folder and the date of a chat, not its messages.
enum StorageHistory {
    static func read(repos: [String], home: URL = ClaudeTranscriptFiles.home) -> [String: StorageChats] {
        let deepest = repos.sorted { $0.count > $1.count }
        var result: [String: StorageChats] = [:]
        func add(_ folder: String, _ agent: String, _ name: String, count: Int, files: [String], last: Date?) {
            guard let repo = deepest.first(where: { folder == $0 || folder.hasPrefix($0 + "/") }) else { return }
            result[repo, default: StorageChats()].add(agent, name, count: count, files: files, last: last)
        }
        let manager = FileManager.default
        func date(_ url: URL) -> Date? { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }

        let claude = home.appendingPathComponent(".claude/projects", isDirectory: true)
        for folder in (try? manager.contentsOfDirectory(at: claude, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
            let files = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "jsonl" }
                .map { (url: $0, date: date($0) ?? .distantPast) }.sorted { $0.date > $1.date }
            // The name of the folder has dashes for every other sign, so the real one comes from a chat.
            guard let cwd = files.prefix(5).lazy.compactMap({ value("cwd", in: $0.url, room: 262_144) }).first else { continue }
            add(cwd, "claude-code", "Claude Code", count: files.count, files: files.map(\.url.path), last: files.first?.date)
        }
        for name in ["sessions", "archived_sessions"] {
            guard let list = manager.enumerator(at: home.appendingPathComponent(".codex/" + name, isDirectory: true), includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for case let url as URL in list where url.pathExtension == "jsonl" {
                if let cwd = value("cwd", in: url, room: 8_192) { add(cwd, "codex", "Codex", count: 1, files: [url.path], last: date(url)) }
            }
        }
        let store = home.appendingPathComponent(".local/share/opencode/opencode.db").path
        var base: OpaquePointer?, query: OpaquePointer?
        if manager.fileExists(atPath: store), sqlite3_open_v2(store, &base, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK {
            sqlite3_busy_timeout(base, 500)
            if sqlite3_prepare_v2(base, "SELECT directory, COUNT(*), MAX(time_updated) FROM session WHERE parent_id IS NULL GROUP BY directory", -1, &query, nil) == SQLITE_OK {
                while sqlite3_step(query) == SQLITE_ROW {
                    guard let text = sqlite3_column_text(query, 0) else { continue }
                    add(String(cString: text), "opencode", "OpenCode", count: Int(sqlite3_column_int(query, 1)), files: [], last: Date(timeIntervalSince1970: Double(sqlite3_column_int64(query, 2)) / 1_000))
                }
            }
            sqlite3_finalize(query)
        }
        sqlite3_close(base)
        return result
    }

    /// The first text value with this name at the start of a file of JSON lines.
    static func value(_ name: String, in url: URL, room: Int) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: room), let start = data.range(of: Data("\"\(name)\":\"".utf8)) else { return nil }
        var end = start.upperBound
        while end < data.endIndex, data[end] != UInt8(ascii: "\"") { end += data[end] == UInt8(ascii: "\\") ? 2 : 1 }
        guard end < data.endIndex else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data("[\"".utf8) + data[start.upperBound..<end] + Data("\"]".utf8)) as? [String])?.first
    }
}

/// The last check before something leaves the disk. A wrong answer here costs a person their work, so it says no when in doubt.
enum StorageGuard {
    /// Folders that a person or macOS needs as a whole. Things inside them can go.
    private static let kept: Set<String> = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", "Library/Application Support", "Library/Caches", "Library/Containers", "Library/Group Containers",
                                            "Library/Developer", "Library/Developer/Xcode", "Library/Developer/CoreSimulator", "Library/Developer/CoreSimulator/Devices", "Library/Mobile Documents", "Library/CloudStorage", "Library/Logs"]
    /// Nothing in these can go from here: keys, mail, messages, settings and the memory of the agents.
    private static let closed = [".ssh", ".gnupg", ".aws", ".kube", ".config", ".Trash", "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Preferences", "Library/Accounts", "Library/Calendars", "Library/Photos", "Library/Safari",
                                 "Library/Application Support/AddressBook", "Library/Application Support/com.apple.TCC", "Library/Biome", "Library/IdentityServices", "Library/Cookies"]

    static func problem(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let name = (path as NSString).lastPathComponent
        guard path.hasPrefix("/"), !path.contains("/../"), !path.hasSuffix("/.."), !path.hasSuffix("/") else { return "This is no file or folder." }
        var info = stat()
        guard lstat(path, &info) == 0 else { return "\(name) is not there any more." }
        // A link above it could lead somewhere else.
        let above = (path as NSString).deletingLastPathComponent
        guard let real = realpath(above, nil) else { return "cState cannot read the folder of \(name)." }
        defer { free(real) }
        guard String(cString: real) == above else { return "\(name) is behind a link." }
        if above == "/Applications" { return name.hasSuffix(".app") ? nil : "cState moves only apps out of Applications." }
        guard path.hasPrefix(home + "/") else { return "\(name) belongs to macOS or to another person." }
        let own = String(path.dropFirst(home.count + 1))
        if kept.contains(own) { return "macOS needs the folder \(name)." }
        if closed.contains(where: { own == $0 || own.hasPrefix($0 + "/") }) { return "\(name) holds keys, mail, messages or settings." }
        if [".claude", ".codex", ".local", ".cache"].contains(own) { return "\(name) holds more than one tool needs. Open it and pick what can go." }
        if path == Bundle.main.bundlePath || Bundle.main.bundlePath.hasPrefix(path + "/") { return "This is cState." }
        return nil
    }
}
