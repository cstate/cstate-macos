import Foundation

enum CStateDeviceUsageKind {
    case cpu, memory, storage, battery
    func level(for percent: Double?) -> CStateDeviceUsageLevel {
        guard let percent, percent.isFinite, (0...100).contains(percent) else { return .unavailable }
        if self == .battery {
            if percent <= 10 { return .critical }
            return percent <= 20 ? .warning : .normal
        }
        // macOS fills its memory on purpose. Memory pressure says when it is short, not the used part.
        if self == .memory { return .normal }
        if percent >= 95 { return .critical }
        return percent >= 80 ? .warning : .normal
    }
    func warning(_ level: CStateDeviceUsageLevel) -> String? {
        guard level == .warning || level == .critical else { return nil }
        switch self {
        case .storage: return level == .critical ? "Almost full" : "Space running low"
        case .battery: return level == .critical ? "Very low battery" : "Low battery"
        case .cpu, .memory: return level == .critical ? "Very high usage" : "High usage"
        }
    }
}

enum CStateDeviceUsageLevel { case normal, warning, critical, unavailable }

struct CStateStorageSnapshot: Equatable {
    let name: String
    let totalBytes: Int64
    let availableBytes: Int64
    /// What macOS deletes by itself when something needs the space. Finder counts it as free.
    var purgeableBytes: Int64 = 0
    var usedPercent: Double { 100 * Double(totalBytes - availableBytes) / Double(totalBytes) }

    init?(name: String, totalBytes: Int64, availableBytes: Int64) {
        guard totalBytes > 0, availableBytes >= 0, availableBytes <= totalBytes else { return nil }
        self.name = name; self.totalBytes = totalBytes; self.availableBytes = availableBytes
    }

    // Read only the volume containing this app's home directory. No file scan,
    // helper, folder permission or off-device publication is involved.
    static func read(at url: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self? {
        guard let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity else { return nil }
        var disk = Self(name: values.volumeName ?? "Local disk", totalBytes: Int64(total), availableBytes: Int64(available))
        // Some disks answer zero here, so it only adds.
        disk?.purgeableBytes = max(0, min(values.volumeAvailableCapacityForImportantUsage ?? 0, Int64(total)) - Int64(available))
        return disk
    }
}
