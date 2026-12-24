import Foundation

enum CompanionOperatorProjection {
    static let sharingKey = "companionOperatorContentSharingEnabled"

    static func key(_ category: String, _ localID: String) -> String {
        CompanionRemoteWorkSummary.pseudonymousID(harnessID: category, localID: localID)
    }

    static func make(
        sessions: [OperatorSession], threads: [CodexThreadMirror],
        sources: [OperatorAdapterSnapshot], workflowLanes: [String: String], sharingEnabled: Bool,
        triggersEnabled: Bool, historyEnabled: Bool, answered: Set<String> = [], now: Date = Date()
    ) -> CompanionOperatorSnapshot {
        // The app's own record shows the old question for a while after an answer. The iPhone must not ask it again.
        func isOpen(_ thread: CodexThreadMirror) -> Bool { thread.question != nil && !answered.contains(thread.id) }
        let threadIndex = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let orderedSessions = sessions.sorted { ($0.lastActivityAt ?? $0.startedAt) > ($1.lastActivityAt ?? $1.startedAt) }
        let projectedSessions = orderedSessions.prefix(200).map { original in
            let session = original.current(at: now)
            let thread = session.harnessID == "codex" ? threadIndex[session.id] : nil
            return CompanionOperatorSession(
                id: key(session.harnessID, session.id), harnessID: session.harnessID, harnessName: session.harnessName,
                state: session.remoteWorkState(now: now),
                startedAt: session.startedAt, updatedAt: session.lastActivityAt ?? session.startedAt,
                durationSeconds: session.durationSeconds, inputTokens: session.inputTokens, outputTokens: session.outputTokens,
                reasoningTokens: session.reasoningTokens, cachedTokens: session.cachedTokens,
                title: sharingEnabled ? thread.map { String($0.title.prefix(200)) } : nil,
                projectName: sharingEnabled ? thread?.projectName.map { String($0.prefix(100)) } : nil,
                threadID: sharingEnabled ? thread.map { key("thread", $0.id) } : nil
            )
        }
        // Open questions come first, so the size limit below never drops one.
        let projectedThreads: [CompanionOperatorThread] = sharingEnabled ? threads.sorted {
            if isOpen($0) != isOpen($1) { return isOpen($0) }
            return $0.updatedAt > $1.updatedAt
        }.prefix(180).map { thread in
            CompanionOperatorThread(id: key("thread", thread.id), title: String(thread.title.prefix(200)),
                projectName: thread.projectName.map { String($0.prefix(100)) }, sectionID: thread.sectionID.map { key("section", $0) },
                sectionName: thread.sectionName.map { String($0.prefix(100)) }, workflowLane: workflowLanes[thread.id] ?? "Inbox",
                isPinned: thread.isPinned, isArchived: thread.isArchived, state: answered.contains(thread.id) ? .active : thread.remoteWorkState(now: now),
                updatedAt: thread.updatedAt, activity: thread.recentActivity,
                folderID: thread.cwd.isEmpty ? nil : key("folder", thread.cwd),
                folderName: thread.cwd.isEmpty ? nil : String(URL(fileURLWithPath: thread.cwd).lastPathComponent.prefix(100)),
                source: thread.source == .claudeApp ? "claude" : thread.source == .openCode ? "opencode" : "codex",
                question: isOpen(thread) ? thread.question.map { String($0.summary.prefix(300)) } : nil,
                questionText: isOpen(thread) ? thread.question.map { String($0.text.prefix(8_000)) } : nil)
        } : []
        // No iPhone screen shows skills or the diagnostics switch. The fields stay for older versions of the app.
        var snapshot = CompanionOperatorSnapshot(updatedAt: now, sharingEnabled: sharingEnabled, sessions: projectedSessions,
            threads: projectedThreads, skills: [],
            sources: sources.map { CompanionOperatorSource(id: $0.harnessID, name: $0.harnessName, status: $0.availability.displayTitle,
                capabilities: $0.capabilities.filter(\.isSupported).map { $0.kind.rawValue }) },
            totalSessionCount: sessions.count, totalThreadCount: sharingEnabled ? threads.count : 0,
            totalSkillCount: 0, triggersEnabled: triggersEnabled,
            diagnosticsEnabled: false, historyEnabled: historyEnabled)
        cut(&snapshot, by: size(snapshot) - 400_000)
        return snapshot
    }

    private static func size<T: Encodable>(_ value: T) -> Int { ((try? CompanionJSON.encoder.encode(value).count) ?? Int.max / 1_000) + 1 }
    /// Drops the oldest chats, then the sessions. The size of each part tells how many. To encode the whole snapshot again for each one took seconds.
    private static func cut(_ snapshot: inout CompanionOperatorSnapshot, by bytes: Int) {
        var over = bytes
        while over > 0, let last = snapshot.threads.popLast() { over -= size(last) }
        while over > 0, let last = snapshot.sessions.popLast() { over -= size(last) }
    }
    /// A status that cState Cloud takes. It refuses one of more than 256 KB, and iCloud holds more.
    static func relayed(_ status: CompanionMacStatus, maximumBytes: Int = 250_000) -> CompanionMacStatus {
        let over = size(status) - maximumBytes
        guard over > 0, var snapshot = status.operatorSnapshot else { return status }
        cut(&snapshot, by: over)
        var small = status
        small.operatorSnapshot = snapshot
        return small
    }

    /// `messages` are the newest messages of the chat, when the Mac read them just now.
    static func threadContent(_ thread: CodexThreadMirror, messages newest: [CodexThreadMessage]? = nil) -> CompanionOperatorContent {
        let all = newest ?? thread.messages, recent = all.suffix(100)
        var remaining = 180_000
        var messages: [CompanionOperatorMessage] = []
        var truncated = all.count > 100
        for message in recent.reversed() {
            let text = String(message.text.prefix(min(8_000, remaining)))
            truncated = truncated || text.count < message.text.count
            guard remaining > 0 else { truncated = true; break }
            remaining -= text.count
            messages.append(CompanionOperatorMessage(id: key("message", message.id), role: message.role.rawValue, text: text, createdAt: message.createdAt))
        }
        return CompanionOperatorContent(itemID: key("thread", thread.id), kind: "thread", title: String(thread.title.prefix(200)), text: nil, messages: messages.reversed(), isTruncated: truncated).bounded()
    }
}
