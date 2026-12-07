import Foundation

public struct OpenRouterModelInfo: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let contextLength: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case contextLength = "context_length"
    }

    public init(id: String, name: String, contextLength: Int? = nil) {
        self.id = id
        self.name = name
        self.contextLength = contextLength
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
            return "Некорректный URL эндпоинта: \(url)"
        case .missingAPIKey:
            return "API-ключ не задан. Добавьте его в настройках AI (он сохранится в macOS Keychain)."
        case .httpError(let statusCode, let body):
            let shortBody = body.prefix(240)
            return "Ошибка API (HTTP \(statusCode)): \(shortBody)"
        case .decodingError(let details):
            return "Не удалось разобрать ответ API: \(details)"
        }
    }
}

public final class OpenRouterClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Проверяет подключение и загружает список доступных моделей.
    public func fetchModels(baseURL: String, apiKey: String?) async throws -> [OpenRouterModelInfo] {
        let normalizedBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/models") else {
            throw OpenRouterError.invalidURL(baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("OpenBot", forHTTPHeaderField: "X-Title")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Ожидался HTTP-ответ.")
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

    /// Проверяет валидность ключа OpenRouter через `/auth/key` или fallback на `/models`.
    public func verifyConnection(config: AIRoutingConfig, apiKey: String?) async -> OpenRouterHealthCheck {
        if config.provider != .ollama {
            guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return OpenRouterHealthCheck(isConnected: false, message: OpenRouterError.missingAPIKey.localizedDescription)
            }
        }

        do {
            if config.provider == .openRouter, let apiKey {
                let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                if let keyURL = URL(string: "\(normalizedBase)/auth/key") {
                    var req = URLRequest(url: keyURL)
                    req.httpMethod = "GET"
                    req.timeoutInterval = 12
                    req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    let (data, response) = try await session.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        let body = String(data: data, encoding: .utf8) ?? ""
                        return OpenRouterHealthCheck(
                            isConnected: false,
                            message: "Ключ OpenRouter отклонён (HTTP \(http.statusCode)): \(body.prefix(160))"
                        )
                    }
                }
            }

            let models = try await fetchModels(baseURL: config.baseURL, apiKey: apiKey)
            return OpenRouterHealthCheck(
                isConnected: true,
                message: "Подключено к \(config.provider.displayName). Доступно моделей: \(models.count).",
                availableModelsCount: models.count
            )
        } catch {
            return OpenRouterHealthCheck(
                isConnected: false,
                message: error.localizedDescription
            )
        }
    }

    /// Выполняет запрос `chat/completions` к выбранной модели (основной, фоновой или оценщика рисков).
    public func completeChat(
        config: AIRoutingConfig,
        apiKey: String?,
        model: String? = nil,
        messages: [ChatMessage],
        temperature: Double? = nil,
        maxTokens: Int? = 512
    ) async throws -> String {
        if config.provider != .ollama {
            guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw OpenRouterError.missingAPIKey
            }
        }

        let normalizedBase = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(normalizedBase)/chat/completions") else {
            throw OpenRouterError.invalidURL(config.baseURL)
        }

        struct ChatRequest: Encodable {
            let model: String
            let messages: [ChatMessage]
            let temperature: Double
            let max_tokens: Int?
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue(config.siteName, forHTTPHeaderField: "X-Title")

        let payload = ChatRequest(
            model: model ?? config.primaryModel,
            messages: messages,
            temperature: temperature ?? config.temperature,
            max_tokens: maxTokens
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.decodingError("Ожидался HTTP-ответ.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OpenRouterError.httpError(statusCode: http.statusCode, body: body)
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        return decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
