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
}
