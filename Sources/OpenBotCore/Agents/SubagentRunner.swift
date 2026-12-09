import Foundation

// MARK: - Subagent Models

public enum SubagentStatus: String, Codable, Equatable, Sendable {
    case running
    case completed
    case failed
    case cancelled

    public var icon: String {
        switch self {
        case .running: "🔄"
        case .completed: "✅"
        case .failed: "❌"
        case .cancelled: "⏹"
        }
    }
}

public enum SubagentError: Error, LocalizedError, Equatable, Sendable {
    case invalidRequest(String)
    case maxDepthExceeded(depth: Int, maxDepth: Int)
    case maxConcurrentExceeded(maxConcurrent: Int)
    case notFound(String)
    case timedOut(seconds: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidRequest(let detail):
            return "Invalid subagent task request: \(detail)"
        case .maxDepthExceeded(let depth, let maxDepth):
            return "Subagent spawn depth \(depth) exceeds maximum allowed depth (\(maxDepth))."
        case .maxConcurrentExceeded(let maxConcurrent):
            return "Maximum concurrent background subagents reached (\(maxConcurrent)). Wait for a running worker to finish or cancel one."
        case .notFound(let id):
            return "Subagent '\(id)' not found."
        case .timedOut(let seconds):
            return "Subagent timed out after \(seconds)s."
        }
    }
}

public struct SubagentTaskRequest: Equatable, Sendable {
    public let role: String
    public let task: String
    public let skills: [String]
    public let context: String?
    public let model: String?
    public let timeoutSeconds: Int

    public init(
        role: String = "Background Worker",
        task: String,
        skills: [String] = [],
        context: String? = nil,
        model: String? = nil,
        timeoutSeconds: Int = 180
    ) {
        self.role = role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Background Worker" : String(role.prefix(64))
        self.task = String(task.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        self.skills = skills.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        self.context = context?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? String(context!.prefix(4000)) : nil
        self.model = model?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? model : nil
        self.timeoutSeconds = min(max(timeoutSeconds, 10), 600)
    }

    public static func parse(from rawBlock: String) -> Result<SubagentTaskRequest, SubagentError> {
        var cleaned = rawBlock.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else {
            return .failure(.invalidRequest("Empty payload."))
        }

        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let task = ((json["task"] as? String) ?? (json["prompt"] as? String) ?? (json["objective"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !task.isEmpty else {
                return .failure(.invalidRequest("'task' (or 'prompt') is required."))
            }

            let role = ((json["role"] as? String) ?? (json["name"] as? String) ?? "Background Worker")
            let skills: [String]
            if let arr = json["skills"] as? [String] {
                skills = arr
            } else if let single = json["skill"] as? String {
                skills = [single]
            } else {
                skills = []
            }
            let context = (json["context"] as? String)
            let model = (json["model"] as? String)
            let timeout = (json["timeout_seconds"] as? Int) ?? (json["timeout"] as? Int) ?? 180

            return .success(SubagentTaskRequest(
                role: role,
                task: task,
                skills: skills,
                context: context,
                model: model,
                timeoutSeconds: timeout
            ))
        }

        // Plain text fallback: treat entire block as the delegated task description
        return .success(SubagentTaskRequest(task: cleaned))
    }
}

public enum SubagentActivityKind: String, Codable, Equatable, Sendable {
    case status
    case thinking
    case toolCall
    case toolResult
    case message
}

public struct SubagentActivityEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let kind: SubagentActivityKind
    public let title: String
    public let detail: String?
    public let succeeded: Bool?

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        kind: SubagentActivityKind,
        title: String,
        detail: String? = nil,
        succeeded: Bool? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.title = title
        self.detail = detail
        self.succeeded = succeeded
    }
}

public struct SubagentRunRecord: Equatable, Sendable, Identifiable {
    public let id: String
    public let parentChatID: String
    public let role: String
    public let task: String
    public let boundSkillIDs: [String]
    public let depth: Int
    public var status: SubagentStatus
    public let startedAt: Date
    public var finishedAt: Date?
    public var result: String?
    public var error: String?
    public var usage: TokenUsage?
    public var events: [SubagentActivityEvent]

    public init(
        id: String = "sub-\(String(UUID().uuidString.prefix(8)).lowercased())",
        parentChatID: String,
        role: String,
        task: String,
        boundSkillIDs: [String],
        depth: Int,
        status: SubagentStatus = .running,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        result: String? = nil,
        error: String? = nil,
        usage: TokenUsage? = nil,
        events: [SubagentActivityEvent] = []
    ) {
        self.id = id
        self.parentChatID = parentChatID
        self.role = role
        self.task = task
        self.boundSkillIDs = boundSkillIDs
        self.depth = depth
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.result = result
        self.error = error
        self.usage = usage
        self.events = events
    }
}

// MARK: - Background Subagent Runner

/// Runs isolated background subagents (`delegate_task`) with bounded spawn depth,
/// concurrency limits, and explicit skill binding so heavy tasks do not block or bloat the main chat.
public final class SubagentRunner: @unchecked Sendable {
    public typealias LLMExecutor = @Sendable (
        _ systemPrompt: String,
        _ userPrompt: String,
        _ modelOverride: String?
    ) async throws -> ChatCompletionResult

    public typealias CompletionCallback = @Sendable (SubagentRunRecord) async -> Void

    public let maxSpawnDepth: Int
    public let maxConcurrentRuns: Int
    public let maxRetainedRecords: Int

    private let lock = NSLock()
    private var records: [SubagentRunRecord] = []
    private var runningTasks: [String: Task<Void, Never>] = [:]

    public init(
        maxSpawnDepth: Int = 2,
        maxConcurrentRuns: Int = 5,
        maxRetainedRecords: Int = 80
    ) {
        self.maxSpawnDepth = max(1, maxSpawnDepth)
        self.maxConcurrentRuns = max(1, maxConcurrentRuns)
        self.maxRetainedRecords = max(10, maxRetainedRecords)
    }

    // MARK: - Spawning & Prompt Isolation

    /// Default tool block tags stripped from a subagent's final output.
    public static let defaultToolTags: [String] = [
        "PRIMARY_TG",
        "CONNECTOR_QUERY",
        "MEDIA_QUERY",
        "DOC_QUERY",
        "SESSION_SEARCH",
        "SKILL_READ",
        "VM_EXEC",
        "HOST_EXEC",
        "CALL_OWNER",
        "DELEGATE_TASK",
        "TASK_LEDGER",
        "LOOP_CREATE",
        "LOOP_LIST",
        "LOOP_UPDATE",
        "LOOP_DELETE",
        "COMPANION_DIRECTIVE",
        "COMPANION_CONFIG",
        "SKILL_CREATE",
        "USER_PROFILE_UPDATE",
        "MEMORY_READ",
        "MEMORY_SEARCH",
        "MEMORY_SAVE",
        "WEB_SEARCH",
        "WEB_FETCH",
        "WEB_WATCH",
        "AUDIT_LOG",
        "DOCTOR",
        "MEDIA_LIBRARY",
        "TG_SEND_MEDIA",
        "VOICE_RETRANSCRIBE",
        "TG_REACT",
        "NO_ACTION",
        "NO_REPLY",
        "RELAY_TO_OWNER"
    ]

    /// Extracts the inner body of the first `[[TAG]]...[[/TAG]]` block (or leaked DSML/XML/`<tool_call>` equivalent) in `text`.
    public static func extractToolBlock(named tag: String, from text: String) -> String? {
        ToolBlockParser.extract(named: tag, from: text)
    }

    /// Strips all occurrences of the specified `[[TAG]]...[[/TAG]]` blocks and any leaked native tool-call markup from `text`.
    public static func stripToolBlocks(named tags: [String], from text: String) -> String {
        ToolBlockParser.stripToolBlocks(named: tags, from: text)
    }

    /// Runs a multi-step LLM + tool execution loop for a background subagent, accumulating token usage across turns.
    public static func runToolLoop(
        systemPrompt: String,
        userPrompt: String,
        maxSteps: Int = 50,
        stripTags: [String] = defaultToolTags,
        onEvent: (@Sendable (SubagentActivityEvent, TokenUsage?) async -> Void)? = nil,
        complete: @Sendable ([ChatMessage]) async throws -> ChatCompletionResult,
        handleToolCall: @Sendable (_ reply: String) async -> String?
    ) async throws -> ChatCompletionResult {
        let totalSteps = max(1, maxSteps)
        var workingMessages: [ChatMessage] = [
            ChatMessage(role: "system", content: systemPrompt),
            ChatMessage(role: "user", content: userPrompt)
        ]

        var totalPromptTokens = 0
        var totalCompletionTokens = 0
        var totalTokens = 0
        var totalCostUSD = 0.0
        var totalCachedPromptTokens = 0
        var totalCacheCreationTokens = 0
        var anyEstimated = false

        var lastReply = ""

        for step in 0..<totalSteps {
            try Task.checkCancellation()
            await onEvent?(
                SubagentActivityEvent(
                    kind: .status,
                    title: step == 0 ? "Analyzing task..." : "Step \(step + 1)..."
                ),
                nil
            )
            let completion = try await complete(workingMessages)
            totalPromptTokens += completion.usage.promptTokens
            totalCompletionTokens += completion.usage.completionTokens
            totalTokens += completion.usage.totalTokens
            totalCostUSD += completion.usage.costUSD
            totalCachedPromptTokens += completion.usage.cachedPromptTokens
            totalCacheCreationTokens += completion.usage.cacheCreationTokens
            anyEstimated = anyEstimated || completion.usage.isEstimated

            let runningUsage = TokenUsage(
                promptTokens: totalPromptTokens,
                completionTokens: totalCompletionTokens,
                totalTokens: totalTokens,
                costUSD: totalCostUSD,
                isEstimated: anyEstimated,
                cachedPromptTokens: totalCachedPromptTokens,
                cacheCreationTokens: totalCacheCreationTokens
            )

            if let reasoning = completion.reasoning, !reasoning.isEmpty {
                await onEvent?(
                    SubagentActivityEvent(
                        kind: .thinking,
                        title: "Reasoning (step \(step + 1))",
                        detail: String(reasoning.prefix(3000))
                    ),
                    runningUsage
                )
            }

            let reply = completion.text
            lastReply = reply

            let extractedCalls = ToolBlockParser.extractAll(from: reply, knownTags: stripTags)
            if step < totalSteps - 1, let firstCall = extractedCalls.first {
                await onEvent?(
                    SubagentActivityEvent(
                        kind: .toolCall,
                        title: firstCall.tag,
                        detail: String(firstCall.payload.prefix(600))
                    ),
                    runningUsage
                )
            }

            if step < totalSteps - 1, let toolFeedback = await handleToolCall(reply) {
                let isErr = toolFeedback.contains("_ERROR]") || toolFeedback.contains("_BLOCKED")
                await onEvent?(
                    SubagentActivityEvent(
                        kind: .toolResult,
                        title: extractedCalls.first?.tag ?? "Tool Result",
                        detail: String(toolFeedback.prefix(1200)),
                        succeeded: !isErr
                    ),
                    runningUsage
                )
                workingMessages.append(ChatMessage(role: "assistant", content: reply))
                let nextMessage: String
                if step == totalSteps - 2 {
                    nextMessage = toolFeedback + "\n\n[TOOL_BUDGET_FINAL] You have reached the tool call limit. Synthesize your final report now using all data gathered above without emitting any more tool blocks."
                } else {
                    nextMessage = toolFeedback
                }
                workingMessages.append(ChatMessage(role: "user", content: nextMessage))
                continue
            }

            let cleaned = stripToolBlocks(named: stripTags, from: reply)
            if cleaned.isEmpty && ToolBlockParser.containsLeakedToolMarkup(reply) && step < totalSteps - 1 {
                workingMessages.append(ChatMessage(role: "assistant", content: reply))
                workingMessages.append(ChatMessage(
                    role: "user",
                    content: "[TOOL_FORMAT_ERROR] Your previous response contained raw XML/DSML tool-call markup for an unsupported or unrecognized tool. Use only the documented [[TOOL_NAME]]...[[/TOOL_NAME]] blocks, or provide your final report in plain text."
                ))
                continue
            }
            let finalText: String
            if !cleaned.isEmpty {
                finalText = cleaned
            } else if ToolBlockParser.containsLeakedToolMarkup(reply) {
                finalText = "Task completed."
            } else {
                finalText = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let aggregatedUsage = TokenUsage(
                promptTokens: totalPromptTokens,
                completionTokens: totalCompletionTokens,
                totalTokens: totalTokens,
                costUSD: totalCostUSD,
                isEstimated: anyEstimated,
                cachedPromptTokens: totalCachedPromptTokens,
                cacheCreationTokens: totalCacheCreationTokens
            )
            return ChatCompletionResult(text: finalText, usage: aggregatedUsage)
        }

        let cleaned = stripToolBlocks(named: stripTags, from: lastReply)
        let finalText: String
        if !cleaned.isEmpty {
            finalText = cleaned
        } else if ToolBlockParser.containsLeakedToolMarkup(lastReply) {
            finalText = "Task completed."
        } else {
            finalText = lastReply.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let aggregatedUsage = TokenUsage(
            promptTokens: totalPromptTokens,
            completionTokens: totalCompletionTokens,
            totalTokens: totalTokens,
            costUSD: totalCostUSD,
            isEstimated: anyEstimated,
            cachedPromptTokens: totalCachedPromptTokens,
            cacheCreationTokens: totalCacheCreationTokens
        )
        return ChatCompletionResult(text: finalText, usage: aggregatedUsage)
    }

    /// Builds an isolated system prompt for a subagent with only the explicitly bound skills and enabled tools.
    public static func buildIsolatedSystemPrompt(
        role: String,
        depth: Int,
        maxDepth: Int,
        boundSkills: [AgentSkill],
        toolInstructions: String? = nil
    ) -> String {
        let trimmedTools = toolInstructions?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var sections: [String] = [
            "You are an isolated OpenBot background subagent.",
            "Role: \(role)",
            "Delegation depth: \(depth)/\(maxDepth). Do not spawn further subagents unless strictly necessary.",
            "Instructions:",
            "- Focus strictly on the delegated objective and produce a concise, structured, actionable result for the parent agent and user.",
            "- Do not include meta-chatter or ask clarifying questions unless blocked — make reasonable assumptions and state them clearly.",
            "- Stay within your isolated context; do not assume access to unshared parent conversation turns."
        ]

        if !trimmedTools.isEmpty {
            sections.append("- You HAVE live access to the tools listed under AVAILABLE TOOLS below. Call them directly to gather real data instead of guessing or claiming you lack tool access.")
            sections.append("- Emit one tool block per turn and wait for its result before making the next tool call or writing your final report.")
        }

        if !boundSkills.isEmpty {
            sections.append("")
            sections.append("=== BOUND SKILLS (\(boundSkills.count)) ===")
            for skill in boundSkills {
                sections.append("--- Skill: \(skill.name) (/\(skill.id)) ---")
                sections.append(skill.instructions)
            }
        }

        if !trimmedTools.isEmpty {
            sections.append("")
            sections.append("=== AVAILABLE TOOLS ===")
            sections.append(trimmedTools)
        }

        return sections.joined(separator: "\n")
    }

    /// Spawns a non-blocking background subagent and returns its initial `.running` record immediately.
    @discardableResult
    public func spawn(
        request: SubagentTaskRequest,
        parentChatID: String,
        depth: Int = 1,
        availableSkills: [AgentSkill] = [],
        toolInstructions: String? = nil,
        executor: @escaping LLMExecutor,
        onComplete: CompletionCallback? = nil
    ) throws -> SubagentRunRecord {
        guard depth >= 1, depth <= maxSpawnDepth else {
            throw SubagentError.maxDepthExceeded(depth: depth, maxDepth: maxSpawnDepth)
        }

        // Resolve explicitly requested enabled skills
        let requestedSet = Set(request.skills.map { $0.lowercased() })
        let boundSkills = availableSkills.filter { skill in
            skill.isEnabled && requestedSet.contains(skill.id.lowercased())
        }

        let record = SubagentRunRecord(
            parentChatID: parentChatID,
            role: request.role,
            task: request.task,
            boundSkillIDs: boundSkills.map(\.id),
            depth: depth,
            status: .running,
            startedAt: Date()
        )

        try lock.withLock {
            if runningTasks.count >= maxConcurrentRuns {
                throw SubagentError.maxConcurrentExceeded(maxConcurrent: maxConcurrentRuns)
            }
            records.insert(record, at: 0)
            if records.count > maxRetainedRecords {
                records.removeLast(records.count - maxRetainedRecords)
            }
        }

        let systemPrompt = Self.buildIsolatedSystemPrompt(
            role: request.role,
            depth: depth,
            maxDepth: maxSpawnDepth,
            boundSkills: boundSkills,
            toolInstructions: toolInstructions
        )
        let userPrompt: String
        if let context = request.context, !context.isEmpty {
            userPrompt = "Delegated Task:\n\(request.task)\n\nProvided Context:\n\(context)"
        } else {
            userPrompt = "Delegated Task:\n\(request.task)"
        }

        let timeoutSec = request.timeoutSeconds
        let modelOverride = request.model
        let recordID = record.id

        let task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let completion = try await Self.runWithTimeout(seconds: timeoutSec) {
                    try await executor(systemPrompt, userPrompt, modelOverride)
                }

                if Task.isCancelled {
                    let cancelledRecord = self.finishRecord(
                        id: recordID,
                        status: .cancelled,
                        result: nil,
                        error: "Cancelled by user",
                        usage: nil
                    )
                    if let cancelledRecord, let onComplete {
                        await onComplete(cancelledRecord)
                    }
                    return
                }

                let finished = self.finishRecord(
                    id: recordID,
                    status: .completed,
                    result: completion.text,
                    error: nil,
                    usage: completion.usage
                )
                if let finished, let onComplete {
                    await onComplete(finished)
                }
            } catch is CancellationError {
                let cancelledRecord = self.finishRecord(
                    id: recordID,
                    status: .cancelled,
                    result: nil,
                    error: "Cancelled by user",
                    usage: nil
                )
                if let cancelledRecord, let onComplete {
                    await onComplete(cancelledRecord)
                }
            } catch {
                let failed = self.finishRecord(
                    id: recordID,
                    status: .failed,
                    result: nil,
                    error: error.localizedDescription,
                    usage: nil
                )
                if let failed, let onComplete {
                    await onComplete(failed)
                }
            }
        }

        lock.withLock {
            // Only store task if it has not already finished synchronously
            if records.first(where: { $0.id == recordID })?.status == .running {
                runningTasks[recordID] = task
            }
        }

        return record
    }

    // MARK: - Management & Inspection

    /// Appends a live activity event (thinking, tool call, result, or status) to an active subagent record.
    @discardableResult
    public func appendEvent(
        forID id: String,
        event: SubagentActivityEvent,
        usage: TokenUsage? = nil
    ) -> SubagentRunRecord? {
        lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id == id }) else { return nil }
            records[idx].events.append(event)
            if records[idx].events.count > 200 {
                records[idx].events.removeFirst(records[idx].events.count - 200)
            }
            if let usage {
                records[idx].usage = usage
            }
            return records[idx]
        }
    }

    /// Appends a live activity event to the currently running subagent matching `parentChatID` + `role` + `task`.
    @discardableResult
    public func appendEventToMatchingActive(
        parentChatID: String,
        role: String,
        task: String,
        event: SubagentActivityEvent,
        usage: TokenUsage? = nil
    ) -> SubagentRunRecord? {
        lock.withLock {
            guard let idx = records.firstIndex(where: {
                $0.status == .running && $0.parentChatID == parentChatID && $0.role == role && $0.task == task
            }) else { return nil }
            records[idx].events.append(event)
            if records[idx].events.count > 200 {
                records[idx].events.removeFirst(records[idx].events.count - 200)
            }
            if let usage {
                records[idx].usage = usage
            }
            return records[idx]
        }
    }

    public func allRecords() -> [SubagentRunRecord] {
        lock.withLock { records }
    }

    public func activeRecords() -> [SubagentRunRecord] {
        lock.withLock { records.filter { $0.status == .running } }
    }

    public func record(withID id: String) -> SubagentRunRecord? {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lock.withLock { records.first { $0.id.lowercased() == needle } }
    }

    @discardableResult
    public func cancel(id: String) throws -> SubagentRunRecord {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let result: (Task<Void, Never>?, SubagentRunRecord)? = lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id.lowercased() == needle }) else {
                return nil
            }
            let matchedID = records[idx].id
            let running = runningTasks.removeValue(forKey: matchedID)
            if records[idx].status == .running {
                records[idx].status = .cancelled
                records[idx].finishedAt = Date()
                records[idx].error = "Cancelled by user"
            }
            return (running, records[idx])
        }
        guard let (running, updated) = result else {
            throw SubagentError.notFound(id)
        }
        running?.cancel()
        return updated
    }

    @discardableResult
    public func cancelAll() -> Int {
        let toCancel: [Task<Void, Never>] = lock.withLock {
            let tasks = Array(runningTasks.values)
            runningTasks.removeAll()
            let now = Date()
            for idx in records.indices where records[idx].status == .running {
                records[idx].status = .cancelled
                records[idx].finishedAt = now
                records[idx].error = "Cancelled by user"
            }
            return tasks
        }
        for task in toCancel {
            task.cancel()
        }
        return toCancel.count
    }

    public func formatStatusReport(limit: Int = 10) -> String {
        let items = Array(allRecords().prefix(limit))
        guard !items.isEmpty else {
            return "No background subagents have been launched yet."
        }
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"

        return items.map { rec in
            let skillsTag = rec.boundSkillIDs.isEmpty ? "" : " · skills: \(rec.boundSkillIDs.joined(separator: ", "))"
            let timeInfo = df.string(from: rec.startedAt)
            let taskPreview = String(rec.task.replacingOccurrences(of: "\n", with: " ").prefix(80))
            return "\(rec.status.icon) `\(rec.id)` · **\(rec.role)** [\(rec.status.rawValue), depth \(rec.depth)\(skillsTag)] (\(timeInfo))\n   Task: \(taskPreview)"
        }.joined(separator: "\n")
    }

    // MARK: - Private Helpers

    private func finishRecord(
        id: String,
        status: SubagentStatus,
        result: String?,
        error: String?,
        usage: TokenUsage?
    ) -> SubagentRunRecord? {
        lock.withLock {
            runningTasks.removeValue(forKey: id)
            guard let idx = records.firstIndex(where: { $0.id == id }) else { return nil }
            // Preserve explicit cancellation if already cancelled
            if records[idx].status == .cancelled && status != .cancelled {
                return nil
            }
            records[idx].status = status
            records[idx].finishedAt = Date()
            records[idx].result = result
            records[idx].error = error
            records[idx].usage = usage
            return records[idx]
        }
    }

    private static func runWithTimeout<T: Sendable>(
        seconds: Int,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw SubagentError.timedOut(seconds: seconds)
            }
            guard let first = try await group.next() else {
                throw SubagentError.timedOut(seconds: seconds)
            }
            group.cancelAll()
            return first
        }
    }
}
