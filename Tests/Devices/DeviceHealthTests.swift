import Foundation

@main struct DeviceHealthTests {
    static func main() {
        for kind: CStateDeviceUsageKind in [.cpu, .memory, .storage] {
            precondition(kind.level(for: 0) == .normal)
            precondition(kind.level(for: 79.9) == .normal)
            precondition(kind.level(for: 80) == .warning)
            precondition(kind.level(for: 94.9) == .warning)
            precondition(kind.level(for: 95) == .critical)
            precondition(kind.level(for: 100) == .critical)
            for value: Double? in [nil, -.infinity, .infinity, .nan, -1, 101] {
                precondition(kind.level(for: value) == .unavailable)
            }
        }
        precondition(CStateDeviceUsageKind.battery.level(for: 21) == .normal)
        precondition(CStateDeviceUsageKind.battery.level(for: 20) == .warning)
        precondition(CStateDeviceUsageKind.battery.level(for: 10) == .critical)
        precondition(CStateDeviceUsageKind.battery.level(for: 0) == .critical)
        precondition(CStateDeviceUsageKind.storage.warning(.warning) == "Space running low")
        precondition(CStateDeviceUsageKind.storage.warning(.critical) == "Almost full")
        precondition(CStateDeviceUsageKind.cpu.warning(.normal) == nil)
        let disk = CStateStorageSnapshot(name: "Fixture disk", totalBytes: 1000, availableBytes: 200)!
        precondition(disk.usedPercent == 80 && CStateDeviceUsageKind.storage.level(for: disk.usedPercent) == .warning)
        precondition(CStateStorageSnapshot(name: "Empty", totalBytes: 0, availableBytes: 0) == nil)
        precondition(CStateStorageSnapshot(name: "Invalid", totalBytes: 100, availableBytes: -1) == nil)
        precondition(CStateStorageSnapshot(name: "Invalid", totalBytes: 100, availableBytes: 101) == nil)
        precondition(CStateStorageSnapshot.read(at: URL(fileURLWithPath: "/cstate-nonexistent-device-test-\(UUID().uuidString)")) == nil)
        if let actual = CStateStorageSnapshot.read() {
            precondition(actual.totalBytes > 0 && (0...100).contains(actual.usedPercent))
            print("PASS read-only local volume sampling")
        } else { preconditionFailure("Local volume sampling was unavailable on this test host") }
        print("PASS usage thresholds, battery direction, storage accounting and unknown readings")
    }
}
