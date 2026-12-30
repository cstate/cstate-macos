import Foundation

/// Normalized, prompt-free data returned by a local harness adapter. These
/// models deliberately carry no command text, message text, tool payloads,
/// credentials, or raw source records.
enum OperatorSessionState: String, Codable, CaseIterable {
    case running
    case finished
    case aborted
    case unknown
}

/// A local view of the Codex desktop thread catalog. Unlike the compact
/// Operator session metrics, this intentionally includes titles and message
/// excerpts so the Mac can act as a useful mirror. It is never persisted by
/// `OperatorStore`. The companion receives bounded titles and excerpts only
/// when the user separately enables Operator content sharing.
enum CodexThreadStatus: String, Codable, CaseIterable {
    case running
    case finished
    case stopped
    case waiting
    case unknown
}

struct CodexThreadMessage: Equatable, Identifiable {
    enum Role: String, Equatable {
        case user
        case agent
    }

    let id: String
    let role: Role
    let text: String
    let createdAt: Date
}

/// The agent that keeps a chat on the board. Codex threads, the sessions of
/// the Claude app and the ones of OpenCode share one board and one model.
enum BoardChatSource: String, Equatable, CaseIterable {
    case codex
    case claudeApp
    case openCode

    /// The name in the agent filter and in "Open in …".
    var appName: String {
        switch self {
        case .codex: "Codex"
        case .claudeApp: "Claude"
        case .openCode: "OpenCode"
        }
    }

    /// The agent logo in the shared icon catalog.
    var agentID: String {
        switch self {
        case .codex: "codex"
        case .claudeApp: "claude-code"
        case .openCode: "opencode"
        }
    }

    /// cState writes section changes only to Codex. The Claude app keeps its
    /// sections in its own browser storage, which is not safe to write.
    var allowsSectionMoves: Bool { self == .codex }
}

/// A question an agent asked that the person has not answered yet. Only the
/// Claude app reports one. The text stays in memory and is never persisted.
struct BoardQuestion: Equatable {
    /// The question in one line, as the app summed it up after the turn.
    let summary: String
    /// The full last message of the agent, as Markdown. It is data, never a command.
    let text: String
}

struct CodexThreadMirror: Equatable, Identifiable {
    let id: String
    let title: String
    let preview: String
    let cwd: String
    let projectName: String?
    let sectionID: String?
    let sectionName: String?
    /// The place of the card in its section. Lower comes first.
    let sectionPosition: Int?
    let isPinned: Bool
    let isArchived: Bool
    let status: CodexThreadStatus
    let latestTurnErrorCode: String?
    let updatedAt: Date
    let startedAt: Date?
    let completedAt: Date?
    let messages: [CodexThreadMessage]
    let recentActivity: CompanionWorkActivity?
    let source: BoardChatSource
    /// The place of the section itself in the app's sidebar, when the app
    /// keeps one apart from the cards. Codex leaves it empty.
    let sectionOrder: Int?
    /// A work state the app reports directly. It wins over `status`.
    let reportedWorkState: CompanionWorkState?
    /// The open question to the person, while the app holds one.
    let question: BoardQuestion?
    /// What the app says it needs from the person, in one line, also when it holds no open question.
    let needsAction: String?
    /// When the chat was last on screen in its app. Codex does not save this.
    let seenAt: Date?
    /// Whether a program of the agent still holds this chat open. Nil when the app does not show it.
    let isLive: Bool?

    init(
        id: String,
        title: String,
        preview: String,
        cwd: String,
        projectName: String?,
        sectionID: String?,
        sectionName: String?,
        sectionPosition: Int?,
        isPinned: Bool,
        isArchived: Bool,
        status: CodexThreadStatus,
        latestTurnErrorCode: String?,
        updatedAt: Date,
        startedAt: Date?,
        completedAt: Date?,
        messages: [CodexThreadMessage],
        recentActivity: CompanionWorkActivity? = nil,
        source: BoardChatSource = .codex,
        sectionOrder: Int? = nil,
        reportedWorkState: CompanionWorkState? = nil,
        question: BoardQuestion? = nil,
        needsAction: String? = nil,
        seenAt: Date? = nil,
        isLive: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.preview = preview
        self.cwd = cwd
        self.projectName = projectName
        self.sectionID = sectionID
        self.sectionName = sectionName
        self.sectionPosition = sectionPosition
        self.isPinned = isPinned
        self.isArchived = isArchived
        self.status = status
        self.latestTurnErrorCode = latestTurnErrorCode
        self.updatedAt = updatedAt
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.messages = messages
        self.recentActivity = recentActivity
        self.source = source
        self.sectionOrder = sectionOrder
        self.reportedWorkState = reportedWorkState
        self.question = question
        self.needsAction = needsAction
        self.seenAt = seenAt
        self.isLive = isLive
    }

    var boardLane: String { sectionName ?? "No section" }
}

struct CodexMirrorSnapshot: Equatable {
    let isAvailable: Bool
    let threads: [CodexThreadMirror]
    let issue: String?

    static let unavailable = CodexMirrorSnapshot(
        isAvailable: false,
        threads: [],
        issue: nil
    )
}

enum OperatorMetricKind: String, Codable, CaseIterable {
    case inputTokens
    case outputTokens
    case reasoningTokens
    case cachedTokens
    case durationSeconds
}

enum OperatorEventKind: String, Codable, CaseIterable {
    case sessionStarted
    case sessionFinished
    case sessionAborted
    case skillUsed
}

enum OperatorAvailability: String, Codable, Equatable {
    case available
    case unavailable
    case permissionRequired
    case malformedSource

    var displayTitle: String {
        switch self {
        case .available: "Ready"
        case .unavailable: "Unavailable"
        case .permissionRequired: "Access needed"
        case .malformedSource: "Unreadable data"
        }
    }
}

struct HarnessCapability: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case sessions
        case tokenUsage
        case skills
        case sessionHistory
    }

    let harnessID: String
    let kind: Kind
    let isSupported: Bool

    var id: String { "\(harnessID):\(kind.rawValue)" }
}

struct OperatorSession: Codable, Equatable, Identifiable {
    let id: String
    let harnessID: String
    let harnessName: String
    let state: OperatorSessionState
    let startedAt: Date
    let endedAt: Date?
    let lastActivityAt: Date?
    let inputTokens: Int
    let outputTokens: Int
    let reasoningTokens: Int
    let cachedTokens: Int

    var totalTokens: Int {
        max(0, inputTokens) + max(0, outputTokens) + max(0, reasoningTokens)
    }

    var durationSeconds: TimeInterval {
        max(0, (endedAt ?? lastActivityAt ?? Date()).timeIntervalSince(startedAt))
    }

    var metrics: [OperatorMetric] {
        [
            OperatorMetric(sessionID: id, kind: .inputTokens, value: Double(max(0, inputTokens))),
            OperatorMetric(sessionID: id, kind: .outputTokens, value: Double(max(0, outputTokens))),
            OperatorMetric(sessionID: id, kind: .reasoningTokens, value: Double(max(0, reasoningTokens))),
            OperatorMetric(sessionID: id, kind: .cachedTokens, value: Double(max(0, cachedTokens))),
            OperatorMetric(sessionID: id, kind: .durationSeconds, value: durationSeconds)
        ]
    }
}

struct OperatorMetric: Codable, Equatable, Identifiable {
    let sessionID: String
    let kind: OperatorMetricKind
    let value: Double

    var id: String { "\(sessionID):\(kind.rawValue)" }
}

struct OperatorEvent: Codable, Equatable, Identifiable {
    let id: String
    let sessionID: String
    let harnessID: String
    let kind: OperatorEventKind
    let occurredAt: Date
}

struct OperatorSkill: Codable, Equatable, Identifiable {
    /// Stable only for this Mac. It is never sent in the iCloud summary.
    let id: String
    let sourceURL: URL
    let name: String
    let sourceGroup: String
    let fingerprint: String
    let modifiedAt: Date
}

struct OperatorSkillMetadata: Codable, Equatable {
    let skillID: String
    var isFavourite: Bool
    var tags: [String]
}

struct OperatorSkillRecord: Equatable, Identifiable {
    let skill: OperatorSkill
    let metadata: OperatorSkillMetadata
    let useCount: Int

    var id: String { skill.id }
}

struct SkillUseEvent: Codable, Equatable, Identifiable {
    let id: String
    let skillID: String
    let sessionID: String?
    let harnessID: String?
    let occurredAt: Date
}

struct OperatorAdapterSnapshot: Equatable {
    let harnessID: String
    let harnessName: String
    let availability: OperatorAvailability
    let refreshedAt: Date
    let capabilities: [HarnessCapability]
    let sessions: [OperatorSession]
    let events: [OperatorEvent]
    var issue: String? = nil
    var diagnostic: String? = nil
}

protocol OperatorAdapter {
    var harnessID: String { get }
    var harnessName: String { get }
    func snapshot() -> OperatorAdapterSnapshot
}

enum OperatorPrivacy {
    /// The companion summary must stay compact and cannot transfer any raw
    /// skill content, filesystem location, prompts, or event payload.
    static func compactTokenDelta(from sessions: [OperatorSession]) -> Int {
        sessions.reduce(0) { $0 + $1.totalTokens }
    }
}

extension OperatorSession {
    /// Codex writes tokens for each answer. `UsageStore` adds them up, and this puts the sum in place.
    var counted: OperatorSession {
        guard harnessID == "codex", let tokens = UsageCenter.tokens(of: id) else { return self }
        return OperatorSession(id: id, harnessID: harnessID, harnessName: harnessName, state: state, startedAt: startedAt, endedAt: endedAt, lastActivityAt: lastActivityAt, inputTokens: tokens.prompt, outputTokens: tokens.output - tokens.reasoning, reasoningTokens: tokens.reasoning, cachedTokens: tokens.cached)
    }

    func current(at now: Date) -> OperatorSession {
        guard state == .running,
              now.timeIntervalSince(lastActivityAt ?? startedAt) > 15 * 60 else { return self }
        return OperatorSession(id: id, harnessID: harnessID, harnessName: harnessName, state: .unknown, startedAt: startedAt, endedAt: endedAt, lastActivityAt: lastActivityAt, inputTokens: inputTokens, outputTokens: outputTokens, reasoningTokens: reasoningTokens, cachedTokens: cachedTokens)
    }

    func remoteWorkState(now _: Date = Date()) -> CompanionWorkState {
        switch state {
        case .running:
            return .active
        case .finished:
            return .finished
        case .aborted:
            return .stopped
        case .unknown:
            return .unknown
        }
    }
}

extension CodexThreadMirror {
    func remoteWorkState(now _: Date = Date()) -> CompanionWorkState {
        if let reportedWorkState { return reportedWorkState }
        if let code = latestTurnErrorCode?.trimmingCharacters(in: .whitespacesAndNewlines),
           !code.isEmpty {
            switch code {
            case "usageLimitExceeded":
                return .rateLimited
            case "serverOverloaded":
                return .waiting
            default:
                return .failed
            }
        }

        switch status {
        case .running:
            return .active
        case .finished:
            return .finished
        case .stopped:
            return .stopped
        case .waiting:
            return .waiting
        case .unknown:
            return .unknown
        }
    }

    var remoteWorkNote: String? {
        switch latestTurnErrorCode {
        case "usageLimitExceeded":
            return "Usage limit reached"
        case "serverOverloaded":
            return "Provider busy"
        case let code? where !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            return "Latest Codex turn failed"
        default:
            return nil
        }
    }
}
