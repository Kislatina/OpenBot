import Foundation
import Testing
@testable import OpenBotCore

@Suite("Memory Save Parser, Circuit Breaker & Tool Diagnostics")
struct MemorySaveAndLoopGuardTests {

    @Test("MemorySaveRequest does not short-circuit when body is empty string and content holds text")
    func emptyBodyFallsBackToContentAlias() throws {
        let payload = """
        {"title": "OpenBot — Computer Use MCP", "folder": "Projects", "body": "", "content": "- MCP server with 5-minute access\\n- Auto-revokes"}
        """
        let parsed = try MemorySaveRequest.parse(from: payload).get()
        #expect(parsed.title == "OpenBot — Computer Use MCP")
        #expect(parsed.folder == "Projects")
        #expect(parsed.body.contains("MCP server with 5-minute access"))
        #expect(parsed.append == true)
    }

    @Test("MemorySaveRequest supports common body/title aliases, string arrays, path splitting, and control-char recovery")
    func aliasesAndRecovery() throws {
        // 1. text alias + path fallback
        let payload1 = """
        {"path": "Projects/Computer Use MCP.md", "text": "5-minute access token", "mode": "overwrite", "tags": "mcp, idea"}
        """
        let req1 = try MemorySaveRequest.parse(from: payload1).get()
        #expect(req1.title == "Computer Use MCP")
        #expect(req1.folder == "Projects")
        #expect(req1.body == "5-minute access token")
        #expect(req1.append == false)
        #expect(req1.tags == ["mcp", "idea"])

        // 2. body as array of markdown lines
        let payload2 = """
        {"title": "Ideas", "body": ["- Line 1", "- Line 2"]}
        """
        let req2 = try MemorySaveRequest.parse(from: payload2).get()
        #expect(req2.body == "- Line 1\n- Line 2")

        // 3. unescaped newline inside JSON string literal
        let payload3 = "{\"title\": \"Multiline\", \"body\": \"First line\nSecond line\"}"
        let req3 = try MemorySaveRequest.parse(from: payload3).get()
        #expect(req3.body == "First line\nSecond line")

        // 4. double-encoded JSON string
        let inner = "{\"title\":\"Nested\",\"body\":\"Saved text\"}"
        let doubleEncodedData = try JSONEncoder().encode(inner)
        let doubleEncodedString = String(data: doubleEncodedData, encoding: .utf8)!
        let req4 = try MemorySaveRequest.parse(from: doubleEncodedString).get()
        #expect(req4.title == "Nested")
        #expect(req4.body == "Saved text")
    }

    @Test("MemorySaveRequest returns actionable error identifying missing field and received keys")
    func actionableMissingFieldErrors() {
        let missingBody = MemorySaveRequest.parse(from: #"{"title": "Only Title", "folder": "Projects"}"#)
        guard case .failure(let err1) = missingBody else {
            Issue.record("Expected failure when body is missing")
            return
        }
        #expect(err1.errorMessage.contains("Missing non-empty 'body'"))
        #expect(err1.errorMessage.contains("folder, title"))

        let missingTitle = MemorySaveRequest.parse(from: #"{"body": "Only Body"}"#)
        guard case .failure(let err2) = missingTitle else {
            Issue.record("Expected failure when title is missing")
            return
        }
        #expect(err2.errorMessage.contains("Missing non-empty 'title'"))
        #expect(err2.errorMessage.contains("body"))
    }

    @Test("OpenBotToolRegistry requires both title and body for memory_save without conflicting content alias")
    func memorySaveSchemaRequiresTitleAndBody() {
        let tools = OpenBotToolRegistry.buildTools(
            vmAvailable: true,
            allowOutgoingCall: false,
            skillsEnabled: true
        )
        guard let memorySave = tools.first(where: { $0.name == "memory_save" }) else {
            Issue.record("memory_save tool missing from registry")
            return
        }
        guard case .object(let schema) = memorySave.parameters,
              case .array(let required)? = schema["required"],
              case .object(let props)? = schema["properties"] else {
            Issue.record("Invalid memory_save schema structure")
            return
        }
        #expect(required.contains(.string("title")))
        #expect(required.contains(.string("body")))
        #expect(props["body"] != nil)
        #expect(props["content"] == nil)
    }

    @Test("AgentLoopGuard escalates from soft breakLoop to hardStop circuit breaker on repeated consecutive errors")
    func loopGuardHardStopEscalation() {
        var guardState = AgentLoopGuard(
            repeatCallThreshold: 3,
            consecutiveErrorThreshold: 3,
            hardStopRepeatThreshold: 5,
            hardStopErrorThreshold: 6
        )

        // Different payloads failing consecutively on the same tool
        for i in 1...6 {
            let verdict = guardState.recordToolCall(
                toolName: "MEMORY_SAVE",
                payload: "{\"title\":\"Idea \(i)\"}",
                succeeded: false
            )
            if i < 3 {
                #expect(verdict == .proceed)
            } else if i < 6 {
                guard case .breakLoop = verdict else {
                    Issue.record("Expected soft breakLoop at failure \(i), got \(verdict)")
                    return
                }
            } else {
                guard case .hardStop(_, let msg) = verdict else {
                    Issue.record("Expected hardStop at failure \(i), got \(verdict)")
                    return
                }
                #expect(msg.contains("[CIRCUIT_BREAKER_TRIPPED]"))
            }
        }
    }

    @Test("ToolDiagnosticLogger writes bounded JSONL failure records with extracted keys")
    func toolDiagnosticLoggerPersistsAndBounds() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-tool-diag-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent("tool_diagnostics.jsonl")
        let logger = ToolDiagnosticLogger(fileURL: logURL, maxEntries: 20)

        for idx in 1...25 {
            logger.recordFailure(
                chatID: "chat-1",
                toolName: "memory_save",
                payload: "{\"title\": \"Note \(idx)\", \"extra\": true}",
                errorOutput: "[MEMORY_ERROR] Missing non-empty 'body'"
            )
        }

        let entries = logger.readRecent(limit: 50)
        #expect(entries.count == 20)
        #expect(entries.last?.toolName == "MEMORY_SAVE")
        #expect(entries.last?.receivedKeys == ["extra", "title"])
        #expect(entries.last?.errorPreview.contains("Missing non-empty 'body'") == true)
    }
}
