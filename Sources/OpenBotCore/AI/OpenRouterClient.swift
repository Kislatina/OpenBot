import Foundation

public struct OpenRouterModelInfo: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let contextLength: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case displayName = "display_name"
        case contextLength = "context_length"
    }

    public init(id: String, name: String, contextLength: Int? = nil) {
        self.id = id
        self.name = name
        self.contextLength = contextLength
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.id = id
        // OpenAI / Ollama do not always return `name`, while Anthropic returns `display_name`
        let decodedName = try container.decodeIfPresent(String.self, forKey: .name)
            ?? container.decodeIfPresent(String.self, forKey: .displayName)
        self.name = (decodedName?.isEmpty == false) ? decodedName! : id
        self.contextLength = try container.decodeIfPresent(Int.self, forKey: .contextLength)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(contextLength, forKey: .contextLength)
    }
}

/// Inline visual attachment (resized JPEG/PNG/WebP/GIF image) sent to multimodal LLM providers.
public struct ChatMediaAttachment: Codable, Equatable, Sendable {
    public let mimeType: String
    public let base64Data: String
    public let label: String?

    public init(mimeType: String = "image/jpeg", base64Data: String, label: String? = nil) {
        self.mimeType = mimeType
        self.base64Data = base64Data
        self.label = label
    }

    public var dataURI: String {
        "data:\(mimeType);base64,\(base64Data)"
    }
}

public struct ChatMessage: Codable, Equatable, Sendable {
    public let role: String
    public let content: String
    public let toolCalls: [NativeToolCall]?
    public let toolCallID: String?
    public let toolName: String?
    public let attachments: [ChatMediaAttachment]?

    public init(
        role: String,
        content: String,
        toolCalls: [NativeToolCall]? = nil,
        toolCallID: String? = nil,
        toolName: String? = nil,
        attachments: [ChatMediaAttachment]? = nil
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.attachments = attachments
    }

    public static func toolResult(callID: String, name: String, content: String) -> ChatMessage {
        ChatMessage(role: "tool", content: content, toolCalls: nil, toolCallID: callID, toolName: name)
    }

    /// Returns a copy without heavy base64 image attachments (safe for long-term history/SQLite storage).
    public func strippingAttachments() -> ChatMessage {
        guard attachments != nil else { return self }
        return ChatMessage(
            role: role,
            content: content,
            toolCalls: toolCalls,
            toolCallID: toolCallID,
            toolName: toolName,
            attachments: nil
        )
    }
}

public struct TokenUsage: Codable, Equatable, Sendable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let costUSD: Double
    public let isEstimated: Bool
    public let cachedPromptTokens: Int
    public let cacheCreationTokens: Int

    public init(
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int? = nil,
        costUSD: Double,
        isEstimated: Bool = false,
        cachedPromptTokens: Int = 0,
        cacheCreationTokens: Int = 0
    ) {
        self.promptTokens = max(0, promptTokens)
        self.completionTokens = max(0, completionTokens)
        self.totalTokens = totalTokens ?? (max(0, promptTokens) + max(0, completionTokens))
        self.costUSD = max(0.0, costUSD)
        self.isEstimated = isEstimated
        self.cachedPromptTokens = max(0, cachedPromptTokens)
        self.cacheCreationTokens = max(0, cacheCreationTokens)
    }

    /// Estimates USD cost from token counts using conservative per-million-token pricing.
    public static func estimateCostUSD(
        model: String,
        provider: AIProviderKind,
        promptTokens: Int,
        completionTokens: Int
    ) -> Double {
        if provider == .ollama {
            return 0.0
        }
        let m = model.lowercased()
        let (inputPerM, outputPerM): (Double, Double)
        if m.contains("flash-lite") || m.contains("nano") {
            (inputPerM, outputPerM) = (0.10, 0.40)
        } else if m.contains("flash") || m.contains("mini") || m.contains("haiku") {
            (inputPerM, outputPerM) = (0.30, 1.50)
        } else if m.contains("sonnet") || m.contains("gpt-4o") || m.contains("pro") {
            (inputPerM, outputPerM) = (3.00, 15.00)
        } else if m.contains("opus") {
            (inputPerM, outputPerM) = (15.00, 75.00)
        } else {
            // Conservative fallback so quotas can never be under-counted
            (inputPerM, outputPerM) = (3.00, 15.00)
        }
        return (Double(max(0, promptTokens)) / 1_000_000.0) * inputPerM
            + (Double(max(0, completionTokens)) / 1_000_000.0) * outputPerM
    }

    /// Fallback estimation when an API provider omits `usage` in its JSON response.
    public static func fallbackEstimate(
        messages: [ChatMessage],
        outputText: String,
        model: String,
        provider: AIProviderKind
    ) -> TokenUsage {
        let inputChars = messages.reduce(0) { $0 + $1.content.count + 12 }
        let promptTokens = max(1, inputChars / 4)
        let completionTokens = max(1, outputText.count / 4)
        let cost = estimateCostUSD(
            model: model,
            provider: provider,
            promptTokens: promptTokens,
            completionTokens: completionTokens
        )
        return TokenUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            costUSD: cost,
            isEstimated: true
        )
    }
}

public struct ChatCompletionResult: Equatable, Sendable {
    public let text: String
    public let usage: TokenUsage
    public let toolCalls: [NativeToolCall]
    public let reasoning: String?
    /// The actual model ID that served the response (may differ from primary if fallback triggered).
    public let usedModel: String?
    /// True when the primary model failed and OpenBot seamlessly failed over to `fallbackModel`.
    public let didUseFallbackModel: Bool
    /// Concrete reasoning effort applied to this request, if any.
    public let appliedReasoningEffort: ResolvedReasoningEffort?

    public init(
        text: String,
        usage: TokenUsage,
        toolCalls: [NativeToolCall] = [],
        reasoning: String? = nil,
        usedModel: String? = nil,
        didUseFallbackModel: Bool = false,
        appliedReasoningEffort: ResolvedReasoningEffort? = nil
    ) {
        self.text = text
        self.usage = usage
        self.toolCalls = toolCalls
        let trimmedReasoning = reasoning?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reasoning = (trimmedReasoning?.isEmpty == false) ? trimmedReasoning : nil
        self.usedModel = usedModel
        self.didUseFallbackModel = didUseFallbackModel
        self.appliedReasoningEffort = appliedReasoningEffort
    }
}

public struct OpenRouterHealthCheck: Equatable, Sendable {
    public let isConnected: Bool
    public let message: String
    public let availableModelsCount: Int?

    public init(isConnected: Bool, message: String, availableModelsCount: Int? = nil) {
        self.isConnected = isConnected
        self.message = message
        self.availableModelsCount = availableModelsCount
    }
}

public enum OpenRouterError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case missingAPIKey
    case httpError(statusCode: Int, body: String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid endpoint URL: \(url)"
        case .missingAPIKey:
            return "API key is not set. Add it in AI settings (it will be stored in macOS Keychain)."
        case .httpError(let statusCode, let body):
            let shortBody = body.prefix(240)
            return "API error (HTTP \(statusCode)): \(shortBody)"
        case .decodingError(let details):
            return "Failed to parse API response: \(details)"
        }
    }
}

public struct OpenRouterProviderPayload: Codable, Equatable, Sendable {
    public let sort: String?
    public let order: [String]?
    public let only: [String]?
    public let ignore: [String]?
    public let allow_fallbacks: Bool?
    public let data_collection: String?

    public init(
        sort: String? = nil,
        order: [String]? = nil,
        only: [String]? = nil,
        ignore: [String]? = nil,
        allow_fallbacks: Bool? = nil,
        data_collection: String? = nil
    ) {
        self.sort = sort
        self.order = order
        self.only = only
        self.ignore = ignore
        self.allow_fallbacks = allow_fallbacks
        self.data_collection = data_collection
    }
}

/// OpenRouter unified reasoning parameter (`reasoning: { effort: ... }`).
public struct OpenRouterReasoningPayload: Codable, Equatable, Sendable {
    public let effort: String?
    public let enabled: Bool?

    public init(effort: String? = nil, enabled: Bool? = nil) {
        self.effort = effort
        self.enabled = enabled
    }
}

/// Anthropic Messages API extended-thinking payload (`thinking: { type: "enabled", budget_tokens: ... }`).
public struct AnthropicThinkingPayload: Codable, Equatable, Sendable {
    public let type: String
    public let budget_tokens: Int?

    public init(type: String, budget_tokens: Int? = nil) {
        self.type = type
        self.budget_tokens = budget_tokens
    }
}

public final class OpenRouterClient: Sendable {
    private let session: URLSession
    private static let anthropicAPIVersion = "2023-06-01"

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Returns a JSONEncoder configured with `.sortedKeys` so dictionary-backed tool schemas
    /// and JSON payloads serialize byte-identically across calls (preventing prompt cache busts).
    public static func deterministicJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// Returns true if an OpenRouter model supports explicit `cache_control: { type: "ephemeral" }` breakpoints.
    public static func supportsOpenRouterExplicitCacheControl(model: String) -> Bool {
        let lower = model.lowercased()
        return lower.contains("anthropic/")
            || lower.contains("claude")
            || lower.contains("google/gemini")
            || lower.contains("gemini-")
    }

    /// Finds the index of the last stable non-system message eligible for a rolling conversation-history
    /// cache breakpoint (skipping trailing volatile `[LIVE_TURN_CONTEXT]` messages and empty content messages).
    public static func lastStableHistoryBreakpointIndex(in messages: [ChatMessage]) -> Int? {
        for idx in messages.indices.reversed() {
            let msg = messages[idx]
            if msg.role == "system" { continue }
            if PromptCacheController.isVolatileDynamicContextMessage(msg) { continue }
            let hasText = !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasAttachments = (msg.attachments?.isEmpty == false)
            if hasText || hasAttachments {
                return idx
            }
        }
        return nil
    }

    /// Resolves the outgoing model identifier, applying OpenRouter `:nitro` or `:floor` shortcuts
    /// when configured and when the model ID does not already specify a `:variant` suffix.
    public static func resolvedModelID(_ model: String, config: AIRoutingConfig) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard config.provider == .openRouter, !trimmed.isEmpty, !trimmed.contains(":") else {
            return trimmed
        }
        switch config.openRouterRouting.routingMode {
        case .nitro:
            return "\(trimmed):nitro"
        case .floor:
            return "\(trimmed):floor"
        case .balanced, .fastestThroughput, .lowestLatency, .cheapestPrice:
            return trimmed
        }
    }

    /// Builds the OpenRouter `provider` routing payload from `AIRoutingConfig`, returning `nil`
    /// when using non-OpenRouter providers or when all routing settings are at their defaults.
    public static func buildProviderRoutingPayload(
        for model: String,
        config: AIRoutingConfig
    ) -> OpenRouterProviderPayload? {
        guard config.provider == .openRouter else { return nil }
        let prefs = config.openRouterRouting
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasVariantSuffix = trimmedModel.contains(":")

        let sort: String?
        switch prefs.routingMode {
        case .balanced:
            sort = nil
        case .fastestThroughput:
            sort = "throughput"
        case .lowestLatency:
            sort = "latency"
        case .cheapestPrice:
            sort = "price"
        case .nitro:
            // `:nitro` already sorts by throughput + admits priority tier; if model already has a `:variant` suffix,
            // fall back to `sort: "throughput"` instead of appending a second suffix.
            sort = hasVariantSuffix ? "throughput" : nil
        case .floor:
            // `:floor` already sorts by price + admits flex tier; fall back to `sort: "price"` if already suffixed.
            sort = hasVariantSuffix ? "price" : nil
        }

        let order = OpenRouterProviderPreferences.normalizeProviderList(prefs.preferredProviders)
        let only = OpenRouterProviderPreferences.normalizeProviderList(prefs.onlyProviders)
        let ignore = OpenRouterProviderPreferences.normalizeProviderList(prefs.ignoredProviders)
        let allowFallbacks: Bool? = prefs.allowFallbacks ? nil : false
        let dataCollection: String? = prefs.denyDataCollection ? "deny" : nil

        if sort == nil
            && order.isEmpty
            && only.isEmpty
            && ignore.isEmpty
            && allowFallbacks == nil
            && dataCollection == nil
        {
            return nil
        }

        return OpenRouterProviderPayload(
            sort: sort,
            order: order.isEmpty ? nil : order,
            only: only.isEmpty ? nil : only,
            ignore: ignore.isEmpty ? nil : ignore,
            allow_fallbacks: allowFallbacks,
            data_collection: dataCollection
        )
    }

    /// Builds OpenRouter's unified `reasoning` object for `model`, clamping to what the model supports.
    public static func buildOpenRouterReasoningPayload(
        for model: String,
        effort: ResolvedReasoningEffort?
    ) -> (payload: OpenRouterReasoningPayload?, appliedEffort: ResolvedReasoningEffort?) {
        guard let effort else { return (nil, nil) }
        let capability = ModelReasoningCapability.detect(model: model, provider: .openRouter)
        let (clamped, _) = capability.clamp(effort, allowNoReasoning: true)
        guard let clamped else { return (nil, nil) }
        return (OpenRouterReasoningPayload(effort: clamped.openRouterEffortValue), clamped)
    }

    /// Builds OpenAI / Ollama `reasoning_effort` string for `model`, omitting it for non-reasoning models.
    public static func buildOpenAIReasoningEffort(
        for model: String,
        effort: ResolvedReasoningEffort?,
        provider: AIProviderKind
    ) -> (value: String?, appliedEffort: ResolvedReasoningEffort?) {
        guard let effort else { return (nil, nil) }
        let capability = ModelReasoningCapability.detect(model: model, provider: provider)
        let (clamped, _) = capability.clamp(effort, allowNoReasoning: true)
        guard let clamped else { return (nil, nil) }

        switch provider {
        case .openAI:
            // Avoid sending `"none"` to unrecognized OpenAI models that might reject it.
            if clamped == .none && capability == .unknown {
                return (nil, nil)
            }
            return (clamped.openAIEffortValue, clamped)
        case .ollama:
            // Only forward `reasoning_effort` to known reasoning-capable local models (e.g. qwen3, deepseek-r1, gpt-oss).
            guard capability == .hybrid || capability == .alwaysOn else {
                return (nil, nil)
            }
            return (clamped.ollamaEffortValue, clamped)
        case .openRouter, .anthropic:
            return (nil, nil)
        }
    }

    /// Builds Anthropic's `thinking` payload (`{ type: "enabled", budget_tokens: ... }`).
    /// Returns `nil` when reasoning is disabled (`.none`) or unsupported, cleanly disabling extended thinking.
    public static func buildAnthropicThinkingPayload(
        for model: String,
        effort: ResolvedReasoningEffort?
    ) -> (payload: AnthropicThinkingPayload?, appliedEffort: ResolvedReasoningEffort?) {
        guard let effort else { return (nil, nil) }
        let capability = ModelReasoningCapability.detect(model: model, provider: .anthropic)
        let (clamped, _) = capability.clamp(effort, allowNoReasoning: true)
        guard let clamped else { return (nil, nil) }
        guard let budget = clamped.anthropicBudgetTokens else {
            // `.none` -> omit `thinking` block to keep extended thinking off cleanly across all Claude models.
            return (nil, ResolvedReasoningEffort.none)
        }
        return (AnthropicThinkingPayload(type: "enabled", budget_tokens: budget), clamped)
    }

    /// Guarantees that `tool_calls[].function.arguments` is always valid JSON so strict upstream
    /// providers (e.g. Meta, OpenAI) never reject a follow-up turn with `arguments must be valid JSON`.
    public static func sanitizeToolArgumentsJSON(_ raw: String?) -> String {
        guard let raw else { return "{}" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "{}" }
        if let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return trimmed
        }
        if let encoded = try? JSONSerialization.data(withJSONObject: ["_raw": trimmed]),
           let str = String(data: encoded, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    /// Returns `true` when an error from the primary model should automatically fail over to `fallbackModel`.
    public static func shouldTriggerModelFallback(for error: Error) -> Bool {
        if error is CancellationError { return false }
        if let urlError = error as? URLError {
            return urlError.code != .cancelled
        }
        guard let clientError = error as? OpenRouterError else {
            return false
        }
        switch clientError {
        case .missingAPIKey, .invalidURL:
            return false
        case .decodingError:
            return true
        case .httpError(let statusCode, _):
            if statusCode == 401 || statusCode == 403 {
                return false
            }
            // Retry on upstream/provider/model errors: 400 (provider returned error, unsupported param/tool/context),
            // 404 (model unavailable), 408 (timeout), 422 (unprocessable), 429 (rate-limit), and 5xx (outage/overloaded).
            if statusCode == 400 || statusCode == 404 || statusCode == 408 || statusCode == 422 || statusCode == 429 || (500...599).contains(statusCode) {
                return true
            }
            return false
        }
    }

    /// Checks connectivity and fetches the list of available models according to provider specifics.
    public func fetchModels(
        baseURL: String,
        apiKey: String?,
        provider: AIProviderKind = .openRouter
    ) async throws -> [OpenRouterModelInfo] {
        let normalizedBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/models") else {
            throw OpenRouterError.invalidURL(baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        applyAuthHeaders(to: &request, provider: provider, apiKey: apiKey, siteName: "OpenBot")

        let (data, response) = try await session.data(for: request, delegate: RejectAIRedirect())
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Expected an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OpenRouterError.httpError(statusCode: http.statusCode, body: body)
        }

        struct ModelsEnvelope: Decodable {
            let data: [OpenRouterModelInfo]
        }

        do {
            let decoded = try JSONDecoder().decode(ModelsEnvelope.self, from: data)
            return decoded.data.sorted { $0.id < $1.id }
        } catch {
            throw OpenRouterError.decodingError(error.localizedDescription)
        }
    }

    /// Verifies key validity and provider availability (OpenRouter `/auth/key`, Anthropic `x-api-key`, OpenAI, Ollama).
    public func verifyConnection(config: AIRoutingConfig, apiKey: String?) async -> OpenRouterHealthCheck {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.provider != .ollama {
            guard let trimmedKey, !trimmedKey.isEmpty else {
                return OpenRouterHealthCheck(isConnected: false, message: OpenRouterError.missingAPIKey.localizedDescription)
            }
        }

        do {
            if config.provider == .openRouter, let trimmedKey {
                let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                if let keyURL = URL(string: "\(normalizedBase)/auth/key") {
                    var req = URLRequest(url: keyURL)
                    req.httpMethod = "GET"
                    req.timeoutInterval = 12
                    req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
                    let (data, response) = try await session.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        let body = String(data: data, encoding: .utf8) ?? ""
                        return OpenRouterHealthCheck(
                            isConnected: false,
                            message: "OpenRouter key rejected (HTTP \(http.statusCode)): \(body.prefix(160))"
                        )
                    }
                }
            }

            let models = try await fetchModels(baseURL: config.baseURL, apiKey: trimmedKey, provider: config.provider)
            return OpenRouterHealthCheck(
                isConnected: true,
                message: "Connected to \(config.provider.displayName). Available models: \(models.count).",
                availableModelsCount: models.count
            )
        } catch {
            return OpenRouterHealthCheck(
                isConnected: false,
                message: error.localizedDescription
            )
        }
    }

    /// Computes the effective `max_tokens` for OpenAI/OpenRouter requests so reasoning models
    /// do not exhaust the entire output budget on thinking tokens and return empty `content`.
    public static func effectiveMaxTokens(
        requested: Int?,
        reasoningEffort: ResolvedReasoningEffort?
    ) -> Int? {
        guard let requested else { return nil }
        guard let effort = reasoningEffort, effort != .none else {
            return requested
        }
        let minBudget: Int
        switch effort {
        case .none:
            return requested
        case .minimal, .low:
            minBudget = 4096
        case .medium:
            minBudget = 8192
        case .high, .max:
            minBudget = 16384
        }
        return max(requested, minBudget)
    }

    /// Sends a chat completion request to the selected model (OpenAI-compatible `/chat/completions` or native Anthropic `/messages`).
    public func completeChat(
        config: AIRoutingConfig,
        apiKey: String?,
        model: String? = nil,
        messages: [ChatMessage],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        enablePromptCache: Bool = false,
        promptCacheKey: String? = nil,
        reasoningEffort: ResolvedReasoningEffort? = nil,
        allowFallback: Bool = true
    ) async throws -> String {
        let result = try await completeChatWithUsage(
            config: config,
            apiKey: apiKey,
            model: model,
            messages: messages,
            temperature: temperature,
            maxTokens: maxTokens,
            enablePromptCache: enablePromptCache,
            promptCacheKey: promptCacheKey,
            reasoningEffort: reasoningEffort,
            allowFallback: allowFallback
        )
        return result.text
    }

    /// Sends a chat completion request and returns reply text, native tool calls, and exact/estimated token & USD usage.
    /// Automatically fails over to `config.fallbackModel` when configured and the primary model returns a retryable error.
    public func completeChatWithUsage(
        config: AIRoutingConfig,
        apiKey: String?,
        model: String? = nil,
        messages: [ChatMessage],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        enablePromptCache: Bool = false,
        tools: [NativeToolDefinition]? = nil,
        promptCacheKey: String? = nil,
        reasoningEffort: ResolvedReasoningEffort? = nil,
        allowFallback: Bool = true,
        responseFormat: ChatResponseFormat? = nil
    ) async throws -> ChatCompletionResult {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.provider != .ollama {
            guard let trimmedKey, !trimmedKey.isEmpty else {
                throw OpenRouterError.missingAPIKey
            }
        }

        let primaryBaseModel = model ?? config.primaryModel
        do {
            return try await performSingleModelCompletion(
                config: config,
                trimmedKey: trimmedKey,
                baseModel: primaryBaseModel,
                messages: messages,
                temperature: temperature,
                maxTokens: maxTokens,
                enablePromptCache: enablePromptCache,
                tools: tools,
                promptCacheKey: promptCacheKey,
                reasoningEffort: reasoningEffort,
                didUseFallbackModel: false,
                responseFormat: responseFormat
            )
        } catch {
            guard allowFallback,
                  let fallbackModel = config.effectiveFallbackModel(for: primaryBaseModel),
                  Self.shouldTriggerModelFallback(for: error)
            else {
                throw error
            }
            return try await performSingleModelCompletion(
                config: config,
                trimmedKey: trimmedKey,
                baseModel: fallbackModel,
                messages: messages,
                temperature: temperature,
                maxTokens: maxTokens,
                enablePromptCache: enablePromptCache,
                tools: tools,
                promptCacheKey: promptCacheKey,
                reasoningEffort: reasoningEffort,
                didUseFallbackModel: true,
                responseFormat: responseFormat
            )
        }
    }

    private func performSingleModelCompletion(
        config: AIRoutingConfig,
        trimmedKey: String?,
        baseModel: String,
        messages: [ChatMessage],
        temperature: Double?,
        maxTokens: Int?,
        enablePromptCache: Bool,
        tools: [NativeToolDefinition]?,
        promptCacheKey: String?,
        reasoningEffort: ResolvedReasoningEffort?,
        didUseFallbackModel: Bool,
        responseFormat: ChatResponseFormat? = nil
    ) async throws -> ChatCompletionResult {
        let resolvedModel = Self.resolvedModelID(baseModel, config: config)
        let providerRouting = Self.buildProviderRoutingPayload(for: baseModel, config: config)
        if config.provider == .anthropic {
            return try await completeAnthropicMessages(
                config: config,
                apiKey: trimmedKey,
                model: baseModel,
                messages: messages,
                temperature: temperature ?? config.temperature,
                maxTokens: maxTokens ?? 16384,
                enablePromptCache: enablePromptCache,
                tools: tools,
                reasoningEffort: reasoningEffort,
                didUseFallbackModel: didUseFallbackModel
            )
        }

        let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/chat/completions") else {
            throw OpenRouterError.invalidURL(config.baseURL)
        }

        struct UsageOption: Encodable {
            let include: Bool
        }

        struct CacheControl: Encodable {
            let type: String
        }

        struct ImageURLPayload: Encodable {
            let url: String
            let detail: String?
        }

        struct ContentPart: Encodable {
            let type: String
            let text: String?
            let image_url: ImageURLPayload?
            let cache_control: CacheControl?

            init(type: String, text: String? = nil, image_url: ImageURLPayload? = nil, cache_control: CacheControl? = nil) {
                self.type = type
                self.text = text
                self.image_url = image_url
                self.cache_control = cache_control
            }
        }

        enum OutgoingContent: Encodable {
            case text(String)
            case parts([ContentPart])
            case null

            func encode(to encoder: Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .text(let str):
                    try container.encode(str)
                case .parts(let parts):
                    try container.encode(parts)
                case .null:
                    try container.encodeNil()
                }
            }
        }

        struct OutgoingFunctionCall: Encodable {
            let name: String
            let arguments: String
        }

        struct OutgoingToolCall: Encodable {
            let id: String
            let type: String
            let function: OutgoingFunctionCall
        }

        struct OutgoingMessage: Encodable {
            let role: String
            let content: OutgoingContent?
            let tool_calls: [OutgoingToolCall]?
            let tool_call_id: String?
            let name: String?
        }

        struct OpenAIToolFunction: Encodable {
            let name: String
            let description: String
            let parameters: JSONSchemaValue
        }

        struct OpenAIToolSpec: Encodable {
            let type: String
            let function: OpenAIToolFunction
        }

        struct ResponseFormatJSONSchema: Encodable {
            let name: String
            let strict: Bool
            let schema: JSONSchemaValue
        }

        struct ResponseFormatPayload: Encodable {
            let type: String
            let json_schema: ResponseFormatJSONSchema?
        }

        struct ChatRequest: Encodable {
            let model: String
            let messages: [OutgoingMessage]
            let temperature: Double
            let max_tokens: Int?
            let usage: UsageOption?
            let tools: [OpenAIToolSpec]?
            let parallel_tool_calls: Bool?
            let provider: OpenRouterProviderPayload?
            let prompt_cache_key: String?
            let reasoning: OpenRouterReasoningPayload?
            let reasoning_effort: String?
            let response_format: ResponseFormatPayload?
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct ToolCallItem: Decodable {
                    struct FunctionPayload: Decodable {
                        let name: String?
                        let arguments: String?
                    }
                    let id: String?
                    let type: String?
                    let function: FunctionPayload?
                }
                struct Message: Decodable {
                    let content: String?
                    let reasoning: String?
                    let reasoning_content: String?
                    let tool_calls: [ToolCallItem]?
                }
                let message: Message
            }
            struct PromptTokensDetails: Decodable {
                let cached_tokens: Int?
            }
            struct ResponseUsage: Decodable {
                let prompt_tokens: Int?
                let completion_tokens: Int?
                let total_tokens: Int?
                let cost: Double?
                let prompt_tokens_details: PromptTokensDetails?
                let cache_read_input_tokens: Int?
                let cache_creation_input_tokens: Int?
            }
            let choices: [Choice]
            let usage: ResponseUsage?
        }

        let hasVisionAttachments = messages.contains { ($0.attachments?.isEmpty == false) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = hasVisionAttachments ? 90 : 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, provider: config.provider, apiKey: trimmedKey, siteName: config.siteName)

        let attachOpenRouterCacheControl = enablePromptCache
            && config.provider == .openRouter
            && Self.supportsOpenRouterExplicitCacheControl(model: resolvedModel)
        let historyBreakpointIndex = attachOpenRouterCacheControl
            ? Self.lastStableHistoryBreakpointIndex(in: messages)
            : nil

        var cachedFirstSystem = false
        let outgoingMessages: [OutgoingMessage] = messages.enumerated().map { idx, msg in
            let isHistoryBreakpoint = (historyBreakpointIndex == idx)
            if msg.role == "tool" {
                let toolContent: OutgoingContent = isHistoryBreakpoint
                    ? .parts([
                        ContentPart(
                            type: "text",
                            text: msg.content,
                            cache_control: CacheControl(type: "ephemeral")
                        )
                    ])
                    : .text(msg.content)
                return OutgoingMessage(
                    role: "tool",
                    content: toolContent,
                    tool_calls: nil,
                    tool_call_id: msg.toolCallID ?? "call_unknown",
                    name: msg.toolName
                )
            }
            if let tcs = msg.toolCalls, !tcs.isEmpty {
                let mapped = tcs.map { tc in
                    OutgoingToolCall(
                        id: tc.id,
                        type: "function",
                        function: OutgoingFunctionCall(
                            name: tc.name,
                            arguments: Self.sanitizeToolArgumentsJSON(tc.argumentsJSON)
                        )
                    )
                }
                let assistantContent: OutgoingContent
                if msg.content.isEmpty {
                    assistantContent = .null
                } else if isHistoryBreakpoint {
                    assistantContent = .parts([
                        ContentPart(
                            type: "text",
                            text: msg.content,
                            cache_control: CacheControl(type: "ephemeral")
                        )
                    ])
                } else {
                    assistantContent = .text(msg.content)
                }
                return OutgoingMessage(
                    role: msg.role,
                    content: assistantContent,
                    tool_calls: mapped,
                    tool_call_id: nil,
                    name: nil
                )
            }
            if attachOpenRouterCacheControl && !cachedFirstSystem && msg.role == "system" {
                cachedFirstSystem = true
                return OutgoingMessage(
                    role: msg.role,
                    content: .parts([
                        ContentPart(
                            type: "text",
                            text: msg.content,
                            cache_control: CacheControl(type: "ephemeral")
                        )
                    ]),
                    tool_calls: nil,
                    tool_call_id: nil,
                    name: nil
                )
            }
            if let attachments = msg.attachments, !attachments.isEmpty {
                var parts: [ContentPart] = []
                if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parts.append(ContentPart(type: "text", text: msg.content))
                }
                for att in attachments {
                    if let label = att.label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        parts.append(ContentPart(type: "text", text: label))
                    }
                    parts.append(ContentPart(
                        type: "image_url",
                        image_url: ImageURLPayload(url: att.dataURI, detail: "auto")
                    ))
                }
                // Only attach OpenRouter cache_control to text parts — never to image_url parts
                // (some OpenRouter providers reject cache_control on image_url payloads).
                if isHistoryBreakpoint,
                   let lastTextIdx = parts.lastIndex(where: { $0.type == "text" }) {
                    let part = parts[lastTextIdx]
                    parts[lastTextIdx] = ContentPart(
                        type: part.type,
                        text: part.text,
                        image_url: part.image_url,
                        cache_control: CacheControl(type: "ephemeral")
                    )
                }
                return OutgoingMessage(
                    role: msg.role,
                    content: .parts(parts),
                    tool_calls: nil,
                    tool_call_id: nil,
                    name: nil
                )
            }
            if isHistoryBreakpoint {
                return OutgoingMessage(
                    role: msg.role,
                    content: .parts([
                        ContentPart(
                            type: "text",
                            text: msg.content,
                            cache_control: CacheControl(type: "ephemeral")
                        )
                    ]),
                    tool_calls: nil,
                    tool_call_id: nil,
                    name: nil
                )
            }
            return OutgoingMessage(
                role: msg.role,
                content: .text(msg.content),
                tool_calls: nil,
                tool_call_id: nil,
                name: nil
            )
        }

        let outgoingTools: [OpenAIToolSpec]? = (tools?.isEmpty == false)
            ? tools!.map { t in
                OpenAIToolSpec(
                    type: "function",
                    function: OpenAIToolFunction(
                        name: t.name,
                        description: t.description,
                        parameters: t.parameters
                    )
                )
            }
            : nil

        let normalizedCacheKey = promptCacheKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let openAICacheKey: String? = (enablePromptCache
            && config.provider == .openAI
            && normalizedCacheKey?.isEmpty == false)
            ? normalizedCacheKey
            : nil

        let openRouterReasoning: OpenRouterReasoningPayload?
        let openAIReasoningEffort: String?
        let appliedReasoningEffort: ResolvedReasoningEffort?
        if config.provider == .openRouter {
            let built = Self.buildOpenRouterReasoningPayload(for: baseModel, effort: reasoningEffort)
            openRouterReasoning = built.payload
            openAIReasoningEffort = nil
            appliedReasoningEffort = built.appliedEffort
        } else {
            let built = Self.buildOpenAIReasoningEffort(for: baseModel, effort: reasoningEffort, provider: config.provider)
            openRouterReasoning = nil
            openAIReasoningEffort = built.value
            appliedReasoningEffort = built.appliedEffort
        }

        let resolvedMaxTokens = Self.effectiveMaxTokens(
            requested: maxTokens,
            reasoningEffort: appliedReasoningEffort
        )

        let outgoingResponseFormat: ResponseFormatPayload? = {
            guard let responseFormat else { return nil }
            switch responseFormat {
            case .jsonObject:
                return ResponseFormatPayload(type: "json_object", json_schema: nil)
            case .jsonSchema(let name, let schema, let strict):
                if config.provider == .ollama {
                    return ResponseFormatPayload(type: "json_object", json_schema: nil)
                }
                return ResponseFormatPayload(
                    type: "json_schema",
                    json_schema: ResponseFormatJSONSchema(name: name, strict: strict, schema: schema)
                )
            }
        }()

        let payload = ChatRequest(
            model: resolvedModel,
            messages: outgoingMessages,
            temperature: temperature ?? config.temperature,
            max_tokens: resolvedMaxTokens,
            usage: config.provider == .openRouter ? UsageOption(include: true) : nil,
            tools: outgoingTools,
            parallel_tool_calls: (outgoingTools != nil && config.provider != .ollama) ? true : nil,
            provider: providerRouting,
            prompt_cache_key: openAICacheKey,
            reasoning: openRouterReasoning,
            reasoning_effort: openAIReasoningEffort,
            response_format: outgoingResponseFormat
        )
        request.httpBody = try Self.deterministicJSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request, delegate: RejectAIRedirect())
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Expected an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OpenRouterError.httpError(statusCode: http.statusCode, body: body)
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        let firstMsg = decoded.choices.first?.message
        let rawContent = firstMsg?.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let (text, inlineReasoning) = Self.extractInlineThinking(from: rawContent)
        let providerReasoning = [firstMsg?.reasoning, firstMsg?.reasoning_content, inlineReasoning]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        let resolvedReasoning: String? = providerReasoning.isEmpty ? nil : providerReasoning
        let nativeToolCalls: [NativeToolCall] = (firstMsg?.tool_calls ?? []).compactMap { tc in
            guard let name = tc.function?.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let callID = (tc.id?.isEmpty == false) ? tc.id! : "call_\(UUID().uuidString.prefix(8))"
            let args = Self.sanitizeToolArgumentsJSON(tc.function?.arguments)
            return NativeToolCall(id: callID, name: name, argumentsJSON: args)
        }
        let usage: TokenUsage
        if let u = decoded.usage, (u.prompt_tokens != nil || u.completion_tokens != nil) {
            let pTokens = u.prompt_tokens ?? 0
            let cTokens = u.completion_tokens ?? 0
            let cachedTokens = u.prompt_tokens_details?.cached_tokens ?? u.cache_read_input_tokens ?? 0
            let cacheCreationTokens = u.cache_creation_input_tokens ?? 0
            let cost = u.cost ?? TokenUsage.estimateCostUSD(
                model: resolvedModel,
                provider: config.provider,
                promptTokens: pTokens,
                completionTokens: cTokens
            )
            usage = TokenUsage(
                promptTokens: pTokens,
                completionTokens: cTokens,
                totalTokens: u.total_tokens,
                costUSD: cost,
                isEstimated: u.cost == nil,
                cachedPromptTokens: cachedTokens,
                cacheCreationTokens: cacheCreationTokens
            )
        } else {
            usage = TokenUsage.fallbackEstimate(
                messages: messages,
                outputText: text,
                model: resolvedModel,
                provider: config.provider
            )
        }
        return ChatCompletionResult(
            text: text,
            usage: usage,
            toolCalls: nativeToolCalls,
            reasoning: resolvedReasoning,
            usedModel: baseModel,
            didUseFallbackModel: didUseFallbackModel,
            appliedReasoningEffort: appliedReasoningEffort
        )
    }

    /// Extracts `<think>...</think>` or `<thinking>...</thinking>` blocks embedded in model output.
    public static func extractInlineThinking(from raw: String) -> (cleanText: String, reasoning: String?) {
        let pattern = "(?is)<(?:think|thinking)>\\s*(.*?)\\s*</(?:think|thinking)>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return (raw, nil)
        }
        let nsRange = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        let matches = regex.matches(in: raw, range: nsRange)
        guard !matches.isEmpty else {
            return (raw, nil)
        }
        var thoughts: [String] = []
        for match in matches {
            if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: raw) {
                let snippet = raw[r].trimmingCharacters(in: .whitespacesAndNewlines)
                if !snippet.isEmpty {
                    thoughts.append(snippet)
                }
            }
        }
        let stripped = regex.stringByReplacingMatches(in: raw, range: nsRange, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (stripped, thoughts.isEmpty ? nil : thoughts.joined(separator: "\n\n"))
    }

    // MARK: - Private Provider Helpers

    private func applyAuthHeaders(
        to request: inout URLRequest,
        provider: AIProviderKind,
        apiKey: String?,
        siteName: String
    ) {
        let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch provider {
        case .anthropic:
            if !trimmed.isEmpty {
                request.setValue(trimmed, forHTTPHeaderField: "x-api-key")
            }
            request.setValue(Self.anthropicAPIVersion, forHTTPHeaderField: "anthropic-version")
        case .openRouter:
            if !trimmed.isEmpty {
                request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
            }
            request.setValue(siteName, forHTTPHeaderField: "X-Title")
        case .openAI, .ollama:
            if !trimmed.isEmpty {
                request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
            }
        }
    }

    private func completeAnthropicMessages(
        config: AIRoutingConfig,
        apiKey: String?,
        model: String,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        enablePromptCache: Bool = false,
        tools: [NativeToolDefinition]? = nil,
        reasoningEffort: ResolvedReasoningEffort? = nil,
        didUseFallbackModel: Bool = false
    ) async throws -> ChatCompletionResult {
        let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/messages") else {
            throw OpenRouterError.invalidURL(config.baseURL)
        }

        let systemMessages = messages.filter { $0.role == "system" && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let nonSystemMessages = messages.filter { $0.role != "system" }

        struct AnthropicCacheControl: Encodable {
            let type: String
        }

        struct AnthropicSystemBlock: Encodable {
            let type: String
            let text: String
            let cache_control: AnthropicCacheControl?
        }

        struct AnthropicToolSpec: Encodable {
            let name: String
            let description: String
            let input_schema: JSONSchemaValue
        }

        struct AnthropicImageSource: Encodable {
            let type: String
            let media_type: String
            let data: String
        }

        enum AnthropicOutgoingBlock: Encodable {
            case text(String, cacheControl: AnthropicCacheControl? = nil)
            case image(mediaType: String, base64Data: String, cacheControl: AnthropicCacheControl? = nil)
            case toolUse(id: String, name: String, input: JSONSchemaValue, cacheControl: AnthropicCacheControl? = nil)
            case toolResult(toolUseID: String, content: String, cacheControl: AnthropicCacheControl? = nil)

            func withCacheControl(_ control: AnthropicCacheControl) -> AnthropicOutgoingBlock {
                switch self {
                case .text(let t, _):
                    return .text(t, cacheControl: control)
                case .image(let m, let d, _):
                    return .image(mediaType: m, base64Data: d, cacheControl: control)
                case .toolUse(let id, let name, let input, _):
                    return .toolUse(id: id, name: name, input: input, cacheControl: control)
                case .toolResult(let toolUseID, let content, _):
                    return .toolResult(toolUseID: toolUseID, content: content, cacheControl: control)
                }
            }

            enum CodingKeys: String, CodingKey {
                case type, text, source, id, name, input, tool_use_id, content, cache_control
            }

            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .text(let t, let cc):
                    try c.encode("text", forKey: .type)
                    try c.encode(t, forKey: .text)
                    try c.encodeIfPresent(cc, forKey: .cache_control)
                case .image(let mediaType, let base64Data, let cc):
                    try c.encode("image", forKey: .type)
                    try c.encode(
                        AnthropicImageSource(type: "base64", media_type: mediaType, data: base64Data),
                        forKey: .source
                    )
                    try c.encodeIfPresent(cc, forKey: .cache_control)
                case .toolUse(let id, let name, let input, let cc):
                    try c.encode("tool_use", forKey: .type)
                    try c.encode(id, forKey: .id)
                    try c.encode(name, forKey: .name)
                    try c.encode(input, forKey: .input)
                    try c.encodeIfPresent(cc, forKey: .cache_control)
                case .toolResult(let toolUseID, let content, let cc):
                    try c.encode("tool_result", forKey: .type)
                    try c.encode(toolUseID, forKey: .tool_use_id)
                    try c.encode(content, forKey: .content)
                    try c.encodeIfPresent(cc, forKey: .cache_control)
                }
            }
        }

        struct AnthropicOutgoingMessage: Encodable {
            let role: String
            let content: [AnthropicOutgoingBlock]
        }

        struct AnthropicRequest: Encodable {
            let model: String
            let max_tokens: Int
            let temperature: Double
            let system: [AnthropicSystemBlock]?
            let messages: [AnthropicOutgoingMessage]
            let tools: [AnthropicToolSpec]?
            let thinking: AnthropicThinkingPayload?
        }

        struct AnthropicResponse: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
                let thinking: String?
                let id: String?
                let name: String?
                let input: JSONSchemaValue?
            }
            struct AnthropicUsage: Decodable {
                let input_tokens: Int?
                let output_tokens: Int?
                let cache_read_input_tokens: Int?
                let cache_creation_input_tokens: Int?
            }
            let content: [Block]
            let usage: AnthropicUsage?
        }

        let hasVisionAttachments = messages.contains { ($0.attachments?.isEmpty == false) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = hasVisionAttachments ? 90 : 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, provider: .anthropic, apiKey: apiKey, siteName: config.siteName)

        let systemBlocks: [AnthropicSystemBlock]? = systemMessages.isEmpty
            ? nil
            : systemMessages.enumerated().map { idx, msg in
                AnthropicSystemBlock(
                    type: "text",
                    text: msg.content,
                    cache_control: (enablePromptCache && idx == 0) ? AnthropicCacheControl(type: "ephemeral") : nil
                )
            }

        var anthropicMessages: [AnthropicOutgoingMessage] = []
        var lastStableBlockCoords: (msgIdx: Int, blockIdx: Int)? = nil

        func appendAnthropicBlocks(role: String, blocks: [AnthropicOutgoingBlock], isStable: Bool) {
            guard !blocks.isEmpty else { return }
            if let last = anthropicMessages.last, last.role == role {
                let merged = last.content + blocks
                let msgIdx = anthropicMessages.count - 1
                anthropicMessages[msgIdx] = AnthropicOutgoingMessage(role: role, content: merged)
                if isStable {
                    lastStableBlockCoords = (msgIdx, merged.count - 1)
                }
            } else {
                let msgIdx = anthropicMessages.count
                anthropicMessages.append(AnthropicOutgoingMessage(role: role, content: blocks))
                if isStable {
                    lastStableBlockCoords = (msgIdx, blocks.count - 1)
                }
            }
        }

        for msg in nonSystemMessages {
            let isStable = !PromptCacheController.isVolatileDynamicContextMessage(msg)
            if msg.role == "tool" {
                let block = AnthropicOutgoingBlock.toolResult(
                    toolUseID: msg.toolCallID ?? "call_unknown",
                    content: msg.content
                )
                appendAnthropicBlocks(role: "user", blocks: [block], isStable: isStable)
            } else if let tcs = msg.toolCalls, !tcs.isEmpty {
                var blocks: [AnthropicOutgoingBlock] = []
                if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.text(msg.content))
                }
                for tc in tcs {
                    let parsedInput = (try? JSONDecoder().decode(JSONSchemaValue.self, from: Data(tc.argumentsJSON.utf8))) ?? .object([:])
                    blocks.append(.toolUse(id: tc.id, name: tc.name, input: parsedInput))
                }
                appendAnthropicBlocks(role: "assistant", blocks: blocks, isStable: isStable)
            } else if let attachments = msg.attachments, !attachments.isEmpty {
                var blocks: [AnthropicOutgoingBlock] = []
                if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.text(msg.content))
                }
                for att in attachments {
                    if let label = att.label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(.text(label))
                    }
                    blocks.append(.image(mediaType: att.mimeType, base64Data: att.base64Data))
                }
                appendAnthropicBlocks(role: msg.role, blocks: blocks, isStable: isStable)
            } else {
                appendAnthropicBlocks(role: msg.role, blocks: [.text(msg.content)], isStable: isStable)
            }
        }
        if anthropicMessages.isEmpty {
            anthropicMessages = [AnthropicOutgoingMessage(role: "user", content: [.text("Hello")])]
        }

        // Attach rolling conversation-history cache breakpoint on the last stable block
        // (right before any trailing volatile [LIVE_TURN_CONTEXT] block).
        if enablePromptCache, let coords = lastStableBlockCoords,
           anthropicMessages.indices.contains(coords.msgIdx),
           anthropicMessages[coords.msgIdx].content.indices.contains(coords.blockIdx)
        {
            var blocks = anthropicMessages[coords.msgIdx].content
            blocks[coords.blockIdx] = blocks[coords.blockIdx].withCacheControl(AnthropicCacheControl(type: "ephemeral"))
            anthropicMessages[coords.msgIdx] = AnthropicOutgoingMessage(
                role: anthropicMessages[coords.msgIdx].role,
                content: blocks
            )
        }

        let anthropicTools: [AnthropicToolSpec]? = (tools?.isEmpty == false)
            ? tools!.map { AnthropicToolSpec(name: $0.name, description: $0.description, input_schema: $0.parameters) }
            : nil

        let builtThinking = Self.buildAnthropicThinkingPayload(for: model, effort: reasoningEffort)
        let effectiveAnthropicTemp = (builtThinking.payload != nil) ? 1.0 : temperature
        let effectiveAnthropicMaxTokens: Int
        if let budget = builtThinking.payload?.budget_tokens {
            effectiveAnthropicMaxTokens = max(maxTokens, budget + max(1024, maxTokens))
        } else {
            effectiveAnthropicMaxTokens = maxTokens
        }

        let payload = AnthropicRequest(
            model: model,
            max_tokens: effectiveAnthropicMaxTokens,
            temperature: effectiveAnthropicTemp,
            system: systemBlocks,
            messages: anthropicMessages,
            tools: anthropicTools,
            thinking: builtThinking.payload
        )
        request.httpBody = try Self.deterministicJSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request, delegate: RejectAIRedirect())
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Expected an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OpenRouterError.httpError(statusCode: http.statusCode, body: body)
        }

        let decoded = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        let rawText = decoded.content
            .filter { $0.type == "text" }
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let (text, inlineReasoning) = Self.extractInlineThinking(from: rawText)
        let anthropicThinking = decoded.content
            .filter { $0.type == "thinking" }
            .compactMap(\.thinking)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let combinedReasoning = (anthropicThinking + (inlineReasoning.map { [$0] } ?? []))
            .joined(separator: "\n\n")
        let resolvedReasoning: String? = combinedReasoning.isEmpty ? nil : combinedReasoning

        let nativeToolCalls: [NativeToolCall] = decoded.content
            .filter { $0.type == "tool_use" }
            .compactMap { block in
                guard let name = block.name, !name.isEmpty else { return nil }
                let callID = block.id ?? "toolu_\(UUID().uuidString.prefix(8))"
                let argsJSON: String
                if let input = block.input,
                   let encoded = try? Self.deterministicJSONEncoder().encode(input),
                   let str = String(data: encoded, encoding: .utf8) {
                    argsJSON = str
                } else {
                    argsJSON = "{}"
                }
                return NativeToolCall(id: callID, name: name, argumentsJSON: argsJSON)
            }

        let usage: TokenUsage
        if let u = decoded.usage, (u.input_tokens != nil || u.output_tokens != nil) {
            let pTokens = u.input_tokens ?? 0
            let cTokens = u.output_tokens ?? 0
            let cachedTokens = u.cache_read_input_tokens ?? 0
            let cacheCreationTokens = u.cache_creation_input_tokens ?? 0
            let cost = TokenUsage.estimateCostUSD(
                model: model,
                provider: .anthropic,
                promptTokens: pTokens,
                completionTokens: cTokens
            )
            usage = TokenUsage(
                promptTokens: pTokens,
                completionTokens: cTokens,
                costUSD: cost,
                isEstimated: true,
                cachedPromptTokens: cachedTokens,
                cacheCreationTokens: cacheCreationTokens
            )
        } else {
            usage = TokenUsage.fallbackEstimate(messages: messages, outputText: text, model: model, provider: .anthropic)
        }
        return ChatCompletionResult(
            text: text,
            usage: usage,
            toolCalls: nativeToolCalls,
            reasoning: resolvedReasoning,
            usedModel: model,
            didUseFallbackModel: didUseFallbackModel,
            appliedReasoningEffort: builtThinking.appliedEffort
        )
    }
}
