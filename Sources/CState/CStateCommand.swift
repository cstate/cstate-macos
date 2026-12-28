#if !APP_STORE
import AppKit
import SwiftUI

// The `cstate` command that this app brings (build.sh copies it from ../cstate-cli), and the runner of this Mac.
// The command runs with the person's own Node. The runner does the work that Monitor asks for: agents, updates and named commands.
// What it may do stands in ~/.config/cstate/runner.yml, which only the person changes.

@MainActor final class CStateCommand: ObservableObject {
    static let shared = CStateCommand()

    /// The answer of `cstate runner status --json`.
    struct Runner: Decodable, Equatable {
        struct Agent: Decodable, Equatable { let id: String; let name: String }
        struct Repo: Decodable, Equatable { let name: String; let deliver: String }
        let configured: Bool
        let file: String
        var url: String? = nil
        var running: Bool? = nil
        var servers: [String]? = nil
        var agents: [Agent]? = nil
        var repos: [Repo]? = nil
        var isAtWork: Bool { running == true }
    }
    enum Node: Equatable { case unknown, missing, old(String), ready(String) }
    /// The `cstate` that Terminal finds.
    enum Link: Equatable { case none, mine(String), other(String) }

    @Published private(set) var node = Node.unknown
    @Published private(set) var link = Link.none
    @Published private(set) var runner: Runner?
    /// What cState does now, for example "Starting the runner". The buttons wait.
    @Published private(set) var doing: String?
    @Published private(set) var problem: String?
    /// The folders where the person's shell looks for programs. An app from the Dock has a short list, and agents would be missing.
    private var path = ""

    private var entry: String? {
        guard let file = Bundle.main.resourceURL?.appendingPathComponent("cstate-cli/bin/cstate.js").path, FileManager.default.fileExists(atPath: file) else { return nil }
        return file
    }
    /// False in a build that was made without ../cstate-cli.
    var isBundled: Bool { entry != nil }

    // MARK: State

    func check() async {
        guard let entry else { return }
        // Markers, because a profile can print lines of its own.
        let answer = await CSSkillsHelper.shell(#"print -r -- "cs-node=$(whence -p node)"; print -r -- "cs-command=$(whence -p cstate)"; print -r -- "cs-path=$PATH""#) ?? ""
        func value(_ key: String) -> String { answer.split(separator: "\n").last { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } ?? "" }
        path = value("cs-path")
        let command = value("cs-command"), found = value("cs-node")
        link = command.isEmpty ? .none : Self.target(of: command) == entry ? .mine(command) : Self.isFromApp(command) ? .none : .other(command)
        guard !found.isEmpty else { node = .missing; return }
        let version = (await CSSkillsHelper.run(found, ["--version"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard (Int(version.drop { $0 == "v" }.prefix { $0 != "." }) ?? 0) >= 20 else { node = .old(version); return }
        node = .ready(found)
        await readRunner()
    }
    private func readRunner() async {
        do { runner = try JSONDecoder().decode(Runner.self, from: Data(try await call(["runner", "status", "--json"]).utf8)) }
        catch { problem = error.localizedDescription }
    }

    // MARK: The command in Terminal

    private static func target(of file: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: file) }
    /// A link into a cState app. Another file with this name belongs to somebody else and stays.
    private static func isFromApp(_ file: String) -> Bool { target(of: file)?.hasSuffix(".app/Contents/Resources/cstate-cli/bin/cstate.js") == true }

    /// Links `cstate` into a folder of the PATH that the person can write to. It never asks for a password.
    func install() async {
        guard let entry else { return }
        problem = nil
        guard !entry.contains("/AppTranslocation/"), !entry.hasPrefix("/Volumes/") else { problem = "Move cState to your Applications folder first."; return }
        let home = NSHomeDirectory(), files = FileManager.default, folders = path.split(separator: ":").map(String.init)
        let folder = [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/bin"].first { folders.contains($0) && files.isWritableFile(atPath: $0) } ?? home + "/.local/bin"
        let file = folder + "/cstate"
        do {
            try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
            if Self.isFromApp(file) { try files.removeItem(atPath: file) }
            guard Self.target(of: file) == nil, !files.fileExists(atPath: file) else { problem = "\(Self.short(file)) exists already. cState did not change it."; return }
            try files.createSymbolicLink(atPath: file, withDestinationPath: entry)
        } catch { problem = error.localizedDescription; return }
        await check()
        if link == .none { problem = "cstate is at \(Self.short(file)). Add \(Self.short(folder)) to the PATH of your shell to use it." }
    }
    func uninstall() async {
        guard case .mine(let file) = link else { return }
        problem = nil
        do { try FileManager.default.removeItem(atPath: file) } catch { problem = error.localizedDescription }
        await check()
    }
    static func short(_ file: String) -> String { (file as NSString).abbreviatingWithTildeInPath }

    // MARK: The runner

    /// True when the open connection is a Monitor server and its token may add a runner.
    var canSetUp: Bool {
        guard let bot = CSCloud.shared.bot else { return false }
        if bot.securityIsHere { return CSDesk.shared.security != nil }
        return bot.selected?.mode == .monitorbot && (CSMacSecurityBrief.shared.scopes.contains("admin") || bot.permits("admin"))
    }

    /// Adds this Mac to Monitor, writes the runner file with the chosen repositories, and keeps the runner at work.
    func setUp(repositories: [URL]) async {
        await work("Setting up the runner") {
            guard let bot = CSCloud.shared.bot, let address = bot.securityAddress, let client = await bot.securityClient else { throw Failure(errorDescription: "Turn on Security first.") }
            let made = try await client.addRunner(String((Host.current().localizedName ?? "Mac").prefix(60)))
            // The token goes through a pipe, so no other program can read it from the list of processes.
            do { _ = try await self.call(["runner", "init", "--url", address, "--token-stdin"], input: made.token) }
            catch { try? await client.deleteRunner(made.id); throw error }
            var missed: [String] = []
            for folder in repositories { do { _ = try await self.call(["runner", "add", folder.path]) } catch { missed.append("\(folder.lastPathComponent): \(error.localizedDescription)") } }
            _ = try await self.call(["runner", "service", "install"])
            if !missed.isEmpty { throw Failure(errorDescription: "This Mac is a runner now. Not added: " + missed.joined(separator: " ")) }
        }
    }
    /// Looks at a server over SSH now, and every 15 minutes from then on. Returns the reason when that does not work.
    func watch(server name: String, ssh: String) async -> String? {
        if runner == nil { await check() }
        guard case .ready = node else { return "This needs Node.js 20 or later. Get it from nodejs.org." }
        guard let address = CSCloud.shared.bot?.securityAddress else { return "Turn on Security first." }
        if runner?.configured != true { await setUp(repositories: []); if let problem { return problem } }
        func plain(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        guard plain(runner?.url) == plain(address) else { return "The runner of this Mac works for \(plain(runner?.url)). Change \(Self.short(runner?.file ?? "")) to use it here." }
        await work("Looking at \(name)") { _ = try await self.call(["runner", "add-server", name, ssh]) }
        guard problem == nil else { return problem }
        // A service that was just installed needs a few seconds before its process is there.
        for _ in 0..<8 where runner?.isAtWork != true { try? await Task.sleep(for: .seconds(1)); await readRunner() }
        if runner?.isAtWork != true { await start() }
        // The first report shows in the list a moment later.
        for _ in 0..<15 { if let list = try? await CSCloud.shared.bot?.securityClient?.workServers(), list.contains(where: { $0.name == name }) { break }; try? await Task.sleep(for: .seconds(1)) }
        return problem
    }
    func add(repositories: [URL]) async {
        await work("Adding") { for folder in repositories { _ = try await self.call(["runner", "add", folder.path]) } }
    }
    func start() async { await work("Starting the runner") { _ = try await self.call(["runner", "service", "install"]) } }
    func stop() async { await work("Stopping the runner") { _ = try await self.call(["runner", "service", "remove"]) } }

    private func work(_ words: String, _ job: () async throws -> Void) async {
        guard doing == nil else { return }
        doing = words; problem = nil
        do { try await job() } catch { problem = error.localizedDescription }
        // The service needs a moment until its process is there.
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        await readRunner()
        CSMacSecurityBrief.shared.nudge()
        doing = nil
    }

    // MARK: Processes

    struct Failure: LocalizedError { let errorDescription: String? }

    /// Runs `cstate` for another part of the app. It looks for Node first, when nobody did that yet.
    /// `connect` and `disconnect`. Without Node.js the bundled monitor does the same work and prints the same JSON.
    func connections(_ arguments: [String]) async throws -> String {
        if node == .unknown { await check() }
        if case .ready = node { return try await call(arguments) }
        guard let monitor = CSDesk.program else { throw Failure(errorDescription: "This build of cState has no monitor program.") }
        return try await start(monitor, arguments)
    }
    func cli(_ arguments: [String], okCodes: Set<Int32> = [0]) async throws -> String {
        if node == .unknown { await check() }
        return try await call(arguments, okCodes: okCodes)
    }
    private func call(_ arguments: [String], input: String = "", okCodes: Set<Int32> = [0]) async throws -> String {
        guard case .ready(let node) = node, let entry else { throw Failure(errorDescription: "The cstate command needs Node.js 20 or later.") }
        return try await start(node, [entry] + arguments, input: input, okCodes: okCodes)
    }
    private func start(_ program: String, _ arguments: [String], input: String = "", okCodes: Set<Int32> = [0]) async throws -> String {
        var environment = ProcessInfo.processInfo.environment
        if !path.isEmpty { environment["PATH"] = path }
        environment["NO_COLOR"] = "1"
        let surroundings = environment
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), out = Pipe(), wrong = Pipe(), into = Pipe()
                process.executableURL = URL(fileURLWithPath: program); process.arguments = arguments; process.environment = surroundings
                process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                process.standardOutput = out; process.standardError = wrong; process.standardInput = into
                do { try process.run() } catch { done.resume(throwing: error); return }
                into.fileHandleForWriting.write(Data(input.utf8)); try? into.fileHandleForWriting.close()
                // Both pipes are read at the same time, or a full one would stop the program.
                var errors = Data(); let group = DispatchGroup()
                DispatchQueue.global().async(group: group) { errors = wrong.fileHandleForReading.readDataToEndOfFile() }
                let answer = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                group.wait(); process.waitUntilExit()
                if okCodes.contains(process.terminationStatus) { done.resume(returning: answer); return }
                let last = String(decoding: errors, as: UTF8.self).split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                done.resume(throwing: Failure(errorDescription: last.map { $0.hasPrefix("Error: ") ? String($0.dropFirst(7)) : String($0) } ?? "cState did not do it: \(arguments.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: " "))"))
            }
        }
    }
}

/// The runner of this Mac and the command in Terminal, on the Automation tab.
struct CStateRunnerSection: View {
    @ObservedObject private var command = CStateCommand.shared
    // The permission to add a runner comes with the overview of Security.
    @ObservedObject private var brief = CSMacSecurityBrief.shared

    var body: some View {
        if command.isBundled {
            CSMacSection("Runner").padding(.top, 6)
            CSMacGrid {
                row { runner }
                if let runner = command.runner, runner.configured {
                    row { item("Repositories", repositories(runner), icon: "folder") { Button { choose { await command.add(repositories: $0) } } label: { Text("Add…") }.csButton() } }
                    row { item("What the runner may do", "Agents, repositories, commands and limits", icon: "sliders-horizontal") { Button { NSWorkspace.shared.open(URL(fileURLWithPath: runner.file)) } label: { Text("Open file") }.csButton() } }
                }
                row { terminal }
            }
            .disabled(command.doing != nil)
            .task { await command.check() }
            if let problem = command.problem {
                Text(problem).csFont(.callout).foregroundStyle(CSTone.red.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 8)
            }
        }
    }

    private func row<Row: View>(@ViewBuilder _ content: () -> Row) -> some View { VStack(spacing: 0) { CSMacLine(); content() } }
    private func item<Trail: View>(_ title: String, _ note: String, icon: String, @ViewBuilder trail: () -> Trail) -> some View {
        CSMacItem(title: title, note: note, lead: { CSIcon(icon, size: 20).foregroundStyle(CSMac.icon) }, trail: trail)
    }

    @ViewBuilder private var runner: some View {
        if let doing = command.doing {
            item(doing + "…", "This takes a few seconds", icon: "robot") { ProgressView().controlSize(.small) }
        } else {
            switch command.node {
            case .unknown: item("Runner", "Looking for Node.js…", icon: "robot") { EmptyView() }
            case .missing: item("Node.js is missing", "The runner needs Node.js 20 or later", icon: "robot") { getNode }
            case .old(let version): item("Node.js is too old", "The runner needs Node.js 20 or later. This Mac has \(version).", icon: "robot") { getNode }
            case .ready:
                if let runner = command.runner, runner.configured {
                    let agents = (runner.agents ?? []).map(\.name).joined(separator: ", ")
                    item(runner.isAtWork ? "The runner is at work" : "The runner is stopped", agents.isEmpty ? "No agent found. Install opencode, Claude Code or Codex." : agents, icon: "robot") {
                        if runner.isAtWork { Button { Task { await command.stop() } } label: { Text("Stop") }.csButton() }
                        else { Button { Task { await command.start() } } label: { Text("Start") }.csButton() }
                    }
                } else {
                    item("No runner on this Mac", command.canSetUp ? "It starts agents and updates here when Monitor asks for them" : "Turn on Security first", icon: "robot") {
                        Button { choose { await command.setUp(repositories: $0) } } label: { Text("Set up…") }.csButton().disabled(!command.canSetUp || command.runner == nil)
                    }
                }
            }
        }
    }
    private var getNode: some View { Button { if let url = URL(string: "https://nodejs.org/") { NSWorkspace.shared.open(url) } } label: { Text("Get Node.js") }.csButton() }

    @ViewBuilder private var terminal: some View {
        switch command.link {
        case .mine(let file): item("cstate in Terminal", CStateCommand.short(file), icon: "terminal-window") { Button { Task { await command.uninstall() } } label: { Text("Remove") }.csButton() }
        case .other(let file): item("cstate in Terminal", "Another copy is at \(CStateCommand.short(file))", icon: "terminal-window") { EmptyView() }
        case .none: item("cstate in Terminal", "Use the cstate command in Terminal, scripts and agents", icon: "terminal-window") { Button { Task { await command.install() } } label: { Text("Install") }.csButton() }
        }
    }

    private func repositories(_ runner: CStateCommand.Runner) -> String {
        let names = (runner.repos ?? []).map { "\($0.name) (\($0.deliver == "push" ? "commits" : $0.deliver == "pr" ? "pull requests" : "shows changes"))" }
        return names.isEmpty ? "None yet" : names.joined(separator: ", ")
    }
    private func choose(_ then: @escaping ([URL]) async -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true; panel.prompt = "Choose"
        panel.message = "Choose the git repositories that agents may change. They work in a fresh copy and open pull requests."
        if panel.runModal() == .OK { let folders = panel.urls; Task { await then(folders) } }
    }
}
#endif

#if !APP_STORE
/// Looks if this Mac does work for Monitor: the server, a worker, or the runner that Monitor gives work to.
final class MonitorProcessWatch {
    private let processes = AgentProcessWatch()
    /// Nil when macOS gives no list.
    func isRunning() -> Bool? { processes.counts(1, excluding: getpid()) { Self.matches($0) ? 0 : nil }.map { $0[0] > 0 } }

    /// `line` is the process number and the command. Only a JavaScript program counts, so an editor with one of these files open does not.
    static func matches(_ line: String) -> Bool {
        let words = line.split(separator: " ").dropFirst().map { $0.lowercased() }
        guard let program = words.first?.split(separator: "/").last, ["node", "bun", "deno"].contains(String(program)) else { return false }
        for (index, word) in words.enumerated().dropFirst() {
            let next = index + 1 < words.count ? words[index + 1] : ""
            if word.hasSuffix("/monitorbot/index.js") || word.hasSuffix("/monitorbot/worker.js") { return true }
            if word.hasSuffix("monitorbot.mjs") || word.hasSuffix("/monitorbot") { return ["start", "worker"].contains(next) }
            if word.hasSuffix("cstate.js") || word.hasSuffix("/cstate") { return next == "runner" && index + 2 < words.count && words[index + 2] == "start" }
        }
        return false
    }
}
#endif
