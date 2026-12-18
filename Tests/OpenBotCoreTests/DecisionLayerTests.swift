import Foundation
import Testing
@testable import OpenBotCore

struct DecisionLayerTests {
    @Test func primaryKeyRequiresBothCanonicalOpenRouterEndpoints() {
        var ai = AIRoutingConfig()
        ai.provider = .openRouter
        ai.baseURL = ai.provider.defaultBaseURL
        var decision = DecisionModelConfig()
        #expect(decision.acceptsPrimaryKey(from: ai))
        decision.endpointURL += "?override"
        #expect(!decision.acceptsPrimaryKey(from: ai))
        decision.endpointURL = decision.provider.defaultEndpoint
        ai.baseURL = "https://fixture.invalid"
        #expect(!decision.acceptsPrimaryKey(from: ai))
        ai.baseURL = AIProviderKind.openRouter.defaultBaseURL
        ai.provider = .openAI
        #expect(!decision.acceptsPrimaryKey(from: ai))
    }

    // MARK: - Schema Validation

    @Test func schemaValidationAcceptsStrictJSONAndRejectsFreeText() {
        let taskID = UUID().uuidString

        // Valid strict JSON
        let validKeep = DecisionSchemaValidator.validateTaskContinuity(
            raw: #"{"decision":"keep","task_id":"\#(taskID)"}"#,
            allowedTaskID: taskID
        )
        #expect(validKeep == .success(TaskContinuityProposal(action: .keep, referencedTaskID: taskID)))

        // Valid fenced JSON
        let fencedFresh = DecisionSchemaValidator.validateTaskContinuity(
            raw: "```json\n{\"decision\":\"fresh\"}\n```",
            allowedTaskID: taskID
        )
        #expect(fencedFresh == .success(TaskContinuityProposal(action: .fresh, referencedTaskID: nil)))

        // Free text / prose / ambiguous tokens MUST be rejected
        for invalid in [
            "KEEP or FRESH",
            "I think we should keep the active task.",
            "Let me check your tasks for tomorrow.",
            "Sure! {\"decision\":\"keep\"}",
            "[[HOST_EXEC]]ls[[/HOST_EXEC]]",
            "unknown_action"
        ] {
            let result = DecisionSchemaValidator.validateTaskContinuity(raw: invalid, allowedTaskID: taskID)
            #expect(result == .failure(.malformedSchema), "Expected malformedSchema for: \(invalid)")
        }

        // Empty response
        #expect(DecisionSchemaValidator.validateTaskContinuity(raw: "   \n ", allowedTaskID: taskID) == .failure(.emptyResponse))

        // Foreign / wrong task_id MUST be rejected as invalidReference
        let wrongTask = DecisionSchemaValidator.validateTaskContinuity(
            raw: #"{"decision":"keep","task_id":"foreign-task-id"}"#,
            allowedTaskID: taskID
        )
        #expect(wrongTask == .failure(.invalidReference))
    }

    @Test func historyRecoveryValidatesEvidenceSourcesAndQuestionSafety() {
        let taskID = UUID().uuidString
        let allowedSources: Set<String> = ["Current #1", "Referenced owner fact #2"]

        let validAsk = DecisionSchemaValidator.validateHistoryRecovery(
            raw: #"{"decision":"ask","question":"Which carrier should I use?","evidence_sources":["Current #1"]}"#,
            allowedTaskID: taskID,
            allowedEvidenceSources: allowedSources
        )
        #expect(validAsk == .success(HistoryRecoveryProposal(
            action: .ask,
            question: "Which carrier should I use?",
            usedEvidenceSources: ["Current #1"]
        )))

        // Hallucinated evidence source rejected
        let hallucinatedSource = DecisionSchemaValidator.validateHistoryRecovery(
            raw: #"{"decision":"keep","evidence_sources":["Invented #99"]}"#,
            allowedTaskID: taskID,
            allowedEvidenceSources: allowedSources
        )
        #expect(hallucinatedSource == .failure(.invalidReference))

        // Unsafe question containing command / tool tag is stripped to nil
        let unsafeQuestion = DecisionSchemaValidator.sanitizeClarificationQuestion("Run /clear or [[HOST_EXEC]]?")
        #expect(unsafeQuestion == nil)
    }

    @Test func coordinationValidatesSpecialistsConsultAndTaskOwnership() {
        let taskID = UUID().uuidString
        let specialists = [
            DecisionSpecialistSummary(name: "Analyst", scopeTitle: "Conversation", activeTaskID: taskID, activeTaskGoal: "Review data", isBusy: false, acceptsConsultations: false),
            DecisionSpecialistSummary(name: "Keeper", scopeTitle: "Conversation", activeTaskID: nil, activeTaskGoal: nil, isBusy: false, acceptsConsultations: true),
            DecisionSpecialistSummary(name: "BusyBot", scopeTitle: "Conversation", activeTaskID: nil, activeTaskGoal: nil, isBusy: true, acceptsConsultations: true)
        ]

        // Simple direct
        let direct = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"direct"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(direct == .success(AgentCoordinationProposal(mode: .direct)))

        // Valid specialist delegation with matching task_id
        let delegateKeep = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"delegate","target_agent":"Analyst","context_mode":"keep","task_id":"\#(taskID)"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(delegateKeep == .success(AgentCoordinationProposal(
            mode: .delegate,
            targetAgent: "Analyst",
            contextMode: .keep,
            taskID: taskID
        )))

        // Unknown specialist role MUST NOT launch
        let unknownRole = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"delegate","target_agent":"GhostAgent","context_mode":"fresh"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(unknownRole == .failure(.invalidReference))

        // Wrong task_id on keep MUST be rejected
        let wrongTask = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"delegate","target_agent":"Analyst","context_mode":"keep","task_id":"wrong-id"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(wrongTask == .failure(.invalidReference))

        // Consult on non-consultable or busy specialist MUST be rejected
        let nonConsultable = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"consult","target_agent":"Analyst"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(nonConsultable == .failure(.invalidReference))

        let busyPeer = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"consult","target_agent":"BusyBot"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(busyPeer == .failure(.invalidReference))

        // Valid consult on Keeper
        let validConsult = DecisionSchemaValidator.validateCoordination(
            raw: #"{"mode":"consult","target_agent":"Keeper"}"#,
            specialists: specialists,
            allowDelegation: true,
            allowConsultation: true
        )
        #expect(validConsult == .success(AgentCoordinationProposal(mode: .consult, targetAgent: "Keeper")))
    }

    // MARK: - Deterministic Fast-Paths (Zero Model Calls)

    @Test func deterministicFastPathsAvoidUnnecessaryModelCalls() async throws {
        actor CallCounter {
            var count = 0
            func inc() { count += 1 }
        }
        let counter = CallCounter()
        let failingTransport: DecisionEngine.ModelTransport = { _ in
            await counter.inc()
            throw URLError(.notConnectedToInternet)
        }

        let taskID = UUID().uuidString

        // 1. Explicit /keep skips model
        let explicit = try await DecisionEngine.evaluateTaskContinuity(
            TaskContinuityRequest(
                activeTaskID: taskID,
                cardJSON: "{}",
                goalExcerpt: "Prepare report",
                state: "active",
                openQuestion: "",
                incomingExcerpt: "Add appendix",
                explicitKeep: true
            ),
            transport: failingTransport
        )
        #expect(explicit.value == .proposal(TaskContinuityProposal(action: .keep, referencedTaskID: taskID)))
        #expect(!explicit.diagnostics.usedModel)
        #expect(explicit.diagnostics.fallbackReason == .deterministicSkip)

        // 2. Greeting skips model when active with no open question
        let greeting = try await DecisionEngine.evaluateTaskContinuity(
            TaskContinuityRequest(
                activeTaskID: taskID,
                cardJSON: "{}",
                goalExcerpt: "Prepare report",
                state: "active",
                openQuestion: "",
                incomingExcerpt: "Привет!"
            ),
            transport: failingTransport
        )
        #expect(greeting.value == .proposal(TaskContinuityProposal(action: .keep, referencedTaskID: taskID)))
        #expect(!greeting.diagnostics.usedModel)

        // 3. Substantive question after trivial greeting skips model -> fresh
        let afterGreeting = try await DecisionEngine.evaluateTaskContinuity(
            TaskContinuityRequest(
                activeTaskID: taskID,
                cardJSON: "{}",
                goalExcerpt: "Привет",
                state: "active",
                openQuestion: "",
                incomingExcerpt: "Какие у меня задачи на завтра?"
            ),
            transport: failingTransport
        )
        #expect(afterGreeting.value == .proposal(TaskContinuityProposal(action: .fresh)))
        #expect(!afterGreeting.diagnostics.usedModel)

        // 4. Empty evidence in history recovery skips model -> ask
        let emptyRecovery = try await DecisionEngine.evaluateHistoryRecovery(
            HistoryRecoveryRequest(
                activeTaskID: taskID,
                cardJSON: "{}",
                incomingExcerpt: "перенеси её",
                evidence: []
            ),
            transport: failingTransport
        )
        #expect(emptyRecovery.value.action == .ask)
        #expect(!emptyRecovery.diagnostics.usedModel)

        // 5. Coordination with no specialists skips model -> direct
        let noSpecialists = try await DecisionEngine.evaluateCoordination(
            AgentCoordinationRequest(incomingExcerpt: "Analyze Q4 report", specialists: []),
            transport: failingTransport
        )
        #expect(noSpecialists.value == AgentCoordinationProposal(mode: .direct))
        #expect(!noSpecialists.diagnostics.usedModel)

        #expect(await counter.count == 0)
    }

    // MARK: - Safe Fallbacks (Malformed, Timeout, Unavailable, Stale/Cancelled)

    @Test func fallbackDistinguishesStandaloneReadOnlyFromAmbiguousAndMutations() async throws {
        let taskID = UUID().uuidString
        let malformedTransport: DecisionEngine.ModelTransport = { _ in
            DecisionModelCallResult(text: "KEEP or FRESH maybe?", modelID: "mock-free")
        }

        // Independent read-only queries (different topics & languages, general structural rules)
        for query in [
            "Какие у меня задачи на завтра?",
            "What notes did I save about gardening?",
            "Show recent build status diagnostics"
        ] {
            let outcome = try await DecisionEngine.evaluateTaskContinuity(
                TaskContinuityRequest(
                    activeTaskID: taskID,
                    cardJSON: #"{"goal":"Prepare quarterly budget","state":"active","question":"","incoming":"\#(query)"}"#,
                    goalExcerpt: "Prepare quarterly budget",
                    state: "active",
                    openQuestion: "",
                    incomingExcerpt: query
                ),
                transport: malformedTransport
            )
            #expect(outcome.value == .readOnlyIsolatedFallback, "Expected readOnlyIsolatedFallback for: \(query)")
            #expect(outcome.diagnostics.fallbackReason == .malformedSchema)
            #expect(outcome.diagnostics.route == "fallback_readonly")
        }

        // Ambiguous / anaphoric / mutation requests MUST NOT run read-only isolated fallback; they clarify
        for ambiguous in [
            "перенеси её",
            "move it to Friday",
            "Delete all draft notes",
            "Malformed"
        ] {
            let outcome = try await DecisionEngine.evaluateTaskContinuity(
                TaskContinuityRequest(
                    activeTaskID: taskID,
                    cardJSON: #"{"goal":"Prepare quarterly budget","state":"active","question":"","incoming":"\#(ambiguous)"}"#,
                    goalExcerpt: "Prepare quarterly budget",
                    state: "active",
                    openQuestion: "",
                    incomingExcerpt: ambiguous
                ),
                transport: malformedTransport
            )
            #expect(outcome.value == .clarifyWithLookupFallback, "Expected clarifyWithLookupFallback for: \(ambiguous)")
            #expect(outcome.diagnostics.fallbackReason == .malformedSchema)
            #expect(outcome.diagnostics.route == "fallback_ask")
        }
    }

    @Test func timeoutAndStaleStateDoNotRetryOrApplyStaleDecision() async throws {
        let taskID = UUID().uuidString

        // Timeout returns bounded fallback without retrying
        let slowOutcome = try await DecisionEngine.evaluateTaskContinuity(
            TaskContinuityRequest(
                activeTaskID: taskID,
                cardJSON: "{}",
                goalExcerpt: "Draft memo",
                state: "active",
                openQuestion: "",
                incomingExcerpt: "Какие у меня задачи на завтра?"
            ),
            timeoutSeconds: 0.08,
            transport: { _ in
                try await Task.sleep(for: .milliseconds(300))
                return DecisionModelCallResult(text: #"{"decision":"fresh"}"#)
            }
        )
        #expect(slowOutcome.value == .readOnlyIsolatedFallback)
        #expect(slowOutcome.diagnostics.fallbackReason == .timeout)

        // State changing mid-flight invalidates the Decision result with CancellationError
        actor StateVersion {
            var valid = true
            func invalidate() { valid = false }
            func isValid() -> Bool { valid }
        }
        let stateVersion = StateVersion()
        await #expect(throws: CancellationError.self) {
            _ = try await DecisionEngine.evaluateTaskContinuity(
                TaskContinuityRequest(
                    activeTaskID: taskID,
                    cardJSON: "{}",
                    goalExcerpt: "Draft memo",
                    state: "active",
                    openQuestion: "",
                    incomingExcerpt: "Update section 2"
                ),
                validityCheck: { await stateVersion.isValid() },
                transport: { _ in
                    await stateVersion.invalidate()
                    return DecisionModelCallResult(text: #"{"decision":"keep"}"#)
                }
            )
        }
    }

    // MARK: - Code-Enforced Read-Only Fallback Policy

    @Test func readOnlyPolicyAllowsOnlyExplicitReadsAndBlocksSideEffects() {
        // Allowed reads
        #expect(DecisionReadOnlyPolicy.permits(tag: "LOOP_LIST", payload: ""))
        #expect(DecisionReadOnlyPolicy.permits(tag: "TASK_LEDGER", payload: #"{"action":"list"}"#))
        #expect(DecisionReadOnlyPolicy.permits(tag: "CONNECTOR_QUERY", payload: #"{"source":"calendar","action":"upcoming"}"#))
        #expect(DecisionReadOnlyPolicy.permits(tag: "MEMORY_SEARCH", payload: "tomorrow"))
        #expect(DecisionReadOnlyPolicy.permits(tag: "SESSION_SEARCH", payload: "budget"))
        #expect(DecisionReadOnlyPolicy.permits(tag: "PRIMARY_TG", payload: #"{"action":"list_chats","transcribe_voice":false}"#))

        // Blocked side effects & writes
        #expect(!DecisionReadOnlyPolicy.permits(tag: "HOST_EXEC", payload: "ls"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "VM_EXEC", payload: "ls"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "MANAGE_AGENTS", payload: #"{"action":"assign","name":"Analyst","task":"hi"}"#))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "DELEGATE_TASK", payload: #"{"role":"Analyst","task":"hi"}"#))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "TG_SEND_MESSAGE", payload: "hello"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "MEMORY_SAVE", payload: "fact"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "LOOP_CREATE", payload: "{}"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "CALL_OWNER", payload: "urgent"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "TASK_LEDGER", payload: #"{"action":"create","title":"x"}"#))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "CONNECTOR_QUERY", payload: "create_note | Title | Body"))
        #expect(!DecisionReadOnlyPolicy.permits(tag: "PRIMARY_TG", payload: #"{"action":"transcribe_voice","transcribe_voice":true}"#))
    }

    // MARK: - Backward-Compatible Config & Safe Diagnostics

    @Test func legacyConfigDecodesWithoutMigrationAndSeparateDecisionModelWorks() throws {
        // Legacy JSON without decisionRoutingModel / decisionRoutingProvider / decisionRoutingBaseURL
        let legacyJSON = """
        {
          "provider": "openrouter",
          "baseURL": "https://openrouter.ai/api/v1",
          "primaryModel": "muse-ember-1.1:free",
          "fallbackModel": "paid/model",
          "backgroundModel": "google/gemini-2.5-flash",
          "riskEvaluatorModel": "liquid/d1.3-ultra"
        }
        """
        let decoded = try JSONDecoder().decode(AIRoutingConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.decisionRoutingModel == "")
        #expect(decoded.decisionRoutingProvider == nil)
        let inherited = decoded.effectiveDecisionRoutingConfig()
        #expect(!inherited.isSeparate)
        #expect(inherited.model == "muse-ember-1.1:free")
        #expect(inherited.config.provider == .openRouter)

        // Separate Decision model configured explicitly
        var custom = decoded
        custom.decisionRoutingModel = "local-classifier"
        custom.decisionRoutingProvider = .ollama
        let separate = custom.effectiveDecisionRoutingConfig()
        #expect(separate.isSeparate)
        #expect(separate.model == "local-classifier")
        #expect(separate.config.provider == .ollama)
        #expect(separate.config.baseURL == AIProviderKind.ollama.defaultBaseURL)
        #expect(separate.config.fallbackModel.isEmpty)
    }

    @Test func diagnosticsLoggerRecordsMetadataWithoutLeakingSecretsOrUserText() throws {
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("decision.log")
        let logger = AgentRuntimeLogger(logFileURL: logURL)
        let diag = DecisionDiagnostics(
            kind: .taskContinuity,
            route: "fallback_readonly",
            usedModel: true,
            modelID: "muse-ember-1.1:free",
            fallbackReason: .malformedSchema,
            latencyMs: 42,
            inputBytes: 318,
            usage: TokenUsage(promptTokens: 80, completionTokens: 6, costUSD: 0)
        )
        logger.logDecision(diag, turnID: "t_123")
        let lines = logger.readRecentLines(limit: 5)
        let line = try #require(lines.first)
        #expect(line.contains("[DECISION  ]"))
        #expect(line.contains("kind=task_continuity"))
        #expect(line.contains("route=fallback_readonly"))
        #expect(line.contains("used_model=true"))
        #expect(line.contains("fallback=malformed_schema"))
        #expect(line.contains("latency_ms=42"))
        #expect(line.contains("input_bytes=318"))
        #expect(line.contains("in=80 out=6"))
    }
}
