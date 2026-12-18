import Foundation

// MARK: - AI Provider & Model Routing

public enum AIProviderKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case openRouter = "openrouter"
    case anthropic = "anthropic"
    case openAI = "openai"
    case ollama = "ollama"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openRouter: "OpenRouter"
        case .anthropic: "Anthropic / Claude API"
        case .openAI: "OpenAI API"
        case .ollama: "Ollama (Local)"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openRouter: "https://openrouter.ai/api/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .openAI: "https://api.openai.com/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        }
    }
}

/// OpenRouter upstream provider routing strategy (Balanced, Nitro/Fastest, Low Latency, Floor/Cheapest).
public enum OpenRouterRoutingMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case balanced = "balanced"
    case nitro = "nitro"
    case fastestThroughput = "throughput"
    case lowestLatency = "latency"
    case floor = "floor"
    case cheapestPrice = "price"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .balanced: "Balanced (Default · Any)"
        case .nitro: "Nitro (Fastest + Priority)"
        case .fastestThroughput: "Fastest (Throughput)"
        case .lowestLatency: "Lowest Latency (TTFT)"
        case .floor: "Floor (Cheapest + Flex)"
        case .cheapestPrice: "Cheapest (Price)"
        }
    }

    public var subtitle: String {
        switch self {
        case .balanced:
            "OpenRouter default load balancing across price, speed, and uptime"
        case .nitro:
            "Appends :nitro to prioritize highest throughput including priority-tier providers"
        case .fastestThroughput:
            "Sorts standard providers by highest output tokens/sec (provider.sort = throughput)"
        case .lowestLatency:
            "Sorts standard providers by lowest time-to-first-token (provider.sort = latency)"
        case .floor:
            "Appends :floor to prioritize lowest cost including flex-tier providers"
        case .cheapestPrice:
            "Sorts standard providers by lowest token price (provider.sort = price)"
        }
    }
}

/// Optional OpenRouter upstream provider routing preferences attached to `/chat/completions`.
public struct OpenRouterProviderPreferences: Codable, Equatable, Sendable {
    /// High-level routing mode: balanced, nitro, throughput, latency, floor, or price.
    public var routingMode: OpenRouterRoutingMode
    /// Optional ordered list of preferred provider slugs (e.g. ["DeepInfra", "Fireworks"]).
    public var preferredProviders: [String]
    /// Optional allowlist of provider slugs (`provider.only`).
    public var onlyProviders: [String]
    /// Optional blocklist of provider slugs (`provider.ignore`).
    public var ignoredProviders: [String]
    /// Allow OpenRouter to fall back to other providers if preferred ones fail or rate-limit.
    public var allowFallbacks: Bool
    /// Restrict routing to providers that do not collect/log prompt data (`data_collection: "deny"`).
    public var denyDataCollection: Bool

    public init(
        routingMode: OpenRouterRoutingMode = .balanced,
        preferredProviders: [String] = [],
        onlyProviders: [String] = [],
        ignoredProviders: [String] = [],
        allowFallbacks: Bool = true,
        denyDataCollection: Bool = false
    ) {
        self.routingMode = routingMode
        self.preferredProviders = Self.normalizeProviderList(preferredProviders)
        self.onlyProviders = Self.normalizeProviderList(onlyProviders)
        self.ignoredProviders = Self.normalizeProviderList(ignoredProviders)
        self.allowFallbacks = allowFallbacks
        self.denyDataCollection = denyDataCollection
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.routingMode = try c.decodeIfPresent(OpenRouterRoutingMode.self, forKey: .routingMode) ?? .balanced
        self.preferredProviders = Self.normalizeProviderList(
            try c.decodeIfPresent([String].self, forKey: .preferredProviders) ?? []
        )
        self.onlyProviders = Self.normalizeProviderList(
            try c.decodeIfPresent([String].self, forKey: .onlyProviders) ?? []
        )
        self.ignoredProviders = Self.normalizeProviderList(
            try c.decodeIfPresent([String].self, forKey: .ignoredProviders) ?? []
        )
        self.allowFallbacks = try c.decodeIfPresent(Bool.self, forKey: .allowFallbacks) ?? true
        self.denyDataCollection = try c.decodeIfPresent(Bool.self, forKey: .denyDataCollection) ?? false
    }

    /// True when all fields are at their default values (no routing override needed).
    public var isDefault: Bool {
        routingMode == .balanced
            && preferredProviders.isEmpty
            && onlyProviders.isEmpty
            && ignoredProviders.isEmpty
            && allowFallbacks
            && !denyDataCollection
    }

    /// Parses a comma-separated string of provider names/slugs into a clean, deduplicated array.
    public static func parseProviderList(_ raw: String) -> [String] {
        normalizeProviderList(raw.split(separator: ",").map(String.init))
    }

    /// Formats a provider list as a comma-separated string for text fields.
    public static func formatProviderList(_ providers: [String]) -> String {
        normalizeProviderList(providers).joined(separator: ", ")
    }

    public static func normalizeProviderList(_ providers: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in providers {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

// MARK: - Model Reasoning Configuration

/// Concrete reasoning effort sent to inference providers (excludes `.auto`).
public enum ResolvedReasoningEffort: String, Codable, CaseIterable, Sendable, Comparable, Identifiable {
    case none = "none"
    case minimal = "minimal"
    case low = "low"
    case medium = "medium"
    case high = "high"
    case max = "max"

    public var id: String { rawValue }

    private var rank: Int {
        switch self {
        case .none: 0
        case .minimal: 1
        case .low: 2
        case .medium: 3
        case .high: 4
        case .max: 5
        }
    }

    public static func < (lhs: ResolvedReasoningEffort, rhs: ResolvedReasoningEffort) -> Bool {
        lhs.rank < rhs.rank
    }

    public var displayName: String {
        switch self {
        case .none: "Off (No Reasoning)"
        case .minimal: "Minimal"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .max: "Max"
        }
    }

    public var shortName: String {
        switch self {
        case .none: "Off"
        case .minimal: "Minimal"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .max: "Max"
        }
    }

    /// OpenRouter `reasoning.effort` string (`none`, `minimal`, `low`, `medium`, `high`, `xhigh`).
    public var openRouterEffortValue: String {
        switch self {
        case .none: "none"
        case .minimal: "minimal"
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        case .max: "xhigh"
        }
    }

    /// OpenAI `reasoning_effort` string.
    public var openAIEffortValue: String {
        switch self {
        case .none: "none"
        case .minimal: "minimal"
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        case .max: "xhigh"
        }
    }

    /// Anthropic extended-thinking `budget_tokens` (nil when reasoning is disabled).
    public var anthropicBudgetTokens: Int? {
        switch self {
        case .none: nil
        case .minimal: 1024
        case .low: 2048
        case .medium: 6144
        case .high: 16384
        case .max: 32768
        }
    }

    /// Ollama OpenAI-compatible `reasoning_effort` string (`none`, `low`, `medium`, `high`).
    public var ollamaEffortValue: String {
        switch self {
        case .none: "none"
        case .minimal, .low: "low"
        case .medium: "medium"
        case .high, .max: "high"
        }
    }
}

/// User-facing model reasoning level setting (includes `.auto` managed by the Decision Model).
public enum ModelReasoningLevel: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto = "auto"
    case none = "none"
    case minimal = "minimal"
    case low = "low"
    case medium = "medium"
    case high = "high"
    case max = "max"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "Auto (Decision Model)"
        case .none: "Off (No Reasoning)"
        case .minimal: "Minimal"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .max: "Max"
        }
    }

    public var shortName: String {
        switch self {
        case .auto: "Auto"
        case .none: "Off"
        case .minimal: "Min"
        case .low: "Low"
        case .medium: "Med"
        case .high: "High"
        case .max: "Max"
        }
    }

    public var subtitle: String {
        switch self {
        case .auto:
            "Decision Model dynamically picks reasoning effort per turn based on complexity and optimization goal"
        case .none:
            "Disables internal thinking when the model supports turning reasoning off (fastest & lowest cost)"
        case .minimal:
            "Tiny thinking budget for quick sanity checks with minimal latency"
        case .low:
            "Light reasoning for straightforward questions and routine tool calls"
        case .medium:
            "Balanced everyday reasoning for coding, synthesis, and multi-step tasks"
        case .high:
            "Deep multi-step reasoning for debugging, architecture, and complex analysis"
        case .max:
            "Maximum reasoning budget for the hardest problems (highest latency and token usage)"
        }
    }

    /// Returns the concrete `ResolvedReasoningEffort` for manual modes, or `nil` for `.auto`.
    public var fixedEffort: ResolvedReasoningEffort? {
        switch self {
        case .auto: nil
        case .none: ResolvedReasoningEffort.none
        case .minimal: .minimal
        case .low: .low
        case .medium: .medium
        case .high: .high
        case .max: .max
        }
    }

    /// Parses user CLI/slash-command aliases (e.g. `off`, `none`, `auto`, `med`, `xhigh`, `max`).
    public static func parse(_ raw: String) -> ModelReasoningLevel? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "auto", "smart", "decision":
            return .auto
        case "none", "off", "no", "disabled", "0":
            return ModelReasoningLevel.none
        case "minimal", "min", "tiny":
            return .minimal
        case "low", "light":
            return .low
        case "medium", "med", "mid", "normal", "balanced":
            return .medium
        case "high", "deep":
            return .high
        case "max", "xhigh", "maximum", "ultra":
            return .max
        default:
            return nil
        }
    }
}

/// Optimization goal used by Auto Reasoning (Decision Model) to bias reasoning effort down or up.
public enum ReasoningOptimizationGoal: String, Codable, CaseIterable, Sendable, Identifiable {
    case cheapest = "cheapest"
    case balanced = "balanced"
    case bestEffort = "best_effort"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cheapest: "Cheapest (Cost Saver)"
        case .balanced: "Balanced (Recommended)"
        case .bestEffort: "Best Effort (Max Quality)"
        }
    }

    public var shortName: String {
        switch self {
        case .cheapest: "Cheapest"
        case .balanced: "Balanced"
        case .bestEffort: "Best Effort"
        }
    }

    public var subtitle: String {
        switch self {
        case .cheapest:
            "Biases toward Off/Minimal/Low to minimize token spend; escalates only on truly hard tasks"
        case .balanced:
            "Matches reasoning effort proportionally to task complexity (Off/Low for simple, Medium/High for hard)"
        case .bestEffort:
            "Biases toward High/Max for maximum accuracy and thoroughness; rarely drops below Medium"
        }
    }

    public static func parse(_ raw: String) -> ReasoningOptimizationGoal? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "cheapest", "cheap", "cost", "economy", "budget", "saver", "low_cost":
            return .cheapest
        case "balanced", "balance", "default", "normal", "auto":
            return .balanced
        case "best", "best_effort", "best-effort", "besteffort", "quality", "max", "max_quality":
            return .bestEffort
        default:
            return nil
        }
    }
}

/// Reasoning configuration for the primary AI model.
public struct ModelReasoningConfig: Codable, Equatable, Sendable {
    /// Target reasoning level (`.auto` lets the Decision Model pick per turn).
    public var level: ModelReasoningLevel
    /// Optimization objective for `.auto` mode (`cheapest`, `balanced`, `bestEffort`).
    public var optimizationGoal: ReasoningOptimizationGoal
    /// When true, `.auto` mode may select `.none` (no reasoning) on trivial/simple turns if the model supports it.
    public var allowNoReasoning: Bool

    public init(
        level: ModelReasoningLevel = .auto,
        optimizationGoal: ReasoningOptimizationGoal = .balanced,
        allowNoReasoning: Bool = true
    ) {
        self.level = level
        self.optimizationGoal = optimizationGoal
        self.allowNoReasoning = allowNoReasoning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.level = try c.decodeIfPresent(ModelReasoningLevel.self, forKey: .level) ?? .auto
        self.optimizationGoal = try c.decodeIfPresent(ReasoningOptimizationGoal.self, forKey: .optimizationGoal) ?? .balanced
        self.allowNoReasoning = try c.decodeIfPresent(Bool.self, forKey: .allowNoReasoning) ?? true
    }

    /// Compact human-readable badge string (e.g. "Auto · Balanced", "High", "Off").
    public var compactLabel: String {
        if level == .auto {
            return "Auto · \(optimizationGoal.shortName)"
        }
        return level.shortName
    }
}

public struct AIRoutingConfig: Codable, Equatable, Sendable {
    public var provider: AIProviderKind
    public var baseURL: String
    /// Primary model for dialogue, planning, and tool use
    public var primaryModel: String
    /// Optional fallback/backup model used automatically if the primary model fails (rate-limit, 5xx, timeout, unavailable)
    public var fallbackModel: String
    /// Fast, low-cost model for memory indexing and summarization
    public var backgroundModel: String
    /// Decision and risk evaluation model (e.g. liquid/d1.3-ultra, gemini-decision-1)
    public var riskEvaluatorModel: String
    /// Optional separate model ID for context & agent coordination Decision calls (empty = inherit active chat model)
    public var decisionRoutingModel: String
    /// Optional separate provider for context & agent coordination Decision calls (nil = inherit primary provider)
    public var decisionRoutingProvider: AIProviderKind?
    /// Optional separate base URL for context & agent coordination Decision calls (empty = inherit provider URL)
    public var decisionRoutingBaseURL: String
    public var temperature: Double
    public var siteName: String
    /// Reasoning effort level and Auto Decision Model optimization goal
    public var reasoning: ModelReasoningConfig
    /// OpenRouter upstream provider routing preferences (Balanced, Nitro, Throughput, Latency, Floor, Price, provider filters)
    public var openRouterRouting: OpenRouterProviderPreferences
    /// Stabilize static system prefix (USER.md + MEMORY + tools) per session for provider prompt caching
    public var promptCacheEnabled: Bool
    /// TTL in seconds for frozen prompt cache prefix (default 300s / 5m)
    public var promptCacheTTLSeconds: Int
    /// Automatically compact older heavy tool-result outputs in conversation history
    public var toolResultPruningEnabled: Bool
    /// Number of most recent tool-result outputs to preserve verbatim before pruning older ones
    public var keepRecentToolResults: Int
    /// Use native JSON Schema provider Tool Calling API (OpenRouter / OpenAI / Anthropic) with parallel tool_calls
    public var nativeToolCallingEnabled: Bool
    /// Use fast low-cost `backgroundModel` for initial Proactive Companion triage scans before escalating to `primaryModel`
    public var useBackgroundModelForCompanionTriage: Bool
    /// Allow the agent to propose AI/routing config changes (requires owner approval before applying)
    public var allowAgentConfigProposals: Bool

    public init(
        provider: AIProviderKind = .openRouter,
        baseURL: String = AIProviderKind.openRouter.defaultBaseURL,
        primaryModel: String = "anthropic/claude-sonnet-4",
        fallbackModel: String = "",
        backgroundModel: String = "google/gemini-2.5-flash",
        riskEvaluatorModel: String = "liquid/d1.3-ultra",
        decisionRoutingModel: String = "",
        decisionRoutingProvider: AIProviderKind? = nil,
        decisionRoutingBaseURL: String = "",
        temperature: Double = 0.7,
        siteName: String = "OpenBot",
        reasoning: ModelReasoningConfig = ModelReasoningConfig(),
        openRouterRouting: OpenRouterProviderPreferences = OpenRouterProviderPreferences(),
        promptCacheEnabled: Bool = true,
        promptCacheTTLSeconds: Int = 300,
        toolResultPruningEnabled: Bool = true,
        keepRecentToolResults: Int = 4,
        nativeToolCallingEnabled: Bool = true,
        useBackgroundModelForCompanionTriage: Bool = true,
        allowAgentConfigProposals: Bool = true
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.primaryModel = primaryModel
        self.fallbackModel = fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.backgroundModel = backgroundModel
        self.riskEvaluatorModel = riskEvaluatorModel
        self.decisionRoutingModel = decisionRoutingModel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.decisionRoutingProvider = decisionRoutingProvider
        self.decisionRoutingBaseURL = decisionRoutingBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.temperature = temperature
        self.siteName = siteName
        self.reasoning = reasoning
        self.openRouterRouting = openRouterRouting
        self.promptCacheEnabled = promptCacheEnabled
        self.promptCacheTTLSeconds = max(30, promptCacheTTLSeconds)
        self.toolResultPruningEnabled = toolResultPruningEnabled
        self.keepRecentToolResults = max(1, keepRecentToolResults)
        self.nativeToolCallingEnabled = nativeToolCallingEnabled
        self.useBackgroundModelForCompanionTriage = useBackgroundModelForCompanionTriage
        self.allowAgentConfigProposals = allowAgentConfigProposals
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.provider = try c.decodeIfPresent(AIProviderKind.self, forKey: .provider) ?? .openRouter
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? self.provider.defaultBaseURL
        self.primaryModel = try c.decodeIfPresent(String.self, forKey: .primaryModel) ?? "anthropic/claude-sonnet-4"
        self.fallbackModel = (try c.decodeIfPresent(String.self, forKey: .fallbackModel) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.backgroundModel = try c.decodeIfPresent(String.self, forKey: .backgroundModel) ?? "google/gemini-2.5-flash"
        self.riskEvaluatorModel = try c.decodeIfPresent(String.self, forKey: .riskEvaluatorModel) ?? "liquid/d1.3-ultra"
        self.decisionRoutingModel = (try c.decodeIfPresent(String.self, forKey: .decisionRoutingModel) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.decisionRoutingProvider = try c.decodeIfPresent(AIProviderKind.self, forKey: .decisionRoutingProvider)
        self.decisionRoutingBaseURL = (try c.decodeIfPresent(String.self, forKey: .decisionRoutingBaseURL) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        self.siteName = try c.decodeIfPresent(String.self, forKey: .siteName) ?? "OpenBot"
        self.reasoning = try c.decodeIfPresent(ModelReasoningConfig.self, forKey: .reasoning)
            ?? ModelReasoningConfig()
        self.openRouterRouting = try c.decodeIfPresent(OpenRouterProviderPreferences.self, forKey: .openRouterRouting)
            ?? OpenRouterProviderPreferences()
        self.promptCacheEnabled = try c.decodeIfPresent(Bool.self, forKey: .promptCacheEnabled) ?? true
        self.promptCacheTTLSeconds = max(30, try c.decodeIfPresent(Int.self, forKey: .promptCacheTTLSeconds) ?? 300)
        self.toolResultPruningEnabled = try c.decodeIfPresent(Bool.self, forKey: .toolResultPruningEnabled) ?? true
        self.keepRecentToolResults = max(1, try c.decodeIfPresent(Int.self, forKey: .keepRecentToolResults) ?? 4)
        self.nativeToolCallingEnabled = try c.decodeIfPresent(Bool.self, forKey: .nativeToolCallingEnabled) ?? true
        self.useBackgroundModelForCompanionTriage = try c.decodeIfPresent(Bool.self, forKey: .useBackgroundModelForCompanionTriage) ?? true
        self.allowAgentConfigProposals = try c.decodeIfPresent(Bool.self, forKey: .allowAgentConfigProposals) ?? true
    }

    /// Returns a trimmed non-empty fallback model ID, or `nil` when disabled or identical to the primary model.
    public func effectiveFallbackModel(for primary: String? = nil) -> String? {
        let trimmedFallback = fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedFallback.isEmpty else { return nil }
        let targetPrimary = (primary ?? primaryModel).trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedFallback.caseInsensitiveCompare(targetPrimary) != .orderedSame else { return nil }
        return trimmedFallback
    }

    /// Resolves the provider/model configuration for context & agent coordination Decision calls.
    /// When no separate Decision routing model is configured, inherits the existing chat configuration
    /// without silently connecting a paid or hardcoded API.
    public func effectiveDecisionRoutingConfig() -> (config: AIRoutingConfig, model: String, isSeparate: Bool) {
        let trimmedModel = decisionRoutingModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = decisionRoutingBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasOverride = !trimmedModel.isEmpty || decisionRoutingProvider != nil || !trimmedURL.isEmpty
        guard hasOverride else {
            return (self, primaryModel, false)
        }
        var derived = self
        if let overrideProvider = decisionRoutingProvider {
            derived.provider = overrideProvider
            derived.baseURL = trimmedURL.isEmpty ? overrideProvider.defaultBaseURL : trimmedURL
        } else if !trimmedURL.isEmpty {
            derived.baseURL = trimmedURL
        }
        if !trimmedModel.isEmpty {
            derived.primaryModel = trimmedModel
        }
        // Never silently fail over to another model during Decision classification.
        derived.fallbackModel = ""
        return (derived, derived.primaryModel, true)
    }
}

// MARK: - Realtime Voice Calls Routing

public enum RealtimeVoiceProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case xaiGrokRealtime = "xai_grok_realtime"
    case openAIRealtime = "openai_realtime"
    case geminiLive = "gemini_live"
    case customWebSocket = "custom_ws"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .xaiGrokRealtime: "xAI Grok Realtime"
        case .openAIRealtime: "OpenAI Realtime API"
        case .geminiLive: "Gemini Live API"
        case .customWebSocket: "Custom Realtime WebSocket"
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .xaiGrokRealtime: "wss://api.x.ai/v1/realtime"
        case .openAIRealtime: "wss://api.openai.com/v1/realtime"
        case .geminiLive: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        case .customWebSocket: "wss://localhost:8080/realtime"
        }
    }

    public var defaultModel: String {
        switch self {
        case .xaiGrokRealtime: "grok-2-realtime"
        case .openAIRealtime: "gpt-4o-realtime-preview"
        case .geminiLive: "gemini-2.5-flash-native-audio-preview"
        case .customWebSocket: "default"
        }
    }

    public var defaultVoices: [String] {
        switch self {
        case .xaiGrokRealtime: ["Ara", "Rex", "Sal", "Eve", "Una"]
        case .openAIRealtime: ["alloy", "ash", "ballad", "coral", "echo", "sage", "shimmer", "verse"]
        case .geminiLive: ["Puck", "Charon", "Kore", "Fenrir", "Aoede"]
        case .customWebSocket: ["default"]
        }
    }
}

public enum CallEscalationPolicy: String, Codable, CaseIterable, Sendable, Identifiable {
    case messageOnly = "message_only"
    case messageThenCallIfUrgent = "message_then_call_urgent"
    case directCallForUrgent = "direct_call_urgent"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .messageOnly: "Text messages only"
        case .messageThenCallIfUrgent: "Text first → call if urgent and unanswered"
        case .directCallForUrgent: "Call immediately for critical events"
        }
    }
}

public struct QuietHoursConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Start hour (0...23)
    public var startHour: Int
    /// End hour (0...23)
    public var endHour: Int
    public var allowCriticalCalls: Bool
    /// Automatically adjust `startHour` and `endHour` from learned sleep/wake presence rhythm.
    public var autoAdapt: Bool
    /// Lookback window in days (3...90) used to compute median bedtime and wake-up time when `autoAdapt` is enabled.
    public var adaptationWindowDays: Int

    public static let minAdaptationWindowDays = 3
    public static let maxAdaptationWindowDays = 90
    public static let defaultAdaptationWindowDays = 14

    public init(
        enabled: Bool = true,
        startHour: Int = 23,
        endHour: Int = 8,
        allowCriticalCalls: Bool = false,
        autoAdapt: Bool = false,
        adaptationWindowDays: Int = QuietHoursConfig.defaultAdaptationWindowDays
    ) {
        self.enabled = enabled
        self.startHour = ((startHour % 24) + 24) % 24
        self.endHour = ((endHour % 24) + 24) % 24
        self.allowCriticalCalls = allowCriticalCalls
        self.autoAdapt = autoAdapt
        self.adaptationWindowDays = min(max(adaptationWindowDays, Self.minAdaptationWindowDays), Self.maxAdaptationWindowDays)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let rawStart = try c.decodeIfPresent(Int.self, forKey: .startHour) ?? 23
        let rawEnd = try c.decodeIfPresent(Int.self, forKey: .endHour) ?? 8
        self.startHour = ((rawStart % 24) + 24) % 24
        self.endHour = ((rawEnd % 24) + 24) % 24
        self.allowCriticalCalls = try c.decodeIfPresent(Bool.self, forKey: .allowCriticalCalls) ?? false
        self.autoAdapt = try c.decodeIfPresent(Bool.self, forKey: .autoAdapt) ?? false
        let rawWindow = try c.decodeIfPresent(Int.self, forKey: .adaptationWindowDays) ?? Self.defaultAdaptationWindowDays
        self.adaptationWindowDays = min(max(rawWindow, Self.minAdaptationWindowDays), Self.maxAdaptationWindowDays)
    }

    public func isQuiet(atHour hour: Int) -> Bool {
        guard enabled else { return false }
        let normalized = ((hour % 24) + 24) % 24
        if startHour == endHour { return false }
        if startHour < endHour {
            return normalized >= startHour && normalized < endHour
        } else {
            // Crosses midnight (e.g. 23:00 – 08:00)
            return normalized >= startHour || normalized < endHour
        }
    }
}

public enum VoiceCallMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case realtimeNative = "realtime_native"
    case sttModelTTS = "stt_model_tts"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .realtimeNative: "Realtime Audio (WebSocket · Low Latency)"
        case .sttModelTTS: "Pipeline (STT → AI Model → TTS)"
        }
    }

    public var shortName: String {
        switch self {
        case .realtimeNative: "Realtime"
        case .sttModelTTS: "STT → AI → TTS Pipeline"
        }
    }
}

public enum VoiceCallSTTEngine: String, Codable, CaseIterable, Sendable, Identifiable {
    case tinyASRStreaming = "tinyasr_streaming"
    case defaultLocalSTT = "default_local_stt"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tinyASRStreaming: "TinyASR Streaming + Silero VAD (Recommended)"
        case .defaultLocalSTT: "Configured Local STT (TinyASR / Parakeet Fallback)"
        }
    }
}

public enum VoiceTTSProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case macOSSay = "macos_say"
    case fishAudio = "fish_audio"
    case openAICompatible = "openai_tts"
    case localMLXTTS = "local_mlx_tts"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .macOSSay: "macOS System Speech (Offline · Zero Setup)"
        case .fishAudio: "Fish Audio (api.fish.audio · Neural TTS)"
        case .openAICompatible: "OpenAI-Compatible TTS (/v1/audio/speech)"
        case .localMLXTTS: "Local Neural TTS (MLX Audio / Kokoro)"
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .macOSSay: ""
        case .fishAudio: "https://api.fish.audio/v1/tts"
        case .openAICompatible: "https://api.openai.com/v1/audio/speech"
        case .localMLXTTS: "http://127.0.0.1:8880/v1/audio/speech"
        }
    }

    public var defaultModel: String {
        switch self {
        case .macOSSay: "system"
        case .fishAudio: "s3-pro"
        case .openAICompatible: "gpt-4o-mini-tts"
        case .localMLXTTS: "kokoro"
        }
    }

    public var defaultVoices: [String] {
        switch self {
        case .macOSSay: ["auto", "Milena", "Yuri", "Samantha", "Alex", "Daniel"]
        case .fishAudio: ["default"]
        case .openAICompatible: ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer"]
        case .localMLXTTS: ["af_heart", "af_bella", "am_adam", "bf_emma"]
        }
    }
}

public struct VoicePipelineConfig: Codable, Equatable, Sendable {
    public var sttEngine: VoiceCallSTTEngine
    /// Optional AI model override for voice calls (blank = uses OpenBot's primary AI model).
    public var aiModelOverride: String
    public var ttsProvider: VoiceTTSProvider
    public var ttsEndpointURL: String
    public var ttsModel: String
    public var ttsVoice: String
    /// Speech rate in words-per-minute for macOS `say` (default 185).
    public var ttsSpeechRate: Int
    /// Interrupt outbound agent TTS audio immediately when the user starts speaking.
    public var bargeInEnabled: Bool
    /// Silence duration in milliseconds before committing an utterance if EOU head does not fire earlier.
    public var silenceCommitMs: Int

    public init(
        sttEngine: VoiceCallSTTEngine = .tinyASRStreaming,
        aiModelOverride: String = "",
        ttsProvider: VoiceTTSProvider = .macOSSay,
        ttsEndpointURL: String = VoiceTTSProvider.openAICompatible.defaultEndpoint,
        ttsModel: String = VoiceTTSProvider.openAICompatible.defaultModel,
        ttsVoice: String = "auto",
        ttsSpeechRate: Int = 185,
        bargeInEnabled: Bool = true,
        silenceCommitMs: Int = 700
    ) {
        self.sttEngine = sttEngine
        self.aiModelOverride = aiModelOverride
        self.ttsProvider = ttsProvider
        self.ttsEndpointURL = ttsEndpointURL
        self.ttsModel = ttsModel
        self.ttsVoice = ttsVoice
        self.ttsSpeechRate = min(max(ttsSpeechRate, 110), 280)
        self.bargeInEnabled = bargeInEnabled
        self.silenceCommitMs = min(max(silenceCommitMs, 300), 2500)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sttEngine = try c.decodeIfPresent(VoiceCallSTTEngine.self, forKey: .sttEngine) ?? .tinyASRStreaming
        self.aiModelOverride = try c.decodeIfPresent(String.self, forKey: .aiModelOverride) ?? ""
        self.ttsProvider = try c.decodeIfPresent(VoiceTTSProvider.self, forKey: .ttsProvider) ?? .macOSSay
        self.ttsEndpointURL = try c.decodeIfPresent(String.self, forKey: .ttsEndpointURL)
            ?? VoiceTTSProvider.openAICompatible.defaultEndpoint
        self.ttsModel = try c.decodeIfPresent(String.self, forKey: .ttsModel)
            ?? VoiceTTSProvider.openAICompatible.defaultModel
        self.ttsVoice = try c.decodeIfPresent(String.self, forKey: .ttsVoice) ?? "auto"
        let rate = try c.decodeIfPresent(Int.self, forKey: .ttsSpeechRate) ?? 185
        self.ttsSpeechRate = min(max(rate, 110), 280)
        self.bargeInEnabled = try c.decodeIfPresent(Bool.self, forKey: .bargeInEnabled) ?? true
        let silence = try c.decodeIfPresent(Int.self, forKey: .silenceCommitMs) ?? 700
        self.silenceCommitMs = min(max(silence, 300), 2500)
    }
}

public struct RealtimeVoiceConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Active call architecture: native low-latency Realtime WebSocket or STT → AI Model → TTS pipeline.
    public var callMode: VoiceCallMode
    public var provider: RealtimeVoiceProvider
    public var endpointURL: String
    public var model: String
    public var voice: String
    /// Configuration for the alternative STT → AI Model → TTS call pipeline.
    public var pipeline: VoicePipelineConfig
    public var escalationPolicy: CallEscalationPolicy
    public var quietHours: QuietHoursConfig
    /// Minutes without a reply before escalating to a call
    public var escalationDelayMinutes: Int

    public init(
        enabled: Bool = true,
        callMode: VoiceCallMode = .realtimeNative,
        provider: RealtimeVoiceProvider = .xaiGrokRealtime,
        endpointURL: String = RealtimeVoiceProvider.xaiGrokRealtime.defaultEndpoint,
        model: String = RealtimeVoiceProvider.xaiGrokRealtime.defaultModel,
        voice: String = "Ara",
        pipeline: VoicePipelineConfig = VoicePipelineConfig(),
        escalationPolicy: CallEscalationPolicy = .messageThenCallIfUrgent,
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        escalationDelayMinutes: Int = 10
    ) {
        self.enabled = enabled
        self.callMode = callMode
        self.provider = provider
        self.endpointURL = endpointURL
        self.model = model
        self.voice = voice
        self.pipeline = pipeline
        self.escalationPolicy = escalationPolicy
        self.quietHours = quietHours
        self.escalationDelayMinutes = escalationDelayMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.callMode = try c.decodeIfPresent(VoiceCallMode.self, forKey: .callMode) ?? .realtimeNative
        let decodedProvider = try c.decodeIfPresent(RealtimeVoiceProvider.self, forKey: .provider) ?? .xaiGrokRealtime
        self.provider = decodedProvider
        self.endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? decodedProvider.defaultEndpoint
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? decodedProvider.defaultModel
        self.voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? (decodedProvider.defaultVoices.first ?? "Ara")
        self.pipeline = try c.decodeIfPresent(VoicePipelineConfig.self, forKey: .pipeline) ?? VoicePipelineConfig()
        self.escalationPolicy = try c.decodeIfPresent(CallEscalationPolicy.self, forKey: .escalationPolicy) ?? .messageThenCallIfUrgent
        self.quietHours = try c.decodeIfPresent(QuietHoursConfig.self, forKey: .quietHours) ?? QuietHoursConfig()
        self.escalationDelayMinutes = try c.decodeIfPresent(Int.self, forKey: .escalationDelayMinutes) ?? 10
    }
}

// MARK: - Telegram Accounts (Secondary Agent Core + Primary Context Plugin)

public struct AgentProfileBirthday: Codable, Equatable, Sendable {
    public var day: Int
    public var month: Int
    public var year: Int?

    public init(day: Int = 7, month: Int = 12, year: Int? = 2026) {
        self.day = min(max(day, 1), 31)
        self.month = min(max(month, 1), 12)
        self.year = year
    }

    public var displayString: String {
        let dd = String(format: "%02d", day)
        let mm = String(format: "%02d", month)
        if let year {
            return "\(dd).\(mm).\(year)"
        }
        return "\(dd).\(mm)"
    }
}

public struct SecondaryTelegramConfig: Codable, Equatable, Sendable {
    public var apiID: String
    public var phoneNumber: String
    public var ownerUsernameOrID: String
    public var allowProactiveMessages: Bool
    public var allowOutgoingCalls: Bool
    public var allowIncomingCalls: Bool
    /// Restrict incoming calls strictly to the verified owner (non-owners are actively declined).
    public var restrictCallsToOwnerOnly: Bool
    /// Enforce Telegram protocol-level call privacy via MTProto `account.setPrivacy` (PhoneCall + PhoneP2P).
    public var enforceTelegramCallPrivacy: Bool
    /// Automatically upload the OpenBot logo as avatar and set the agent's Telegram birthday on connect.
    public var autoSyncProfileIdentity: Bool
    public var profileBirthday: AgentProfileBirthday
    public var lastSyncedAvatarSHA256: String?
    public var lastSyncedBirthday: AgentProfileBirthday?
    /// Persisted numeric owner chat ID learned from verified owner messages for proactive outreach.
    public var lastOwnerChatID: String?
    public var sessionDirectoryName: String

    public init(
        apiID: String = "",
        phoneNumber: String = "",
        ownerUsernameOrID: String = "",
        allowProactiveMessages: Bool = true,
        allowOutgoingCalls: Bool = true,
        allowIncomingCalls: Bool = true,
        restrictCallsToOwnerOnly: Bool = true,
        enforceTelegramCallPrivacy: Bool = true,
        autoSyncProfileIdentity: Bool = true,
        profileBirthday: AgentProfileBirthday = AgentProfileBirthday(),
        lastSyncedAvatarSHA256: String? = nil,
        lastSyncedBirthday: AgentProfileBirthday? = nil,
        lastOwnerChatID: String? = nil,
        sessionDirectoryName: String = "telegram_secondary"
    ) {
        self.apiID = apiID
        self.phoneNumber = phoneNumber
        self.ownerUsernameOrID = ownerUsernameOrID
        self.allowProactiveMessages = allowProactiveMessages
        self.allowOutgoingCalls = allowOutgoingCalls
        self.allowIncomingCalls = allowIncomingCalls
        self.restrictCallsToOwnerOnly = restrictCallsToOwnerOnly
        self.enforceTelegramCallPrivacy = enforceTelegramCallPrivacy
        self.autoSyncProfileIdentity = autoSyncProfileIdentity
        self.profileBirthday = profileBirthday
        self.lastSyncedAvatarSHA256 = lastSyncedAvatarSHA256
        self.lastSyncedBirthday = lastSyncedBirthday
        self.lastOwnerChatID = lastOwnerChatID
        self.sessionDirectoryName = sessionDirectoryName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.apiID = try c.decodeIfPresent(String.self, forKey: .apiID) ?? ""
        self.phoneNumber = try c.decodeIfPresent(String.self, forKey: .phoneNumber) ?? ""
        self.ownerUsernameOrID = try c.decodeIfPresent(String.self, forKey: .ownerUsernameOrID) ?? ""
        self.allowProactiveMessages = try c.decodeIfPresent(Bool.self, forKey: .allowProactiveMessages) ?? true
        self.allowOutgoingCalls = try c.decodeIfPresent(Bool.self, forKey: .allowOutgoingCalls) ?? true
        self.allowIncomingCalls = try c.decodeIfPresent(Bool.self, forKey: .allowIncomingCalls) ?? true
        self.restrictCallsToOwnerOnly = try c.decodeIfPresent(Bool.self, forKey: .restrictCallsToOwnerOnly) ?? true
        self.enforceTelegramCallPrivacy = try c.decodeIfPresent(Bool.self, forKey: .enforceTelegramCallPrivacy) ?? true
        self.autoSyncProfileIdentity = try c.decodeIfPresent(Bool.self, forKey: .autoSyncProfileIdentity) ?? true
        self.profileBirthday = try c.decodeIfPresent(AgentProfileBirthday.self, forKey: .profileBirthday) ?? AgentProfileBirthday()
        self.lastSyncedAvatarSHA256 = try c.decodeIfPresent(String.self, forKey: .lastSyncedAvatarSHA256)
        self.lastSyncedBirthday = try c.decodeIfPresent(AgentProfileBirthday.self, forKey: .lastSyncedBirthday)
        self.lastOwnerChatID = try c.decodeIfPresent(String.self, forKey: .lastOwnerChatID)
        self.sessionDirectoryName = try c.decodeIfPresent(String.self, forKey: .sessionDirectoryName) ?? "telegram_secondary"
    }
}

// MARK: - Zero-Trust External Guest Access Config

public struct GuestAccessConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var notifyOwnerOnUnknownMessage: Bool
    public var sendPendingAutoReply: Bool
    public var pendingAutoReplyText: String
    /// Optional cheaper model for guest chats; empty falls back to `config.ai.backgroundModel`.
    public var guestModelOverride: String
    /// Fail-closed by default: block guest messages when Decision API fails rather than falling back to heuristics.
    public var failClosedOnDecisionError: Bool
    /// Automatically revoke an approved guest after N blocked security strikes.
    public var maxStrikesBeforeAutoRevoke: Int
    /// Minimum seconds between owner notifications for the same pending external sender.
    public var pendingNotificationCooldownSeconds: Int
    /// Global minimum seconds between pending-user notifications across ALL unknown senders (anti-flood).
    public var globalPendingNotificationCooldownSeconds: Int
    /// Global daily USD cap across ALL external users combined.
    public var globalDailyBudgetUSD: Double
    /// Global daily message cap across ALL external users combined.
    public var globalDailyMaxMessages: Int
    /// Maximum concurrent guest LLM requests across all external users.
    public var maxConcurrentGuestTurns: Int
    public var defaultBasicLimits: GuestLimits
    public var defaultTrustedLimits: GuestLimits

    public init(
        enabled: Bool = false,
        notifyOwnerOnUnknownMessage: Bool = true,
        sendPendingAutoReply: Bool = false,
        pendingAutoReplyText: String = "Hi! I've let the owner know you messaged. Please wait for approval.",
        guestModelOverride: String = "",
        failClosedOnDecisionError: Bool = true,
        maxStrikesBeforeAutoRevoke: Int = 5,
        pendingNotificationCooldownSeconds: Int = 600,
        globalPendingNotificationCooldownSeconds: Int = 30,
        globalDailyBudgetUSD: Double = 2.00,
        globalDailyMaxMessages: Int = 200,
        maxConcurrentGuestTurns: Int = 3,
        defaultBasicLimits: GuestLimits = .basicDefault,
        defaultTrustedLimits: GuestLimits = .trustedDefault
    ) {
        self.enabled = enabled
        self.notifyOwnerOnUnknownMessage = notifyOwnerOnUnknownMessage
        self.sendPendingAutoReply = sendPendingAutoReply
        self.pendingAutoReplyText = pendingAutoReplyText
        self.guestModelOverride = guestModelOverride
        self.failClosedOnDecisionError = failClosedOnDecisionError
        self.maxStrikesBeforeAutoRevoke = maxStrikesBeforeAutoRevoke
        self.pendingNotificationCooldownSeconds = pendingNotificationCooldownSeconds
        self.globalPendingNotificationCooldownSeconds = globalPendingNotificationCooldownSeconds
        self.globalDailyBudgetUSD = globalDailyBudgetUSD
        self.globalDailyMaxMessages = globalDailyMaxMessages
        self.maxConcurrentGuestTurns = maxConcurrentGuestTurns
        self.defaultBasicLimits = defaultBasicLimits
        self.defaultTrustedLimits = defaultTrustedLimits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.notifyOwnerOnUnknownMessage = try c.decodeIfPresent(Bool.self, forKey: .notifyOwnerOnUnknownMessage) ?? true
        self.sendPendingAutoReply = try c.decodeIfPresent(Bool.self, forKey: .sendPendingAutoReply) ?? false
        self.pendingAutoReplyText = try c.decodeIfPresent(String.self, forKey: .pendingAutoReplyText)
            ?? "Hi! I've let the owner know you messaged. Please wait for approval."
        self.guestModelOverride = try c.decodeIfPresent(String.self, forKey: .guestModelOverride) ?? ""
        self.failClosedOnDecisionError = try c.decodeIfPresent(Bool.self, forKey: .failClosedOnDecisionError) ?? true
        self.maxStrikesBeforeAutoRevoke = try c.decodeIfPresent(Int.self, forKey: .maxStrikesBeforeAutoRevoke) ?? 5
        self.pendingNotificationCooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .pendingNotificationCooldownSeconds) ?? 600
        self.globalPendingNotificationCooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .globalPendingNotificationCooldownSeconds) ?? 30
        self.globalDailyBudgetUSD = try c.decodeIfPresent(Double.self, forKey: .globalDailyBudgetUSD) ?? 2.00
        self.globalDailyMaxMessages = try c.decodeIfPresent(Int.self, forKey: .globalDailyMaxMessages) ?? 200
        self.maxConcurrentGuestTurns = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentGuestTurns) ?? 3
        self.defaultBasicLimits = try c.decodeIfPresent(GuestLimits.self, forKey: .defaultBasicLimits) ?? .basicDefault
        self.defaultTrustedLimits = try c.decodeIfPresent(GuestLimits.self, forKey: .defaultTrustedLimits) ?? .trustedDefault
    }
}

public enum PrimaryTelegramContextPeriod: String, Codable, CaseIterable, Sendable, Identifiable {
    case allTime = "all_time"
    case last24Hours = "24h"
    case last3Days = "3d"
    case last7Days = "7d"
    case last14Days = "14d"
    case last30Days = "30d"
    case last90Days = "90d"
    case last180Days = "180d"
    case last365Days = "365d"
    case customDays = "custom_days"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allTime: "All Time (No Date Limit)"
        case .last24Hours: "Last 24 Hours"
        case .last3Days: "Last 3 Days"
        case .last7Days: "Last 7 Days (1 Week)"
        case .last14Days: "Last 14 Days (2 Weeks)"
        case .last30Days: "Last 30 Days (1 Month)"
        case .last90Days: "Last 90 Days (3 Months)"
        case .last180Days: "Last 6 Months"
        case .last365Days: "Last Year (365 Days)"
        case .customDays: "Custom (Days)"
        }
    }

    public var presetDays: Int? {
        switch self {
        case .allTime: nil
        case .last24Hours: 1
        case .last3Days: 3
        case .last7Days: 7
        case .last14Days: 14
        case .last30Days: 30
        case .last90Days: 90
        case .last180Days: 180
        case .last365Days: 365
        case .customDays: nil
        }
    }
}

public struct PrimaryTelegramPluginConfig: Codable, Equatable, Sendable {
    public static let minContextMessagesPerChat = 1
    public static let maxConfigurableMessagesPerChat = 5_000
    public static let minCustomPeriodDays = 1
    public static let maxCustomPeriodDays = 3_650

    public var enabled: Bool
    public var apiID: String
    public var phoneNumber: String
    /// The primary transport always enforces read-only access.
    public private(set) var readOnlyEnforced: Bool
    public var excludeGroups = false
    public var excludeChannels = false
    public var effectiveExclusions: [String] {
        excludedChatFilters + (excludeGroups ? ["type:group"] : []) + (excludeChannels ? ["type:channel"] : [])
    }
    public var allowedChatFilters: [String]
    public var excludedChatFilters: [String]
    /// Maximum messages per chat when `unlimitedContextMessages` is false (1...5000).
    public var maxContextMessagesPerChat: Int
    /// When true, the agent may fetch any number of messages per chat within `contextPeriod` (bounded only by an internal safety ceiling).
    public var unlimitedContextMessages: Bool
    /// Time window controlling how far back the agent may read personal Telegram messages.
    public var contextPeriod: PrimaryTelegramContextPeriod
    /// Number of lookback days when `contextPeriod == .customDays` (1...3650).
    public var customContextPeriodDays: Int
    public var sessionDirectoryName: String

    public init(
        enabled: Bool = false,
        apiID: String = "",
        phoneNumber: String = "",
        readOnlyEnforced: Bool = true,
        allowedChatFilters: [String] = [],
        excludedChatFilters: [String] = ["Saved Messages", "Banks"],
        maxContextMessagesPerChat: Int = 50,
        unlimitedContextMessages: Bool = false,
        contextPeriod: PrimaryTelegramContextPeriod = .allTime,
        customContextPeriodDays: Int = 30,
        sessionDirectoryName: String = "telegram_primary_context"
    ) {
        self.enabled = enabled
        self.apiID = apiID
        self.phoneNumber = phoneNumber
        self.readOnlyEnforced = true
        self.allowedChatFilters = allowedChatFilters
        self.excludedChatFilters = excludedChatFilters
        self.maxContextMessagesPerChat = min(max(maxContextMessagesPerChat, Self.minContextMessagesPerChat), Self.maxConfigurableMessagesPerChat)
        self.unlimitedContextMessages = unlimitedContextMessages
        self.contextPeriod = contextPeriod
        self.customContextPeriodDays = min(max(customContextPeriodDays, Self.minCustomPeriodDays), Self.maxCustomPeriodDays)
        self.sessionDirectoryName = sessionDirectoryName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.apiID = try c.decodeIfPresent(String.self, forKey: .apiID) ?? ""
        self.phoneNumber = try c.decodeIfPresent(String.self, forKey: .phoneNumber) ?? ""
        self.readOnlyEnforced = true
        excludeGroups = try c.decodeIfPresent(Bool.self, forKey: .excludeGroups) ?? false
        excludeChannels = try c.decodeIfPresent(Bool.self, forKey: .excludeChannels) ?? false
        self.allowedChatFilters = try c.decodeIfPresent([String].self, forKey: .allowedChatFilters) ?? []
        self.excludedChatFilters = try c.decodeIfPresent([String].self, forKey: .excludedChatFilters) ?? ["Saved Messages", "Banks"]
        let decodedMax = try c.decodeIfPresent(Int.self, forKey: .maxContextMessagesPerChat) ?? 50
        self.maxContextMessagesPerChat = min(max(decodedMax, Self.minContextMessagesPerChat), Self.maxConfigurableMessagesPerChat)
        self.unlimitedContextMessages = try c.decodeIfPresent(Bool.self, forKey: .unlimitedContextMessages) ?? false
        self.contextPeriod = try c.decodeIfPresent(PrimaryTelegramContextPeriod.self, forKey: .contextPeriod) ?? .allTime
        let decodedCustomDays = try c.decodeIfPresent(Int.self, forKey: .customContextPeriodDays) ?? 30
        self.customContextPeriodDays = min(max(decodedCustomDays, Self.minCustomPeriodDays), Self.maxCustomPeriodDays)
        self.sessionDirectoryName = try c.decodeIfPresent(String.self, forKey: .sessionDirectoryName) ?? "telegram_primary_context"
    }

    /// Resolved lookback window in days, or `nil` when `.allTime` is selected.
    public var effectiveContextPeriodDays: Int? {
        switch contextPeriod {
        case .allTime:
            return nil
        case .customDays:
            return min(max(customContextPeriodDays, Self.minCustomPeriodDays), Self.maxCustomPeriodDays)
        default:
            return contextPeriod.presetDays
        }
    }

    /// Earliest allowed message timestamp relative to `now`, or `nil` for all time.
    public func contextCutoffDate(relativeTo now: Date = Date()) -> Date? {
        guard let days = effectiveContextPeriodDays else { return nil }
        return now.addingTimeInterval(-Double(days) * 86_400)
    }

    /// Human-readable description of the configured lookback period.
    public var contextPeriodSummary: String {
        guard let days = effectiveContextPeriodDays else {
            return "all time"
        }
        switch days {
        case 1: return "last 24 hours"
        case 7: return "last 7 days"
        case 14: return "last 14 days"
        case 30: return "last 30 days"
        case 90: return "last 90 days"
        case 180: return "last 6 months"
        case 365: return "last year"
        default: return "last \(days) days"
        }
    }

    /// Human-readable summary of both message count limit and time period.
    public var contextScopeSummary: String {
        let countPart = unlimitedContextMessages
            ? "unlimited msgs/chat"
            : "max \(maxContextMessagesPerChat) msgs/chat"
        return "\(countPart) · \(contextPeriodSummary)"
    }

    /// Scales the formatted tool-result character ceiling so larger / unlimited period reads aren't prematurely truncated.
    public var effectiveAgentFormatMaxCharacters: Int {
        if unlimitedContextMessages {
            return 80_000
        }
        return min(80_000, max(5_500, maxContextMessagesPerChat * 250))
    }
}

// MARK: - Long-Term Memory (Obsidian Vault Plugin)

public struct MemoryVaultPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var vaultPath: String
    public var autoExtractFacts: Bool
    public var autoLinkEntities: Bool
    public var syncWithFutureServer: Bool
    /// Automatically refine USER.md (owner profile & rhythms) in the background after conversations
    public var autoProfileUserEnabled: Bool

    public init(
        enabled: Bool = true,
        vaultPath: String = Self.defaultVaultPath(),
        autoExtractFacts: Bool = true,
        autoLinkEntities: Bool = true,
        syncWithFutureServer: Bool = true,
        autoProfileUserEnabled: Bool = true
    ) {
        self.enabled = enabled
        self.vaultPath = vaultPath
        self.autoExtractFacts = autoExtractFacts
        self.autoLinkEntities = autoLinkEntities
        self.syncWithFutureServer = syncWithFutureServer
        self.autoProfileUserEnabled = autoProfileUserEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.vaultPath = try c.decodeIfPresent(String.self, forKey: .vaultPath) ?? Self.defaultVaultPath()
        self.autoExtractFacts = try c.decodeIfPresent(Bool.self, forKey: .autoExtractFacts) ?? true
        self.autoLinkEntities = try c.decodeIfPresent(Bool.self, forKey: .autoLinkEntities) ?? true
        self.syncWithFutureServer = try c.decodeIfPresent(Bool.self, forKey: .syncWithFutureServer) ?? true
        self.autoProfileUserEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoProfileUserEnabled) ?? true
    }

    public static func defaultVaultPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotVault").path
    }
}

// MARK: - Core Security (Built-in, Not a Plugin)

public struct CoreSecurityConfig: Codable, Equatable, Sendable {
    /// Built-in risk check for every terminal command (not a plugin)
    public var commandRiskCheckEnabled: Bool
    /// Whether to use an LLM on top of local heuristics
    public var useLLMRiskEvaluator: Bool
    /// Automatically approve strictly safe read-only commands (ls, pwd, git status)
    public var autoApproveSafeReadOnly: Bool

    public init(
        commandRiskCheckEnabled: Bool = true,
        useLLMRiskEvaluator: Bool = true,
        autoApproveSafeReadOnly: Bool = false
    ) {
        self.commandRiskCheckEnabled = commandRiskCheckEnabled
        self.useLLMRiskEvaluator = useLLMRiskEvaluator
        self.autoApproveSafeReadOnly = autoApproveSafeReadOnly
    }
}

// MARK: - Agent Linux VM Plugin (Apple Virtualization.framework)

public enum AgentVMNetworkMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case nat = "nat"
    case isolated = "isolated"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .nat: "NAT (internet access for git / pip / npm / browser)"
        case .isolated: "Fully isolated (no network)"
        }
    }
}

public struct AgentVMCapabilities: Codable, Equatable, Sendable {
    public var allowShellExecution: Bool
    public var installPythonAndUV: Bool
    public var installNodeAndNPM: Bool
    public var installGitAndRipgrep: Bool
    public var installBrowserAutomation: Bool
    public var installFFmpegAndMediaTools: Bool
    /// Graphical display + keyboard/mouse + SPICE clipboard for interactive user takeover
    public var enableInteractiveDesktopTakeover: Bool
    public var mountObsidianVaultReadOnly: Bool
    public var enableRosettaX86Translation: Bool

    public init(
        allowShellExecution: Bool = true,
        installPythonAndUV: Bool = true,
        installNodeAndNPM: Bool = true,
        installGitAndRipgrep: Bool = true,
        installBrowserAutomation: Bool = true,
        installFFmpegAndMediaTools: Bool = true,
        enableInteractiveDesktopTakeover: Bool = true,
        mountObsidianVaultReadOnly: Bool = true,
        enableRosettaX86Translation: Bool = true
    ) {
        self.allowShellExecution = allowShellExecution
        self.installPythonAndUV = installPythonAndUV
        self.installNodeAndNPM = installNodeAndNPM
        self.installGitAndRipgrep = installGitAndRipgrep
        self.installBrowserAutomation = installBrowserAutomation
        self.installFFmpegAndMediaTools = installFFmpegAndMediaTools
        self.enableInteractiveDesktopTakeover = enableInteractiveDesktopTakeover
        self.mountObsidianVaultReadOnly = mountObsidianVaultReadOnly
        self.enableRosettaX86Translation = enableRosettaX86Translation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.allowShellExecution = try c.decodeIfPresent(Bool.self, forKey: .allowShellExecution) ?? true
        self.installPythonAndUV = try c.decodeIfPresent(Bool.self, forKey: .installPythonAndUV) ?? true
        self.installNodeAndNPM = try c.decodeIfPresent(Bool.self, forKey: .installNodeAndNPM) ?? true
        self.installGitAndRipgrep = try c.decodeIfPresent(Bool.self, forKey: .installGitAndRipgrep) ?? true
        self.installBrowserAutomation = try c.decodeIfPresent(Bool.self, forKey: .installBrowserAutomation) ?? true
        self.installFFmpegAndMediaTools = try c.decodeIfPresent(Bool.self, forKey: .installFFmpegAndMediaTools) ?? true
        self.enableInteractiveDesktopTakeover = try c.decodeIfPresent(Bool.self, forKey: .enableInteractiveDesktopTakeover) ?? true
        self.mountObsidianVaultReadOnly = try c.decodeIfPresent(Bool.self, forKey: .mountObsidianVaultReadOnly) ?? true
        self.enableRosettaX86Translation = try c.decodeIfPresent(Bool.self, forKey: .enableRosettaX86Translation) ?? true
    }
}

public struct AgentVMPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var vmName: String
    public var cpuCount: Int
    public var memoryGB: Int
    public var diskSizeGB: Int
    public var networkMode: AgentVMNetworkMode
    /// Shared host directory mounted into the VM as /workspace via VirtioFS
    public var sharedWorkspacePath: String
    /// Path to the VM images directory (kernel, initrd, rootfs.img, cloud-init)
    public var vmStoragePath: String
    public var capabilities: AgentVMCapabilities
    /// Whether to run commands inside the VM through CommandRiskEvaluator
    public var enforceRiskGuardInsideVM: Bool
    /// Smart VM auto-pause (hardware pause -> 0% CPU when idle, instant wake on task)
    public var smartAutoPauseEnabled: Bool
    /// Minutes of inactivity before pausing the VM (0% CPU)
    public var idlePauseMinutes: Int

    public init(
        enabled: Bool = true,
        vmName: String = "openbot-agent-vm",
        cpuCount: Int = 2,
        memoryGB: Int = 4,
        diskSizeGB: Int = 24,
        networkMode: AgentVMNetworkMode = .nat,
        sharedWorkspacePath: String = Self.defaultWorkspacePath(),
        vmStoragePath: String = Self.defaultStoragePath(),
        capabilities: AgentVMCapabilities = AgentVMCapabilities(),
        enforceRiskGuardInsideVM: Bool = true,
        smartAutoPauseEnabled: Bool = true,
        idlePauseMinutes: Int = 5
    ) {
        self.enabled = enabled
        self.vmName = vmName
        self.cpuCount = cpuCount
        self.memoryGB = memoryGB
        self.diskSizeGB = diskSizeGB
        self.networkMode = networkMode
        self.sharedWorkspacePath = sharedWorkspacePath
        self.vmStoragePath = vmStoragePath
        self.capabilities = capabilities
        self.enforceRiskGuardInsideVM = enforceRiskGuardInsideVM
        self.smartAutoPauseEnabled = smartAutoPauseEnabled
        self.idlePauseMinutes = idlePauseMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.vmName = try c.decodeIfPresent(String.self, forKey: .vmName) ?? "openbot-agent-vm"
        self.cpuCount = try c.decodeIfPresent(Int.self, forKey: .cpuCount) ?? 2
        self.memoryGB = try c.decodeIfPresent(Int.self, forKey: .memoryGB) ?? 4
        self.diskSizeGB = try c.decodeIfPresent(Int.self, forKey: .diskSizeGB) ?? 24
        self.networkMode = try c.decodeIfPresent(AgentVMNetworkMode.self, forKey: .networkMode) ?? .nat
        self.sharedWorkspacePath = try c.decodeIfPresent(String.self, forKey: .sharedWorkspacePath) ?? Self.defaultWorkspacePath()
        self.vmStoragePath = try c.decodeIfPresent(String.self, forKey: .vmStoragePath) ?? Self.defaultStoragePath()
        self.capabilities = try c.decodeIfPresent(AgentVMCapabilities.self, forKey: .capabilities) ?? AgentVMCapabilities()
        self.enforceRiskGuardInsideVM = try c.decodeIfPresent(Bool.self, forKey: .enforceRiskGuardInsideVM) ?? true
        self.smartAutoPauseEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartAutoPauseEnabled) ?? true
        self.idlePauseMinutes = try c.decodeIfPresent(Int.self, forKey: .idlePauseMinutes) ?? 5
    }

    public static func defaultWorkspacePath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotWorkspace").path
    }

    public static func defaultStoragePath() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("OpenBot", isDirectory: true)
            .appendingPathComponent("vm", isDirectory: true)
            .path
    }
}

// MARK: - Local Voice STT Plugin (TinyASR Rust Default + Parakeet v3 / MLX Whisper Fallback)

public enum LocalSTTEngine: String, Codable, CaseIterable, Sendable, Identifiable {
    case tinyASR = "tinyasr"
    case parakeetMLX = "parakeet_mlx"
    case whisperMLX = "whisper_mlx"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tinyASR: "TinyASR (Rust · Fast & Lightweight · Default)"
        case .parakeetMLX: "NVIDIA Parakeet TDT (MLX · High Accuracy)"
        case .whisperMLX: "Whisper (MLX · 99 Languages)"
        }
    }

    public var shortName: String {
        switch self {
        case .tinyASR: "TinyASR"
        case .parakeetMLX: "Parakeet MLX"
        case .whisperMLX: "Whisper MLX"
        }
    }
}

public enum TinyASRModelPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case enRuUk = "en-ru-uk"
    case enEsItPt = "en-es-it-pt"
    case frDe = "fr-de"
    case plCsSk = "pl-cs-sk"
    case bgSrHrBsSlMk = "bg-sr-hr-bs-sl-mk"
    case nlSvNoDaIsAf = "nl-sv-no-da-is-af"
    case trAz = "tr-az"
    case ar = "ar"
    case zh = "zh"
    case ko = "ko"
    case vi = "vi"
    case hiMrUr = "hi-mr-ur"
    case idMs = "id-ms"
    case enFa = "en-fa"
    case enKm = "en-km"
    case uz = "uz"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .enRuUk: "en-ru-uk (English, Russian, Ukrainian · 31.9 MiB · Recommended)"
        case .enEsItPt: "en-es-it-pt (English, Spanish, Italian, Portuguese · 30.7 MiB)"
        case .frDe: "fr-de (French, German · 30.8 MiB)"
        case .plCsSk: "pl-cs-sk (Polish, Czech, Slovak · 30.3 MiB)"
        case .bgSrHrBsSlMk: "bg-sr-hr-bs-sl-mk (South Slavic · 35.1 MiB)"
        case .nlSvNoDaIsAf: "nl-sv-no-da-is-af (Dutch, Nordic, Afrikaans · 36.5 MiB)"
        case .trAz: "tr-az (Turkish, Azerbaijani · 29.9 MiB)"
        case .ar: "ar (Arabic · 29.8 MiB)"
        case .zh: "zh (Chinese · 35.5 MiB)"
        case .ko: "ko (Korean · 36.0 MiB)"
        case .vi: "vi (Vietnamese · 35.1 MiB)"
        case .hiMrUr: "hi-mr-ur (Hindi, Marathi, Urdu · 30.4 MiB)"
        case .idMs: "id-ms (Indonesian, Malay · 29.9 MiB)"
        case .enFa: "en-fa (English, Persian · 28.7 MiB)"
        case .enKm: "en-km (English, Khmer · 28.7 MiB)"
        case .uz: "uz (Uzbek · 32.6 MiB)"
        }
    }

    public var modelFileName: String { "\(rawValue).tzf" }
    public var gzippedFileName: String { "\(rawValue).tzf.gz" }
    public var downloadURLString: String {
        "https://raw.githubusercontent.com/dkaraush/tinyasr/main/models/\(gzippedFileName)"
    }
}

public enum LocalSTTModelPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case parakeetTDTv3 = "mlx-community/parakeet-tdt-0.6b-v3"
    case parakeetTDTv2 = "mlx-community/parakeet-tdt-0.6b-v2"
    case whisperLargeV3Turbo = "mlx-community/whisper-large-v3-turbo"
    case whisperSmallMultilingual = "mlx-community/whisper-small-mlx"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .parakeetTDTv3: "NVIDIA Parakeet TDT 0.6B v3 (MLX · Recommended Fallback)"
        case .parakeetTDTv2: "NVIDIA Parakeet TDT 0.6B v2 (MLX · EN)"
        case .whisperLargeV3Turbo: "Whisper Large v3 Turbo (MLX · Multilingual)"
        case .whisperSmallMultilingual: "Whisper Small (MLX · Lightweight)"
        }
    }

    public var backendPackage: String {
        switch self {
        case .parakeetTDTv3, .parakeetTDTv2: "parakeet-mlx"
        case .whisperLargeV3Turbo, .whisperSmallMultilingual: "mlx-whisper"
        }
    }

    public var estimatedSizeDescription: String {
        switch self {
        case .parakeetTDTv3, .parakeetTDTv2: "~2.5 GB · 25 languages · ultra-fast"
        case .whisperLargeV3Turbo: "~1.6 GB · 99 languages · high accuracy"
        case .whisperSmallMultilingual: "~480 MB · compact for 8 GB RAM"
        }
    }

    public var isParakeet: Bool {
        self == .parakeetTDTv3 || self == .parakeetTDTv2
    }
}

public struct LocalVoiceSTTPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Default STT engine: TinyASR (lightweight Rust, ~32 MiB) or MLX Parakeet / Whisper.
    public var primaryEngine: LocalSTTEngine
    /// TinyASR multilingual model preset (default `en-ru-uk`).
    public var tinyASRModel: TinyASRModelPreset
    /// Beam width for TinyASR full-context pass (1 = greedy fastest, 4 = default high accuracy).
    public var tinyASRBeamWidth: Int
    /// Use TinyASR's 700 KB `tinypar` model to format long transcripts (>300 chars) into paragraphs.
    public var tinyASRUseParagrapher: Bool
    /// Allow Parakeet MLX as a high-accuracy fallback (both automatic and agent-invoked via `VOICE_RETRANSCRIBE`).
    public var enableParakeetFallback: Bool
    /// Automatically re-transcribe with Parakeet MLX when TinyASR returns empty or suspiciously low-quality output.
    public var autoFallbackToParakeetOnLowQuality: Bool
    public var modelPreset: LocalSTTModelPreset
    /// Custom HuggingFace repo ID (to override the MLX preset)
    public var customModelID: String
    /// Automatically transcribe incoming Telegram voice messages (.ogg/.opus)
    public var autoTranscribeTelegramVoice: Bool
    /// Save voice note transcripts to Obsidian Vault
    public var saveTranscriptsToMemory: Bool
    /// Language code (auto / en / ru / uk)
    public var languageHint: String
    /// Parakeet decoding mode (greedy / beam)
    public var decodingMode: String
    /// Directory for the isolated TinyASR + Python/MLX runtimes and model cache
    public var runtimeDirectoryPath: String

    public init(
        enabled: Bool = true,
        primaryEngine: LocalSTTEngine = .tinyASR,
        tinyASRModel: TinyASRModelPreset = .enRuUk,
        tinyASRBeamWidth: Int = 4,
        tinyASRUseParagrapher: Bool = true,
        enableParakeetFallback: Bool = true,
        autoFallbackToParakeetOnLowQuality: Bool = true,
        modelPreset: LocalSTTModelPreset = .parakeetTDTv3,
        customModelID: String = "",
        autoTranscribeTelegramVoice: Bool = true,
        saveTranscriptsToMemory: Bool = true,
        languageHint: String = "auto",
        decodingMode: String = "greedy",
        runtimeDirectoryPath: String = Self.defaultRuntimePath()
    ) {
        self.enabled = enabled
        self.primaryEngine = primaryEngine
        self.tinyASRModel = tinyASRModel
        self.tinyASRBeamWidth = min(max(tinyASRBeamWidth, 1), 8)
        self.tinyASRUseParagrapher = tinyASRUseParagrapher
        self.enableParakeetFallback = enableParakeetFallback
        self.autoFallbackToParakeetOnLowQuality = autoFallbackToParakeetOnLowQuality
        self.modelPreset = modelPreset
        self.customModelID = customModelID
        self.autoTranscribeTelegramVoice = autoTranscribeTelegramVoice
        self.saveTranscriptsToMemory = saveTranscriptsToMemory
        self.languageHint = languageHint
        self.decodingMode = decodingMode
        self.runtimeDirectoryPath = runtimeDirectoryPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.primaryEngine = try c.decodeIfPresent(LocalSTTEngine.self, forKey: .primaryEngine) ?? .tinyASR
        self.tinyASRModel = try c.decodeIfPresent(TinyASRModelPreset.self, forKey: .tinyASRModel) ?? .enRuUk
        let beam = try c.decodeIfPresent(Int.self, forKey: .tinyASRBeamWidth) ?? 4
        self.tinyASRBeamWidth = min(max(beam, 1), 8)
        self.tinyASRUseParagrapher = try c.decodeIfPresent(Bool.self, forKey: .tinyASRUseParagrapher) ?? true
        self.enableParakeetFallback = try c.decodeIfPresent(Bool.self, forKey: .enableParakeetFallback) ?? true
        self.autoFallbackToParakeetOnLowQuality = try c.decodeIfPresent(Bool.self, forKey: .autoFallbackToParakeetOnLowQuality) ?? true
        self.modelPreset = try c.decodeIfPresent(LocalSTTModelPreset.self, forKey: .modelPreset) ?? .parakeetTDTv3
        self.customModelID = try c.decodeIfPresent(String.self, forKey: .customModelID) ?? ""
        self.autoTranscribeTelegramVoice = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeTelegramVoice) ?? true
        self.saveTranscriptsToMemory = try c.decodeIfPresent(Bool.self, forKey: .saveTranscriptsToMemory) ?? true
        self.languageHint = try c.decodeIfPresent(String.self, forKey: .languageHint) ?? "auto"
        self.decodingMode = try c.decodeIfPresent(String.self, forKey: .decodingMode) ?? "greedy"
        self.runtimeDirectoryPath = try c.decodeIfPresent(String.self, forKey: .runtimeDirectoryPath) ?? Self.defaultRuntimePath()
    }

    /// Active MLX model ID (Parakeet or Whisper).
    public var mlxModelID: String {
        let trimmed = customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? modelPreset.rawValue : trimmed
    }

    /// Active model identifier for the selected primary STT engine.
    public var activeModelID: String {
        switch primaryEngine {
        case .tinyASR:
            return "tinyasr/\(tinyASRModel.rawValue)"
        case .parakeetMLX, .whisperMLX:
            return mlxModelID
        }
    }

    public static func defaultRuntimePath() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("OpenBot", isDirectory: true)
            .appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent("local-stt", isDirectory: true)
            .path
    }
}

// MARK: - Agent Skills Plugin

public struct SkillsPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Directory storing skills (`<skillsDirectory>/<slug>/SKILL.md`)
    public var skillsDirectoryPath: String
    /// IDs of disabled skills
    public var disabledSkillIDs: [String]
    /// IDs of skills whose instructions are always included in the system prompt
    public var alwaysActiveSkillIDs: [String]
    /// Whether the agent may create new skills on its own when requested by the user in chat
    public var allowAgentSelfCreateSkills: Bool
    /// Learn constrained local methods from repeated exact matches.
    public var autoReflectSkillsEnabled: Bool

    public init(
        enabled: Bool = true,
        skillsDirectoryPath: String = Self.defaultSkillsPath(),
        disabledSkillIDs: [String] = [],
        alwaysActiveSkillIDs: [String] = [],
        allowAgentSelfCreateSkills: Bool = true,
        autoReflectSkillsEnabled: Bool = true
    ) {
        self.enabled = enabled
        self.skillsDirectoryPath = skillsDirectoryPath
        self.disabledSkillIDs = disabledSkillIDs
        self.alwaysActiveSkillIDs = alwaysActiveSkillIDs
        self.allowAgentSelfCreateSkills = allowAgentSelfCreateSkills
        self.autoReflectSkillsEnabled = autoReflectSkillsEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.skillsDirectoryPath = try c.decodeIfPresent(String.self, forKey: .skillsDirectoryPath) ?? Self.defaultSkillsPath()
        self.disabledSkillIDs = try c.decodeIfPresent([String].self, forKey: .disabledSkillIDs) ?? []
        self.alwaysActiveSkillIDs = try c.decodeIfPresent([String].self, forKey: .alwaysActiveSkillIDs) ?? []
        self.allowAgentSelfCreateSkills = try c.decodeIfPresent(Bool.self, forKey: .allowAgentSelfCreateSkills) ?? true
        self.autoReflectSkillsEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoReflectSkillsEnabled) ?? true
    }

    public static func defaultSkillsPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotSkills").path
    }
}

// MARK: - Personal Connectors Plugin (Apple Mail/Calendar/Notes + Google Gmail/Calendar)

public struct PersonalConnectorsPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Strictly read-only by default — agent can read/search but cannot create notes or events unless disabled.
    public var readOnlyEnforced: Bool
    /// Allow the AI agent to query connected sources via [[CONNECTOR_QUERY]] blocks.
    public var injectContextIntoAgent: Bool

    // Apple Ecosystem (macOS native EventKit + Mail/Notes automation)
    public var appleMailEnabled: Bool
    public var appleCalendarEnabled: Bool
    public var appleNotesEnabled: Bool
    public var appleMailMaxMessages: Int
    /// Optional list of Apple Mail account names or email addresses to include (empty = all enabled accounts).
    public var appleMailAccountFilter: [String]
    /// Controls how OpenBot manages Mail.app's process lifetime to avoid keeping it open or making sounds.
    public var appleMailLifecycleMode: AppleMailLifecycleMode
    /// Temporarily silence Mail.app notification sounds during short background fetch bursts.
    public var appleMailSilenceSoundsDuringFetch: Bool
    /// Short-term in-memory cache TTL (seconds) to avoid repeatedly launching Mail.app.
    public var appleMailCacheTTLSeconds: Int
    /// Minimum interval (minutes) between passive background Apple Mail scans when Mail.app is not running.
    public var appleMailBackgroundPollMinutes: Int
    public var appleCalendarLookaheadDays: Int
    public var appleNotesMaxNotes: Int
    public var appleNotesFolderFilter: String

    // Google Workspace (OAuth 2.0 PKCE — Gmail + Google Calendar)
    public var googleClientID: String
    public var googleAccountEmail: String
    public var gmailEnabled: Bool
    public var googleCalendarEnabled: Bool
    public var gmailMaxMessages: Int
    public var googleCalendarLookaheadDays: Int

    public init(
        enabled: Bool = false,
        readOnlyEnforced: Bool = true,
        injectContextIntoAgent: Bool = true,
        appleMailEnabled: Bool = false,
        appleCalendarEnabled: Bool = false,
        appleNotesEnabled: Bool = false,
        appleMailMaxMessages: Int = 15,
        appleMailAccountFilter: [String] = [],
        appleMailLifecycleMode: AppleMailLifecycleMode = .backgroundAutoQuit,
        appleMailSilenceSoundsDuringFetch: Bool = true,
        appleMailCacheTTLSeconds: Int = 120,
        appleMailBackgroundPollMinutes: Int = 20,
        appleCalendarLookaheadDays: Int = 7,
        appleNotesMaxNotes: Int = 20,
        appleNotesFolderFilter: String = "",
        googleClientID: String = "",
        googleAccountEmail: String = "",
        gmailEnabled: Bool = false,
        googleCalendarEnabled: Bool = false,
        gmailMaxMessages: Int = 15,
        googleCalendarLookaheadDays: Int = 7
    ) {
        self.enabled = enabled
        self.readOnlyEnforced = readOnlyEnforced
        self.injectContextIntoAgent = injectContextIntoAgent
        self.appleMailEnabled = appleMailEnabled
        self.appleCalendarEnabled = appleCalendarEnabled
        self.appleNotesEnabled = appleNotesEnabled
        self.appleMailMaxMessages = appleMailMaxMessages
        self.appleMailAccountFilter = appleMailAccountFilter
        self.appleMailLifecycleMode = appleMailLifecycleMode
        self.appleMailSilenceSoundsDuringFetch = appleMailSilenceSoundsDuringFetch
        self.appleMailCacheTTLSeconds = max(0, min(1800, appleMailCacheTTLSeconds))
        self.appleMailBackgroundPollMinutes = max(5, min(240, appleMailBackgroundPollMinutes))
        self.appleCalendarLookaheadDays = appleCalendarLookaheadDays
        self.appleNotesMaxNotes = appleNotesMaxNotes
        self.appleNotesFolderFilter = appleNotesFolderFilter
        self.googleClientID = googleClientID
        self.googleAccountEmail = googleAccountEmail
        self.gmailEnabled = gmailEnabled
        self.googleCalendarEnabled = googleCalendarEnabled
        self.gmailMaxMessages = gmailMaxMessages
        self.googleCalendarLookaheadDays = googleCalendarLookaheadDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.readOnlyEnforced = try c.decodeIfPresent(Bool.self, forKey: .readOnlyEnforced) ?? true
        self.injectContextIntoAgent = try c.decodeIfPresent(Bool.self, forKey: .injectContextIntoAgent) ?? true
        self.appleMailEnabled = try c.decodeIfPresent(Bool.self, forKey: .appleMailEnabled) ?? false
        self.appleCalendarEnabled = try c.decodeIfPresent(Bool.self, forKey: .appleCalendarEnabled) ?? false
        self.appleNotesEnabled = try c.decodeIfPresent(Bool.self, forKey: .appleNotesEnabled) ?? false
        self.appleMailMaxMessages = try c.decodeIfPresent(Int.self, forKey: .appleMailMaxMessages) ?? 15
        self.appleMailAccountFilter = try c.decodeIfPresent([String].self, forKey: .appleMailAccountFilter) ?? []
        self.appleMailLifecycleMode = try c.decodeIfPresent(AppleMailLifecycleMode.self, forKey: .appleMailLifecycleMode) ?? .backgroundAutoQuit
        self.appleMailSilenceSoundsDuringFetch = try c.decodeIfPresent(Bool.self, forKey: .appleMailSilenceSoundsDuringFetch) ?? true
        let rawCacheTTL = try c.decodeIfPresent(Int.self, forKey: .appleMailCacheTTLSeconds) ?? 120
        self.appleMailCacheTTLSeconds = max(0, min(1800, rawCacheTTL))
        let rawPollMinutes = try c.decodeIfPresent(Int.self, forKey: .appleMailBackgroundPollMinutes) ?? 20
        self.appleMailBackgroundPollMinutes = max(5, min(240, rawPollMinutes))
        self.appleCalendarLookaheadDays = try c.decodeIfPresent(Int.self, forKey: .appleCalendarLookaheadDays) ?? 7
        self.appleNotesMaxNotes = try c.decodeIfPresent(Int.self, forKey: .appleNotesMaxNotes) ?? 20
        self.appleNotesFolderFilter = try c.decodeIfPresent(String.self, forKey: .appleNotesFolderFilter) ?? ""
        self.googleClientID = try c.decodeIfPresent(String.self, forKey: .googleClientID) ?? ""
        self.googleAccountEmail = try c.decodeIfPresent(String.self, forKey: .googleAccountEmail) ?? ""
        self.gmailEnabled = try c.decodeIfPresent(Bool.self, forKey: .gmailEnabled) ?? false
        self.googleCalendarEnabled = try c.decodeIfPresent(Bool.self, forKey: .googleCalendarEnabled) ?? false
        self.gmailMaxMessages = try c.decodeIfPresent(Int.self, forKey: .gmailMaxMessages) ?? 15
        self.googleCalendarLookaheadDays = try c.decodeIfPresent(Int.self, forKey: .googleCalendarLookaheadDays) ?? 7
    }

    public var hasAnySourceEnabled: Bool {
        appleMailEnabled || appleCalendarEnabled || appleNotesEnabled || gmailEnabled || googleCalendarEnabled
    }

    public var enabledSourcesCount: Int {
        [appleMailEnabled, appleCalendarEnabled, appleNotesEnabled, gmailEnabled, googleCalendarEnabled]
            .filter { $0 }
            .count
    }
}

// MARK: - YouTube Plugin Config

public struct YouTubePluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var allowVideoDownloads: Bool
    public var allowAudioExport: Bool
    /// Automatically export audio and transcribe via LocalVoiceSTTPlugin when subtitles are unavailable.
    public var autoTranscribeWhenNoSubtitles: Bool
    public var fetchCommentsByDefault: Bool
    public var maxComments: Int
    public var preferredSubtitleLanguages: [String]
    public var maxVideoQuality: MediaVideoQuality
    public var audioFormat: MediaAudioFormat
    public var browserCookiesSource: BrowserCookiesSource
    public var saveDirectoryPath: String
    public var injectContextIntoAgent: Bool
    public var saveAnalysisToVault: Bool

    public init(
        enabled: Bool = false,
        allowVideoDownloads: Bool = true,
        allowAudioExport: Bool = true,
        autoTranscribeWhenNoSubtitles: Bool = true,
        fetchCommentsByDefault: Bool = true,
        maxComments: Int = 30,
        preferredSubtitleLanguages: [String] = ["en", "ru"],
        maxVideoQuality: MediaVideoQuality = .p1080,
        audioFormat: MediaAudioFormat = .m4a,
        browserCookiesSource: BrowserCookiesSource = .none,
        saveDirectoryPath: String = Self.defaultSaveDirectoryPath(),
        injectContextIntoAgent: Bool = true,
        saveAnalysisToVault: Bool = false
    ) {
        self.enabled = enabled
        self.allowVideoDownloads = allowVideoDownloads
        self.allowAudioExport = allowAudioExport
        self.autoTranscribeWhenNoSubtitles = autoTranscribeWhenNoSubtitles
        self.fetchCommentsByDefault = fetchCommentsByDefault
        self.maxComments = max(1, min(200, maxComments))
        self.preferredSubtitleLanguages = preferredSubtitleLanguages
        self.maxVideoQuality = maxVideoQuality
        self.audioFormat = audioFormat
        self.browserCookiesSource = browserCookiesSource
        self.saveDirectoryPath = saveDirectoryPath
        self.injectContextIntoAgent = injectContextIntoAgent
        self.saveAnalysisToVault = saveAnalysisToVault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.allowVideoDownloads = try c.decodeIfPresent(Bool.self, forKey: .allowVideoDownloads) ?? true
        self.allowAudioExport = try c.decodeIfPresent(Bool.self, forKey: .allowAudioExport) ?? true
        self.autoTranscribeWhenNoSubtitles = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeWhenNoSubtitles) ?? true
        self.fetchCommentsByDefault = try c.decodeIfPresent(Bool.self, forKey: .fetchCommentsByDefault) ?? true
        self.maxComments = max(1, min(200, try c.decodeIfPresent(Int.self, forKey: .maxComments) ?? 30))
        self.preferredSubtitleLanguages = try c.decodeIfPresent([String].self, forKey: .preferredSubtitleLanguages) ?? ["en", "ru"]
        self.maxVideoQuality = try c.decodeIfPresent(MediaVideoQuality.self, forKey: .maxVideoQuality) ?? .p1080
        self.audioFormat = try c.decodeIfPresent(MediaAudioFormat.self, forKey: .audioFormat) ?? .m4a
        self.browserCookiesSource = try c.decodeIfPresent(BrowserCookiesSource.self, forKey: .browserCookiesSource) ?? .none
        self.saveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath) ?? Self.defaultSaveDirectoryPath()
        self.injectContextIntoAgent = try c.decodeIfPresent(Bool.self, forKey: .injectContextIntoAgent) ?? true
        self.saveAnalysisToVault = try c.decodeIfPresent(Bool.self, forKey: .saveAnalysisToVault) ?? false
    }

    public static func defaultSaveDirectoryPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotMedia/YouTube").path
    }
}

// MARK: - TikTok Plugin Config

public struct TikTokPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var allowVideoDownloads: Bool
    public var allowAudioExport: Bool
    /// Automatically export audio and transcribe via LocalVoiceSTTPlugin for full spoken context.
    public var autoTranscribeAudio: Bool
    public var fetchCommentsByDefault: Bool
    public var maxComments: Int
    public var maxVideoQuality: MediaVideoQuality
    public var audioFormat: MediaAudioFormat
    public var browserCookiesSource: BrowserCookiesSource
    public var saveDirectoryPath: String
    public var injectContextIntoAgent: Bool
    public var saveAnalysisToVault: Bool

    public init(
        enabled: Bool = false,
        allowVideoDownloads: Bool = true,
        allowAudioExport: Bool = true,
        autoTranscribeAudio: Bool = true,
        fetchCommentsByDefault: Bool = true,
        maxComments: Int = 30,
        maxVideoQuality: MediaVideoQuality = .p1080,
        audioFormat: MediaAudioFormat = .m4a,
        browserCookiesSource: BrowserCookiesSource = .none,
        saveDirectoryPath: String = Self.defaultSaveDirectoryPath(),
        injectContextIntoAgent: Bool = true,
        saveAnalysisToVault: Bool = false
    ) {
        self.enabled = enabled
        self.allowVideoDownloads = allowVideoDownloads
        self.allowAudioExport = allowAudioExport
        self.autoTranscribeAudio = autoTranscribeAudio
        self.fetchCommentsByDefault = fetchCommentsByDefault
        self.maxComments = max(1, min(200, maxComments))
        self.maxVideoQuality = maxVideoQuality
        self.audioFormat = audioFormat
        self.browserCookiesSource = browserCookiesSource
        self.saveDirectoryPath = saveDirectoryPath
        self.injectContextIntoAgent = injectContextIntoAgent
        self.saveAnalysisToVault = saveAnalysisToVault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.allowVideoDownloads = try c.decodeIfPresent(Bool.self, forKey: .allowVideoDownloads) ?? true
        self.allowAudioExport = try c.decodeIfPresent(Bool.self, forKey: .allowAudioExport) ?? true
        self.autoTranscribeAudio = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeAudio) ?? true
        self.fetchCommentsByDefault = try c.decodeIfPresent(Bool.self, forKey: .fetchCommentsByDefault) ?? true
        self.maxComments = max(1, min(200, try c.decodeIfPresent(Int.self, forKey: .maxComments) ?? 30))
        self.maxVideoQuality = try c.decodeIfPresent(MediaVideoQuality.self, forKey: .maxVideoQuality) ?? .p1080
        self.audioFormat = try c.decodeIfPresent(MediaAudioFormat.self, forKey: .audioFormat) ?? .m4a
        self.browserCookiesSource = try c.decodeIfPresent(BrowserCookiesSource.self, forKey: .browserCookiesSource) ?? .none
        self.saveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath) ?? Self.defaultSaveDirectoryPath()
        self.injectContextIntoAgent = try c.decodeIfPresent(Bool.self, forKey: .injectContextIntoAgent) ?? true
        self.saveAnalysisToVault = try c.decodeIfPresent(Bool.self, forKey: .saveAnalysisToVault) ?? false
    }

    public static func defaultSaveDirectoryPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotMedia/TikTok").path
    }
}

// MARK: - Instagram Reels Plugin Config

public struct InstagramPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var allowVideoDownloads: Bool
    public var allowAudioExport: Bool
    /// Automatically export audio and transcribe via LocalVoiceSTTPlugin for full spoken Reels context.
    public var autoTranscribeAudio: Bool
    public var fetchCommentsByDefault: Bool
    public var maxComments: Int
    public var maxVideoQuality: MediaVideoQuality
    public var audioFormat: MediaAudioFormat
    public var browserCookiesSource: BrowserCookiesSource
    public var saveDirectoryPath: String
    public var injectContextIntoAgent: Bool
    public var saveAnalysisToVault: Bool

    public init(
        enabled: Bool = false,
        allowVideoDownloads: Bool = true,
        allowAudioExport: Bool = true,
        autoTranscribeAudio: Bool = true,
        fetchCommentsByDefault: Bool = true,
        maxComments: Int = 30,
        maxVideoQuality: MediaVideoQuality = .p1080,
        audioFormat: MediaAudioFormat = .m4a,
        browserCookiesSource: BrowserCookiesSource = .none,
        saveDirectoryPath: String = Self.defaultSaveDirectoryPath(),
        injectContextIntoAgent: Bool = true,
        saveAnalysisToVault: Bool = false
    ) {
        self.enabled = enabled
        self.allowVideoDownloads = allowVideoDownloads
        self.allowAudioExport = allowAudioExport
        self.autoTranscribeAudio = autoTranscribeAudio
        self.fetchCommentsByDefault = fetchCommentsByDefault
        self.maxComments = max(1, min(200, maxComments))
        self.maxVideoQuality = maxVideoQuality
        self.audioFormat = audioFormat
        self.browserCookiesSource = browserCookiesSource
        self.saveDirectoryPath = saveDirectoryPath
        self.injectContextIntoAgent = injectContextIntoAgent
        self.saveAnalysisToVault = saveAnalysisToVault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.allowVideoDownloads = try c.decodeIfPresent(Bool.self, forKey: .allowVideoDownloads) ?? true
        self.allowAudioExport = try c.decodeIfPresent(Bool.self, forKey: .allowAudioExport) ?? true
        self.autoTranscribeAudio = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeAudio) ?? true
        self.fetchCommentsByDefault = try c.decodeIfPresent(Bool.self, forKey: .fetchCommentsByDefault) ?? true
        self.maxComments = max(1, min(200, try c.decodeIfPresent(Int.self, forKey: .maxComments) ?? 30))
        self.maxVideoQuality = try c.decodeIfPresent(MediaVideoQuality.self, forKey: .maxVideoQuality) ?? .p1080
        self.audioFormat = try c.decodeIfPresent(MediaAudioFormat.self, forKey: .audioFormat) ?? .m4a
        self.browserCookiesSource = try c.decodeIfPresent(BrowserCookiesSource.self, forKey: .browserCookiesSource) ?? .none
        self.saveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath) ?? Self.defaultSaveDirectoryPath()
        self.injectContextIntoAgent = try c.decodeIfPresent(Bool.self, forKey: .injectContextIntoAgent) ?? true
        self.saveAnalysisToVault = try c.decodeIfPresent(Bool.self, forKey: .saveAnalysisToVault) ?? false
    }

    public static func defaultSaveDirectoryPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotMedia/Instagram").path
    }
}

// MARK: - X (Twitter) Plugin Config

public struct TwitterPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var allowVideoDownloads: Bool
    public var allowAudioExport: Bool
    /// Automatically transcribe spoken audio on video posts via LocalVoiceSTTPlugin.
    public var autoTranscribeVideoAudio: Bool
    public var fetchRepliesByDefault: Bool
    public var maxReplies: Int
    public var maxVideoQuality: MediaVideoQuality
    public var audioFormat: MediaAudioFormat
    public var browserCookiesSource: BrowserCookiesSource
    public var saveDirectoryPath: String
    public var injectContextIntoAgent: Bool
    public var saveAnalysisToVault: Bool

    public init(
        enabled: Bool = false,
        allowVideoDownloads: Bool = true,
        allowAudioExport: Bool = true,
        autoTranscribeVideoAudio: Bool = true,
        fetchRepliesByDefault: Bool = true,
        maxReplies: Int = 20,
        maxVideoQuality: MediaVideoQuality = .p1080,
        audioFormat: MediaAudioFormat = .m4a,
        browserCookiesSource: BrowserCookiesSource = .none,
        saveDirectoryPath: String = Self.defaultSaveDirectoryPath(),
        injectContextIntoAgent: Bool = true,
        saveAnalysisToVault: Bool = false
    ) {
        self.enabled = enabled
        self.allowVideoDownloads = allowVideoDownloads
        self.allowAudioExport = allowAudioExport
        self.autoTranscribeVideoAudio = autoTranscribeVideoAudio
        self.fetchRepliesByDefault = fetchRepliesByDefault
        self.maxReplies = max(1, min(100, maxReplies))
        self.maxVideoQuality = maxVideoQuality
        self.audioFormat = audioFormat
        self.browserCookiesSource = browserCookiesSource
        self.saveDirectoryPath = saveDirectoryPath
        self.injectContextIntoAgent = injectContextIntoAgent
        self.saveAnalysisToVault = saveAnalysisToVault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.allowVideoDownloads = try c.decodeIfPresent(Bool.self, forKey: .allowVideoDownloads) ?? true
        self.allowAudioExport = try c.decodeIfPresent(Bool.self, forKey: .allowAudioExport) ?? true
        self.autoTranscribeVideoAudio = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeVideoAudio) ?? true
        self.fetchRepliesByDefault = try c.decodeIfPresent(Bool.self, forKey: .fetchRepliesByDefault) ?? true
        self.maxReplies = max(1, min(100, try c.decodeIfPresent(Int.self, forKey: .maxReplies) ?? 20))
        self.maxVideoQuality = try c.decodeIfPresent(MediaVideoQuality.self, forKey: .maxVideoQuality) ?? .p1080
        self.audioFormat = try c.decodeIfPresent(MediaAudioFormat.self, forKey: .audioFormat) ?? .m4a
        self.browserCookiesSource = try c.decodeIfPresent(BrowserCookiesSource.self, forKey: .browserCookiesSource) ?? .none
        self.saveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath) ?? Self.defaultSaveDirectoryPath()
        self.injectContextIntoAgent = try c.decodeIfPresent(Bool.self, forKey: .injectContextIntoAgent) ?? true
        self.saveAnalysisToVault = try c.decodeIfPresent(Bool.self, forKey: .saveAnalysisToVault) ?? false
    }

    public static func defaultSaveDirectoryPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotMedia/Twitter").path
    }
}

// MARK: - Threads Plugin Config

public struct ThreadsPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var allowVideoDownloads: Bool
    public var allowAudioExport: Bool
    /// Automatically transcribe spoken audio on Threads video posts via LocalVoiceSTTPlugin.
    public var autoTranscribeVideoAudio: Bool
    public var fetchRepliesByDefault: Bool
    public var maxReplies: Int
    public var maxVideoQuality: MediaVideoQuality
    public var audioFormat: MediaAudioFormat
    public var browserCookiesSource: BrowserCookiesSource
    public var saveDirectoryPath: String
    public var injectContextIntoAgent: Bool
    public var saveAnalysisToVault: Bool

    public init(
        enabled: Bool = false,
        allowVideoDownloads: Bool = true,
        allowAudioExport: Bool = true,
        autoTranscribeVideoAudio: Bool = true,
        fetchRepliesByDefault: Bool = true,
        maxReplies: Int = 20,
        maxVideoQuality: MediaVideoQuality = .p1080,
        audioFormat: MediaAudioFormat = .m4a,
        browserCookiesSource: BrowserCookiesSource = .none,
        saveDirectoryPath: String = Self.defaultSaveDirectoryPath(),
        injectContextIntoAgent: Bool = true,
        saveAnalysisToVault: Bool = false
    ) {
        self.enabled = enabled
        self.allowVideoDownloads = allowVideoDownloads
        self.allowAudioExport = allowAudioExport
        self.autoTranscribeVideoAudio = autoTranscribeVideoAudio
        self.fetchRepliesByDefault = fetchRepliesByDefault
        self.maxReplies = max(1, min(100, maxReplies))
        self.maxVideoQuality = maxVideoQuality
        self.audioFormat = audioFormat
        self.browserCookiesSource = browserCookiesSource
        self.saveDirectoryPath = saveDirectoryPath
        self.injectContextIntoAgent = injectContextIntoAgent
        self.saveAnalysisToVault = saveAnalysisToVault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.allowVideoDownloads = try c.decodeIfPresent(Bool.self, forKey: .allowVideoDownloads) ?? true
        self.allowAudioExport = try c.decodeIfPresent(Bool.self, forKey: .allowAudioExport) ?? true
        self.autoTranscribeVideoAudio = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeVideoAudio) ?? true
        self.fetchRepliesByDefault = try c.decodeIfPresent(Bool.self, forKey: .fetchRepliesByDefault) ?? true
        self.maxReplies = max(1, min(100, try c.decodeIfPresent(Int.self, forKey: .maxReplies) ?? 20))
        self.maxVideoQuality = try c.decodeIfPresent(MediaVideoQuality.self, forKey: .maxVideoQuality) ?? .p1080
        self.audioFormat = try c.decodeIfPresent(MediaAudioFormat.self, forKey: .audioFormat) ?? .m4a
        self.browserCookiesSource = try c.decodeIfPresent(BrowserCookiesSource.self, forKey: .browserCookiesSource) ?? .none
        self.saveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath) ?? Self.defaultSaveDirectoryPath()
        self.injectContextIntoAgent = try c.decodeIfPresent(Bool.self, forKey: .injectContextIntoAgent) ?? true
        self.saveAnalysisToVault = try c.decodeIfPresent(Bool.self, forKey: .saveAnalysisToVault) ?? false
    }

    public static func defaultSaveDirectoryPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotMedia/Threads").path
    }
}

// MARK: - Built-in Proactive Companion Config

/// Built-in always-on Proactive Companion ("Chief of Staff") settings.
/// Passively learns from personal chats/connectors, tracks promises & commitments in Task Ledger,
/// updates USER.md and Obsidian Vault, detects when the owner comes online, and reaches out
/// only when there is genuinely helpful or forgotten actionable context.
public struct ProactiveCompanionConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var passiveScanIntervalMinutes: Int
    public var presenceDetectionEnabled: Bool
    public var awayThresholdMinutes: Int
    public var autoPrepareCommitments: Bool
    public var scanPrimaryTelegram: Bool
    public var includeGroupsInPassiveScan: Bool
    public var includeChannelsInPassiveScan: Bool
    public var realtimePrimaryTelegramWatcher: Bool
    public var scanPersonalConnectors: Bool
    public var trackTelegramPresence: Bool
    public var morningWakeUpBriefingEnabled: Bool
    public var wakeUpEarliestHour: Int
    public var maxProactiveNudgesPerDay: Int
    public var minMinutesBetweenNudges: Int

    public init(
        enabled: Bool = true,
        passiveScanIntervalMinutes: Int = 45,
        presenceDetectionEnabled: Bool = true,
        awayThresholdMinutes: Int = 45,
        autoPrepareCommitments: Bool = true,
        scanPrimaryTelegram: Bool = true,
        includeGroupsInPassiveScan: Bool = false,
        includeChannelsInPassiveScan: Bool = false,
        realtimePrimaryTelegramWatcher: Bool = true,
        scanPersonalConnectors: Bool = true,
        trackTelegramPresence: Bool = true,
        morningWakeUpBriefingEnabled: Bool = false,
        wakeUpEarliestHour: Int = 7,
        maxProactiveNudgesPerDay: Int = 6,
        minMinutesBetweenNudges: Int = 60
    ) {
        self.enabled = enabled
        self.passiveScanIntervalMinutes = min(max(passiveScanIntervalMinutes, 15), 360)
        self.presenceDetectionEnabled = presenceDetectionEnabled
        self.awayThresholdMinutes = min(max(awayThresholdMinutes, 10), 240)
        self.autoPrepareCommitments = autoPrepareCommitments
        self.scanPrimaryTelegram = scanPrimaryTelegram
        self.includeGroupsInPassiveScan = includeGroupsInPassiveScan
        self.includeChannelsInPassiveScan = includeChannelsInPassiveScan
        self.realtimePrimaryTelegramWatcher = realtimePrimaryTelegramWatcher
        self.scanPersonalConnectors = scanPersonalConnectors
        self.trackTelegramPresence = trackTelegramPresence
        self.morningWakeUpBriefingEnabled = morningWakeUpBriefingEnabled
        self.wakeUpEarliestHour = min(max(wakeUpEarliestHour, 4), 12)
        self.maxProactiveNudgesPerDay = min(max(maxProactiveNudgesPerDay, 1), 24)
        self.minMinutesBetweenNudges = min(max(minMinutesBetweenNudges, 15), 360)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let interval = try c.decodeIfPresent(Int.self, forKey: .passiveScanIntervalMinutes) ?? 45
        self.passiveScanIntervalMinutes = min(max(interval, 15), 360)
        self.presenceDetectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .presenceDetectionEnabled) ?? true
        let away = try c.decodeIfPresent(Int.self, forKey: .awayThresholdMinutes) ?? 45
        self.awayThresholdMinutes = min(max(away, 10), 240)
        self.autoPrepareCommitments = try c.decodeIfPresent(Bool.self, forKey: .autoPrepareCommitments) ?? true
        self.scanPrimaryTelegram = try c.decodeIfPresent(Bool.self, forKey: .scanPrimaryTelegram) ?? true
        self.includeGroupsInPassiveScan = try c.decodeIfPresent(Bool.self, forKey: .includeGroupsInPassiveScan) ?? false
        self.includeChannelsInPassiveScan = try c.decodeIfPresent(Bool.self, forKey: .includeChannelsInPassiveScan) ?? false
        self.realtimePrimaryTelegramWatcher = try c.decodeIfPresent(Bool.self, forKey: .realtimePrimaryTelegramWatcher) ?? true
        self.scanPersonalConnectors = try c.decodeIfPresent(Bool.self, forKey: .scanPersonalConnectors) ?? true
        self.trackTelegramPresence = try c.decodeIfPresent(Bool.self, forKey: .trackTelegramPresence) ?? true
        self.morningWakeUpBriefingEnabled = try c.decodeIfPresent(Bool.self, forKey: .morningWakeUpBriefingEnabled) ?? false
        let wakeHour = try c.decodeIfPresent(Int.self, forKey: .wakeUpEarliestHour) ?? 7
        self.wakeUpEarliestHour = min(max(wakeHour, 4), 12)
        let maxNudges = try c.decodeIfPresent(Int.self, forKey: .maxProactiveNudgesPerDay) ?? 6
        self.maxProactiveNudgesPerDay = min(max(maxNudges, 1), 24)
        let cooldown = try c.decodeIfPresent(Int.self, forKey: .minMinutesBetweenNudges) ?? 60
        self.minMinutesBetweenNudges = min(max(cooldown, 15), 360)
    }
}

// MARK: - Daily Analysis (Twice-Daily Capture Audit) Config

/// Built-in twice-daily "Daily Analysis" sweep: two seeded agent-turn loops (morning and
/// evening) that audit everything the owner communicated since the previous sweep across
/// OpenBot chats, personal Telegram (when connected), mail and calendar (when enabled),
/// record anything that should have been recorded (promises -> Task Ledger, facts ->
/// Obsidian Vault, habits -> USER.md), proactively prepare forgotten commitments, and stay
/// silent unless the owner needs to act. Times are user-configurable in Settings.
public struct DailyAnalysisConfig: Codable, Equatable, Sendable {
    /// Recommended default sweep times (local Mac time).
    public static let recommendedMorningHour = 9
    public static let recommendedMorningMinute = 0
    public static let recommendedEveningHour = 21
    public static let recommendedEveningMinute = 0

    public var enabled: Bool
    public var morningHour: Int
    public var morningMinute: Int
    public var eveningHour: Int
    public var eveningMinute: Int
    /// Internal one-time seeding marker. Once the two system loops have been created,
    /// manually deleting one of them (in Proactive Loops) is respected; toggling Daily
    /// Analysis off and on again recreates missing loops.
    public var loopsSeeded: Bool

    public init(
        enabled: Bool = true,
        morningHour: Int = DailyAnalysisConfig.recommendedMorningHour,
        morningMinute: Int = DailyAnalysisConfig.recommendedMorningMinute,
        eveningHour: Int = DailyAnalysisConfig.recommendedEveningHour,
        eveningMinute: Int = DailyAnalysisConfig.recommendedEveningMinute,
        loopsSeeded: Bool = false
    ) {
        self.enabled = enabled
        self.morningHour = min(max(morningHour, 0), 23)
        self.morningMinute = min(max(morningMinute, 0), 59)
        self.eveningHour = min(max(eveningHour, 0), 23)
        self.eveningMinute = min(max(eveningMinute, 0), 59)
        self.loopsSeeded = loopsSeeded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let morningHour = try c.decodeIfPresent(Int.self, forKey: .morningHour) ?? Self.recommendedMorningHour
        self.morningHour = min(max(morningHour, 0), 23)
        let morningMinute = try c.decodeIfPresent(Int.self, forKey: .morningMinute) ?? Self.recommendedMorningMinute
        self.morningMinute = min(max(morningMinute, 0), 59)
        let eveningHour = try c.decodeIfPresent(Int.self, forKey: .eveningHour) ?? Self.recommendedEveningHour
        self.eveningHour = min(max(eveningHour, 0), 23)
        let eveningMinute = try c.decodeIfPresent(Int.self, forKey: .eveningMinute) ?? Self.recommendedEveningMinute
        self.eveningMinute = min(max(eveningMinute, 0), 59)
        self.loopsSeeded = try c.decodeIfPresent(Bool.self, forKey: .loopsSeeded) ?? false
    }

    /// Resolved morning sweep time. Always equals the configured morning time.
    public var resolvedMorningTime: (hour: Int, minute: Int) {
        (hour: morningHour, minute: morningMinute)
    }

    /// Resolved evening sweep time. When both sweeps are configured for the exact same
    /// minute, the evening sweep shifts one hour later so the two runs never collide.
    public var resolvedEveningTime: (hour: Int, minute: Int) {
        if eveningHour == morningHour && eveningMinute == morningMinute {
            let total = (eveningHour * 60 + eveningMinute + 60) % (24 * 60)
            return (hour: total / 60, minute: total % 60)
        }
        return (hour: eveningHour, minute: eveningMinute)
    }

    /// Short user-facing summary, e.g. "09:00 and 21:00".
    public var timesSummary: String {
        let morning = resolvedMorningTime
        let evening = resolvedEveningTime
        return String(format: "%02d:%02d and %02d:%02d", morning.hour, morning.minute, evening.hour, evening.minute)
    }
}

// MARK: - Bidirectional Telegram Media Exchange & Library Config

public struct MediaExchangeConfig: Codable, Equatable, Sendable {
    /// Enable receiving, understanding (vision/keyframes/STT), saving, and sending photos/videos/files via Telegram.
    public var enabled: Bool
    /// Ephemeral inbox directory for incoming Telegram media used as conversational context.
    public var inboxDirectoryPath: String
    /// Permanent media library root directory for items the owner asks OpenBot to save.
    public var savedLibraryDirectoryPath: String
    /// Maximum file size in MB to auto-download from incoming owner Telegram messages (1..2000).
    public var maxIncomingDownloadMB: Int
    /// Maximum file size in MB allowed when sending outgoing media to the owner via Telegram (1..2000).
    public var maxOutgoingUploadMB: Int
    /// Days to retain unsaved ephemeral inbox files before automatic cleanup (1..90).
    public var inboxRetentionDays: Int
    /// Maximum pixel dimension (longest edge) when encoding images for LLM vision context (512..2048).
    public var visionMaxImageDimension: Int
    /// Maximum evenly-spaced keyframes extracted from a video/video_note/animation for LLM vision (1..8).
    public var maxVideoKeyframes: Int
    /// Automatically transcribe spoken audio inside incoming videos and video notes using Local Voice STT.
    public var autoTranscribeVideoAudio: Bool
    /// Coalescing window in milliseconds for grouping multi-photo Telegram albums into one agent turn (200..3000).
    public var albumCoalesceWindowMs: Int

    public static var defaultInboxDirectoryPath: String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return appSupport.appendingPathComponent("OpenBot/MediaInbox", isDirectory: true).path
    }

    public static var defaultSavedLibraryDirectoryPath: String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return docs.appendingPathComponent("OpenBotMedia", isDirectory: true).path
    }

    public init(
        enabled: Bool = true,
        inboxDirectoryPath: String = MediaExchangeConfig.defaultInboxDirectoryPath,
        savedLibraryDirectoryPath: String = MediaExchangeConfig.defaultSavedLibraryDirectoryPath,
        maxIncomingDownloadMB: Int = 100,
        maxOutgoingUploadMB: Int = 500,
        inboxRetentionDays: Int = 7,
        visionMaxImageDimension: Int = 1568,
        maxVideoKeyframes: Int = 4,
        autoTranscribeVideoAudio: Bool = true,
        albumCoalesceWindowMs: Int = 850
    ) {
        self.enabled = enabled
        self.inboxDirectoryPath = inboxDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultInboxDirectoryPath
            : inboxDirectoryPath
        self.savedLibraryDirectoryPath = savedLibraryDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultSavedLibraryDirectoryPath
            : savedLibraryDirectoryPath
        self.maxIncomingDownloadMB = min(max(maxIncomingDownloadMB, 1), 2000)
        self.maxOutgoingUploadMB = min(max(maxOutgoingUploadMB, 1), 2000)
        self.inboxRetentionDays = min(max(inboxRetentionDays, 1), 90)
        self.visionMaxImageDimension = min(max(visionMaxImageDimension, 512), 2048)
        self.maxVideoKeyframes = min(max(maxVideoKeyframes, 1), 8)
        self.autoTranscribeVideoAudio = autoTranscribeVideoAudio
        self.albumCoalesceWindowMs = min(max(albumCoalesceWindowMs, 200), 3000)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let inbox = try c.decodeIfPresent(String.self, forKey: .inboxDirectoryPath) ?? Self.defaultInboxDirectoryPath
        self.inboxDirectoryPath = inbox.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultInboxDirectoryPath
            : inbox
        let saved = try c.decodeIfPresent(String.self, forKey: .savedLibraryDirectoryPath) ?? Self.defaultSavedLibraryDirectoryPath
        self.savedLibraryDirectoryPath = saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultSavedLibraryDirectoryPath
            : saved
        self.maxIncomingDownloadMB = min(max(try c.decodeIfPresent(Int.self, forKey: .maxIncomingDownloadMB) ?? 100, 1), 2000)
        self.maxOutgoingUploadMB = min(max(try c.decodeIfPresent(Int.self, forKey: .maxOutgoingUploadMB) ?? 500, 1), 2000)
        self.inboxRetentionDays = min(max(try c.decodeIfPresent(Int.self, forKey: .inboxRetentionDays) ?? 7, 1), 90)
        self.visionMaxImageDimension = min(max(try c.decodeIfPresent(Int.self, forKey: .visionMaxImageDimension) ?? 1568, 512), 2048)
        self.maxVideoKeyframes = min(max(try c.decodeIfPresent(Int.self, forKey: .maxVideoKeyframes) ?? 4, 1), 8)
        self.autoTranscribeVideoAudio = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeVideoAudio) ?? true
        self.albumCoalesceWindowMs = min(max(try c.decodeIfPresent(Int.self, forKey: .albumCoalesceWindowMs) ?? 850, 200), 3000)
    }
}

// MARK: - Root Application Config

public struct AppConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var ai: AIRoutingConfig
    public var decisionModel: DecisionModelConfig
    public var realtimeVoice: RealtimeVoiceConfig
    public var secondaryTelegram: SecondaryTelegramConfig
    public var primaryTelegramPlugin: PrimaryTelegramPluginConfig
    public var memoryVaultPlugin: MemoryVaultPluginConfig
    public var agentVMPlugin: AgentVMPluginConfig
    public var localVoiceSTTPlugin: LocalVoiceSTTPluginConfig
    public var skillsPlugin: SkillsPluginConfig
    public var personalConnectorsPlugin: PersonalConnectorsPluginConfig
    public var youtubePlugin: YouTubePluginConfig
    public var tiktokPlugin: TikTokPluginConfig
    public var instagramPlugin: InstagramPluginConfig
    public var twitterPlugin: TwitterPluginConfig
    public var threadsPlugin: ThreadsPluginConfig
    public var documentOfficePlugin: DocumentOfficePluginConfig
    public var guestAccess: GuestAccessConfig
    public var security: CoreSecurityConfig
    public var proactiveCompanion: ProactiveCompanionConfig
    public var dailyAnalysis: DailyAnalysisConfig
    public var mediaExchange: MediaExchangeConfig
    public var directChatDisplay: DirectChatDisplaySettings

    public init(
        schemaVersion: Int = 2,
        ai: AIRoutingConfig = AIRoutingConfig(),
        decisionModel: DecisionModelConfig = DecisionModelConfig(),
        realtimeVoice: RealtimeVoiceConfig = RealtimeVoiceConfig(),
        secondaryTelegram: SecondaryTelegramConfig = SecondaryTelegramConfig(),
        primaryTelegramPlugin: PrimaryTelegramPluginConfig = PrimaryTelegramPluginConfig(),
        memoryVaultPlugin: MemoryVaultPluginConfig = MemoryVaultPluginConfig(),
        agentVMPlugin: AgentVMPluginConfig = AgentVMPluginConfig(),
        localVoiceSTTPlugin: LocalVoiceSTTPluginConfig = LocalVoiceSTTPluginConfig(),
        skillsPlugin: SkillsPluginConfig = SkillsPluginConfig(),
        personalConnectorsPlugin: PersonalConnectorsPluginConfig = PersonalConnectorsPluginConfig(),
        youtubePlugin: YouTubePluginConfig = YouTubePluginConfig(),
        tiktokPlugin: TikTokPluginConfig = TikTokPluginConfig(),
        instagramPlugin: InstagramPluginConfig = InstagramPluginConfig(),
        twitterPlugin: TwitterPluginConfig = TwitterPluginConfig(),
        threadsPlugin: ThreadsPluginConfig = ThreadsPluginConfig(),
        documentOfficePlugin: DocumentOfficePluginConfig = DocumentOfficePluginConfig(),
        guestAccess: GuestAccessConfig = GuestAccessConfig(),
        security: CoreSecurityConfig = CoreSecurityConfig(),
        proactiveCompanion: ProactiveCompanionConfig = ProactiveCompanionConfig(),
        dailyAnalysis: DailyAnalysisConfig = DailyAnalysisConfig(),
        mediaExchange: MediaExchangeConfig = MediaExchangeConfig(),
        directChatDisplay: DirectChatDisplaySettings = DirectChatDisplaySettings()
    ) {
        self.schemaVersion = schemaVersion
        self.ai = ai
        self.decisionModel = decisionModel
        self.realtimeVoice = realtimeVoice
        self.secondaryTelegram = secondaryTelegram
        self.primaryTelegramPlugin = primaryTelegramPlugin
        self.memoryVaultPlugin = memoryVaultPlugin
        self.agentVMPlugin = agentVMPlugin
        self.localVoiceSTTPlugin = localVoiceSTTPlugin
        self.skillsPlugin = skillsPlugin
        self.personalConnectorsPlugin = personalConnectorsPlugin
        self.youtubePlugin = youtubePlugin
        self.tiktokPlugin = tiktokPlugin
        self.instagramPlugin = instagramPlugin
        self.twitterPlugin = twitterPlugin
        self.threadsPlugin = threadsPlugin
        self.documentOfficePlugin = documentOfficePlugin
        self.guestAccess = guestAccess
        self.security = security
        self.proactiveCompanion = proactiveCompanion
        self.dailyAnalysis = dailyAnalysis
        self.mediaExchange = mediaExchange
        self.directChatDisplay = directChatDisplay
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        self.ai = try container.decodeIfPresent(AIRoutingConfig.self, forKey: .ai) ?? AIRoutingConfig()
        self.decisionModel = try container.decodeIfPresent(DecisionModelConfig.self, forKey: .decisionModel) ?? DecisionModelConfig()
        self.realtimeVoice = try container.decodeIfPresent(RealtimeVoiceConfig.self, forKey: .realtimeVoice) ?? RealtimeVoiceConfig()
        self.secondaryTelegram = try container.decodeIfPresent(SecondaryTelegramConfig.self, forKey: .secondaryTelegram) ?? SecondaryTelegramConfig()
        self.primaryTelegramPlugin = try container.decodeIfPresent(PrimaryTelegramPluginConfig.self, forKey: .primaryTelegramPlugin) ?? PrimaryTelegramPluginConfig()
        self.memoryVaultPlugin = try container.decodeIfPresent(MemoryVaultPluginConfig.self, forKey: .memoryVaultPlugin) ?? MemoryVaultPluginConfig()
        self.agentVMPlugin = try container.decodeIfPresent(AgentVMPluginConfig.self, forKey: .agentVMPlugin) ?? AgentVMPluginConfig()
        self.localVoiceSTTPlugin = try container.decodeIfPresent(LocalVoiceSTTPluginConfig.self, forKey: .localVoiceSTTPlugin) ?? LocalVoiceSTTPluginConfig()
        self.skillsPlugin = try container.decodeIfPresent(SkillsPluginConfig.self, forKey: .skillsPlugin) ?? SkillsPluginConfig()
        self.personalConnectorsPlugin = try container.decodeIfPresent(PersonalConnectorsPluginConfig.self, forKey: .personalConnectorsPlugin) ?? PersonalConnectorsPluginConfig()
        self.youtubePlugin = try container.decodeIfPresent(YouTubePluginConfig.self, forKey: .youtubePlugin) ?? YouTubePluginConfig()
        self.tiktokPlugin = try container.decodeIfPresent(TikTokPluginConfig.self, forKey: .tiktokPlugin) ?? TikTokPluginConfig()
        self.instagramPlugin = try container.decodeIfPresent(InstagramPluginConfig.self, forKey: .instagramPlugin) ?? InstagramPluginConfig()
        self.twitterPlugin = try container.decodeIfPresent(TwitterPluginConfig.self, forKey: .twitterPlugin) ?? TwitterPluginConfig()
        self.threadsPlugin = try container.decodeIfPresent(ThreadsPluginConfig.self, forKey: .threadsPlugin) ?? ThreadsPluginConfig()
        self.documentOfficePlugin = try container.decodeIfPresent(DocumentOfficePluginConfig.self, forKey: .documentOfficePlugin) ?? DocumentOfficePluginConfig()
        self.guestAccess = try container.decodeIfPresent(GuestAccessConfig.self, forKey: .guestAccess) ?? GuestAccessConfig()
        self.security = try container.decodeIfPresent(CoreSecurityConfig.self, forKey: .security) ?? CoreSecurityConfig()
        self.proactiveCompanion = try container.decodeIfPresent(ProactiveCompanionConfig.self, forKey: .proactiveCompanion) ?? ProactiveCompanionConfig()
        self.dailyAnalysis = try container.decodeIfPresent(DailyAnalysisConfig.self, forKey: .dailyAnalysis) ?? DailyAnalysisConfig()
        self.mediaExchange = try container.decodeIfPresent(MediaExchangeConfig.self, forKey: .mediaExchange) ?? MediaExchangeConfig()
        self.directChatDisplay = try container.decodeIfPresent(DirectChatDisplaySettings.self, forKey: .directChatDisplay) ?? DirectChatDisplaySettings()
    }
}
