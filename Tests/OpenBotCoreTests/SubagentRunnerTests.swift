import Foundation
import Testing
@testable import OpenBotCore

@Suite("Background SubagentRunner Tests")
struct SubagentRunnerTests {

    private func makeSkill(id: String, name: String, instructions: String, enabled: Bool = true) -> AgentSkill {
        AgentSkill(
            id: id,
            name: name,
            description: "Skill \(name)",
            instructions: instructions,
            isEnabled: enabled,
            directoryPath: "/tmp/\(id)",
            skillFilePath: "/tmp/\(id)/SKILL.md"
        )
    }

    @Test("SubagentTaskRequest parses JSON, fenced JSON, and plain text shorthand")
    func testRequestParsing() throws {
        let fenced = """
        ```json
        {
          "role": "Research Analyst",
          "task": "Compare SQLite FTS5 and Tantivy for local search",
          "skills": ["research-analyst", "code-reviewer"],
          "context": "Target platform is macOS Swift 6",
          "model": "google/gemini-2.5-flash",
          "timeout_seconds": 120
        }
        ```
        """
        let req = try SubagentTaskRequest.parse(from: fenced).get()
        #expect(req.role == "Research Analyst")
        #expect(req.task.contains("SQLite FTS5"))
        #expect(req.skills == ["research-analyst", "code-reviewer"])
        #expect(req.context == "Target platform is macOS Swift 6")
        #expect(req.model == "google/gemini-2.5-flash")
        #expect(req.timeoutSeconds == 120)

        let plain = try SubagentTaskRequest.parse(from: "Summarize the last 5 commits").get()
        #expect(plain.role == "Background Worker")
        #expect(plain.task == "Summarize the last 5 commits")
        #expect(plain.skills.isEmpty)

        let empty = SubagentTaskRequest.parse(from: #"{"role": "Worker"}"#)
        if case .failure(.invalidRequest) = empty {
            // Expected
        } else {
            Issue.record("Expected invalidRequest error when task is missing")
        }
    }

    @Test("SubagentRunner isolates context, binds requested enabled skills only, and reports completion")
    func testSkillBindingAndCompletion() async throws {
        let runner = SubagentRunner(maxSpawnDepth: 2, maxConcurrentRuns: 2)
        let skills = [
            makeSkill(id: "research-analyst", name: "Research Analyst", instructions: "USE_STRUCTURED_TLDR"),
            makeSkill(id: "disabled-skill", name: "Disabled", instructions: "SHOULD_NOT_APPEAR", enabled: false),
            makeSkill(id: "unrelated", name: "Unrelated", instructions: "UNRELATED_INSTRUCTIONS")
        ]

        let capturedPrompt = PromptCaptureBox()
        let completionGate = AsyncGate<SubagentRunRecord>()

        let req = SubagentTaskRequest(
            role: "Deep Researcher",
            task: "Investigate webhook security",
            skills: ["research-analyst", "disabled-skill"],
            context: "Localhost listener only"
        )

        let initial = try runner.spawn(
            request: req,
            parentChatID: "42",
            depth: 1,
            availableSkills: skills,
            executor: { systemPrompt, userPrompt, _ in
                capturedPrompt.store(system: systemPrompt, user: userPrompt)
                return ChatCompletionResult(
                    text: "TL;DR: Bind to 127.0.0.1 and use constant-time Bearer token comparison.",
                    usage: TokenUsage(promptTokens: 120, completionTokens: 45, costUSD: 0.0002)
                )
            },
            onComplete: { record in
                await completionGate.fulfill(record)
            }
        )

        #expect(initial.boundSkillIDs == ["research-analyst"])

        let finished = await completionGate.wait()
        #expect(finished.id == initial.id)
        #expect(finished.status == .completed)
        #expect(finished.result?.contains("127.0.0.1") == true)
        #expect(finished.usage?.totalTokens == 165)

        let (sys, usr) = capturedPrompt.load()
        #expect(sys.contains("USE_STRUCTURED_TLDR"))
        #expect(!sys.contains("SHOULD_NOT_APPEAR"))
        #expect(!sys.contains("UNRELATED_INSTRUCTIONS"))
        #expect(usr.contains("Localhost listener only"))
    }

    @Test("SubagentRunner enforces maxSpawnDepth, maxConcurrentRuns, and cancellation")
    func testDepthConcurrencyAndCancellation() async throws {
        let runner = SubagentRunner(maxSpawnDepth: 2, maxConcurrentRuns: 1)

        // Depth > maxSpawnDepth is rejected immediately
        let depthReq = SubagentTaskRequest(task: "Too deep")
        #expect(throws: SubagentError.maxDepthExceeded(depth: 3, maxDepth: 2)) {
            _ = try runner.spawn(
                request: depthReq,
                parentChatID: "1",
                depth: 3,
                executor: { _, _, _ in ChatCompletionResult(text: "ok", usage: TokenUsage(promptTokens: 1, completionTokens: 1, costUSD: 0)) }
            )
        }

        // Start a long-running task to occupy the single concurrency slot
        let running = try runner.spawn(
            request: SubagentTaskRequest(task: "Long research"),
            parentChatID: "1",
            depth: 1,
            executor: { _, _, _ in
                try await Task.sleep(for: .seconds(30))
                return ChatCompletionResult(text: "done", usage: TokenUsage(promptTokens: 1, completionTokens: 1, costUSD: 0))
            }
        )

        // Second concurrent spawn must fail with maxConcurrentExceeded
        #expect(throws: SubagentError.maxConcurrentExceeded(maxConcurrent: 1)) {
            _ = try runner.spawn(
                request: SubagentTaskRequest(task: "Second concurrent task"),
                parentChatID: "1",
                depth: 1,
                executor: { _, _, _ in ChatCompletionResult(text: "ok", usage: TokenUsage(promptTokens: 1, completionTokens: 1, costUSD: 0)) }
            )
        }

        // Cancel the running task
        let cancelled = try runner.cancel(id: running.id)
        #expect(cancelled.status == .cancelled)
        #expect(runner.activeRecords().isEmpty)
    }

    @Test("SubagentRunner injects tool instructions and executes multi-step tool loops with usage aggregation")
    func testToolInstructionsAndMultiStepLoop() async throws {
        let runner = SubagentRunner(maxSpawnDepth: 2, maxConcurrentRuns: 2)
        let completionGate = AsyncGate<SubagentRunRecord>()
        let stepBox = StepCounterBox()

        let toolDocs = """
        [[PRIMARY_TG]]
        {"action": "read", "chat": "@eRadarrua", "limit": 20}
        [[/PRIMARY_TG]]
        """

        let initial = try runner.spawn(
            request: SubagentTaskRequest(role: "OSINT Analyst", task: "Check @eRadarrua updates"),
            parentChatID: "99",
            depth: 1,
            toolInstructions: toolDocs,
            executor: { systemPrompt, userPrompt, _ in
                #expect(systemPrompt.contains("=== AVAILABLE TOOLS ==="))
                #expect(systemPrompt.contains("[[PRIMARY_TG]]"))
                return try await SubagentRunner.runToolLoop(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    maxSteps: 6,
                    complete: { messages in
                        let step = stepBox.next()
                        if step == 1 {
                            return ChatCompletionResult(
                                text: "[[PRIMARY_TG]]\n{\"action\": \"read\", \"chat\": \"@eRadarrua\", \"limit\": 5}\n[[/PRIMARY_TG]]",
                                usage: TokenUsage(promptTokens: 100, completionTokens: 20, costUSD: 0.001)
                            )
                        } else {
                            let lastUser = messages.last?.content ?? ""
                            #expect(lastUser.contains("[PRIMARY_TG_MESSAGES"))
                            return ChatCompletionResult(
                                text: "Summary: All clear on @eRadarrua based on latest posts.",
                                usage: TokenUsage(promptTokens: 200, completionTokens: 40, costUSD: 0.002)
                            )
                        }
                    },
                    handleToolCall: { reply in
                        if let payload = SubagentRunner.extractToolBlock(named: "PRIMARY_TG", from: reply) {
                            #expect(payload.contains("@eRadarrua"))
                            return "[PRIMARY_TG_MESSAGES chat=\"@eRadarrua\" count=1 read_only=true]\n10:00 All clear."
                        }
                        return nil
                    }
                )
            },
            onComplete: { record in
                await completionGate.fulfill(record)
            }
        )

        let finished = await completionGate.wait()
        #expect(finished.id == initial.id)
        #expect(finished.status == .completed)
        #expect(finished.result == "Summary: All clear on @eRadarrua based on latest posts.")
        #expect(finished.usage?.promptTokens == 300)
        #expect(finished.usage?.completionTokens == 60)
        #expect(finished.usage?.totalTokens == 360)
    }

    @Test("SubagentRunner.runToolLoop enforces maxSteps budget and strips stray tool blocks")
    func testToolLoopBudgetAndStripping() async throws {
        let stepBox = StepCounterBox()
        let sawBudgetNotice = FlagBox()

        let result = try await SubagentRunner.runToolLoop(
            systemPrompt: "sys",
            userPrompt: "usr",
            maxSteps: 3,
            complete: { messages in
                let step = stepBox.next()
                if let last = messages.last?.content, last.contains("[TOOL_BUDGET_FINAL]") {
                    sawBudgetNotice.setTrue()
                }
                if step < 3 {
                    return ChatCompletionResult(
                        text: "[[PRIMARY_TG]]{\"action\":\"status\"}[[/PRIMARY_TG]]",
                        usage: TokenUsage(promptTokens: 10, completionTokens: 5, costUSD: 0)
                    )
                }
                return ChatCompletionResult(
                    text: "Final report [[PRIMARY_TG]]{\"action\":\"status\"}[[/PRIMARY_TG]] ready.",
                    usage: TokenUsage(promptTokens: 10, completionTokens: 5, costUSD: 0)
                )
            },
            handleToolCall: { reply in
                SubagentRunner.extractToolBlock(named: "PRIMARY_TG", from: reply) != nil ? "[PRIMARY_TG_STATUS ok=true]" : nil
            }
        )

        #expect(sawBudgetNotice.value == true)
        #expect(result.text == "Final report  ready.")
        #expect(result.usage.totalTokens == 45)
    }

    @Test("SubagentRunner.runToolLoop executes parallel native toolCalls via handleTool")
    func testNativeParallelToolCalls() async throws {
        let stepBox = StepCounterBox()
        let result = try await SubagentRunner.runToolLoop(
            systemPrompt: "sys",
            userPrompt: "audit memory",
            maxSteps: 6,
            complete: { messages in
                let step = stepBox.next()
                if step == 1 {
                    return ChatCompletionResult(
                        text: "",
                        usage: TokenUsage(promptTokens: 50, completionTokens: 25, costUSD: 0.001),
                        toolCalls: [
                            NativeToolCall(id: "call_1", name: "memory_read", argumentsJSON: #"{"title":"Index"}"#),
                            NativeToolCall(id: "call_2", name: "memory_search", argumentsJSON: #"{"query":"project","limit":5}"#)
                        ]
                    )
                }
                let toolMessages = messages.filter { $0.role == "tool" }
                #expect(toolMessages.count == 2)
                #expect(toolMessages[0].toolCallID == "call_1")
                #expect(toolMessages[1].toolCallID == "call_2")
                return ChatCompletionResult(
                    text: "Audit complete: 0 broken links.",
                    usage: TokenUsage(promptTokens: 80, completionTokens: 15, costUSD: 0.001)
                )
            },
            handleTool: { tag, payload in
                if tag == "MEMORY_READ" { return "[MEMORY_NOTE] \(payload)" }
                if tag == "MEMORY_SEARCH" { return "[MEMORY_SEARCH_RESULTS] \(payload)" }
                return nil
            }
        )

        #expect(result.text == "Audit complete: 0 broken links.")
        #expect(result.usage.totalTokens == 170)
    }

    @Test("SubagentRunner.runToolLoop recovers from mismatched [[TAG]]...[[/OTHER_TAG]] and empty replies")
    func testRecoveryFromMalformedTagAndEmptyReply() async throws {
        let stepBox = StepCounterBox()
        let result = try await SubagentRunner.runToolLoop(
            systemPrompt: "sys",
            userPrompt: "audit",
            maxSteps: 6,
            complete: { messages in
                let step = stepBox.next()
                switch step {
                case 1:
                    // Reasoning-only turn with empty text and no tool calls
                    return ChatCompletionResult(
                        text: "",
                        usage: TokenUsage(promptTokens: 20, completionTokens: 10, costUSD: 0),
                        reasoning: "Thinking about audit..."
                    )
                case 2:
                    #expect(messages.last?.content.contains("[EMPTY_RESPONSE]") == true)
                    // Mismatched closing tag typo
                    return ChatCompletionResult(
                        text: "Searching memory.\n\n[[MEMORY_SEARCH]]\n{\"query\": \"projects\"}\n[[/MEMORY_READ]]",
                        usage: TokenUsage(promptTokens: 30, completionTokens: 20, costUSD: 0)
                    )
                default:
                    #expect(messages.last?.content.contains("[TOOL_FORMAT_ERROR]") == true)
                    return ChatCompletionResult(
                        text: "Recovered final report.",
                        usage: TokenUsage(promptTokens: 40, completionTokens: 10, costUSD: 0)
                    )
                }
            },
            handleTool: { _, _ in nil }
        )

        #expect(result.text == "Recovered final report.")
        #expect(result.usage.totalTokens == 130)
    }

    @Test("OpenRouterClient.effectiveMaxTokens ensures reasoning headroom")
    func testEffectiveMaxTokensForReasoning() {
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 4096, reasoningEffort: nil) == 4096)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 4096, reasoningEffort: ResolvedReasoningEffort.none) == 4096)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 1024, reasoningEffort: .low) == 4096)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 4096, reasoningEffort: .medium) == 8192)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 4096, reasoningEffort: .high) == 16384)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 4096, reasoningEffort: .max) == 16384)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: 24000, reasoningEffort: .max) == 24000)
        #expect(OpenRouterClient.effectiveMaxTokens(requested: nil, reasoningEffort: .max) == nil)
    }
}

private final class StepCounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}

private final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func setTrue() {
        lock.withLock { flag = true }
    }

    var value: Bool {
        lock.withLock { flag }
    }
}

private final class PromptCaptureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var system = ""
    private var user = ""

    func store(system: String, user: String) {
        lock.withLock {
            self.system = system
            self.user = user
        }
    }

    func load() -> (String, String) {
        lock.withLock { (system, user) }
    }
}

private actor AsyncGate<T: Sendable> {
    private var value: T?
    private var waiters: [CheckedContinuation<T, Never>] = []

    func fulfill(_ value: T) {
        self.value = value
        for w in waiters {
            w.resume(returning: value)
        }
        waiters.removeAll()
    }

    func wait() async -> T {
        if let value { return value }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
