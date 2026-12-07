import Foundation
import Testing
@testable import OpenBotCore

@Suite("OpenBotCore Unit Tests")
struct OpenBotCoreTests {

    @Test("ConfigStore saves and reloads AppConfig cleanly")
    func testConfigStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-config-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConfigStore(configURL: tempDir.appendingPathComponent("config.json"))
        var config = AppConfig()
        config.ai.primaryModel = "anthropic/claude-opus-4"
        config.realtimeVoice.provider = .openAIRealtime
        config.realtimeVoice.voice = "coral"
        config.primaryTelegramPlugin.enabled = true

        try store.save(config)
        let loaded = store.load()
        #expect(loaded == config)
    }

    @Test("InMemorySecretStore saves, reads, and deletes secrets")
    func testSecretStoreLifecycle() throws {
        let secrets = InMemorySecretStore()
        #expect(!secrets.hasSecret(for: .aiProviderAPIKey))

        try secrets.saveSecret("sk-or-test-123", for: .aiProviderAPIKey)
        #expect(secrets.hasSecret(for: .aiProviderAPIKey))
        #expect(try secrets.loadSecret(for: .aiProviderAPIKey) == "sk-or-test-123")

        try secrets.deleteSecret(for: .aiProviderAPIKey)
        #expect(!secrets.hasSecret(for: .aiProviderAPIKey))
    }

    @Test("ObsidianVaultPlugin initializes vault, parses wikilinks, tags, and backlinks")
    func testObsidianVaultGraph() throws {
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-vault-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        let plugin = ObsidianVaultPlugin()
        _ = try plugin.initializeVault(at: tempVault.path)

        _ = try plugin.saveNote(
            title: "Звонки через Grok",
            folder: "Проекты",
            body: "Используем xAI Realtime для голоса #voice #grok и связываем с [[Индекс памяти|главной]].",
            tags: ["realtime"],
            links: ["Правила коммуникации"],
            inVaultAt: tempVault.path
        )

        let graph = try plugin.loadGraph(at: tempVault.path)
        #expect(graph.notes.count >= 5)

        let grokNote = try #require(graph.notes.first(where: { $0.id == "Звонки через Grok" }))
        #expect(grokNote.tags.contains("realtime"))
        #expect(grokNote.tags.contains("voice"))
        #expect(grokNote.tags.contains("grok"))
        #expect(grokNote.outgoingLinks.contains("Индекс памяти"))
        #expect(grokNote.outgoingLinks.contains("Правила коммуникации"))

        let indexBacklinks = graph.backlinks(for: "Индекс памяти")
        #expect(indexBacklinks.contains("Звонки через Grok"))
    }

    @Test("CommandRiskEvaluator flags dangerous commands and honors safe read-only policy")
    func testCommandRiskEvaluator() {
        let evaluator = CommandRiskEvaluator()
        let strictConfig = CoreSecurityConfig(
            commandRiskCheckEnabled: true,
            useLLMRiskEvaluator: false,
            autoApproveSafeReadOnly: true
        )

        let safe = evaluator.evaluateHeuristically(command: "git status", securityConfig: strictConfig)
        #expect(safe.level == .safe)
        #expect(!safe.requiresConfirmation)

        let high = evaluator.evaluateHeuristically(command: "cat ~/.ssh/id_ed25519", securityConfig: strictConfig)
        #expect(high.level == .high)
        #expect(high.requiresConfirmation)

        let critical = evaluator.evaluateHeuristically(command: "rm -rf /", securityConfig: strictConfig)
        #expect(critical.level == .critical)
        #expect(critical.requiresConfirmation)

        let disabledConfig = CoreSecurityConfig(commandRiskCheckEnabled: false)
        let bypassed = evaluator.evaluateHeuristically(command: "rm -rf /tmp/test", securityConfig: disabledConfig)
        #expect(!bypassed.requiresConfirmation)
    }

    @Test("RealtimeVoiceService respects quiet hours and call escalation policy")
    func testRealtimeVoiceQuietHoursAndEscalation() {
        let service = RealtimeVoiceService()
        let config = RealtimeVoiceConfig(
            enabled: true,
            provider: .xaiGrokRealtime,
            escalationPolicy: .messageThenCallIfUrgent,
            quietHours: QuietHoursConfig(enabled: true, startHour: 23, endHour: 8, allowCriticalCalls: false),
            escalationDelayMinutes: 10
        )

        let validationMissingKey = service.validate(config: config, hasAPIKey: false)
        #expect(!validationMissingKey.isReady)

        let validationReady = service.validate(config: config, hasAPIKey: true)
        #expect(validationReady.isReady)

        // В 02:00 тихие часы -> звонок откладывается
        let nightDecision = service.evaluateProactiveCall(
            config: config,
            isUrgent: true,
            currentHour: 2,
            minutesSinceUnansweredMessage: 30
        )
        if case .deferToSilentMessage = nightDecision {
            #expect(true)
        } else {
            Issue.record("Expected deferToSilentMessage during quiet hours")
        }

        // В 14:00 после 15 мин без ответа на срочное -> звонок разрешён
        let dayDecision = service.evaluateProactiveCall(
            config: config,
            isUrgent: true,
            currentHour: 14,
            minutesSinceUnansweredMessage: 15
        )
        if case .allowCall = dayDecision {
            #expect(true)
        } else {
            Issue.record("Expected allowCall after escalation delay during daytime")
        }
    }

    @Test("TelegramAccountManager validates credentials and transitions auth state cleanly")
    func testTelegramAuthFlow() throws {
        let tempSessions = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-sessions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempSessions) }

        let manager = TelegramAccountManager(baseSessionDirectory: tempSessions)

        let invalid = manager.beginAuthorization(
            role: .secondaryAgent,
            apiID: "not-a-number",
            apiHashPresent: false,
            phoneNumber: "123",
            sessionName: "secondary"
        )
        if case .missingCredentials = invalid {
            #expect(true)
        } else {
            Issue.record("Expected missingCredentials state")
        }

        let awaiting = manager.beginAuthorization(
            role: .secondaryAgent,
            apiID: "123456",
            apiHashPresent: true,
            phoneNumber: "+79991234567",
            sessionName: "secondary"
        )
        #expect(awaiting == .awaitingCode(phoneNumber: "+79991234567"))

        let connected = manager.submitAuthCode("12345", role: .secondaryAgent, phoneNumber: "+79991234567", requires2FA: false)
        #expect(connected.isConnected)
    }
}
