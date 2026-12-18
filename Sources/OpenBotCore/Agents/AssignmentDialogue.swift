import Foundation

/// Ephemeral working history. A run is one exchange, not the identity of the assignment.
public struct AssignmentDialogue: Sendable {
    public enum Mode: String, Sendable { case keep, compact, fresh }
    public let id: String
    public let agentID: UUID
    public let budget: AssignmentBudget
    public let deadline: ContinuousClock.Instant
    public private(set) var messages: [ChatMessage] = []
    private var prompts = Set<String>()

    public init(agentID: UUID, id: String = UUID().uuidString, seconds: Int = AgentRunLimits.seconds) {
        self.id = id
        self.agentID = agentID
        deadline = .now.advanced(by: .seconds(seconds))
        budget = AssignmentBudget(requests: AgentRunLimits.requests, seconds: seconds)
    }

    public mutating func begin(agent: UUID, taskID: String?, mode: Mode, prompt: String) throws -> Mode {
        guard agent == agentID, deadline > .now,
              mode == .fresh ? (messages.isEmpty && taskID == nil) : taskID == id else {
            throw SubagentError.invalidRequest("Missing, expired or mismatched assignment. Check list before continuing.")
        }
        let key = prompt.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard prompts.count < 12, prompts.insert(key).inserted else {
            throw SubagentError.invalidRequest("Repeated exchange or dialogue limit reached. Report progress to the owner.")
        }
        if mode == .compact || messages.reduce(0, { $0 + $1.content.count }) > 12000 || messages.count >= 12 {
            messages = Self.compact(messages)
            return .compact
        }
        return mode
    }

    public mutating func record(prompt: String, answer: String) {
        messages.append(ChatMessage(role: "user", content: prompt))
        messages.append(ChatMessage(role: "assistant", content: AgentRuntimeLogger.redactSecrets(in: answer)))
    }

    /// Keep the original brief, salient lines from older turns and the latest exchange.
    public static func compact(_ input: [ChatMessage]) -> [ChatMessage] {
        guard let first = input.first else { return [] }
        let recent = input.count > 3 ? 2 : 0
        let older = input.dropFirst().dropLast(recent)
        var seen = Set<String>()
        let lines = older.flatMap { message in
            message.content.split(whereSeparator: \.isNewline).map { String($0) }
        }.filter { seen.insert($0).inserted }
        let key = lines.filter { line in
            line.contains("?") || ["decision", "agreed", "open question", "pending", "решен", "решил", "вопрос", "соглас"]
                .contains { line.localizedCaseInsensitiveContains($0) }
        }
        let important = Set(key)
        let notes = (key + lines.filter { !important.contains($0) }).map { String($0.prefix(480)) }.joined(separator: "\n")
        let goal = String(first.content.prefix(4000))
        var result = [ChatMessage(role: "user", content: goal)]
        if !notes.isEmpty { result.append(ChatMessage(role: "assistant", content: "Earlier notes:\n" + notes.prefix(3000))) }
        return result + input.suffix(recent).map { ChatMessage(role: $0.role, content: String($0.content.prefix(2000))) }
    }
}
