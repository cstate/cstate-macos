import Foundation

enum CompanionOperatorTests {
    static func run() async {
        testPrivateProjectionAndContentBounds()
        await testNamedOperationsUseIndexedItemsAndSharing()
    }

    private static func thread(now: Date = Date()) -> CodexThreadMirror {
        CodexThreadMirror(id: "local-thread-id", title: "Private project plan", preview: "private excerpt", cwd: "/private/work", projectName: "Private client",
            sectionID: "local-section", sectionName: "Work", sectionPosition: 0, isPinned: true, isArchived: false, status: .finished,
            latestTurnErrorCode: nil, updatedAt: now, startedAt: now.addingTimeInterval(-600), completedAt: now,
            messages: [CodexThreadMessage(id: "local-message-id", role: .user, text: "Private message text", createdAt: now)])
    }

    private static func testPrivateProjectionAndContentBounds() {
        let now = Date()
        let old = OperatorSession(id: "old", harnessID: "codex", harnessName: "Codex", state: .running,
            startedAt: now.addingTimeInterval(-86_400), endedAt: nil, lastActivityAt: now.addingTimeInterval(-85_000),
            inputTokens: 100, outputTokens: 20, reasoningTokens: 5, cachedTokens: 0)
        let snapshot = CompanionOperatorProjection.make(sessions: [old], threads: [thread(now: now)], sources: [], workflowLanes: [:],
            sharingEnabled: false, triggersEnabled: true, historyEnabled: true, now: now)
        expect(snapshot.sessions.first?.state == .unknown, "historical unclosed sessions are not currently active")
        let encoded = String(decoding: try! CompanionJSON.encoder.encode(snapshot), as: UTF8.self)
        expect(!encoded.contains("Private") && !encoded.contains("/private") && !encoded.contains("local-thread-id"), "disabled content sharing sends no titles, client names, messages, paths or local identifiers")
        expect(snapshot.threads.isEmpty && snapshot.skills.isEmpty, "sharing opt-in gates the catalog")
        let content = CompanionOperatorProjection.threadContent(thread(now: now))
        expect(content.messages.first?.text == "Private message text", "opening a shared chat returns actual messages")
        expect(content.itemID != "local-thread-id", "content uses a validated opaque lookup key")
        let huge = CompanionOperatorContent(itemID: "bounded", kind: "skill", title: "Large skill", text: String(repeating: "\u{0001}🧪", count: 100_000), messages: [], isTruncated: false).bounded()
        expect((try! CompanionJSON.encoder.encode(huge)).count <= 220_000, "Unicode and JSON escaping cannot exceed the content payload budget")
        expect(huge.isTruncated, "bounded content discloses omitted text")
    }

    @MainActor private static func testNamedOperationsUseIndexedItemsAndSharing() async {
        let suite = "CompanionOperatorTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var refreshes = 0
        var opened: [String] = []
        var answers: [String] = []
        let handler = CompanionOperatorRequestHandler(threads: { [thread()] }, defaults: defaults,
            refresh: { refreshes += 1 }, open: { opened.append($0.id) },
            read: { CompanionOperatorProjection.threadContent($0) }, answer: { thread, text in answers.append(thread.id + ": " + text) })
        let threadID = CompanionOperatorProjection.key("thread", "local-thread-id")
        do {
            await expectThrows("content requests require sharing") { _ = try await handler.handle(["operation": "readThread", "itemID": threadID]) }
            await expectThrows("opening a chat requires sharing") { _ = try await handler.handle(["operation": "openInApp", "itemID": threadID]) }
            _ = try await handler.handle(["operation": "sharing", "enabled": "true"])
            let content = try await handler.handle(["operation": "readThread", "itemID": threadID])
            expect(content?.messages.first?.text == "Private message text", "reads the chat of the opaque key")
            await expectThrows("local identifiers do not open a chat") { _ = try await handler.handle(["operation": "readThread", "itemID": "local-thread-id"]) }
            _ = try await handler.handle(["operation": "openInApp", "itemID": threadID])
            expect(opened == ["local-thread-id"], "a Codex chat opens on the Mac")
            _ = try await handler.handle(["operation": "reply", "itemID": threadID, "text": "  Use the second one.\n"])
            expect(answers == ["local-thread-id: Use the second one."], "an answer from the iPhone goes to the agent of the chat")
            await expectThrows("an empty answer is refused") { _ = try await handler.handle(["operation": "reply", "itemID": threadID, "text": " \n "]) }
            await expectThrows("a very long answer is refused") { _ = try await handler.handle(["operation": "reply", "itemID": threadID, "text": String(repeating: "a", count: CompanionOperatorAnswer.limit + 1)]) }
            for removed in ["workflow", "section", "readSkill", "favourite", "tags", "recordUse", "preferences"] {
                await expectThrows("\(removed) is no longer an iPhone action") { _ = try await handler.handle(["operation": removed, "itemID": threadID, "enabled": "true"]) }
            }
            _ = try await handler.handle(["operation": "refresh"])
            expect(refreshes == 1, "refresh uses the existing Mac ingestion path")
            _ = try await handler.handle(["operation": "sharing", "enabled": "false"])
            await expectThrows("revoking sharing immediately blocks further content reads") { _ = try await handler.handle(["operation": "readThread", "itemID": threadID]) }
            await expectThrows("revoking sharing immediately blocks further answers") { _ = try await handler.handle(["operation": "reply", "itemID": threadID, "text": "Go on"]) }
            expect(answers.count == 1, "a refused answer never reaches the agent")
        } catch { fatalError("Agent request fixture failed: \(error)") }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError("Test failed: \(message)") }
    }
    @MainActor private static func expectThrows(_ message: String, _ action: () async throws -> Void) async {
        do { try await action(); fatalError("Test failed: \(message)") } catch { }
    }
}
