import AppKit
import Foundation
import Observation
import OpenBotCore
import SwiftUI
#if canImport(Virtualization)
@preconcurrency import Virtualization
#endif

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case aiAndCalls
    case telegram
    case localVoice
    case memory
    case skills
    case agentVM
    case security
    case plugins

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Обзор"
        case .aiAndCalls: "AI и Звонки"
        case .telegram: "Telegram"
        case .localVoice: "Голосовые (STT)"
        case .memory: "Память"
        case .skills: "Скиллы"
        case .agentVM: "Linux VM"
        case .security: "Безопасность"
        case .plugins: "Плагины"
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: "sparkles"
        case .aiAndCalls: "waveform.and.mic"
        case .telegram: "paperplane"
        case .localVoice: "waveform.badge.mic"
        case .memory: "brain.head.profile"
        case .skills: "wand.and.stars"
        case .agentVM: "desktopcomputer.and.macbook"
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
    private let decisionClient: DecisionModelClient
    private let realtimeService: RealtimeVoiceService
    private let telegramManager: TelegramAccountManager
    private let telegramDaemon: TelegramAgentDaemon
    private let memoryPlugin: ObsidianVaultPlugin
    private let skillManager: SkillManager
    private let agentVMPlugin: AgentVMPlugin
    private let localSTTPlugin: LocalVoiceSTTPlugin
    private let riskEvaluator: CommandRiskEvaluator
    private let hostCommandExecutor: HostCommandExecutor

    private struct PendingHostCommand {
        let command: String
        let assessment: CommandRiskAssessment
        let assistantReply: String
        let workingMessages: [ChatMessage]
        let allowOutgoingCall: Bool
        let createdAt: Date
    }

    // Navigation
    public var selectedSection: SidebarSection = .overview

    // Persisted Config
    public var config: AppConfig

    // Secrets presence flags (сами ключи не светятся в конфиге)
    public var hasAIKey: Bool = false
    public var hasDecisionKey: Bool = false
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

    // Decision Model live state
    public var isCheckingDecision: Bool = false
    public var decisionHealth: DecisionHealthCheck?

    // Realtime Voice state
    public var realtimeValidation: RealtimeValidationResult = RealtimeValidationResult(isReady: false, summary: "")

    // Telegram live connection state, agent daemon & live progress demo
    public var secondaryTGState: TelegramConnectionState = .disconnected
    public var secondaryTGNotice: String?
    public var primaryTGState: TelegramConnectionState = .disconnected
    public var primaryTGNotice: String?
    public var telegramAgentState: TelegramAgentDaemonState = .stopped
    public var telegramCallState: TelegramCallState = .idle
    public var telegramAgentLogs: String = ""
    public var liveProgressMessages: [SimulatedTelegramMessage] = []
    public var isSimulatingTelegramTask: Bool = false
    private var telegramChatHistories: [String: [ChatMessage]] = [:]
    private var pendingHostCommands: [String: PendingHostCommand] = [:]
    private var appWillTerminateObserver: NSObjectProtocol?

    // Memory Vault state
    public var memoryGraph: MemoryKnowledgeGraph = .empty
    public var selectedNoteID: String?
    public var memoryStatusMessage: String?

    // Agent Skills state
    public var skills: [AgentSkill] = []
    public var selectedSkillID: String?
    public var skillsStatusMessage: String?
    public var isInstallingSkill: Bool = false
    private var activeChatSkills: [String: [String]] = [:]

    // Agent Linux VM state
    public var vmState: AgentVMState = .notProvisioned
    public var vmGuestStatus: AgentVMGuestStatus = .offline
    public var vmBootStartedAt: Date?
    public var vmControlMode: AgentVMControlMode = .agentAutonomous
    public var vmReadiness: AgentVMHostReadiness
    public var vmSerialLogs: String = ""
    public var vmCommandInput: String = "uname -a && ls -la /workspace"
    public var latestVMCommandResult: AgentVMCommandResult?
    public var vmStatusMessage: String?
    public var isVMTakeoverSheetPresented: Bool = false
    public var isInstallingVMDesktop: Bool = false
    private var vmIdleMonitorTask: Task<Void, Never>?
    private var vmReadinessMonitorTask: Task<Void, Never>?

    // Local Voice STT (Parakeet v3 / MLX) state
    public var sttEnvironment: LocalSTTEnvironmentStatus
    public var isInstallingSTT: Bool = false
    public var sttInstallLogs: String = ""
    public var isTranscribingVoice: Bool = false
    public var latestTranscript: VoiceTranscriptionResult?
    public var sttStatusMessage: String?

    // Security & Decision Action Guard live tester state
    public var testActionCategory: AgentActionCategory = .hostTerminalCommand
    public var testCommandInput: String = "rm -rf ~/Downloads/old_cache"
    public var latestRiskAssessment: CommandRiskAssessment?
    public var isEvaluatingRisk: Bool = false

    // General toast / status
    public var statusBanner: String?

    public init(
        configStore: ConfigStore = ConfigStore(),
        secretStore: SecretStore = KeychainSecretStore(),
        openRouterClient: OpenRouterClient = OpenRouterClient(),
        decisionClient: DecisionModelClient = DecisionModelClient(),
        realtimeService: RealtimeVoiceService = RealtimeVoiceService(),
        telegramManager: TelegramAccountManager = TelegramAccountManager(),
        telegramDaemon: TelegramAgentDaemon = TelegramAgentDaemon(),
        memoryPlugin: ObsidianVaultPlugin = ObsidianVaultPlugin(),
        skillManager: SkillManager = SkillManager(),
        agentVMPlugin: AgentVMPlugin = AgentVMPlugin(),
        localSTTPlugin: LocalVoiceSTTPlugin = LocalVoiceSTTPlugin()
    ) {
        self.configStore = configStore
        self.secretStore = secretStore
        self.openRouterClient = openRouterClient
        self.decisionClient = decisionClient
        self.realtimeService = realtimeService
        self.telegramManager = telegramManager
        self.telegramDaemon = telegramDaemon
        self.memoryPlugin = memoryPlugin
        self.skillManager = skillManager
        self.agentVMPlugin = agentVMPlugin
        self.localSTTPlugin = localSTTPlugin
        let evaluator = CommandRiskEvaluator(openRouterClient: openRouterClient, decisionClient: decisionClient)
        self.riskEvaluator = evaluator
        self.hostCommandExecutor = HostCommandExecutor(riskEvaluator: evaluator)

        let loadedConfig = configStore.load()
        self.config = loadedConfig
        self.vmReadiness = agentVMPlugin.inspectReadiness(config: loadedConfig.agentVMPlugin)
        self.sttEnvironment = localSTTPlugin.inspectEnvironment(config: loadedConfig.localVoiceSTTPlugin)

        refreshSecretFlags()
        restoreTelegramSessions()
        refreshRealtimeValidation()
        refreshVMReadiness()
        reloadMemoryVault()
        reloadSkills()
        evaluateTestCommandLocally()

        // Подписываемся на живые логи serial console и асинхронную остановку Linux VM
        self.agentVMPlugin.onSerialLogUpdate = { [weak self] logs in
            Task { @MainActor in
                self?.vmSerialLogs = logs
            }
        }
        self.agentVMPlugin.onVMStopped = { [weak self] errorMessage in
            Task { @MainActor in
                guard let self else { return }
                self.stopVMIdleMonitor()
                self.stopVMReadinessMonitor()
                self.vmGuestStatus = .offline
                self.vmBootStartedAt = nil
                if let errorMessage {
                    self.vmState = .error(errorMessage)
                    self.vmStatusMessage = errorMessage
                } else {
                    self.vmState = .stopped
                    self.vmStatusMessage = "Гостевая Linux VM завершила работу"
                }
            }
        }
        self.agentVMPlugin.onVMResumed = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if !self.vmState.isRunning {
                    self.vmState = .running(startedAt: Date())
                }
                self.startVMIdleMonitor()
            }
        }

        // Подписываемся на события живого Telegram-агента (онлайн-присутствие + входящие сообщения)
        self.telegramDaemon.onStateChange = { [weak self] nextState in
            Task { @MainActor in
                self?.telegramAgentState = nextState
            }
        }
        self.telegramDaemon.onLogUpdate = { [weak self] logs in
            Task { @MainActor in
                self?.telegramAgentLogs = logs
            }
        }
        self.telegramDaemon.onIncomingMessage = { [weak self] message in
            Task { @MainActor in
                await self?.handleIncomingTelegramMessage(message)
            }
        }
        self.telegramDaemon.onCallStateChange = { [weak self] nextCallState in
            Task { @MainActor in
                self?.telegramCallState = nextCallState
            }
        }
        self.telegramDaemon.onCallEnded = { [weak self] summary in
            Task { @MainActor in
                self?.handleTelegramCallEnded(summary)
            }
        }
        self.telegramDaemon.onCallToolAction = { [weak self] action in
            Task { @MainActor in
                await self?.handleTelegramCallToolAction(action)
            }
        }

        // Корректно переводим агента в офлайн при закрытии приложения
        self.appWillTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.telegramDaemon.stop()
        }

        // Автоматически запускаем Telegram-агента и выходим в сеть, если вторичный аккаунт уже подключён
        if self.secondaryTGState.isConnected {
            self.startTelegramAgent()
        }
    }

    // MARK: - Persistence

    public func saveConfig() {
        do {
            try configStore.save(config)
            refreshRealtimeValidation()
            refreshVMReadiness()
            refreshSTTEnvironment()
            syncTelegramCallConfig()
            statusBanner = "Настройки сохранены"
        } catch {
            statusBanner = "Ошибка сохранения: \(error.localizedDescription)"
        }
    }

    public func refreshSecretFlags() {
        hasAIKey = secretStore.hasSecret(for: .aiProviderAPIKey)
        hasDecisionKey = secretStore.hasSecret(for: .decisionModelAPIKey)
        hasRealtimeKey = secretStore.hasSecret(for: .realtimeVoiceAPIKey)
        hasSecondaryTGHash = secretStore.hasSecret(for: .secondaryTelegramAPIHash)
        hasPrimaryTGHash = secretStore.hasSecret(for: .primaryTelegramAPIHash)
    }

    public func saveSecret(_ value: String, for key: SecretKey) {
        do {
            try secretStore.saveSecret(value, for: key)
            refreshSecretFlags()
            refreshRealtimeValidation()
            if key == .realtimeVoiceAPIKey {
                syncTelegramCallConfig()
            }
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
            if key == .realtimeVoiceAPIKey {
                syncTelegramCallConfig()
            }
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
            if let models = try? await openRouterClient.fetchModels(
                baseURL: config.ai.baseURL,
                apiKey: key,
                provider: config.ai.provider
            ) {
                fetchedModels = models
            }
        }
    }

    public func verifyDecisionConnection() async {
        isCheckingDecision = true
        defer { isCheckingDecision = false }
        saveConfig()
        var key = try? secretStore.loadSecret(for: .decisionModelAPIKey)
        if (key?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
           config.decisionModel.provider == .openRouterDecisions {
            key = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        }
        decisionHealth = await decisionClient.verifyConnection(config: config.decisionModel, apiKey: key)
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

    public func restoreTelegramSessions() {
        secondaryTGState = telegramManager.restoreConnectionState(
            role: .secondaryAgent,
            apiID: config.secondaryTelegram.apiID,
            apiHashPresent: hasSecondaryTGHash,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            sessionName: config.secondaryTelegram.sessionDirectoryName
        )

        if config.primaryTelegramPlugin.enabled {
            primaryTGState = telegramManager.restoreConnectionState(
                role: .primaryContextPlugin,
                apiID: config.primaryTelegramPlugin.apiID,
                apiHashPresent: hasPrimaryTGHash,
                phoneNumber: config.primaryTelegramPlugin.phoneNumber,
                sessionName: config.primaryTelegramPlugin.sessionDirectoryName
            )
        } else {
            primaryTGState = .disconnected
        }
    }

    public func startSecondaryTelegramAuth(forceSMS: Bool = false) async {
        stopTelegramAgent()
        config.secondaryTelegram.phoneNumber = telegramManager.normalizePhoneNumber(config.secondaryTelegram.phoneNumber)
        saveConfig()
        secondaryTGNotice = nil
        secondaryTGState = .connecting("Подготовка MTProto и отправка кода...")

        let hashValue = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash)
        let result = await telegramManager.sendAuthCode(
            role: .secondaryAgent,
            apiID: config.secondaryTelegram.apiID,
            apiHash: hashValue,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            otherAccountPhone: config.primaryTelegramPlugin.enabled ? config.primaryTelegramPlugin.phoneNumber : nil,
            sessionName: config.secondaryTelegram.sessionDirectoryName,
            forceSMS: forceSMS
        ) { [weak self] progress in
            Task { @MainActor in
                self?.secondaryTGState = .connecting(progress)
            }
        }
        secondaryTGState = result
        if result.isConnected {
            startTelegramAgent()
        }
    }

    public func submitSecondaryTelegramCode(_ code: String) async {
        let previousState = secondaryTGState
        guard case .awaitingCode(_, let phoneCodeHash, _, _) = previousState else { return }
        secondaryTGNotice = nil
        secondaryTGState = .connecting("Проверка кода в Telegram...")

        let hashValue = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash)
        let result = await telegramManager.confirmAuthCode(
            code,
            role: .secondaryAgent,
            apiID: config.secondaryTelegram.apiID,
            apiHash: hashValue,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            phoneCodeHash: phoneCodeHash,
            sessionName: config.secondaryTelegram.sessionDirectoryName
        )

        if case .error(let msg) = result, msg.contains("Неверный код") || msg.contains("4–8 цифр") {
            secondaryTGNotice = msg
            secondaryTGState = previousState
        } else {
            secondaryTGState = result
            if result.isConnected {
                startTelegramAgent()
            }
        }
    }

    public func submitSecondaryTelegram2FA(_ password: String) async {
        let previousState = secondaryTGState
        secondaryTGNotice = nil
        secondaryTGState = .connecting("Проверка облачного пароля 2FA...")

        let hashValue = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash)
        let result = await telegramManager.confirmTwoFactorPassword(
            password,
            role: .secondaryAgent,
            apiID: config.secondaryTelegram.apiID,
            apiHash: hashValue,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            sessionName: config.secondaryTelegram.sessionDirectoryName
        )

        if case .error(let msg) = result, msg.contains("Неверный облачный пароль") || msg.contains("Введите пароль") {
            secondaryTGNotice = msg
            secondaryTGState = previousState
        } else {
            secondaryTGState = result
            if result.isConnected {
                startTelegramAgent()
            }
        }
    }

    public func cancelSecondaryTelegramAuth() {
        secondaryTGNotice = nil
        secondaryTGState = .disconnected
    }

    public func disconnectSecondaryTelegram() async {
        stopTelegramAgent()
        secondaryTGNotice = nil
        let hashValue = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash)
        await telegramManager.disconnectAsync(
            apiID: config.secondaryTelegram.apiID,
            apiHash: hashValue,
            sessionName: config.secondaryTelegram.sessionDirectoryName
        )
        secondaryTGState = .disconnected
    }

    // MARK: - Live Telegram Agent Daemon (Online Presence + AI Replies + VM Execution)

    public func startTelegramAgent() {
        guard secondaryTGState.isConnected else {
            telegramAgentState = .error("Сначала подключите вторичный аккаунт Telegram.")
            return
        }
        guard let apiHash = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash),
              !apiHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            telegramAgentState = .error("Отсутствует API Hash вторичного аккаунта в macOS Keychain.")
            return
        }
        saveConfig()
        do {
            try telegramDaemon.start(
                apiID: config.secondaryTelegram.apiID,
                apiHash: apiHash,
                sessionName: config.secondaryTelegram.sessionDirectoryName,
                ownerUsernameOrID: config.secondaryTelegram.ownerUsernameOrID,
                callConfig: buildDaemonCallConfig()
            )
            statusBanner = "Telegram-агент запускается и выходит в сеть..."
        } catch {
            telegramAgentState = .error(error.localizedDescription)
            statusBanner = "Не удалось запустить Telegram-агента: \(error.localizedDescription)"
        }
    }

    public func stopTelegramAgent() {
        telegramDaemon.stop()
        telegramCallState = .idle
        telegramAgentState = .stopped
    }

    public func initiateCallToOwner(chatID: String? = nil, purpose: String = "Проверка связи и разговор с владельцем") async {
        guard telegramAgentState.isRunning else {
            statusBanner = "Сначала запустите Telegram-агента (в сети)."
            return
        }
        let instructions = buildVoiceCallInstructions(chatID: chatID, purpose: purpose)
        do {
            try await telegramDaemon.startCall(chatID: chatID, purpose: purpose, instructions: instructions)
            statusBanner = "Звонок владельцу в Telegram запущен"
        } catch {
            statusBanner = "Не удалось позвонить: \(error.localizedDescription)"
        }
    }

    public func endActiveTelegramCall() async {
        do {
            try await telegramDaemon.endCall()
            telegramCallState = .idle
            statusBanner = "Звонок завершён"
        } catch {
            statusBanner = "Ошибка завершения звонка: \(error.localizedDescription)"
        }
    }

    private func buildDaemonCallConfig(chatID: String? = nil) -> TelegramDaemonCallConfig {
        let realtimeKey = try? secretStore.loadSecret(for: .realtimeVoiceAPIKey)
        return TelegramDaemonCallConfig(
            allowIncomingCalls: config.secondaryTelegram.allowIncomingCalls,
            allowOutgoingCalls: config.secondaryTelegram.allowOutgoingCalls,
            realtimeEnabled: config.realtimeVoice.enabled,
            realtimeProvider: config.realtimeVoice.provider.rawValue,
            realtimeEndpointURL: config.realtimeVoice.endpointURL,
            realtimeModel: config.realtimeVoice.model,
            realtimeVoice: config.realtimeVoice.voice,
            realtimeAPIKey: realtimeKey,
            baseInstructions: buildVoiceCallInstructions(chatID: chatID, purpose: nil)
        )
    }

    private func syncTelegramCallConfig(chatID: String? = nil) {
        guard telegramDaemon.isAlive else { return }
        let callCfg = buildDaemonCallConfig(chatID: chatID)
        Task {
            await telegramDaemon.updateCallConfig(callCfg)
        }
    }

    private func buildVoiceCallInstructions(chatID: String?, purpose: String?) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let now = formatter.string(from: Date())

        var parts: [String] = [
            "Ты OpenBot — персональный ИИ-агент пользователя, сейчас разговариваешь с ним голосом по звонку в Telegram.",
            "Текущее локальное время: \(now).",
            "Говори естественно, живо, коротко и по делу на русском языке (без маркдауна, списков и зачитывания символов).",
            """
            У тебя есть встроенные инструменты во время звонка:
            1) `end_call(reason)` — завершить и сбросить звонок. Вызывай после короткого прощания, когда разговор окончен или пользователь попросил положить трубку («пока», «всё, спасибо», «отключайся», «сбрасывай»).
            2) `save_to_memory(title, content, tags)` — сохранить важный факт, договорённость или заметку в долгосрочную память (Obsidian Vault).
            3) `handoff_to_agent(summary, user_answer, action_required, notify_in_chat)` — сразу передать ответ пользователя, решение или задачу основному агенту OpenBot (у которого есть доступ к Mac пользователя с проверкой безопасности, Linux VM, памяти и чату Telegram). Если ты звонил с вопросом и получил ответ пользователя, ОБЯЗАТЕЛЬНО вызови `handoff_to_agent`, чтобы основной агент сразу всё понял и продолжил работу.
            4) `send_chat_message(text)` — отправить короткое сообщение прямо в текстовый чат Telegram во время звонка.
            """
        ]

        if let purpose, !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("Цель этого звонка: \(purpose)")
        }

        if config.memoryVaultPlugin.enabled && !memoryGraph.notes.isEmpty {
            let recentTitles = memoryGraph.notes.prefix(8).map(\.title).joined(separator: ", ")
            parts.append("В твоей долгосрочной памяти есть заметки: \(recentTitles).")
        }

        let recentHistory: [ChatMessage]?
        if let chatID, let h = telegramChatHistories[chatID], !h.isEmpty {
            recentHistory = h
        } else {
            recentHistory = telegramChatHistories.values.first(where: { !$0.isEmpty })
        }

        if let recentHistory, !recentHistory.isEmpty {
            let snippet = recentHistory.suffix(8).map { msg in
                let who = msg.role == "user" ? "Пользователь" : "Агент"
                return "\(who): \(String(msg.content.prefix(240)))"
            }.joined(separator: "\n")
            parts.append("Недавний контекст переписки в Telegram (учитывай имя и договорённости из него):\n\(snippet)")
        }

        return parts.joined(separator: "\n\n")
    }

    private func handleTelegramCallEnded(_ summary: TelegramCallSummary) {
        let transcript = summary.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty, !summary.chatID.isEmpty, summary.chatID != "0" else { return }
        var history = telegramChatHistories[summary.chatID] ?? []
        let dir = summary.isOutgoing ? "Исходящий" : "Входящий"
        history.append(ChatMessage(
            role: "assistant",
            content: "[\(dir) голосовой звонок в Telegram, длительность \(summary.durationSeconds)с, завершение: \(summary.reason)]\n\(transcript)"
        ))
        if history.count > 16 {
            history = Array(history.suffix(16))
        }
        telegramChatHistories[summary.chatID] = history
        syncTelegramCallConfig(chatID: summary.chatID)
    }

    private func handleTelegramCallToolAction(_ action: TelegramCallToolAction) async {
        let chatID = action.chatID
        switch action.toolName {
        case "save_to_memory":
            let title = (action.arguments["title"] ?? "Заметка из звонка").trimmingCharacters(in: .whitespacesAndNewlines)
            let content = (action.arguments["content"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { return }
            if config.memoryVaultPlugin.enabled {
                let mergedTags = Array(Set(action.tags + ["звонок", "voice"]))
                _ = try? memoryPlugin.saveNote(
                    title: title.isEmpty ? "Заметка из звонка" : title,
                    folder: "Звонки",
                    body: content,
                    tags: mergedTags,
                    links: [],
                    inVaultAt: config.memoryVaultPlugin.vaultPath
                )
                reloadMemoryVault()
            }
            if !chatID.isEmpty && chatID != "0" {
                var history = telegramChatHistories[chatID] ?? []
                history.append(ChatMessage(
                    role: "assistant",
                    content: "[Сохранено в память во время звонка: «\(title)»]\n\(content)"
                ))
                if history.count > 16 { history = Array(history.suffix(16)) }
                telegramChatHistories[chatID] = history
                syncTelegramCallConfig(chatID: chatID)
            }

        case "send_chat_message":
            let text = (action.arguments["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !chatID.isEmpty, chatID != "0" else { return }
            var history = telegramChatHistories[chatID] ?? []
            history.append(ChatMessage(role: "assistant", content: text))
            if history.count > 16 { history = Array(history.suffix(16)) }
            telegramChatHistories[chatID] = history
            syncTelegramCallConfig(chatID: chatID)

        case "handoff_to_agent":
            let summary = (action.arguments["summary"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let userAnswer = (action.arguments["user_answer"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let actionRequired = (action.arguments["action_required"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !chatID.isEmpty, chatID != "0" else { return }

            let handoffMessage = """
            [ПЕРЕДАЧА ИЗ ГОЛОСОВОГО ЗВОНКА В TELEGRAM]
            Резюме звонка: \(summary)
            Ответ / решение пользователя: \(userAnswer)
            Требуемое действие: \(actionRequired.isEmpty ? "Только зафиксировать в контексте и кратко подтвердить, если нужно." : actionRequired)
            """

            if !actionRequired.isEmpty || action.notifyInChat {
                await executeMainAgentTurn(chatID: chatID, userMessage: handoffMessage, allowOutgoingCall: false)
            } else {
                var history = telegramChatHistories[chatID] ?? []
                history.append(ChatMessage(role: "user", content: handoffMessage))
                if history.count > 16 { history = Array(history.suffix(16)) }
                telegramChatHistories[chatID] = history
                syncTelegramCallConfig(chatID: chatID)
            }

        default:
            break
        }
    }

    private func executeMainAgentTurn(
        chatID: String,
        userMessage: String,
        allowOutgoingCall: Bool,
        extraSkillIDs: [String] = []
    ) async {
        let aiKey = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        if config.ai.provider != .ollama && (aiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Я на связи, но в OpenBot не задан API-ключ AI (\(config.ai.provider.displayName)). Добавьте его во вкладке «AI и Звонки»."
            )
            return
        }

        appendChatHistory(chatID: chatID, role: "user", content: userMessage)

        let vmAvailable = vmState.isActive && config.agentVMPlugin.enabled && config.agentVMPlugin.capabilities.allowShellExecution
        let systemPrompt = buildAgentSystemPrompt(vmAvailable: vmAvailable, chatID: chatID, extraSkillIDs: extraSkillIDs)
        let workingMessages: [ChatMessage] = [ChatMessage(role: "system", content: systemPrompt)] + (telegramChatHistories[chatID] ?? [])

        await runAgentLoop(
            chatID: chatID,
            workingMessages: workingMessages,
            allowOutgoingCall: allowOutgoingCall,
            vmAvailable: vmAvailable,
            initialReporter: nil,
            emptyFallbackReply: "Готово.",
            errorPrefix: "Ошибка AI-ответа"
        )
    }

    private func handleIncomingTelegramMessage(_ msg: IncomingTelegramMessage) async {
        var userText = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Служебные slash-команды чата (`/help`, `/new`, `/clear`, `/skills`, `/use`, `/status`, `/model`, `/<skill-id>` и др.)
        if !msg.isVoice,
           let parsedCommand = ChatCommandRouter.parse(
               userText,
               availableSkills: config.skillsPlugin.enabled ? skills : []
           ) {
            await handleTelegramChatCommand(parsedCommand, chatID: msg.chatID)
            return
        }

        // Если пришло голосовое и локальный STT готов — расшифровываем его и явно помечаем, что это голосовое
        var sttFailureReason: String?
        if msg.isVoice {
            if let mediaPath = msg.mediaPath,
               config.localVoiceSTTPlugin.enabled,
               config.localVoiceSTTPlugin.autoTranscribeTelegramVoice,
               sttEnvironment.isReadyToTranscribe {
                do {
                    let transcript = try await localSTTPlugin.transcribeAudio(
                        at: URL(fileURLWithPath: mediaPath),
                        config: config.localVoiceSTTPlugin
                    )
                    let decoded = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !decoded.isEmpty {
                        let voiceLine = "[Голосовое сообщение пользователя, расшифровано локальным STT]: \(decoded)"
                        userText = userText.isEmpty ? voiceLine : "\(userText)\n\(voiceLine)"
                    } else {
                        sttFailureReason = "Локальный STT не распознал речь в голосовом сообщении (тишина или неразборчивый звук)."
                    }
                } catch {
                    sttFailureReason = "Ошибка локального STT: \(error.localizedDescription)"
                }
            } else {
                sttFailureReason = "Локальный STT ещё не установлен или выключен в разделе «Голосовые (STT)»."
            }
        }

        if userText.isEmpty {
            _ = try? await telegramDaemon.sendMessage(
                chatID: msg.chatID,
                text: sttFailureReason ?? "Получил голосовое, но не удалось его расшифровать."
            )
            return
        }

        // Проверяем, не ждёт ли этот чат подтверждения команды на Mac пользователя
        if let pending = pendingHostCommands[msg.chatID] {
            let isExpired = Date().timeIntervalSince(pending.createdAt) > 300
            if isExpired {
                pendingHostCommands.removeValue(forKey: msg.chatID)
            } else {
                switch HostCommandApprovalParser.parse(userText) {
                case .approve:
                    pendingHostCommands.removeValue(forKey: msg.chatID)
                    let rep = TelegramLiveProgressReporter(transport: telegramDaemon, maxVisibleCommands: 3)
                    _ = try? await rep.beginTask(
                        chatID: msg.chatID,
                        ackText: "Подтверждено — выполняю на Mac...",
                        initialPhase: .runningCommand,
                        detail: "macOS"
                    )
                    let cmdEntryID = try? await rep.recordCommand(pending.command, state: .running, phase: .runningCommand)
                    let result = await hostCommandExecutor.executeApprovedCommand(
                        pending.command,
                        assessment: pending.assessment
                    )
                    if let cmdEntryID {
                        try? await rep.updateCommand(
                            id: cmdEntryID,
                            state: (result.executed && result.exitCode == 0) ? .succeeded : .failed
                        )
                    }
                    let combinedOutput = formatHostCommandResult(result)
                    var continuedMessages = pending.workingMessages
                    continuedMessages.append(ChatMessage(role: "assistant", content: pending.assistantReply))
                    continuedMessages.append(ChatMessage(role: "user", content: combinedOutput))
                    let vmAvailable = vmState.isActive && config.agentVMPlugin.enabled && config.agentVMPlugin.capabilities.allowShellExecution
                    await runAgentLoop(
                        chatID: msg.chatID,
                        workingMessages: continuedMessages,
                        allowOutgoingCall: pending.allowOutgoingCall,
                        vmAvailable: vmAvailable,
                        initialReporter: rep,
                        emptyFallbackReply: result.exitCode == 0 ? "Готово, команда выполнена на Mac." : "Команда завершилась с кодом \(result.exitCode).",
                        errorPrefix: "Ошибка AI-ответа"
                    )
                    return

                case .reject:
                    pendingHostCommands.removeValue(forKey: msg.chatID)
                    let cancelText = "Команда на Mac отменена."
                    _ = try? await telegramDaemon.sendMessage(chatID: msg.chatID, text: cancelText)
                    appendChatHistory(chatID: msg.chatID, role: "user", content: userText)
                    appendChatHistory(chatID: msg.chatID, role: "assistant", content: "Команда `\(pending.command)` отменена пользователем.")
                    syncTelegramCallConfig(chatID: msg.chatID)
                    return

                case .unrelated:
                    pendingHostCommands.removeValue(forKey: msg.chatID)
                }
            }
        }

        let aiKey = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        if config.ai.provider != .ollama && (aiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            _ = try? await telegramDaemon.sendMessage(
                chatID: msg.chatID,
                text: "Я на связи, но в OpenBot не задан API-ключ AI (\(config.ai.provider.displayName)). Добавьте его во вкладке «AI и Звонки»."
            )
            return
        }

        await telegramDaemon.sendTyping(chatID: msg.chatID)

        appendChatHistory(chatID: msg.chatID, role: "user", content: userText)

        let vmAvailable = vmState.isActive && config.agentVMPlugin.enabled && config.agentVMPlugin.capabilities.allowShellExecution
        let systemPrompt = buildAgentSystemPrompt(vmAvailable: vmAvailable, chatID: msg.chatID)
        let workingMessages: [ChatMessage] = [ChatMessage(role: "system", content: systemPrompt)] + (telegramChatHistories[msg.chatID] ?? [])

        await runAgentLoop(
            chatID: msg.chatID,
            workingMessages: workingMessages,
            allowOutgoingCall: true,
            vmAvailable: vmAvailable,
            initialReporter: nil,
            emptyFallbackReply: "Готово.",
            errorPrefix: "Ошибка AI-ответа"
        )
    }

    private func appendChatHistory(chatID: String, role: String, content: String) {
        var history = telegramChatHistories[chatID] ?? []
        history.append(ChatMessage(role: role, content: content))
        if history.count > 16 {
            history = Array(history.suffix(16))
        }
        telegramChatHistories[chatID] = history
    }

    private func formatHostCommandResult(_ result: HostCommandExecutionResult) -> String {
        """
        [HOST_RESULT exit_code=\(result.exitCode) executed=\(result.executed) risk=\(result.riskAssessment.level.rawValue)]
        STDOUT:
        \(String(result.stdout.prefix(3500)))
        STDERR:
        \(String(result.stderr.prefix(1500)))
        """
    }

    private func runAgentLoop(
        chatID: String,
        workingMessages initialMessages: [ChatMessage],
        allowOutgoingCall: Bool,
        vmAvailable: Bool,
        initialReporter: TelegramLiveProgressReporter?,
        emptyFallbackReply: String,
        errorPrefix: String
    ) async {
        let aiKey = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        let decisionKey = try? secretStore.loadSecret(for: .decisionModelAPIKey)
        var workingMessages = initialMessages
        var reporter = initialReporter

        do {
            for step in 0..<5 {
                await telegramDaemon.sendTyping(chatID: chatID)
                let reply = try await openRouterClient.completeChat(
                    config: config.ai,
                    apiKey: aiKey,
                    messages: workingMessages,
                    maxTokens: 1200
                )

                // 1. Исходящий голосовой звонок в Telegram
                if allowOutgoingCall, let callPurpose = extractCallOwnerPurpose(from: reply) {
                    let textOutsideTag = stripBlock(named: "CALL_OWNER", from: reply)
                    let ackMessage = textOutsideTag.isEmpty ? "Набираю тебя в Telegram..." : textOutsideTag
                    if let reporter {
                        _ = try? await reporter.finishTask(finalReply: ackMessage)
                    } else {
                        _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: ackMessage)
                    }
                    appendChatHistory(chatID: chatID, role: "assistant", content: ackMessage)
                    syncTelegramCallConfig(chatID: chatID)

                    let callInstructions = buildVoiceCallInstructions(chatID: chatID, purpose: callPurpose)
                    do {
                        try await telegramDaemon.startCall(
                            chatID: chatID,
                            purpose: callPurpose,
                            instructions: callInstructions
                        )
                    } catch {
                        _ = try? await telegramDaemon.sendMessage(
                            chatID: chatID,
                            text: "Не удалось дозвониться в Telegram: \(error.localizedDescription)"
                        )
                    }
                    return
                }

                // 2. Выполнение команды на Mac пользователя с обязательной проверкой безопасности
                if let hostCommand = extractHostExecCommand(from: reply), step < 4 {
                    let assessment = await hostCommandExecutor.evaluate(
                        command: hostCommand,
                        securityConfig: config.security,
                        aiConfig: config.ai,
                        apiKey: aiKey,
                        decisionConfig: config.decisionModel,
                        decisionAPIKey: decisionKey
                    )

                    if assessment.verdict == .block || assessment.level == .critical {
                        let blockedOutput = """
                        [HOST_BLOCKED risk=\(assessment.level.rawValue) verdict=\(assessment.verdict.rawValue)]
                        Команда заблокирована встроенным модулем безопасности: \(assessment.summary)
                        """
                        workingMessages.append(ChatMessage(role: "assistant", content: reply))
                        workingMessages.append(ChatMessage(role: "user", content: blockedOutput))
                        continue
                    }

                    if assessment.requiresConfirmation
                        || assessment.verdict == .requireConfirmation
                        || assessment.verdict == .handoverToHuman {
                        pendingHostCommands[chatID] = PendingHostCommand(
                            command: hostCommand,
                            assessment: assessment,
                            assistantReply: reply,
                            workingMessages: workingMessages,
                            allowOutgoingCall: allowOutgoingCall,
                            createdAt: Date()
                        )
                        let confirmPrompt = """
                        🛡 Проверка безопасности (Mac)
                        Команда: `\(hostCommand)`
                        Оценка: \(assessment.level.displayName) · \(assessment.verdict.displayName)
                        Причина: \(assessment.summary)

                        Ответь «да» чтобы выполнить, или «нет» чтобы отменить.
                        """
                        if let reporter {
                            _ = try await reporter.finishTask(finalReply: confirmPrompt)
                        } else {
                            _ = try await telegramDaemon.sendMessage(chatID: chatID, text: confirmPrompt)
                        }
                        appendChatHistory(chatID: chatID, role: "assistant", content: confirmPrompt)
                        syncTelegramCallConfig(chatID: chatID)
                        return
                    }

                    if reporter == nil {
                        let rep = TelegramLiveProgressReporter(transport: telegramDaemon, maxVisibleCommands: 3)
                        _ = try? await rep.beginTask(
                            chatID: chatID,
                            ackText: "Принял, выполняю на Mac...",
                            initialPhase: .runningCommand,
                            detail: "macOS"
                        )
                        reporter = rep
                    }

                    let cmdEntryID = try? await reporter?.recordCommand(hostCommand, state: .running, phase: .runningCommand)
                    let result = await hostCommandExecutor.executeApprovedCommand(
                        hostCommand,
                        assessment: assessment
                    )
                    if let cmdEntryID {
                        try? await reporter?.updateCommand(
                            id: cmdEntryID,
                            state: (result.executed && result.exitCode == 0) ? .succeeded : .failed
                        )
                    }

                    workingMessages.append(ChatMessage(role: "assistant", content: reply))
                    workingMessages.append(ChatMessage(role: "user", content: formatHostCommandResult(result)))
                    continue
                }

                // 3. Выполнение команды в изолированной Linux VM
                if vmAvailable, let vmCommand = extractVMExecCommand(from: reply), step < 4 {
                    if reporter == nil {
                        let rep = TelegramLiveProgressReporter(transport: telegramDaemon, maxVisibleCommands: 3)
                        _ = try? await rep.beginTask(
                            chatID: chatID,
                            ackText: "Принял, выполняю в Linux VM...",
                            initialPhase: .workingInVM,
                            detail: "Запускаю команду"
                        )
                        reporter = rep
                    }

                    let cmdEntryID = try? await reporter?.recordCommand(vmCommand, state: .running, phase: .workingInVM)
                    let result = await agentVMPlugin.executeCommandInVM(
                        vmCommand,
                        config: config.agentVMPlugin,
                        securityConfig: config.security,
                        riskEvaluator: riskEvaluator
                    )
                    vmSerialLogs = agentVMPlugin.readSerialLogs()
                    if let cmdEntryID {
                        try? await reporter?.updateCommand(
                            id: cmdEntryID,
                            state: (result.executed && result.exitCode == 0) ? .succeeded : .failed
                        )
                    }

                    let combinedOutput = """
                    [VM_RESULT exit_code=\(result.exitCode) executed=\(result.executed)]
                    STDOUT:
                    \(String(result.stdout.prefix(3500)))
                    STDERR:
                    \(String(result.stderr.prefix(1500)))
                    """
                    workingMessages.append(ChatMessage(role: "assistant", content: reply))
                    workingMessages.append(ChatMessage(role: "user", content: combinedOutput))
                    continue
                }

                // 4. Загрузка полных инструкций скилла по запросу агента (progressive disclosure)
                if config.skillsPlugin.enabled, let requestedSkillID = extractBlock(named: "SKILL_READ", from: reply), step < 4 {
                    let normalizedID = requestedSkillID.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
                    if let skill = skills.first(where: { $0.isEnabled && $0.id.lowercased() == normalizedID }) {
                        let skillPayload = """
                        [SKILL_CONTENT id=\(skill.id) name="\(skill.name)"]
                        \(skill.instructions)
                        """
                        workingMessages.append(ChatMessage(role: "assistant", content: reply))
                        workingMessages.append(ChatMessage(role: "user", content: skillPayload))
                    } else {
                        workingMessages.append(ChatMessage(role: "assistant", content: reply))
                        workingMessages.append(ChatMessage(role: "user", content: "[SKILL_NOT_FOUND id=\(normalizedID)] Скилл не найден или выключен."))
                    }
                    continue
                }

                // 5. Создание нового скилла самим агентом по просьбе пользователя
                if config.skillsPlugin.enabled,
                   config.skillsPlugin.allowAgentSelfCreateSkills,
                   let rawSkillSpec = extractBlock(named: "SKILL_CREATE", from: reply),
                   step < 4 {
                    let resultFeedback: String
                    do {
                        let preferredSlug = extractSlugHint(fromSkillSpec: rawSkillSpec)
                        let created = try skillManager.installFromRawMarkdown(
                            rawSkillSpec,
                            preferredSlug: preferredSlug,
                            source: .agentCreated,
                            overwrite: true,
                            inDirectory: config.skillsPlugin.skillsDirectoryPath
                        )
                        reloadSkills()
                        selectedSkillID = created.id
                        skillsStatusMessage = "Агент создал скилл «\(created.name)» (/\(created.id))"
                        resultFeedback = "[SKILL_CREATED id=\(created.id) name=\"\(created.name)\" command=\"/\(created.id)\"] Скилл успешно создан и установлен в \(created.skillFilePath)."
                    } catch {
                        resultFeedback = "[SKILL_CREATE_ERROR] Не удалось создать скилл: \(error.localizedDescription)"
                    }
                    workingMessages.append(ChatMessage(role: "assistant", content: reply))
                    workingMessages.append(ChatMessage(role: "user", content: resultFeedback))
                    continue
                }

                var cleaned = stripBlock(named: "CALL_OWNER", from: reply)
                cleaned = stripBlock(named: "HOST_EXEC", from: cleaned)
                cleaned = stripBlock(named: "VM_EXEC", from: cleaned)
                cleaned = stripBlock(named: "SKILL_READ", from: cleaned)
                cleaned = stripBlock(named: "SKILL_CREATE", from: cleaned)
                let finalText = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                let safeReply = finalText.isEmpty ? emptyFallbackReply : finalText

                if let reporter {
                    _ = try await reporter.finishTask(finalReply: safeReply)
                } else {
                    _ = try await telegramDaemon.sendMessage(chatID: chatID, text: safeReply)
                }

                appendChatHistory(chatID: chatID, role: "assistant", content: safeReply)
                syncTelegramCallConfig(chatID: chatID)
                return
            }
        } catch {
            if let reporter {
                _ = try? await reporter.failTask(errorText: error.localizedDescription)
            } else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "\(errorPrefix): \(error.localizedDescription)"
                )
            }
        }
    }

    private func buildAgentSystemPrompt(
        vmAvailable: Bool,
        chatID: String? = nil,
        extraSkillIDs: [String] = []
    ) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let now = formatter.string(from: Date())

        var parts: [String] = [
            "Ты OpenBot — персональный ИИ-агент пользователя на macOS, общающийся через собственный Telegram-аккаунт.",
            "Текущее локальное время: \(now).",
            "Отвечай естественно, кратко и по делу на языке собеседника (обычно на русском). Не используй лишнюю воду."
        ]

        // Возможность слышать голосовые сообщения (Parakeet / MLX STT)
        if config.localVoiceSTTPlugin.enabled && sttEnvironment.isReadyToTranscribe {
            parts.append("""
            Входящие голосовые сообщения пользователя из Telegram автоматически расшифровываются локальным STT (Parakeet/MLX) и приходят тебе с пометкой `[Голосовое сообщение пользователя, расшифровано локальным STT]: ...`.
            Всегда воспринимай такие сообщения как настоящие голосовые, которые ты услышал и понял — никогда не говори, что голосового не было.
            """)
        }

        // Возможность совершать и принимать голосовые звонки в Telegram (PyTgCalls + Realtime Voice)
        let realtimeReady = realtimeValidation.isReady
        if config.secondaryTelegram.allowOutgoingCalls && realtimeReady {
            parts.append("""
            У тебя ЕСТЬ встроенная возможность совершать и принимать реальные голосовые звонки в Telegram (VoIP + \(config.realtimeVoice.provider.displayName), голос \(config.realtimeVoice.voice)).
            - Когда пользователь просит позвонить ему («позвони», «набери», «перезвони») ИЛИ когда нужно срочно передать важную информацию голосом, выведи блок:
            [[CALL_OWNER]]
            <краткая цель звонка и что именно нужно сказать пользователю>
            [[/CALL_OWNER]]
            - Система сразу наберёт пользователя в Telegram и соединит тебя с ним голосом.
            - Никогда не говори, что ты не умеешь звонить или что для звонков нужен Twilio.
            """)
        } else if config.secondaryTelegram.allowOutgoingCalls {
            parts.append("""
            Голосовые звонки в Telegram встроены в OpenBot, но сейчас голосовой модуль не готов: \(realtimeValidation.summary)
            Если пользователь просит позвонить — честно скажи, что звонки встроены в OpenBot, но нужно включить Realtime Voice и добавить API-ключ во вкладке «AI и Звонки».
            """)
        }

        if config.secondaryTelegram.allowIncomingCalls {
            parts.append("Когда пользователь сам звонит тебе в Telegram, ты автоматически поднимаешь трубку и общаешься с ним голосом.")
        }

        // Доступ к выполнению команд напрямую на Mac пользователя с проверкой безопасности
        parts.append("""
        У тебя ЕСТЬ доступ к выполнению команд напрямую на Mac пользователя (macOS) через встроенный модуль проверки рисков (CommandRiskEvaluator / Decision Guard).
        - Используй [[HOST_EXEC]], когда пользователь просит что-то сделать на его Mac: открыть сайт или приложение (`open https://youtube.com`, `open -a Safari`), найти или проверить файлы на Mac, выполнить локальную утилиту, управлять системой macOS и т.п.
        - Когда нужно выполнить команду на Mac, выведи ТОЛЬКО блок:
        [[HOST_EXEC]]
        <zsh-команда для macOS>
        [[/HOST_EXEC]]
        - Перед запуском OpenBot автоматически проверит команду на безопасность и при необходимости сам запросит подтверждение у пользователя в этом чате.
        - Никогда не говори, что у тебя нет доступа к Mac пользователя или что у тебя есть только облачная Linux-машина — ты запущен локально прямо на Mac пользователя.
        - После получения [HOST_RESULT] или [HOST_BLOCKED] дай пользователю короткий и понятный итоговый ответ.
        """)

        if vmAvailable {
            parts.append("""
            Также у тебя есть доступ к изолированной локальной Ubuntu Linux VM (/workspace) для автономных задач, скриптов и экспериментов.
            Если задачу лучше выполнить в изолированной Linux VM, выведи ТОЛЬКО блок:
            [[VM_EXEC]]
            <bash-команда>
            [[/VM_EXEC]]
            После получения [VM_RESULT] дай пользователю понятный итоговый ответ. Если команда не нужна — отвечай сразу обычным текстом.
            """)
        }

        if config.memoryVaultPlugin.enabled && !memoryGraph.notes.isEmpty {
            let recentTitles = memoryGraph.notes.prefix(8).map(\.title).joined(separator: ", ")
            parts.append("В твоей долгосрочной памяти (Obsidian Vault) сейчас есть заметки: \(recentTitles).")
        }

        if config.skillsPlugin.enabled {
            let sessionPinned = chatID.flatMap { activeChatSkills[$0] } ?? []
            let combinedActive = Array(Set(sessionPinned + extraSkillIDs))
            let skillsSection = SkillManager.buildSkillsPromptSection(
                allSkills: skills,
                sessionActiveSkillIDs: combinedActive,
                allowAgentSelfCreate: config.skillsPlugin.allowAgentSelfCreateSkills
            )
            if !skillsSection.isEmpty {
                parts.append(skillsSection)
            }
        }

        return parts.joined(separator: "\n")
    }

    private func extractBlock(named tag: String, from text: String) -> String? {
        guard let startRange = text.range(of: "[[\(tag)]]"),
              let endRange = text.range(of: "[[/\(tag)]]", range: startRange.upperBound..<text.endIndex) else {
            return nil
        }
        let body = String(text[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    private func extractSlugHint(fromSkillSpec raw: String) -> String? {
        for line in raw.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("slug:") {
                let value = String(trimmed.dropFirst(5))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    private func extractCallOwnerPurpose(from text: String) -> String? {
        guard let startRange = text.range(of: "[[CALL_OWNER]]"),
              let endRange = text.range(of: "[[/CALL_OWNER]]", range: startRange.upperBound..<text.endIndex) else {
            return nil
        }
        let purpose = String(text[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return purpose.isEmpty ? "Поговорить с пользователем" : purpose
    }

    private func stripBlock(named tag: String, from text: String) -> String {
        guard let startRange = text.range(of: "[[\(tag)]]"),
              let endRange = text.range(of: "[[/\(tag)]]", range: startRange.upperBound..<text.endIndex) else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var copy = text
        copy.removeSubrange(startRange.lowerBound..<endRange.upperBound)
        return copy.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractHostExecCommand(from text: String) -> String? {
        guard let startRange = text.range(of: "[[HOST_EXEC]]"),
              let endRange = text.range(of: "[[/HOST_EXEC]]", range: startRange.upperBound..<text.endIndex) else {
            return nil
        }
        let cmd = String(text[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cmd.isEmpty ? nil : cmd
    }

    private func extractVMExecCommand(from text: String) -> String? {
        guard let startRange = text.range(of: "[[VM_EXEC]]"),
              let endRange = text.range(of: "[[/VM_EXEC]]", range: startRange.upperBound..<text.endIndex) else {
            return nil
        }
        let cmd = String(text[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cmd.isEmpty ? nil : cmd
    }

    public func startPrimaryTelegramAuth(forceSMS: Bool = false) async {
        config.primaryTelegramPlugin.phoneNumber = telegramManager.normalizePhoneNumber(config.primaryTelegramPlugin.phoneNumber)
        saveConfig()
        primaryTGNotice = nil
        guard config.primaryTelegramPlugin.enabled else {
            primaryTGState = .disconnected
            return
        }
        primaryTGState = .connecting("Подготовка MTProto и отправка кода...")
        let hashValue = try? secretStore.loadSecret(for: .primaryTelegramAPIHash)
        let result = await telegramManager.sendAuthCode(
            role: .primaryContextPlugin,
            apiID: config.primaryTelegramPlugin.apiID,
            apiHash: hashValue,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber,
            otherAccountPhone: config.secondaryTelegram.phoneNumber,
            sessionName: config.primaryTelegramPlugin.sessionDirectoryName,
            forceSMS: forceSMS
        ) { [weak self] progress in
            Task { @MainActor in
                self?.primaryTGState = .connecting(progress)
            }
        }
        primaryTGState = result
    }

    public func submitPrimaryTelegramCode(_ code: String) async {
        let previousState = primaryTGState
        guard case .awaitingCode(_, let phoneCodeHash, _, _) = previousState else { return }
        primaryTGNotice = nil
        primaryTGState = .connecting("Проверка кода в Telegram...")

        let hashValue = try? secretStore.loadSecret(for: .primaryTelegramAPIHash)
        let result = await telegramManager.confirmAuthCode(
            code,
            role: .primaryContextPlugin,
            apiID: config.primaryTelegramPlugin.apiID,
            apiHash: hashValue,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber,
            phoneCodeHash: phoneCodeHash,
            sessionName: config.primaryTelegramPlugin.sessionDirectoryName
        )

        if case .error(let msg) = result, msg.contains("Неверный код") || msg.contains("4–8 цифр") {
            primaryTGNotice = msg
            primaryTGState = previousState
        } else {
            primaryTGState = result
        }
    }

    public func submitPrimaryTelegram2FA(_ password: String) async {
        let previousState = primaryTGState
        primaryTGNotice = nil
        primaryTGState = .connecting("Проверка облачного пароля 2FA...")

        let hashValue = try? secretStore.loadSecret(for: .primaryTelegramAPIHash)
        let result = await telegramManager.confirmTwoFactorPassword(
            password,
            role: .primaryContextPlugin,
            apiID: config.primaryTelegramPlugin.apiID,
            apiHash: hashValue,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber,
            sessionName: config.primaryTelegramPlugin.sessionDirectoryName
        )

        if case .error(let msg) = result, msg.contains("Неверный облачный пароль") || msg.contains("Введите пароль") {
            primaryTGNotice = msg
            primaryTGState = previousState
        } else {
            primaryTGState = result
        }
    }

    public func cancelPrimaryTelegramAuth() {
        primaryTGNotice = nil
        primaryTGState = .disconnected
    }

    public func disconnectPrimaryTelegram() async {
        primaryTGNotice = nil
        let hashValue = try? secretStore.loadSecret(for: .primaryTelegramAPIHash)
        await telegramManager.disconnectAsync(
            apiID: config.primaryTelegramPlugin.apiID,
            apiHash: hashValue,
            sessionName: config.primaryTelegramPlugin.sessionDirectoryName
        )
        primaryTGState = .disconnected
    }

    /// Демонстрация живого статуса задачи в Telegram (подтверждение → редактируемое сообщение с последними 3 командами → автоудаление → итог).
    public func runTelegramLiveProgressDemo() async {
        guard !isSimulatingTelegramTask else { return }
        isSimulatingTelegramTask = true
        defer { isSimulatingTelegramTask = false }

        let transport = InMemoryTelegramTransport()
        let reporter = TelegramLiveProgressReporter(transport: transport, maxVisibleCommands: 3)

        func syncMessages() async {
            liveProgressMessages = await transport.visibleMessages()
        }

        do {
            _ = try await reporter.beginTask(
                chatID: "owner",
                ackText: "Хорошо, пару минут — сделаю и сообщу.",
                initialPhase: .thinking,
                detail: "Разбираю задачу"
            )
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(700))

            let c1 = try await reporter.recordCommand("ls -la /workspace", state: .running, phase: .workingInVM)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(650))
            try await reporter.updateCommand(id: c1, state: .succeeded)
            await syncMessages()

            let c2 = try await reporter.recordCommand("git status --short", state: .running, phase: .workingInVM)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(650))
            try await reporter.updateCommand(id: c2, state: .succeeded)
            await syncMessages()

            let c3 = try await reporter.recordCommand("python3 analyze_logs.py --since 24h", state: .running, phase: .runningCommand)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(700))
            try await reporter.updateCommand(id: c3, state: .succeeded)
            await syncMessages()

            // 4-я команда вытесняет 1-ю — в сообщении всегда ровно последние 3 действия
            let c4 = try await reporter.recordCommand("rg 'ERROR' /workspace/logs/app.log", state: .running, phase: .finalizing)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(700))
            try await reporter.updateCommand(id: c4, state: .succeeded)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(500))

            _ = try await reporter.finishTask(finalReply: "Готово! Проверил логи за 24 часа: критических ошибок нет, отчёт сохранён в /workspace/report.md.")
            await syncMessages()
        } catch {
            statusBanner = "Ошибка симуляции Telegram: \(error.localizedDescription)"
        }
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

    // MARK: - Agent Linux VM (Apple Virtualization.framework · UEFI)

    public func refreshVMReadiness() {
        vmReadiness = agentVMPlugin.inspectReadiness(config: config.agentVMPlugin)
        vmSerialLogs = agentVMPlugin.readSerialLogs()
        if !vmState.isActive && !vmState.isBusy {
            if case .error = vmState {
                // Не затираем последнюю ошибку при обновлении готовности
            } else {
                vmState = vmReadiness.readyToBoot ? .stopped : .notProvisioned
            }
        }
    }

    public func prepareAgentVM() {
        saveConfig()
        do {
            let vaultPath = config.memoryVaultPlugin.enabled ? config.memoryVaultPlugin.vaultPath : nil
            let artifacts = try agentVMPlugin.prepareStorageAndScripts(
                config: config.agentVMPlugin,
                obsidianVaultPath: vaultPath
            )
            vmStatusMessage = "Скрипты, /workspace и cloud-init (cidata.iso) обновлены в \(artifacts.storageDirectory.path)"
            refreshVMReadiness()
        } catch {
            vmState = .error(error.localizedDescription)
            vmStatusMessage = error.localizedDescription
        }
    }

    public func downloadAndInstallUbuntuVM() async {
        guard !vmState.isBusy && !vmState.isRunning else { return }
        saveConfig()
        vmState = .downloadingImage("Подготовка к скачиванию Ubuntu 24.04 LTS ARM64...")
        vmStatusMessage = "Скачивание официального образа Ubuntu 24.04 LTS ARM64..."

        do {
            let vaultPath = config.memoryVaultPlugin.enabled ? config.memoryVaultPlugin.vaultPath : nil
            let artifacts = try await agentVMPlugin.downloadAndProvisionLinuxImage(
                config: config.agentVMPlugin,
                obsidianVaultPath: vaultPath
            ) { [weak self] progress in
                Task { @MainActor in
                    self?.vmState = .downloadingImage(progress)
                    self?.vmStatusMessage = progress
                }
            }
            vmState = .stopped
            vmStatusMessage = "Готово! Образ Ubuntu 24.04 LTS ARM64 (\(config.agentVMPlugin.diskSizeGB) ГБ) и cloud-init установлены в \(artifacts.storageDirectory.path)."
            refreshVMReadiness()
        } catch {
            vmState = .error(error.localizedDescription)
            vmStatusMessage = error.localizedDescription
        }
    }

    /// Полностью переустанавливает Linux VM: останавливает текущую, удаляет старый образ диска и EFI,
    /// заново скачивает Ubuntu 24.04 LTS ARM64 и собирает свежий cloud-init (cidata.iso) с автоустановкой GUI.
    public func reinstallAgentVM() async {
        guard !vmState.isBusy else { return }
        if vmState.isActive {
            await stopAgentVM()
        }
        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.agentVMPlugin.vmStoragePath, isDirectory: true)
        let filesToRemove = [
            "rootfs.img",
            "rootfs.img.new",
            "efi-vars.fd",
            "machine-id.bin",
            "mac-address.txt",
            "cidata.iso",
            "ubuntu-24.04-arm64.qcow2",
            "ubuntu-24.04-arm64.qcow2.part",
            "user-data.yaml",
            "openbot-vm-bootstrap.sh",
            "openbot-vm-agent.py"
        ]
        for file in filesToRemove {
            try? fm.removeItem(at: storageDir.appendingPathComponent(file))
        }
        agentVMPlugin.clearSerialLogs()
        vmSerialLogs = ""
        vmState = .notProvisioned
        refreshVMReadiness()
        await downloadAndInstallUbuntuVM()
    }

    public func startAgentVM() async {
        guard !vmState.isBusy else { return }
        saveConfig()
        vmState = .starting
        vmBootStartedAt = Date()
        vmGuestStatus = .bootingSystem(detail: "Запуск гипервизора Apple Virtualization и UEFI...")
        vmStatusMessage = "Запуск Linux VM..."
        do {
            let vaultPath = config.memoryVaultPlugin.enabled ? config.memoryVaultPlugin.vaultPath : nil
            // Убеждаемся, что cidata.iso и скрипты свежие перед стартом
            if !vmReadiness.cloudInitISOPresent {
                _ = try? agentVMPlugin.prepareStorageAndScripts(
                    config: config.agentVMPlugin,
                    obsidianVaultPath: vaultPath
                )
            }
            try await agentVMPlugin.startVM(config: config.agentVMPlugin, obsidianVaultPath: vaultPath)
            vmState = .running(startedAt: Date())
            vmGuestStatus = .bootingSystem(detail: "Загрузка ядра Linux, сети и vsock-агента...")
            vmSerialLogs = agentVMPlugin.readSerialLogs()
            vmStatusMessage = "Linux VM запущена — выполняется загрузка ОС и графического рабочего стола..."
            startVMReadinessMonitor()
            startVMIdleMonitor()
        } catch {
            vmState = .error(error.localizedDescription)
            vmGuestStatus = .error(error.localizedDescription)
            vmBootStartedAt = nil
            vmStatusMessage = error.localizedDescription
        }
    }

    public func pauseAgentVM(automatic: Bool = false) async {
        guard vmState.isRunning else { return }
        do {
            try await agentVMPlugin.pauseVM()
            stopVMIdleMonitor()
            stopVMReadinessMonitor()
            vmState = .paused(since: Date())
            vmSerialLogs = agentVMPlugin.readSerialLogs()
            vmStatusMessage = automatic
                ? "VM переведена в умный автосон (0% CPU). Проснётся мгновенно по задаче или открытию экрана."
                : "VM на аппаратной паузе (0% CPU). Все окна и вкладки сохранены в памяти."
        } catch {
            vmStatusMessage = error.localizedDescription
        }
    }

    public func resumeAgentVM() async {
        guard vmState.isPaused else { return }
        do {
            try await agentVMPlugin.resumeVM()
            vmState = .running(startedAt: Date())
            vmSerialLogs = agentVMPlugin.readSerialLogs()
            vmStatusMessage = "Linux VM пробуждена"
            startVMIdleMonitor()
            if !vmGuestStatus.isDesktopReady {
                startVMReadinessMonitor()
            }
        } catch {
            vmStatusMessage = error.localizedDescription
        }
    }

    public func installVMDesktop() async {
        guard vmState.isActive, !isInstallingVMDesktop else { return }
        isInstallingVMDesktop = true
        vmGuestStatus = .installingDesktop(detail: "Установка XFCE4, LightDM и браузера Firefox (~1–2 мин)...")
        vmStatusMessage = "Установка оконного рабочего стола (XFCE4 + Firefox + xdotool + SPICE)... (~1–2 мин)"
        startVMReadinessMonitor()
        defer { isInstallingVMDesktop = false }

        do {
            let result = try await agentVMPlugin.installDesktopInRunningVM()
            latestVMCommandResult = result
            vmSerialLogs = agentVMPlugin.readSerialLogs()
            if result.executed && result.exitCode == 0 {
                let freshStatus = await agentVMPlugin.probeGuestReadiness(
                    expectGUI: config.agentVMPlugin.capabilities.enableInteractiveDesktopTakeover
                )
                vmGuestStatus = freshStatus
                vmStatusMessage = "Оконный рабочий стол XFCE4 + Firefox установлен и запущен!"
            } else {
                let errDetail = "Установка рабочего стола завершилась с кодом \(result.exitCode): \(result.stderr.suffix(220))"
                vmGuestStatus = .error(errDetail)
                vmStatusMessage = errDetail
            }
        } catch {
            let errDetail = "Не удалось установить рабочий стол: \(error.localizedDescription)"
            vmGuestStatus = .error(errDetail)
            vmStatusMessage = errDetail
        }
    }

    public func stopAgentVM() async {
        stopVMIdleMonitor()
        stopVMReadinessMonitor()
        vmState = .stopping
        do {
            try await agentVMPlugin.stopVM()
            vmState = .stopped
            vmGuestStatus = .offline
            vmBootStartedAt = nil
            vmSerialLogs = agentVMPlugin.readSerialLogs()
            vmStatusMessage = "Linux VM остановлена"
        } catch {
            vmState = .error(error.localizedDescription)
            vmGuestStatus = .error(error.localizedDescription)
            vmStatusMessage = error.localizedDescription
        }
    }

    public func startVMReadinessMonitor() {
        stopVMReadinessMonitor()
        vmReadinessMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard self.vmState.isRunning else {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }

                let status = await self.agentVMPlugin.probeGuestReadiness(
                    expectGUI: self.config.agentVMPlugin.capabilities.enableInteractiveDesktopTakeover
                )
                guard !Task.isCancelled else { return }

                // Если идёт ручная установка GUI через кнопку — не перезаписываем статус на cliOnly
                if self.isInstallingVMDesktop, case .cliOnly = status {
                    // оставляем .installingDesktop
                } else {
                    self.vmGuestStatus = status
                }

                switch status {
                case .desktopReady(let browser, let toolsInstalling):
                    let browserLabel = browser.map { " · \($0.capitalized)" } ?? ""
                    if toolsInstalling {
                        self.vmStatusMessage = "Рабочий стол XFCE4\(browserLabel) готов (CLI-инструменты доустанавливаются в фоне)"
                    } else {
                        self.vmStatusMessage = "Рабочий стол XFCE4\(browserLabel) готов (автосон через \(self.config.agentVMPlugin.idlePauseMinutes) мин простоя)"
                        return
                    }
                    try? await Task.sleep(for: .seconds(5))
                case .installingDesktop(let detail):
                    self.vmStatusMessage = detail
                    try? await Task.sleep(for: .seconds(2))
                case .startingDesktop(let detail):
                    self.vmStatusMessage = detail
                    try? await Task.sleep(for: .seconds(2))
                case .bootingSystem(let detail):
                    self.vmStatusMessage = detail
                    try? await Task.sleep(for: .seconds(2))
                case .cliOnly(let detail):
                    self.vmStatusMessage = detail
                    try? await Task.sleep(for: .seconds(4))
                case .error(let detail):
                    self.vmStatusMessage = "Ошибка GUI: \(detail)"
                    return
                case .offline:
                    return
                }
            }
        }
    }

    private func stopVMReadinessMonitor() {
        vmReadinessMonitorTask?.cancel()
        vmReadinessMonitorTask = nil
    }

    private func startVMIdleMonitor() {
        stopVMIdleMonitor()
        vmIdleMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                guard self.config.agentVMPlugin.smartAutoPauseEnabled,
                      self.vmState.isRunning,
                      !self.vmControlMode.isHumanInControl,
                      !self.isVMTakeoverSheetPresented,
                      !self.isInstallingVMDesktop,
                      !self.vmGuestStatus.isBootingOrPreparing,
                      !self.vmGuestStatus.isBackgroundToolsInstalling else {
                    continue
                }
                let threshold = TimeInterval(max(1, self.config.agentVMPlugin.idlePauseMinutes) * 60)
                if self.agentVMPlugin.idleSeconds() >= threshold {
                    await self.pauseAgentVM(automatic: true)
                    return
                }
            }
        }
    }

    private func stopVMIdleMonitor() {
        vmIdleMonitorTask?.cancel()
        vmIdleMonitorTask = nil
    }

    public func runCommandInAgentVM() async {
        latestVMCommandResult = await agentVMPlugin.executeCommandInVM(
            vmCommandInput,
            config: config.agentVMPlugin,
            securityConfig: config.security,
            riskEvaluator: riskEvaluator
        )
        vmSerialLogs = agentVMPlugin.readSerialLogs()
    }

    public func takeOverVMControl(reason: String = "Ручной вход в аккаунт / 2FA") {
        vmControlMode = agentVMPlugin.takeOverControl(reason: reason)
        agentVMPlugin.recordActivity()
        vmSerialLogs = agentVMPlugin.readSerialLogs()
        isVMTakeoverSheetPresented = true
        statusBanner = "Управление Linux VM передано вам — агент на паузе"
        if vmState.isPaused {
            Task { await resumeAgentVM() }
        } else if vmState.isRunning && !vmGuestStatus.isDesktopReady {
            startVMReadinessMonitor()
        }
    }

    public func releaseVMControlToAgent() {
        vmControlMode = agentVMPlugin.releaseControlBackToAgent()
        agentVMPlugin.recordActivity()
        vmSerialLogs = agentVMPlugin.readSerialLogs()
        isVMTakeoverSheetPresented = false
        statusBanner = "Управление Linux VM возвращено агенту"
    }

    #if canImport(Virtualization)
    public var liveVZVirtualMachine: VZVirtualMachine? {
        agentVMPlugin.liveVirtualMachine
    }
    #endif

    // MARK: - Local Voice STT Plugin (Parakeet v3 / MLX)

    public func refreshSTTEnvironment() {
        sttEnvironment = localSTTPlugin.inspectEnvironment(config: config.localVoiceSTTPlugin)
    }

    public func installLocalSTT(preloadWeights: Bool = true) async {
        guard !isInstallingSTT else { return }
        isInstallingSTT = true
        sttInstallLogs = ""
        sttStatusMessage = "Установка локального окружения и модели \(config.localVoiceSTTPlugin.activeModelID)..."
        saveConfig()
        defer {
            isInstallingSTT = false
            refreshSTTEnvironment()
        }

        do {
            let updated = try await localSTTPlugin.installRuntimeAndModel(
                config: config.localVoiceSTTPlugin,
                preloadWeights: preloadWeights
            ) { [weak self] chunk in
                Task { @MainActor in
                    self?.sttInstallLogs += chunk + (chunk.hasSuffix("\n") ? "" : "\n")
                }
            }
            sttEnvironment = updated
            sttStatusMessage = "Готово! Локальная модель \(updated.activeModelID) установлена."
        } catch {
            sttStatusMessage = "Ошибка установки: \(error.localizedDescription)"
        }
    }

    public func transcribeLocalAudioFile(url: URL) async {
        guard !isTranscribingVoice else { return }
        isTranscribingVoice = true
        sttStatusMessage = "Локальная расшифровка \(url.lastPathComponent)..."
        defer { isTranscribingVoice = false }

        do {
            let result = try await localSTTPlugin.transcribeAudio(at: url, config: config.localVoiceSTTPlugin)
            latestTranscript = result
            sttStatusMessage = "Расшифровано за \(String(format: "%.2f", result.processingSeconds)) с (\(result.modelID))."

            if config.localVoiceSTTPlugin.saveTranscriptsToMemory && config.memoryVaultPlugin.enabled && !result.text.isEmpty {
                let formatter = ISO8601DateFormatter()
                let title = "Голосовое \(url.deletingPathExtension().lastPathComponent)"
                _ = try? memoryPlugin.saveNote(
                    title: title,
                    folder: "Voice",
                    body: "Файл: `\(url.lastPathComponent)`\nМодель: `\(result.modelID)`\nДата: \(formatter.string(from: Date()))\n\n\(result.text)",
                    tags: ["voice", "stt", "local"],
                    links: [],
                    inVaultAt: config.memoryVaultPlugin.vaultPath
                )
                reloadMemoryVault()
            }
        } catch {
            sttStatusMessage = error.localizedDescription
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
        let aiKey = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        let decisionKey = try? secretStore.loadSecret(for: .decisionModelAPIKey)
        latestRiskAssessment = await riskEvaluator.evaluateAgentAction(
            category: testActionCategory,
            actionDescription: testCommandInput,
            securityConfig: config.security,
            aiConfig: config.ai,
            apiKey: aiKey,
            decisionConfig: config.decisionModel,
            decisionAPIKey: decisionKey
        )
    }

    // MARK: - Plugins

    public var pluginsCatalog: [OpenBotPluginDescriptor] {
        PluginRegistry.catalog(for: config)
    }

    // MARK: - Agent Skills Management

    public var skillPresetsCatalog: [SkillPreset] {
        SkillManager.starterPresets
    }

    public var chatCommandsCatalog: [ChatCommandDescriptor] {
        ChatCommandRouter.builtInCommands
    }

    public func reloadSkills() {
        do {
            let loaded = try skillManager.loadSkills(
                at: config.skillsPlugin.skillsDirectoryPath,
                disabledIDs: Set(config.skillsPlugin.disabledSkillIDs),
                alwaysActiveIDs: Set(config.skillsPlugin.alwaysActiveSkillIDs)
            )
            skills = loaded
            if selectedSkillID == nil || !loaded.contains(where: { $0.id == selectedSkillID }) {
                selectedSkillID = loaded.first?.id
            }
        } catch {
            skillsStatusMessage = "Ошибка чтения скиллов: \(error.localizedDescription)"
        }
    }

    public func createSkill(
        slug: String? = nil,
        name: String,
        description: String,
        instructions: String,
        triggers: [String] = [],
        tags: [String] = [],
        alwaysActive: Bool = false
    ) {
        do {
            let created = try skillManager.createSkill(
                slug: slug,
                name: name,
                description: description,
                instructions: instructions,
                triggers: triggers,
                tags: tags,
                source: .local,
                alwaysActive: alwaysActive,
                overwrite: false,
                inDirectory: config.skillsPlugin.skillsDirectoryPath
            )
            if alwaysActive && !config.skillsPlugin.alwaysActiveSkillIDs.contains(created.id) {
                config.skillsPlugin.alwaysActiveSkillIDs.append(created.id)
                saveConfig()
            }
            reloadSkills()
            selectedSkillID = created.id
            skillsStatusMessage = "Скилл «\(created.name)» создан (/\(created.id))"
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    public func saveEditedSkill(_ skill: AgentSkill) {
        do {
            let saved = try skillManager.updateSkill(skill)
            setSkillAlwaysActive(saved.id, alwaysActive: saved.alwaysActive, persist: false)
            saveConfig()
            reloadSkills()
            selectedSkillID = saved.id
            skillsStatusMessage = "Скилл «\(saved.name)» сохранён"
        } catch {
            skillsStatusMessage = "Ошибка сохранения скилла: \(error.localizedDescription)"
        }
    }

    public func deleteSkill(id: String) {
        do {
            try skillManager.deleteSkill(id: id, inDirectory: config.skillsPlugin.skillsDirectoryPath)
            config.skillsPlugin.disabledSkillIDs.removeAll { $0 == id }
            config.skillsPlugin.alwaysActiveSkillIDs.removeAll { $0 == id }
            for chatID in activeChatSkills.keys {
                activeChatSkills[chatID]?.removeAll { $0 == id }
            }
            saveConfig()
            reloadSkills()
            skillsStatusMessage = "Скилл «\(id)» удалён"
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    public func setSkillEnabled(_ id: String, enabled: Bool) {
        if enabled {
            config.skillsPlugin.disabledSkillIDs.removeAll { $0 == id }
        } else if !config.skillsPlugin.disabledSkillIDs.contains(id) {
            config.skillsPlugin.disabledSkillIDs.append(id)
        }
        saveConfig()
        reloadSkills()
    }

    public func setSkillAlwaysActive(_ id: String, alwaysActive: Bool, persist: Bool = true) {
        if alwaysActive {
            if !config.skillsPlugin.alwaysActiveSkillIDs.contains(id) {
                config.skillsPlugin.alwaysActiveSkillIDs.append(id)
            }
        } else {
            config.skillsPlugin.alwaysActiveSkillIDs.removeAll { $0 == id }
        }
        if persist {
            saveConfig()
            reloadSkills()
        }
    }

    public func installSkillPreset(_ presetID: String) {
        do {
            let installed = try skillManager.installPreset(
                presetID,
                inDirectory: config.skillsPlugin.skillsDirectoryPath,
                overwrite: true
            )
            config.skillsPlugin.disabledSkillIDs.removeAll { $0 == installed.id }
            saveConfig()
            reloadSkills()
            selectedSkillID = installed.id
            skillsStatusMessage = "Установлен скилл «\(installed.name)» (/\(installed.id))"
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    public func installSkillFromURLOrGit(_ rawURL: String) async {
        guard !isInstallingSkill else { return }
        isInstallingSkill = true
        skillsStatusMessage = "Загрузка и установка скилла..."
        defer { isInstallingSkill = false }

        do {
            let result = try await skillManager.installFromURLOrGit(
                rawURL,
                inDirectory: config.skillsPlugin.skillsDirectoryPath,
                overwrite: true
            )
            reloadSkills()
            if let first = result.installedSkills.first {
                selectedSkillID = first.id
            }
            skillsStatusMessage = result.summary
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    public func installSkillFromLocalPath(_ path: String) {
        do {
            let result = try skillManager.installFromLocalPath(
                path,
                inDirectory: config.skillsPlugin.skillsDirectoryPath,
                overwrite: true
            )
            reloadSkills()
            if let first = result.installedSkills.first {
                selectedSkillID = first.id
            }
            skillsStatusMessage = result.summary
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    public func installSkillFromRawMarkdown(_ raw: String, preferredSlug: String? = nil) {
        do {
            let installed = try skillManager.installFromRawMarkdown(
                raw,
                preferredSlug: preferredSlug,
                source: .local,
                overwrite: true,
                inDirectory: config.skillsPlugin.skillsDirectoryPath
            )
            reloadSkills()
            selectedSkillID = installed.id
            skillsStatusMessage = "Установлен скилл «\(installed.name)» (/\(installed.id))"
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    // MARK: - Telegram Slash Commands Execution

    private func handleTelegramChatCommand(_ command: ChatCommand, chatID: String) async {
        switch command {
        case .help:
            let helpText = ChatCommandRouter.renderHelpText(
                availableSkills: config.skillsPlugin.enabled ? skills : [],
                activeSkillIDs: activeChatSkills[chatID] ?? []
            )
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: helpText)

        case .newSession:
            telegramChatHistories[chatID] = []
            pendingHostCommands.removeValue(forKey: chatID)
            activeChatSkills.removeValue(forKey: chatID)
            syncTelegramCallConfig(chatID: chatID)
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Начат новый диалог: история очищена, активные скиллы и ожидания сброшены."
            )

        case .clearHistory:
            telegramChatHistories[chatID] = []
            pendingHostCommands.removeValue(forKey: chatID)
            syncTelegramCallConfig(chatID: chatID)
            let pinnedCount = activeChatSkills[chatID]?.count ?? 0
            let suffix = pinnedCount > 0 ? " Активные скиллы (\(pinnedCount)) сохранены." : ""
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "История диалога очищена.\(suffix)"
            )

        case .cancel:
            if let pending = pendingHostCommands.removeValue(forKey: chatID) {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Отменена ожидающая команда на Mac: `\(pending.command)`."
                )
            } else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Нет активных команд, ожидающих подтверждения."
                )
            }

        case .compact:
            await compactChatHistory(chatID: chatID)

        case .status:
            let historyCount = telegramChatHistories[chatID]?.count ?? 0
            let enabledSkills = skills.filter(\.isEnabled)
            let pinned = activeChatSkills[chatID] ?? []
            let alwaysOn = enabledSkills.filter(\.alwaysActive).map(\.id)
            let activeSummary = Array(Set(pinned + alwaysOn)).sorted().map { "/\($0)" }.joined(separator: ", ")
            let text = """
            Статус OpenBot:
            • AI: \(config.ai.provider.displayName) · `\(config.ai.primaryModel)`
            • Фоновая модель: `\(config.ai.backgroundModel)`
            • Linux VM: \(vmState.label)
            • Локальный STT: \(sttEnvironment.isReadyToTranscribe ? "Готов (\(config.localVoiceSTTPlugin.activeModelID))" : "Не настроен")
            • Память (Obsidian): \(config.memoryVaultPlugin.enabled ? "\(memoryGraph.notes.count) заметок, \(memoryGraph.edges.count) связей" : "Выключена")
            • Скиллы: \(enabledSkills.count) вкл. / \(skills.count) всего\(activeSummary.isEmpty ? "" : " (активны: \(activeSummary))")
            • Безопасность Mac: \(config.security.commandRiskCheckEnabled ? "Включена" : "Выключена")
            • Контекст чата: \(historyCount) сообщ.
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .model(let newModel):
            guard let newModel, !newModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: """
                    Текущие модели (\(config.ai.provider.displayName)):
                    • Основная: `\(config.ai.primaryModel)`
                    • Фоновая: `\(config.ai.backgroundModel)`

                    Чтобы переключить основную модель, напишите:
                    `/model anthropic/claude-sonnet-4`
                    """
                )
                return
            }
            let cleaned = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
            config.ai.primaryModel = cleaned
            saveConfig()
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Основная модель переключена на `\(cleaned)` и сохранена."
            )

        case .memory(let query):
            guard config.memoryVaultPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Плагин памяти (Obsidian Vault) выключен в настройках.")
                return
            }
            reloadMemoryVault()
            if let query, !query.isEmpty {
                let q = query.lowercased()
                let matches = memoryGraph.notes.filter {
                    $0.title.lowercased().contains(q)
                    || $0.content.lowercased().contains(q)
                    || $0.tags.contains(where: { $0.lowercased().contains(q) })
                }
                if matches.isEmpty {
                    _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "В Obsidian Vault ничего не найдено по запросу «\(query)».")
                } else {
                    let list = matches.prefix(8).map { note in
                        let snippet = note.content.replacingOccurrences(of: "\n", with: " ").prefix(90)
                        return "• \(note.title): \(snippet)"
                    }.joined(separator: "\n")
                    _ = try? await telegramDaemon.sendMessage(
                        chatID: chatID,
                        text: "Найдено в памяти (\(matches.count)):\n\(list)"
                    )
                }
            } else {
                let recent = memoryGraph.notes.prefix(8).map { "• \($0.title)" }.joined(separator: "\n")
                let body = recent.isEmpty ? "Заметок пока нет." : "Недавние заметки:\n\(recent)"
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Obsidian Vault: \(memoryGraph.notes.count) заметок, \(memoryGraph.edges.count) связей.\n\(body)\n\nПоиск: `/memory <запрос>` · Сохранить: `/remember <текст>`"
                )
            }

        case .remember(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Использование: `/remember <факт или заметка>`")
                return
            }
            guard config.memoryVaultPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Плагин памяти (Obsidian Vault) выключен.")
                return
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH-mm"
            let shortTitle = String(trimmed.prefix(40)).replacingOccurrences(of: "/", with: "-")
            let title = "\(formatter.string(from: Date())) \(shortTitle)"
            do {
                _ = try memoryPlugin.saveNote(
                    title: title,
                    folder: "Telegram",
                    body: trimmed,
                    tags: ["telegram", "remember"],
                    links: [],
                    inVaultAt: config.memoryVaultPlugin.vaultPath
                )
                reloadMemoryVault()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Сохранено в Obsidian Vault: «\(title)».")
            } catch {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Не удалось сохранить заметку: \(error.localizedDescription)")
            }

        case .vm(let sub):
            switch sub {
            case .status:
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Linux VM: \(vmState.label)\nРежим управления: \(vmControlMode.label)\nКоманды: `/vm start`, `/vm pause`, `/vm resume`, `/vm stop`"
                )
            case .start:
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Запускаю Linux VM...")
                await startAgentVM()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            case .pause:
                await pauseAgentVM(automatic: false)
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            case .resume:
                await resumeAgentVM()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            case .stop:
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Останавливаю Linux VM...")
                await stopAgentVM()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            }

        case .call(let purpose):
            let finalPurpose = purpose?.isEmpty == false ? purpose! : "Разговор по запросу владельца (/call)"
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Набираю тебя в Telegram...")
            await initiateCallToOwner(chatID: chatID, purpose: finalPurpose)

        case .skills(let sub):
            await handleTelegramSkillsSubcommand(sub, chatID: chatID)

        case .useSkill(let id, let prompt):
            guard config.skillsPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Система скиллов выключена в настройках OpenBot.")
                return
            }
            guard let skill = skills.first(where: { $0.id.lowercased() == id.lowercased() }) else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Скилл `\(id)` не найден. Посмотрите список через `/skills` или каталог через `/skills catalog`."
                )
                return
            }
            guard skill.isEnabled else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Скилл `\(skill.id)` выключен. Включите его: `/skills enable \(skill.id)`."
                )
                return
            }
            var pinned = activeChatSkills[chatID] ?? []
            if !pinned.contains(skill.id) {
                pinned.append(skill.id)
                activeChatSkills[chatID] = pinned
            }
            if let prompt, !prompt.isEmpty {
                await executeMainAgentTurn(chatID: chatID, userMessage: prompt, allowOutgoingCall: true, extraSkillIDs: [skill.id])
            } else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Скилл «\(skill.name)» (`/\(skill.id)`) активирован для этого чата.\nЧтобы снять: `/use off`."
                )
            }

        case .unuseSkill(let id):
            if let id, !id.isEmpty {
                activeChatSkills[chatID]?.removeAll { $0.lowercased() == id.lowercased() }
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `\(id)` откреплён от этого чата.")
            } else {
                activeChatSkills.removeValue(forKey: chatID)
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Все активные скиллы этого чата сняты.")
            }

        case .invokeSkill(let id, let prompt):
            guard let skill = skills.first(where: { $0.isEnabled && $0.id.lowercased() == id.lowercased() }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `\(id)` не найден или выключен.")
                return
            }
            let effectivePrompt = (prompt?.isEmpty == false)
                ? prompt!
                : "Выполни скилл «\(skill.name)» (/\(skill.id)) согласно его инструкциям."
            await executeMainAgentTurn(chatID: chatID, userMessage: effectivePrompt, allowOutgoingCall: true, extraSkillIDs: [skill.id])

        case .unknown(let cmd):
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Неизвестная команда `\(cmd)`. Напишите `/help` для списка команд или `/skills` для списка скиллов."
            )
        }
    }

    private func handleTelegramSkillsSubcommand(_ sub: SkillsSubcommand, chatID: String) async {
        reloadSkills()
        switch sub {
        case .list:
            let pinned = Set(activeChatSkills[chatID] ?? [])
            if skills.isEmpty {
                let text = """
                Скиллы пока не установлены.
                • Посмотреть встроенный каталог: `/skills catalog`
                • Установить готовый скилл: `/skills install daily-briefing`
                • Установить по URL/Git: `/skills install <url>`
                • Создать свой: `/skills new <id> | <название> | <описание>`
                """
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)
                return
            }
            let lines = skills.map { s -> String in
                let status: String
                if !s.isEnabled {
                    status = "[выкл]"
                } else if s.alwaysActive {
                    status = "[всегда]"
                } else if pinned.contains(s.id) {
                    status = "[активен]"
                } else {
                    status = "[готов]"
                }
                return "• `/\(s.id)` \(status) — \(s.name): \(String(s.description.prefix(80)))"
            }.joined(separator: "\n")
            let text = """
            Установленные скиллы (\(skills.count)):
            \(lines)

            Управление: `/use <id>`, `/skills catalog`, `/skills install <пресет|URL>`, `/skills info <id>`
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .catalog:
            let installedIDs = Set(skills.map(\.id))
            let lines = SkillManager.starterPresets.map { preset in
                let mark = installedIDs.contains(preset.id) ? " ✓" : ""
                return "• `\(preset.id)`\(mark) (\(preset.category)) — \(preset.name): \(preset.description)"
            }.joined(separator: "\n")
            let text = """
            Встроенный каталог скиллов OpenBot:
            \(lines)

            Установить любой: `/skills install <id>` (например `/skills install daily-briefing`)
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .install(let target):
            guard !target.isEmpty else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Укажите пресет или URL/Git: `/skills install daily-briefing` или `/skills install https://.../SKILL.md`"
                )
                return
            }
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Устанавливаю скилл `\(target)`...")
            await installSkillFromURLOrGit(target)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: skillsStatusMessage ?? "Готово.")

        case .enable(let id):
            guard skills.contains(where: { $0.id.lowercased() == id }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `\(id)` не найден.")
                return
            }
            setSkillEnabled(id, enabled: true)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `/\(id)` включён.")

        case .disable(let id):
            guard skills.contains(where: { $0.id.lowercased() == id }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `\(id)` не найден.")
                return
            }
            setSkillEnabled(id, enabled: false)
            activeChatSkills[chatID]?.removeAll { $0.lowercased() == id }
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `/\(id)` выключен.")

        case .info(let id):
            guard let skill = skills.first(where: { $0.id.lowercased() == id }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Скилл `\(id)` не найден.")
                return
            }
            let preview = String(skill.instructions.prefix(600))
            let text = """
            Скилл: \(skill.name) (`/\(skill.id)`)
            Статус: \(skill.isEnabled ? (skill.alwaysActive ? "Включён (всегда активен)" : "Включён") : "Выключен")
            Источник: \(skill.source.displayName) · v\(skill.version)
            Описание: \(skill.description)

            Инструкции:
            \(preview)\(skill.instructions.count > 600 ? "..." : "")
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .create(let rawSpec):
            let parts = rawSpec.split(separator: "|", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count >= 2, !parts[0].isEmpty else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Формат: `/skills new <id> | <название> | <описание и инструкции>`\nИли просто попросите агента обычным текстом: «Создай скилл для ...»"
                )
                return
            }
            let slug = parts[0]
            let name = parts[1].isEmpty ? slug : parts[1]
            let desc = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : "Пользовательский скилл \(name)"
            let body = parts.count >= 4 && !parts[3].isEmpty ? parts[3] : "# \(name)\n\n\(desc)"
            createSkill(slug: slug, name: name, description: desc, instructions: body)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: skillsStatusMessage ?? "Скилл создан.")

        case .delete(let id):
            guard !id.isEmpty else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Укажите ID скилла: `/skills delete <id>`")
                return
            }
            deleteSkill(id: id)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: skillsStatusMessage ?? "Скилл удалён.")
        }
    }

    private func compactChatHistory(chatID: String) async {
        let current = telegramChatHistories[chatID] ?? []
        guard current.count >= 4 else {
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Контекст и так компактный (\(current.count) сообщ.)."
            )
            return
        }

        let aiKey = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        if config.ai.provider != .ollama && (aiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Не задан API-ключ AI для сжатия контекста.")
            return
        }

        await telegramDaemon.sendTyping(chatID: chatID)
        var summaryConfig = config.ai
        if !config.ai.backgroundModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            summaryConfig.primaryModel = config.ai.backgroundModel
        }

        let transcript = current.map { msg in
            let who = msg.role == "user" ? "Пользователь" : "Агент"
            return "\(who): \(String(msg.content.prefix(500)))"
        }.joined(separator: "\n")

        do {
            let summary = try await openRouterClient.completeChat(
                config: summaryConfig,
                apiKey: aiKey,
                messages: [
                    ChatMessage(role: "system", content: "Сожми историю диалога в краткое структурированное резюме (факты, договорённости, открытые задачи) на русском языке, до 800 символов."),
                    ChatMessage(role: "user", content: transcript)
                ],
                maxTokens: 400
            )
            telegramChatHistories[chatID] = [
                ChatMessage(role: "assistant", content: "[Сжатое резюме предыдущего диалога]\n\(summary)")
            ]
            syncTelegramCallConfig(chatID: chatID)
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Контекст сжат (\(current.count) → 1 резюме):\n\n\(summary)"
            )
        } catch {
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Не удалось сжать контекст: \(error.localizedDescription)"
            )
        }
    }
}
