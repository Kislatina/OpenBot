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
    case connectors
    case agentVM
    case security
    case plugins

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .aiAndCalls: "AI & Calls"
        case .telegram: "Telegram"
        case .localVoice: "Voice (STT)"
        case .memory: "Memory"
        case .skills: "Skills"
        case .connectors: "Connectors"
        case .agentVM: "Linux VM"
        case .security: "Security"
        case .plugins: "Plugins"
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
        case .connectors: "tray.full"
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
    private let primaryTelegramClient: TelegramPrimaryContextClient
    private let memoryPlugin: ObsidianVaultPlugin
    private let skillManager: SkillManager
    private let connectorsPlugin: PersonalConnectorsPlugin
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

    // Secrets presence flags (the keys themselves are never stored in config)
    public var hasAIKey: Bool = false
    public var hasDecisionKey: Bool = false
    public var hasRealtimeKey: Bool = false
    public var hasSecondaryTGHash: Bool = false
    public var hasPrimaryTGHash: Bool = false
    public var hasGoogleClientSecret: Bool = false
    public var hasGoogleOAuthTokens: Bool = false

    // AI & OpenRouter live state
    public var isCheckingAI: Bool = false
    public var aiHealth: OpenRouterHealthCheck?
    public var fetchedModels: [OpenRouterModelInfo] = []
    public var testPromptInput: String = "Hi! Introduce yourself as OpenBot in one short sentence."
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

    // Personal Connectors state (Apple Mail/Calendar/Notes + Google Gmail/Calendar)
    public var appleCalendarPermission: AppleCalendarPermissionState = .notDetermined
    public var connectorMail: [ConnectorMailMessage] = []
    public var connectorEvents: [ConnectorCalendarEvent] = []
    public var connectorNotes: [ConnectorNoteItem] = []
    public var connectorWarnings: [String] = []
    public var connectorLastSyncedAt: Date?
    public var isSyncingConnectors: Bool = false
    public var isAuthenticatingGoogle: Bool = false
    public var connectorsStatusMessage: String?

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
        primaryTelegramClient: TelegramPrimaryContextClient = TelegramPrimaryContextClient(),
        memoryPlugin: ObsidianVaultPlugin = ObsidianVaultPlugin(),
        skillManager: SkillManager = SkillManager(),
        connectorsPlugin: PersonalConnectorsPlugin = PersonalConnectorsPlugin(),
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
        self.primaryTelegramClient = primaryTelegramClient
        self.memoryPlugin = memoryPlugin
        self.skillManager = skillManager
        self.connectorsPlugin = connectorsPlugin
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
        refreshConnectorPermissions()
        restoreTelegramSessions()
        refreshRealtimeValidation()
        refreshVMReadiness()
        reloadMemoryVault()
        reloadSkills()
        evaluateTestCommandLocally()

        // Subscribe to live serial console logs and asynchronous Linux VM shutdown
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
                    self.vmStatusMessage = "Guest Linux VM shut down"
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

        // Subscribe to live Telegram agent events (online presence + incoming messages)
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

        // Gracefully take the agent offline when the app terminates
        self.appWillTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.telegramDaemon.stop()
        }

        // Automatically start the Telegram agent and go online if the secondary account is already connected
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
            statusBanner = "Settings saved"
        } catch {
            statusBanner = "Save error: \(error.localizedDescription)"
        }
    }

    public func refreshSecretFlags() {
        let existing = secretStore.existingSecretKeys()
        hasAIKey = existing.contains(.aiProviderAPIKey)
        hasDecisionKey = existing.contains(.decisionModelAPIKey)
        hasRealtimeKey = existing.contains(.realtimeVoiceAPIKey)
        hasSecondaryTGHash = existing.contains(.secondaryTelegramAPIHash)
        hasPrimaryTGHash = existing.contains(.primaryTelegramAPIHash)
        hasGoogleClientSecret = existing.contains(.googleOAuthClientSecret)
        hasGoogleOAuthTokens = existing.contains(.googleOAuthAccessToken) || existing.contains(.googleOAuthRefreshToken)
    }

    public func saveSecret(_ value: String, for key: SecretKey) {
        do {
            try secretStore.saveSecret(value, for: key)
            refreshSecretFlags()
            refreshRealtimeValidation()
            if key == .realtimeVoiceAPIKey {
                syncTelegramCallConfig()
            }
            statusBanner = "Secret saved to macOS Keychain"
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
            statusBanner = "Secret deleted from Keychain"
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
                    ChatMessage(role: "system", content: "You are OpenBot, a minimalist personal AI agent on macOS. Reply concisely and to the point."),
                    ChatMessage(role: "user", content: testPromptInput)
                ]
            )
            testPromptReply = reply
        } catch {
            testPromptReply = "Error: \(error.localizedDescription)"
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
        secondaryTGState = .connecting("Preparing MTProto and sending code...")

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
        secondaryTGState = .connecting("Verifying code with Telegram...")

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

        if case .error(let msg) = result, msg.contains("Invalid code") || msg.contains("4–8 digits") {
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
        secondaryTGState = .connecting("Verifying 2FA cloud password...")

        let hashValue = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash)
        let result = await telegramManager.confirmTwoFactorPassword(
            password,
            role: .secondaryAgent,
            apiID: config.secondaryTelegram.apiID,
            apiHash: hashValue,
            phoneNumber: config.secondaryTelegram.phoneNumber,
            sessionName: config.secondaryTelegram.sessionDirectoryName
        )

        if case .error(let msg) = result, msg.contains("Invalid cloud password") || msg.contains("Enter password") {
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
            telegramAgentState = .error("Connect the secondary Telegram account first.")
            return
        }
        guard let apiHash = try? secretStore.loadSecret(for: .secondaryTelegramAPIHash),
              !apiHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            telegramAgentState = .error("Secondary account API Hash is missing from macOS Keychain.")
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
            statusBanner = "Telegram agent is starting and going online..."
        } catch {
            telegramAgentState = .error(error.localizedDescription)
            statusBanner = "Failed to start Telegram agent: \(error.localizedDescription)"
        }
    }

    public func stopTelegramAgent() {
        telegramDaemon.stop()
        telegramCallState = .idle
        telegramAgentState = .stopped
    }

    public func initiateCallToOwner(chatID: String? = nil, purpose: String = "Connection check and conversation with the owner") async {
        guard telegramAgentState.isRunning else {
            statusBanner = "Start the Telegram agent (online) first."
            return
        }
        let instructions = buildVoiceCallInstructions(chatID: chatID, purpose: purpose)
        do {
            try await telegramDaemon.startCall(chatID: chatID, purpose: purpose, instructions: instructions)
            statusBanner = "Telegram call to owner started"
        } catch {
            statusBanner = "Failed to place call: \(error.localizedDescription)"
        }
    }

    public func endActiveTelegramCall() async {
        do {
            try await telegramDaemon.endCall()
            telegramCallState = .idle
            statusBanner = "Call ended"
        } catch {
            statusBanner = "Error ending call: \(error.localizedDescription)"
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
            "You are OpenBot, the user's personal AI agent, currently speaking with them over a Telegram voice call.",
            "Current local time: \(now).",
            "Speak naturally, warmly, concisely, and to the point in the user's language (no markdown, bullet lists, or reading punctuation aloud).",
            """
            You have built-in tools available during the call:
            1) `end_call(reason)` — end and hang up the call. Call this after a brief goodbye when the conversation is finished or the user asks to hang up ("bye", "that's all, thanks", "hang up", "disconnect").
            2) `save_to_memory(title, content, tags)` — save an important fact, agreement, or note to long-term memory (Obsidian Vault).
            3) `handoff_to_agent(summary, user_answer, action_required, notify_in_chat)` — immediately pass the user's answer, decision, or task to the main OpenBot agent (which has access to the user's Mac with security checks, Linux VM, memory, and Telegram chat). If you called with a question and received the user's answer, you MUST call `handoff_to_agent` so the main agent understands right away and continues working.
            4) `send_chat_message(text)` — send a short message directly to the Telegram text chat during the call.
            """
        ]

        if let purpose, !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("Purpose of this call: \(purpose)")
        }

        if config.primaryTelegramPlugin.enabled && primaryTGState.isConnected {
            parts.append("The main OpenBot agent also has strictly read-only access to the user's primary Telegram account (chats, unread messages, and message search) — use handoff_to_agent if the user asks to check or read their personal Telegram messages.")
        }

        if config.memoryVaultPlugin.enabled && !memoryGraph.notes.isEmpty {
            let recentTitles = memoryGraph.notes.prefix(8).map(\.title).joined(separator: ", ")
            parts.append("Notes in your long-term memory: \(recentTitles).")
        }

        let recentHistory: [ChatMessage]?
        if let chatID, let h = telegramChatHistories[chatID], !h.isEmpty {
            recentHistory = h
        } else {
            recentHistory = telegramChatHistories.values.first(where: { !$0.isEmpty })
        }

        if let recentHistory, !recentHistory.isEmpty {
            let snippet = recentHistory.suffix(8).map { msg in
                let who = msg.role == "user" ? "User" : "Agent"
                return "\(who): \(String(msg.content.prefix(240)))"
            }.joined(separator: "\n")
            parts.append("Recent Telegram chat context (keep names and agreements from it in mind):\n\(snippet)")
        }

        return parts.joined(separator: "\n\n")
    }

    private func handleTelegramCallEnded(_ summary: TelegramCallSummary) {
        let transcript = summary.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty, !summary.chatID.isEmpty, summary.chatID != "0" else { return }
        var history = telegramChatHistories[summary.chatID] ?? []
        let dir = summary.isOutgoing ? "Outgoing" : "Incoming"
        history.append(ChatMessage(
            role: "assistant",
            content: "[\(dir) Telegram voice call, duration \(summary.durationSeconds)s, ended: \(summary.reason)]\n\(transcript)"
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
            let title = (action.arguments["title"] ?? "Call Note").trimmingCharacters(in: .whitespacesAndNewlines)
            let content = (action.arguments["content"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { return }
            if config.memoryVaultPlugin.enabled {
                let mergedTags = Array(Set(action.tags + ["call", "voice"]))
                _ = try? memoryPlugin.saveNote(
                    title: title.isEmpty ? "Call Note" : title,
                    folder: "Calls",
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
                    content: "[Saved to memory during call: \"\(title)\"]\n\(content)"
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
            [HANDOFF FROM TELEGRAM VOICE CALL]
            Call summary: \(summary)
            User answer / decision: \(userAnswer)
            Action required: \(actionRequired.isEmpty ? "Just record in context and briefly confirm if needed." : actionRequired)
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
                text: "I'm online, but no AI API key (\(config.ai.provider.displayName)) is configured in OpenBot. Add one in the \"AI & Calls\" tab."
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
            emptyFallbackReply: "Done.",
            errorPrefix: "AI reply error"
        )
    }

    private func handleIncomingTelegramMessage(_ msg: IncomingTelegramMessage) async {
        var userText = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Chat slash commands (`/help`, `/new`, `/clear`, `/skills`, `/use`, `/status`, `/model`, `/<skill-id>`, etc.)
        if !msg.isVoice,
           let parsedCommand = ChatCommandRouter.parse(
               userText,
               availableSkills: config.skillsPlugin.enabled ? skills : []
           ) {
            await handleTelegramChatCommand(parsedCommand, chatID: msg.chatID)
            return
        }

        // If a voice message arrives and local STT is ready, transcribe it and clearly tag it as a voice message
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
                        await telegramDaemon.markMessageContentsRead(
                            chatID: msg.chatID,
                            messageID: msg.messageID
                        )
                        let voiceLine = "[User voice message, transcribed by local STT]: \(decoded)"
                        userText = userText.isEmpty ? voiceLine : "\(userText)\n\(voiceLine)"
                    } else {
                        sttFailureReason = "Local STT could not recognize speech in the voice message (silence or unintelligible audio)."
                    }
                } catch {
                    sttFailureReason = "Local STT error: \(error.localizedDescription)"
                }
            } else {
                sttFailureReason = "Local STT is not installed yet or is disabled in \"Voice (STT)\"."
            }
        }

        if userText.isEmpty {
            _ = try? await telegramDaemon.sendMessage(
                chatID: msg.chatID,
                text: sttFailureReason ?? "Received a voice message, but could not transcribe it."
            )
            return
        }

        // Check if this chat is waiting for confirmation of a command on the user's Mac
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
                        ackText: "Confirmed — running on Mac...",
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
                        emptyFallbackReply: result.exitCode == 0 ? "Done, command executed on Mac." : "Command exited with code \(result.exitCode).",
                        errorPrefix: "AI reply error"
                    )
                    return

                case .reject:
                    pendingHostCommands.removeValue(forKey: msg.chatID)
                    let cancelText = "Mac command cancelled."
                    _ = try? await telegramDaemon.sendMessage(chatID: msg.chatID, text: cancelText)
                    appendChatHistory(chatID: msg.chatID, role: "user", content: userText)
                    appendChatHistory(chatID: msg.chatID, role: "assistant", content: "Command `\(pending.command)` was cancelled by the user.")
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
                text: "I'm online, but no AI API key (\(config.ai.provider.displayName)) is configured in OpenBot. Add one in the \"AI & Calls\" tab."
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
            emptyFallbackReply: "Done.",
            errorPrefix: "AI reply error"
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
            for step in 0..<6 {
                await telegramDaemon.sendTyping(chatID: chatID)
                let reply = try await openRouterClient.completeChat(
                    config: config.ai,
                    apiKey: aiKey,
                    messages: workingMessages,
                    maxTokens: 1200
                )

                // 1. Outgoing Telegram voice call
                if allowOutgoingCall, let callPurpose = extractCallOwnerPurpose(from: reply) {
                    let textOutsideTag = stripBlock(named: "CALL_OWNER", from: reply)
                    let ackMessage = textOutsideTag.isEmpty ? "Calling you on Telegram..." : textOutsideTag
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
                            text: "Could not reach you on Telegram: \(error.localizedDescription)"
                        )
                    }
                    return
                }

                // 2. Execute command on the user's Mac with mandatory security check
                if let hostCommand = extractHostExecCommand(from: reply), step < 5 {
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
                        Command blocked by the built-in security module: \(assessment.summary)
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
                        🛡 Security Check (Mac)
                        Command: `\(hostCommand)`
                        Assessment: \(assessment.level.displayName) · \(assessment.verdict.displayName)
                        Reason: \(assessment.summary)

                        Reply "yes" to run, or "no" to cancel.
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
                            ackText: "Got it, running on Mac...",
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

                // 3. Execute command in the isolated Linux VM
                if vmAvailable, let vmCommand = extractVMExecCommand(from: reply), step < 5 {
                    if reporter == nil {
                        let rep = TelegramLiveProgressReporter(transport: telegramDaemon, maxVisibleCommands: 3)
                        _ = try? await rep.beginTask(
                            chatID: chatID,
                            ackText: "Got it, running in Linux VM...",
                            initialPhase: .workingInVM,
                            detail: "Running command"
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

                // 4. Read-only access to the user's primary Telegram account (Context Plugin)
                if let rawPrimaryQuery = extractBlock(named: "PRIMARY_TG", from: reply), step < 5 {
                    let primaryFeedback: String
                    if !config.primaryTelegramPlugin.enabled {
                        primaryFeedback = "[PRIMARY_TG_ERROR] Primary Telegram Context plugin is disabled in OpenBot settings."
                    } else if !primaryTGState.isConnected {
                        primaryFeedback = "[PRIMARY_TG_ERROR] Primary Telegram account is not connected (\(primaryTGState.label)). Ask the user to connect it in OpenBot → Telegram."
                    } else if let parsedQuery = PrimaryTelegramQuery.parse(rawPrimaryQuery) {
                        if let reporter {
                            _ = try? await reporter.updatePhase(
                                .readingMemory,
                                detail: "Reading personal Telegram (\(parsedQuery.action.rawValue))",
                                forceEdit: true
                            )
                        }
                        let primaryHash = try? secretStore.loadSecret(for: .primaryTelegramAPIHash)
                        let result = await primaryTelegramClient.execute(
                            query: parsedQuery,
                            config: config.primaryTelegramPlugin,
                            apiHash: primaryHash
                        )
                        primaryFeedback = result.formatForAgent()
                    } else {
                        primaryFeedback = "[PRIMARY_TG_ERROR] Invalid [[PRIMARY_TG]] payload. Use JSON such as {\"action\": \"status\"}, {\"action\": \"dialogs\", \"limit\": 20, \"unread_only\": false}, {\"action\": \"read\", \"chat\": \"<chat_id_or_title>\", \"limit\": 20}, or {\"action\": \"search\", \"query\": \"<text>\", \"limit\": 20}."
                    }
                    workingMessages.append(ChatMessage(role: "assistant", content: reply))
                    workingMessages.append(ChatMessage(role: "user", content: primaryFeedback))
                    continue
                }

                // 4b. Personal Connectors (Apple Mail/Calendar/Notes + Google Gmail/Calendar)
                if let rawConnectorQuery = extractBlock(named: "CONNECTOR_QUERY", from: reply), step < 5 {
                    if let reporter {
                        _ = try? await reporter.updatePhase(
                            .readingMemory,
                            detail: "Querying connected Mail / Calendar / Notes",
                            forceEdit: true
                        )
                    }
                    let resultText = await connectorsPlugin.executeAgentQuery(
                        rawConnectorQuery,
                        config: config.personalConnectorsPlugin,
                        secretStore: secretStore
                    )
                    workingMessages.append(ChatMessage(role: "assistant", content: reply))
                    workingMessages.append(ChatMessage(role: "user", content: "[CONNECTOR_RESULT]\n\(resultText)"))
                    continue
                }

                // 5. Load full skill instructions on agent request (progressive disclosure)
                if config.skillsPlugin.enabled, let requestedSkillID = extractBlock(named: "SKILL_READ", from: reply), step < 5 {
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
                        workingMessages.append(ChatMessage(role: "user", content: "[SKILL_NOT_FOUND id=\(normalizedID)] Skill not found or disabled."))
                    }
                    continue
                }

                // 6. Create a new skill by the agent itself upon user request
                if config.skillsPlugin.enabled,
                   config.skillsPlugin.allowAgentSelfCreateSkills,
                   let rawSkillSpec = extractBlock(named: "SKILL_CREATE", from: reply),
                   step < 5 {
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
                        skillsStatusMessage = "Agent created skill \"\(created.name)\" (/\(created.id))"
                        resultFeedback = "[SKILL_CREATED id=\(created.id) name=\"\(created.name)\" command=\"/\(created.id)\"] Skill successfully created and installed at \(created.skillFilePath)."
                    } catch {
                        resultFeedback = "[SKILL_CREATE_ERROR] Failed to create skill: \(error.localizedDescription)"
                    }
                    workingMessages.append(ChatMessage(role: "assistant", content: reply))
                    workingMessages.append(ChatMessage(role: "user", content: resultFeedback))
                    continue
                }

                var cleaned = stripBlock(named: "CALL_OWNER", from: reply)
                cleaned = stripBlock(named: "HOST_EXEC", from: cleaned)
                cleaned = stripBlock(named: "VM_EXEC", from: cleaned)
                cleaned = stripBlock(named: "PRIMARY_TG", from: cleaned)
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
            "You are OpenBot, the user's personal AI agent on macOS, communicating via your own dedicated secondary Telegram MTProto user account (NOT a Telegram Bot API bot).",
            "Current local time: \(now).",
            "Reply naturally, concisely, and to the point in the user's language. Avoid unnecessary filler."
        ]

        // Ability to hear voice messages (Parakeet / MLX STT)
        if config.localVoiceSTTPlugin.enabled && sttEnvironment.isReadyToTranscribe {
            parts.append("""
            Incoming Telegram voice messages from the user are automatically transcribed by local STT (Parakeet/MLX) and arrive tagged as `[User voice message, transcribed by local STT]: ...`.
            Always treat these as real voice messages that you heard and understood — never claim no voice message was received.
            """)
        }

        // Ability to place and receive Telegram voice calls (PyTgCalls + Realtime Voice)
        let realtimeReady = realtimeValidation.isReady
        if config.secondaryTelegram.allowOutgoingCalls && realtimeReady {
            parts.append("""
            You HAVE built-in capability to make and receive real Telegram voice calls (VoIP + \(config.realtimeVoice.provider.displayName), voice \(config.realtimeVoice.voice)).
            - When the user asks you to call them ("call me", "ring me", "give me a call") OR when you urgently need to convey important information by voice, output the block:
            [[CALL_OWNER]]
            <brief purpose of the call and what to tell the user>
            [[/CALL_OWNER]]
            - The system will immediately dial the user on Telegram and connect you by voice.
            - Never say you cannot make calls or that Twilio is required.
            """)
        } else if config.secondaryTelegram.allowOutgoingCalls {
            parts.append("""
            Telegram voice calls are built into OpenBot, but the voice module is not ready yet: \(realtimeValidation.summary)
            If the user asks you to call — honestly tell them that calls are built into OpenBot, and they just need to enable Realtime Voice and add an API key in the "AI & Calls" tab.
            """)
        }

        if config.secondaryTelegram.allowIncomingCalls {
            parts.append("When the user calls you on Telegram, you automatically pick up and talk with them by voice.")
        }

        // Direct command execution on the user's Mac with security evaluation
        parts.append("""
        You HAVE access to run commands directly on the user's Mac (macOS) through the built-in risk evaluation module (CommandRiskEvaluator / Decision Guard).
        - Use [[HOST_EXEC]] when the user asks you to do something on their Mac: open a website or app (`open https://youtube.com`, `open -a Safari`), find or inspect files on the Mac, run a local CLI tool, control macOS, etc.
        - When you need to execute a command on the Mac, output ONLY the block:
        [[HOST_EXEC]]
        <zsh command for macOS>
        [[/HOST_EXEC]]
        - Before running it, OpenBot automatically checks the command for safety and, if needed, asks the user for confirmation in this chat.
        - Never claim you don't have access to the user's Mac or that you only have a cloud Linux machine — you are running locally right on the user's Mac.
        - After receiving [HOST_RESULT] or [HOST_BLOCKED], give the user a short, clear final response.
        """)

        if vmAvailable {
            parts.append("""
            You also have access to an isolated local Ubuntu Linux VM (/workspace) for autonomous tasks, scripts, and experiments.
            If a task is better executed inside the isolated Linux VM, output ONLY the block:
            [[VM_EXEC]]
            <bash command>
            [[/VM_EXEC]]
            After receiving [VM_RESULT], give the user a clear final response. If no command is needed, reply directly with plain text.
            """)
        }

        if config.primaryTelegramPlugin.enabled && primaryTGState.isConnected {
            let excludedCount = config.primaryTelegramPlugin.excludedChatFilters.count
            let maxDepth = config.primaryTelegramPlugin.maxContextMessagesPerChat
            parts.append("""
            You HAVE live, strictly READ-ONLY access to the user's personal (primary) Telegram account via OpenBot's built-in Primary Telegram Context Plugin (MTProto/Telethon: \(primaryTGState.label)).
            - Privacy & safety rules enforced automatically by the plugin: strict read-only (you can ONLY read — you cannot send, edit, delete, or mark messages as read on the personal account), max \(maxDepth) messages per chat, and \(excludedCount) excluded chat/folder filter(s) are automatically hidden and blocked.
            - Use [[PRIMARY_TG]] whenever the user asks you to check access to their personal Telegram account, list their chats or unread messages, read messages from a chat/person/channel, or search their Telegram message history.
            - When querying the personal Telegram account, output ONLY the block with JSON:
            [[PRIMARY_TG]]
            {"action": "status"}
            [[/PRIMARY_TG]]
            Available actions:
            1) Check live connection & account details: {"action": "status"}
            2) List recent or unread chats: {"action": "dialogs", "limit": 25, "unread_only": false, "query": ""}
            3) Read recent messages from a chat (by chat_id, @username, or chat title): {"action": "read", "chat": "<chat_id_or_title>", "limit": 20}
            4) Search messages across allowed personal chats (optionally scoped to "chat"): {"action": "search", "query": "<text>", "limit": 20}
            - When the user asks to verify whether you have access to their personal account, immediately call {"action": "status"} to verify the live session before answering.
            - NEVER claim you lack access to the user's personal Telegram account or that you are only a Bot API bot without MTProto/userbot access.
            - After receiving [PRIMARY_TG_*], give the user a concise, accurate answer in their language.
            """)
        } else if config.primaryTelegramPlugin.enabled {
            parts.append("""
            OpenBot's built-in Primary Telegram Context Plugin (read-only access to the user's personal Telegram account) is enabled, but the personal account is currently not connected (\(primaryTGState.label)).
            If the user asks you to check or read messages from their personal Telegram account, honestly inform them of this status and tell them to connect or re-authorize it in OpenBot → Telegram → "Primary Telegram Account (Context)".
            """)
        } else {
            parts.append("""
            OpenBot has a built-in Primary Telegram Account (Read-Only Context) plugin, which is currently disabled in settings.
            If the user asks you to read messages from their personal Telegram account, tell them they can enable and connect it in OpenBot → Telegram → "Primary Telegram Account (Context)".
            """)
        }

        if config.memoryVaultPlugin.enabled && !memoryGraph.notes.isEmpty {
            let recentTitles = memoryGraph.notes.prefix(8).map(\.title).joined(separator: ", ")
            parts.append("Your long-term memory (Obsidian Vault) currently contains these notes: \(recentTitles).")
        }

        let connectorsPrompt = PersonalConnectorsPlugin.buildPromptSection(config: config.personalConnectorsPlugin)
        if !connectorsPrompt.isEmpty {
            parts.append(connectorsPrompt)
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
        return purpose.isEmpty ? "Talk with the user" : purpose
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
        primaryTGState = .connecting("Preparing MTProto and sending code...")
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
        if result.isConnected {
            syncTelegramCallConfig()
        }
    }

    public func submitPrimaryTelegramCode(_ code: String) async {
        let previousState = primaryTGState
        guard case .awaitingCode(_, let phoneCodeHash, _, _) = previousState else { return }
        primaryTGNotice = nil
        primaryTGState = .connecting("Verifying code with Telegram...")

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

        if case .error(let msg) = result, msg.contains("Invalid code") || msg.contains("4–8 digits") {
            primaryTGNotice = msg
            primaryTGState = previousState
        } else {
            primaryTGState = result
            if result.isConnected {
                syncTelegramCallConfig()
            }
        }
    }

    public func submitPrimaryTelegram2FA(_ password: String) async {
        let previousState = primaryTGState
        primaryTGNotice = nil
        primaryTGState = .connecting("Verifying 2FA cloud password...")

        let hashValue = try? secretStore.loadSecret(for: .primaryTelegramAPIHash)
        let result = await telegramManager.confirmTwoFactorPassword(
            password,
            role: .primaryContextPlugin,
            apiID: config.primaryTelegramPlugin.apiID,
            apiHash: hashValue,
            phoneNumber: config.primaryTelegramPlugin.phoneNumber,
            sessionName: config.primaryTelegramPlugin.sessionDirectoryName
        )

        if case .error(let msg) = result, msg.contains("Invalid cloud password") || msg.contains("Enter password") {
            primaryTGNotice = msg
            primaryTGState = previousState
        } else {
            primaryTGState = result
            if result.isConnected {
                syncTelegramCallConfig()
            }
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
        syncTelegramCallConfig()
    }

    /// Demo of live task progress in Telegram (ack -> editable message with last 3 commands -> auto-delete -> final summary).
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
                ackText: "Sure, give me a couple of minutes — I'll get on it and report back.",
                initialPhase: .thinking,
                detail: "Analyzing the task"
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

            // The 4th command evicts the 1st — the message always shows the last 3 actions
            let c4 = try await reporter.recordCommand("rg 'ERROR' /workspace/logs/app.log", state: .running, phase: .finalizing)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(700))
            try await reporter.updateCommand(id: c4, state: .succeeded)
            await syncMessages()
            try? await Task.sleep(for: .milliseconds(500))

            _ = try await reporter.finishTask(finalReply: "Done! Checked the last 24 hours of logs: no critical errors found, report saved to /workspace/report.md.")
            await syncMessages()
        } catch {
            statusBanner = "Telegram simulation error: \(error.localizedDescription)"
        }
    }

    // MARK: - Memory Vault (Obsidian Plugin)

    public func initializeMemoryVault() {
        saveConfig()
        do {
            let url = try memoryPlugin.initializeVault(at: config.memoryVaultPlugin.vaultPath)
            memoryStatusMessage = "Vault ready: \(url.path)"
            reloadMemoryVault()
        } catch {
            memoryStatusMessage = "Vault initialization error: \(error.localizedDescription)"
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
            memoryStatusMessage = "Vault read error: \(error.localizedDescription)"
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
            memoryStatusMessage = "Note \"\(title)\" saved"
        } catch {
            memoryStatusMessage = "Note save error: \(error.localizedDescription)"
        }
    }

    // MARK: - Agent Linux VM (Apple Virtualization.framework · UEFI)

    public func refreshVMReadiness() {
        vmReadiness = agentVMPlugin.inspectReadiness(config: config.agentVMPlugin)
        vmSerialLogs = agentVMPlugin.readSerialLogs()
        if !vmState.isActive && !vmState.isBusy {
            if case .error = vmState {
                // Keep the last error visible when refreshing readiness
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
            vmStatusMessage = "Scripts, /workspace, and cloud-init (cidata.iso) updated in \(artifacts.storageDirectory.path)"
            refreshVMReadiness()
        } catch {
            vmState = .error(error.localizedDescription)
            vmStatusMessage = error.localizedDescription
        }
    }

    public func downloadAndInstallUbuntuVM() async {
        guard !vmState.isBusy && !vmState.isRunning else { return }
        saveConfig()
        vmState = .downloadingImage("Preparing to download Ubuntu 24.04 LTS ARM64...")
        vmStatusMessage = "Downloading official Ubuntu 24.04 LTS ARM64 image..."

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
            vmStatusMessage = "Done! Ubuntu 24.04 LTS ARM64 image (\(config.agentVMPlugin.diskSizeGB) GB) and cloud-init installed in \(artifacts.storageDirectory.path)."
            refreshVMReadiness()
        } catch {
            vmState = .error(error.localizedDescription)
            vmStatusMessage = error.localizedDescription
        }
    }

    /// Fully reinstalls the Linux VM: stops the current one, removes the old disk image and EFI state,
    /// re-downloads Ubuntu 24.04 LTS ARM64, and builds a fresh cloud-init (cidata.iso) with automatic GUI setup.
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
        vmGuestStatus = .bootingSystem(detail: "Starting Apple Virtualization hypervisor and UEFI...")
        vmStatusMessage = "Starting Linux VM..."
        do {
            let vaultPath = config.memoryVaultPlugin.enabled ? config.memoryVaultPlugin.vaultPath : nil
            // Ensure cidata.iso and scripts are up to date before starting
            if !vmReadiness.cloudInitISOPresent {
                _ = try? agentVMPlugin.prepareStorageAndScripts(
                    config: config.agentVMPlugin,
                    obsidianVaultPath: vaultPath
                )
            }
            try await agentVMPlugin.startVM(config: config.agentVMPlugin, obsidianVaultPath: vaultPath)
            vmState = .running(startedAt: Date())
            vmGuestStatus = .bootingSystem(detail: "Booting Linux kernel, network, and vsock agent...")
            vmSerialLogs = agentVMPlugin.readSerialLogs()
            vmStatusMessage = "Linux VM started — booting OS and graphical desktop..."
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
                ? "VM entered smart auto-pause (0% CPU). Will wake instantly on a task or when opening the display."
                : "VM hardware-paused (0% CPU). All windows and tabs are preserved in memory."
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
            vmStatusMessage = "Linux VM resumed"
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
        vmGuestStatus = .installingDesktop(detail: "Installing XFCE4, LightDM, and Firefox (~1–2 min)...")
        vmStatusMessage = "Installing desktop environment (XFCE4 + Firefox + xdotool + SPICE)... (~1–2 min)"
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
                vmStatusMessage = "XFCE4 + Firefox desktop installed and running!"
            } else {
                let errDetail = "Desktop installation exited with code \(result.exitCode): \(result.stderr.suffix(220))"
                vmGuestStatus = .error(errDetail)
                vmStatusMessage = errDetail
            }
        } catch {
            let errDetail = "Failed to install desktop: \(error.localizedDescription)"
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
            vmStatusMessage = "Linux VM stopped"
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

                // Don't overwrite .installingDesktop with .cliOnly while a manual GUI install is running
                if self.isInstallingVMDesktop, case .cliOnly = status {
                    // keep .installingDesktop
                } else {
                    self.vmGuestStatus = status
                }

                switch status {
                case .desktopReady(let browser, let toolsInstalling):
                    let browserLabel = browser.map { " · \($0.capitalized)" } ?? ""
                    if toolsInstalling {
                        self.vmStatusMessage = "XFCE4\(browserLabel) desktop ready (CLI tools finishing installation in background)"
                    } else {
                        self.vmStatusMessage = "XFCE4\(browserLabel) desktop ready (auto-pause after \(self.config.agentVMPlugin.idlePauseMinutes) min idle)"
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
                    self.vmStatusMessage = "GUI error: \(detail)"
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

    public func takeOverVMControl(reason: String = "Manual account login / 2FA") {
        vmControlMode = agentVMPlugin.takeOverControl(reason: reason)
        agentVMPlugin.recordActivity()
        vmSerialLogs = agentVMPlugin.readSerialLogs()
        isVMTakeoverSheetPresented = true
        statusBanner = "Linux VM control handed over to you — agent is paused"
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
        statusBanner = "Linux VM control returned to the agent"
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
        sttStatusMessage = "Installing local environment and model \(config.localVoiceSTTPlugin.activeModelID)..."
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
            sttStatusMessage = "Done! Local model \(updated.activeModelID) installed."
        } catch {
            sttStatusMessage = "Installation error: \(error.localizedDescription)"
        }
    }

    public func transcribeLocalAudioFile(url: URL) async {
        guard !isTranscribingVoice else { return }
        isTranscribingVoice = true
        sttStatusMessage = "Transcribing \(url.lastPathComponent) locally..."
        defer { isTranscribingVoice = false }

        do {
            let result = try await localSTTPlugin.transcribeAudio(at: url, config: config.localVoiceSTTPlugin)
            latestTranscript = result
            sttStatusMessage = "Transcribed in \(String(format: "%.2f", result.processingSeconds)) s (\(result.modelID))."

            if config.localVoiceSTTPlugin.saveTranscriptsToMemory && config.memoryVaultPlugin.enabled && !result.text.isEmpty {
                let formatter = ISO8601DateFormatter()
                let title = "Voice \(url.deletingPathExtension().lastPathComponent)"
                _ = try? memoryPlugin.saveNote(
                    title: title,
                    folder: "Voice",
                    body: "File: `\(url.lastPathComponent)`\nModel: `\(result.modelID)`\nDate: \(formatter.string(from: Date()))\n\n\(result.text)",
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
            skillsStatusMessage = "Failed to load skills: \(error.localizedDescription)"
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
            skillsStatusMessage = "Skill \"\(created.name)\" created (/\(created.id))"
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
            skillsStatusMessage = "Skill \"\(saved.name)\" saved"
        } catch {
            skillsStatusMessage = "Failed to save skill: \(error.localizedDescription)"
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
            skillsStatusMessage = "Skill \"\(id)\" deleted"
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
            skillsStatusMessage = "Installed skill \"\(installed.name)\" (/\(installed.id))"
        } catch {
            skillsStatusMessage = error.localizedDescription
        }
    }

    public func installSkillFromURLOrGit(_ rawURL: String) async {
        guard !isInstallingSkill else { return }
        isInstallingSkill = true
        skillsStatusMessage = "Downloading and installing skill..."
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
            skillsStatusMessage = "Installed skill \"\(installed.name)\" (/\(installed.id))"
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
                text: "Started a new conversation: history cleared, active skills and pending approvals reset."
            )

        case .clearHistory:
            telegramChatHistories[chatID] = []
            pendingHostCommands.removeValue(forKey: chatID)
            syncTelegramCallConfig(chatID: chatID)
            let pinnedCount = activeChatSkills[chatID]?.count ?? 0
            let suffix = pinnedCount > 0 ? " Active skills (\(pinnedCount)) preserved." : ""
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Conversation history cleared.\(suffix)"
            )

        case .cancel:
            if let pending = pendingHostCommands.removeValue(forKey: chatID) {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Cancelled pending Mac command: `\(pending.command)`."
                )
            } else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "No active commands waiting for confirmation."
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
            let primaryTGStatus: String
            if !config.primaryTelegramPlugin.enabled {
                primaryTGStatus = "Disabled"
            } else if primaryTGState.isConnected {
                primaryTGStatus = "Connected (read-only, max \(config.primaryTelegramPlugin.maxContextMessagesPerChat) msgs/chat, \(config.primaryTelegramPlugin.excludedChatFilters.count) exclusions)"
            } else {
                primaryTGStatus = primaryTGState.label
            }
            let text = """
            OpenBot Status:
            • AI: \(config.ai.provider.displayName) · `\(config.ai.primaryModel)`
            • Background model: `\(config.ai.backgroundModel)`
            • Primary Telegram (Context): \(primaryTGStatus)
            • Linux VM: \(vmState.label)
            • Local STT: \(sttEnvironment.isReadyToTranscribe ? "Ready (\(config.localVoiceSTTPlugin.activeModelID))" : "Not configured")
            • Memory (Obsidian): \(config.memoryVaultPlugin.enabled ? "\(memoryGraph.notes.count) notes, \(memoryGraph.edges.count) links" : "Disabled")
            • Skills: \(enabledSkills.count) enabled / \(skills.count) total\(activeSummary.isEmpty ? "" : " (active: \(activeSummary))")
            • Mac Security: \(config.security.commandRiskCheckEnabled ? "Enabled" : "Disabled")
            • Chat context: \(historyCount) msgs
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .model(let newModel):
            guard let newModel, !newModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: """
                    Current models (\(config.ai.provider.displayName)):
                    • Primary: `\(config.ai.primaryModel)`
                    • Background: `\(config.ai.backgroundModel)`

                    To switch the primary model, send:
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
                text: "Primary model switched to `\(cleaned)` and saved."
            )

        case .memory(let query):
            guard config.memoryVaultPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Memory plugin (Obsidian Vault) is disabled in settings.")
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
                    _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Nothing found in Obsidian Vault for \"\(query)\".")
                } else {
                    let list = matches.prefix(8).map { note in
                        let snippet = note.content.replacingOccurrences(of: "\n", with: " ").prefix(90)
                        return "• \(note.title): \(snippet)"
                    }.joined(separator: "\n")
                    _ = try? await telegramDaemon.sendMessage(
                        chatID: chatID,
                        text: "Found in memory (\(matches.count)):\n\(list)"
                    )
                }
            } else {
                let recent = memoryGraph.notes.prefix(8).map { "• \($0.title)" }.joined(separator: "\n")
                let body = recent.isEmpty ? "No notes yet." : "Recent notes:\n\(recent)"
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Obsidian Vault: \(memoryGraph.notes.count) notes, \(memoryGraph.edges.count) links.\n\(body)\n\nSearch: `/memory <query>` · Save: `/remember <text>`"
                )
            }

        case .remember(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Usage: `/remember <fact or note>`")
                return
            }
            guard config.memoryVaultPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Memory plugin (Obsidian Vault) is disabled.")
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
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Saved to Obsidian Vault: \"\(title)\".")
            } catch {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Failed to save note: \(error.localizedDescription)")
            }

        case .mail(let query):
            guard config.personalConnectorsPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Mail, Calendar & Notes plugin is disabled. Enable it in OpenBot → Connectors.")
                return
            }
            await telegramDaemon.sendTyping(chatID: chatID)
            let result = await connectorsPlugin.fetchMail(
                query: query,
                config: config.personalConnectorsPlugin,
                secretStore: secretStore
            )
            let summary = PersonalConnectorsPlugin.formatMailSummary(result.items, warnings: result.warnings, query: query)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: summary)

        case .calendar(let days):
            guard config.personalConnectorsPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Mail, Calendar & Notes plugin is disabled. Enable it in OpenBot → Connectors.")
                return
            }
            await telegramDaemon.sendTyping(chatID: chatID)
            let lookahead = days ?? config.personalConnectorsPlugin.appleCalendarLookaheadDays
            let result = await connectorsPlugin.fetchCalendarEvents(
                days: lookahead,
                config: config.personalConnectorsPlugin,
                secretStore: secretStore
            )
            let summary = PersonalConnectorsPlugin.formatCalendarSummary(result.items, warnings: result.warnings, days: lookahead)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: summary)

        case .notes(let query):
            guard config.personalConnectorsPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Mail, Calendar & Notes plugin is disabled. Enable it in OpenBot → Connectors.")
                return
            }
            await telegramDaemon.sendTyping(chatID: chatID)
            let result = await connectorsPlugin.fetchNotes(
                query: query,
                config: config.personalConnectorsPlugin
            )
            let summary = PersonalConnectorsPlugin.formatNotesSummary(result.items, warnings: result.warnings, query: query)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: summary)

        case .vm(let sub):
            switch sub {
            case .status:
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Linux VM: \(vmState.label)\nControl mode: \(vmControlMode.label)\nCommands: `/vm start`, `/vm pause`, `/vm resume`, `/vm stop`"
                )
            case .start:
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Starting Linux VM...")
                await startAgentVM()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            case .pause:
                await pauseAgentVM(automatic: false)
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            case .resume:
                await resumeAgentVM()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            case .stop:
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Stopping Linux VM...")
                await stopAgentVM()
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Linux VM: \(vmState.label)")
            }

        case .call(let purpose):
            let finalPurpose = purpose?.isEmpty == false ? purpose! : "Owner-requested call (/call)"
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Calling you on Telegram...")
            await initiateCallToOwner(chatID: chatID, purpose: finalPurpose)

        case .skills(let sub):
            await handleTelegramSkillsSubcommand(sub, chatID: chatID)

        case .useSkill(let id, let prompt):
            guard config.skillsPlugin.enabled else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skills system is disabled in OpenBot settings.")
                return
            }
            guard let skill = skills.first(where: { $0.id.lowercased() == id.lowercased() }) else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Skill `\(id)` not found. Check installed skills with `/skills` or browse the catalog with `/skills catalog`."
                )
                return
            }
            guard skill.isEnabled else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Skill `\(skill.id)` is disabled. Enable it with: `/skills enable \(skill.id)`."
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
                    text: "Skill \"\(skill.name)\" (`/\(skill.id)`) activated for this chat.\nTo deactivate: `/use off`."
                )
            }

        case .unuseSkill(let id):
            if let id, !id.isEmpty {
                activeChatSkills[chatID]?.removeAll { $0.lowercased() == id.lowercased() }
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `\(id)` unpinned from this chat.")
            } else {
                activeChatSkills.removeValue(forKey: chatID)
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "All active skills cleared for this chat.")
            }

        case .invokeSkill(let id, let prompt):
            guard let skill = skills.first(where: { $0.isEnabled && $0.id.lowercased() == id.lowercased() }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `\(id)` not found or disabled.")
                return
            }
            let effectivePrompt = (prompt?.isEmpty == false)
                ? prompt!
                : "Execute skill \"\(skill.name)\" (/\(skill.id)) according to its instructions."
            await executeMainAgentTurn(chatID: chatID, userMessage: effectivePrompt, allowOutgoingCall: true, extraSkillIDs: [skill.id])

        case .unknown(let cmd):
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Unknown command `\(cmd)`. Send `/help` for available commands or `/skills` to list skills."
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
                No skills installed yet.
                • Browse built-in catalog: `/skills catalog`
                • Install a preset skill: `/skills install daily-briefing`
                • Install from URL/Git: `/skills install <url>`
                • Create your own: `/skills new <id> | <name> | <description>`
                """
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)
                return
            }
            let lines = skills.map { s -> String in
                let status: String
                if !s.isEnabled {
                    status = "[off]"
                } else if s.alwaysActive {
                    status = "[always]"
                } else if pinned.contains(s.id) {
                    status = "[active]"
                } else {
                    status = "[ready]"
                }
                return "• `/\(s.id)` \(status) — \(s.name): \(String(s.description.prefix(80)))"
            }.joined(separator: "\n")
            let text = """
            Installed skills (\(skills.count)):
            \(lines)

            Manage: `/use <id>`, `/skills catalog`, `/skills install <preset|URL>`, `/skills info <id>`
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .catalog:
            let installedIDs = Set(skills.map(\.id))
            let lines = SkillManager.starterPresets.map { preset in
                let mark = installedIDs.contains(preset.id) ? " ✓" : ""
                return "• `\(preset.id)`\(mark) (\(preset.category)) — \(preset.name): \(preset.description)"
            }.joined(separator: "\n")
            let text = """
            Built-in OpenBot Skills Catalog:
            \(lines)

            Install any skill: `/skills install <id>` (e.g. `/skills install daily-briefing`)
            """
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: text)

        case .install(let target):
            guard !target.isEmpty else {
                _ = try? await telegramDaemon.sendMessage(
                    chatID: chatID,
                    text: "Specify a preset or URL/Git: `/skills install daily-briefing` or `/skills install https://.../SKILL.md`"
                )
                return
            }
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Installing skill `\(target)`...")
            await installSkillFromURLOrGit(target)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: skillsStatusMessage ?? "Done.")

        case .enable(let id):
            guard skills.contains(where: { $0.id.lowercased() == id }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `\(id)` not found.")
                return
            }
            setSkillEnabled(id, enabled: true)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `/\(id)` enabled.")

        case .disable(let id):
            guard skills.contains(where: { $0.id.lowercased() == id }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `\(id)` not found.")
                return
            }
            setSkillEnabled(id, enabled: false)
            activeChatSkills[chatID]?.removeAll { $0.lowercased() == id }
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `/\(id)` disabled.")

        case .info(let id):
            guard let skill = skills.first(where: { $0.id.lowercased() == id }) else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Skill `\(id)` not found.")
                return
            }
            let preview = String(skill.instructions.prefix(600))
            let text = """
            Skill: \(skill.name) (`/\(skill.id)`)
            Status: \(skill.isEnabled ? (skill.alwaysActive ? "Enabled (always active)" : "Enabled") : "Disabled")
            Source: \(skill.source.displayName) · v\(skill.version)
            Description: \(skill.description)

            Instructions:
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
                    text: "Format: `/skills new <id> | <name> | <description and instructions>`\nOr just ask the agent in plain text: \"Create a skill for ...\""
                )
                return
            }
            let slug = parts[0]
            let name = parts[1].isEmpty ? slug : parts[1]
            let desc = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : "Custom skill \(name)"
            let body = parts.count >= 4 && !parts[3].isEmpty ? parts[3] : "# \(name)\n\n\(desc)"
            createSkill(slug: slug, name: name, description: desc, instructions: body)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: skillsStatusMessage ?? "Skill created.")

        case .delete(let id):
            guard !id.isEmpty else {
                _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "Specify a skill ID: `/skills delete <id>`")
                return
            }
            deleteSkill(id: id)
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: skillsStatusMessage ?? "Skill deleted.")
        }
    }

    private func compactChatHistory(chatID: String) async {
        let current = telegramChatHistories[chatID] ?? []
        guard current.count >= 4 else {
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Context is already compact (\(current.count) msgs)."
            )
            return
        }

        let aiKey = try? secretStore.loadSecret(for: .aiProviderAPIKey)
        if config.ai.provider != .ollama && (aiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            _ = try? await telegramDaemon.sendMessage(chatID: chatID, text: "No AI API key configured for context compaction.")
            return
        }

        await telegramDaemon.sendTyping(chatID: chatID)
        var summaryConfig = config.ai
        if !config.ai.backgroundModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            summaryConfig.primaryModel = config.ai.backgroundModel
        }

        let transcript = current.map { msg in
            let who = msg.role == "user" ? "User" : "Agent"
            return "\(who): \(String(msg.content.prefix(500)))"
        }.joined(separator: "\n")

        do {
            let summary = try await openRouterClient.completeChat(
                config: summaryConfig,
                apiKey: aiKey,
                messages: [
                    ChatMessage(role: "system", content: "Compress the conversation history into a concise structured summary (facts, agreements, open tasks) under 800 characters."),
                    ChatMessage(role: "user", content: transcript)
                ],
                maxTokens: 400
            )
            telegramChatHistories[chatID] = [
                ChatMessage(role: "assistant", content: "[Compacted summary of previous conversation]\n\(summary)")
            ]
            syncTelegramCallConfig(chatID: chatID)
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Context compacted (\(current.count) → 1 summary):\n\n\(summary)"
            )
        } catch {
            _ = try? await telegramDaemon.sendMessage(
                chatID: chatID,
                text: "Failed to compact context: \(error.localizedDescription)"
            )
        }
    }

    // MARK: - Personal Connectors (Apple Mail/Calendar/Notes + Google Gmail/Calendar)

    public func refreshConnectorPermissions() {
        appleCalendarPermission = connectorsPlugin.apple.calendarAuthorizationState()
    }

    public func requestAppleCalendarAccess() async {
        let updated = await connectorsPlugin.apple.requestCalendarAccess()
        appleCalendarPermission = updated
        if updated.isReadable {
            connectorsStatusMessage = "Apple Calendar access granted."
            statusBanner = "Apple Calendar access granted"
        } else {
            connectorsStatusMessage = "Apple Calendar permission: \(updated.rawValue). Check System Settings → Privacy & Security → Calendars."
        }
    }

    public func syncPersonalConnectors() async {
        guard config.personalConnectorsPlugin.enabled else {
            connectorsStatusMessage = "Enable the Mail, Calendar & Notes plugin first."
            return
        }
        isSyncingConnectors = true
        connectorsStatusMessage = "Syncing connected sources..."
        defer { isSyncingConnectors = false }

        refreshConnectorPermissions()
        let result = await connectorsPlugin.syncAll(
            config: config.personalConnectorsPlugin,
            secretStore: secretStore
        )
        connectorMail = result.mail
        connectorEvents = result.events
        connectorNotes = result.notes
        connectorWarnings = result.warnings
        connectorLastSyncedAt = result.syncedAt

        let total = result.mail.count + result.events.count + result.notes.count
        if result.warnings.isEmpty {
            connectorsStatusMessage = "Synced \(result.mail.count) emails, \(result.events.count) events, \(result.notes.count) notes."
            statusBanner = "Connectors synced (\(total) items)"
        } else {
            connectorsStatusMessage = "Synced with \(result.warnings.count) warning(s)."
        }
    }

    public func startGoogleOAuthSignIn() async {
        let clientID = config.personalConnectorsPlugin.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            connectorsStatusMessage = PersonalConnectorError.googleClientIDMissing.localizedDescription
            return
        }

        isAuthenticatingGoogle = true
        connectorsStatusMessage = "Opening Google Sign-In in your browser..."
        defer { isAuthenticatingGoogle = false }

        let clientSecret = try? secretStore.loadSecret(for: .googleOAuthClientSecret)
        do {
            let email = try await connectorsPlugin.google.performInteractiveOAuth(
                clientID: clientID,
                clientSecret: clientSecret,
                readOnly: config.personalConnectorsPlugin.readOnlyEnforced,
                secretStore: secretStore,
                openAuthURL: { url in
                    _ = await MainActor.run {
                        NSWorkspace.shared.open(url)
                    }
                }
            )
            if !email.isEmpty {
                config.personalConnectorsPlugin.googleAccountEmail = email
            }
            if !config.personalConnectorsPlugin.gmailEnabled && !config.personalConnectorsPlugin.googleCalendarEnabled {
                config.personalConnectorsPlugin.gmailEnabled = true
                config.personalConnectorsPlugin.googleCalendarEnabled = true
            }
            saveConfig()
            refreshSecretFlags()
            connectorsStatusMessage = email.isEmpty
                ? "Google account connected."
                : "Connected Google account: \(email)"
            statusBanner = "Google account connected"
        } catch {
            connectorsStatusMessage = error.localizedDescription
        }
    }

    public func disconnectGoogleAccount() {
        try? secretStore.deleteSecret(for: .googleOAuthAccessToken)
        try? secretStore.deleteSecret(for: .googleOAuthRefreshToken)
        config.personalConnectorsPlugin.googleAccountEmail = ""
        saveConfig()
        refreshSecretFlags()
        connectorMail.removeAll { $0.source == .gmail }
        connectorEvents.removeAll { $0.source == .googleCalendar }
        connectorsStatusMessage = "Disconnected Google account and cleared OAuth tokens from Keychain."
        statusBanner = "Google account disconnected"
    }
}
