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
        case .ollama: "Ollama (Локально)"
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

public struct AIRoutingConfig: Codable, Equatable, Sendable {
    public var provider: AIProviderKind
    public var baseURL: String
    /// Основная модель для диалога, планирования и инструментов
    public var primaryModel: String
    /// Быстрая и дешёвая модель для индексации памяти и саммаризации
    public var backgroundModel: String
    /// Модель для оценки рисков терминальных команд
    public var riskEvaluatorModel: String
    public var temperature: Double
    public var siteName: String

    public init(
        provider: AIProviderKind = .openRouter,
        baseURL: String = AIProviderKind.openRouter.defaultBaseURL,
        primaryModel: String = "anthropic/claude-sonnet-4",
        backgroundModel: String = "google/gemini-2.5-flash",
        riskEvaluatorModel: String = "google/gemini-2.5-flash",
        temperature: Double = 0.7,
        siteName: String = "OpenBot"
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.primaryModel = primaryModel
        self.backgroundModel = backgroundModel
        self.riskEvaluatorModel = riskEvaluatorModel
        self.temperature = temperature
        self.siteName = siteName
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
        case .messageOnly: "Только текстовые сообщения"
        case .messageThenCallIfUrgent: "Сначала текст → звонок, если срочно и нет ответа"
        case .directCallForUrgent: "Сразу звонить при критических событиях"
        }
    }
}

public struct QuietHoursConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Час начала (0...23)
    public var startHour: Int
    /// Час окончания (0...23)
    public var endHour: Int
    public var allowCriticalCalls: Bool

    public init(enabled: Bool = true, startHour: Int = 23, endHour: Int = 8, allowCriticalCalls: Bool = false) {
        self.enabled = enabled
        self.startHour = startHour
        self.endHour = endHour
        self.allowCriticalCalls = allowCriticalCalls
    }

    public func isQuiet(atHour hour: Int) -> Bool {
        guard enabled else { return false }
        let normalized = ((hour % 24) + 24) % 24
        if startHour == endHour { return false }
        if startHour < endHour {
            return normalized >= startHour && normalized < endHour
        } else {
            // Переход через полночь (например 23:00 — 08:00)
            return normalized >= startHour || normalized < endHour
        }
    }
}

public struct RealtimeVoiceConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var provider: RealtimeVoiceProvider
    public var endpointURL: String
    public var model: String
    public var voice: String
    public var escalationPolicy: CallEscalationPolicy
    public var quietHours: QuietHoursConfig
    /// Через сколько минут без ответа эскалировать в звонок
    public var escalationDelayMinutes: Int

    public init(
        enabled: Bool = true,
        provider: RealtimeVoiceProvider = .xaiGrokRealtime,
        endpointURL: String = RealtimeVoiceProvider.xaiGrokRealtime.defaultEndpoint,
        model: String = RealtimeVoiceProvider.xaiGrokRealtime.defaultModel,
        voice: String = "Ara",
        escalationPolicy: CallEscalationPolicy = .messageThenCallIfUrgent,
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        escalationDelayMinutes: Int = 10
    ) {
        self.enabled = enabled
        self.provider = provider
        self.endpointURL = endpointURL
        self.model = model
        self.voice = voice
        self.escalationPolicy = escalationPolicy
        self.quietHours = quietHours
        self.escalationDelayMinutes = escalationDelayMinutes
    }
}

// MARK: - Telegram Accounts (Secondary Agent Core + Primary Context Plugin)

public struct SecondaryTelegramConfig: Codable, Equatable, Sendable {
    public var apiID: String
    public var phoneNumber: String
    public var ownerUsernameOrID: String
    public var allowProactiveMessages: Bool
    public var allowOutgoingCalls: Bool
    public var allowIncomingCalls: Bool
    public var sessionDirectoryName: String

    public init(
        apiID: String = "",
        phoneNumber: String = "",
        ownerUsernameOrID: String = "",
        allowProactiveMessages: Bool = true,
        allowOutgoingCalls: Bool = true,
        allowIncomingCalls: Bool = true,
        sessionDirectoryName: String = "telegram_secondary"
    ) {
        self.apiID = apiID
        self.phoneNumber = phoneNumber
        self.ownerUsernameOrID = ownerUsernameOrID
        self.allowProactiveMessages = allowProactiveMessages
        self.allowOutgoingCalls = allowOutgoingCalls
        self.allowIncomingCalls = allowIncomingCalls
        self.sessionDirectoryName = sessionDirectoryName
    }
}

public struct PrimaryTelegramPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var apiID: String
    public var phoneNumber: String
    /// По умолчанию строго read-only — агент только читает контекст
    public var readOnlyEnforced: Bool
    public var allowedChatFilters: [String]
    public var excludedChatFilters: [String]
    public var maxContextMessagesPerChat: Int
    public var sessionDirectoryName: String

    public init(
        enabled: Bool = false,
        apiID: String = "",
        phoneNumber: String = "",
        readOnlyEnforced: Bool = true,
        allowedChatFilters: [String] = [],
        excludedChatFilters: [String] = ["Saved Messages", "Банки"],
        maxContextMessagesPerChat: Int = 50,
        sessionDirectoryName: String = "telegram_primary_context"
    ) {
        self.enabled = enabled
        self.apiID = apiID
        self.phoneNumber = phoneNumber
        self.readOnlyEnforced = readOnlyEnforced
        self.allowedChatFilters = allowedChatFilters
        self.excludedChatFilters = excludedChatFilters
        self.maxContextMessagesPerChat = maxContextMessagesPerChat
        self.sessionDirectoryName = sessionDirectoryName
    }
}

// MARK: - Long-Term Memory (Obsidian Vault Plugin)

public struct MemoryVaultPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var vaultPath: String
    public var autoExtractFacts: Bool
    public var autoLinkEntities: Bool
    public var syncWithFutureServer: Bool

    public init(
        enabled: Bool = true,
        vaultPath: String = Self.defaultVaultPath(),
        autoExtractFacts: Bool = true,
        autoLinkEntities: Bool = true,
        syncWithFutureServer: Bool = true
    ) {
        self.enabled = enabled
        self.vaultPath = vaultPath
        self.autoExtractFacts = autoExtractFacts
        self.autoLinkEntities = autoLinkEntities
        self.syncWithFutureServer = syncWithFutureServer
    }

    public static func defaultVaultPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotVault").path
    }
}

// MARK: - Core Security (Built-in, Not a Plugin)

public struct CoreSecurityConfig: Codable, Equatable, Sendable {
    /// Встроенная проверка каждой терминальной команды (не плагин)
    public var commandRiskCheckEnabled: Bool
    /// Использовать ли LLM поверх локальных эвристик
    public var useLLMRiskEvaluator: Bool
    /// Автоматически разрешать строго безопасные read-only команды (ls, pwd, git status)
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

// MARK: - Root Application Config

public struct AppConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var ai: AIRoutingConfig
    public var realtimeVoice: RealtimeVoiceConfig
    public var secondaryTelegram: SecondaryTelegramConfig
    public var primaryTelegramPlugin: PrimaryTelegramPluginConfig
    public var memoryVaultPlugin: MemoryVaultPluginConfig
    public var security: CoreSecurityConfig

    public init(
        schemaVersion: Int = 1,
        ai: AIRoutingConfig = AIRoutingConfig(),
        realtimeVoice: RealtimeVoiceConfig = RealtimeVoiceConfig(),
        secondaryTelegram: SecondaryTelegramConfig = SecondaryTelegramConfig(),
        primaryTelegramPlugin: PrimaryTelegramPluginConfig = PrimaryTelegramPluginConfig(),
        memoryVaultPlugin: MemoryVaultPluginConfig = MemoryVaultPluginConfig(),
        security: CoreSecurityConfig = CoreSecurityConfig()
    ) {
        self.schemaVersion = schemaVersion
        self.ai = ai
        self.realtimeVoice = realtimeVoice
        self.secondaryTelegram = secondaryTelegram
        self.primaryTelegramPlugin = primaryTelegramPlugin
        self.memoryVaultPlugin = memoryVaultPlugin
        self.security = security
    }
}
