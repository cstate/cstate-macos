import Darwin
import Foundation

struct ExternalFanControllerDetector {
    private let processListing: () -> String?

    init(processListing: @escaping () -> String? = Self.currentProcessListing) {
        self.processListing = processListing
    }

    func isMacsFanControlRunning() -> Bool {
        guard let listing = processListing() else {
            return true
        }
        return Self.containsMacsFanControl(in: listing)
    }

    static func containsMacsFanControl(in processListing: String) -> Bool {
        processListing
            .split(separator: "\n")
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .contains {
                $0 == "Macs Fan Control"
                    || $0.hasSuffix(
                        "/Macs Fan Control.app/Contents/MacOS/Macs Fan Control"
                    )
            }
    }

    /// Reads the kernel's process list. The helper is sandboxed, so it cannot start `ps`.
    static func currentProcessListing() -> String? {
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let stride = MemoryLayout<kinfo_proc>.stride
        // The list can grow between the two calls, so a full buffer needs another try.
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 0 else {
                return nil
            }
            var processes = [kinfo_proc](
                repeating: kinfo_proc(),
                count: size / stride + 64
            )
            size = processes.count * stride
            guard sysctl(&query, 3, &processes, &size, nil, 0) == 0 else {
                continue
            }
            // The kernel keeps 16 characters of a name. "Macs Fan Control" has 16.
            return processes.prefix(size / stride).map { process in
                withUnsafeBytes(of: process.kp_proc.p_comm) {
                    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
                }
            }.joined(separator: "\n")
        }
        return nil
    }
}
