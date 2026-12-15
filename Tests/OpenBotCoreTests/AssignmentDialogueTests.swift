import Foundation
import Testing
@testable import OpenBotCore

@Suite struct AssignmentDialogueTests {
    @Test func scopedCatalog() {
        let skill = AgentSkill(id: "stop", name: "Collision", description: "", instructions: "",
                               directoryPath: "", skillFilePath: "")
        func ids(_ query: String) -> [String] {
            ChatCommandRouter.commands(matching: query, skills: [skill], specialist: true).map(\.id)
        }
        #expect(ChatCommandRouter.parseDesktop("/STOP", skills: [skill]) == .cancel)
        #expect(ids("/stop") == ["cancel"])
        #expect(ids("/reset") == ["clear"])
        #expect(ids("/commands") == ["help"])
        #expect(!ids("/").contains("mail"))
        #expect(!ids("/").contains("use"))
        #expect(ChatCommandRouter.parse("/reset") == .clearHistory)
        #expect(ChatCommandRouter.parse("/cancel") == .cancel)
    }

    @Test func taskIdentityAndCompaction() throws {
        let agent = UUID()
        var thread = AssignmentDialogue(agentID: agent)
        let id = thread.id
        #expect(try thread.begin(agent: agent, taskID: nil, mode: .fresh, prompt: "Goal") == .fresh)
        thread.record(prompt: "Goal", answer: "Decision: use local data\nWhich date?")
        #expect(throws: SubagentError.self) { try thread.begin(agent: UUID(), taskID: id, mode: .keep, prompt: "Next") }
        #expect(throws: SubagentError.self) { try thread.begin(agent: agent, taskID: "wrong", mode: .compact, prompt: "Next") }
        #expect(throws: SubagentError.self) { try thread.begin(agent: agent, taskID: id, mode: .keep, prompt: " goal ") }
        #expect(try thread.begin(agent: agent, taskID: id, mode: .keep, prompt: "Today") == .keep)
        thread.record(prompt: "Today", answer: String(repeating: "x", count: 12500))
        #expect(try thread.begin(agent: agent, taskID: id, mode: .keep, prompt: "Next") == .compact)
        let context = thread.messages.map(\.content).joined()
        #expect(context.count < 12000)
        for expected in ["Goal", "Decision: use local data", "Which date?", "Today"] {
            #expect(context.contains(expected))
        }
        let fresh = AssignmentDialogue(agentID: agent)
        #expect(fresh.id != id && fresh.messages.isEmpty)
    }

    @Test func boundedAndIsolated() async throws {
        let agent = UUID()
        var expired = AssignmentDialogue(agentID: agent, seconds: 0)
        #expect(throws: SubagentError.self) { try expired.begin(agent: agent, taskID: nil, mode: .fresh, prompt: "Late") }
        let budget = AssignmentBudget(requests: 2, seconds: 5)
        try await budget.charge(reserve: 1)
        await #expect(throws: SubagentError.self) { try await budget.charge(reserve: 1) }
        try await budget.charge()
        var delegated = DirectChatMessage(role: .assistant, content: "Assignment result")
        delegated.assignmentID = "private-task"
        let direct = DirectChatMessage(role: .user, content: "Private question")
        let messages = [direct] + Array(repeating: delegated, count: 20)
        #expect(ResidentAgent.context(from: messages).map(\.content) == ["Private question"])
    }
}
