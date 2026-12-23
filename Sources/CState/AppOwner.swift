import AppKit
import Darwin

/// The app that a process works for. Power and Network share it, so both name and group the apps in the same way.
struct AppOwner: Hashable, Identifiable {
    let id: String
    let name: String
    /// The app to take the icon from.
    var bundle: String? = nil
    /// The coding agent to take the logo from.
    var agent: String? = nil
    static let macOS = AppOwner(id: "macos", name: "macOS")

    /// The symbol of an owner without an app icon and without a logo.
    var icon: String { id == "macos" ? "laptop" : id == "simulator" ? "device-mobile" : "terminal-window" }
}

/// Finds the owner of each process and remembers it. One queue uses one copy.
final class AppOwners: @unchecked Sendable {
    private var known: [pid_t: (owner: AppOwner, name: String?, at: Date)] = [:]

    /// `name` is what another tool calls the process. It counts when macOS does not tell its path, as in the App Store version.
    func owner(_ pid: pid_t, name: String? = nil) -> AppOwner {
        // Another name means another program with the same number.
        if let old = known[pid], name == nil || old.name == nil || old.name!.prefix(14) == name!.prefix(14) { return old.owner }
        let owner = Self.path(pid).map { Self.owner(pid, path: $0) } ?? name.map { Self.owner(pid, name: $0) } ?? .macOS
        known[pid] = (owner, name, Date())
        return owner
    }
    /// A process that is new can have the number of an old one.
    func forget(_ pid: pid_t) { known[pid] = nil }
    /// A process that ended a moment ago can still have bytes to come.
    func keep(_ isAlive: (pid_t) -> Bool) { let now = Date(); known = known.filter { isAlive($0.key) || now.timeIntervalSince($0.value.at) < 10 } }

    static let agents = ["claude": (id: "claude-code", name: "Claude Code"), "codex": (id: "codex", name: "Codex"), "opencode": (id: "opencode", name: "OpenCode"), "amp": (id: "amp", name: "Amp"), "goose": (id: "goose", name: "Goose")]

    static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }
    private static func parent(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_ppid > 1 else { return nil }
        return pid_t(info.pbsi_ppid)
    }

    /// The helpers of an app count for the app around them, and the small services of macOS count as one.
    private static func owner(_ pid: pid_t, path: String) -> AppOwner {
        let name = (path as NSString).lastPathComponent
        if path.contains("/CoreSimulator/") || path.contains(".simruntime/") { return AppOwner(id: "simulator", name: "iOS Simulator") }
        if let agent = agent(name) { return agent }
        // Python comes inside an app of its own, also the one in Xcode. It is a tool like node.
        let isTool = path.contains("/Python.framework/") || path.contains("/Python3.framework/")
        // The parts of macOS that look like an app, such as identityservicesd.app.
        if path.hasPrefix("/System/Library/"), !["Finder", "Dock", "Siri"].contains(name) { return name.hasPrefix("com.apple.WebKit") ? responsible(pid) ?? AppOwner(id: "webkit", name: "Web pages in apps") : .macOS }
        if !isTool, let app = app(path) ?? self.extension(name) { return app }
        if name.hasPrefix("com.apple.WebKit") { return responsible(pid) ?? AppOwner(id: "webkit", name: "Web pages in apps") }
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"].contains(where: path.hasPrefix) { return .macOS }
        // A tool that an agent starts, such as curl, does the work of that agent.
        var step = pid
        for _ in 0..<12 {
            guard let up = parent(step), let path = Self.path(up) else { break }
            if let agent = agent((path as NSString).lastPathComponent) { return agent }
            step = up
        }
        return AppOwner(id: name, name: name)
    }
    /// A system extension runs outside of its app. Its name starts with the name of the app, such as io.tailscale.ipn.macsys.network-extension.
    private static func `extension`(_ name: String) -> AppOwner? {
        var parts = name.split(separator: ".")
        guard parts.count > 2, parts.count < 10, !name.hasPrefix("com.apple.") else { return nil }
        while parts.count > 2 {
            parts.removeLast()
            if let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: "."))?.path { return app(path + "/") }
        }
        return nil
    }
    private static func agent(_ name: String) -> AppOwner? { agents[name].map { AppOwner(id: $0.id, name: $0.name, agent: $0.id) } }
    private static func app(_ path: String) -> AppOwner? {
        guard let end = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<end.lowerBound]) + ".app"
        // Two copies of one app count as one.
        let name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
        return AppOwner(id: name, name: name, bundle: bundle)
    }

    /// Without a path, only the apps with a window have a full name. Other tools cut the name of a process at 16 signs.
    private static func owner(_ pid: pid_t, name: String) -> AppOwner {
        if let agent = agent(name) { return agent }
        if let path = NSRunningApplication(processIdentifier: pid)?.bundleURL?.path, let app = app(path + "/") { return app }
        if name.hasPrefix("com.apple.WebKi") { return AppOwner(id: "webkit", name: "Web pages in apps") }
        let running = NSWorkspace.shared.runningApplications
        if name.count > 10, name.split(separator: ".").count > 2, let path = running.first(where: { $0.bundleIdentifier?.hasPrefix(name) ?? false })?.bundleURL?.path, let app = app(path + "/") { return app }
        let around = running.compactMap { $0.bundleURL?.path }.compactMap { app($0 + "/") }
            .filter { $0.name.count > 3 && name.hasPrefix($0.name.prefix(15)) }.max { $0.name.count < $1.name.count }
        if let around { return around }
        return services.contains(name) || name.hasPrefix("com.apple.") ? .macOS : AppOwner(id: name, name: name)
    }
    private static let services: Set<String> = ["launchd", "apsd", "mDNSResponder", "nsurlsessiond", "cloudd", "rapportd", "trustd", "airportd", "configd", "identityservice", "identityservicesd", "ControlCenter", "sharingd", "symptomsd", "netbiosd", "timed",
                                                "syspolicyd", "nesessionmanage", "nesessionmanager", "neagent", "replicatord", "remoted", "remotepairingd", "remotepairingde", "searchpartyd", "locationd", "geod", "parsecd", "assistantd", "bird", "WirelessRadioMa", "SubmitDiagInfo", "kernel_task",
                                                "softwareupdated", "mobileassetd", "appstoreagent", "akd", "accountsd", "helpd", "networkservicepr", "networkserviceproxy", "UserEventAgent", "sshd", "systemstats", "triald", "weatherd", "newsd", "photolibraryd", "imagent", "callservicesd"]

    #if APP_STORE
    private static func responsible(_ pid: pid_t) -> AppOwner? { nil }
    #else
    /// macOS runs the web pages of an app in processes of its own, and knows the app that asked for them.
    private static let ask: (@convention(c) (pid_t) -> pid_t)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }
    private static func responsible(_ pid: pid_t) -> AppOwner? {
        guard let app = ask?(pid), app > 1, app != pid, let path = path(app) else { return nil }
        return Self.app(path)
    }
    #endif
}
