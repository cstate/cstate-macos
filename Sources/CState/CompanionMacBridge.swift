import AppKit
import CloudKit
import Combine
import Foundation
import OSLog

enum CompanionSyncState: String, Equatable {
    case idle
    /// The person turned iCloud off for this Mac.
    case off
    case syncing
    case unavailable
    case succeeded
    case failed
}

struct CompanionSyncDiagnostics: Equatable {
    var state: CompanionSyncState = .idle
    var lastSuccessAt: Date?
    var lastFailureAt: Date?
    var lastError: String?
    var lastWarning: String?
    var consecutiveFailures = 0
    var publishedStatusCount = 0
    var publishedHistoryCount = 0
    var processedCommandCount = 0
    var lastCommandAt: Date?
    var processedContextTransferCount = 0
    var stalledSyncRecoveryCount = 0
}

/// Polls the user's private CloudKit database while the Mac is awake. The
/// bridge is intentionally pull-based: a sleeping Mac cannot receive a push
/// command, and a stale status is safer than pretending that a command ran.
@MainActor
final class CompanionMacBridge {
    typealias StatusProvider = () -> CompanionMacStatus
    typealias HistoryProvider = () -> CompanionHistorySnapshot
    typealias CommandHandler = (CompanionRemoteCommand) async -> CompanionRemoteResult
    typealias ContextTransferHandler = (
        CompanionContextTransfer,
        URL
    ) -> CompanionContextTransferResult

    private static let logger = Logger(
        subsystem: "com.uncascade.cstate.macos",
        category: "companion-sync"
    )
    private static let commandLedgerKey = "companion.command-ledger"
    private static let commandLedgerRetention: TimeInterval = 24 * 60 * 60
    private static let historyBuildInterval: TimeInterval = 5 * 60
    private static let commandCleanupInterval: TimeInterval = 6 * 60 * 60
    /// While the person uses the iPhone with this Mac, a tap must work at once.
    static let commandPollInterval: TimeInterval = 3
    /// The rest of the day. Each question is a request to iCloud, and most days have no command at all.
    static let quietPollInterval: TimeInterval = 10
    private static let quietTransferInterval: TimeInterval = 30
    /// How long after a command or a file the quick poll goes on.
    private static let activeWindow: TimeInterval = 3 * 60
    private static let fullSyncInterval: TimeInterval = 15

    private let cloud: CompanionCloudStoring
    private let statusProvider: StatusProvider
    private let historyProvider: HistoryProvider
    private let commandHandler: CommandHandler
    private let contextTransferHandler: ContextTransferHandler
    private let defaults: UserDefaults
    private let statusHeartbeatInterval: TimeInterval
    private let historyHeartbeatInterval: TimeInterval
    private let stalledSyncInterval: TimeInterval
    private var timer: Timer?
    private var commandTimer: Timer?
    private var syncTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    private var statusPublishTask: Task<Void, Never>?
    private var commandLedger: [String: CommandLedgerEntry]
    private var lastStatusFingerprint: Data?
    private var lastHistoryFingerprint: Data?
    private var lastStatusPublishedAt: Date?
    private var lastHistoryPublishedAt: Date?
    private var cachedHistory: CompanionHistorySnapshot?
    private var lastHistoryBuiltAt: Date?
    private var lastRemoteCleanupAt: Date?
    private var lastSyncStartedAt: Date?
    private var lastCommandPollStartedAt: Date?
    private var lastTransferPollAt: Date?
    /// The last command or file from an iPhone.
    private var lastPhoneActivityAt: Date?
    private var isPhoneActive: Bool { lastPhoneActivityAt.map { Date().timeIntervalSince($0) < Self.activeWindow } ?? false }
    private var lastFullSyncStartedAt: Date?
    private var syncGeneration: UInt64 = 0
    private let deviceIDValue: String
    // The link through cState Cloud, used while this Mac is signed in to a cState account.
    private var relayTimer: Timer?
    private var relayTask: Task<Void, Never>?
    private var lastRelayFingerprint: Data?
    private var lastRelayPublishedAt: Date?
    private var relayHistoryFingerprint: Data?
    private var relayHistorySentAt: Date?
    /// The iPhones' Live Activities that show this Mac, as Cloud counted them on the last send.
    private var relayActivities = 0
    private var relayActivitySentAt: Date?
    private var relayActivityWork: String?
    static let relayInterval: TimeInterval = 4
    private var lastRelayTickAt: Date?
    private var lastRelayBuiltAt: Date?
    /// The part of the last status that says what agents do. It is large and changes only with a refresh of the agents.
    private var contentKey: (at: Date, data: Data)?

    /// The iCloud switch in This Mac. On by default. The link through cState Cloud does not follow it.
    static let iCloudKey = "csMacICloudV1"
    /// True after the switch went off, until the records of this Mac are gone from iCloud. A Mac without a network tries again later.
    static let iCloudRemovalKey = "csMacICloudRemovalV1"
    private var iCloudOn: Bool { defaults.object(forKey: Self.iCloudKey) as? Bool ?? true }
    private var wasICloudOn = true
    private var iCloudObserver: AnyCancellable?
    private var removalTask: Task<Void, Never>?
    private var lastRemovalAt: Date?
    // The direct link to the person's own devices, and the sealed items on their computers.
    private var directTask: Task<Void, Never>?
    private var sleepObserver: AnyCancellable?
    private var meshStatusSentAt = Date.distantPast
    private var takenFiles: Set<UUID> = []

    /// Work that ends the connection, such as a shutdown. It starts when the answer is on its way to the phone.
    private var afterAnswer: (@MainActor () -> Void)?
    func afterAnswer(_ work: @escaping @MainActor () -> Void) {
        afterAnswer = work
        // An answer that cannot leave does not hold it up.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            self?.answered()
        }
    }
    private func answered() {
        guard let work = afterAnswer else { return }
        afterAnswer = nil
        work()
    }

    private(set) var diagnostics = CompanionSyncDiagnostics() {
        didSet { if diagnostics != oldValue { onDiagnosticsChange?(diagnostics) } }
    }
    var onDiagnosticsChange: ((CompanionSyncDiagnostics) -> Void)?

    var deviceID: String { deviceIDValue }


    init(
        cloud: CompanionCloudStoring = CompanionCloudStore(),
        deviceID: String = CompanionMachineFingerprint.deviceID(),
        statusProvider: @escaping StatusProvider,
        historyProvider: @escaping HistoryProvider,
        commandHandler: @escaping CommandHandler,
        contextTransferHandler: @escaping ContextTransferHandler = { transfer, _ in
            CompanionContextTransferResult(
                transferID: transfer.id,
                accepted: false,
                deliveredAt: Date(),
                message: "The Inbox of this Mac is unavailable."
            )
        },
        defaults: UserDefaults = .standard,
        statusHeartbeatInterval: TimeInterval = 60,
        historyHeartbeatInterval: TimeInterval? = nil,
        stalledSyncInterval: TimeInterval = 2 * 60
    ) {
        self.cloud = cloud
        self.deviceIDValue = deviceID
        self.statusProvider = statusProvider
        self.historyProvider = historyProvider
        self.commandHandler = commandHandler
        self.contextTransferHandler = contextTransferHandler
        self.defaults = defaults
        self.statusHeartbeatInterval = statusHeartbeatInterval
        self.historyHeartbeatInterval = historyHeartbeatInterval ?? statusHeartbeatInterval * 5
        self.stalledSyncInterval = stalledSyncInterval
        self.commandLedger = Self.loadLedger(from: defaults)
        wasICloudOn = iCloudOn
        if !wasICloudOn { diagnostics.state = .off }
    }

    func start() {
        guard timer == nil, commandTimer == nil else { return }
        timer = Timer.scheduledTimer(
            withTimeInterval: Self.fullSyncInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.synchronize()
            }
        }
        timer?.tolerance = 3
        scheduleCommandPoll()
        relayTimer = Timer.scheduledTimer(withTimeInterval: Self.relayInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.relayTick() }
        }
        relayTimer?.tolerance = 1.5
        directTask = Task { @MainActor [weak self] in await self?.serveDirect() }
        sleepObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in Task { @MainActor in await self?.leaveStatus(always: true) } }
        iCloudObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.followICloudSwitch() } }
        synchronize(force: true)
    }

    /// One timer at a time, so a quiet Mac does not wake every 3 seconds.
    private func scheduleCommandPoll() {
        commandTimer?.invalidate()
        let interval = isPhoneActive ? Self.commandPollInterval : Self.quietPollInterval
        commandTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.commandTimer != nil else { return }
                self.pollCommands()
                self.scheduleCommandPoll()
            }
        }
        commandTimer?.tolerance = interval / 6
    }

    /// An iPhone sent something, so more can follow soon.
    private func phoneWasActive() {
        let wasActive = isPhoneActive
        lastPhoneActivityAt = Date()
        if !wasActive, commandTimer != nil { scheduleCommandPoll() }
    }

    // MARK: iCloud switch

    private func followICloudSwitch() {
        let on = iCloudOn
        guard on != wasICloudOn else { return }
        wasICloudOn = on
        diagnostics.lastError = nil
        diagnostics.lastWarning = nil
        if on {
            defaults.set(false, forKey: Self.iCloudRemovalKey)
            diagnostics.state = .idle
            // A removal that still runs could delete the new status, so the first report waits for it.
            let removal = removalTask
            removal?.cancel()
            Task { @MainActor [weak self] in
                await removal?.value
                self?.synchronize(force: true)
            }
        } else {
            defaults.set(true, forKey: Self.iCloudRemovalKey)
            diagnostics.state = .off
            lastRemovalAt = nil
            removeFromICloud()
        }
    }

    /// Takes the status, history and waiting commands of this Mac out of iCloud, once after the switch went off.
    private func removeFromICloud(now: Date = Date()) {
        guard !iCloudOn, defaults.bool(forKey: Self.iCloudRemovalKey), removalTask == nil,
              now.timeIntervalSince(lastRemovalAt ?? .distantPast) >= 60 else { return }
        lastRemovalAt = now
        // A send that still runs could write the status again after the removal.
        let running = [syncTask, commandTask, statusPublishTask].compactMap { $0 }
        syncGeneration &+= 1
        running.forEach { $0.cancel() }
        syncTask = nil
        removalTask = Task { @MainActor [weak self] in
            for task in running { await task.value }
            guard let self else { return }
            defer { self.removalTask = nil }
            do {
                // The removal also deletes files that wait for this Mac, so they arrive first.
                _ = try await self.processPendingContextTransfers()
                try Task.checkCancellation()
                try await self.cloud.deleteDeviceData(for: self.deviceIDValue)
                guard !Task.isCancelled, !self.iCloudOn else { return }
                self.defaults.set(false, forKey: Self.iCloudRemovalKey)
            } catch {
                guard !Task.isCancelled else { return }
                Self.logger.error("The removal from iCloud failed: \(Self.redactedError(error), privacy: .public)")
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        commandTimer?.invalidate()
        commandTimer = nil
        syncGeneration &+= 1
        syncTask?.cancel()
        syncTask = nil
        commandTask?.cancel()
        commandTask = nil
        statusPublishTask?.cancel()
        statusPublishTask = nil
        relayTimer?.invalidate()
        relayTimer = nil
        relayTask?.cancel()
        relayTask = nil
        iCloudObserver = nil
        removalTask?.cancel()
        sleepObserver = nil
        if directTask != nil { Task { @MainActor in _ = try? await CSLink.send(CSLocation.hereID, "DELETE", "v1/mac") } }
        directTask?.cancel()
        directTask = nil
    }

    // MARK: Direct link and mesh

    /// The person's iPhone can ask this Mac itself, without iCloud or cState Cloud. The program `cstate-monitor` carries
    /// the connection, which is encrypted from end to end. Here the app hands it the status and takes what the iPhone asks.
    private func serveDirect() async {
        var open = false, historySentAt = Date.distantPast, inboxAt = Date.distantPast
        while !Task.isCancelled {
            let usable = CSDirect.available && CSEngine.isUsed
            // The person turned it off: the program forgets the status, the history and the files.
            if open, !usable || !CSLink.directOn {
                _ = try? await CSLink.send(CSLocation.hereID, "DELETE", "v1/mac")
                open = false
                historySentAt = .distantPast
            }
            guard usable, CSLink.directOn || CSLink.meshOn else { try? await Task.sleep(for: .seconds(10)); continue }
            if CSLink.meshOn {
                _ = await CSMesh.key()
                try? await CSMesh.takeKey(from: CSLocation.hereID)
                await leaveStatus()
                if Date().timeIntervalSince(inboxAt) >= 60 { inboxAt = Date(); await takeWaitingFiles() }
            }
            guard CSLink.directOn else { try? await Task.sleep(for: .seconds(20)); continue }
            do {
                open = true
                let data = try await CSLink.send(CSLocation.hereID, "GET", "v1/mac/work?wait=20", timeout: 40)
                guard let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CSDirectError("The program answered with something else.") }
                if answer["fresh"] as? Bool == true {
                    let now = Date()
                    try await CSLink.send(CSLocation.hereID, "PUT", "v1/mac/status", json: CompanionJSON.encoder.encode(statusProvider().refreshingLastSeen(at: now)))
                    if now.timeIntervalSince(historySentAt) >= 300 {
                        try await CSLink.send(CSLocation.hereID, "PUT", "v1/mac/history", json: CompanionJSON.encoder.encode(historyProvider()), timeout: 30)
                        historySentAt = now
                    }
                }
                for work in answer["work"] as? [[String: Any]] ?? [] {
                    // A shortcut can take a minute. The other requests do not wait for it.
                    if work["kind"] as? String == "action" { Task { await run(directAction: work) } } else { await run(directWork: work) }
                }
            } catch {
                // The program is older, or it starts again.
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func run(directAction work: [String: Any]) async {
        guard let id = work["id"] as? String, let fields = work["data"] as? [String: Any] else { return }
        phoneWasActive()
        #if APP_STORE
        let answer = Data(#"{"error":"This cState cannot do this. Install the version from cstate.app on the Mac."}"#.utf8)
        #else
        let answer = await CStateRemoteWork.run(fields)
        #endif
        _ = try? await CSLink.send(CSLocation.hereID, "PUT", "v1/mac/work/\(id)", json: answer, timeout: 30)
    }

    private func run(directWork work: [String: Any]) async {
        guard let id = work["id"] as? String, let kind = work["kind"] as? String, let fields = work["data"] as? [String: Any] else { return }
        func read<Value: Decodable>(_ type: Value.Type, _ object: Any) -> Value? {
            (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? CompanionJSON.decoder.decode(type, from: $0) }
        }
        var answer: Data?
        if kind == "command", let command = read(CompanionRemoteCommand.self, fields), command.targetDeviceID == deviceIDValue {
            phoneWasActive()
            let result: CompanionRemoteResult
            if Date() >= command.expiresAt {
                result = CompanionRemoteResult(commandID: command.id, accepted: false, executed: false, completedAt: Date(), message: "This command arrived too late. cState did not run it.")
            } else {
                result = await once(command) { $0.status = statusProvider().refreshingLastSeen(at: $0.completedAt) }
                diagnostics.processedCommandCount += 1
                diagnostics.lastCommandAt = Date()
                relayStatusChanged()
            }
            answer = try? CompanionJSON.encoder.encode(result)
        } else if kind == "file", let fileID = fields["file"] as? String, let transfer = fields["transfer"].flatMap({ read(CompanionContextTransfer.self, $0) }), transfer.targetDeviceID == deviceIDValue {
            phoneWasActive()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-direct-\(transfer.id.uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            do {
                try await CSLink.download(fileID, from: CSLocation.hereID, to: file)
                answer = try? CompanionJSON.encoder.encode(receive(transfer, file: file))
            } catch { Self.logger.error("A direct file did not arrive: \(error.localizedDescription, privacy: .public)") }
            _ = try? await CSLink.send(CSLocation.hereID, "DELETE", "v1/mac/files/\(fileID)")
        }
        guard let answer else { return }
        _ = try? await CSLink.send(CSLocation.hereID, "PUT", "v1/mac/work/\(id)", json: answer, timeout: 30)
        guard kind == "command", afterAnswer != nil else { return }
        // The program has the answer now. The phone asks it for the answer in the next moment.
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        answered()
    }

    private func receive(_ transfer: CompanionContextTransfer, file: URL) -> CompanionContextTransferResult {
        if transfer.isExpired { return CompanionContextTransferResult(transferID: transfer.id, accepted: false, deliveredAt: Date(), message: "This context item expired before delivery.") }
        diagnostics.processedContextTransferCount += 1
        return contextTransferHandler(transfer, file)
    }

    /// A sealed copy of the status on the person's other computers, for the iPhone while this Mac sleeps.
    private func leaveStatus(always: Bool = false) async {
        let now = Date()
        guard CSLink.meshOn, !CSMesh.computers.isEmpty, always || now.timeIntervalSince(meshStatusSentAt) >= 300 else { return }
        meshStatusSentAt = now
        guard let data = try? CompanionJSON.encoder.encode(CompanionOperatorProjection.relayed(statusProvider().refreshingLastSeen(at: now))) else { return }
        await CSMesh.put("status/\(deviceIDValue)", data, life: 7 * 86_400)
    }

    /// Files that the iPhone left with the person's computers while this Mac was asleep.
    private func takeWaitingFiles() async {
        guard let waiting = await CSMesh.read(prefix: "file/\(deviceIDValue)/") else { return }
        for (slot, data) in waiting {
            guard let item = try? CompanionJSON.decoder.decode(CSMesh.Waiting.self, from: data), item.transfer.targetDeviceID == deviceIDValue,
                  (1...64).contains(item.parts) else { continue }
            let id = item.transfer.id.uuidString
            if !takenFiles.contains(item.transfer.id), !item.transfer.isExpired {
                var content = Data()
                for number in 0..<item.parts {
                    let name = "part/\(id)/\(number)"
                    guard let part = await CSMesh.read(prefix: name)?[name] else { break }
                    content.append(part)
                }
                // Not all of it is here yet.
                guard Int64(content.count) == item.transfer.byteCount else { continue }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("cstate-mesh-\(id)")
                defer { try? FileManager.default.removeItem(at: file) }
                guard (try? content.write(to: file, options: .atomic)) != nil else { continue }
                _ = receive(item.transfer, file: file)
                takenFiles.insert(item.transfer.id)
            }
            await CSMesh.put(slot, nil, life: CompanionContextTransferPolicy.lifetime)
            for number in 0..<item.parts { await CSMesh.put("part/\(id)/\(number)", nil, life: CompanionContextTransferPolicy.lifetime) }
        }
    }

    /// A file for the iPhone. The program on this Mac holds it for a direct connection, and iCloud for when this Mac is off.
    func send(_ offer: CompanionArtifactOffer, file: URL) async throws {
        var direct = false
        if CSLink.directOn, CSDirect.available, CSEngine.isUsed {
            do {
                try await CSLink.upload(file, to: CSLocation.hereID, id: offer.id.uuidString)
                try await CSLink.send(CSLocation.hereID, "POST", "v1/mac/offers", json: CSLink.body(["offer": try CSLink.object(offer), "file": offer.id.uuidString]))
                direct = true
            } catch { Self.logger.error("A file is not ready for a direct connection: \(error.localizedDescription, privacy: .public)") }
        }
        guard iCloudOn else {
            if direct { return }
            throw CSDirectError("Turn on “Direct to your computers” or iCloud, and try again.")
        }
        do { try await cloud.send(offer, assetURL: file) } catch { if !direct { throw error } }
    }

    /// Runs a command one time, whichever way it came: the ledger goes by the nonce of the command.
    private func once(_ command: CompanionRemoteCommand, finishing: (inout CompanionRemoteResult) -> Void) async -> CompanionRemoteResult {
        if let entry = commandLedger[command.nonce] {
            return entry.result ?? CompanionRemoteResult(commandID: command.id, accepted: false, executed: false, completedAt: Date(), message: "A previous attempt may have run. cState did not repeat it.")
        }
        markCommandExecuting(command)
        var result = await commandHandler(command)
        finishing(&result)
        markCommandCompleted(command, result: result)
        return result
    }

    // MARK: cState Cloud link

    /// Sends this Mac's status to cState Cloud and runs the commands an iPhone queued there.
    /// It works without iCloud. The commands go through the same ledger and handler as iCloud commands.
    private func relayTick() {
        let now = Date()
        // A change on this Mac clears the fingerprint and goes out at once. Otherwise a quiet Mac asks half as often.
        guard relayTask == nil, isPhoneActive || lastRelayFingerprint == nil || now.timeIntervalSince(lastRelayTickAt ?? .distantPast) >= 7,
              CSCloud.shared.syncs(deviceIDValue) else { return }
        lastRelayTickAt = now
        relayTask = Task { @MainActor [weak self] in
            await self?.performRelay()
            self?.relayTask = nil
        }
    }

    /// The part of the status that teammates may see: no agents, chats, network or build.
    private static func teamStatus(_ status: CompanionMacStatus) -> String {
        var team: [String: Any] = ["kind": "mac", "modelName": "Mac", "thermal": status.thermalState, "reportedAt": ISO8601DateFormatter().string(from: status.lastSeen)]
        let system = ProcessInfo.processInfo.operatingSystemVersion
        team["system"] = "macOS \(system.majorVersion).\(system.minorVersion)"
        if let percent = status.batteryPercent {
            team["battery"] = percent / 100
            team["batteryState"] = status.isCharging ? "charging" : status.powerSource == .battery ? "unplugged" : "unknown"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: team, options: .sortedKeys) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Asks for a status send on the next tick, after a change on this Mac.
    func relayStatusChanged() { lastRelayFingerprint = nil }

    private func performRelay() async {
        let cloud = CSCloud.shared
        let now = Date()
        // Battery and power change all the time: send a change at most every 12 seconds, and a heartbeat every 45.
        // A finished command clears the fingerprint, so its new state goes out on the next tick.
        // The status takes a while to build on the main thread, so a tick that cannot send it does not build it.
        let since = now.timeIntervalSince(lastRelayPublishedAt ?? .distantPast)
        let isDue = lastRelayFingerprint == nil || since > 45 || now.timeIntervalSince(lastRelayBuiltAt ?? .distantPast) > 12
        let status = isDue ? statusProvider().refreshingLastSeen(at: now) : nil
        if isDue { lastRelayBuiltAt = now }
        let fingerprint = status.map(statusFingerprint)
        if let status, lastRelayFingerprint == nil || fingerprint != lastRelayFingerprint || since > 45 {
            guard let data = try? CompanionJSON.encoder.encode(CompanionOperatorProjection.relayed(status)), let json = String(data: data, encoding: .utf8) else { return }
            do {
                relayActivities = try await cloud.linkMac(id: deviceIDValue, name: status.displayName, json: json, team: Self.teamStatus(status))
                lastRelayFingerprint = fingerprint
                lastRelayPublishedAt = now
                await relayActivity(status, now: now)
                await relayHistory(now: now)
            } catch CSCloudError.syncOff {
                // No workspace of this person is paid, or the person took this Mac out of all of them. The next account load tells.
                await cloud.sync()
                return
            } catch {
                Self.logger.error("cState Cloud status send failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        let pending: [CSCloud.MacCommand]
        do { pending = try await cloud.pendingMacCommands(mac: deviceIDValue) } catch {
            Self.logger.error("cState Cloud command poll failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        if !pending.isEmpty { phoneWasActive() }
        for item in pending {
            guard let text = item.command?.data, let data = text.data(using: .utf8),
                  let command = try? CompanionJSON.decoder.decode(CompanionRemoteCommand.self, from: data) else {
                try? await cloud.finishMacCommand(mac: deviceIDValue, id: item.id, done: false, json: nil)
                continue
            }
            // The messages of a chat fill most of the space that cState Cloud has for a result. The status follows on the next tick.
            let result = await once(command) {
                if $0.operatorContent == nil { $0.status = CompanionOperatorProjection.relayed(statusProvider().refreshingLastSeen(at: $0.completedAt)) }
            }
            let json = (try? CompanionJSON.encoder.encode(result)).flatMap { String(data: $0, encoding: .utf8) }
            try? await cloud.finishMacCommand(mac: deviceIDValue, id: item.id, done: true, json: json)
            answered()
            diagnostics.processedCommandCount += 1
            diagnostics.lastCommandAt = Date()
            lastRelayFingerprint = nil
        }
    }

    /// New figures for the Live Activities on the person's iPhones, so they stay current while the app is closed.
    /// A change of agents or of the keep-awake session goes at once, the rest once a minute.
    private func relayActivity(_ status: CompanionMacStatus, now: Date) async {
        guard relayActivities > 0 else { relayActivityWork = nil; return }
        var state = CompanionLiveActivityProjection.content(for: status, preferences: CompanionLiveActivityPreferences(), now: now)
        let work = "\(state.activeSessionCount ?? 0)|\(state.hasManualSession ?? false)|\(state.endsAt?.timeIntervalSince1970 ?? 0)"
        let urgent = work != relayActivityWork
        guard urgent || now.timeIntervalSince(relayActivitySentAt ?? .distantPast) >= 55 else { return }
        // Each phone chose its own metrics. Cloud puts them back for each one.
        state.primaryMetric = nil; state.metrics = nil
        var ended: [CompanionLiveActivityOrigin] = []
        if state.hasManualSession != true { ended.append(.manualSession) }
        if (state.activeSessionCount ?? 0) == 0 { ended.append(.agents) }
        // ActivityKit reads dates with the default strategy, not with the ISO dates of the status.
        guard let data = try? JSONEncoder().encode(state), let object = try? JSONSerialization.jsonObject(with: data) else { return }
        do {
            relayActivities = try await CSCloud.shared.updateActivities(mac: deviceIDValue, state: object, ended: ended.map(\.rawValue), urgent: urgent)
            relayActivitySentAt = now
            relayActivityWork = work
        } catch { Self.logger.error("Live Activity send failed: \(error.localizedDescription, privacy: .public)") }
    }

    /// The recent history for an iPhone without iCloud: at most every 5 minutes, and only when it changed.
    private func relayHistory(now: Date) async {
        guard now.timeIntervalSince(relayHistorySentAt ?? .distantPast) >= 300 else { return }
        let history: CompanionHistorySnapshot
        if let cachedHistory, let lastHistoryBuiltAt, now.timeIntervalSince(lastHistoryBuiltAt) < 300 { history = cachedHistory }
        else { history = historyProvider(); cachedHistory = history; lastHistoryBuiltAt = now }
        relayHistorySentAt = now
        let fingerprint = historyFingerprint(history)
        guard fingerprint != relayHistoryFingerprint, let data = try? CompanionJSON.encoder.encode(history),
              data.count < 200_000, let json = String(data: data, encoding: .utf8) else { return }
        do {
            try await CSCloud.shared.sendMacHistory(id: deviceIDValue, json: json)
            relayHistoryFingerprint = fingerprint
        } catch { Self.logger.error("cState Cloud history send failed: \(error.localizedDescription, privacy: .public)") }
    }

    func synchronize(force: Bool = false, now: Date = Date()) {
        guard iCloudOn else { removeFromICloud(now: now); return }
        if syncTask != nil {
            guard let lastSyncStartedAt,
                  now.timeIntervalSince(lastSyncStartedAt)
                    >= stalledSyncInterval
            else {
                return
            }

            syncGeneration &+= 1
            syncTask?.cancel()
            syncTask = nil
            diagnostics.stalledSyncRecoveryCount += 1
            diagnostics.lastWarning =
                "A stalled iCloud sync was cancelled and restarted."
            Self.logger.error(
                "A companion sync exceeded the watchdog interval and was restarted."
            )
        }

        if !force,
           let lastFullSyncStartedAt,
           now.timeIntervalSince(lastFullSyncStartedAt) < 12 {
            return
        }
        self.lastSyncStartedAt = now
        self.lastFullSyncStartedAt = now
        syncGeneration &+= 1
        let generation = syncGeneration
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.syncGeneration == generation {
                    self.syncTask = nil
                }
            }
            await self.performSynchronization(force: force)
        }
        // Commands are latency-sensitive. Start a separate poll immediately
        // rather than making the first action wait for status/history sync.
        pollCommands(now: now)
    }

    func pollCommands(now: Date = Date()) {
        guard iCloudOn else { return }
        if commandTask != nil {
            guard let lastCommandPollStartedAt,
                  now.timeIntervalSince(lastCommandPollStartedAt)
                    >= stalledSyncInterval
            else {
                return
            }
            commandTask?.cancel()
            commandTask = nil
            diagnostics.lastWarning =
                "A stalled remote-command poll was cancelled and restarted."
            Self.logger.error(
                "A companion remote-command poll exceeded the watchdog interval and was restarted."
            )
        }

        lastCommandPollStartedAt = now
        commandTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.commandTask = nil
            }
            await self.performCommandPoll()
        }
    }

    /// Runs one synchronization pass and suspends until all CloudKit work is
    /// complete. This is used by deterministic tests and lifecycle-aware
    /// callers; the menu-bar timer uses `synchronize()` above so it never
    /// blocks the UI event loop.
    func synchronizeAndWait(
        force: Bool = false,
        now: Date = Date()
    ) async {
        synchronize(force: force, now: now)
        let activeSyncTask = syncTask
        let activeCommandTask = commandTask
        await activeSyncTask?.value
        await activeCommandTask?.value
    }

    func pollCommandsAndWait(now: Date = Date()) async {
        pollCommands(now: now)
        await commandTask?.value
    }

    /// Publishes a changed local control state without rebuilding or uploading
    /// history. This is used for actions such as cooling-profile changes where
    /// the companion needs confirmation promptly, not on the next heartbeat.
    func publishStatusChange() {
        guard iCloudOn, statusPublishTask == nil else { return }
        statusPublishTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.statusPublishTask = nil }
            guard !Task.isCancelled else { return }

            let status = self.statusProvider().refreshingLastSeen()
            // Many callers only say that something may have changed.
            guard self.shouldPublishStatus(status, now: Date()) else { return }
            do {
                try await self.cloud.publish(status: status)
                guard !Task.isCancelled else { return }
                self.lastStatusFingerprint = self.statusFingerprint(status)
                self.lastStatusPublishedAt = Date()
                self.markSuccess { $0.publishedStatusCount += 1 }
            } catch {
                guard !Task.isCancelled else { return }
                self.markFailure("changed status", error: error)
            }
        }
    }

    func publishStatusChangeAndWait() async {
        publishStatusChange()
        await statusPublishTask?.value
    }

    private func performCommandPoll() async {
        guard !Task.isCancelled else { return }
        do {
            let handledCommands = try await processPendingCommands()
            let now = Date()
            var handledTransfers = false
            if isPhoneActive || now.timeIntervalSince(lastTransferPollAt ?? .distantPast) >= Self.quietTransferInterval - 1 {
                handledTransfers = try await processPendingContextTransfers()
                lastTransferPollAt = now
            }
            guard !Task.isCancelled else { return }
            if handledCommands || handledTransfers {
                phoneWasActive()
                let updatedStatus = statusProvider().refreshingLastSeen()
                try await cloud.publish(status: updatedStatus)
                lastStatusFingerprint = statusFingerprint(updatedStatus)
                lastStatusPublishedAt = Date()
                diagnostics.publishedStatusCount += 1
            }
            markSuccess()
        } catch {
            guard !Task.isCancelled else { return }
            markFailure("remote commands", error: error)
        }
    }

    private func performSynchronization(force: Bool) async {
        guard !Task.isCancelled else { return }

        do {
            guard try await cloud.accountStatus() == .available else {
                markUnavailable()
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            markFailure("Could not check the iCloud account status.", error: error)
            return
        }
        guard !Task.isCancelled else { return }

        let now = Date()
        let status = statusProvider().refreshingLastSeen(at: now)
        let history: CompanionHistorySnapshot
        if !force,
           let cachedHistory,
           let lastHistoryBuiltAt,
           now.timeIntervalSince(lastHistoryBuiltAt) < Self.historyBuildInterval {
            history = cachedHistory
        } else {
            history = historyProvider()
            self.cachedHistory = history
            self.lastHistoryBuiltAt = now
        }
        let shouldPublishStatus = force || shouldPublishStatus(status, now: now)
        let shouldPublishHistory = force || shouldPublishHistory(history, now: now)
        var errors: [String] = []

        if shouldPublishStatus {
            do {
                try await cloud.publish(status: status)
                guard !Task.isCancelled else { return }
                lastStatusFingerprint = statusFingerprint(status)
                lastStatusPublishedAt = now
                diagnostics.publishedStatusCount += 1
            } catch {
                errors.append(operationMessage("status", error: error))
            }
        }

        if shouldPublishHistory {
            do {
                try await cloud.publish(history: history)
                guard !Task.isCancelled else { return }
                lastHistoryFingerprint = historyFingerprint(history)
                lastHistoryPublishedAt = now
                diagnostics.publishedHistoryCount += 1
            } catch {
                errors.append(operationMessage("history", error: error))
            }
        }

        if shouldPruneRemoteRecords(now: now) {
            do {
                _ = try await cloud.pruneCommands(
                    for: deviceIDValue,
                    before: now.addingTimeInterval(-Self.commandLedgerRetention)
                )
                _ = try await cloud.pruneContextTransfers(
                    for: deviceIDValue,
                    before: now
                )
                _ = try await cloud.pruneArtifactOffers(
                    for: deviceIDValue,
                    before: now
                )
                guard !Task.isCancelled else { return }
                lastRemoteCleanupAt = now
            } catch {
                errors.append(operationMessage("private iCloud cleanup", error: error))
            }
        }

        if let issue = cloud.consumeLastIssue() {
            diagnostics.lastWarning = issue
        }

        if errors.isEmpty {
            markSuccess()
        } else {
            markFailure(errors.joined(separator: " "), error: nil)
        }
    }

    private func processPendingCommands() async throws -> Bool {
        let commands = try await cloud.fetchPendingCommands(for: deviceIDValue)
        for command in commands {
            if let decodeError = command.decodeError {
                try await cloud.reject(command: command, reason: decodeError)
                diagnostics.processedCommandCount += 1
                diagnostics.lastCommandAt = Date()
                continue
            }
            guard let commandValue = command.command else {
                try await cloud.reject(
                    command: command,
                    reason: "cState could not read this remote command."
                )
                diagnostics.processedCommandCount += 1
                diagnostics.lastCommandAt = Date()
                continue
            }

            let result = await once(commandValue) { $0.status = statusProvider().refreshingLastSeen(at: $0.completedAt) }

            defer { answered() }
            try await cloud.finish(command: command, result: result)
            diagnostics.processedCommandCount += 1
            diagnostics.lastCommandAt = Date()
        }
        return !commands.isEmpty
    }

    private func processPendingContextTransfers() async throws -> Bool {
        let transfers = try await cloud.fetchPendingContextTransfers(for: deviceIDValue)
        for pending in transfers {
            let result: CompanionContextTransferResult
            if let decodeError = pending.decodeError {
                result = CompanionContextTransferResult(
                    transferID: UUID(uuidString: pending.recordName) ?? UUID(),
                    accepted: false,
                    deliveredAt: Date(),
                    message: decodeError
                )
            } else if let transfer = pending.transfer, transfer.isExpired {
                result = CompanionContextTransferResult(
                    transferID: transfer.id,
                    accepted: false,
                    deliveredAt: Date(),
                    message: "This context item expired before delivery."
                )
            } else if let transfer = pending.transfer, let assetURL = pending.assetURL {
                result = contextTransferHandler(transfer, assetURL)
            } else {
                result = CompanionContextTransferResult(
                    transferID: pending.transfer?.id
                        ?? UUID(uuidString: pending.recordName)
                        ?? UUID(),
                    accepted: false,
                    deliveredAt: Date(),
                    message: "Remote context item is missing its file."
                )
            }
            try await cloud.finish(transfer: pending, result: result)
            diagnostics.processedContextTransferCount += 1
        }
        return !transfers.isEmpty
    }

    private func shouldPublishStatus(_ status: CompanionMacStatus, now: Date) -> Bool {
        guard let lastStatusFingerprint,
              let lastStatusPublishedAt
        else {
            return true
        }
        let equal = statusFingerprint(status) == lastStatusFingerprint
        return !equal
            || now.timeIntervalSince(lastStatusPublishedAt) >= statusHeartbeatInterval
    }

    private func shouldPublishHistory(_ history: CompanionHistorySnapshot, now: Date) -> Bool {
        guard let lastHistoryFingerprint,
              let lastHistoryPublishedAt
        else {
            return true
        }
        return historyFingerprint(history) != lastHistoryFingerprint
            || now.timeIntervalSince(lastHistoryPublishedAt) >= historyHeartbeatInterval
    }

    private func shouldPruneRemoteRecords(now: Date) -> Bool {
        guard let lastRemoteCleanupAt else { return true }
        return now.timeIntervalSince(lastRemoteCleanupAt) >= Self.commandCleanupInterval
    }

    private func statusFingerprint(_ status: CompanionMacStatus) -> Data {
        var base = status
        base.operatorSnapshot = nil
        var key = Self.steadyKey(base)
        if let content = status.operatorSnapshot {
            if contentKey?.at != content.updatedAt { contentKey = (content.updatedAt, Self.steadyKey(content)) }
            key.append(contentKey?.data ?? Data())
        }
        return key
    }

    /// Figures that move all the time. They go out with the next heartbeat, but they are no reason to send a status.
    private static let restlessFields: Set<String> = [
        "lastSeen", "updatedAt", "sampledAt", "uptimeSeconds", "estimatedWatts", "chargingWatts", "systemLoad",
        "temperatureCelsius", "verifiedDemand", "actualRPM", "targetRPM", "sensors",
        "tokenDelta", "durationDeltaSeconds", "durationSeconds", "inputTokens", "outputTokens", "reasoningTokens", "cachedTokens",
        "pace", "from", "to", "low", "high", "balance", "runsOutAt", "perDay", "dollars", "todayDollars", "weekDollars"
    ]
    private static func steadyKey<T: Encodable>(_ value: T) -> Data {
        func steady(_ value: Any) -> Any {
            if let fields = value as? [String: Any] {
                return fields.filter { !restlessFields.contains($0.key) }.mapValues(steady)
            }
            return (value as? [Any])?.map(steady) ?? value
        }
        guard let data = try? CompanionJSON.encoder.encode(value), let object = try? JSONSerialization.jsonObject(with: data),
              let key = try? JSONSerialization.data(withJSONObject: steady(object), options: .sortedKeys) else { return Data() }
        return key
    }

    private func historyFingerprint(_ history: CompanionHistorySnapshot) -> Data {
        let normalized = CompanionHistorySnapshot(
            deviceID: history.deviceID,
            updatedAt: Date(timeIntervalSince1970: 0),
            historyEnabled: history.historyEnabled,
            energyBuckets: history.energyBuckets,
            energyDays: history.energyDays,
            agentDays: history.agentDays,
            agentTypeDays: history.agentTypeDays,
            // The database file grows all the time. That alone is no new history.
            storageBytes: 0
        )
        return (try? CompanionJSON.encoder.encode(normalized)) ?? Data()
    }

    private func markUnavailable() {
        guard iCloudOn else { return }
        diagnostics.state = .unavailable
        diagnostics.lastError = "iCloud is unavailable for this Mac."
        diagnostics.lastFailureAt = Date()
        diagnostics.consecutiveFailures += 1
    }

    private func markSuccess(_ also: (inout CompanionSyncDiagnostics) -> Void = { _ in }) {
        guard iCloudOn else { return }
        // One change, so what follows the diagnostics works once.
        var new = diagnostics
        also(&new)
        new.state = .succeeded
        new.lastSuccessAt = Date()
        new.lastError = nil
        new.consecutiveFailures = 0
        diagnostics = new
    }

    private func markFailure(_ message: String, error: Error?) {
        guard iCloudOn else { return }
        diagnostics.state = .failed
        diagnostics.lastFailureAt = Date()
        diagnostics.lastError = error.map { operationMessage(message, error: $0) } ?? message
        diagnostics.consecutiveFailures += 1
        let logMessage = self.diagnostics.lastError ?? message
        Self.logger.error("\(logMessage, privacy: .public)")
    }

    private func operationMessage(_ operation: String, error: Error) -> String {
        "CloudKit " + operation + " sync failed: " + Self.redactedError(error)
    }

    private func operationMessage(_ operation: String, error: Error?) -> String {
        guard let error else { return operation }
        return operationMessage(operation, error: error)
    }

    private static func redactedError(_ error: Error) -> String {
        if let cloudError = error as? CKError {
            return "error \(cloudError.code.rawValue)"
        }
        return String(describing: type(of: error))
    }

    private func markCommandExecuting(_ command: CompanionRemoteCommand) {
        commandLedger[command.nonce] = CommandLedgerEntry(
            phase: .executing,
            result: nil,
            updatedAt: Date()
        )
        persistLedger()
    }

    private func markCommandCompleted(
        _ command: CompanionRemoteCommand,
        result: CompanionRemoteResult
    ) {
        // A repeated command needs only the answer. The status and the chat of that moment would stay in memory for a day.
        var kept = result
        kept.status = nil
        kept.operatorContent = nil
        commandLedger[command.nonce] = CommandLedgerEntry(
            phase: .completed,
            result: kept,
            updatedAt: Date()
        )
        persistLedger()
    }

    private func persistLedger() {
        let cutoff = Date().addingTimeInterval(-Self.commandLedgerRetention)
        commandLedger = commandLedger.filter { $0.value.updatedAt >= cutoff }
        guard let data = try? CompanionJSON.encoder.encode(commandLedger) else { return }
        defaults.set(data, forKey: Self.commandLedgerKey)
    }

    private static func loadLedger(from defaults: UserDefaults) -> [String: CommandLedgerEntry] {
        guard let data = defaults.data(forKey: commandLedgerKey),
              let ledger = try? CompanionJSON.decoder.decode(
                [String: CommandLedgerEntry].self,
                from: data
              )
        else {
            return [:]
        }
        let cutoff = Date().addingTimeInterval(-commandLedgerRetention)
        return ledger.filter { $0.value.updatedAt >= cutoff }
    }
}

private struct CommandLedgerEntry: Codable {
    enum Phase: String, Codable {
        case executing
        case completed
    }

    let phase: Phase
    let result: CompanionRemoteResult?
    let updatedAt: Date
}
