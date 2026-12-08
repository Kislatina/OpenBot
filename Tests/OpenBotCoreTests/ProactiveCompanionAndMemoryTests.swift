import Foundation
import Testing
@testable import OpenBotCore

@Suite("Proactive Companion, Vault Tools & Risk Auto-Approve Tests")
struct ProactiveCompanionAndMemoryTests {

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
    }
}
