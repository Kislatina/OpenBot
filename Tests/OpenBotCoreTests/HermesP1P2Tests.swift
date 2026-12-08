import Foundation
import Testing
@testable import OpenBotCore

@Suite("Hermes P1/P2 Proactive Features Tests")
struct HermesP1P2Tests {

    // MARK: - 1. SQLite Task Ledger

    @Test("TaskLedgerStore persists tasks across reopens, sorts by priority/due date, and parses tool payloads")
    func testTaskLedgerCRUDAndToolParsing() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-ledger-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("state.db")
        let store = try TaskLedgerStore(databaseURL: dbURL)

        let now = Date()
        let low = try store.createTask(
            title: "Archive old notes",
            priority: .low,
            dueAt: now.addingTimeInterval(3600 * 48),
            now: now
        )
        let urgent = try store.createTask(
            title: "Send Q2 investor update",
            details: "Include churn metrics",
            priority: .urgent,
            chatID: "12345",
            dueAt: now.addingTimeInterval(-3600), // overdue
            now: now
        )
        let high = try store.createTask(
            title: "Review PR #42",
            priority: .high,
            dueAt: now.addingTimeInterval(3600 * 4),
            now: now
        )

        // Reopen database from disk to verify persistence
        let reopened = try TaskLedgerStore(databaseURL: dbURL)
        let active = reopened.listTasks(includeCompleted: false)
        #expect(active.count == 3)
        #expect(active[0].id == urgent.id)
        #expect(active[0].isOverdue == true)
        #expect(active[1].id == high.id)
        #expect(active[2].id == low.id)

        // Transition status to done and verify stats
        let completed = try reopened.updateStatus(id: high.id, status: .done, appendedDetails: "Merged cleanly.")
        #expect(completed.status == .done)
        #expect(completed.completedAt != nil)
        #expect(completed.details.contains("Merged cleanly."))

        let stats = reopened.stats()
        #expect(stats.activeCount == 2)
        #expect(stats.doneCount == 1)
        #expect(stats.overdueCount == 1)

        // Delete task
        try reopened.deleteTask(id: low.id)
        #expect(reopened.task(id: low.id) == nil)

        // Tool payload parsing
        let createResult = TaskLedgerToolAction.parse(from: """
        {"action": "create", "title": "Check server disk", "priority": "high", "due_in_hours": 6}
        """, now: now)
        if case .success(.create(let title, _, let prio, let due, _, _)) = createResult {
            #expect(title == "Check server disk")
            #expect(prio == .high)
            #expect(due != nil)
        } else {
            Issue.record("Expected create action, got \(createResult)")
        }

        let completeResult = TaskLedgerToolAction.parse(from: #"{"action": "complete", "id": "task-1234"}"#)
        #expect(completeResult == .success(.updateStatus(id: "task-1234", status: .done, details: nil)))

        // Slash command parsing
        #expect(ChatCommandRouter.parse("/tasks") == .tasks(.list(includeCompleted: false)))
        #expect(ChatCommandRouter.parse("/tasks all") == .tasks(.list(includeCompleted: true)))
        #expect(ChatCommandRouter.parse("/tasks add Renew SSL cert") == .tasks(.add(title: "Renew SSL cert")))
        #expect(ChatCommandRouter.parse("/todo done task-abcd") == .tasks(.done(id: "task-abcd")))
    }

    // MARK: - 2. USER.md Dialectical Profile Store

    @Test("UserProfileStore creates USER.md, merges dialectical observations without duplicates, and preserves manual edits")
    func testUserProfileStoreDialecticalMerge() throws {
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-user-profile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempVault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        let store = UserProfileStore()
        let initial = try store.loadProfile(inVaultAt: tempVault.path)
        #expect(initial.fileURL.lastPathComponent == "USER.md")
        #expect(initial.markdown.contains("## Communication Style"))
        #expect(initial.markdown.contains("## Working Rhythms & Active Hours"))

        let rawLLMOutput = """
        ```json
        [
          {"section": "working_rhythms", "fact": "Deep work block every morning from 09:00 to 12:00", "confidence": 0.92},
          {"section": "communication_style", "fact": "Prefers bullet-point summaries over long paragraphs", "confidence": 0.88},
          {"section": "behavioral_patterns", "fact": "Low confidence guess", "confidence": 0.30}
        ]
        ```
        """
        let observations = UserProfileStore.parseObservations(from: rawLLMOutput)
        #expect(observations.count == 3)

        let firstMerge = try store.applyObservations(observations, minConfidence: 0.65, inVaultAt: tempVault.path)
        #expect(firstMerge.addedCount == 2)
        #expect(firstMerge.document.markdown.contains("Deep work block every morning from 09:00 to 12:00"))
        #expect(firstMerge.document.markdown.contains("Prefers bullet-point summaries over long paragraphs"))
        #expect(!firstMerge.document.markdown.contains("Low confidence guess"))

        // Second merge with same observations should deduplicate completely
        let secondMerge = try store.applyObservations(observations, minConfidence: 0.65, inVaultAt: tempVault.path)
        #expect(secondMerge.addedCount == 0)

        // Slash commands
        #expect(ChatCommandRouter.parse("/profile") == .profile(.show))
        #expect(ChatCommandRouter.parse("/profile refresh") == .profile(.refresh))
        #expect(ChatCommandRouter.parse("/user") == .profile(.show))
    }

    @Test("UserProfileStore parses native user_profile_update payloads with fact, entry, and alias keys")
    func testUserProfileStoreNativeToolPayloads() throws {
        // Native tool schema uses `fact` + valid UserProfileSection enum values
        let tools = OpenBotToolRegistry.buildTools(vmAvailable: false, allowOutgoingCall: false, skillsEnabled: false)
        let profileTool = try #require(tools.first(where: { $0.name == "user_profile_update" }))
        if case .object(let schema) = profileTool.parameters,
           case .array(let required) = schema["required"] {
            #expect(required == [.string("fact")])
        } else {
            Issue.record("Expected object schema with required=[fact] for user_profile_update")
        }

        // Legacy/model-hallucinated `entry` key (previously caused USER_PROFILE_UPDATE to fail)
        let entryPayload = #"{"section": "proactive_preferences", "entry": "Do not ping during family dinner."}"#
        let parsedEntry = UserProfileStore.parseObservations(from: entryPayload)
        #expect(parsedEntry.count == 1)
        #expect(parsedEntry.first?.section == .proactivePreferences)
        #expect(parsedEntry.first?.fact == "Do not ping during family dinner.")

        // Canonical `fact` key with brackets inside text
        let factPayload = #"{"section": "communication_style", "fact": "Prefers [short] status updates in Russian.", "confidence": 0.95}"#
        let parsedFact = UserProfileStore.parseObservations(from: factPayload)
        #expect(parsedFact.count == 1)
        #expect(parsedFact.first?.section == .communicationStyle)
        #expect(parsedFact.first?.fact == "Prefers [short] status updates in Russian.")
        #expect(parsedFact.first?.confidence == 0.95)

        // Batch `entries` array under a single section
        let batchPayload = #"{"section": "working_rhythms", "entries": ["Starts work around 10:00", "Prefers calls after 14:00"]}"#
        let parsedBatch = UserProfileStore.parseObservations(from: batchPayload)
        #expect(parsedBatch.count == 2)
        #expect(parsedBatch.allSatisfy { $0.section == .workingRhythms })
    }

    // MARK: - 3. Closed Learning Loop (SkillReflectionEngine)

    @Test("SkillReflectionEngine gates trivial turns, creates new skills, and refines existing skills with version bumps")
    func testSkillReflectionClosedLearningLoop() throws {
        let tempSkills = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-reflect-skills-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempSkills, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempSkills) }

        let engine = SkillReflectionEngine(minimumStepsForReflection: 2)
        let manager = SkillManager()

        // Trivial 0-step chat should not trigger reflection
        let trivial = TaskExecutionTrajectory(chatID: "1", userGoal: "Hi!", steps: [], finalReply: "Hello!")
        #expect(engine.shouldReflect(on: trivial) == false)

        // Multi-step trajectory should trigger reflection
        let complex = TaskExecutionTrajectory(
            chatID: "1",
            userGoal: "Check disk space and clean Xcode derived data",
            steps: [
                SkillTrajectoryStep(toolName: "HOST_EXEC", inputSummary: "df -h", outputSummary: "95% full", succeeded: true),
                SkillTrajectoryStep(toolName: "HOST_EXEC", inputSummary: "du -sh ~/Library/Developer/Xcode/DerivedData", outputSummary: "28G", succeeded: true)
            ],
            finalReply: "Found 28 GB in DerivedData."
        )
        #expect(engine.shouldReflect(on: complex) == true)

        // 1. Parse and apply CREATE decision
        let createJSON = """
        {
          "action": "create",
          "skill_id": "xcode-disk-cleanup",
          "name": "Xcode Disk Cleanup",
          "description": "Diagnose macOS disk usage and inspect Xcode DerivedData safely.",
          "triggers": ["disk", "xcode", "deriveddata"],
          "tags": ["macos", "xcode"],
          "instructions": "# Xcode Disk Cleanup\\n\\n1. Run `df -h` first.\\n2. Inspect DerivedData size before proposing cleanup.",
          "lessons_learned": ["Always check `df -h` before scanning large directories."],
          "rationale": "Reusable macOS maintenance workflow."
        }
        """
        let createDecision = engine.parseDecision(from: createJSON)
        #expect(createDecision.action == .create)

        let createdRecord = try engine.applyDecision(
            createDecision,
            existingSkills: [],
            skillManager: manager,
            inDirectory: tempSkills.path
        )
        #expect(createdRecord?.action == .create)
        #expect(createdRecord?.skillID == "xcode-disk-cleanup")
        #expect(createdRecord?.newVersion == "1.0.0")

        let loadedAfterCreate = try manager.loadSkills(at: tempSkills.path)
        #expect(loadedAfterCreate.count == 1)
        #expect(loadedAfterCreate[0].instructions.contains("## Lessons Learned"))

        // 2. Parse and apply REFINE decision -> bumps version 1.0.0 -> 1.0.1 and appends lesson
        let refineJSON = """
        {
          "action": "refine",
          "skill_id": "xcode-disk-cleanup",
          "triggers": ["storage"],
          "lessons_learned": ["Check iOS DeviceSupport archives too if DerivedData is small."],
          "rationale": "Added DeviceSupport check."
        }
        """
        let refineDecision = engine.parseDecision(from: refineJSON)
        let refinedRecord = try engine.applyDecision(
            refineDecision,
            existingSkills: loadedAfterCreate,
            skillManager: manager,
            inDirectory: tempSkills.path
        )
        #expect(refinedRecord?.action == .refine)
        #expect(refinedRecord?.newVersion == "1.0.1")

        let loadedAfterRefine = try manager.loadSkills(at: tempSkills.path)
        #expect(loadedAfterRefine[0].version == "1.0.1")
        #expect(loadedAfterRefine[0].instructions.contains("iOS DeviceSupport"))
        #expect(loadedAfterRefine[0].triggers.contains("storage"))
    }

    // MARK: - 4. Prompt Cache Stabilization & Auto Tool-Result Pruning

    @Test("PromptCacheController freezes static prefix within TTL, isolates dynamic suffix, and prunes old heavy tool outputs")
    func testPromptCacheAndToolResultPruning() {
        let controller = PromptCacheController()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let heavyOutput1 = "[HOST_RESULT exit_code=0 executed=true risk=low]\nSTDOUT:\n" + String(repeating: "log-line-12345\n", count: 80)
        let heavyOutput2 = "[MEDIA_RESULT]\nTranscript:\n" + String(repeating: "spoken-words-abcde ", count: 80)
        let recentOutput = "[CONNECTOR_RESULT]\n" + String(repeating: "recent-email-body ", count: 60)

        let conversation: [ChatMessage] = [
            ChatMessage(role: "user", content: "Check logs, video, and mail"),
            ChatMessage(role: "assistant", content: "[[HOST_EXEC]]cat app.log[[/HOST_EXEC]]"),
            ChatMessage(role: "user", content: heavyOutput1),
            ChatMessage(role: "assistant", content: "[[MEDIA_QUERY]]...[[/MEDIA_QUERY]]"),
            ChatMessage(role: "user", content: heavyOutput2),
            ChatMessage(role: "assistant", content: "[[CONNECTOR_QUERY]]...[[/CONNECTOR_QUERY]]"),
            ChatMessage(role: "user", content: recentOutput)
        ]

        // Turn 1: cold miss -> freezes prefix v1 and prunes oldest 2 heavy tool results (keeping last 1)
        let turn1 = controller.prepareMessages(
            chatID: "owner-1",
            stableSystemPrefix: "STATIC PREFIX V1 + USER.MD",
            dynamicSystemSuffix: "Current time: 10:00",
            conversationMessages: conversation,
            cacheEnabled: true,
            ttlSeconds: 300,
            pruneToolResults: true,
            keepRecentToolResults: 1,
            pruneThresholdChars: 400,
            now: t0
        )

        #expect(turn1.wasCacheHit == false)
        #expect(turn1.messages[0] == ChatMessage(role: "system", content: "STATIC PREFIX V1 + USER.MD"))
        // Conversation history sits directly after the frozen static prefix so volatile timestamps never bust history cache
        #expect(turn1.messages[1] == ChatMessage(role: "user", content: "Check logs, video, and mail"))
        #expect(turn1.pruningReport.prunedCount == 2)
        #expect(turn1.pruningReport.savedChars > 1000)
        // Dynamic per-turn context is isolated at the very tail
        #expect(turn1.messages.last?.role == "user")
        #expect(turn1.messages.last?.content.hasPrefix(PromptCacheController.dynamicContextMarker) == true)
        #expect(turn1.messages.last?.content.contains("Current time: 10:00") == true)
        // Most recent tool result (right before tail live context) must be preserved verbatim
        #expect(turn1.messages[turn1.messages.count - 2].content == recentOutput)
        // Older heavy tool results must be compacted
        #expect(turn1.messages.contains { $0.content.hasPrefix("[PRUNED_TOOL_RESULT") })

        // Turn 2 (60s later, within 300s TTL): even if candidate prefix changed, frozen prefix is reused byte-for-byte
        // AND mid-loop tool-result pruning is skipped on warm cache hits to avoid mutating the cached prefix.
        let turn2 = controller.prepareMessages(
            chatID: "owner-1",
            stableSystemPrefix: "STATIC PREFIX V2 (MUTATED)",
            dynamicSystemSuffix: "Current time: 10:01",
            conversationMessages: conversation,
            cacheEnabled: true,
            ttlSeconds: 300,
            pruneToolResults: true,
            keepRecentToolResults: 1,
            pruneThresholdChars: 400,
            now: t0.addingTimeInterval(60)
        )
        #expect(turn2.wasCacheHit == true)
        #expect(turn2.messages[0].content == "STATIC PREFIX V1 + USER.MD")
        #expect(turn2.messages[1].content == "Check logs, video, and mail")
        #expect(turn2.messages.last?.content.contains("Current time: 10:01") == true)
        #expect(turn2.pruningReport.prunedCount == 0)

        // Turn 3 (after TTL expires at +400s): refreshes to new prefix V2
        let turn3 = controller.prepareMessages(
            chatID: "owner-1",
            stableSystemPrefix: "STATIC PREFIX V2 (MUTATED)",
            dynamicSystemSuffix: "Current time: 10:07",
            conversationMessages: [ChatMessage(role: "user", content: "After TTL")],
            cacheEnabled: true,
            ttlSeconds: 300,
            now: t0.addingTimeInterval(400)
        )
        #expect(turn3.wasCacheHit == false)
        #expect(turn3.messages[0].content == "STATIC PREFIX V2 (MUTATED)")

        controller.recordProviderUsage(TokenUsage(
            promptTokens: 2000,
            completionTokens: 200,
            costUSD: 0.01,
            cachedPromptTokens: 1500,
            cacheCreationTokens: 500
        ))
        controller.recordProviderUsage(TokenUsage(
            promptTokens: 1000,
            completionTokens: 100,
            costUSD: 0.005,
            cachedPromptTokens: 0,
            cacheCreationTokens: 0
        ))

        let snap = controller.snapshot(for: "owner-1", now: t0.addingTimeInterval(405))
        #expect(snap.cacheHits == 1)
        #expect(snap.cacheMisses == 2)
        #expect(snap.prefixRefreshes == 1)
        #expect(snap.providerPromptTokens == 3000)
        #expect(snap.providerCachedTokens == 1500)
        #expect(snap.providerTokenHitRatePercent == 50.0)
        #expect(snap.prunedToolMessagesCount == 2)

        // Slash command parsing
        #expect(ChatCommandRouter.parse("/usage") == .usage)
        #expect(ChatCommandRouter.parse("/cache") == .usage)
    }

    @Test("OpenRouterClient supports multi-breakpoint caching for Claude/Gemini, skips volatile tail, and sorts JSON keys deterministically")
    func testOpenRouterPromptCacheHelpers() throws {
        #expect(OpenRouterClient.supportsOpenRouterExplicitCacheControl(model: "anthropic/claude-sonnet-4") == true)
        #expect(OpenRouterClient.supportsOpenRouterExplicitCacheControl(model: "google/gemini-2.5-pro") == true)
        #expect(OpenRouterClient.supportsOpenRouterExplicitCacheControl(model: "openai/gpt-4o") == false)

        let msgs: [ChatMessage] = [
            ChatMessage(role: "system", content: "FROZEN PREFIX"),
            ChatMessage(role: "user", content: "Hello"),
            ChatMessage(role: "assistant", content: "Hi there"),
            ChatMessage(role: "user", content: "Run check"),
            ChatMessage(role: "user", content: "\(PromptCacheController.dynamicContextMarker)\nCurrent local time: 2026-12-08 23:10")
        ]
        // Rolling breakpoint must land on "Run check" (index 3), NOT on volatile [LIVE_TURN_CONTEXT] (index 4)
        #expect(OpenRouterClient.lastStableHistoryBreakpointIndex(in: msgs) == 3)

        // Deterministic JSON serialization sorts dictionary keys identically
        let schema = JSONSchemaValue.objectSchema(
            properties: [
                "z_param": .prop("string", description: "Last alphabetically"),
                "a_param": .prop("string", description: "First alphabetically"),
                "m_param": .prop("integer", description: "Middle alphabetically")
            ],
            required: ["a_param"]
        )
        let data1 = try OpenRouterClient.deterministicJSONEncoder().encode(schema)
        let data2 = try OpenRouterClient.deterministicJSONEncoder().encode(schema)
        #expect(data1 == data2)
        let jsonString = String(data: data1, encoding: .utf8) ?? ""
        let aIdx = try #require(jsonString.range(of: "\"a_param\"")?.lowerBound)
        let mIdx = try #require(jsonString.range(of: "\"m_param\"")?.lowerBound)
        let zIdx = try #require(jsonString.range(of: "\"z_param\"")?.lowerBound)
        #expect(aIdx < mIdx && mIdx < zIdx)
    }
}
