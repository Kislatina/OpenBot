import Foundation
import Testing
@testable import OpenBotCore

@Suite("Persistent specialist profiles")
struct ResidentAgentTests {
    @Test func profileIdentityAndHistorySurviveEditing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ResidentAgentStore(directory: directory)
        #expect(try store.load().isEmpty)
        var profiles = ResidentAgent.presets
        #expect(profiles.map(\.scope) == [.research, .linux])
        let first = try #require(profiles.first)
        store.transcript(for: first.id).save([DirectChatMessage(role: .user, content: "Remember the paper")])
        #expect(first.avatarJSON == nil)
        profiles[0].avatarJSON = #"{"version":1,"id":"orb","name":"Orb","body":{"path":"M20 20 H80 V80 H20 Z"},"eyes":{"x":50,"y":46,"spacing":15,"scale":1}}"#
        profiles[0].name = "Analyst"
        profiles[0].model = "specialist"
        profiles[0].skillIDs = ["research"]
        try store.save(profiles)
        let reopened = try store.load()
        #expect(reopened == profiles)
        #expect(reopened[0].chatID == first.chatID)
        #expect(store.transcript(for: reopened[0].id).load().first?.content == "Remember the paper")
        #expect(store.transcript(for: reopened[1].id).load().isEmpty)
        let request = reopened[0].request(task: "Read it")
        #expect(request.model == "specialist")
        #expect(request.skills == ["research"])
        try store.save([])
        #expect(try store.load().isEmpty)
    }

    @Test func migratesOnlyUnmodifiedStartersOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = ResidentAgentStore(directory: directory)
        var legacy = ResidentAgent.presets
        legacy[1].instructions = "Custom"
        try JSONEncoder().encode(legacy).write(to: directory.appendingPathComponent("agents.json"))
        store.transcript(for: legacy[0].id).save([DirectChatMessage(role: .user, content: "Keep")])
        #expect(try store.load() == [legacy[1]])
        #expect(store.transcript(for: legacy[0].id).load().count == 1)
        let recreated = ResidentAgent.presets
        #expect(recreated[0].id != legacy[0].id)
        try store.save(recreated)
        #expect(try store.load() == recreated)
    }

    @Test func coordinationIsRestrictedToChief() throws {
        let tools = OpenBotToolRegistry.buildTools(vmAvailable: true, allowOutgoingCall: false, skillsEnabled: true)
        #expect(!tools.contains { $0.name == "manage_agents" })
        let chief = OpenBotToolRegistry.buildTools(vmAvailable: false, allowOutgoingCall: false,
                                                   skillsEnabled: true, manageAgents: true)
        #expect(chief.contains { $0.name == "manage_agents" })
        #expect(SkillManager.coreManagerSkillIDs.contains("agent-coordination"))
        #expect(SubagentRunner.defaultToolTags.contains("MANAGE_AGENTS"))
    }

    @Test func rejectsAmbiguousNames() throws {
        let agents = [ResidentAgent(name: "Reader")]
        for name in [" ", " Reader ", "reader", "Chief", "OpenBot", "one\ntwo"] {
            #expect(throws: SubagentError.self) { try ResidentAgent(name: name).validated(among: agents) }
        }
        #expect(try agents[0].validated(among: agents) == agents[0])
    }

    @Test func capabilitiesAreEnforcedForNativeAndTextTools() {
        for scope in ResidentAgent.Scope.allCases {
            for forbidden in ["HOST_EXEC", "primary_tg", "session_search", "memory_read", "DELEGATE_TASK", "MANAGE_AGENTS", "unknown"] {
                #expect(!scope.allows(forbidden, vmAvailable: true))
            }
            #expect(!scope.allows("vm_exec", vmAvailable: false))
            #expect(scope.allows("VM_EXEC", vmAvailable: true) == scope.usesVM)
            #expect(scope.allows("WEB_SEARCH", vmAvailable: false) == scope.usesWeb)
            #expect(scope.allows("web_fetch", vmAvailable: true) == scope.usesWeb)
        }
    }

    @Test func contextualTurnsKeepRoleOrderAndExcludeInternalOrIncompleteEntries() async throws {
        let messages: [DirectChatMessage] = [
            .init(role: .system, content: "private"), .init(role: .user, content: "Hello"),
            .init(role: .assistant, content: "Hi"), .init(role: .assistant, content: "partial", isWorking: true),
            .init(role: .assistant, content: "failed", errorMessage: "offline")
        ]
        let result = try await SubagentRunner.runToolLoop(
            systemPrompt: "profile", userPrompt: "Continue", history: ResidentAgent.context(from: messages),
            complete: { input in
                #expect(input.map(\.role) == ["system", "user", "assistant", "user"])
                #expect(input.map(\.content) == ["profile", "Hello", "Hi", "Continue"])
                return ChatCompletionResult(text: "Done", usage: TokenUsage(promptTokens: 10, completionTokens: 1, costUSD: 0))
            })
        #expect(result.text == "Done")
        #expect(ResidentAgent.context(from: Array(repeating: messages[1], count: 25)).count == 16)
    }
}
