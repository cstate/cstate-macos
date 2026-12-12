import Foundation

enum AudioRestartError: LocalizedError {
    case unavailable
    case couldNotLaunch(Error)
    case commandFailed(Int32, String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Restarting Core Audio is not available in this version of cState."
        case .couldNotLaunch(let error):
            return "cState could not start the audio restart: \(error.localizedDescription)"
        case .commandFailed(_, let message):
            return message.isEmpty ? "Core Audio did not restart." : "Core Audio did not restart: \(message)"
        }
    }
}

/// Audio crackling hotfix: stops coreaudiod with administrator rights. launchd
/// starts it again at once, which usually clears crackling or popping output.
/// Runs `sudo killall coreaudiod` through the standard macOS password prompt.
final class AudioRestartController: Sendable {
#if !APP_STORE
    static let command = URL(fileURLWithPath: "/usr/bin/osascript")
    static let arguments = [
        "-e",
        "do shell script \"/usr/bin/killall coreaudiod\" with administrator privileges with prompt \"cState wants to restart Core Audio to fix crackling sound.\""
    ]
    /// osascript error -128: the person cancelled the password prompt.
    static let userCancelledMarker = "(-128)"
#endif

    /// Blocks until the command finishes. Call off the main thread.
    /// Returns false when the person cancelled the password prompt.
    func restartCoreAudio() throws -> Bool {
#if APP_STORE
        throw AudioRestartError.unavailable
#else
        let process = Process()
        let standardError = Pipe()
        process.executableURL = Self.command
        process.arguments = Self.arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = standardError

        do {
            try process.run()
        } catch {
            throw AudioRestartError.couldNotLaunch(error)
        }

        let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if message.contains(Self.userCancelledMarker) { return false }
            throw AudioRestartError.commandFailed(process.terminationStatus, message)
        }
        return true
#endif
    }
}
