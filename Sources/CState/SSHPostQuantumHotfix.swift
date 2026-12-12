import Foundation

/// SSH post-quantum hotfix. macOS ships /etc/ssh/crypto.conf with
/// `KexAlgorithms ^ecdh-sha2-nistp256`, so ssh picks classic ECDH even when a
/// server supports post-quantum key exchange. A global KexAlgorithms line at
/// the top of ~/.ssh/config wins, because ssh uses the first value it reads.
/// The `^` prefix keeps the other default algorithms as fallbacks.
enum SSHPostQuantumError: LocalizedError {
    case unavailable
    case noPostQuantumSupport
    case commandFailed(String)
    case invalidConfig(String)
    case notApplied

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "The SSH fix is not available in this version of cState."
        case .noPostQuantumSupport:
            return "This Mac's ssh does not support post-quantum key exchange. Update macOS first."
        case .commandFailed(let message):
            return "cState could not read the SSH settings: \(message)"
        case .invalidConfig(let message):
            return "ssh did not accept the changed settings, so ~/.ssh/config was not changed. \(message)"
        case .notApplied:
            return "ssh still prefers classic key exchange after the change. ~/.ssh/config was restored."
        }
    }
}

enum SSHPostQuantumStatus: Equatable {
    case enabled(firstAlgorithm: String)
    case disabled(firstAlgorithm: String)
}

final class SSHPostQuantumHotfix: Sendable {
    /// Preferred order. Only algorithms this Mac's ssh supports are written.
    static let postQuantumAlgorithms = [
        "mlkem768x25519-sha256",
        "sntrup761x25519-sha512@openssh.com",
    ]
    static let marker = "# Added by cState: prefer post-quantum SSH key exchange."
    static let sshURL = URL(fileURLWithPath: "/usr/bin/ssh")
    /// -G only prints the resolved settings; it never connects.
    static let probeHost = "cstate-pq-check.invalid"

    let configURL: URL

    init(configURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".ssh/config")) {
        self.configURL = configURL
    }

    // MARK: Pure logic

    static func isPostQuantum(_ algorithm: String) -> Bool {
        algorithm.hasPrefix("mlkem") || algorithm.hasPrefix("sntrup")
    }

    /// The first algorithm in the `kexalgorithms` line of `ssh -G` output.
    static func firstKexAlgorithm(inResolvedConfig output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "kexalgorithms" else { continue }
            return parts[1].split(separator: ",").first.map(String.init)
        }
        return nil
    }

    /// The line to write, limited to algorithms in `ssh -Q kex` output.
    static func kexLine(supported: Set<String>) -> String? {
        let algorithms = postQuantumAlgorithms.filter(supported.contains)
        guard !algorithms.isEmpty else { return nil }
        return "KexAlgorithms ^" + algorithms.joined(separator: ",")
    }

    /// Puts the line before any Host, Match or Include block, so it applies globally.
    static func prependingFix(_ kexLine: String, to config: String) -> String {
        let block = marker + "\n" + kexLine + "\n"
        return config.isEmpty ? block : block + "\n" + config
    }

    // MARK: System access

    func status() throws -> SSHPostQuantumStatus {
        try status(configPath: nil)
    }

    /// Checks, writes and verifies the fix. Restores the old file when ssh
    /// rejects the result. Blocks; call off the main thread.
    func apply() throws -> SSHPostQuantumStatus {
#if APP_STORE
        throw SSHPostQuantumError.unavailable
#else
        let supported = Set(try runSSH(["-Q", "kex"]).split(whereSeparator: \.isNewline).map(String.init))
        guard let line = Self.kexLine(supported: supported) else {
            throw SSHPostQuantumError.noPostQuantumSupport
        }

        let fileManager = FileManager.default
        let target = configURL.resolvingSymlinksInPath()
        let existed = fileManager.fileExists(atPath: target.path)
        let original = existed ? try String(contentsOf: target, encoding: .utf8) : ""
        let updated = Self.prependingFix(line, to: original)

        // Test the new text with ssh before touching the real file.
        let candidate = fileManager.temporaryDirectory
            .appendingPathComponent("cstate-ssh-config-\(UUID().uuidString)")
        try updated.write(to: candidate, atomically: true, encoding: .utf8)
        defer { try? fileManager.removeItem(at: candidate) }
        do {
            _ = try status(configPath: candidate.path)
        } catch SSHPostQuantumError.commandFailed(let message) {
            throw SSHPostQuantumError.invalidConfig(message)
        }

        let directory = target.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        let permissions = existed
            ? (try? fileManager.attributesOfItem(atPath: target.path)[.posixPermissions]) ?? 0o600
            : 0o600
        try updated.write(to: target, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)

        let restore = {
            if existed {
                try? original.write(to: target, atomically: true, encoding: .utf8)
                try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
            } else {
                try? fileManager.removeItem(at: target)
            }
        }
        let result: SSHPostQuantumStatus
        do {
            result = try status()
        } catch {
            restore()
            throw error
        }
        guard case .enabled = result else {
            restore()
            throw SSHPostQuantumError.notApplied
        }
        return result
#endif
    }

    private func status(configPath: String?) throws -> SSHPostQuantumStatus {
        var arguments = ["-G"]
        if let configPath { arguments += ["-F", configPath] }
        arguments.append(Self.probeHost)
        let output = try runSSH(arguments)
        guard let first = Self.firstKexAlgorithm(inResolvedConfig: output) else {
            throw SSHPostQuantumError.commandFailed("ssh -G did not list key exchange algorithms.")
        }
        return Self.isPostQuantum(first) ? .enabled(firstAlgorithm: first) : .disabled(firstAlgorithm: first)
    }

    private func runSSH(_ arguments: [String]) throws -> String {
#if APP_STORE
        throw SSHPostQuantumError.unavailable
#else
        let process = Process()
        let output = Pipe()
        let standardError = Pipe()
        process.executableURL = Self.sshURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = standardError
        do {
            try process.run()
        } catch {
            throw SSHPostQuantumError.commandFailed(error.localizedDescription)
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw SSHPostQuantumError.commandFailed(message.isEmpty ? "ssh exited with status \(process.terminationStatus)." : message)
        }
        return String(data: data, encoding: .utf8) ?? ""
#endif
    }
}
