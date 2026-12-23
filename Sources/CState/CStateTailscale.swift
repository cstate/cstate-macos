#if !APP_STORE
import Foundation
import SwiftUI

/// Reads from Tailscale on this Mac when an iPhone's VPN was last connected, for a phone the person matched by hand.
/// It gives no battery and no other status. The App Store build is sandboxed and cannot run the command.
enum CStateTailscale {
    struct Peer: Identifiable, Equatable { var id: String; var name: String; var online: Bool; var lastSeen: Date? }
    private static let key = "tailscalePhonesV1"

    static var command: String? {
        ["/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static func match(_ phone: String) -> String? { (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[phone] }
    static func setMatch(_ phone: String, _ peer: String?) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        all[phone] = peer
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The iPhones and iPads of the tailnet. Nil when Tailscale is stopped or does not answer.
    static func phones() async -> [Peer]? {
        guard let command else { return nil }
        return await Task.detached(priority: .utility) {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = ["status", "--json"]
            // The Tailscale app's own binary opens its window unless it is told to act as the command.
            process.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { $1 }
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return parse(data)
        }.value
    }

    static func parse(_ data: Data) -> [Peer]? {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any], body["BackendState"] as? String == "Running" else { return nil }
        let plain = ISO8601DateFormatter(), exact = ISO8601DateFormatter()
        exact.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let peers = (body["Peer"] as? [String: [String: Any]] ?? [:]).values
        return peers.compactMap { peer -> Peer? in
            guard let id = peer["ID"] as? String, (peer["OS"] as? String)?.lowercased() == "ios" else { return nil }
            let dns = (peer["DNSName"] as? String)?.split(separator: ".").first.map(String.init)
            // Go writes the year 1 for "never".
            let seen = (peer["LastSeen"] as? String).flatMap { plain.date(from: $0) ?? exact.date(from: $0) }
            return Peer(id: id, name: dns ?? peer["HostName"] as? String ?? id, online: peer["Online"] as? Bool ?? false,
                        lastSeen: seen.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil })
        }.sorted { $0.name < $1.name }
    }
}

/// The Tailscale row of a phone. Nothing runs until the person asks, or after a match.
struct CStateTailscaleRow: View {
    let phone: String
    @State private var peers: [CStateTailscale.Peer]?
    @State private var match: String?
    @State private var failed = false

    var body: some View {
        HStack(spacing: 12) {
            CStateDeviceValue(title: "Tailscale", icon: "globe", value: value, tone: peer.map { $0.online ? .green : .grey })
            if let peers {
                Menu(match == nil ? "Choose" : "Change") {
                    ForEach(peers) { peer in Button(peer.name) { CStateTailscale.setMatch(phone, peer.id); match = peer.id } }
                    if match != nil { Divider(); Button("Stop") { CStateTailscale.setMatch(phone, nil); match = nil } }
                }.menuStyle(.button).csButton().fixedSize()
            } else {
                Button("Find") { Task { await load() } }.csButton()
            }
        }
        .task(id: match) {
            match = CStateTailscale.match(phone)
            while match != nil, !Task.isCancelled { await load(); try? await Task.sleep(nanoseconds: 60_000_000_000) }
        }
    }

    /// The matched phone, once the list has loaded.
    private var peer: CStateTailscale.Peer? { failed ? nil : peers?.first { $0.id == match } }
    private var value: String {
        if failed { return "Not running on this Mac" }
        guard let peers else { return match == nil ? "Not matched" : "Loading…" }
        guard let match else { return peers.isEmpty ? "No iPhone or iPad" : "Not matched" }
        guard let peer = peers.first(where: { $0.id == match }) else { return "Not found" }
        return peer.online ? "VPN connected" : peer.lastSeen.map { "Last seen " + CSFormat.ago($0) } ?? "VPN not connected"
    }
    private func load() async {
        let found = await CStateTailscale.phones()
        failed = found == nil
        peers = found
    }
}
#endif
