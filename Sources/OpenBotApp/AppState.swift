import Foundation
import Observation
import OpenBotCore
import SwiftUI

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case aiAndCalls
    case telegram
    case memory
    case security
    case plugins

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Обзор"
        case .aiAndCalls: "AI и Звонки"
        case .telegram: "Telegram"
        case .memory: "Память"
        case .security: "Безопасность"
        case .plugins: "Плагины"
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: "sparkles"
        case .aiAndCalls: "waveform.and.mic"
        case .telegram: "paperplane"
        case .memory: "brain.head.profile"
        case .security: "shield.lefthalf.filled"
        case .plugins: "puzzlepiece.extension"
        }
    }
}

@MainActor
@Observable
public final class AppState {
    // Stores & Services
    private let configStore: ConfigStore
    private let secretStore: SecretStore
    private let openRouterClient: OpenRouterClient
    private let realtimeService: RealtimeVoiceService
    private let telegramManager: TelegramAccountManager
    private let memoryPlugin: ObsidianVaultPlugin
    private let riskEvaluator: CommandRiskEvaluator

    // Navigation
    public var selectedSection: SidebarSection = .overview

    // Persisted Config
    public var config: AppConfig

    // Secrets presence flags (сами ключи не светятся в конфиге)
    public var hasAIKey: Bool = false
    public var hasRealtimeKey: Bool = false
    public var hasSecondaryTGHash: Bool = false
    public var hasPrimaryTGHash: Bool = false

    // AI & OpenRouter live state
    public var isCheckingAI: Bool = false
    public var aiHealth: OpenRouterHealthCheck?
    public var fetchedModels: [OpenRouterModelInfo] = []
    public var testPromptInput: String = "Привет! Представься одной короткой фразой как OpenBot."
    public var testPromptReply: String = ""
    public var isRunningTestPrompt: Bool = false

    // Realtime Voice state
    public var realtimeValidation: RealtimeValidationResult = RealtimeValidationResult(isReady: false, summary: "")

    // Telegram live connection state
    public var secondaryTGState: TelegramConnectionState = .disconnected
    public var primaryTGState: TelegramConnectionState = .disconnected

    // Memory Vault state
    public var memoryGraph: MemoryKnowledgeGraph = .empty
    public var selectedNoteID: String?
    public var memoryStatusMessage: String?

    // Security live tester state
    public var testCommandInput: String = "rm -rf ~/Downloads/old_cache"
    public var latestRiskAssessment: CommandRiskAssessment?
    public var isEvaluatingRisk: Bool = false

    // General toast / status
    public var statusBanner: String?

    public init(
        configStore: ConfigStore = ConfigStore(),
        secretStore: SecretStore = KeychainSecretStore(),
        openRouterClient: OpenRouterClient = OpenRouterClient(),
        realtimeService: RealtimeVoiceService = RealtimeVoiceService(),
        telegramManager: TelegramAccountManager = TelegramAccountManager(),
        memoryPlugin: ObsidianVaultPlugin = ObsidianVaultPlugin()
    ) {
        self.configStore = configStore
        self.secretStore = secretStore
        self.openRouterClient = openRouterClient
        self.realtimeService = realtimeService
        self.telegramManager = telegramManager
        self.memoryPlugin = memoryPlugin
        self.riskEvaluator = CommandRiskEvaluator(openRouterClient: openRouterClient)

        self.config = configStore.load()
        refreshSecretFlags()
        refreshRealtimeValidation()
        reloadMemoryVault()
        evaluateTestCommandLocally()
    }

    // MARK: - Persistence

    public func saveConfig() {
        do {
            try configStore.save(config)
            refreshRealtimeValidation()
            statusBanner = "Настройки сохранены"
        } catch {
            statusBanner = "Ошибка сохранения: \(error.localizedDescription)"
        }
    }

    public func refreshSecretFlags() {
        hasAIKey = secretStore.hasSecret(for: .aiProviderAPIKey)
        hasRealtimeKey = secretStore.hasSecret(for: .realtimeVoiceAPIKey)
        hasSecondaryTGHash = secretStore.hasSecret(for: .secondaryTelegramAPIHash)
        hasPrimaryTGHash = secretStore.hasSecret(for: .primaryTelegramAPIHash)
    }

    public func saveSecret(_ value: String, for key: SecretKey) {
        do {
            try secretStore.saveSecret(value, for: key)
            refreshSecretFlags()
            refreshRealtimeValidation()
            statusBanner = "Секрет сохранён в macOS Keychain"
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func deleteSecret(for key: SecretKey) {
        do {
            try secretStore.deleteSecret(for: key)
            refreshSecretFlags()
            refreshRealtimeValidation()
            statusBanner = "Секрет удалён из Keychain"
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    // MARK: - AI / OpenRouter

    public func verifyAIConnection() async {
        isCheckingAI = true
        defer { isCheckingAI = false }
        saveConfig()
        let key = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        let health = await openRouterClient.verifyConnection(config: config.ai, apiKey: key)
        aiHealth = health
        if health.isConnected {
            if let models = try? await openRouterClient.fetchModels(baseURL: config.ai.baseURL, apiKey: key) {
                fetchedModels = models
            }
        }
    }

    public func runTestChatPrompt() async {
        isRunningTestPrompt = true
        defer { isRunningTestPrompt = false }
        let key = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        do {
            let reply = try await openRouterClient.completeChat(
                config: config.ai,
                apiKey: key,
                messages: [
                    ChatMessage(role: "system", content: "Ты OpenBot — минималистичный персональный ИИ-агент на macOS. Отвечай кратко и по делу на русском."),
                    ChatMessage(role: "user", content: testPromptInput)
                ]
            )
            testPromptReply = reply
        } catch {
            testPromptReply = "Ошибка: \(error.localizedDescription)"
        }
    }

    // MARK: - Realtime Voice

    public func refreshRealtimeValidation() {
        realtimeValidation = realtimeService.validate(
            config: config.realtimeVoice,
            hasAPIKey: hasRealtimeKey
        )
    }

    // MARK: - Telegram (Secondary Core + Primary Context Plugin)

    public func startSecondaryTelegramAuth() {
        saveConfig()
        secondaryTGState = telegramManager.beginAuthorization(
            role: .secondaryAgent,
            apiID: config.secondaryTelegram.apiID,
            apiHashPresent: hasSecondaryTGHash,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            sessionName: config.secondaryTelegram.sessionDirectoryName
        )
    }

    public func submitSecondaryTelegramCode(_ code: String, requires2FA: Bool) {
        secondaryTGState = telegramManager.submitAuthCode(
            code,
            role: .secondaryAgent,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            requires2FA: requires2FA
        )
    }

    public func submitSecondaryTelegram2FA(_ password: String) {
        secondaryTGState = telegramManager.submitTwoFactorPassword(
            password,
            role: .secondaryAgent,
            phoneNumber: config.secondaryTelegram.phoneNumber
        )
    }

    public func disconnectSecondaryTelegram() {
        secondaryTGState = .disconnected
    }

    public func startPrimaryTelegramAuth() {
        saveConfig()
        guard config.primaryTelegramPlugin.enabled else {
            primaryTGState = .disconnected
            return
        }
        primaryTGState = telegramManager.beginAuthorization(
            role: .primaryContextPlugin,
            apiID: config.primaryTelegramPlugin.apiID,
            apiHashPresent: hasPrimaryTGHash,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber,
            sessionName: config.primaryTelegramPlugin.sessionDirectoryName
        )
    }

    public func submitPrimaryTelegramCode(_ code: String, requires2FA: Bool) {
        primaryTGState = telegramManager.submitAuthCode(
            code,
            role: .primaryContextPlugin,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber,
            requires2FA: requires2FA
        )
    }

    public func submitPrimaryTelegram2FA(_ password: String) {
        primaryTGState = telegramManager.submitTwoFactorPassword(
            password,
            role: .primaryContextPlugin,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber
        )
    }

    public func disconnectPrimaryTelegram() {
        primaryTGState = .disconnected
    }

    // MARK: - Memory Vault (Obsidian Plugin)

    public func initializeMemoryVault() {
        saveConfig()
        do {
            let url = try memoryPlugin.initializeVault(at: config.memoryVaultPlugin.vaultPath)
            memoryStatusMessage = "Vault готов: \(url.path)"
            reloadMemoryVault()
        } catch {
            memoryStatusMessage = "Ошибка инициализации Vault: \(error.localizedDescription)"
        }
    }

    public func reloadMemoryVault() {
        do {
            let graph = try memoryPlugin.loadGraph(at: config.memoryVaultPlugin.vaultPath)
            memoryGraph = graph
            if selectedNoteID == nil || !graph.notes.contains(where: { $0.id == selectedNoteID }) {
                selectedNoteID = graph.notes.first?.id
            }
        } catch {
            memoryStatusMessage = "Ошибка чтения Vault: \(error.localizedDescription)"
        }
    }

    public func createMemoryNote(title: String, folder: String, body: String, tags: [String], links: [String]) {
        do {
            _ = try memoryPlugin.saveNote(
                title: title,
                folder: folder.isEmpty ? nil : folder,
                body: body,
                tags: tags,
                links: links,
                inVaultAt: config.memoryVaultPlugin.vaultPath
            )
            reloadMemoryVault()
            selectedNoteID = title.trimmingCharacters(in: .whitespacesAndNewlines)
            memoryStatusMessage = "Заметка «\(title)» сохранена"
        } catch {
            memoryStatusMessage = "Ошибка сохранения заметки: \(error.localizedDescription)"
        }
    }

    // MARK: - Core Security (Command Risk Evaluator)

    public func evaluateTestCommandLocally() {
        latestRiskAssessment = riskEvaluator.evaluateHeuristically(
            command: testCommandInput,
            securityConfig: config.security
        )
    }

    public func evaluateTestCommandWithLLM() async {
        isEvaluatingRisk = true
        defer { isEvaluatingRisk = false }
        let key = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        latestRiskAssessment = await riskEvaluator.evaluateWithOptionalLLM(
            command: testCommandInput,
            securityConfig: config.security,
            aiConfig: config.ai,
            apiKey: key
        )
    }

    // MARK: - Plugins

    public var pluginsCatalog: [OpenBotPluginDescriptor] {
        PluginRegistry.catalog(for: config)
    }
}
