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
    typealias CommandHandler = (CompanionRemoteCommand) -> CompanionRemoteResult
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
    private static let historyBuildInterval: TimeInterval = 60
    private static let commandCleanupInterval: TimeInterval = 6 * 60 * 60
    static let commandPollInterval: TimeInterval = 3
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

    /// The iCloud switch in This Mac. On by default. The link through cState Cloud does not follow it.
    static let iCloudKey = "csMacICloudV1"
    /// True after the switch went off, until the records of this Mac are gone from iCloud. A Mac without a network tries again later.
    static let iCloudRemovalKey = "csMacICloudRemovalV1"
    private var iCloudOn: Bool { defaults.object(forKey: Self.iCloudKey) as? Bool ?? true }
    private var wasICloudOn = true
    private var iCloudObserver: AnyCancellable?
    private var removalTask: Task<Void, Never>?
    private var lastRemovalAt: Date?

    private(set) var diagnostics = CompanionSyncDiagnostics() {
        didSet { onDiagnosticsChange?(diagnostics) }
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
        commandTimer = Timer.scheduledTimer(
            withTimeInterval: Self.commandPollInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pollCommands()
            }
        }
        commandTimer?.tolerance = 0.5
        relayTimer = Timer.scheduledTimer(withTimeInterval: Self.relayInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.relayTick() }
        }
        relayTimer?.tolerance = 1
        iCloudObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.followICloudSwitch() } }
        synchronize(force: true)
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
    }

    // MARK: cState Cloud link

    /// Sends this Mac's status to cState Cloud and runs the commands an iPhone queued there.
    /// It works without iCloud. The commands go through the same ledger and handler as iCloud commands.
    private func relayTick() {
        guard relayTask == nil, CSCloud.shared.syncs(deviceIDValue) else { return }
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
        let status = lastRelayFingerprint == nil || since > 12 ? statusProvider().refreshingLastSeen(at: now) : nil
        let fingerprint = status.map(statusFingerprint)
        if let status, lastRelayFingerprint == nil || fingerprint != lastRelayFingerprint || since > 45 {
            guard let data = try? CompanionJSON.encoder.encode(status), let json = String(data: data, encoding: .utf8) else { return }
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
        for item in pending {
            guard let text = item.command?.data, let data = text.data(using: .utf8),
                  let command = try? CompanionJSON.decoder.decode(CompanionRemoteCommand.self, from: data) else {
                try? await cloud.finishMacCommand(mac: deviceIDValue, id: item.id, done: false, json: nil)
                continue
            }
            var result: CompanionRemoteResult
            if let entry = commandLedger[command.nonce] {
                result = entry.result ?? CompanionRemoteResult(
                    commandID: command.id, accepted: false, executed: false, completedAt: Date(),
                    message: "A previous attempt may have run. cState did not repeat it."
                )
            } else {
                markCommandExecuting(command)
                result = commandHandler(command)
                result.status = statusProvider().refreshingLastSeen(at: result.completedAt)
                markCommandCompleted(command, result: result)
            }
            let json = (try? CompanionJSON.encoder.encode(result)).flatMap { String(data: $0, encoding: .utf8) }
            try? await cloud.finishMacCommand(mac: deviceIDValue, id: item.id, done: true, json: json)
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
           now.timeIntervalSince(lastFullSyncStartedAt) < 5 {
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
            do {
                try await self.cloud.publish(status: status)
                guard !Task.isCancelled else { return }
                self.lastStatusFingerprint = self.statusFingerprint(status)
                self.lastStatusPublishedAt = Date()
                self.diagnostics.publishedStatusCount += 1
                self.markSuccess()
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
        diagnostics.state = .syncing
        do {
            let handledCommands = try await processPendingCommands()
            let handledTransfers = try await processPendingContextTransfers()
            guard !Task.isCancelled else { return }
            if handledCommands || handledTransfers {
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
        diagnostics.state = .syncing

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

            var result: CompanionRemoteResult
            if let entry = commandLedger[commandValue.nonce] {
                switch entry.phase {
                case .completed:
                    result = entry.result ?? CompanionRemoteResult(
                        commandID: commandValue.id,
                        accepted: false,
                        executed: false,
                        completedAt: Date(),
                        message: "The previous command result was unavailable. cState did not repeat it."
                    )
                case .executing:
                    result = CompanionRemoteResult(
                        commandID: commandValue.id,
                        accepted: false,
                        executed: false,
                        completedAt: Date(),
                        message: "A previous attempt may have run. cState did not repeat it."
                    )
                }
            } else {
                markCommandExecuting(commandValue)
                result = commandHandler(commandValue)
                result.status = statusProvider().refreshingLastSeen(at: result.completedAt)
                markCommandCompleted(commandValue, result: result)
            }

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
        let normalized = status.refreshingLastSeen(at: Date(timeIntervalSince1970: 0))
        return (try? CompanionJSON.encoder.encode(normalized)) ?? Data()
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
            storageBytes: history.storageBytes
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

    private func markSuccess() {
        guard iCloudOn else { return }
        diagnostics.state = .succeeded
        diagnostics.lastSuccessAt = Date()
        diagnostics.lastError = nil
        diagnostics.consecutiveFailures = 0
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
        commandLedger[command.nonce] = CommandLedgerEntry(
            phase: .completed,
            result: result,
            updatedAt: Date()
        )
        persistLedger()
    }

    private func persistLedger() {
        let cutoff = Date().addingTimeInterval(-Self.commandLedgerRetention)
        commandLedger = commandLedger.filter { $0.value.updatedAt >= cutoff }
        let compactLedger = commandLedger.mapValues { entry in
            var result = entry.result
            result?.status = nil
            result?.operatorContent = nil
            return CommandLedgerEntry(phase: entry.phase, result: result, updatedAt: entry.updatedAt)
        }
        guard let data = try? CompanionJSON.encoder.encode(compactLedger) else { return }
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
