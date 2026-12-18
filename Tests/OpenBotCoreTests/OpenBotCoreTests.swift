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
            title: "Grok Calls",
            folder: "Projects",
            body: "Using xAI Realtime for voice #voice #grok and linking to [[Memory Index|home]].",
            tags: ["realtime"],
            links: ["Communication Rules"],
            inVaultAt: tempVault.path
        )

        let graph = try plugin.loadGraph(at: tempVault.path)
        #expect(graph.notes.count >= 5)

        let grokNote = try #require(graph.notes.first(where: { $0.id == "Grok Calls" }))
        #expect(grokNote.tags.contains("realtime"))
        #expect(grokNote.tags.contains("voice"))
        #expect(grokNote.tags.contains("grok"))
        #expect(grokNote.outgoingLinks.contains("Memory Index"))
        #expect(grokNote.outgoingLinks.contains("Communication Rules"))

        let indexBacklinks = graph.backlinks(for: "Memory Index")
        #expect(indexBacklinks.contains("Grok Calls"))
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

        // At 02:00 quiet hours are active -> call is deferred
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

        // At 14:00 after 15 min without a reply to an urgent message -> call is allowed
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

        // Without a real telethon.session file, production restore should return .disconnected
        let missingSessionFile = manager.restoreConnectionState(
            role: .secondaryAgent,
            apiID: "123456",
            apiHashPresent: true,
            phoneNumber: "+7 999 123-45-67",
            sessionName: "secondary",
            requireRealSessionFile: true
        )
        #expect(missingSessionFile == .disconnected)

        // Verify metadata-based session restore (offline test mode)
        let restored = manager.restoreConnectionState(
            role: .secondaryAgent,
            apiID: "123456",
            apiHashPresent: true,
            phoneNumber: "+7 999 123-45-67",
            sessionName: "secondary",
            requireRealSessionFile: false
        )
        #expect(restored.isConnected)

        // Verify MTProto bridge script generation (Telethon)
        let bridgeScript = manager.generateBridgeScript()
        #expect(bridgeScript.contains("send_code_request"))
        #expect(bridgeScript.contains("SessionPasswordNeededError"))
        #expect(bridgeScript.contains("OPENBOT_TG_JSON:"))

        // Verify protection against using the same phone number for secondary and primary accounts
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
            #expect(reason.contains("same phone number"))
        } else {
            Issue.record("Expected duplicate phone rejection")
        }

        // Verify 32-hex API Hash validation
        #expect(manager.isValidAPIHash("0123456789abcdef0123456789abcdef"))
        #expect(!manager.isValidAPIHash("too-short-hash"))

        // Verify session cleanup on disconnect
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

        // Verify OpenRouter /api/alpha/decisions format (answers as array + probabilities as array)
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

    @Test("OpenRouter Decisions API payload encodes record criteria for choice and noul questions")
    func testOpenRouterDecisionRequestEncoding() throws {
        var questions = DecisionModelClient.guestInboundGuardQuestions()
        questions["severity"] = .score(
            instructions: "Rate severity",
            rubric: ["1": "Low", "2": "High"]
        )

        let body = try DecisionModelClient.encodeRequestBody(
            provider: .openRouterDecisions,
            model: "liquid/d1.3-ultra",
            input: "Hello",
            questions: questions
        )
        let root = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(root["model"] as? String == "liquid/d1.3-ultra")
        #expect(root["state"] as? String == "Hello")
        #expect(root["input"] == nil)

        let encodedQuestions = try #require(root["questions"] as? [String: [String: Any]])

        // choice question MUST carry criteria as a record (dictionary), never `options`
        let verdictQ = try #require(encodedQuestions["inbound_verdict"])
        #expect(verdictQ["type"] as? String == "choice")
        #expect(verdictQ["options"] == nil)
        let verdictCriteria = try #require(verdictQ["criteria"] as? [String: String])
        #expect(verdictCriteria["allow"] != nil)
        #expect(verdictCriteria["block"] != nil)

        // noul question maps true_description/false_description -> true/false record
        let injQ = try #require(encodedQuestions["is_prompt_injection"])
        #expect(injQ["type"] as? String == "noul")
        let injCriteria = try #require(injQ["criteria"] as? [String: String])
        #expect(injCriteria["true"] != nil)
        #expect(injCriteria["false"] != nil)

        // score question encodes criteria as an ordered array
        let scoreQ = try #require(encodedQuestions["severity"])
        #expect(scoreQ["type"] as? String == "score")
        let scoreCriteria = try #require(scoreQ["criteria"] as? [String])
        #expect(scoreCriteria.count == 2)
    }

    @Test("TelegramLiveProgressReporter sends ack, edits live status with last 3 commands, and deletes on finish")
    func testTelegramLiveProgressLifecycle() async throws {
        let transport = InMemoryTelegramTransport()
        let reporter = TelegramLiveProgressReporter(transport: transport, maxVisibleCommands: 3)

        let snap = try await reporter.beginTask(
            chatID: "chat_42",
            ackText: "Got it, give me a couple of minutes — I'll handle it and report back.",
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

        _ = try await reporter.finishTask(finalReply: "Done!")
        let finalVisible = await transport.visibleMessages()
        // Temporary status message is deleted — only ack and final reply remain
        #expect(finalVisible.count == 2)
        #expect(finalVisible[0].text == "Got it, give me a couple of minutes — I'll handle it and report back.")
        #expect(finalVisible[1].text == "Done!")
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
        // Empty zero-filled rootfs.img MUST NOT be treated as a bootable OS image
        #expect(!vmPlugin.isBootableDiskImage(at: artifacts.rootDiskURL))
        // cloud-init NoCloud ISO should be built via hdiutil
        let isoURL = try #require(artifacts.cloudInitISOURL)
        #expect(FileManager.default.fileExists(atPath: isoURL.path))

        let cloudInit = try String(contentsOf: artifacts.cloudInitMetaURL, encoding: .utf8)
        #expect(cloudInit.contains("openbot-vm-agent.service"))
        #expect(cloudInit.contains("/opt/openbot/openbot-vm-agent.py"))

        let bootstrap = try String(contentsOf: artifacts.bootstrapScriptURL, encoding: .utf8)
        #expect(bootstrap.contains("virtiofs workspace /workspace"))
        #expect(bootstrap.contains("playwright"))

        // Critical commands must be blocked by Risk Guard before reaching the VM
        let blocked = await vmPlugin.executeCommandInVM(
            "rm -rf /",
            config: vmConfig,
            securityConfig: CoreSecurityConfig(),
            riskEvaluator: CommandRiskEvaluator()
        )
        #expect(!blocked.executed)
        #expect(blocked.riskAssessment?.level == .critical)
    }

    @Test("LocalVoiceSTTPlugin defaults to TinyASR with Parakeet v3 MLX fallback and generates valid runner scripts")
    func testLocalVoiceSTTPluginDefaults() {
        let sttConfig = LocalVoiceSTTPluginConfig()
        #expect(sttConfig.primaryEngine == .tinyASR)
        #expect(sttConfig.tinyASRModel == .enRuUk)
        #expect(sttConfig.activeModelID == "tinyasr/en-ru-uk")
        #expect(sttConfig.enableParakeetFallback == true)
        #expect(sttConfig.modelPreset == .parakeetTDTv3)
        #expect(sttConfig.mlxModelID == "mlx-community/parakeet-tdt-0.6b-v3")
        #expect(sttConfig.modelPreset.backendPackage == "parakeet-mlx")

        let plugin = LocalVoiceSTTPlugin()
        let mlxScript = plugin.generateRunnerScript()
        #expect(mlxScript.contains("parakeet_mlx"))
        #expect(mlxScript.contains("OPENBOT_STT_JSON:"))
        #expect(mlxScript.contains("mlx_whisper"))

        let tinyScript = plugin.generateTinyASRRunnerScript()
        #expect(tinyScript.contains("tinyasr_load"))
        #expect(tinyScript.contains("tinyasr_file_new"))
        #expect(tinyScript.contains("OPENBOT_STT_JSON:"))
    }

    @Test("Decision Action Guard detects liquid/d1.3-ultra, host file risks, and login handover")
    func testDecisionActionGuardAndHumanTakeover() async throws {
        #expect(DecisionModelClient.isKnownDecisionModel("liquid/d1.3-ultra"))
        #expect(DecisionModelClient.isKnownDecisionModel("google/gemini-decision-1"))
        #expect(!DecisionModelClient.isKnownDecisionModel("anthropic/claude-sonnet-4"))

        let evaluator = CommandRiskEvaluator()
        var decisionCfg = DecisionModelConfig()
        decisionCfg.enabled = false // test the local layer without network calls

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

        // Verify Human Takeover pause, GUI + browser auto-install, and readiness protocol in AgentVMPlugin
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
        #expect(desktopSetup.contains("ensure_swap"))
        #expect(desktopSetup.contains("20-openbot-noblank.conf"))
        #expect(desktopSetup.contains("is_gui_running"))

        let guestAgent = vmPlugin.generateGuestAgentPythonScript()
        #expect(guestAgent.contains("handle_status"))
        #expect(guestAgent.contains("handle_open_browser"))
        #expect(guestAgent.contains("xorg_running"))
        #expect(guestAgent.contains("desktop_running"))

        let cloudInit = vmPlugin.generateCloudInitUserData(config: vmConfig, hasVault: false)
        #expect(cloudInit.contains("/opt/openbot/openbot-gui-setup.sh"))

        #expect(AgentVMGuestStatus.bootingSystem(detail: "boot").isBootingOrPreparing)
        #expect(!AgentVMGuestStatus.bootingSystem(detail: "boot").isDesktopReady)
        #expect(AgentVMGuestStatus.desktopReady(browserName: "firefox", toolsInstalling: false).isDesktopReady)
        #expect(!AgentVMGuestStatus.desktopReady(browserName: "firefox", toolsInstalling: false).isBootingOrPreparing)

        _ = vmPlugin.takeOverControl(reason: "Account login")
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

        // Verify Telegram approval parser (text and transcribed voice)
        #expect(HostCommandApprovalParser.parse("Yes!") == .approve)
        #expect(HostCommandApprovalParser.parse("run") == .approve)
        #expect(HostCommandApprovalParser.parse("[User voice message, transcribed by local STT]: Yes, let's do it.") == .unrelated)
        #expect(HostCommandApprovalParser.parse("[User voice message, transcribed by local STT]: Yes.") == .approve)
        #expect(HostCommandApprovalParser.parse("no") == .reject)
        #expect(HostCommandApprovalParser.parse("cancel") == .reject)
        #expect(HostCommandApprovalParser.parse("open another website") == .unrelated)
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
            name: "Email Assistant",
            description: "Drafts polite email replies.",
            instructions: "# Email\nReply concisely and clearly.",
            triggers: ["email", "reply"],
            tags: ["mail"],
            inDirectory: skillsDir
        )
        #expect(created.id == "email-assistant")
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
        #expect(promptSection.contains("[ACTIVE SKILLS"))
        #expect(promptSection.contains("Daily Briefing"))
        #expect(promptSection.contains("[[SKILL_READ]]"))
        #expect(promptSection.contains("[[SKILL_CREATE]]"))
        #expect(!promptSection.contains("local-tool")) // disabled skill is excluded from prompt

        // 9. Delete skill
        try manager.deleteSkill(id: "local-tool", inDirectory: skillsDir)
        let afterDelete = try manager.loadSkills(at: skillsDir)
        #expect(afterDelete.count == 3)
    }

    @Test("ChatCommandRouter parses built-in commands, /skills subcommands, and dynamic /<skill-id>")
    func testChatCommandRouterParsing() {
        let sampleSkill = AgentSkill(
            id: "daily-briefing",
            name: "Daily Briefing",
            description: "Daily summary",
            instructions: "# Briefing",
            isEnabled: true,
            directoryPath: "/tmp/daily-briefing",
            skillFilePath: "/tmp/daily-briefing/SKILL.md"
        )
        let disabledSkill = AgentSkill(
            id: "hidden-skill",
            name: "Hidden",
            description: "Disabled",
            instructions: "",
            isEnabled: false,
            directoryPath: "/tmp/hidden",
            skillFilePath: "/tmp/hidden/SKILL.md"
        )
        let skills = [sampleSkill, disabledSkill]

        // Regular message is not a command
        #expect(ChatCommandRouter.parse("Hello, how are you?", availableSkills: skills) == nil)

        // Built-in commands and aliases
        #expect(ChatCommandRouter.parse("/new", availableSkills: skills) == .newSession)
        #expect(ChatCommandRouter.parse("/clear", availableSkills: skills) == .clearHistory)
        #expect(ChatCommandRouter.parse("/reset@openbot_ai", availableSkills: skills) == .clearHistory)
        #expect(ChatCommandRouter.parse("/help", availableSkills: skills) == .help)
        #expect(ChatCommandRouter.parse("/compact", availableSkills: skills) == .compact)
        #expect(ChatCommandRouter.parse("/cancel", availableSkills: skills) == .cancel)
        #expect(ChatCommandRouter.parse("/status", availableSkills: skills) == .status)
        #expect(ChatCommandRouter.parse("/model anthropic/claude-sonnet-4", availableSkills: skills) == .model(newModel: "anthropic/claude-sonnet-4"))
        #expect(ChatCommandRouter.parse("/memory project", availableSkills: skills) == .memory(query: "project"))
        #expect(ChatCommandRouter.parse("/remember buy coffee", availableSkills: skills) == .remember(text: "buy coffee"))
        #expect(ChatCommandRouter.parse("/vm start", availableSkills: skills) == .vm(.start))
        #expect(ChatCommandRouter.parse("/call discuss release", availableSkills: skills) == .call(purpose: "discuss release"))

        // /skills subcommands
        #expect(ChatCommandRouter.parse("/skills", availableSkills: skills) == .skills(.list))
        #expect(ChatCommandRouter.parse("/skills catalog", availableSkills: skills) == .skills(.catalog))
        #expect(ChatCommandRouter.parse("/skills install daily-briefing", availableSkills: skills) == .skills(.install(target: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills enable daily-briefing", availableSkills: skills) == .skills(.enable(id: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills disable daily-briefing", availableSkills: skills) == .skills(.disable(id: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills delete daily-briefing", availableSkills: skills) == .skills(.delete(id: "daily-briefing")))
        #expect(ChatCommandRouter.parse("/skills new my-skill | My Skill | Description", availableSkills: skills) == .skills(.create(rawSpec: "my-skill | My Skill | Description")))

        // /use and /unuse
        #expect(ChatCommandRouter.parse("/use daily-briefing", availableSkills: skills) == .useSkill(id: "daily-briefing", prompt: nil))
        #expect(ChatCommandRouter.parse("/use daily-briefing for today", availableSkills: skills) == .useSkill(id: "daily-briefing", prompt: "for today"))
        #expect(ChatCommandRouter.parse("/use off", availableSkills: skills) == .unuseSkill(id: nil))
        #expect(ChatCommandRouter.parse("/unuse daily-briefing", availableSkills: skills) == .unuseSkill(id: "daily-briefing"))

        // Dynamic invocation of an enabled skill via `/<id>`
        #expect(ChatCommandRouter.parse("/daily-briefing keep it brief", availableSkills: skills) == .invokeSkill(id: "daily-briefing", prompt: "keep it brief"))

        // Disabled skill must not be invoked as an active command
        #expect(ChatCommandRouter.parse("/hidden-skill", availableSkills: skills) == .unknown(command: "/hidden-skill"))
    }

    @Test("TelegramAccountManager generates syntactically valid Python auth bridge script")
    func telegramBridgeScriptCompilesWithPython() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-bridge-syntax-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = TelegramAccountManager(baseSessionDirectory: tempDir)
        let script = manager.generateBridgeScript()
        let scriptURL = tempDir.appendingPathComponent("telegram_auth_bridge.py")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-m", "py_compile", scriptURL.path]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()

        let stderrText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(process.terminationStatus == 0, "Python syntax error in telegram_auth_bridge.py: \(stderrText)")
    }

    @Test("KeychainSecretStore migrates legacy items safely and caches consolidated bundle in one read")
    func keychainSecretStoreMigrationAndSingleReadCache() throws {
        final class MockKeychainBackend: KeychainItemBackend, @unchecked Sendable {
            private let lock = NSLock()
            var items: [String: Data] = [:]
            var readCount: Int = 0
            var failReadsForAccounts: Set<String> = []

            func readData(service: String, account: String) throws -> Data? {
                lock.lock()
                defer { lock.unlock() }
                readCount += 1
                if failReadsForAccounts.contains(account) {
                    throw SecretStoreError.keychainFailure(-128) // errSecUserCanceled
                }
                return items[account]
            }

            func writeData(_ data: Data, service: String, account: String) throws {
                lock.lock()
                defer { lock.unlock() }
                items[account] = data
            }

            func deleteItem(service: String, account: String) throws {
                lock.lock()
                defer { lock.unlock() }
                items.removeValue(forKey: account)
            }

            func listAccounts(service: String) throws -> [String] {
                lock.lock()
                defer { lock.unlock() }
                return Array(items.keys)
            }
        }

        // 1. Seed legacy per-key items (simulating an existing user upgrading)
        let backend = MockKeychainBackend()
        backend.items[SecretKey.aiProviderAPIKey.rawValue] = Data("sk-or-legacy-123".utf8)
        backend.items[SecretKey.secondaryTelegramAPIHash.rawValue] = Data("sec-hash-456".utf8)
        backend.items[SecretKey.primaryTelegramAPIHash.rawValue] = Data("pri-hash-789".utf8)

        // 2. If user cancels a legacy Keychain prompt, migration must abort without writing a partial bundle
        backend.failReadsForAccounts = [SecretKey.primaryTelegramAPIHash.rawValue]
        let abortedStore = KeychainSecretStore(service: "test.service", backend: backend)
        #expect(abortedStore.existingSecretKeys().isEmpty)
        #expect(backend.items[KeychainSecretStore.bundleAccount] == nil)
        #expect(backend.items[SecretKey.aiProviderAPIKey.rawValue] != nil)
        #expect(backend.items[SecretKey.primaryTelegramAPIHash.rawValue] != nil)

        // 3. Once allowed, migration consolidates all legacy keys without deleting the legacy backup items
        backend.failReadsForAccounts = []
        let migratedStore = KeychainSecretStore(service: "test.service", backend: backend)
        let existing = migratedStore.existingSecretKeys()
        #expect(existing == [.aiProviderAPIKey, .secondaryTelegramAPIHash, .primaryTelegramAPIHash])
        #expect(try migratedStore.loadSecret(for: .aiProviderAPIKey) == "sk-or-legacy-123")
        #expect(try migratedStore.loadSecret(for: .secondaryTelegramAPIHash) == "sec-hash-456")
        #expect(try migratedStore.loadSecret(for: .primaryTelegramAPIHash) == "pri-hash-789")
        #expect(backend.items[KeychainSecretStore.bundleAccount] != nil)
        // Legacy items remain intact as a non-destructive backup
        #expect(backend.items[SecretKey.aiProviderAPIKey.rawValue] != nil)

        // 4. Subsequent launch reads ONLY the single consolidated bundle item ONCE
        backend.readCount = 0
        let relaunchedStore = KeychainSecretStore(service: "test.service", backend: backend)
        let relaunchedKeys = relaunchedStore.existingSecretKeys()
        #expect(relaunchedKeys == [.aiProviderAPIKey, .secondaryTelegramAPIHash, .primaryTelegramAPIHash])
        #expect(relaunchedStore.hasSecret(for: .aiProviderAPIKey))
        #expect(relaunchedStore.hasSecret(for: .secondaryTelegramAPIHash))
        #expect(relaunchedStore.hasSecret(for: .primaryTelegramAPIHash))
        #expect(!relaunchedStore.hasSecret(for: .decisionModelAPIKey))
        #expect(try relaunchedStore.loadSecret(for: .aiProviderAPIKey) == "sk-or-legacy-123")
        #expect(try relaunchedStore.loadSecret(for: .secondaryTelegramAPIHash) == "sec-hash-456")
        #expect(backend.readCount == 1)

        // 5. Explicit delete removes the key from the bundle and deletes the legacy item so it does not reappear
        try relaunchedStore.deleteSecret(for: .secondaryTelegramAPIHash)
        #expect(try relaunchedStore.loadSecret(for: .secondaryTelegramAPIHash) == nil)
        #expect(backend.items[SecretKey.secondaryTelegramAPIHash.rawValue] == nil)

        let afterDeleteStore = KeychainSecretStore(service: "test.service", backend: backend)
        #expect(try afterDeleteStore.loadSecret(for: .secondaryTelegramAPIHash) == nil)
        #expect(try afterDeleteStore.loadSecret(for: .aiProviderAPIKey) == "sk-or-legacy-123")
    }

    @Test("PrimaryTelegramQuery parses JSON, fenced JSON, aliases, and shorthand syntax")
    func testPrimaryTelegramQueryParsingAndFormatting() {
        let statusQ = PrimaryTelegramQuery.parse(#"{"action": "status"}"#)
        #expect(statusQ == PrimaryTelegramQuery(action: .status))

        let dialogsQ = PrimaryTelegramQuery.parse("""
        ```json
        {"action": "dialogs", "limit": 15, "unread_only": true, "query": "work"}
        ```
        """)
        #expect(dialogsQ == PrimaryTelegramQuery(action: .dialogs, query: "work", limit: 15, unreadOnly: true))

        let readQ = PrimaryTelegramQuery.parse(#"{"action": "read_chat", "chat_id": -100123456, "limit": 30}"#)
        #expect(readQ == PrimaryTelegramQuery(action: .read, chat: "-100123456", limit: 30))

        let searchQ = PrimaryTelegramQuery.parse(#"{"action": "search", "query": "invoice", "chat": "@alice"}"#)
        #expect(searchQ == PrimaryTelegramQuery(action: .search, chat: "@alice", query: "invoice"))

        // Shorthand fallbacks
        #expect(PrimaryTelegramQuery.parse("status") == PrimaryTelegramQuery(action: .status))
        #expect(PrimaryTelegramQuery.parse("unread") == PrimaryTelegramQuery(action: .dialogs, unreadOnly: true))
        #expect(PrimaryTelegramQuery.parse("read Alex") == PrimaryTelegramQuery(action: .read, chat: "Alex"))
        #expect(PrimaryTelegramQuery.parse("search flight ticket") == PrimaryTelegramQuery(action: .search, query: "flight ticket"))
        #expect(PrimaryTelegramQuery.parse("   ") == nil)

        // Formatting verification
        let dialogsResult = PrimaryTelegramQueryResult(
            ok: true,
            action: .dialogs,
            account: PrimaryTelegramAccountSummary(userID: 42, username: "owner", displayName: "Owner", phone: nil),
            dialogs: [
                PrimaryTelegramDialogSummary(
                    chatID: "1001",
                    title: "Alex",
                    username: "alex",
                    type: "private",
                    unreadCount: 3,
                    lastMessageDate: "2026-12-07 22:10",
                    lastMessagePreview: "See you tomorrow!",
                    folders: ["Work"]
                )
            ],
            chatTitle: nil,
            chatID: nil,
            messages: [],
            excludedCount: 4,
            errorMessage: nil
        )
        let formatted = dialogsResult.formatForAgent()
        #expect(formatted.contains("[PRIMARY_TG_DIALOGS count=1 excluded_by_filters=4 read_only=true]"))
        #expect(formatted.contains("[id=1001] Alex (@alex) (private) [unread: 3] [folders: Work]"))
        #expect(formatted.contains("See you tomorrow!"))
    }

    @Test("TelegramPrimaryContextClient enforces guards and generates strictly read-only valid Python reader")
    func testPrimaryTelegramContextClientGuardsAndScript() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-primary-reader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let client = TelegramPrimaryContextClient(
            baseSessionDirectory: tempDir.appendingPathComponent("sessions", isDirectory: true),
            runtimeDirectory: tempDir.appendingPathComponent("runtime", isDirectory: true)
        )

        // 1. Disabled plugin returns clear error
        var cfg = PrimaryTelegramPluginConfig(enabled: false, apiID: "123456", phoneNumber: "+15551234567")
        let disabledRes = await client.execute(
            query: PrimaryTelegramQuery(action: .status),
            config: cfg,
            apiHash: "0123456789abcdef0123456789abcdef"
        )
        #expect(!disabledRes.ok)
        #expect(disabledRes.formatForAgent().contains("disabled"))

        // 2. Enabled without session file returns missing-session error
        cfg.enabled = true
        let missingSessionRes = await client.execute(
            query: PrimaryTelegramQuery(action: .dialogs),
            config: cfg,
            apiHash: "0123456789abcdef0123456789abcdef"
        )
        #expect(!missingSessionRes.ok)
        #expect(missingSessionRes.formatForAgent().contains("telethon.session"))

        // 3. Generated Python script compiles cleanly and is strictly read-only
        let script = TelegramPrimaryContextClient.generateReaderScript()
        #expect(script.contains("OPENBOT_PRIMARY_TG_JSON:"))
        #expect(script.contains("GetDialogFiltersRequest"))
        #expect(!script.contains("send_message"))
        #expect(!script.contains("delete_messages"))
        #expect(!script.contains("edit_message"))
        #expect(!script.contains("send_read_acknowledge"))

        let scriptURL = tempDir.appendingPathComponent("telegram_primary_context_reader.py")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let compileProc = Process()
        compileProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        compileProc.arguments = ["python3", "-m", "py_compile", scriptURL.path]
        let stderrPipe = Pipe()
        compileProc.standardError = stderrPipe
        try compileProc.run()
        compileProc.waitUntilExit()
        let stderrText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(compileProc.terminationStatus == 0, "Python syntax error in telegram_primary_context_reader.py: \(stderrText)")

        // 4. Verify privacy filter matching (Saved Messages, folders, Cyrillic/emoji titles, @username, IDs)
        let filterCheckCode = """
        import importlib.util, sys
        spec = importlib.util.spec_from_file_location("reader", sys.argv[1])
        mod = importlib.util.module_from_spec(spec)
        # Stub telethon so the pure filter helpers can be tested without the Telegram venv
        import types
        for name in ("telethon", "telethon.errors", "telethon.tl", "telethon.tl.functions", "telethon.tl.functions.messages", "telethon.tl.types"):
            sys.modules[name] = types.ModuleType(name)
        sys.modules["telethon"].TelegramClient = object
        sys.modules["telethon"].utils = object
        sys.modules["telethon.errors"].FloodWaitError = Exception
        sys.modules["telethon.errors"].RPCError = Exception
        sys.modules["telethon.tl.functions.messages"].GetDialogFiltersRequest = object
        for cls in (
            "Channel", "Chat", "DialogFilter", "DialogFilterChatlist", "User",
            "InputMessagesFilterPhoneCalls", "MessageActionPhoneCall",
            "PhoneCallDiscardReasonBusy", "PhoneCallDiscardReasonDisconnect",
            "PhoneCallDiscardReasonHangup", "PhoneCallDiscardReasonMissed",
            "ReactionEmoji", "ReactionCustomEmoji", "ReactionPaid",
        ):
            setattr(sys.modules["telethon.tl.types"], cls, type(cls, (), {}))
        spec.loader.exec_module(mod)
        # Exercise the SQLite snapshot with a real pending writer and no network.
        import sqlite3
        class SQLiteSession:
            def __init__(self):
                self._conn = None
                self.auth_key = types.SimpleNamespace(key=self._cursor().execute("SELECT value FROM cache").fetchone()[0])
            def _cursor(self):
                if self._conn is None:
                    self._conn = sqlite3.connect(":memory:")
                return self._conn.cursor()
        sys.modules["telethon.sessions"] = types.SimpleNamespace(SQLiteSession=SQLiteSession)
        base = sys.argv[1] + " #fixture"
        writer = sqlite3.connect(base + ".session")
        writer.execute("CREATE TABLE cache(value TEXT)")
        writer.execute("INSERT INTO cache VALUES ('committed')")
        writer.commit()
        writer.execute("UPDATE cache SET value = 'pending'")
        for _ in range(2):
            reader = mod.reader_session(base)
            assert reader.auth_key.key == "committed"
            reader._cursor().execute("UPDATE cache SET value = 'private'")
            reader._conn.commit()
            assert reader._cursor().execute("SELECT value FROM cache").fetchone() == ("private",)
            reader._conn.close()
        assert writer.execute("SELECT value FROM cache").fetchone() == ("pending",)
        writer.close()

        assert mod.matches_filter_entry("Saved Messages", "99", "Owner", "owner", [], True) is True
        assert mod.matches_filter_entry("Banks", "100", "Privat24", "", ["Banks", "Finance"], False) is True
        assert mod.matches_filter_entry("Банки", "101", "Monobank", "", ["Банки"], False) is True
        assert mod.matches_filter_entry("@alice", "102", "Alice", "alice", [], False) is True
        assert mod.matches_filter_entry("102", "102", "Alice", "alice", [], False) is True
        assert mod.matches_filter_entry("Secret Chat 🔒", "103", "Secret Chat 🔒", "", [], False) is True
        assert mod.matches_filter_entry("Banks", "104", "Work Team", "workteam", ["Work"], False) is False

        # Verify phone call formatting (outgoing completed with duration, incoming missed video call)
        tl = sys.modules["telethon.tl.types"]
        call_action_ok = tl.MessageActionPhoneCall()
        call_action_ok.video = False
        call_action_ok.duration = 754
        call_action_ok.reason = tl.PhoneCallDiscardReasonHangup()
        call_msg_ok = types.SimpleNamespace(out=True, action=call_action_ok, message=None, raw_text=None, media=None)
        assert mod.message_text_or_media(call_msg_ok) == "[outgoing voice call · completed · 12m 34s]"

        call_action_missed = tl.MessageActionPhoneCall()
        call_action_missed.video = True
        call_action_missed.duration = None
        call_action_missed.reason = tl.PhoneCallDiscardReasonMissed()
        call_msg_missed = types.SimpleNamespace(out=False, action=call_action_missed, message=None, raw_text=None, media=None)
        assert mod.message_text_or_media(call_msg_missed) == "[incoming video call · missed]"

        # Verify reactions extraction (including owner's own reaction marker)
        r1 = tl.ReactionEmoji(); r1.emoticon = "👍"
        r2 = tl.ReactionEmoji(); r2.emoticon = "❤️"
        rc1 = types.SimpleNamespace(reaction=r1, count=2, chosen_order=0)
        rc2 = types.SimpleNamespace(reaction=r2, count=1, chosen_order=None)
        react_msg = types.SimpleNamespace(reactions=types.SimpleNamespace(results=[rc1, rc2]))
        assert mod.extract_reactions(react_msg) == ["👍×2 (you)", "❤️"]

        # Verify voice duration formatting
        voice_msg = types.SimpleNamespace(
            action=None, message="", raw_text="", media=object(), voice=object(),
            video_note=None, audio=None, photo=None, video=None, sticker=None, document=None,
            file=types.SimpleNamespace(duration=42),
        )
        assert mod.message_text_or_media(voice_msg) == "[voice 42s]"
        """
        let filterProc = Process()
        filterProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        filterProc.arguments = ["python3", "-c", filterCheckCode, scriptURL.path]
        let filterErr = Pipe()
        filterProc.standardError = filterErr
        try filterProc.run()
        filterProc.waitUntilExit()
        let filterErrText = String(data: filterErr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(filterProc.terminationStatus == 0, "Privacy filter / call / reaction Python test failed: \(filterErrText)")
    }

    @Test("PrimaryTelegramQuery parses calls, transcribe_voice, and formats call history, transcripts, and reactions")
    func testPrimaryTelegramCallsVoiceAndReactions() {
        let callsGlobal = PrimaryTelegramQuery.parse(#"{"action": "calls", "limit": 15}"#)
        #expect(callsGlobal == PrimaryTelegramQuery(action: .calls, limit: 15))

        let callsScoped = PrimaryTelegramQuery.parse(#"{"action": "call_history", "chat": "Mom", "limit": 10}"#)
        #expect(callsScoped == PrimaryTelegramQuery(action: .calls, chat: "Mom", limit: 10))
        #expect(PrimaryTelegramQuery.parse("calls Mom") == PrimaryTelegramQuery(action: .calls, chat: "Mom"))

        let voiceSingle = PrimaryTelegramQuery.parse(#"{"action": "transcribe_voice", "chat": "Mom", "message_id": 4242}"#)
        #expect(voiceSingle == PrimaryTelegramQuery(action: .transcribeVoice, chat: "Mom", messageID: 4242, transcribeVoice: true))

        let voiceMulti = PrimaryTelegramQuery.parse(#"{"action": "transcribe_voice", "chat": "Mom", "message_ids": [101, 102]}"#)
        #expect(voiceMulti == PrimaryTelegramQuery(action: .transcribeVoice, chat: "Mom", messageIDs: [101, 102], transcribeVoice: true))

        let readWithVoice = PrimaryTelegramQuery.parse(#"{"action": "read", "chat": "Mom", "transcribe_voice": true}"#)
        #expect(readWithVoice == PrimaryTelegramQuery(action: .read, chat: "Mom", transcribeVoice: true))

        let callsResult = PrimaryTelegramQueryResult(
            ok: true,
            action: .calls,
            account: nil,
            dialogs: [],
            chatTitle: "Mom",
            chatID: "777",
            messages: [
                PrimaryTelegramMessageItem(
                    messageID: 501,
                    chatID: "777",
                    chatTitle: "Mom",
                    sender: "Me",
                    isOutgoing: true,
                    isUnread: false,
                    date: "2026-12-08 14:05",
                    text: "[outgoing voice call · completed · 12m 34s]",
                    mediaKind: "phone_call",
                    durationSeconds: 754
                )
            ],
            excludedCount: 0,
            errorMessage: nil
        )
        let formattedCalls = callsResult.formatForAgent()
        #expect(formattedCalls.contains("[PRIMARY_TG_CALLS count=1 chat=\"Mom\" read_only=true]"))
        #expect(formattedCalls.contains("Me -> Mom: [outgoing voice call · completed · 12m 34s]"))

        let readResult = PrimaryTelegramQueryResult(
            ok: true,
            action: .read,
            account: nil,
            dialogs: [],
            chatTitle: "Mom",
            chatID: "777",
            chatUnreadCount: 0,
            messages: [
                PrimaryTelegramMessageItem(
                    messageID: 502,
                    chatID: "777",
                    chatTitle: "Mom",
                    sender: "Mom",
                    isOutgoing: false,
                    isUnread: false,
                    date: "2026-12-08 14:20",
                    text: "[voice 25s]",
                    reactions: ["👍 (you)", "❤️"],
                    mediaKind: "voice",
                    durationSeconds: 25,
                    transcript: "Thanks for calling, see you on Sunday!"
                )
            ],
            excludedCount: 0,
            errorMessage: nil
        )
        let formattedRead = readResult.formatForAgent()
        #expect(formattedRead.contains("[#502 | 2026-12-08 14:20]"))
        #expect(formattedRead.contains("[transcript: \"Thanks for calling, see you on Sunday!\"]"))
        #expect(formattedRead.contains("[reactions: 👍 (you), ❤️]"))

        let transcriptResult = PrimaryTelegramQueryResult(
            ok: true,
            action: .transcribeVoice,
            account: nil,
            dialogs: [],
            chatTitle: "Mom",
            chatID: "777",
            messages: readResult.messages,
            excludedCount: 0,
            errorMessage: nil
        )
        let formattedTranscript = transcriptResult.formatForAgent()
        #expect(formattedTranscript.contains("[PRIMARY_TG_VOICE_TRANSCRIPT chat=\"Mom\" id=777 count=1 read_only=true]"))
        #expect(formattedTranscript.contains("\"Thanks for calling, see you on Sunday!\""))
    }

    @Test("PrimaryTelegramPluginConfig context period, unlimited mode, policy resolution, and Python cutoff helpers")
    func testPrimaryTelegramContextScopeAndPeriodPolicy() throws {
        // 1. Backward-compatible decoding of legacy config JSON without new fields
        let legacyJSON = """
        {
            "enabled": true,
            "apiID": "12345",
            "phoneNumber": "+15551234567",
            "readOnlyEnforced": true,
            "allowedChatFilters": [],
            "excludedChatFilters": ["Saved Messages"],
            "maxContextMessagesPerChat": 75,
            "sessionDirectoryName": "telegram_primary_context"
        }
        """
        let decodedLegacy = try JSONDecoder().decode(PrimaryTelegramPluginConfig.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.maxContextMessagesPerChat == 75)
        #expect(decodedLegacy.unlimitedContextMessages == false)
        #expect(decodedLegacy.contextPeriod == .allTime)
        #expect(decodedLegacy.customContextPeriodDays == 30)
        #expect(decodedLegacy.effectiveContextPeriodDays == nil)
        #expect(decodedLegacy.contextScopeSummary == "max 75 msgs/chat · all time")

        // 2. Unlimited messages within Last 30 Days (1 Month)
        let monthlyUnlimited = PrimaryTelegramPluginConfig(
            enabled: true,
            maxContextMessagesPerChat: 50,
            unlimitedContextMessages: true,
            contextPeriod: .last30Days
        )
        #expect(monthlyUnlimited.effectiveContextPeriodDays == 30)
        #expect(monthlyUnlimited.contextScopeSummary == "unlimited msgs/chat · last 30 days")
        #expect(monthlyUnlimited.effectiveAgentFormatMaxCharacters == 80_000)

        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        let expectedCutoff30 = Int(fixedNow.addingTimeInterval(-30 * 86_400).timeIntervalSince1970)
        let expectedCutoff7 = Int(fixedNow.addingTimeInterval(-7 * 86_400).timeIntervalSince1970)

        // Omitting limit pulls all messages within the 30-day window (up to safety ceiling)
        let readNoLimit = try #require(PrimaryTelegramQuery.parse(#"{"action": "read", "chat": "Alex"}"#))
        let resolvedMonthly = PrimaryTelegramResolvedScope.resolve(query: readNoLimit, config: monthlyUnlimited, now: fixedNow)
        #expect(resolvedMonthly.unlimitedMessages == true)
        #expect(resolvedMonthly.effectiveLimit == PrimaryTelegramResolvedScope.hardUnlimitedReadCap)
        #expect(resolvedMonthly.effectivePeriodDays == 30)
        #expect(resolvedMonthly.cutoffUnixTimestamp == expectedCutoff30)

        // Agent query can narrow period (since_days: 7 <= 30)
        let readNarrow = try #require(PrimaryTelegramQuery.parse(#"{"action": "read", "chat": "Alex", "since_days": 7}"#))
        #expect(readNarrow.sinceDays == 7)
        let resolvedNarrow = PrimaryTelegramResolvedScope.resolve(query: readNarrow, config: monthlyUnlimited, now: fixedNow)
        #expect(resolvedNarrow.effectivePeriodDays == 7)
        #expect(resolvedNarrow.cutoffUnixTimestamp == expectedCutoff7)

        // Agent query CANNOT widen past the owner's configured 30-day policy (since_days: 90 clamped to 30)
        let readWidenAttempt = try #require(PrimaryTelegramQuery.parse(#"{"action": "read", "chat": "Alex", "days": 90}"#))
        #expect(readWidenAttempt.sinceDays == 90)
        let resolvedClamped = PrimaryTelegramResolvedScope.resolve(query: readWidenAttempt, config: monthlyUnlimited, now: fixedNow)
        #expect(resolvedClamped.effectivePeriodDays == 30)
        #expect(resolvedClamped.cutoffUnixTimestamp == expectedCutoff30)

        // Batch read uses batch safety ceiling in unlimited mode
        let batchQuery = try #require(PrimaryTelegramQuery.parse(#"{"action": "read_batch", "chats": ["Alex", "Bob"]}"#))
        let resolvedBatch = PrimaryTelegramResolvedScope.resolve(query: batchQuery, config: monthlyUnlimited, now: fixedNow)
        #expect(resolvedBatch.effectiveLimit == PrimaryTelegramResolvedScope.hardUnlimitedBatchCap)
        #expect(resolvedBatch.effectivePeriodDays == 30)

        // 3. Custom period + fixed message cap
        let customLimited = PrimaryTelegramPluginConfig(
            enabled: true,
            maxContextMessagesPerChat: 120,
            unlimitedContextMessages: false,
            contextPeriod: .customDays,
            customContextPeriodDays: 45
        )
        #expect(customLimited.effectiveContextPeriodDays == 45)
        #expect(customLimited.contextScopeSummary == "max 120 msgs/chat · last 45 days")

        let readOverCap = try #require(PrimaryTelegramQuery.parse(#"{"action": "read", "chat": "Alex", "limit": 500}"#))
        let resolvedLimited = PrimaryTelegramResolvedScope.resolve(query: readOverCap, config: customLimited, now: fixedNow)
        #expect(resolvedLimited.unlimitedMessages == false)
        #expect(resolvedLimited.effectiveLimit == 120)
        #expect(resolvedLimited.effectivePeriodDays == 45)

        // 4. Verify Python cutoff and limit helpers directly
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OpenBotPrimaryScopeTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptURL = tempDir.appendingPathComponent("telegram_primary_context_reader.py")
        try TelegramPrimaryContextClient.generateReaderScript().write(to: scriptURL, atomically: true, encoding: .utf8)

        let pyCheck = """
        import importlib.util, sys, types
        from datetime import datetime, timezone

        for name in ("telethon", "telethon.errors", "telethon.tl", "telethon.tl.functions", "telethon.tl.functions.messages", "telethon.tl.types"):
            sys.modules[name] = types.ModuleType(name)
        sys.modules["telethon"].TelegramClient = object
        sys.modules["telethon"].utils = object
        sys.modules["telethon.errors"].FloodWaitError = Exception
        sys.modules["telethon.errors"].RPCError = Exception
        sys.modules["telethon.tl.functions.messages"].GetDialogFiltersRequest = object
        for cls in (
            "Channel", "Chat", "DialogFilter", "DialogFilterChatlist", "User",
            "InputMessagesFilterPhoneCalls", "MessageActionPhoneCall",
            "PhoneCallDiscardReasonBusy", "PhoneCallDiscardReasonDisconnect",
            "PhoneCallDiscardReasonHangup", "PhoneCallDiscardReasonMissed",
            "ReactionEmoji", "ReactionCustomEmoji", "ReactionPaid",
        ):
            setattr(sys.modules["telethon.tl.types"], cls, type(cls, (), {}))

        spec = importlib.util.spec_from_file_location("reader", sys.argv[1])
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        agent = types.SimpleNamespace(id=123, name="Renamed", entity=types.SimpleNamespace(username="agent"))
        assert not mod.is_dialog_allowed(agent, 999, [], ["@agent"], ["peer-id:123"])
        assert mod.matches_filter_entry("peer-id:123", "123", "", "", [], False)
        assert not mod.matches_filter_entry("peer-id:123", "-123", "123", "", [], False)

        cutoff = mod.parse_cutoff_dt(1700000000)
        assert cutoff is not None
        older_msg = types.SimpleNamespace(date=datetime.fromtimestamp(1699999999, tz=timezone.utc))
        newer_msg = types.SimpleNamespace(date=datetime.fromtimestamp(1700000001, tz=timezone.utc))
        naive_old = types.SimpleNamespace(date=datetime.fromtimestamp(1699999000, tz=timezone.utc).replace(tzinfo=None))
        assert mod.is_message_before_cutoff(older_msg, cutoff) is True
        assert mod.is_message_before_cutoff(newer_msg, cutoff) is False
        assert mod.is_message_before_cutoff(naive_old, cutoff) is True
        assert mod.is_message_before_cutoff(older_msg, None) is False

        lim, max_per, unlim, cdt = mod.resolve_python_limits({
            "limit": 5000,
            "max_messages_per_chat": 50,
            "unlimited_messages": True,
            "cutoff_timestamp": 1700000000,
        })
        assert lim == 5000 and max_per == 5000 and unlim is True and cdt == cutoff

        lim2, max_per2, unlim2, cdt2 = mod.resolve_python_limits({
            "limit": 120,
            "max_messages_per_chat": 120,
            "unlimited_messages": False,
        })
        assert lim2 == 120 and max_per2 == 120 and unlim2 is False and cdt2 is None
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", "-c", pyCheck, scriptURL.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Python context period/limit helper test failed: \(errText)")
    }

    @Test("PersonalConnectorsPlugin config, registry entry, and chat commands")
    func testPersonalConnectorsConfigRegistryAndCommands() throws {
        var config = AppConfig()
        #expect(config.personalConnectorsPlugin.enabled == false)
        #expect(config.personalConnectorsPlugin.readOnlyEnforced == true)

        let disabledCatalog = PluginRegistry.catalog(for: config)
        let disabledEntry = disabledCatalog.first { $0.id == "plugin.connectors.personal" }
        #expect(disabledEntry?.status == .disabled)
        #expect(disabledEntry?.serverMirror == .partial)

        config.personalConnectorsPlugin.enabled = true
        config.personalConnectorsPlugin.appleMailEnabled = true
        config.personalConnectorsPlugin.gmailEnabled = true
        config.personalConnectorsPlugin.appleCalendarEnabled = true
        config.personalConnectorsPlugin.googleCalendarEnabled = true
        config.personalConnectorsPlugin.appleNotesEnabled = true
        #expect(config.personalConnectorsPlugin.enabledSourcesCount == 5)

        let activeEntry = PluginRegistry.catalog(for: config).first { $0.id == "plugin.connectors.personal" }
        #expect(activeEntry?.status == .active)

        // Chat commands & aliases
        #expect(ChatCommandRouter.parse("/mail") == .mail(query: nil))
        #expect(ChatCommandRouter.parse("/inbox invoice") == .mail(query: "invoice"))
        #expect(ChatCommandRouter.parse("/calendar") == .calendar(days: nil))
        #expect(ChatCommandRouter.parse("/cal 14") == .calendar(days: 14))
        #expect(ChatCommandRouter.parse("/notes roadmap") == .notes(query: "roadmap"))

        // Prompt section includes connected sources and read-only warning
        let prompt = PersonalConnectorsPlugin.buildPromptSection(config: config.personalConnectorsPlugin)
        #expect(prompt.contains("[[CONNECTOR_QUERY]]"))
        #expect(prompt.contains("Apple Mail"))
        #expect(prompt.contains("Gmail"))
        #expect(prompt.contains("Apple Calendar"))
        #expect(prompt.contains("Google Calendar"))
        #expect(prompt.contains("Apple Notes"))
        #expect(prompt.contains("Read-only mode is enforced"))
    }

    @Test("AppleConnectorsService parses JXA mail/notes JSON and enforces read-only guard")
    func testAppleConnectorsParsingAndReadOnlyGuard() async throws {
        struct MockScriptExecutor: AppleScriptExecuting {
            let output: String
            func runJXA(_ script: String) async throws -> String { output }
        }

        let mailJSON = """
        [
          {
            "id": "apple-mail-42",
            "subject": "Quarterly Review",
            "sender": "Alice <alice@example.com>",
            "dateISO": "2026-12-07T18:30:00.000Z",
            "snippet": "Please check the Q4 metrics before Friday.",
            "isUnread": true,
            "mailbox": "Inbox"
          }
        ]
        """
        let parsedMail = try AppleConnectorsService.parseAppleMailJSON(mailJSON)
        #expect(parsedMail.count == 1)
        #expect(parsedMail[0].source == .appleMail)
        #expect(parsedMail[0].subject == "Quarterly Review")
        #expect(parsedMail[0].isUnread == true)

        let notesJSON = """
        [
          {
            "id": "x-coredata://note-1",
            "title": "Launch Checklist",
            "folder": "Work",
            "bodyPreview": "Verify builds and release notes",
            "modifiedISO": "2026-12-07T19:00:00Z"
          }
        ]
        """
        let appleService = AppleConnectorsService(scriptExecutor: MockScriptExecutor(output: notesJSON))
        let notes = try await appleService.fetchNotes(query: "Launch", folderFilter: "Work", limit: 10)
        #expect(notes.count == 1)
        #expect(notes[0].title == "Launch Checklist")
        #expect(notes[0].folder == "Work")

        // Read-only guard blocks note creation via plugin
        let plugin = PersonalConnectorsPlugin(apple: appleService)
        let readOnlyConfig = PersonalConnectorsPluginConfig(enabled: true, readOnlyEnforced: true, appleNotesEnabled: true)
        do {
            _ = try await plugin.createNote(title: "Test", body: "Blocked", config: readOnlyConfig)
            Issue.record("Expected readOnlyEnforced error")
        } catch let error as PersonalConnectorError {
            #expect(error == .readOnlyEnforced("creating Apple Notes"))
        }
    }

    @Test("GoogleConnectorsService builds PKCE OAuth URL and decodes Gmail + Calendar responses")
    func testGoogleConnectorsPKCEAndDecoders() async throws {
        let pkce = GoogleConnectorsService.generatePKCEChallenge()
        #expect(!pkce.codeVerifier.isEmpty)
        #expect(!pkce.codeChallenge.isEmpty)
        #expect(pkce.codeVerifier != pkce.codeChallenge)

        let url = try GoogleConnectorsService.buildAuthorizationURL(
            clientID: "test-client-id.apps.googleusercontent.com",
            redirectURI: "http://127.0.0.1:43210/callback",
            pkce: pkce,
            readOnly: true
        )
        let urlStr = url.absoluteString
        #expect(urlStr.contains("accounts.google.com/o/oauth2/v2/auth"))
        #expect(urlStr.contains("code_challenge_method=S256"))
        #expect(urlStr.contains("gmail.readonly"))
        #expect(urlStr.contains("calendar.readonly"))

        // Gmail message decoding
        let gmailPayload = """
        {
          "id": "18c9f1",
          "labelIds": ["INBOX", "UNREAD"],
          "snippet": "Your flight itinerary is confirmed.",
          "internalDate": "1796664000000",
          "payload": {
            "headers": [
              {"name": "Subject", "value": "Flight Confirmation"},
              {"name": "From", "value": "Airlines <noreply@air.example>"}
            ]
          }
        }
        """
        let decodedMail = try GoogleConnectorsService.decodeGmailMessage(data: Data(gmailPayload.utf8))
        #expect(decodedMail.source == .gmail)
        #expect(decodedMail.subject == "Flight Confirmation")
        #expect(decodedMail.isUnread == true)
        #expect(decodedMail.mailbox == "Inbox")

        // Google Calendar events decoding (timed + all-day)
        let gcalPayload = """
        {
          "summary": "user@gmail.com",
          "items": [
            {
              "id": "ev1",
              "summary": "Design Sync",
              "location": "Meet",
              "start": {"dateTime": "2026-12-08T10:00:00Z"},
              "end": {"dateTime": "2026-12-08T11:00:00Z"}
            },
            {
              "id": "ev2",
              "summary": "Company Offsite",
              "start": {"date": "2026-12-10"},
              "end": {"date": "2026-12-11"}
            }
          ]
        }
        """
        let decodedEvents = try GoogleConnectorsService.decodeGoogleCalendarEvents(data: Data(gcalPayload.utf8))
        #expect(decodedEvents.count == 2)
        #expect(decodedEvents[0].source == .googleCalendar)
        #expect(decodedEvents[0].title == "Design Sync")
        #expect(decodedEvents[0].isAllDay == false)
        #expect(decodedEvents[1].title == "Company Offsite")
        #expect(decodedEvents[1].isAllDay == true)

        // Agent [[CONNECTOR_QUERY]] parsing
        #expect(try PersonalConnectorsPlugin.parseAgentQuery("mail invoice") == .mail(query: "invoice"))
        #expect(try PersonalConnectorsPlugin.parseAgentQuery("calendar 10") == .calendar(days: 10))
        #expect(try PersonalConnectorsPlugin.parseAgentQuery("notes checklist") == .notes(query: "checklist"))
        #expect(
            try PersonalConnectorsPlugin.parseAgentQuery("create_note | Groceries | Milk and coffee | Personal")
                == .createNote(title: "Groceries", body: "Milk and coffee", folder: "Personal")
        )

        // Native JSON [[CONNECTOR_QUERY]] payloads
        #expect(
            try PersonalConnectorsPlugin.parseAgentQuery(#"{"source":"gmail","action":"search","query":"invoice","limit":10}"#)
                == .mail(query: "invoice")
        )
        #expect(
            try PersonalConnectorsPlugin.parseAgentQuery(#"{"source":"all","action":"search","query":"mail","limit":10}"#)
                == .mail(query: nil)
        )
        #expect(
            try PersonalConnectorsPlugin.parseAgentQuery(#"{"source":"all","action":"upcoming","limit":20}"#)
                == .calendar(days: 7)
        )
        #expect(
            try PersonalConnectorsPlugin.parseAgentQuery(#"{"source":"google_calendar","action":"upcoming","days":14}"#)
                == .calendar(days: 14)
        )
        #expect(
            try PersonalConnectorsPlugin.parseAgentQuery(#"{"source":"apple_notes","action":"search","query":"roadmap"}"#)
                == .notes(query: "roadmap")
        )
    }
}
