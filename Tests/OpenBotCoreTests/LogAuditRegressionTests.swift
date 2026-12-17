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
            _ = try await executor.runJXA("delay(5); 'done';")
            Issue.record("Expected ProcessAppleScriptExecutor to time out")
        } catch let error as PersonalConnectorError {
            let elapsed = Date().timeIntervalSince(started)
            #expect(elapsed < 4.0)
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
}
