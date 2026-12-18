import Foundation

// MARK: - Decision Layer Contracts & Governance

/// Identifies the specific decision contract being evaluated.
public enum DecisionKind: String, Codable, CaseIterable, Sendable {
    case taskContinuity = "task_continuity"
    case historyRecovery = "history_recovery"
    case clarificationBinding = "clarification_binding"
    case agentCoordination = "agent_coordination"
}

/// Reason a Decision call fell back to deterministic code policy.
public enum DecisionFallbackReason: String, Codable, Equatable, Sendable {
    case none = "none"
    case deterministicSkip = "deterministic_skip"
    case modelUnavailable = "model_unavailable"
    case timeout = "timeout"
    case emptyResponse = "empty_response"
    case malformedSchema = "malformed_schema"
    case invalidReference = "invalid_reference"
    case staleState = "stale_state"
    case budgetExhausted = "budget_exhausted"
    case cancelled = "cancelled"
    case lookupFailed = "lookup_failed"
}

/// Safe diagnostic record for a Decision step.
/// Never stores user text, memory contents, evidence bodies, or credentials.
public struct DecisionDiagnostics: Equatable, Sendable {
    public let kind: DecisionKind
    public let route: String
    public let usedModel: Bool
    public let modelID: String?
    public let fallbackReason: DecisionFallbackReason
    public let latencyMs: Int
    public let inputBytes: Int
    public let usage: TokenUsage?

    public init(
        kind: DecisionKind,
        route: String,
        usedModel: Bool,
        modelID: String? = nil,
        fallbackReason: DecisionFallbackReason = .none,
        latencyMs: Int = 0,
        inputBytes: Int = 0,
        usage: TokenUsage? = nil
    ) {
        self.kind = kind
        self.route = route
        self.usedModel = usedModel
        self.modelID = modelID
        self.fallbackReason = fallbackReason
        self.latencyMs = max(0, latencyMs)
        self.inputBytes = max(0, inputBytes)
        self.usage = usage
    }
}

/// Wrapper pairing a typed Decision outcome with safe diagnostics.
public struct DecisionOutcome<Value: Equatable & Sendable>: Equatable, Sendable {
    public let value: Value
    public let diagnostics: DecisionDiagnostics

    public init(value: Value, diagnostics: DecisionDiagnostics) {
        self.value = value
        self.diagnostics = diagnostics
    }
}

// MARK: - Contract 1: Task Continuity (keep / compact / fresh / ask)

public struct TaskContinuityRequest: Equatable, Sendable {
    public let activeTaskID: String
    public let cardJSON: String
    public let goalExcerpt: String
    public let state: String
    public let openQuestion: String
    public let incomingExcerpt: String
    public let explicitKeep: Bool

    public init(
        activeTaskID: String,
        cardJSON: String,
        goalExcerpt: String,
        state: String,
        openQuestion: String,
        incomingExcerpt: String,
        explicitKeep: Bool = false
    ) {
        self.activeTaskID = activeTaskID
        self.cardJSON = cardJSON
        self.goalExcerpt = goalExcerpt
        self.state = state
        self.openQuestion = openQuestion
        self.incomingExcerpt = incomingExcerpt
        self.explicitKeep = explicitKeep
    }
}

public enum TaskContinuityAction: String, Codable, CaseIterable, Equatable, Sendable {
    case keep
    case compact
    case fresh
    case ask
}

public struct TaskContinuityProposal: Equatable, Sendable {
    public let action: TaskContinuityAction
    public let referencedTaskID: String?

    public init(action: TaskContinuityAction, referencedTaskID: String? = nil) {
        self.action = action
        self.referencedTaskID = referencedTaskID
    }
}

/// Code-applied continuity resolution including safe fallback paths.
public enum TaskContinuityResolution: Equatable, Sendable {
    case proposal(TaskContinuityProposal)
    /// Standalone read-only fallback: run in an isolated context with technically read-only tools,
    /// without archiving or mutating the active task.
    case readOnlyIsolatedFallback
    /// Ambiguous fallback: run allowed evidence lookup and ask one concrete clarification question,
    /// preserving the original request and active task.
    case clarifyWithLookupFallback
}

// MARK: - Contract 2: History Recovery (resolve ambiguity from allowed evidence)

public struct HistoryRecoveryRequest: Equatable, Sendable {
    public let activeTaskID: String
    public let cardJSON: String
    public let incomingExcerpt: String
    public let evidence: [SessionMemoryStore.RoutingQuote]

    public init(
        activeTaskID: String,
        cardJSON: String,
        incomingExcerpt: String,
        evidence: [SessionMemoryStore.RoutingQuote]
    ) {
        self.activeTaskID = activeTaskID
        self.cardJSON = cardJSON
        self.incomingExcerpt = incomingExcerpt
        self.evidence = evidence
    }
}

public enum HistoryRecoveryAction: String, Codable, CaseIterable, Equatable, Sendable {
    case keep
    case compact
    case fresh
    case ask
}

public struct HistoryRecoveryProposal: Equatable, Sendable {
    public let action: HistoryRecoveryAction
    public let question: String?
    public let usedEvidenceSources: [String]

    public init(
        action: HistoryRecoveryAction,
        question: String? = nil,
        usedEvidenceSources: [String] = []
    ) {
        self.action = action
        self.question = question
        self.usedEvidenceSources = usedEvidenceSources
    }
}

// MARK: - Contract 3: Clarification Binding (bind reply to pending clarification)

public struct ClarificationBindingRequest: Equatable, Sendable {
    public let activeTaskID: String
    public let cardJSON: String
    public let pendingRequest: String
    public let pendingQuestion: String
    public let incomingExcerpt: String
    public let explicitKeep: Bool

    public init(
        activeTaskID: String,
        cardJSON: String,
        pendingRequest: String,
        pendingQuestion: String,
        incomingExcerpt: String,
        explicitKeep: Bool = false
    ) {
        self.activeTaskID = activeTaskID
        self.cardJSON = cardJSON
        self.pendingRequest = pendingRequest
        self.pendingQuestion = pendingQuestion
        self.incomingExcerpt = incomingExcerpt
        self.explicitKeep = explicitKeep
    }
}

public enum ClarificationBindingAction: String, Codable, CaseIterable, Equatable, Sendable {
    case answer
    case keep
    case compact
    case fresh
    case ask
}

public struct ClarificationBindingProposal: Equatable, Sendable {
    public let action: ClarificationBindingAction
    public let referencedTaskID: String?

    public init(action: ClarificationBindingAction, referencedTaskID: String? = nil) {
        self.action = action
        self.referencedTaskID = referencedTaskID
    }
}

// MARK: - Contract 4: Agent Coordination (direct / consult / delegate)

public struct DecisionSpecialistSummary: Codable, Equatable, Sendable {
    public let name: String
    public let scopeTitle: String
    public let activeTaskID: String?
    public let activeTaskGoal: String?
    public let isBusy: Bool
    public let acceptsConsultations: Bool

    public init(
        name: String,
        scopeTitle: String,
        activeTaskID: String? = nil,
        activeTaskGoal: String? = nil,
        isBusy: Bool = false,
        acceptsConsultations: Bool = false
    ) {
        self.name = name
        self.scopeTitle = scopeTitle
        self.activeTaskID = activeTaskID
        self.activeTaskGoal = activeTaskGoal
        self.isBusy = isBusy
        self.acceptsConsultations = acceptsConsultations
    }
}

public struct AgentCoordinationRequest: Equatable, Sendable {
    public let incomingExcerpt: String
    public let specialists: [DecisionSpecialistSummary]
    public let allowDelegation: Bool
    public let allowConsultation: Bool

    public init(
        incomingExcerpt: String,
        specialists: [DecisionSpecialistSummary],
        allowDelegation: Bool = true,
        allowConsultation: Bool = true
    ) {
        self.incomingExcerpt = incomingExcerpt
        self.specialists = specialists
        self.allowDelegation = allowDelegation
        self.allowConsultation = allowConsultation
    }
}

public enum AgentCoordinationMode: String, Codable, CaseIterable, Equatable, Sendable {
    case direct
    case consult
    case delegate
}

public struct AgentCoordinationProposal: Equatable, Sendable {
    public let mode: AgentCoordinationMode
    public let targetAgent: String?
    public let contextMode: AssignmentDialogue.Mode?
    public let taskID: String?

    public init(
        mode: AgentCoordinationMode,
        targetAgent: String? = nil,
        contextMode: AssignmentDialogue.Mode? = nil,
        taskID: String? = nil
    ) {
        self.mode = mode
        self.targetAgent = targetAgent
        self.contextMode = contextMode
        self.taskID = taskID
    }
}

// MARK: - Technical Read-Only Fallback Policy (Code-Enforced)

/// Strictly code-enforced tool allowlist for read-only fallback execution.
/// The model is NEVER trusted to decide whether a tool is safe.
public enum DecisionReadOnlyPolicy {
    /// Tools permitted in read-only fallback mode (no writes, no sends, no shell/VM, no delegation).
    public static let allowedToolNames: Set<String> = [
        "CONNECTOR_QUERY",
        "TASK_LEDGER",
        "LOOP_LIST",
        "PRIMARY_TG",
        "MEMORY_READ",
        "MEMORY_SEARCH",
        "SESSION_SEARCH",
        "SESSION_RECENT",
        "WEB_SEARCH",
        "WEB_FETCH",
        "SKILL_READ",
        "DOCTOR",
        "AUDIT_LOG"
    ]

    /// Verifies both the tool name and its specific payload sub-action to guarantee zero side effects.
    public static func permits(tag: String, payload: String) -> Bool {
        let normalized = tag.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard allowedToolNames.contains(normalized) else { return false }

        switch normalized {
        case "CONNECTOR_QUERY":
            guard let action = try? PersonalConnectorsPlugin.parseAgentQuery(payload) else { return false }
            switch action {
            case .mail, .calendar, .notes:
                return true
            default:
                return false
            }

        case "TASK_LEDGER":
            if case .success(.list) = TaskLedgerToolAction.parse(from: payload) {
                return true
            }
            return false

        case "PRIMARY_TG":
            guard let query = PrimaryTelegramQuery.parse(payload) else { return false }
            return query.action != .transcribeVoice && !query.transcribeVoice

        case "LOOP_LIST", "MEMORY_READ", "MEMORY_SEARCH", "SESSION_SEARCH", "SESSION_RECENT",
             "WEB_SEARCH", "WEB_FETCH", "SKILL_READ", "DOCTOR", "AUDIT_LOG":
            return true

        default:
            return false
        }
    }

    public static func denialReason(for tag: String) -> String {
        "[READ_ONLY_FALLBACK] Tool \(tag.uppercased()) is blocked in read-only fallback mode. Only explicitly permitted read operations are allowed."
    }
}
