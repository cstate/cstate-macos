import Foundation

// The Macs that report to the person's private iCloud. The Devices pane lists them and removes old records.

@MainActor
final class CStateCloudMacs: ObservableObject {
    @Published private(set) var macs: [CompanionMacStatus] = []
    @Published private(set) var isLoading = false
    @Published var issue: String?
    @Published var pendingRemoval: CompanionMacStatus?

    private let cloud: CompanionCloudStore

    init(cloud: CompanionCloudStore = CompanionCloudStore()) {
        self.cloud = cloud
    }

    var exactDuplicateGroups: [[CompanionMacStatus]] {
        Dictionary(grouping: macs.compactMap { mac -> CompanionMacStatus? in
            guard let fingerprint = mac.machineFingerprint, !fingerprint.isEmpty else { return nil }
            return mac
        }, by: { $0.machineFingerprint ?? "" })
        .values
        .filter { $0.count > 1 }
    }

    var legacyDuplicateGroups: [[CompanionMacStatus]] {
        Dictionary(grouping: macs.filter { $0.machineFingerprint == nil }, by: \.displayName)
            .values
            .filter { $0.count > 1 }
    }

    var hasDuplicateRecords: Bool {
        !exactDuplicateGroups.isEmpty || !legacyDuplicateGroups.isEmpty
    }

    func reload() {
        guard !isLoading else { return }
        isLoading = true
        issue = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.isLoading = false }
            do {
                self.macs = try await self.cloud.fetchMacs()
                    .sorted { $0.lastSeen > $1.lastSeen }
                self.issue = self.cloud.consumeLastIssue()
            } catch {
                self.issue = "cState could not read your Macs from iCloud. \(error.localizedDescription)"
            }
        }
    }

    func remove(_ mac: CompanionMacStatus) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.cloud.deleteDeviceData(for: mac.deviceID)
                self.macs.removeAll { $0.deviceID == mac.deviceID }
                self.pendingRemoval = nil
            } catch {
                self.issue = "cState could not remove \(mac.displayName). \(error.localizedDescription)"
            }
        }
    }

    func removeStaleDuplicates() {
        let groups = exactDuplicateGroups + legacyDuplicateGroups
        let stale = groups.flatMap { group in
            group.sorted { $0.lastSeen > $1.lastSeen }.dropFirst()
        }
        guard !stale.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                for mac in stale { try await self.cloud.deleteDeviceData(for: mac.deviceID) }
                let staleIDs = Set(stale.map(\.deviceID))
                self.macs.removeAll { staleIDs.contains($0.deviceID) }
            } catch {
                self.issue = "cState could not remove every old record. \(error.localizedDescription)"
            }
        }
    }
}
