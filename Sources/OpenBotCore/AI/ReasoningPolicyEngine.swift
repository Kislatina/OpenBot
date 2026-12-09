import Foundation

// MARK: - Model Reasoning Capability Detection

/// Describes whether a model supports configurable reasoning effort and disabling reasoning (`none`).
public enum ModelReasoningCapability: String, Codable, Equatable, Sendable {
    /// Supports both reasoning effort scaling and disabling reasoning (`none` / off).
    case hybrid
    /// Always-on reasoning model; reasoning cannot be fully disabled (minimum effort is `.low`).
    case alwaysOn
    /// Classic non-reasoning model; reasoning parameters should be omitted to avoid API errors.
    case unsupported
    /// Unrecognized or custom model ID; OpenBot forwards explicit settings safely.
    case unknown

    public var supportsReasoning: Bool {
        self != .unsupported
    }

    public var supportsNoReasoning: Bool {
        self == .hybrid || self == .unknown
    }

    public var badgeLabel: String {
        switch self {
        case .hybrid: "Hybrid · Off supported"
        case .alwaysOn: "Always-on · min Low"
        case .unsupported: "Standard (no reasoning)"
        case .unknown: "Custom / auto-detect"
        }
    }

    public var detailDescription: String {
        switch self {
        case .hybrid:
            "Supports full reasoning scaling and turning reasoning Off (no reasoning)."
        case .alwaysOn:
            "Always performs internal reasoning; Off/None automatically clamps to Low."
        case .unsupported:
            "Standard non-reasoning model; reasoning parameters are omitted automatically."
        case .unknown:
            "Unrecognized model ID; OpenBot will forward reasoning settings when supported by the provider."
        }
    }

    /// Clamps a desired concrete effort to what this model capability actually supports.
    public func clamp(
        _ effort: ResolvedReasoningEffort,
        allowNoReasoning: Bool = true
    ) -> (effort: ResolvedReasoningEffort?, wasClamped: Bool) {
        switch self {
        case .unsupported:
            return (nil, true)
        case .alwaysOn:
            if effort == .none || effort == .minimal {
                return (.low, true)
            }
            return (effort, false)
        case .hybrid, .unknown:
            if effort == .none && !allowNoReasoning {
                return (.minimal, true)
            }
            return (effort, false)
        }
    }

    /// Detects reasoning capabilities from the model identifier and provider.
    public static func detect(model: String, provider: AIProviderKind = .openRouter) -> ModelReasoningCapability {
        let raw = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty else { return .unknown }

        // Explicit `:thinking` variant suffix (e.g. anthropic/claude-3.7-sonnet:thinking) is always-on.
        if raw.hasSuffix(":thinking") || raw.contains(":thinking-") {
            return .alwaysOn
        }

        // Strip provider prefix (e.g. "openai/o3-mini" -> "o3-mini") and OpenRouter suffixes (":nitro", ":floor", ":free")
        let withoutSuffix = raw.split(separator: ":", maxSplits: 1).first.map(String.init) ?? raw
        let slug = withoutSuffix.split(separator: "/").last.map(String.init) ?? withoutSuffix

        // 1. Always-on reasoning models (cannot disable reasoning completely)
        let alwaysOnPrefixes = [
            "o1", "o3", "o4-mini", "o4",
            "deepseek-r1", "deepseek-reasoner",
            "qwq", "qvq", "marco-o1", "skywork-o1"
        ]
        for prefix in alwaysOnPrefixes {
            if slug == prefix || slug.hasPrefix("\(prefix)-") || slug.hasPrefix("\(prefix).") || slug.hasPrefix("\(prefix)_") {
                return .alwaysOn
            }
        }
        if slug.contains("gemini-2.0-flash-thinking") || slug.contains("sonar-reasoning") {
            return .alwaysOn
        }

        // 2. Hybrid reasoning models (support both scaled reasoning and turning reasoning Off / none)
        let hybridMarkers = [
            "claude-3.7", "claude-3-7",
            "claude-4", "claude-sonnet-4", "claude-opus-4", "claude-haiku-4",
            "gemini-2.5", "gemini-3", "gemini-4",
            "gpt-5", "gpt-6",
            "qwen3", "qwen-3",
            "deepseek-v3.1", "deepseek-v3.2", "deepseek-v4", "deepseek-chat-v3.1", "deepseek-chat-v3.2",
            "grok-3", "grok-4",
            "glm-4.5", "glm-4.6", "glm-5",
            "minimax-m1", "minimax-m2",
            "kimi-k2", "gpt-oss", "magistral", "seed-thinking"
        ]
        if hybridMarkers.contains(where: { slug.contains($0) }) {
            return .hybrid
        }

        // 3. Known standard (non-reasoning) models
        let unsupportedMarkers = [
            "gpt-4o", "gpt-4-turbo", "gpt-4-", "gpt-3.5",
            "claude-3.5", "claude-3-5", "claude-3-opus", "claude-3-sonnet", "claude-3-haiku", "claude-2",
            "gemini-1.5", "gemini-2.0-flash", "gemini-1.0",
            "llama-3", "llama3", "llama-2",
            "mistral-large", "mistral-medium", "mistral-small", "mixtral",
            "command-r", "deepseek-v2", "qwen2.5", "qwen-2.5", "phi-3"
        ]
        if unsupportedMarkers.contains(where: { slug.contains($0) }) {
            return .unsupported
        }
        // Plain deepseek-v3 (without .1 / .2) is non-reasoning
        if slug == "deepseek-v3" || slug == "deepseek-chat" {
            return .unsupported
        }

        // Local Ollama unknown models default to unknown (safe passthrough)
        _ = provider
        return .unknown
    }
}

// MARK: - Task Complexity & Resolution Result

public enum ReasoningTaskComplexity: String, Codable, CaseIterable, Sendable, Comparable {
    case trivial = "trivial"
    case simple = "simple"
    case moderate = "moderate"
    case complex = "complex"
    case critical = "critical"

    private var rank: Int {
        switch self {
        case .trivial: 0
        case .simple: 1
        case .moderate: 2
        case .complex: 3
        case .critical: 4
        }
    }

    public static func < (lhs: ReasoningTaskComplexity, rhs: ReasoningTaskComplexity) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum ReasoningDecisionSource: String, Codable, Equatable, Sendable {
    case manual = "manual"
    case decisionModel = "decision_model"
    case heuristicFallback = "heuristic_fallback"
    case modelUnsupported = "model_unsupported"

    public var shortLabel: String {
        switch self {
        case .manual: "Manual"
        case .decisionModel: "Decision"
        case .heuristicFallback: "Auto-Local"
        case .modelUnsupported: "Unsupported"
        }
    }
}

public struct ReasoningResolution: Equatable, Sendable {
    public let requestedLevel: ModelReasoningLevel
    public let effectiveEffort: ResolvedReasoningEffort?
    public let capability: ModelReasoningCapability
    public let source: ReasoningDecisionSource
    public let goal: ReasoningOptimizationGoal
    public let complexity: ReasoningTaskComplexity?
    public let needsReasoningProbability: Double?
    public let confidence: Double?
    public let wasClamped: Bool
    public let reason: String

    public init(
        requestedLevel: ModelReasoningLevel,
        effectiveEffort: ResolvedReasoningEffort?,
        capability: ModelReasoningCapability,
        source: ReasoningDecisionSource,
        goal: ReasoningOptimizationGoal,
        complexity: ReasoningTaskComplexity? = nil,
        needsReasoningProbability: Double? = nil,
        confidence: Double? = nil,
        wasClamped: Bool = false,
        reason: String
    ) {
        self.requestedLevel = requestedLevel
        self.effectiveEffort = effectiveEffort
        self.capability = capability
        self.source = source
        self.goal = goal
        self.complexity = complexity
        self.needsReasoningProbability = needsReasoningProbability
        self.confidence = confidence
        self.wasClamped = wasClamped
        self.reason = reason
    }

    /// Short status string for logs, chat pills, and `/reasoning`.
    public var compactSummary: String {
        guard let effort = effectiveEffort else {
            return "Standard (no reasoning)"
        }
        switch source {
        case .manual:
            return wasClamped ? "\(effort.shortName) (clamped)" : "\(effort.shortName) (Manual)"
        case .decisionModel:
            let comp = complexity.map { " · \($0.rawValue)" } ?? ""
            return "Auto → \(effort.shortName) (\(goal.shortName)\(comp))"
        case .heuristicFallback:
            let comp = complexity.map { " · \($0.rawValue)" } ?? ""
            return "Auto → \(effort.shortName) (\(goal.shortName) local\(comp))"
        case .modelUnsupported:
            return "Standard (no reasoning)"
        }
    }
}

// MARK: - Reasoning Policy Engine

/// Resolves concrete model reasoning effort for each turn, combining:
/// 1. Manual overrides (`.none` ... `.max`) with capability clamping,
/// 2. Auto mode powered by `DecisionModelClient` (single forward pass, zero output tokens),
/// 3. Optimization goal policy (`cheapest`, `balanced`, `bestEffort`),
/// 4. Fast deterministic local heuristic fallback when Decision Model is disabled or unreachable.
public enum ReasoningPolicyEngine {

    /// Resolves the effective reasoning effort for a turn.
    public static func resolve(
        aiConfig: AIRoutingConfig,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?,
        model: String,
        userPrompt: String,
        conversationTurns: Int = 0,
        hasAttachments: Bool = false,
        hasTools: Bool = true,
        isBackgroundTask: Bool = false,
        decisionClient: DecisionModelClient = DecisionModelClient()
    ) async -> ReasoningResolution {
        let reasoningConfig = aiConfig.reasoning
        let capability = ModelReasoningCapability.detect(model: model, provider: aiConfig.provider)

        // Short-circuit for standard non-reasoning models (zero wasted Decision API calls).
        if capability == .unsupported {
            return ReasoningResolution(
                requestedLevel: reasoningConfig.level,
                effectiveEffort: nil,
                capability: capability,
                source: .modelUnsupported,
                goal: reasoningConfig.optimizationGoal,
                wasClamped: reasoningConfig.level != .none,
                reason: "\(model) is a standard non-reasoning model; reasoning parameters omitted."
            )
        }

        // Manual level mode
        if let fixed = reasoningConfig.level.fixedEffort {
            // Respect explicit user `.none` even if `allowNoReasoning` is false for auto mode;
            // only clamp when the model hardware/API itself cannot disable reasoning (`.alwaysOn`).
            let (clamped, wasClamped) = capability.clamp(fixed, allowNoReasoning: true)
            let reason: String
            if wasClamped, let clamped {
                reason = "Manual \(fixed.shortName) clamped to \(clamped.shortName) because \(model) does not support disabling reasoning."
            } else {
                reason = "Manual reasoning level set to \(fixed.shortName)."
            }
            return ReasoningResolution(
                requestedLevel: reasoningConfig.level,
                effectiveEffort: clamped,
                capability: capability,
                source: .manual,
                goal: reasoningConfig.optimizationGoal,
                wasClamped: wasClamped,
                reason: reason
            )
        }

        // Auto mode: consult Decision Model when enabled and configured
        let effectiveAllowNoReasoning = reasoningConfig.allowNoReasoning && capability.supportsNoReasoning
        let canCallDecision = decisionConfig.enabled
            && decisionConfig.useForReasoningSelection
            && (decisionConfig.provider == .customDecisionAPI
                || !(decisionAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true))

        if canCallDecision {
            let trimmedPrompt = String(userPrompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
            let decisionInput = """
            Target primary model: \(model) (capability: \(capability.rawValue), supports_no_reasoning: \(effectiveAllowNoReasoning))
            Optimization goal: \(reasoningConfig.optimizationGoal.rawValue)
            Context: turns=\(conversationTurns), has_attachments=\(hasAttachments), has_tools=\(hasTools), background_task=\(isBackgroundTask)

            User request:
            \(trimmedPrompt.isEmpty ? "(empty)" : trimmedPrompt)
            """
            let questions = DecisionModelClient.reasoningRoutingQuestions(
                goal: reasoningConfig.optimizationGoal,
                supportsNoReasoning: effectiveAllowNoReasoning
            )
            if let response = try? await decisionClient.decide(
                config: decisionConfig,
                apiKey: decisionAPIKey,
                input: decisionInput,
                questions: questions
            ) {
                let complexity = response.answers["task_complexity"]?.choice
                    .flatMap(ReasoningTaskComplexity.init(rawValue:)) ?? .moderate
                let needsProb = response.answers["needs_reasoning"]?.noul ?? 0.5
                let recChoice = response.answers["recommended_effort"]?.choice
                    .flatMap(ResolvedReasoningEffort.init(rawValue:))
                let recConf = response.answers["recommended_effort"]?.confidence ?? 0.0
                let complexityConf = response.answers["task_complexity"]?.confidence ?? 0.0

                let mapped = mapToEffort(
                    complexity: complexity,
                    needsReasoningProbability: needsProb,
                    recommendedEffort: recChoice,
                    recommendedConfidence: recConf,
                    goal: reasoningConfig.optimizationGoal,
                    allowNoReasoning: effectiveAllowNoReasoning,
                    capability: capability,
                    isBackgroundTask: isBackgroundTask
                )
                return ReasoningResolution(
                    requestedLevel: .auto,
                    effectiveEffort: mapped.effort,
                    capability: capability,
                    source: .decisionModel,
                    goal: reasoningConfig.optimizationGoal,
                    complexity: complexity,
                    needsReasoningProbability: needsProb,
                    confidence: max(recConf, complexityConf),
                    wasClamped: mapped.wasClamped,
                    reason: mapped.reason
                )
            }
        }

        // Local deterministic heuristic fallback (works offline or when Decision API is disabled/unavailable)
        let heuristic = estimateComplexityHeuristically(
            userPrompt: userPrompt,
            conversationTurns: conversationTurns,
            hasAttachments: hasAttachments,
            hasTools: hasTools
        )
        let mapped = mapToEffort(
            complexity: heuristic.complexity,
            needsReasoningProbability: heuristic.needsReasoningProbability,
            recommendedEffort: nil,
            recommendedConfidence: 0.0,
            goal: reasoningConfig.optimizationGoal,
            allowNoReasoning: effectiveAllowNoReasoning,
            capability: capability,
            isBackgroundTask: isBackgroundTask
        )
        return ReasoningResolution(
            requestedLevel: .auto,
            effectiveEffort: mapped.effort,
            capability: capability,
            source: .heuristicFallback,
            goal: reasoningConfig.optimizationGoal,
            complexity: heuristic.complexity,
            needsReasoningProbability: heuristic.needsReasoningProbability,
            confidence: nil,
            wasClamped: mapped.wasClamped,
            reason: "\(mapped.reason) (local heuristic fallback)"
        )
    }

    /// Deterministic Goal Policy Matrix: combines task complexity, `needs_reasoning` probability,
    /// optional Decision Model recommendation, and optimization goal (`cheapest` / `balanced` / `bestEffort`).
    public static func mapToEffort(
        complexity: ReasoningTaskComplexity,
        needsReasoningProbability: Double,
        recommendedEffort: ResolvedReasoningEffort?,
        recommendedConfidence: Double,
        goal: ReasoningOptimizationGoal,
        allowNoReasoning: Bool,
        capability: ModelReasoningCapability,
        isBackgroundTask: Bool = false
    ) -> (effort: ResolvedReasoningEffort?, wasClamped: Bool, reason: String) {
        let p = max(0.0, min(1.0, needsReasoningProbability))
        var target: ResolvedReasoningEffort

        switch goal {
        case .cheapest:
            // Aggressively minimize reasoning spend; turn reasoning Off on trivial/simple turns.
            switch complexity {
            case .trivial:
                target = .none
            case .simple:
                target = (p >= 0.70) ? .minimal : .none
            case .moderate:
                target = (p >= 0.75) ? .low : .minimal
            case .complex:
                target = .medium
            case .critical:
                target = .high
            }
            // If Decision Model confidently suggests an even lower effort, honor the cost saving.
            if let rec = recommendedEffort, recommendedConfidence >= 0.75, rec < target {
                target = rec
            }
            if isBackgroundTask && target > .low {
                target = .low
            }

        case .balanced:
            // Proportional effort matching task complexity.
            switch complexity {
            case .trivial:
                target = (p >= 0.55) ? .minimal : .none
            case .simple:
                target = (p < 0.25) ? .none : .low
            case .moderate:
                target = .medium
            case .complex:
                target = .high
            case .critical:
                target = .max
            }
            // Allow high-confidence Decision Model recommendation to nudge by at most one step.
            if let rec = recommendedEffort, recommendedConfidence >= 0.80 {
                if rec > target {
                    target = stepUp(target)
                } else if rec < target {
                    target = stepDown(target)
                }
            }
            if isBackgroundTask && target > .medium {
                target = .medium
            }

        case .bestEffort:
            // Maximize reasoning depth and accuracy; rarely drops below Medium.
            switch complexity {
            case .trivial:
                target = (p < 0.20) ? .low : .medium
            case .simple:
                target = (p >= 0.65) ? .high : .medium
            case .moderate:
                target = .high
            case .complex:
                target = (p >= 0.80) ? .max : .high
            case .critical:
                target = .max
            }
            // If Decision Model confidently recommends even higher effort, honor it.
            if let rec = recommendedEffort, recommendedConfidence >= 0.70, rec > target {
                target = rec
            }
        }

        let (clamped, wasClamped) = capability.clamp(target, allowNoReasoning: allowNoReasoning)
        let probPct = Int((p * 100).rounded())
        let clampNote = wasClamped && clamped != nil ? " (clamped from \(target.shortName))" : ""
        let reason = "Goal=\(goal.shortName), complexity=\(complexity.rawValue), needs_reasoning=\(probPct)% → \(clamped?.shortName ?? "omitted")\(clampNote)."
        return (clamped, wasClamped, reason)
    }

    /// Fast, zero-network complexity heuristic used as a safe fallback when Decision Model is unavailable.
    public static func estimateComplexityHeuristically(
        userPrompt: String,
        conversationTurns: Int = 0,
        hasAttachments: Bool = false,
        hasTools: Bool = true
    ) -> (complexity: ReasoningTaskComplexity, needsReasoningProbability: Double) {
        let trimmed = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count

        // Ultra-short greetings / acknowledgements
        let trivialPhrases: Set<String> = [
            "hi", "hello", "hey", "ok", "okay", "thanks", "thank you", "thx", "yes", "no", "yep", "nope", "cool", "great", "ping",
            "привет", "хай", "ок", "окей", "спасибо", "спс", "да", "нет", "понятно", "ясно", "хорошо", "круто"
        ]
        let strippedPunct = lower.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        if trivialPhrases.contains(strippedPunct) || (wordCount <= 3 && !hasAttachments && !lower.contains("?")) {
            return (.trivial, 0.08)
        }

        var score = 0
        if wordCount >= 180 { score += 3 }
        else if wordCount >= 60 { score += 2 }
        else if wordCount >= 20 { score += 1 }

        if trimmed.contains("```") { score += 2 }
        if hasAttachments { score += 1 }
        if conversationTurns >= 10 { score += 1 }

        let highComplexitySignals = [
            "architect", "architecture", "refactor", "debug", "race condition", "deadlock",
            "algorithm", "complexity", "proof", "theorem", "optimize", "benchmark", "security audit",
            "migration", "trade-off", "tradeoff", "root cause", "memory leak", "concurrency",
            "архитектур", "рефактор", "дебаг", "отлад", "алгоритм", "оптимиз", "докаж", "уязвим", "миграц"
        ]
        let moderateSignals = [
            "implement", "write a", "create a", "compare", "analyze", "plan", "design", "explain why",
            "fix", "error", "bug", "test", "script", "sql", "regex", "json", "api",
            "напиши", "сделай", "реализуй", "сравни", "проанализ", "спланир", "исправь", "ошибк", "баг", "добавь"
        ]

        let highHits = highComplexitySignals.filter { lower.contains($0) }.count
        let modHits = moderateSignals.filter { lower.contains($0) }.count
        score += min(4, highHits * 2)
        score += min(2, modHits)
        if !hasTools { score = max(0, score - 1) }

        switch score {
        case ...0:
            return (.simple, 0.25)
        case 1...2:
            return (.simple, 0.45)
        case 3...4:
            return (.moderate, 0.72)
        case 5...6:
            return (.complex, 0.88)
        default:
            return (.critical, 0.95)
        }
    }

    private static func stepUp(_ effort: ResolvedReasoningEffort) -> ResolvedReasoningEffort {
        switch effort {
        case .none: .minimal
        case .minimal: .low
        case .low: .medium
        case .medium: .high
        case .high: .max
        case .max: .max
        }
    }

    private static func stepDown(_ effort: ResolvedReasoningEffort) -> ResolvedReasoningEffort {
        switch effort {
        case .none: .none
        case .minimal: .none
        case .low: .minimal
        case .medium: .low
        case .high: .medium
        case .max: .high
        }
    }
}
