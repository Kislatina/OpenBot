import Foundation
import Testing
@testable import OpenBotCore

struct WorkSnapshotTests {
    private func database() throws -> SessionMemoryStore {
        try SessionMemoryStore(databaseURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.db"))
    }

    @Test func restartAndIsolation() throws {
        let db = try database()
        let other = try db.advance(WorkSnapshot(scope: "peer"), role: "user", text: "quartz private")
        var state = try db.advance(WorkSnapshot(scope: "chief"), role: "user", text: "Audit\nCriterion: 7.625 kg exactly")
        state = try db.advance(state, role: "assistant", text: "quartz sample\nDecision: ship by rail\nWhich depot?")
        state = try db.advance(state, role: "user", text: "Verified: east depot\nNever round weights.")
        state = try db.advance(state, role: "assistant", text: String(repeating: "noise ", count: 5000))
        state = try db.advance(state, role: "compact")
        let reopened = try SessionMemoryStore(databaseURL: db.databaseURL)
        #expect(try reopened.work("chief") == state)
        #expect(state.facts.first?.event == state.cursor - 1)
        let input = try reopened.context(state, query: "quartz").map(\.content).joined()
        for term in ["7.625 kg exactly", "Never round weights.", "quartz sample", "Which depot?", "ship by rail"] {
            #expect(input.contains(term))
        }
        #expect(!input.contains("private") && input.count < 5000)
        let fresh = try db.advance(state, role: "user", text: "Recipe", fresh: true)
        #expect(fresh.id != state.id)
        #expect(try !db.context(fresh, query: "quartz").map(\.content).joined().contains("quartz"))
        #expect(throws: Error.self) { try db.advance(state, role: "assistant", text: "late") }
        try db.archiveWork("chief")
        #expect(throws: Error.self) { try db.advance(fresh, role: "assistant", text: "late") }
        #expect(try db.work("peer") == other)
    }

    @Test func crashFenceAndValidation() throws {
        let db = try database()
        let initial = try db.advance(WorkSnapshot(scope: "a"), role: "user", text: "Do not publish")
        let pending = try db.advance(initial, role: "intent", text: "synthetic job")
        let recovered = try SessionMemoryStore(databaseURL: db.databaseURL)
        #expect(try recovered.work("a")?.pending == "synthetic job")
        #expect(throws: Error.self) { try recovered.advance(pending, role: "intent", text: "synthetic job") }
        let reviewed = try recovered.advance(pending, role: "resolved", text: "Reviewed")
        #expect(reviewed.pending == nil)
        var older = reviewed
        for index in 1...4 {
            older = try db.advance(older, role: "assistant", text: "Step \(index)")
        }
        let finished = try db.advance(older, role: "assistant", text: "Done", run: "job")
        #expect(try recovered.completedWorkRun("job"))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(finished)) as? [String:Any])
        json["constraints"] = []
        let lossy = try JSONDecoder().decode(WorkSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!finished.accepts(lossy))
        let original = try db.context(finished, candidate: lossy, query: "").map(\.content).joined()
        #expect(original.contains("Original requirement [#1] Do not publish"))
        #expect(try db.work("a") == finished)
    }

    @Test func wholeRounds() throws {
        let calls = ["a","b"].map { NativeToolCall(id: $0, name: "query", argumentsJSON: "{}") }
        let messages = calls.flatMap { call in
            [ChatMessage(role: "assistant", content: String(repeating: "x", count: 32000), toolCalls: [call]),
             ChatMessage.toolResult(callID: call.id, name: "query", content: String(repeating: "data", count: 5000))]
        }
        let result = try WorkContext.bounded(messages)
        #expect(result.count == 2 && result.last?.toolCallID == result.first?.toolCalls?.first?.id)
    }
}

extension WorkSnapshotTests {
    @Test func nativeAndTextEvidence() async throws {
        for native in [true, false] {
            let db = try database()
            let state = try db.advance(WorkSnapshot(scope: "specialist"), role: "user", text: "Check report")
            let usage = TokenUsage(promptTokens: 0, completionTokens: 0, costUSD: 0)
            let response = try await SubagentRunner.runToolLoop(
                systemPrompt: "Local fixture", userPrompt: "Check report", maxSteps: 3,
                onExchange: { tag, payload, output in
                    try db.advance(state, role: "exchange", text: tag + " " + payload + "\nResult: " + output)
                },
                complete: { messages in
                    if messages.count > 2 { return ChatCompletionResult(text: "Done", usage: usage) }
                    if native {
                        return ChatCompletionResult(text: "", usage: usage, toolCalls: [
                            NativeToolCall(id: "test", name: "web_search", argumentsJSON: #"{"query":"basalt"}"#)
                        ])
                    }
                    return ChatCompletionResult(text: "[[WEB_SEARCH]]basalt[[/WEB_SEARCH]]", usage: usage)
                },
                handleTool: { _, _ in "Start " + String(repeating: "line ", count: 5000) + "End" })
            #expect(response.text == "Done")
            let updated = try #require(try db.work("specialist"))
            let evidence = try db.context(updated, query: "basalt").map(\.content).joined()
            #expect(evidence.contains("basalt") && evidence.contains("Start") && evidence.contains("End"))
            #expect(evidence.count < 1500)
        }
    }
}

extension WorkSnapshotTests {
    @Test(arguments: [
        ["Measure latency", "Which unit?", "в миллисекундах"],
        ["Prepare labels", "Which language?", "Español"],
        ["Plan delivery", "Which depot?", "North"]
    ])
    func routingCard(_ sample: [String]) throws {
        let db = try database()
        var state = try db.advance(WorkSnapshot(scope: "chief"), role: "user", text: sample[0] + "\nprivate constraint?")
        func card(_ store: SessionMemoryStore, _ snapshot: WorkSnapshot) throws -> [String:String] {
            let input = try store.routingInput(snapshot, incoming: sample[2])
            return try JSONDecoder().decode([String:String].self, from: Data(input.utf8))
        }
        #expect(try card(db, state)["question"] == "")
        state = try db.advance(state, role: "exchange", text: "Confirmed private exchange")
        state = try db.advance(state, role: "assistant", text: "Earlier question?\n" + sample[1])
        state = try db.advance(state, role: "compact")
        let reopened = try SessionMemoryStore(databaseURL: db.databaseURL)
        let saved = try #require(try reopened.work("chief"))
        #expect(try card(reopened, saved) == ["goal": sample[0], "state": "awaiting_answer",
                                             "question": sample[1], "incoming": sample[2]])
        state = try db.advance(saved, role: "user", text: sample[2])
        #expect(try card(db, state)["question"] == "")
        #expect(throws: Error.self) { try card(db, saved) }
        state = try db.advance(state, role: "assistant", text: "Done")
        #expect(try card(db, state)["state"] == "active")
    }

    @Test func routingLimits() throws {
        let db = try database()
        let long = String(repeating: "a", count: 8000)
        let initial = try db.advance(WorkSnapshot(scope: "chief"), role: "user", text: long)
        let next = try db.advance(initial, role: "assistant", text: long + "?")
        let input = try db.routingInput(next, incoming: "Bearer abcdefghijklmnop " + long)
        #expect(input.count < 3100 && !input.contains("abcdefghijklmnop"))
        let pending = try db.advance(next, role: "intent", text: "Check first")
        #expect(throws: Error.self) { try db.routingInput(pending, incoming: "resume") }
    }
}

extension WorkSnapshotTests {
    @Test func lookupBoundariesAndClear() throws {
        let db = try database()
        let scope = "chief/main"
        _ = try db.advance(WorkSnapshot(scope: "private"), role: "user", text: "Confirmed: depot private")
        var state = try db.advance(WorkSnapshot(scope: scope, policy: "reader"), role: "user",
                                   text: "Old project\nConfirmed: depot 92\nunrelated\n```log\nConfirmed: unsafe\n```")
        state = try db.advance(state, role: "assistant", text: "Confirmed: model guess")
        state = try db.advance(state, role: "user", text: "New project\nNever round 9.8125", fresh: true)
        state = try db.advance(state, role: "assistant", text: "Decision: depot 19\nhttps://example.invalid/depot\nWhere next?")
        let results = try db.routingEvidence(state, incoming: "depot").map(\.text)
        #expect(results.contains("Decision: depot 19"))
        #expect(results.contains("Never round 9.8125"))
        #expect(results.contains("Where next?"))
        #expect(results.contains("https://example.invalid/depot"))
        #expect(!results.contains(where: { $0.contains("92") || $0.contains("private") }))
        let linked = try db.routingEvidence(state, incoming: "depot from «Old project»")
        #expect(linked.filter { $0.source.hasPrefix("Referenced") }.map(\.text) == ["Confirmed: depot 92"])
        #expect(linked.count <= 10 && Set(linked.map(\.text)).count == linked.count)
        try db.archiveChiefWork(scope: scope, chatID: "main")
        let reset = try db.advance(WorkSnapshot(scope: scope, policy: "reader"), role: "user", text: "Clean")
        #expect(try !db.routingEvidence(reset, incoming: "«Old project»").contains(where: { $0.text.contains("92") }))
        #expect(throws: Error.self) { try db.routingEvidence(state, incoming: "depot") }
    }

    @Test func pendingClarificationIsAtomic() throws {
        let db = try database()
        let state = try db.advance(WorkSnapshot(scope: "chief/main"), role: "user", text: "Build report")
        try db.awaitClarification(state, request: "Include chart", question: "Which date?")
        let reopened = try SessionMemoryStore(databaseURL: db.databaseURL)
        let saved = try #require(try reopened.work(state.scope))
        let short = try reopened.advance(saved, role: "compact")
        #expect(short.clarification?.request == "Include chart")
        #expect(throws: Error.self) { try db.awaitClarification(short, request: "Again", question: "Which date?") }
        let answer = try db.advance(short, role: "user", text: "Tuesday", answering: true)
        #expect(answer.id == state.id && answer.clarification == nil)
        #expect(answer.constraints.contains(where: { $0.text == "Include chart" }))
        #expect(!answer.constraints.contains(where: { $0.text == "Which date?" }))
        #expect(throws: Error.self) { try db.advance(short, role: "user", text: "Duplicate", answering: true) }
        #expect(throws: Error.self) { try db.advance(answer, role: "user", text: "Duplicate", answering: true) }
    }
}

extension WorkSnapshotTests {
    @Test func duplicateTitlesAndCompactedLogs() throws {
        let db = try database()
        var state = WorkSnapshot(scope: "chief/main", policy: "reader")
        for value in ["east", "west"] {
            state = try db.advance(state, role: "user", text: "Delivery plan\nConfirmed: depot " + value, fresh: true)
        }
        state = try db.advance(state, role: "user", text: "Report", fresh: true)
        state = try db.advance(state, role: "assistant", text: "Decision: keep exact value 1.250\n```log\nnoise\n```\nWhich date?")
        let raw = try db.context(state, query: "").map(\.content).joined()
        #expect(raw.contains("noise"))
        let short = try db.advance(state, role: "compact")
        let prompt = try db.context(short, query: "").map(\.content).joined()
        #expect(!prompt.contains("noise") && prompt.contains("1.250") && prompt.contains("Which date?"))
        let hits = try db.routingEvidence(short, incoming: "depot from «Delivery plan»")
        #expect(!hits.contains(where: { $0.source.hasPrefix("Referenced") }))
    }
}
