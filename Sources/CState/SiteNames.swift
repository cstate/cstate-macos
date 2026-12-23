#if !APP_STORE
import AppKit
@preconcurrency import NetworkExtension
import Security
import SystemExtensions

/// Site names for the Network page. They come from an extension that the person turns on, because macOS gives them to no normal app.
final class SiteNames: NSObject, ObservableObject, @unchecked Sendable {
    enum State: Equatable { case off, starting, needsApproval, on, failed(String) }
    static let shared = SiteNames()
    /// Changes on the main queue only.
    @Published private(set) var state = State.off
    /// False in a copy that Apple did not allow to install the extension. Such a copy does not offer it.
    let isAvailable: Bool = {
        guard let task = SecTaskCreateFromSelf(nil), SecTaskCopyValueForEntitlement(task, "com.apple.developer.system-extension.install" as CFString, nil) as? Bool == true else { return false }
        return FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions/\(SiteNameLink.filter).systemextension").path)
    }()

    private struct Place: Hashable { let pid: pid_t, address: NetworkAddress, port: UInt16, localPort: UInt16 }
    private let lock = NSLock()
    private var names: [Place: String] = [:]
    private var last = 0
    private var link: NSXPCConnection?
    private var loop: Timer?
    private var isWanted = false

    /// Runs on the queue of the readers.
    func name(_ tuple: NetworkTuple) -> String? {
        guard let remote = tuple.remote else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard !names.isEmpty else { return nil }
        // Some connections get their own port only after the extension saw them.
        return names[Place(pid: tuple.pid, address: remote, port: tuple.port, localPort: tuple.localPort)] ?? names[Place(pid: tuple.pid, address: remote, port: tuple.port, localPort: 0)]
    }

    // MARK: On and off

    @MainActor func check() {
        guard isAvailable else { return }
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.state == .off || self.state == .on else { return }
                self.set(manager.isEnabled && manager.providerConfiguration != nil ? .on : .off)
            }
        }
    }
    @MainActor func turnOn() {
        guard isAvailable, state != .starting, state != .on else { return }
        set(.starting)
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: SiteNameLink.filter, queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }
    /// Turns the filter off and asks macOS to remove the extension.
    @MainActor func turnOff() {
        lock.lock(); names = [:]; last = 0; lock.unlock()
        set(.off)
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { _ in
            manager.isEnabled = false
            manager.saveToPreferences { _ in
                manager.removeFromPreferences { _ in }
                OSSystemExtensionManager.shared.submitRequest(.deactivationRequest(forExtensionWithIdentifier: SiteNameLink.filter, queue: .main))
            }
        }
    }
    private func startFilter() {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] error in
            if let error { return DispatchQueue.main.async { self?.set(.failed(error.localizedDescription)) } }
            let settings = NEFilterProviderConfiguration()
            settings.filterSockets = true; settings.filterPackets = false
            manager.providerConfiguration = settings; manager.localizedDescription = "cState site names"; manager.isEnabled = true
            manager.saveToPreferences { error in DispatchQueue.main.async { self?.set(error.map { .failed($0.localizedDescription) } ?? .on) } }
        }
    }
    private func set(_ new: State) {
        if state != new { state = new }
        settle()
    }

    // MARK: Names

    /// cState asks for names only while the page reads.
    @MainActor func follow(_ wanted: Bool) {
        if wanted, !isWanted { check() }
        isWanted = wanted; settle()
    }
    private func settle() {
        guard isWanted, state == .on else {
            loop?.invalidate(); loop = nil; link?.invalidate(); link = nil
            lock.lock(); names = [:]; last = 0; lock.unlock()
            return
        }
        guard loop == nil else { return }
        ask()
        loop = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.ask() }
        loop?.tolerance = 0.5
    }
    private func ask() {
        if link == nil {
            let new = NSXPCConnection(machServiceName: SiteNameLink.service, options: [])
            new.remoteObjectInterface = NSXPCInterface(with: SiteNameService.self)
            new.setCodeSigningRequirement(SiteNameLink.requirement(SiteNameLink.filter))
            let drop: () -> Void = { [weak self, weak new] in DispatchQueue.main.async { if let self, self.link === new { self.link = nil } } }
            new.invalidationHandler = drop; new.interruptionHandler = drop
            new.resume(); link = new
        }
        lock.lock(); let after = last; lock.unlock()
        (link?.remoteObjectProxyWithErrorHandler { _ in } as? SiteNameService)?.names(after: after) { [weak self] data in
            guard let self, let new = try? JSONDecoder().decode([SiteNameRecord].self, from: data), !new.isEmpty else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            for record in new {
                guard let address = NetworkAddress(Substring(record.address)) else { continue }
                self.names[Place(pid: record.pid, address: address, port: record.port, localPort: record.localPort)] = record.host
                self.last = record.number
            }
            if self.names.count > 10_000 { self.names = [:] }
        }
    }
}

extension SiteNames: OSSystemExtensionRequestDelegate {
    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension old: OSSystemExtensionProperties, withExtension new: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) { set(.needsApproval) }
    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        // The answer to a removal comes here too.
        guard state == .starting || state == .needsApproval else { return }
        result == .completed ? startFilter() : set(.failed("macOS starts it after a restart of this Mac."))
    }
    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        guard state == .starting || state == .needsApproval else { return }
        set(.failed(error.localizedDescription))
    }
}
#endif
