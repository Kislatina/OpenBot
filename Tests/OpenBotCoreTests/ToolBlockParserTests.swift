import Foundation
import Testing
@testable import OpenBotCore

@Suite("ToolBlockParser Tests")
struct ToolBlockParserTests {

    @Test("Extracts standard [[TAG]]...[[/TAG]] blocks")
    func testStandardBracketExtraction() {
        let reply = """
        Let me search your history.
        [[SESSION_SEARCH]]
        {"query": "swift", "window": "7d", "limit": 5}
        [[/SESSION_SEARCH]]
        """
        let payload = ToolBlockParser.extract(named: "SESSION_SEARCH", from: reply)
        #expect(payload == #"{"query": "swift", "window": "7d", "limit": 5}"#)
    }

    @Test("Extracts DeepSeek ASCII-pipe DSML SESSION_SEARCH and parses via SessionSearchQuery")
    func testDeepSeekASCIIDSMLSessionSearch() throws {
        let reply = """
        < | DSML | calls>
        < | DSML | invoke name="SESSION_SEARCH">
        < | DSML | parameter name="query" string="true">предпочтения привычки работа проект</ | DSML | parameter>
        < | DSML | parameter name="window" string="true">90d</ | DSML | parameter>
        < | DSML | parameter name="limit" string="false">12</ | DSML | parameter>
        < | DSML | parameter name="context_window" string="false">1</ | DSML | parameter>
        </ | DSML | invoke>
        </ | DSML | calls>
        """

        let payload = try #require(ToolBlockParser.extract(named: "SESSION_SEARCH", from: reply))
        let parsed = try #require(SessionSearchQuery.parse(from: payload))
        #expect(parsed.query == "предпочтения привычки работа проект")
        #expect(parsed.limit == 12)
        #expect(parsed.contextWindow == 1)
        #expect(parsed.windowHours == 2160.0)
    }

    @Test("Extracts DeepSeek fullwidth-pipe DSML function_calls")
    func testDeepSeekFullwidthDSML() throws {
        let reply = """
        <｜DSML｜function_calls>
        <｜DSML｜invoke name="SESSION_SEARCH">
        <｜DSML｜parameter name="query" string="true">deploy rollback</｜DSML｜parameter>
        <｜DSML｜parameter name="limit" string="false">4</｜DSML｜parameter>
        </｜DSML｜invoke>
        </｜DSML｜function_calls>
        """

        let payload = try #require(ToolBlockParser.extract(named: "SESSION_SEARCH", from: reply))
        let parsed = try #require(SessionSearchQuery.parse(from: payload))
        #expect(parsed.query == "deploy rollback")
        #expect(parsed.limit == 4)
    }

    @Test("Unwraps single plain-text parameter for HOST_EXEC and SKILL_READ DSML calls")
    func testPlainTextToolsViaDSML() {
        let hostReply = """
        < | DSML | calls>
        < | DSML | invoke name="HOST_EXEC">
        < | DSML | parameter name="command" string="true">ls -la ~/Documents</ | DSML | parameter>
        </ | DSML | invoke>
        </ | DSML | calls>
        """
        #expect(ToolBlockParser.extract(named: "HOST_EXEC", from: hostReply) == "ls -la ~/Documents")

        let skillReply = """
        <｜DSML｜invoke name="SKILL_READ">
        <｜DSML｜parameter name="slug" string="true">research-analyst</｜DSML｜parameter>
        </｜DSML｜invoke>
        """
        #expect(ToolBlockParser.extract(named: "SKILL_READ", from: skillReply) == "research-analyst")
    }

    @Test("Extracts Qwen/Hermes <tool_call> JSON blocks")
    func testToolCallJSONExtraction() throws {
        let reply = """
        <tool_call>
        {"name": "SESSION_SEARCH", "arguments": {"query": "architecture", "window": "30d", "limit": 6}}
        </tool_call>
        """
        let payload = try #require(ToolBlockParser.extract(named: "SESSION_SEARCH", from: reply))
        let parsed = try #require(SessionSearchQuery.parse(from: payload))
        #expect(parsed.query == "architecture")
        #expect(parsed.limit == 6)
        #expect(parsed.windowHours == 720.0)
    }

    @Test("Strips closed, unclosed, and mixed DSML / XML / tool_call markup cleanly")
    func testStripLeakedMarkup() {
        let dsmlOnly = """
        < | DSML | calls>
        < | DSML | invoke name="UNKNOWN_TOOL">
        < | DSML | parameter name="x" string="true">hello</ | DSML | parameter>
        </ | DSML | invoke>
        </ | DSML | calls>
        """
        #expect(ToolBlockParser.containsLeakedToolMarkup(dsmlOnly))
        #expect(ToolBlockParser.stripToolBlocks(named: SubagentRunner.defaultToolTags, from: dsmlOnly).isEmpty)

        let mixed = """
        Here is your answer.

        < | DSML | calls>
        < | DSML | invoke name="SESSION_SEARCH">
        < | DSML | parameter name="query" string="true">truncated
        """
        #expect(ToolBlockParser.containsLeakedToolMarkup(mixed))
        #expect(ToolBlockParser.stripLeakedToolMarkup(from: mixed) == "Here is your answer.")

        let deepSeekV3Tokens = "Summary ready.\n<｜tool▁calls▁begin｜><｜tool▁call▁begin｜>function<｜tool▁sep｜>search<｜tool▁call▁end｜><｜tool▁calls▁end｜>"
        #expect(ToolBlockParser.stripLeakedToolMarkup(from: deepSeekV3Tokens) == "Summary ready.")

        let atemLeaked = """
        Got it — saving reels to memory.

        <atem:function_calls>
        <atem:invoke name="user_profile_update">
        <atem:parameter name="fact">Save all reels and tiktoks to memory.</atem:parameter>
        <atem:parameter name="section">proactive_preferences</atem:parameter>
        <atem:parameter name="confidence">1.0</atem:parameter>
        </atem:invoke>
        </atem:function_calls>
        """
        #expect(ToolBlockParser.containsLeakedToolMarkup(atemLeaked))
        #expect(ToolBlockParser.stripLeakedToolMarkup(from: atemLeaked) == "Got it — saving reels to memory.")
        let extractedAtem = ToolBlockParser.extract(named: "USER_PROFILE_UPDATE", from: atemLeaked)
        #expect(extractedAtem != nil)
        #expect(extractedAtem?.contains("Save all reels and tiktoks to memory.") == true)
    }

    @Test("SubagentRunner recovers from leaked DSML without returning raw markup")
    func testSubagentRecoversFromLeakedDSML() async throws {
        actor StepCounter {
            var count = 0
            func next() -> Int {
                count += 1
                return count
            }
        }
        let counter = StepCounter()

        let result = try await SubagentRunner.runToolLoop(
            systemPrompt: "Test",
            userPrompt: "Do task",
            maxSteps: 4,
            complete: { messages in
                let step = await counter.next()
                if step == 1 {
                    return ChatCompletionResult(
                        text: """
                        < | DSML | calls>
                        < | DSML | invoke name="NON_EXISTENT_TOOL">
                        < | DSML | parameter name="a" string="true">b</ | DSML | parameter>
                        </ | DSML | invoke>
                        </ | DSML | calls>
                        """,
                        usage: TokenUsage(promptTokens: 10, completionTokens: 5, costUSD: 0)
                    )
                }
                let sawFormatError = messages.last?.content.contains("[TOOL_FORMAT_ERROR]") == true
                return ChatCompletionResult(
                    text: sawFormatError ? "Recovered clean answer." : "Unexpected",
                    usage: TokenUsage(promptTokens: 10, completionTokens: 5, costUSD: 0)
                )
            },
            handleToolCall: { _ in nil }
        )

        #expect(result.text == "Recovered clean answer.")
    }

    @Test("Explicit silent reply markers are recognized and stripped")
    func explicitSilentReplyMarkers() {
        #expect(ToolBlockParser.isExplicitSilentReply("[[NO_ACTION]][[/NO_ACTION]]"))
        #expect(ToolBlockParser.isExplicitSilentReply("  [[NO_ACTION]]  \n"))
        #expect(ToolBlockParser.isExplicitSilentReply("[[NO_REPLY]][[/NO_REPLY]]"))
        #expect(ToolBlockParser.isExplicitSilentReply("[[no_reply]]"))
        #expect(!ToolBlockParser.isExplicitSilentReply("Done!"))
        #expect(!ToolBlockParser.isExplicitSilentReply("All set [[NO_ACTION]][[/NO_ACTION]]"))
        #expect(!ToolBlockParser.isExplicitSilentReply("..."))

        #expect(ToolBlockParser.stripToolBlocks(named: SubagentRunner.defaultToolTags, from: "[[NO_ACTION]]").isEmpty)
        #expect(ToolBlockParser.stripToolBlocks(named: SubagentRunner.defaultToolTags, from: "[[NO_REPLY]][[/NO_REPLY]]").isEmpty)
        #expect(ToolBlockParser.stripToolBlocks(named: SubagentRunner.defaultToolTags, from: "Done [[NO_REPLY]]") == "Done")
    }

    @Test("TelegramReactRequest parses emoji, message_id, and silent flag")
    func telegramReactRequestParsing() {
        let silentReq = TelegramReactRequest.parse(from: #"{"emoji": "🔥", "silent": true, "message_id": 42}"#)
        #expect(silentReq == TelegramReactRequest(emoji: "🔥", messageID: "42", silent: true))

        let stringSilent = TelegramReactRequest.parse(from: #"{"reaction": "👍", "silent": "true", "message_id": "99"}"#)
        #expect(stringSilent == TelegramReactRequest(emoji: "👍", messageID: "99", silent: true))

        let noReplyAlias = TelegramReactRequest.parse(from: #"{"emoji": "👀", "no_reply": true}"#)
        #expect(noReplyAlias == TelegramReactRequest(emoji: "👀", messageID: nil, silent: true))

        let plainEmoji = TelegramReactRequest.parse(from: "👌")
        #expect(plainEmoji == TelegramReactRequest(emoji: "👌", messageID: nil, silent: false))
    }

    @Test("Native tg_react tool schema exposes silent and message_id parameters")
    func tgReactToolSchema() {
        let tools = OpenBotToolRegistry.buildTools(
            vmAvailable: false,
            allowOutgoingCall: false,
            skillsEnabled: false,
            allowSelfCreateSkills: false
        )
        let tgReact = tools.first(where: { $0.name == "tg_react" })
        #expect(tgReact != nil)
        guard case .object(let schema)? = tgReact?.parameters,
              case .object(let props)? = schema["properties"] else {
            Issue.record("Expected object schema with properties for tg_react")
            return
        }
        #expect(props["emoji"] != nil)
        #expect(props["message_id"] != nil)
        if case .object(let silentProp)? = props["silent"] {
            #expect(silentProp["type"] == .string("boolean"))
        } else {
            Issue.record("Expected silent property in tg_react schema")
        }
    }

    @Test("TelegramLiveProgressReporter finishSilently deletes status message without sending reply")
    func progressReporterFinishSilently() async throws {
        actor MockTransport: TelegramMessagingTransport {
            var sent: [String] = []
            var deleted: [String] = []
            func sendMessage(chatID: String, text: String) async throws -> String {
                sent.append(text)
                return "msg-\(sent.count)"
            }
            func editMessage(chatID: String, messageID: String, text: String) async throws {}
            func deleteMessage(chatID: String, messageID: String) async throws {
                deleted.append(messageID)
            }
        }

        let transport = MockTransport()
        let reporter = TelegramLiveProgressReporter(transport: transport)
        _ = try await reporter.beginTask(chatID: "chat-1", initialPhase: .thinking)
        await reporter.finishSilently()

        let sent = await transport.sent
        let deleted = await transport.deleted
        let snapshot = await reporter.currentSnapshot()
        #expect(sent.count == 2) // Only ack + initial status message, no final text reply
        #expect(deleted == ["msg-2"])
        #expect(snapshot.isFinished)
    }

    @Test("Detects and strips mismatched [[TAG]]...[[/OTHER_TAG]] bracket blocks")
    func testMalformedAndMismatchedBracketBlocks() {
        let mismatched = """
        Checking memory index.

        [[MEMORY_SEARCH]]
        {"query": "project", "limit": 8}
        [[/MEMORY_READ]]
        """
        #expect(ToolBlockParser.containsMalformedBracketToolMarkup(mismatched, knownTags: SubagentRunner.defaultToolTags))
        let stripped = ToolBlockParser.stripToolBlocks(named: SubagentRunner.defaultToolTags, from: mismatched)
        #expect(stripped == "Checking memory index.")

        let valid = "[[MEMORY_SEARCH]]{\"query\":\"ok\"}[[/MEMORY_SEARCH]]"
        #expect(!ToolBlockParser.containsMalformedBracketToolMarkup(valid, knownTags: SubagentRunner.defaultToolTags))
    }
}
