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
    /// Модель-оценщик решений и рисков (Decision-модель, например liquid/d1.3-ultra, gemini-decision-1)
    public var riskEvaluatorModel: String
    public var temperature: Double
    public var siteName: String

    public init(
        provider: AIProviderKind = .openRouter,
        baseURL: String = AIProviderKind.openRouter.defaultBaseURL,
        primaryModel: String = "anthropic/claude-sonnet-4",
        backgroundModel: String = "google/gemini-2.5-flash",
        riskEvaluatorModel: String = "liquid/d1.3-ultra",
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

// MARK: - Agent Linux VM Plugin (Apple Virtualization.framework)

public enum AgentVMNetworkMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case nat = "nat"
    case isolated = "isolated"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .nat: "NAT (доступ в интернет для git / pip / npm / браузера)"
        case .isolated: "Полная изоляция (без сети)"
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
    /// Графический дисплей + клавиатура/мышь + SPICE буфер обмена для перехвата управления пользователем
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
    /// Общая директория хоста, проброшенная в VM как /workspace через VirtioFS
    public var sharedWorkspacePath: String
    /// Путь к директории образов VM (kernel, initrd, rootfs.img, cloud-init)
    public var vmStoragePath: String
    public var capabilities: AgentVMCapabilities
    /// Прогонять ли команды внутри VM через CommandRiskEvaluator
    public var enforceRiskGuardInsideVM: Bool
    /// Умный автосон VM (hardware pause -> 0% CPU при простое, мгновенное пробуждение по задаче)
    public var smartAutoPauseEnabled: Bool
    /// Через сколько минут простоя переводить VM в паузу (0% CPU)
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

// MARK: - Local Voice STT Plugin (Parakeet v3 / MLX Whisper)

public enum LocalSTTModelPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case parakeetTDTv3 = "mlx-community/parakeet-tdt-0.6b-v3"
    case parakeetTDTv2 = "mlx-community/parakeet-tdt-0.6b-v2"
    case whisperLargeV3Turbo = "mlx-community/whisper-large-v3-turbo"
    case whisperSmallMultilingual = "mlx-community/whisper-small-mlx"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .parakeetTDTv3: "NVIDIA Parakeet TDT 0.6B v3 (MLX · Рекомендуется)"
        case .parakeetTDTv2: "NVIDIA Parakeet TDT 0.6B v2 (MLX · EN)"
        case .whisperLargeV3Turbo: "Whisper Large v3 Turbo (MLX · Мультиязычный)"
        case .whisperSmallMultilingual: "Whisper Small (MLX · Лёгкий)"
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
        case .parakeetTDTv3, .parakeetTDTv2: "~2.5 ГБ · 25 языков (включая RU/EN) · сверхбыстрый"
        case .whisperLargeV3Turbo: "~1.6 ГБ · 99 языков · высокая точность"
        case .whisperSmallMultilingual: "~480 МБ · компактный для 8 ГБ RAM"
        }
    }

    public var isParakeet: Bool {
        self == .parakeetTDTv3 || self == .parakeetTDTv2
    }
}

public struct LocalVoiceSTTPluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var modelPreset: LocalSTTModelPreset
    /// Кастомный HuggingFace repo ID (если нужно переопределить пресет)
    public var customModelID: String
    /// Автоматически расшифровывать входящие голосовые сообщения из Telegram (.ogg/.opus)
    public var autoTranscribeTelegramVoice: Bool
    /// Сохранять расшифровки голосовых заметок в Obsidian Vault
    public var saveTranscriptsToMemory: Bool
    /// Код языка (auto / ru / en)
    public var languageHint: String
    /// Режим декодирования Parakeet (greedy / beam)
    public var decodingMode: String
    /// Директория изолированного Python/MLX окружения и кэша моделей
    public var runtimeDirectoryPath: String

    public init(
        enabled: Bool = true,
        modelPreset: LocalSTTModelPreset = .parakeetTDTv3,
        customModelID: String = "",
        autoTranscribeTelegramVoice: Bool = true,
        saveTranscriptsToMemory: Bool = true,
        languageHint: String = "auto",
        decodingMode: String = "greedy",
        runtimeDirectoryPath: String = Self.defaultRuntimePath()
    ) {
        self.enabled = enabled
        self.modelPreset = modelPreset
        self.customModelID = customModelID
        self.autoTranscribeTelegramVoice = autoTranscribeTelegramVoice
        self.saveTranscriptsToMemory = saveTranscriptsToMemory
        self.languageHint = languageHint
        self.decodingMode = decodingMode
        self.runtimeDirectoryPath = runtimeDirectoryPath
    }

    public var activeModelID: String {
        let trimmed = customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? modelPreset.rawValue : trimmed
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
    /// Директория хранения скиллов (`<skillsDirectory>/<slug>/SKILL.md`)
    public var skillsDirectoryPath: String
    /// ID отключённых скиллов
    public var disabledSkillIDs: [String]
    /// ID скиллов, инструкции которых всегда включаются в системный промпт
    public var alwaysActiveSkillIDs: [String]
    /// Разрешить ли агенту самостоятельно создавать новые скиллы по запросу пользователя в чате
    public var allowAgentSelfCreateSkills: Bool

    public init(
        enabled: Bool = true,
        skillsDirectoryPath: String = Self.defaultSkillsPath(),
        disabledSkillIDs: [String] = [],
        alwaysActiveSkillIDs: [String] = [],
        allowAgentSelfCreateSkills: Bool = true
    ) {
        self.enabled = enabled
        self.skillsDirectoryPath = skillsDirectoryPath
        self.disabledSkillIDs = disabledSkillIDs
        self.alwaysActiveSkillIDs = alwaysActiveSkillIDs
        self.allowAgentSelfCreateSkills = allowAgentSelfCreateSkills
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.skillsDirectoryPath = try c.decodeIfPresent(String.self, forKey: .skillsDirectoryPath) ?? Self.defaultSkillsPath()
        self.disabledSkillIDs = try c.decodeIfPresent([String].self, forKey: .disabledSkillIDs) ?? []
        self.alwaysActiveSkillIDs = try c.decodeIfPresent([String].self, forKey: .alwaysActiveSkillIDs) ?? []
        self.allowAgentSelfCreateSkills = try c.decodeIfPresent(Bool.self, forKey: .allowAgentSelfCreateSkills) ?? true
    }

    public static func defaultSkillsPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Documents/OpenBotSkills").path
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
    public var security: CoreSecurityConfig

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
        security: CoreSecurityConfig = CoreSecurityConfig()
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
        self.security = security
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
        self.security = try container.decodeIfPresent(CoreSecurityConfig.self, forKey: .security) ?? CoreSecurityConfig()
    }
}
