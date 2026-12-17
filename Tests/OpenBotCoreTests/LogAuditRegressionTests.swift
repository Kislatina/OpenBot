import Foundation
import Testing
@testable import OpenBotCore

@Suite("Log Audit Regression Tests")
struct LogAuditRegressionTests {

    // MARK: - 1. PRIMARY_TG Calls RPC, Chat Target Parsing, Empty-Query Search

    @Test("PrimaryTelegramContextClient script uses SearchRequest(InputPeerEmpty) for calls, parses Title|ID targets, and compiles cleanly")
    func primaryTelegramCallsAndTargetParsing() throws {
        let script = TelegramPrimaryContextClient.generateReaderScript()

        // 1. Calls action must use SearchRequest(peer=InputPeerEmpty(), filter=InputMessagesFilterPhoneCalls())
        //    to avoid PeerIdNotSupportedError and InputFilterInvalidError.
        #expect(script.contains("from telethon.tl.functions.messages import SearchRequest"))
        #expect(script.contains("from telethon.tl.types import InputPeerEmpty"))
        #expect(script.contains("from telethon.utils import get_peer_id"))
        #expect(script.contains("peer=InputPeerEmpty()"))
        #expect(!script.contains("client.iter_messages(\n                target_dialog.entity,\n                limit=call_limit,\n                filter=InputMessagesFilterPhoneCalls()"))
        #expect(!script.contains("client.iter_messages(\n                None,\n                limit=max(call_limit * 3, 60),\n                filter=InputMessagesFilterPhoneCalls()"))

        // 2. resolve_target parses "Title | 9016806818" and "Title | id=9016806818" formats.
        #expect(script.contains("if \"|\" in t_cf:"))
        #expect(script.contains("if rhs.startswith(\"id=\"):"))

        // 3. Empty-query search with a chat specified falls back to reading that dialog.
        #expect(script.contains("if action == \"search\":"))
        #expect(script.contains("if not text_query:\n            if chat_query:"))

        // 4. Verify Python script syntax compiles cleanly.
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot_primary_tg_test_\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try script.write(to: tmp, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-m", "py_compile", tmp.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Python syntax error in primary_tg script: \(errText)")
    }

    // MARK: - 2. Apple Mail Fast JXA Script & osascript Timeout

    @Test("AppleConnectorsService Mail JXA avoids full mailbox materialization, supports OR queries, and bounds body probes")
    func appleMailJXAScriptOptimizations() {
        let script = AppleConnectorsService.buildFetchAppleMailScript(
            query: "3D друк OR печать OR оценка",
            limit: 10
        )

        #expect(!script.contains("const messages = inbox.messages();"))
        #expect(script.contains("inbox.messages.length"))
        #expect(script.contains("inbox.messages[idx]"))
        #expect(script.contains("query.split(/\\s+or\\s+/i)"))
        #expect(script.contains("Date.now() - startedAt"))
        #expect(script.contains("const maxBodyProbe = 10;"))
    }

    @Test("ProcessAppleScriptExecutor enforces timeout on hung osascript")
    func appleScriptExecutorTimeout() async {
        let executor = ProcessAppleScriptExecutor(timeoutSeconds: 1)
        let started = Date()
        do {
            _ = try await executor.runJXA("delay(15); 'done';")
            Issue.record("Expected ProcessAppleScriptExecutor to time out")
        } catch let error as PersonalConnectorError {
            let elapsed = Date().timeIntervalSince(started)
            #expect(elapsed < 10.0)
            #expect(error.localizedDescription.contains("timed out"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    // MARK: - 3. ProactiveCompanionEngine Read-Only & Anti-Nagging Prompt Alignment

    @Test("ProactiveCompanionEngine background scan prompts align with read-only policy and anti-nagging rules")
    func proactiveCompanionBackgroundPromptAlignment() {
        let config = ProactiveCompanionConfig(
            enabled: true,
            autoPrepareCommitments: true,
            scanPrimaryTelegram: true,
            scanPersonalConnectors: true
        )

        for trigger in [ProactiveCompanionTrigger.passiveHarvest, .returnedOnlineCatchUp, .dueCommitmentCheck] {
            let prompt = ProactiveCompanionEngine.buildCompanionPrompt(
                trigger: trigger,
                presence: .active,
                openTasksSummary: "task-1 (due tomorrow 09:00)",
                canNudgeOwner: true,
                config: config,
                hasPrimaryTelegram: true,
                hasPersonalConnectors: true
            )

            // Must NOT instruct background scans to call blocked voice transcription or write tools.
            #expect(!prompt.contains("to transcribe it locally via Parakeet/MLX STT"))
            #expect(!prompt.contains("IMMEDIATELY close that task via `[[TASK_LEDGER]]"))
            #expect(!prompt.contains("`action: \"create\"`"))

            // Must explicitly tell background scans they are read-only and voice transcription is disabled.
            #expect(prompt.contains("Voice transcription is DISABLED in background scans"))
            #expect(prompt.contains("NEVER call `primary_tg(action: \"transcribe_voice\""))
            #expect(prompt.contains("strictly READ-ONLY"))

            // Must include active-loop and anti-repeat anti-nagging guards.
            #expect(prompt.contains("loop_list"))
            #expect(prompt.contains("3 hours"))
        }

        // Manual foreground scan still keeps full interactive capabilities.
        let manualPrompt = ProactiveCompanionEngine.buildCompanionPrompt(
            trigger: .manualScan,
            presence: .active,
            openTasksSummary: "",
            canNudgeOwner: true,
            config: config,
            hasPrimaryTelegram: true,
            hasPersonalConnectors: true
        )
        #expect(manualPrompt.contains("MANUAL SCAN REQUESTED BY OWNER"))
        #expect(manualPrompt.contains("CLOSED-LOOP AUTO-CLOSE"))
    }

    // MARK: - 4. NativeToolRegistry Background Read-Only Schema Sanitization

    @Test("OpenBotToolRegistry.backgroundReadOnlyTools strips blocked actions and parameters")
    func backgroundReadOnlyToolSchemaSanitization() throws {
        let all = OpenBotToolRegistry.buildTools(
            vmAvailable: true,
            allowOutgoingCall: true,
            skillsEnabled: true
        )
        let restricted = OpenBotToolRegistry.backgroundReadOnlyTools(from: all)
        let names = Set(restricted.map { $0.name.uppercased() })

        #expect(names == BackgroundReadPolicy.tools)

        // Check primary_tg schema has no transcribe_voice action or property.
        let primaryTG = try #require(restricted.first { $0.name == "primary_tg" })
        let tgData = try JSONEncoder().encode(primaryTG.parameters)
        let tgJSON = String(data: tgData, encoding: .utf8) ?? ""
        #expect(!tgJSON.contains("transcribe_voice"))
        #expect(!tgJSON.contains("message_ids"))

        // Check task_ledger schema only permits action="list".
        let taskLedger = try #require(restricted.first { $0.name == "task_ledger" })
        let tlData = try JSONEncoder().encode(taskLedger.parameters)
        let tlJSON = String(data: tlData, encoding: .utf8) ?? ""
        #expect(tlJSON.contains("\"list\""))
        #expect(!tlJSON.contains("\"create\""))
        #expect(!tlJSON.contains("\"complete\""))
        #expect(!tlJSON.contains("\"delete\""))
    }

    // MARK: - 5. Execution-Path Tool Resolution & Runtime Policy Enforcement

    @Test("resolveTools sanitizes background scans, preserves manual mode, and BackgroundReadPolicy enforces forbidden calls at runtime")
    func resolveToolsAndRuntimeEnforcement() throws {
        // Background scan path (restricted = true)
        let bgTools = OpenBotToolRegistry.resolveTools(
            vmAvailable: true,
            allowOutgoingCall: true,
            skillsEnabled: true,
            backgroundReadOnly: true
        )
        #expect(Set(bgTools.map { $0.name.uppercased() }) == BackgroundReadPolicy.tools)
        let bgTG = try #require(bgTools.first { $0.name == "primary_tg" })
        let bgTGJSON = String(data: try JSONEncoder().encode(bgTG.parameters), encoding: .utf8) ?? ""
        #expect(!bgTGJSON.contains("transcribe_voice"))
        #expect(!bgTGJSON.contains("message_id"))

        let bgLedger = try #require(bgTools.first { $0.name == "task_ledger" })
        let bgLedgerJSON = String(data: try JSONEncoder().encode(bgLedger.parameters), encoding: .utf8) ?? ""
        #expect(bgLedgerJSON.contains("\"list\""))
        #expect(!bgLedgerJSON.contains("\"create\""))

        // Manual / foreground path (restricted = false) remains intact
        let manualTools = OpenBotToolRegistry.resolveTools(
            vmAvailable: true,
            allowOutgoingCall: true,
            skillsEnabled: true,
            backgroundReadOnly: false
        )
        let manualTG = try #require(manualTools.first { $0.name == "primary_tg" })
        let manualTGJSON = String(data: try JSONEncoder().encode(manualTG.parameters), encoding: .utf8) ?? ""
        #expect(manualTGJSON.contains("transcribe_voice"))

        let manualLedger = try #require(manualTools.first { $0.name == "task_ledger" })
        let manualLedgerJSON = String(data: try JSONEncoder().encode(manualLedger.parameters), encoding: .utf8) ?? ""
        #expect(manualLedgerJSON.contains("\"create\""))

        // Runtime enforcement still blocks forbidden calls even if a model fabricates them
        let cfg = ProactiveCompanionConfig(enabled: true, scanPrimaryTelegram: true, scanPersonalConnectors: true)
        #expect(!BackgroundReadPolicy.permits("PRIMARY_TG", payload: #"{"action":"read","chat":"123","transcribe_voice":true}"#, config: cfg))
        #expect(!BackgroundReadPolicy.permits("PRIMARY_TG", payload: #"{"action":"transcribe_voice","chat":"123"}"#, config: cfg))
        #expect(BackgroundReadPolicy.denialReason("PRIMARY_TG", payload: #"{"action":"read","chat":"123","transcribe_voice":true}"#, config: cfg).contains("transcribe_voice=false"))
        #expect(!BackgroundReadPolicy.permits("TASK_LEDGER", payload: #"{"action":"create","title":"Test"}"#, config: cfg))
        #expect(BackgroundReadPolicy.permits("TASK_LEDGER", payload: #"{"action":"list"}"#, config: cfg))
        #expect(BackgroundReadPolicy.permits("PRIMARY_TG", payload: #"{"action":"calls","limit":10}"#, config: cfg))
    }

    // MARK: - 6. In-Code Early Reminder, Explicit loopID Link, Restart Persistence & No False Suppression

    @Test("Passive scan stays silent before dueAt even without a linked loop, respects explicit loopID, and never suppresses similar-text tasks")
    func passiveScanStrictDueAtAndExplicitLoopLink() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot_dedup_early_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let engine = ProactiveCompanionEngine(storageURL: tmp)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Before dueAt (1h before, 1m before, 14h before) — silent even WITHOUT any linked loop.
        let dueInOneHour = TaskLedgerItem(
            id: "task-1h",
            title: "Submit lab report to advisor",
            dueAt: now.addingTimeInterval(3600)
        )
        let dueInOneMinute = TaskLedgerItem(
            id: "task-1m",
            title: "Call courier before pickup",
            dueAt: now.addingTimeInterval(60)
        )
        let dueTomorrow = TaskLedgerItem(
            id: "task-14h",
            title: "Send slides to team",
            dueAt: now.addingTimeInterval(14 * 3600)
        )
        for trigger in [ProactiveCompanionTrigger.passiveHarvest, .returnedOnlineCatchUp, .dueCommitmentCheck] {
            let beforeDue = engine.eligibleTasksForBackgroundNudge(
                tasks: [dueInOneHour, dueInOneMinute, dueTomorrow],
                activeLoops: [],
                trigger: trigger,
                now: now
            )
            #expect(beforeDue.isEmpty)
        }

        // At exact dueAt (now == dueAt), unlinked task becomes eligible.
        let atExactDue = engine.eligibleTasksForBackgroundNudge(
            tasks: [dueInOneMinute],
            activeLoops: [],
            trigger: .dueCommitmentCheck,
            now: now.addingTimeInterval(60)
        )
        #expect(atExactDue.map(\.id) == ["task-1m"])

        // 2. Explicit task.loopID == loop.id suppresses passive scan; similar text / @handle does NOT.
        let linkedTask = TaskLedgerItem(
            id: "task-linked01",
            title: "Pay electricity invoice for apartment",
            counterparty: "Landlord (@owner_rent)",
            loopID: "loop-invoice1",
            dueAt: now.addingTimeInterval(-300)
        )
        let similarTextDifferentTask = TaskLedgerItem(
            id: "task-similar02",
            title: "Pay electricity invoice for studio",
            counterparty: "Landlord (@owner_rent)",
            loopID: nil,
            dueAt: now.addingTimeInterval(-300)
        )
        let activeLoop = ProactiveLoop(
            id: "loop-invoice1",
            name: "Pay electricity invoice",
            prompt: "Remind owner to pay electricity invoice with @owner_rent",
            schedule: .oneShot(fireAt: now.addingTimeInterval(1800)),
            enabled: true,
            ownerChatID: "owner-1"
        )

        let eligible = engine.eligibleTasksForBackgroundNudge(
            tasks: [linkedTask, similarTextDifferentTask],
            activeLoops: [activeLoop],
            trigger: .passiveHarvest,
            now: now
        )

        // linkedTask is suppressed by explicit loopID; similarTextDifferentTask is NOT suppressed!
        #expect(eligible.map(\.id) == ["task-similar02"])
    }

    @Test("Linked loop delivers once on schedule, persists across restart, and does not suppress another similar-text task")
    func linkedLoopDeliveryRestartPersistenceAndIsolation() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot_dedup_persist_\(UUID().uuidString).json")
        let loopStoreURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot_loops_sched_\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: tmp)
            try? FileManager.default.removeItem(at: loopStoreURL)
        }

        let now = Date(timeIntervalSince1970: 1_800_050_000)
        let scheduler = ProactiveLoopScheduler(storageURL: loopStoreURL)

        // User explicitly asked to be reminded 10m from now (earlier than a later deadline).
        let explicitReminderTime = now.addingTimeInterval(600)
        let linkedLoop = try scheduler.createLoop(
            from: ProactiveLoopCreateRequest(
                name: "Send quarterly invoice to accountant",
                prompt: "Remind owner to send quarterly invoice to @acct_desk",
                schedule: .oneShot(fireAt: explicitReminderTime)
            ),
            ownerChatID: "owner-1",
            now: now
        )

        let linkedTask = TaskLedgerItem(
            id: "task-linked-acct",
            title: "Send quarterly invoice to accountant",
            counterparty: "Accountant (@acct_desk)",
            loopID: linkedLoop.id,
            dueAt: now.addingTimeInterval(-1800)
        )
        let siblingSimilarTask = TaskLedgerItem(
            id: "task-sibling-acct",
            title: "Send quarterly invoice copy to accountant",
            counterparty: "Accountant (@acct_desk)",
            loopID: nil,
            dueAt: now.addingTimeInterval(-1800)
        )

        let noQuiet = QuietHoursConfig(enabled: false)
        // Before scheduled time: loop does not fire.
        #expect(scheduler.claimDueLoops(now: now.addingTimeInterval(300), quietHours: noQuiet).isEmpty)

        // At scheduled time: linked loop fires exactly once.
        let atDue = scheduler.claimDueLoops(now: explicitReminderTime.addingTimeInterval(5), quietHours: noQuiet)
        #expect(atDue.map(\.id) == [linkedLoop.id])

        // Record delivery for the loop: ONLY linkedTask (matching task.loopID) is recorded, NOT siblingSimilarTask!
        let engine1 = ProactiveCompanionEngine(storageURL: tmp)
        let recorded = engine1.recordLoopReminderDelivered(
            loop: linkedLoop,
            openTasks: [linkedTask, siblingSimilarTask],
            now: explicitReminderTime.addingTimeInterval(10)
        )
        #expect(recorded == [linkedTask.id])

        // Simulate app restart: reload engine from disk.
        let reloadedEngine = ProactiveCompanionEngine(storageURL: tmp)
        let postRestart = reloadedEngine.eligibleTasksForBackgroundNudge(
            tasks: [linkedTask, siblingSimilarTask],
            activeLoops: [],
            trigger: .returnedOnlineCatchUp,
            now: explicitReminderTime.addingTimeInterval(15 * 60)
        )
        // linkedTask has NO duplicate after restart; siblingSimilarTask is unaffected and still eligible.
        #expect(postRestart.map(\.id) == [siblingSimilarTask.id])

        // Concurrent trigger protection: only the first claim wins for siblingSimilarTask.
        let firstClaim = reloadedEngine.claimTasksForReminder(taskIDs: [siblingSimilarTask.id], now: explicitReminderTime.addingTimeInterval(16 * 60))
        let secondClaim = reloadedEngine.claimTasksForReminder(taskIDs: [siblingSimilarTask.id], now: explicitReminderTime.addingTimeInterval(16 * 60 + 2))
        #expect(firstClaim == [siblingSimilarTask.id])
        #expect(secondClaim.isEmpty)
    }
}
