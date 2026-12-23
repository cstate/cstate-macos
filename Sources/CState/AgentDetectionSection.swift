import AppKit
import SwiftUI

struct AgentDetectionSnapshot {
    let scannedAt: Date?
    let agents: [DetectedAgent]
    let codexSessionCount: Int?

    static let empty = AgentDetectionSnapshot(scannedAt: nil, agents: [], codexSessionCount: nil)

    var report: String {
        ([ "cState agent detection",
           "Last scan: " + (scannedAt?.formatted(date: .abbreviated, time: .standard) ?? "not yet"),
           "Codex tasks in the session log: " + (codexSessionCount.map(String.init) ?? "unavailable") ]
            + agents.map { "\($0.definition.name): \($0.processCount)" }).joined(separator: "\n")
    }
}

/// The agents that cState sees now, in Settings. It explains a missed or a wrong session.
struct AgentDetectionSection: View {
    let read: () -> AgentDetectionSnapshot
    let scan: () -> Void
    @State private var snapshot = AgentDetectionSnapshot.empty

    var body: some View {
        Section("Agents that cState sees now") {
            if snapshot.agents.isEmpty {
                Text("No agent runs now.").foregroundStyle(CStatePalette.secondary)
            }
            ForEach(snapshot.agents, id: \.definition.id) { agent in
                LabeledContent(agent.definition.name, value: agent.processCount == 1 ? "1 session" : "\(agent.processCount) sessions")
            }
            LabeledContent("Codex tasks in the session log", value: snapshot.codexSessionCount.map(String.init) ?? "Unavailable")
            HStack {
                Button("Scan again") { scan() }
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snapshot.report, forType: .string)
                }
                Spacer()
                Text(snapshot.scannedAt.map { "Last scan \($0.formatted(date: .omitted, time: .standard))" } ?? "No scan yet")
                    .cStateFont(.caption).foregroundStyle(CStatePalette.secondary)
            }
        }
        .task {
            while !Task.isCancelled {
                if NSApp.isActive || snapshot.scannedAt == nil { snapshot = read() }
                do { try await Task.sleep(for: .seconds(3), tolerance: .seconds(0.5)) } catch { return }
            }
        }
    }
}
