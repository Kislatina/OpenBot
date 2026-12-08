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
