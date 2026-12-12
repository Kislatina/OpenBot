import Foundation
import Testing
@testable import OpenBotCore

@Suite("Proactive Companion, Vault Tools & Risk Auto-Approve Tests")
struct ProactiveCompanionAndMemoryTests {

    @Test("Automatic scans only deliver explicit alerts when allowed")
    func automaticScanDelivery() {
        let alert = "OWNER_ALERT\nMeeting in ten minutes."
        #expect(ProactiveCompanionEngine.automaticAlert(alert, allowed: true) == "Meeting in ten minutes.")
        #expect(ProactiveCompanionEngine.automaticAlert(alert, allowed: false) == nil)
        for reply in ["Saving.\nSaving.", "Saving.\n" + alert, alert + " [[NO_ACTION]]",
                      alert + " [[no_reply]]", "OWNER_ALERT\n ", alert + "\n" + alert] {
            #expect(ProactiveCompanionEngine.automaticAlert(reply, allowed: true) == nil)
        }
    }

    // MARK: - Obsidian Vault Read / Search / Append

    @Test("ObsidianVaultPlugin reads, searches, and appends without duplicating lines")
    func vaultReadSearchAppend() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenBotVaultTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let plugin = ObsidianVaultPlugin()
        _ = try plugin.initializeVault(at: tmp.path)

        let savedURL = try plugin.appendToNote(
            title: "Alex",
            folder: "People",
            addition: "- Promised to check parcel shipping options from Slovakia to Ukraine.",
            tags: ["friend", "logistics"],
            links: ["Active Projects"],
            inVaultAt: tmp.path
        )
        #expect(FileManager.default.fileExists(atPath: savedURL.path))

        // Appending the same line again should not duplicate it
        _ = try plugin.appendToNote(
            title: "Alex",
            folder: "People",
            addition: "- Promised to check parcel shipping options from Slovakia to Ukraine.",
            tags: ["friend"],
            links: ["Active Projects"],
            inVaultAt: tmp.path
        )

        let note = try plugin.readNote(titleOrPath: "Alex", inVaultAt: tmp.path)
        #expect(note != nil)
        #expect(note?.content.components(separatedBy: "parcel shipping").count == 2)

        let byRelPath = try plugin.readNote(titleOrPath: "People/Alex.md", inVaultAt: tmp.path)
        #expect(byRelPath?.title == "Alex")

        let hits = try plugin.searchNotes(query: "parcel Slovakia", limit: 5, inVaultAt: tmp.path)
        #expect(hits.first?.title == "Alex")
    }

    // MARK: - CommandRiskEvaluator Harmless Stderr Redirect

    @Test("CommandRiskEvaluator treats cat with 2>/dev/null as safe read-only")
    func safeReadOnlyWithDevNull() {
        let evaluator = CommandRiskEvaluator()
        let config = CoreSecurityConfig(
            commandRiskCheckEnabled: true,
            useLLMRiskEvaluator: false,
            autoApproveSafeReadOnly: true
        )
        let assessment = evaluator.evaluateHeuristically(
            command: #"cat "/Users/test/Documents/OpenBotVault/USER.md" 2>/dev/null"#,
            securityConfig: config
        )
        #expect(assessment.level == .safe)
        #expect(assessment.requiresConfirmation == false)
    }

    @Test("CommandRiskEvaluator still requires confirmation for real file redirection or rm")
    func unsafeRedirectionRequiresConfirmation() {
        let evaluator = CommandRiskEvaluator()
        let config = CoreSecurityConfig(
            commandRiskCheckEnabled: true,
            useLLMRiskEvaluator: false,
            autoApproveSafeReadOnly: true
        )
        let writeRedirect = evaluator.evaluateHeuristically(
            command: "echo hello > /tmp/file.txt",
            securityConfig: config
        )
        #expect(writeRedirect.requiresConfirmation == true)

        let rmCmd = evaluator.evaluateHeuristically(
            command: "rm /tmp/file.txt",
            securityConfig: config
        )
        #expect(rmCmd.level == .medium)
        #expect(rmCmd.requiresConfirmation == true)
    }

    // MARK: - Owner Presence Monitor

    @Test("OwnerPresenceMonitor detects away -> returnedOnline transition")
    func ownerPresenceTransitions() {
        let monitor = OwnerPresenceMonitor()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let s1 = monitor.recordSample(idleSeconds: 10, awayThresholdMinutes: 45, now: t0)
        #expect(s1.state == .active)
        #expect(s1.transition == .none)

        let s2 = monitor.recordSample(idleSeconds: 600, awayThresholdMinutes: 45, now: t0.addingTimeInterval(600))
        #expect(s2.state == .idle)
        #expect(s2.transition == .none)

        let s3 = monitor.recordSample(idleSeconds: 3000, awayThresholdMinutes: 45, now: t0.addingTimeInterval(3000))
        #expect(s3.state == .away)
        #expect(s3.transition == .wentAway)

        let s4 = monitor.recordSample(idleSeconds: 5, awayThresholdMinutes: 45, now: t0.addingTimeInterval(3600))
        #expect(s4.state == .active)
        #expect(s4.transition == .returnedOnline)
        #expect(s4.awayDurationSeconds > 0)
    }

    // MARK: - Proactive Companion Engine

    @Test("ProactiveCompanionEngine triggers return-online catch-up, passive harvest, and enforces cooldown/quiet hours")
    func proactiveCompanionSchedulingAndGuardrails() {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let engine = ProactiveCompanionEngine(storageURL: tmpFile)
        let config = ProactiveCompanionConfig(
            enabled: true,
            passiveScanIntervalMinutes: 45,
            presenceDetectionEnabled: true,
            awayThresholdMinutes: 45,
            autoPrepareCommitments: true,
            morningWakeUpBriefingEnabled: false,
            maxProactiveNudgesPerDay: 2,
            minMinutesBetweenNudges: 60
        )
        let quiet = QuietHoursConfig(enabled: false, startHour: 23, endHour: 8)
        // Midday UTC so +200 minutes stays within the same UTC day
        let t0 = Date(timeIntervalSince1970: 1_700_049_600)

        // 1. Returned online -> should claim returnedOnlineCatchUp
        let returnedSample = OwnerPresenceSample(state: .active, transition: .returnedOnline, idleSeconds: 3, awayDurationSeconds: 3600)
        let trigger1 = engine.claimNextTrigger(
            now: t0,
            config: config,
            quietHours: quiet,
            presenceSample: returnedSample,
            hasUrgentOrOverdueTasks: true,
            hasContextSources: true
        )
        #expect(trigger1 == .returnedOnlineCatchUp)

        // While in flight, no second trigger can be claimed
        let blocked = engine.claimNextTrigger(
            now: t0.addingTimeInterval(10),
            config: config,
            quietHours: quiet,
            presenceSample: returnedSample,
            hasUrgentOrOverdueTasks: true,
            hasContextSources: true
        )
        #expect(blocked == nil)

        engine.completeRun(trigger: .returnedOnlineCatchUp, summary: "Sent welcome-back summary", nudgedOwner: true, now: t0)
        #expect(engine.currentState().nudgesToday == 1)

        // 2. Within 60-minute nudge cooldown -> cannot nudge, but passive harvest still runs silently when due
        #expect(engine.canSendProactiveNudge(now: t0.addingTimeInterval(20 * 60), config: config, quietHours: quiet) == false)

        let activeSample = OwnerPresenceSample(state: .active, transition: .none, idleSeconds: 5)
        let trigger2 = engine.claimNextTrigger(
            now: t0.addingTimeInterval(20 * 60),
            config: config,
            quietHours: quiet,
            presenceSample: activeSample,
            hasUrgentOrOverdueTasks: true,
            hasContextSources: true
        )
        #expect(trigger2 == .passiveHarvest)
        engine.completeRun(trigger: .passiveHarvest, summary: "Silent harvest", nudgedOwner: false, now: t0.addingTimeInterval(20 * 60))

        // 3. After cooldown expires (70 min after nudge) -> can nudge again and dueCommitmentCheck fires
        #expect(engine.canSendProactiveNudge(now: t0.addingTimeInterval(70 * 60), config: config, quietHours: quiet) == true)
        let trigger3 = engine.claimNextTrigger(
            now: t0.addingTimeInterval(70 * 60),
            config: config,
            quietHours: quiet,
            presenceSample: activeSample,
            hasUrgentOrOverdueTasks: true,
            hasContextSources: true
        )
        #expect(trigger3 == .dueCommitmentCheck)
        engine.completeRun(trigger: .dueCommitmentCheck, summary: "Reminded about parcel", nudgedOwner: true, now: t0.addingTimeInterval(70 * 60))

        // 4. Daily nudge cap (2/2) reached -> no more nudges today
        #expect(engine.canSendProactiveNudge(now: t0.addingTimeInterval(200 * 60), config: config, quietHours: quiet) == false)
    }

    @Test("ProactiveCompanionConfig decodes cleanly from legacy AppConfig JSON without proactiveCompanion key")
    func legacyAppConfigDecoding() throws {
        let json = Data("{\"schemaVersion\": 2}".utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: json)
        #expect(decoded.proactiveCompanion.enabled == true)
        #expect(decoded.proactiveCompanion.passiveScanIntervalMinutes == 45)
        #expect(decoded.proactiveCompanion.autoPrepareCommitments == true)
        #expect(decoded.proactiveCompanion.trackTelegramPresence == true)
        #expect(decoded.proactiveCompanion.morningWakeUpBriefingEnabled == false)
        #expect(decoded.proactiveCompanion.includeGroupsInPassiveScan == false)
        #expect(decoded.proactiveCompanion.includeChannelsInPassiveScan == false)
        #expect(decoded.proactiveCompanion.realtimePrimaryTelegramWatcher == true)
        #expect(decoded.proactiveCompanion.wakeUpEarliestHour == 7)
    }

    @Test("ChatCommandRouter parses /btw side-chat command")
    func btwCommandParsing() {
        #expect(ChatCommandRouter.parse("/btw what is the status of the parcel task?") == .btw(question: "what is the status of the parcel task?"))
        #expect(ChatCommandRouter.parse("/btw") == .btw(question: ""))
    }

    @Test("ProactiveCompanionEngine learns Telegram wake-up rhythm and fires morningWakeUp once per day")
    func telegramPresenceAndMorningWakeUp() {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-wake-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let engine = ProactiveCompanionEngine(storageURL: tmpFile)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning0815 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 8, minute: 15))!

        let cameOnline = engine.recordTelegramPresence(isOnline: true, now: morning0815, calendar: cal)
        #expect(cameOnline == true)
        #expect(engine.currentState().telegramOnline == true)
        #expect(engine.currentState().typicalWakeUpTimeFormatted == "08:15")

        let config = ProactiveCompanionConfig(
            enabled: true,
            morningWakeUpBriefingEnabled: true,
            wakeUpEarliestHour: 7
        )
        let quiet = QuietHoursConfig(enabled: false, startHour: 23, endHour: 8)
        let sample = OwnerPresenceSample(state: .idle, transition: .none, idleSeconds: 600)

        let trigger = engine.claimNextTrigger(
            now: morning0815,
            config: config,
            quietHours: quiet,
            presenceSample: sample,
            telegramJustCameOnline: true,
            hasUrgentOrOverdueTasks: false,
            hasContextSources: true,
            calendar: cal
        )
        #expect(trigger == .morningWakeUp)
        engine.completeRun(trigger: .morningWakeUp, summary: "Morning briefing sent", nudgedOwner: true, now: morning0815)

        // Same day again -> should NOT fire morningWakeUp a second time
        let second = engine.claimNextTrigger(
            now: morning0815.addingTimeInterval(3 * 3600),
            config: config,
            quietHours: quiet,
            presenceSample: sample,
            telegramJustCameOnline: true,
            hasUrgentOrOverdueTasks: false,
            hasContextSources: false,
            calendar: cal
        )
        #expect(second != .morningWakeUp)
    }

    @Test("PrimaryTelegramQuery parses and normalizes chat_types filters")
    func primaryTelegramChatTypesFilter() {
        let parsed = PrimaryTelegramQuery.parse(#"{"action": "dialogs", "limit": 20, "chat_types": ["dm", "supergroup"]}"#)
        #expect(parsed?.action == .dialogs)
        #expect(parsed?.chatTypes == ["private", "group"])
    }

    @Test("ProactiveLoop supports generic user-defined on_first_online trigger once per local day")
    func genericFirstOnlineLoopTrigger() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("loops-first-online-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let reqResult = ProactiveLoopCreateRequest.parse(from: #"{"name": "Custom Morning Digest", "prompt": "Summarize my day", "schedule_type": "on_first_online", "after_hour": 8}"#)
        guard case .success(let req) = reqResult else {
            Issue.record("Expected valid on_first_online request")
            return
        }
        #expect(req.schedule == .onFirstOnline(afterHour: 8))

        let scheduler = ProactiveLoopScheduler(storageURL: tmp)
        _ = try scheduler.createLoop(from: req, ownerChatID: "12345")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let at0730 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 7, minute: 30))!
        let at0815 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 8, minute: 15))!

        #expect(scheduler.claimFirstOnlineLoops(now: at0730, quietHours: QuietHoursConfig(enabled: false), verifiedOwnerID: 12345, calendar: cal).isEmpty)

        let claimed = scheduler.claimFirstOnlineLoops(now: at0815, quietHours: QuietHoursConfig(enabled: false), verifiedOwnerID: 12345, calendar: cal)
        #expect(claimed.count == 1)
        scheduler.completeRun(id: claimed[0].id, succeeded: true, status: "Done", finishedAt: at0815, calendar: cal)

        // Same day -> should not fire again
        #expect(scheduler.claimFirstOnlineLoops(now: at0815.addingTimeInterval(3600), quietHours: QuietHoursConfig(enabled: false), verifiedOwnerID: 12345, calendar: cal).isEmpty)
    }

    @Test("WebResearchService parses DuckDuckGo HTML, unwraps redirects, and blocks private hosts")
    func webResearchParsingAndGuards() {
        let sampleHTML = """
        <div class="result">
            <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fnovaposhta.ua%2Fshipping">Nova Poshta Shipping</a>
            <a class="result__snippet">Send parcels from <b>Slovakia</b> to Ukraine easily.</a>
        </div>
        """
        let hits = WebResearchService.parseDuckDuckGoHTML(sampleHTML, limit: 5)
        #expect(hits.count == 1)
        #expect(hits[0].title == "Nova Poshta Shipping")
        #expect(hits[0].url == "https://novaposhta.ua/shipping")
        #expect(hits[0].snippet.contains("Slovakia"))

        #expect(WebResearchService.isBlockedPrivateHost("localhost") == true)
        #expect(WebResearchService.isBlockedPrivateHost("127.0.0.1") == true)
        #expect(WebResearchService.isBlockedPrivateHost("192.168.1.10") == true)
        #expect(WebResearchService.isBlockedPrivateHost("example.com") == false)
    }

    @Test("TaskLedgerStore persists waiting_on_other direction and counterparty")
    func taskLedgerWaitingOnTracking() throws {
        let tmpDB = FileManager.default.temporaryDirectory
            .appendingPathComponent("ledger-waiting-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: tmpDB) }

        let store = try TaskLedgerStore(databaseURL: tmpDB)
        let parsed = TaskLedgerToolAction.parse(from: #"{"action": "create", "title": "Updated invoice", "direction": "waiting_on_other", "counterparty": "Timur (@f_ns_s)", "due_in_hours": 48}"#)
        guard case .success(.create(let title, let details, let priority, let dueAt, let direction, let counterparty)) = parsed else {
            Issue.record("Expected waiting_on_other create action")
            return
        }
        #expect(direction == .waitingOnOther)
        #expect(counterparty == "Timur (@f_ns_s)")

        let item = try store.createTask(title: title, details: details, priority: priority, direction: direction, counterparty: counterparty, dueAt: dueAt)
        #expect(item.status == .waiting)
        #expect(item.direction == .waitingOnOther)
        #expect(item.counterparty == "Timur (@f_ns_s)")

        let promptSummary = store.formatPromptSummary(limit: 10)
        #expect(promptSummary.contains("waiting_on_other"))
        #expect(promptSummary.contains("Timur (@f_ns_s)"))
    }

    @Test("PrimaryTelegramDMChangeDetector ignores groups and catches DM commitment and resolution cues")
    func primaryTelegramDMChangeDetectorBehavior() {
        let detector = PrimaryTelegramDMChangeDetector()
        let groupDialog = PrimaryTelegramDialogSummary(chatID: "-1001", title: "UNIZA", username: nil, type: "group", unreadCount: 1, lastMessageDate: "2026-12-08 16:00", lastMessagePreview: "гляну завтра", folders: [])
        let dmDialog1 = PrimaryTelegramDialogSummary(chatID: "42", title: "Timur", username: "f_ns_s", type: "private", unreadCount: 0, lastMessageDate: "2026-12-08 15:00", lastMessagePreview: "привет", folders: [])

        // Baseline seed returns empty
        #expect(detector.detectChanges(dialogs: [groupDialog, dmDialog1]).isEmpty)

        // New message in group is ignored; new resolution message in DM is detected
        let groupUpdated = PrimaryTelegramDialogSummary(chatID: "-1001", title: "UNIZA", username: nil, type: "group", unreadCount: 2, lastMessageDate: "2026-12-08 16:05", lastMessagePreview: "скину завтра", folders: [])
        let dmUpdated = PrimaryTelegramDialogSummary(chatID: "42", title: "Timur", username: "f_ns_s", type: "private", unreadCount: 1, lastMessageDate: "2026-12-08 16:06", lastMessagePreview: "сенкую дуже, получил!", folders: [])

        let changes = detector.detectChanges(dialogs: [groupUpdated, dmUpdated], activeCounterparties: ["Timur"])
        #expect(changes.count == 1)
        #expect(changes[0].chatID == "42")
    }

    // MARK: - Raised Tool Limits, Telegram Read-State, Companion Directives, Loop Update & Manager Skills

    @Test("AIRoutingConfig raises default tool step limits, clamps bounds, and decodes legacy JSON")
    func aiRoutingToolStepLimits() throws {
        let defaults = AIRoutingConfig()
        #expect(defaults.maxToolStepsPerTurn == 50)
        #expect(defaults.maxSubagentToolSteps == 50)

        let clampedLow = AIRoutingConfig(maxToolStepsPerTurn: 2, maxSubagentToolSteps: 1)
        #expect(clampedLow.maxToolStepsPerTurn == 10)
        #expect(clampedLow.maxSubagentToolSteps == 10)

        let clampedHigh = AIRoutingConfig(maxToolStepsPerTurn: 500, maxSubagentToolSteps: 999)
        #expect(clampedHigh.maxToolStepsPerTurn == 150)
        #expect(clampedHigh.maxSubagentToolSteps == 150)

        let legacyJSON = Data("{\"primaryModel\": \"openai/gpt-4o\"}".utf8)
        let decoded = try JSONDecoder().decode(AIRoutingConfig.self, from: legacyJSON)
        #expect(decoded.maxToolStepsPerTurn == 50)
        #expect(decoded.maxSubagentToolSteps == 50)
    }

    @Test("PrimaryTelegramQuery supports unread_only on read/search and formats [READ]/[UNREAD] badges")
    func primaryTelegramReadUnreadAwareness() {
        let readUnread = PrimaryTelegramQuery.parse(#"{"action": "read", "chat": "Kyiv News", "unread_only": true, "limit": 15}"#)
        #expect(readUnread == PrimaryTelegramQuery(action: .read, chat: "Kyiv News", limit: 15, unreadOnly: true))

        let searchUnread = PrimaryTelegramQuery.parse(#"{"action": "search", "query": "Шулявка", "unread_only": true}"#)
        #expect(searchUnread == PrimaryTelegramQuery(action: .search, query: "Шулявка", unreadOnly: true))

        let dialogsResult = PrimaryTelegramQueryResult(
            ok: true,
            action: .dialogs,
            account: nil,
            dialogs: [
                PrimaryTelegramDialogSummary(chatID: "1", title: "Kyiv News", type: "channel", unreadCount: 0, readInboxMaxID: 500),
                PrimaryTelegramDialogSummary(chatID: "2", title: "Alerts", type: "channel", unreadCount: 2, readInboxMaxID: 498)
            ],
            chatTitle: nil,
            chatID: nil,
            messages: [],
            excludedCount: 0,
            errorMessage: nil
        )
        let formattedDialogs = dialogsResult.formatForAgent()
        #expect(formattedDialogs.contains("Kyiv News (channel) [all read]"))
        #expect(formattedDialogs.contains("Alerts (channel) [unread: 2]"))

        let readResult = PrimaryTelegramQueryResult(
            ok: true,
            action: .read,
            account: nil,
            dialogs: [],
            chatTitle: "Kyiv News",
            chatID: "-100999",
            chatUnreadCount: 1,
            readInboxMaxID: 100,
            messages: [
                PrimaryTelegramMessageItem(messageID: 100, chatID: "-100999", chatTitle: "Kyiv News", sender: "Kyiv News", isOutgoing: false, isUnread: false, date: "2026-12-08 16:50", text: "Older read post"),
                PrimaryTelegramMessageItem(messageID: 101, chatID: "-100999", chatTitle: "Kyiv News", sender: "Kyiv News", isOutgoing: false, isUnread: true, date: "2026-12-08 16:58", text: "Fresh unread alert")
            ],
            excludedCount: 0,
            errorMessage: nil
        )
        let formattedRead = readResult.formatForAgent()
        #expect(formattedRead.contains("unread_in_chat=1 (owner_caught_up=false)"))
        #expect(formattedRead.contains("[READ] Kyiv News: Older read post"))
        #expect(formattedRead.contains("[UNREAD] Kyiv News: Fresh unread alert"))
    }

    @Test("ProactiveCompanionEngine persists CompanionDirectives, expands chat_types, and weaves them into scan prompt")
    func companionDirectivesLifecycleAndPrompt() {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-directives-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let engine = ProactiveCompanionEngine(storageURL: tmpFile)
        let created = engine.upsertDirective(
            title: "Kyiv Zone Alert",
            instructions: "Check unread channels for alerts near Shuliavka/NAU/Zhuliany. Skip if owner already read the channel.",
            scope: .allScans,
            sources: ["telegram_channels", "web"],
            targetChats: ["Kyiv News"],
            onlyIfUnread: true,
            priority: .urgent,
            bypassQuietHoursAndCooldown: true,
            cooldownMinutes: 30
        )
        #expect(created.id.hasPrefix("dir-"))
        #expect(engine.hasAnyEnabledDirectives() == true)
        #expect(engine.hasUrgentBypassDirectives(for: .passiveHarvest) == true)

        // Upserting by same title updates in-place instead of duplicating
        let upserted = engine.upsertDirective(
            title: "Kyiv Zone Alert",
            instructions: "Updated zone instructions including Industrial Bridge.",
            scope: .allScans,
            sources: ["telegram_channels", "web"],
            targetChats: ["Kyiv News", "Air Alerts"],
            onlyIfUnread: true,
            priority: .urgent,
            bypassQuietHoursAndCooldown: true
        )
        #expect(upserted.id == created.id)
        #expect(engine.listDirectives().count == 1)

        // Trigger recording persists across reload
        _ = engine.recordDirectiveTrigger(id: created.id, outcome: "Alerted on unread channel post")
        let reloaded = ProactiveCompanionEngine(storageURL: tmpFile)
        let persisted = reloaded.listDirectives()
        #expect(persisted.count == 1)
        #expect(persisted[0].triggerCount == 1)
        #expect(persisted[0].lastOutcome == "Alerted on unread channel post")

        // Effective chat_types auto-includes "channel" even when global includeChannelsInPassiveScan is false
        let baseConfig = ProactiveCompanionConfig(includeGroupsInPassiveScan: false, includeChannelsInPassiveScan: false)
        let allowedTypes = ProactiveCompanionEngine.effectiveAllowedChatTypes(baseConfig: baseConfig, directives: persisted)
        #expect(allowedTypes.contains("private"))
        #expect(allowedTypes.contains("channel"))
        #expect(!allowedTypes.contains("group"))

        // Companion prompt includes custom directives, read-state awareness, and urgent silent-mode bypass
        let prompt = ProactiveCompanionEngine.buildCompanionPrompt(
            trigger: .passiveHarvest,
            presence: .idle,
            openTasksSummary: nil,
            canNudgeOwner: false,
            config: baseConfig,
            hasPrimaryTelegram: true,
            hasPersonalConnectors: false,
            directives: persisted
        )
        #expect(prompt.contains("CUSTOM OWNER WATCH DIRECTIVES"))
        #expect(prompt.contains("Kyiv Zone Alert"))
        #expect(prompt.contains("only_if_unread=true"))
        #expect(prompt.contains("bypass_silent_mode=true"))
        #expect(prompt.contains("READ-STATE AWARENESS RULE"))
        #expect(prompt.contains("WITH URGENT DIRECTIVE BYPASS"))

        // Pause & delete
        let paused = reloaded.updateDirective(id: created.id, enabled: false)
        #expect(paused?.enabled == false)
        #expect(reloaded.activeDirectives(for: .passiveHarvest).isEmpty)
        let deleted = reloaded.deleteDirective(id: created.id)
        #expect(deleted?.id == created.id)
        #expect(reloaded.listDirectives().isEmpty)
    }

    @Test("ProactiveLoopScheduler updates existing loop fields in place")
    func proactiveLoopUpdateInPlace() throws {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("loops-update-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let scheduler = ProactiveLoopScheduler(storageURL: tmpFile)
        let loop = try scheduler.createLoop(
            from: ProactiveLoopCreateRequest(
                name: "Evening Check",
                prompt: "Original prompt",
                schedule: .daily(hour: 21, minute: 0, weekdays: nil)
            ),
            ownerChatID: "12345"
        )

        let updated = try scheduler.updateLoop(
            id: loop.id,
            name: "Evening Triage",
            prompt: "Updated prompt with read-state check",
            respectQuietHours: false,
            allowCallEscalation: true,
            preCheckCommand: .some("echo changed")
        )
        #expect(updated.id == loop.id)
        #expect(updated.name == "Evening Triage")
        #expect(updated.prompt == "Updated prompt with read-state check")
        #expect(updated.respectQuietHours == false)
        #expect(updated.allowCallEscalation == true)
        #expect(updated.preCheckCommand == "echo changed")
    }

    @Test("SkillManager auto-seeds core manager skills without overwriting user customizations")
    func coreManagerSkillsAutoSeeding() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skills-core-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let manager = SkillManager()
        let firstRun = manager.ensureCoreManagerSkillsInstalled(inDirectory: tmpDir.path)
        #expect(firstRun.count == SkillManager.coreManagerSkillIDs.count)
        #expect(firstRun.count == 13)
        #expect(firstRun.contains("agent-coordination"))
        #expect(firstRun.contains("personal-chief-of-staff"))
        #expect(firstRun.contains("workflow-orchestrator"))
        #expect(firstRun.contains("telegram-intelligence-triage"))
        #expect(firstRun.contains("memory-knowledge-architecture"))
        #expect(firstRun.contains("proactive-loops-scheduling"))
        #expect(firstRun.contains("task-ledger-commitments"))
        #expect(firstRun.contains("proactive-scans-monitoring"))
        #expect(firstRun.contains("skill-authoring-self-evolution"))
        #expect(firstRun.contains("media-library-voice-exchange"))
        #expect(firstRun.contains("subagents-sandbox-diagnostics"))
        #expect(firstRun.contains("video-download-transcribe"))
        #expect(firstRun.contains("pdf-word-documents"))

        let loaded = try manager.loadSkills(at: tmpDir.path)
        let chief = loaded.first(where: { $0.id == "personal-chief-of-staff" })
        #expect(chief != nil)
        #expect(chief?.alwaysActive == true)

        // Customize one skill on disk and confirm a second seed does NOT overwrite it
        if var edited = chief {
            edited.instructions = "# Custom Owner Override\nKeep my edits."
            _ = try manager.updateSkill(edited)
        }
        let secondRun = manager.ensureCoreManagerSkillsInstalled(inDirectory: tmpDir.path)
        #expect(secondRun.isEmpty)

        let reloaded = try manager.loadSkills(at: tmpDir.path)
        let chiefAfter = reloaded.first(where: { $0.id == "personal-chief-of-staff" })
        #expect(chiefAfter?.instructions.contains("Custom Owner Override") == true)
    }

    @Test("Agent self-authoring skills, SystemSkillsCatalog completeness, and guard-free default permissions")
    func selfAuthoringSkillsAndGuardFreeDefaults() throws {
        // 1. Default Balanced preset auto-approves skill creation, loops, and companion config
        let tmpPermURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("perm-guard-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpPermURL) }
        let permStore = ActionPermissionStore(storageURL: tmpPermURL)
        #expect(permStore.isPermanentlyApproved(actionKind: "skill_create", payload: "custom-workflow") == true)
        #expect(permStore.isPermanentlyApproved(actionKind: "loop_create", payload: "Daily check") == true)
        #expect(permStore.isPermanentlyApproved(actionKind: "loop_update", payload: "loop-1") == true)
        #expect(permStore.isPermanentlyApproved(actionKind: "loop_delete", payload: "loop-1") == true)
        #expect(permStore.isPermanentlyApproved(actionKind: "companion_config", payload: "update") == true)

        // 2. Agent can create and refine a skill in place via matching slug
        let tmpSkillsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skills-self-author-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpSkillsDir) }
        let manager = SkillManager()
        let v1 = """
        ---
        slug: release-notes-craft
        name: Release Notes Craft
        description: Synthesize concise changelog summaries from commits.
        triggers: [release notes, changelog]
        tags: [dev, release]
        version: 1.0.0
        ---
        # Release Notes Craft
        Group user-facing changes by impact.
        """
        let created = try manager.installFromRawMarkdown(
            v1,
            preferredSlug: "release-notes-craft",
            source: .agentCreated,
            overwrite: true,
            inDirectory: tmpSkillsDir.path
        )
        #expect(created.id == "release-notes-craft")
        #expect(created.version == "1.0.0")
        #expect(created.source == .agentCreated)

        let v2 = """
        ---
        slug: release-notes-craft
        name: Release Notes Craft
        description: Synthesize concise changelog summaries from commits.
        triggers: [release notes, changelog, tag]
        tags: [dev, release]
        version: 1.1.0
        ---
        # Release Notes Craft
        Group user-facing changes by impact and highlight breaking changes first.
        """
        let updated = try manager.installFromRawMarkdown(
            v2,
            preferredSlug: "release-notes-craft",
            source: .agentCreated,
            overwrite: true,
            inDirectory: tmpSkillsDir.path
        )
        #expect(updated.id == "release-notes-craft")
        #expect(updated.version == "1.1.0")
        #expect(updated.instructions.contains("breaking changes"))

        // 3. SystemSkillsCatalog includes skill authoring & web-watch/media-library and stays open-source clean
        #expect(SystemSkillsCatalog.skill(withID: "system-skill-authoring") != nil)
        #expect(SystemSkillsCatalog.skill(withID: "system-web-monitoring-media-library") != nil)
        for sysSkill in SystemSkillsCatalog.allSystemSkills {
            let lower = sysSkill.instructions.lowercased()
            #expect(!lower.contains("nova poshta"))
            #expect(!lower.contains("timur"))
        }

        // 4. Native tool registry exposes full core tool suite including skill_create
        let tools = OpenBotToolRegistry.buildTools(
            vmAvailable: true,
            allowOutgoingCall: true,
            skillsEnabled: true,
            allowSelfCreateSkills: true
        )
        let toolNames = Set(tools.map(\.name))
        for expected in [
            "memory_search", "memory_read", "memory_save", "user_profile_update", "session_search",
            "loop_list", "loop_create", "loop_update", "loop_delete",
            "task_ledger", "companion_directive", "companion_config", "web_watch", "audit_log",
            "skill_read", "skill_create", "media_library", "tg_send_media", "voice_retranscribe",
            "delegate_task", "doctor", "vm_exec"
        ] {
            #expect(toolNames.contains(expected))
        }
    }
}
