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

        let connected = manager.submitAuthCode(
            "12345",
            role: .secondaryAgent,
            apiID: "123456",
            phoneNumber: "+79991234567",
            sessionName: "secondary",
            requires2FA: false
        )
        #expect(connected.isConnected)

        // Без реального файла telethon.session восстановление в продакшн-режиме должно возвращать .disconnected
        let missingSessionFile = manager.restoreConnectionState(
            role: .secondaryAgent,
            apiID: "123456",
            apiHashPresent: true,
            phoneNumber: "+7 999 123-45-67",
            sessionName: "secondary",
            requireRealSessionFile: true
        )
        #expect(missingSessionFile == .disconnected)

        // Проверка восстановления сессии по метаданным (оффлайн-режим теста)
        let restored = manager.restoreConnectionState(
            role: .secondaryAgent,
            apiID: "123456",
            apiHashPresent: true,
            phoneNumber: "+7 999 123-45-67",
            sessionName: "secondary",
            requireRealSessionFile: false
        )
        #expect(restored.isConnected)

        // Проверка генерации MTProto bridge скрипта (Telethon)
        let bridgeScript = manager.generateBridgeScript()
        #expect(bridgeScript.contains("send_code_request"))
        #expect(bridgeScript.contains("SessionPasswordNeededError"))
        #expect(bridgeScript.contains("OPENBOT_TG_JSON:"))

        // Проверка защиты от совпадения номеров вторичного и основного аккаунта
        let duplicate = manager.beginAuthorization(
            role: .primaryContextPlugin,
            apiID: "654321",
            apiHashPresent: true,
            apiHashValue: "0123456789abcdef0123456789abcdef",
            phoneNumber: "+7 (999) 123-45-67",
            otherAccountPhone: "+79991234567",
            sessionName: "primary"
        )
        if case .missingCredentials(let reason) = duplicate {
            #expect(reason.contains("один и тот же номер"))
        } else {
            Issue.record("Expected duplicate phone rejection")
        }

        // Проверка валидации 32-hex API Hash
        #expect(manager.isValidAPIHash("0123456789abcdef0123456789abcdef"))
        #expect(!manager.isValidAPIHash("too-short-hash"))

        // Проверка очистки сессии при отключении
        manager.disconnect(sessionName: "secondary")
        let afterDisconnect = manager.restoreConnectionState(
            role: .secondaryAgent,
            apiID: "123456",
            apiHashPresent: true,
            phoneNumber: "+79991234567",
            sessionName: "secondary"
        )
        #expect(afterDisconnect == .disconnected)
    }

    @Test("OpenRouterModelInfo decodes OpenAI/Ollama models without name and Anthropic display_name")
    func testModelInfoFlexibleDecoding() throws {
        let openaiJSON = Data(#"{"id":"gpt-4o-mini"}"#.utf8)
        let decodedOpenAI = try JSONDecoder().decode(OpenRouterModelInfo.self, from: openaiJSON)
        #expect(decodedOpenAI.id == "gpt-4o-mini")
        #expect(decodedOpenAI.name == "gpt-4o-mini")

        let anthropicJSON = Data(#"{"id":"claude-sonnet-4-20250514","display_name":"Claude Sonnet 4"}"#.utf8)
        let decodedAnthropic = try JSONDecoder().decode(OpenRouterModelInfo.self, from: anthropicJSON)
        #expect(decodedAnthropic.name == "Claude Sonnet 4")
    }

    @Test("DecisionResponse decodes Gemini Decisions API noul + choice + zero output tokens")
    func testDecisionResponseDecoding() throws {
        let json = """
        {
          "answers": {
            "risk_level": {
              "type": "choice",
              "choice": "high",
              "confidence": 0.94,
              "probabilities": {"safe": 0.01, "low": 0.01, "medium": 0.03, "high": 0.94, "critical": 0.01}
            },
            "touches_secrets": {
              "type": "noul",
              "noul": 0.96,
              "confidence": 0.96
            }
          },
          "usageMetadata": {
            "promptTokenCount": 88,
            "candidatesTokenCount": 0,
            "totalTokenCount": 88
          }
        }
        """
        let decoded = try JSONDecoder().decode(DecisionResponse.self, from: Data(json.utf8))
        #expect(decoded.answers["risk_level"]?.choice == "high")
        #expect(decoded.answers["risk_level"]?.confidence == 0.94)
        #expect(decoded.answers["touches_secrets"]?.noul == 0.96)
        #expect(decoded.usageMetadata?.candidatesTokenCount == 0)

        // Проверка формата OpenRouter /api/alpha/decisions (answers как массив + probabilities как массив)
        let openRouterJSON = """
        {
          "answers": [
            { "name": "is_healthcheck", "type": "noul", "noul": 0.97, "confidence": 0.95 },
            {
              "name": "risk_level",
              "type": "choice",
              "choice": "medium",
              "probabilities": [
                { "value": "low", "probability": 0.08 },
                { "value": "medium", "probability": 0.87 },
                { "value": "high", "probability": 0.05 }
              ],
              "confidence": 0.87
            }
          ],
          "usage": { "prompt_tokens": 64, "completion_tokens": 0, "total_tokens": 64 }
        }
        """
        let decodedOR = try JSONDecoder().decode(DecisionResponse.self, from: Data(openRouterJSON.utf8))
        #expect(decodedOR.answers["is_healthcheck"]?.noul == 0.97)
        #expect(decodedOR.answers["risk_level"]?.choice == "medium")
        #expect(decodedOR.answers["risk_level"]?.probabilities?["medium"] == 0.87)
        #expect(decodedOR.usageMetadata?.candidatesTokenCount == 0)
    }

    @Test("TelegramLiveProgressReporter sends ack, edits live status with last 3 commands, and deletes on finish")
    func testTelegramLiveProgressLifecycle() async throws {
        let transport = InMemoryTelegramTransport()
        let reporter = TelegramLiveProgressReporter(transport: transport, maxVisibleCommands: 3)

        let snap = try await reporter.beginTask(
            chatID: "chat_42",
            ackText: "Хорошо, пару минут — сделаю и сообщу.",
            initialPhase: .thinking
        )
        #expect(snap.ackMessageID != nil)
        #expect(snap.statusMessageID != nil)

        let c1 = try await reporter.recordCommand("cmd_one", state: .running)
        try await reporter.updateCommand(id: c1, state: .succeeded)
        _ = try await reporter.recordCommand("cmd_two", state: .succeeded)
        _ = try await reporter.recordCommand("cmd_three", state: .succeeded)
        _ = try await reporter.recordCommand("cmd_four", state: .running)

        let midVisible = await transport.visibleMessages()
        #expect(midVisible.count == 2)
        let statusMsg = try #require(midVisible.last)
        #expect(!statusMsg.text.contains("cmd_one"))
        #expect(statusMsg.text.contains("cmd_two"))
        #expect(statusMsg.text.contains("cmd_three"))
        #expect(statusMsg.text.contains("cmd_four"))
        #expect(statusMsg.editCount >= 4)

        _ = try await reporter.finishTask(finalReply: "Готово!")
        let finalVisible = await transport.visibleMessages()
        // Временное статус-сообщение удалено — остались только ack и финальный ответ
        #expect(finalVisible.count == 2)
        #expect(finalVisible[0].text == "Хорошо, пару минут — сделаю и сообщу.")
        #expect(finalVisible[1].text == "Готово!")
    }

    @Test("AgentVMPlugin provisions workspace, sparse disk, bootstrap, guest vsock agent, and enforces risk guard")
    func testAgentVMProvisioningAndRiskGuard() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-vm-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vmConfig = AgentVMPluginConfig(
            enabled: true,
            vmName: "test-openbot-vm",
            cpuCount: 2,
            memoryGB: 2,
            diskSizeGB: 4,
            networkMode: .nat,
            sharedWorkspacePath: tempRoot.appendingPathComponent("workspace").path,
            vmStoragePath: tempRoot.appendingPathComponent("storage").path,
            enforceRiskGuardInsideVM: true
        )

        let vmPlugin = AgentVMPlugin()
        let artifacts = try vmPlugin.prepareStorageAndScripts(config: vmConfig)
        #expect(FileManager.default.fileExists(atPath: artifacts.rootDiskURL.path))
        #expect(FileManager.default.fileExists(atPath: artifacts.bootstrapScriptURL.path))
        #expect(FileManager.default.fileExists(atPath: artifacts.guestAgentScriptURL.path))
        #expect(FileManager.default.fileExists(atPath: artifacts.cloudInitMetaURL.path))
        // Пустой zero-filled rootfs.img НЕ должен считаться загрузочной ОС
        #expect(!vmPlugin.isBootableDiskImage(at: artifacts.rootDiskURL))
        // cloud-init NoCloud ISO должен собираться через hdiutil
        let isoURL = try #require(artifacts.cloudInitISOURL)
        #expect(FileManager.default.fileExists(atPath: isoURL.path))

        let cloudInit = try String(contentsOf: artifacts.cloudInitMetaURL, encoding: .utf8)
        #expect(cloudInit.contains("openbot-vm-agent.service"))
        #expect(cloudInit.contains("/opt/openbot/openbot-vm-agent.py"))

        let bootstrap = try String(contentsOf: artifacts.bootstrapScriptURL, encoding: .utf8)
        #expect(bootstrap.contains("virtiofs workspace /workspace"))
        #expect(bootstrap.contains("playwright"))

        // Критическая команда должна быть заблокирована Risk Guard ещё до отправки в VM
        let blocked = await vmPlugin.executeCommandInVM(
            "rm -rf /",
            config: vmConfig,
            securityConfig: CoreSecurityConfig(),
            riskEvaluator: CommandRiskEvaluator()
        )
        #expect(!blocked.executed)
        #expect(blocked.riskAssessment?.level == .critical)
    }

    @Test("LocalVoiceSTTPlugin defaults to Parakeet v3 MLX and generates valid runner script")
    func testLocalVoiceSTTPluginDefaults() {
        let sttConfig = LocalVoiceSTTPluginConfig()
        #expect(sttConfig.modelPreset == .parakeetTDTv3)
        #expect(sttConfig.activeModelID == "mlx-community/parakeet-tdt-0.6b-v3")
        #expect(sttConfig.modelPreset.backendPackage == "parakeet-mlx")

        let plugin = LocalVoiceSTTPlugin()
        let script = plugin.generateRunnerScript()
        #expect(script.contains("parakeet_mlx"))
        #expect(script.contains("OPENBOT_STT_JSON:"))
        #expect(script.contains("mlx_whisper"))
    }

    @Test("Decision Action Guard detects liquid/d1.3-ultra, host file risks, and login handover")
    func testDecisionActionGuardAndHumanTakeover() async throws {
        #expect(DecisionModelClient.isKnownDecisionModel("liquid/d1.3-ultra"))
        #expect(DecisionModelClient.isKnownDecisionModel("google/gemini-decision-1"))
        #expect(!DecisionModelClient.isKnownDecisionModel("anthropic/claude-sonnet-4"))

        let evaluator = CommandRiskEvaluator()
        var decisionCfg = DecisionModelConfig()
        decisionCfg.enabled = false // проверяем локальный слой без сетевого вызова

        let loginResult = await evaluator.evaluateAgentAction(
            category: .vmActionOrBrowser,
            actionDescription: "Open https://github.com/login and enter 2FA code",
            securityConfig: CoreSecurityConfig(),
            aiConfig: AIRoutingConfig(),
            apiKey: nil,
            decisionConfig: decisionCfg,
            decisionAPIKey: nil
        )
        #expect(loginResult.verdict == .handoverToHuman)
        #expect(loginResult.level >= .high)

        let hostFileResult = await evaluator.evaluateAgentAction(
            category: .hostFileSystemChange,
            actionDescription: "Overwrite ~/.zshrc with custom PATH",
            securityConfig: CoreSecurityConfig(),
            aiConfig: AIRoutingConfig(),
            apiKey: nil,
            decisionConfig: decisionCfg,
            decisionAPIKey: nil
        )
        #expect(hostFileResult.level >= .high)
        #expect(hostFileResult.verdict == .requireConfirmation)

        // Проверка Human Takeover паузы, автоустановки GUI + браузера и протокола готовности в AgentVMPlugin
        let vmPlugin = AgentVMPlugin()
        let vmConfig = AgentVMPluginConfig()
        let bootstrap = vmPlugin.generateBootstrapScript(config: vmConfig)
        #expect(bootstrap.contains("openbot-gui-setup.sh"))
        #expect(bootstrap.contains("DPkg::Lock::Timeout=300"))

        let desktopSetup = vmPlugin.generateDesktopSetupScript()
        #expect(desktopSetup.contains("spice-vdagent"))
        #expect(desktopSetup.contains("xfce4-session"))
        #expect(desktopSetup.contains("lightdm"))
        #expect(desktopSetup.contains("autologin-session=xfce"))
        #expect(desktopSetup.contains("AccelMethod"))
        #expect(desktopSetup.contains("firefox"))
        #expect(desktopSetup.contains("xdotool"))

        let guestAgent = vmPlugin.generateGuestAgentPythonScript()
        #expect(guestAgent.contains("handle_status"))
        #expect(guestAgent.contains("xorg_running"))
        #expect(guestAgent.contains("desktop_running"))

        let cloudInit = vmPlugin.generateCloudInitUserData(config: vmConfig, hasVault: false)
        #expect(cloudInit.contains("/opt/openbot/openbot-gui-setup.sh"))

        #expect(AgentVMGuestStatus.bootingSystem(detail: "boot").isBootingOrPreparing)
        #expect(!AgentVMGuestStatus.bootingSystem(detail: "boot").isDesktopReady)
        #expect(AgentVMGuestStatus.desktopReady(browserName: "firefox", toolsInstalling: false).isDesktopReady)
        #expect(!AgentVMGuestStatus.desktopReady(browserName: "firefox", toolsInstalling: false).isBootingOrPreparing)

        _ = vmPlugin.takeOverControl(reason: "Вход в аккаунт")
        #expect(vmPlugin.currentControlMode().isHumanInControl)
        let paused = await vmPlugin.executeCommandInVM(
            "ls /workspace",
            config: vmConfig,
            securityConfig: CoreSecurityConfig(),
            riskEvaluator: evaluator
        )
        #expect(!paused.executed)
        #expect(paused.exitCode == -2)

        _ = vmPlugin.releaseControlBackToAgent()
        #expect(!vmPlugin.currentControlMode().isHumanInControl)
    }

    @Test("HostCommandExecutor classifies, evaluates, blocks critical, and runs approved host commands")
    func testHostCommandExecutorAndApprovalParser() async {
        let executor = HostCommandExecutor()

        #expect(executor.classifyCategory(for: "open https://youtube.com") == .hostAppOrSystemControl)
        #expect(executor.classifyCategory(for: "rm ~/Desktop/tmp.txt") == .hostFileSystemChange)
        #expect(executor.classifyCategory(for: "echo hello") == .hostTerminalCommand)

        let securityCfg = CoreSecurityConfig(
            commandRiskCheckEnabled: true,
            useLLMRiskEvaluator: false,
            autoApproveSafeReadOnly: true
        )
        var decisionCfg = DecisionModelConfig()
        decisionCfg.enabled = false

        let openAssessment = await executor.evaluate(
            command: "open https://youtube.com",
            securityConfig: securityCfg,
            aiConfig: AIRoutingConfig(),
            apiKey: nil,
            decisionConfig: decisionCfg,
            decisionAPIKey: nil
        )
        #expect(openAssessment.category == .hostAppOrSystemControl)
        #expect(openAssessment.requiresConfirmation)
        #expect(openAssessment.verdict == .requireConfirmation)

        let criticalAssessment = await executor.evaluate(
            command: "rm -rf /",
            securityConfig: securityCfg,
            aiConfig: AIRoutingConfig(),
            apiKey: nil,
            decisionConfig: decisionCfg,
            decisionAPIKey: nil
        )
        #expect(criticalAssessment.level == .critical)
        #expect(criticalAssessment.verdict == .block)

        let blockedResult = await executor.executeApprovedCommand("rm -rf /", assessment: criticalAssessment)
        #expect(!blockedResult.executed)
        #expect(blockedResult.exitCode == 126)

        let safeAssessment = await executor.evaluate(
            command: "echo openbot_host_ok",
            securityConfig: securityCfg,
            aiConfig: AIRoutingConfig(),
            apiKey: nil,
            decisionConfig: decisionCfg,
            decisionAPIKey: nil
        )
        #expect(safeAssessment.level == .safe)
        #expect(!safeAssessment.requiresConfirmation)

        let execResult = await executor.executeApprovedCommand("echo openbot_host_ok", assessment: safeAssessment)
        #expect(execResult.executed)
        #expect(execResult.exitCode == 0)
        #expect(execResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "openbot_host_ok")

        // Проверка парсера подтверждений в Telegram (текст и расшифрованное голосовое)
        #expect(HostCommandApprovalParser.parse("Да!") == .approve)
        #expect(HostCommandApprovalParser.parse("выполни") == .approve)
        #expect(HostCommandApprovalParser.parse("[Голосовое сообщение пользователя, расшифровано локальным STT]: Да, давай.") == .unrelated)
        #expect(HostCommandApprovalParser.parse("[Голосовое сообщение пользователя, расшифровано локальным STT]: Да.") == .approve)
        #expect(HostCommandApprovalParser.parse("нет") == .reject)
        #expect(HostCommandApprovalParser.parse("отмена") == .reject)
        #expect(HostCommandApprovalParser.parse("открой другой сайт") == .unrelated)
    }

    @Test("SkillManager creates, reloads, updates, installs presets/local/raw, and builds prompt section")
    func testSkillManagerLifecycle() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-skills-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let skillsDir = tempRoot.appendingPathComponent("skills", isDirectory: true).path
        let manager = SkillManager()

        // 1. Slugify Cyrillic + spaces
        #expect(SkillManager.slugify("Утренний брифинг!") == "utrenniy-brifing")

        // 2. GitHub blob -> raw URL normalization
        let normalized = SkillManager.normalizeSkillDownloadURL("https://github.com/acme/skills/blob/main/demo/SKILL.md")
        #expect(normalized?.absoluteString == "https://raw.githubusercontent.com/acme/skills/main/demo/SKILL.md")
        #expect(SkillManager.isLikelyGitRepoURL("https://github.com/acme/openbot-skills"))
        #expect(!SkillManager.isLikelyGitRepoURL("https://github.com/acme/skills/blob/main/demo/SKILL.md"))

        // 3. Create custom skill
        let created = try manager.createSkill(
            name: "Помощник по почте",
            description: "Пишет вежливые ответы на письма.",
            instructions: "# Почта\nОтвечай кратко и структурно.",
            triggers: ["письмо", "email"],
            tags: ["mail"],
            inDirectory: skillsDir
        )
        #expect(created.id == "pomoschnik-po-pochte")
        #expect(FileManager.default.fileExists(atPath: created.skillFilePath))

        // 4. Install built-in preset
        let presetSkill = try manager.installPreset("daily-briefing", inDirectory: skillsDir)
        #expect(presetSkill.id == "daily-briefing")

        // 5. Install from raw SKILL.md
        let rawMD = """
        ---
        name: "Deploy Helper"
        description: "Helps check release steps"
        triggers: ["deploy", "release"]
        tags: ["ops"]
        always_active: true
        ---
        # Deploy Helper
        Always run tests before deploy.
        """
        let fromRaw = try manager.installFromRawMarkdown(rawMD, preferredSlug: "deploy-helper", inDirectory: skillsDir)
        #expect(fromRaw.id == "deploy-helper")
        #expect(fromRaw.alwaysActive)

        // 6. Install from local directory
        let importSource = tempRoot.appendingPathComponent("external/local-tool", isDirectory: true)
        try FileManager.default.createDirectory(at: importSource, withIntermediateDirectories: true)
        try "---\nname: Local Tool\ndescription: Imported from folder\n---\n# Local Tool\nSteps...".write(
            to: importSource.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let localImport = try manager.installFromLocalPath(importSource.path, inDirectory: skillsDir)
        #expect(localImport.installedSkills.count == 1)
        #expect(localImport.installedSkills.first?.id == "local-tool")

        // 7. Reload with disabled & alwaysActive flags
        let reloaded = try manager.loadSkills(
            at: skillsDir,
            disabledIDs: ["local-tool"],
            alwaysActiveIDs: ["daily-briefing"]
        )
        #expect(reloaded.count == 4)
        let briefing = try #require(reloaded.first(where: { $0.id == "daily-briefing" }))
        #expect(briefing.alwaysActive)
        let localTool = try #require(reloaded.first(where: { $0.id == "local-tool" }))
        #expect(!localTool.isEnabled)

        // 8. Prompt section includes alwaysActive body + catalog for others + SKILL_CREATE
        let promptSection = SkillManager.buildSkillsPromptSection(
            allSkills: reloaded,
            sessionActiveSkillIDs: [],
            allowAgentSelfCreate: true
        )
        #expect(promptSection.contains("[АКТИВНЫЕ СКИЛЛЫ"))
        #expect(promptSection.contains("Утренний брифинг"))
        #expect(promptSection.contains("[[SKILL_READ]]"))
        #expect(promptSection.contains("[[SKILL_CREATE]]"))
        #expect(!promptSection.contains("local-tool")) // выключенный не попадает в промпт

        // 9. Delete skill
        try manager.deleteSkill(id: "local-tool", inDirectory: skillsDir)
        let afterDelete = try manager.loadSkills(at: skillsDir)
        #expect(afterDelete.count == 3)
    }

    @Test("ChatCommandRouter parses built-in commands, /skills subcommands, and dynamic /<skill-id>")
    func testChatCommandRouterParsing() {
        let sampleSkill = AgentSkill(
            id: "daily-briefing",
            name: "Утренний брифинг",
            description: "Сводка дня",
            instructions: "# Брифинг",
            isEnabled: true,
            directoryPath: "/tmp/daily-briefing",
            skillFilePath: "/tmp/daily-briefing/SKILL.md"
        )
        let disabledSkill = AgentSkill(
            id: "hidden-skill",
            name: "Скрытый",
            description: "Выключен",
            instructions: "",
            isEnabled: false,
            directoryPath: "/tmp/hidden",
            skillFilePath: "/tmp/hidden/SKILL.md"
        )
        let skills = [sampleSkill, disabledSkill]

        // Обычное сообщение — не команда
        #expect(ChatCommandRouter.parse("Привет, как дела?", availableSkills: skills) == nil)

        // Базовые команды и алиасы
        #expect(ChatCommandRouter.parse("/new", availableSkills: skills) == .newSession)
        #expect(ChatCommandRouter.parse("/clear", availableSkills: skills) == .clearHistory)
        #expect(ChatCommandRouter.parse("/reset@openbot_ai", availableSkills: skills) == .clearHistory)
        #expect(ChatCommandRouter.parse("/help", availableSkills: skills) == .help)
        #expect(ChatCommandRouter.parse("/compact", availableSkills: skills) == .compact)
        #expect(ChatCommandRouter.parse("/cancel", availableSkills: skills) == .cancel)
        #expect(ChatCommandRouter.parse("/status", availableSkills: skills) == .status)
        #expect(ChatCommandRouter.parse("/model anthropic/claude-sonnet-4", availableSkills: skills) == .model(newModel: "anthropic/claude-sonnet-4"))
        #expect(ChatCommandRouter.parse("/memory проект", availableSkills: skills) == .memory(query: "проект"))
        #expect(ChatCommandRouter.parse("/remember купить кофе", availableSkills: skills) == .remember(text: "купить кофе"))
        #expect(ChatCommandRouter.parse("/vm start", availableSkills: skills) == .vm(.start))
        #expect(ChatCommandRouter.parse("/call обсудить релиз", availableSkills: skills) == .call(purpose: "обсудить релиз"))

        // Подкоманды /skills
        #expect(ChatCommandRouter.parse("/skills", availableSkills: skills) == .skills(.list))
        #expect(ChatCommandRouter.parse("/skills catalog", availableSkills: skills) == .skills(.catalog))
        #expect(ChatCommandRouter.parse("/skills install daily-briefing", availableSkills: skills) == .skills(.install(target: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills enable daily-briefing", availableSkills: skills) == .skills(.enable(id: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills disable daily-briefing", availableSkills: skills) == .skills(.disable(id: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills delete daily-briefing", availableSkills: skills) == .skills(.delete(id: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills new my-skill | Мой скилл | Описание", availableSkills: skills) == .skills(.create(rawSpec: "my-skill | Мой скилл | Описание")))

        // /use и /unuse
        #expect(ChatCommandRouter.parse("/use daily-briefing", availableSkills: skills) == .useSkill(id: "daily-briefing", prompt: nil))
        #expect(ChatCommandRouter.parse("/use daily-briefing на сегодня", availableSkills: skills) == .useSkill(id: "daily-briefing", prompt: "на сегодня"))
        #expect(ChatCommandRouter.parse("/use off", availableSkills: skills) == .unuseSkill(id: nil))
        #expect(ChatCommandRouter.parse("/unuse daily-briefing", availableSkills: skills) == .unuseSkill(id: "daily-briefing"))

        // Динамический вызов включённого скилла через `/<id>`
        #expect(ChatCommandRouter.parse("/daily-briefing сделай кратко", availableSkills: skills) == .invokeSkill(id: "daily-briefing", prompt: "сделай кратко"))

        // Выключенный скилл не должен вызываться как активная команда
        #expect(ChatCommandRouter.parse("/hidden-skill", availableSkills: skills) == .unknown(command: "/hidden-skill"))
    }
}
