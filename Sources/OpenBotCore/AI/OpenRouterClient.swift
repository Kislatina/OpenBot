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

public struct ChatMessage: Codable, Equatable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct TokenUsage: Codable, Equatable, Sendable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let costUSD: Double
    public let isEstimated: Bool

    public init(
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int? = nil,
        costUSD: Double,
        isEstimated: Bool = false
    ) {
        self.promptTokens = max(0, promptTokens)
        self.completionTokens = max(0, completionTokens)
        self.totalTokens = totalTokens ?? (max(0, promptTokens) + max(0, completionTokens))
        self.costUSD = max(0.0, costUSD)
        self.isEstimated = isEstimated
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

    public init(text: String, usage: TokenUsage) {
        self.text = text
        self.usage = usage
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

public final class OpenRouterClient: Sendable {
    private let session: URLSession
    private static let anthropicAPIVersion = "2023-06-01"

    public init(session: URLSession = .shared) {
        self.session = session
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

        let (data, response) = try await session.data(for: request)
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

    /// Sends a chat completion request to the selected model (OpenAI-compatible `/chat/completions` or native Anthropic `/messages`).
    public func completeChat(
        config: AIRoutingConfig,
        apiKey: String?,
        model: String? = nil,
        messages: [ChatMessage],
        temperature: Double? = nil,
        maxTokens: Int? = 512
    ) async throws -> String {
        let result = try await completeChatWithUsage(
            config: config,
            apiKey: apiKey,
            model: model,
            messages: messages,
            temperature: temperature,
            maxTokens: maxTokens
        )
        return result.text
    }

    /// Sends a chat completion request and returns both the reply text and exact/estimated token & USD usage.
    public func completeChatWithUsage(
        config: AIRoutingConfig,
        apiKey: String?,
        model: String? = nil,
        messages: [ChatMessage],
        temperature: Double? = nil,
        maxTokens: Int? = 512
    ) async throws -> ChatCompletionResult {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.provider != .ollama {
            guard let trimmedKey, !trimmedKey.isEmpty else {
                throw OpenRouterError.missingAPIKey
            }
        }

        let resolvedModel = model ?? config.primaryModel
        if config.provider == .anthropic {
            return try await completeAnthropicMessages(
                config: config,
                apiKey: trimmedKey,
                model: resolvedModel,
                messages: messages,
                temperature: temperature ?? config.temperature,
                maxTokens: maxTokens ?? 512
            )
        }

        let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/chat/completions") else {
            throw OpenRouterError.invalidURL(config.baseURL)
        }

        struct UsageOption: Encodable {
            let include: Bool
        }

        struct ChatRequest: Encodable {
            let model: String
            let messages: [ChatMessage]
            let temperature: Double
            let max_tokens: Int?
            let usage: UsageOption?
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            struct ResponseUsage: Decodable {
                let prompt_tokens: Int?
                let completion_tokens: Int?
                let total_tokens: Int?
                let cost: Double?
            }
            let choices: [Choice]
            let usage: ResponseUsage?
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, provider: config.provider, apiKey: trimmedKey, siteName: config.siteName)

        let payload = ChatRequest(
            model: resolvedModel,
            messages: messages,
            temperature: temperature ?? config.temperature,
            max_tokens: maxTokens,
            usage: config.provider == .openRouter ? UsageOption(include: true) : nil
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Expected an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OpenRouterError.httpError(statusCode: http.statusCode, body: body)
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        let text = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let usage: TokenUsage
        if let u = decoded.usage, (u.prompt_tokens != nil || u.completion_tokens != nil) {
            let pTokens = u.prompt_tokens ?? 0
            let cTokens = u.completion_tokens ?? 0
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
                isEstimated: u.cost == nil
            )
        } else {
            usage = TokenUsage.fallbackEstimate(
                messages: messages,
                outputText: text,
                model: resolvedModel,
                provider: config.provider
            )
        }
        return ChatCompletionResult(text: text, usage: usage)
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
        maxTokens: Int
    ) async throws -> ChatCompletionResult {
        let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/messages") else {
            throw OpenRouterError.invalidURL(config.baseURL)
        }

        let systemPrompt = messages
            .filter { $0.role == "system" }
            .map(\.content)
            .joined(separator: "\n\n")
        let nonSystemMessages = messages.filter { $0.role != "system" }

        struct AnthropicRequest: Encodable {
            let model: String
            let max_tokens: Int
            let temperature: Double
            let system: String?
            let messages: [ChatMessage]
        }

        struct AnthropicResponse: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
            }
            struct AnthropicUsage: Decodable {
                let input_tokens: Int?
                let output_tokens: Int?
            }
            let content: [Block]
            let usage: AnthropicUsage?
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, provider: .anthropic, apiKey: apiKey, siteName: config.siteName)

        let payload = AnthropicRequest(
            model: model,
            max_tokens: maxTokens,
            temperature: temperature,
            system: systemPrompt.isEmpty ? nil : systemPrompt,
            messages: nonSystemMessages.isEmpty ? [ChatMessage(role: "user", content: "Hello")] : nonSystemMessages
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Expected an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OpenRouterError.httpError(statusCode: http.statusCode, body: body)
        }

        let decoded = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        let text = decoded.content
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let usage: TokenUsage
        if let u = decoded.usage, (u.input_tokens != nil || u.output_tokens != nil) {
            let pTokens = u.input_tokens ?? 0
            let cTokens = u.output_tokens ?? 0
            let cost = TokenUsage.estimateCostUSD(
                model: model,
                provider: .anthropic,
                promptTokens: pTokens,
                completionTokens: cTokens
            )
            usage = TokenUsage(promptTokens: pTokens, completionTokens: cTokens, costUSD: cost, isEstimated: true)
        } else {
            usage = TokenUsage.fallbackEstimate(messages: messages, outputText: text, model: model, provider: .anthropic)
        }
        return ChatCompletionResult(text: text, usage: usage)
    }
}
