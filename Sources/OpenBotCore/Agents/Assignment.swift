import Foundation

/// One deadline and one call budget for a worker and its leaf consultations.
public actor AssignmentBudget {
    public nonisolated let deadline: ContinuousClock.Instant
    private var remaining: Int
    private var consulted = Set<UUID>()
    private var tools = Set<String>()
    private var peerUsage: [TokenUsage] = []

    public init(requests: Int, seconds: Int) {
        remaining = requests
        deadline = .now.advanced(by: .seconds(seconds))
    }

    public var needsFinalAnswer: Bool { remaining <= 1 }

    public func charge(peer: UUID? = nil, reserve: Int = 0) throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline, remaining > reserve else {
            throw SubagentError.invalidRequest("Assignment budget exhausted.")
        }
        if let peer {
            guard remaining > 1, consulted.insert(peer).inserted else {
                throw SubagentError.invalidRequest("Repeated consultation or no budget for synthesis.")
            }
        }
        remaining -= 1
    }

    public func allowTool(_ tag: String, payload: String) -> Bool {
        !Task.isCancelled && ContinuousClock.now < deadline &&
        tools.insert(tag + ":" + String(payload.prefix(4000))).inserted
    }

    public func account(_ usage: TokenUsage) { peerUsage.append(usage) }

    public func includingPeers(_ completion: ChatCompletionResult) -> ChatCompletionResult {
        let all = peerUsage + [completion.usage]
        peerUsage.removeAll()
        return ChatCompletionResult(text: completion.text, usage: TokenUsage(
            promptTokens: all.reduce(0) { $0 + $1.promptTokens },
            completionTokens: all.reduce(0) { $0 + $1.completionTokens },
            totalTokens: all.reduce(0) { $0 + $1.totalTokens },
            costUSD: all.reduce(0) { $0 + $1.costUSD },
            isEstimated: all.contains(where: \.isEstimated),
            cachedPromptTokens: all.reduce(0) { $0 + $1.cachedPromptTokens },
            cacheCreationTokens: all.reduce(0) { $0 + $1.cacheCreationTokens }))
    }
}

public struct PendingAssignment: Codable, Equatable, Sendable {
    public let runID: String
    public let agentID: UUID
    public let task: String
    public let context: String?
    public let direct: Bool
    public let taskID: String?

    public init(runID: String, agentID: UUID, task: String, context: String?, direct: Bool, taskID: String? = nil) {
        self.runID = runID
        self.agentID = agentID
        self.task = task
        self.context = context
        self.direct = direct
        self.taskID = taskID
    }
}

extension ResidentAgentStore {
    private func pendingFile(_ id: UUID) -> URL {
        directory.appendingPathComponent("pending-\(id.uuidString).json")
    }

    public func checkpoint(_ job: PendingAssignment) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(job).write(to: pendingFile(job.agentID), options: .atomic)
    }

    public func pending(_ id: UUID) throws -> PendingAssignment? {
        let url = pendingFile(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let job = try JSONDecoder().decode(PendingAssignment.self, from: Data(contentsOf: url))
        guard job.agentID == id else { throw SubagentError.invalidRequest("Assignment identity mismatch.") }
        return job
    }

    public func finish(_ id: UUID, runID: String) throws {
        if try pending(id)?.runID == runID { try FileManager.default.removeItem(at: pendingFile(id)) }
    }
}
