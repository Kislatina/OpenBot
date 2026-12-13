import Foundation
import Testing
@testable import OpenBotCore

@Suite("Direct In-App Chat, Reasoning & Telegram Photo+Caption Tests")
struct DirectChatAndReasoningTests {

    @Test("Command completion ranks aliases, ignores incidental prose and offers the full catalog")
    func commandSearch() {
        let available = AgentSkill(id: "weekly-digest", name: "Weekly Brief", description: "Review the news",
                                   instructions: "Summarize.", directoryPath: "", skillFilePath: "")
        var disabled = available
        disabled.isEnabled = false
        let collision = AgentSkill(id: "reset", name: "Other", description: "", instructions: "",
                                   directoryPath: "", skillFilePath: "")
        func ids(_ query: String) -> [String] {
            ChatCommandRouter.commands(matching: query, skills: [available, collision]).map(\.id)
        }
        #expect(ids("/").count == ChatCommandRouter.builtInCommands.count + 1)
        #expect(ids("/he") == ["help"])
        #expect(ids(" /SKILL ").first == "use")
        #expect(ids("/reset") == ["clear"])
        #expect(ids("/workers") == ["agents"])
        #expect(ids("/task") == ["tasks"])
        #expect(ids("/week") == ["weekly-digest"])
        #expect(ids("weekly brief") == ["weekly-digest"])
        #expect(ids("compress long") == ["compact"])
        #expect(ChatCommandRouter.commands(matching: "/week", skills: [disabled]).isEmpty)
    }

    @Test("OpenRouterClient extracts inline <think> and <thinking> blocks cleanly")
    func extractsInlineThinking() {
        let raw = "<think>\nFirst check the user's question.\nThen plan the reply.\n</think>\n\nHere is the final answer."
        let (clean, reasoning) = OpenRouterClient.extractInlineThinking(from: raw)
        #expect(clean == "Here is the final answer.")
        #expect(reasoning == "First check the user's question.\nThen plan the reply.")

        let plain = "No hidden thoughts here."
        let (clean2, reasoning2) = OpenRouterClient.extractInlineThinking(from: plain)
        #expect(clean2 == plain)
        #expect(reasoning2 == nil)
    }

    @Test("DirectChatDisplaySettings decodes legacy empty JSON with sensible defaults")
    func directChatDisplaySettingsDefaults() throws {
        let decoded = try JSONDecoder().decode(DirectChatDisplaySettings.self, from: Data("{}".utf8))
        #expect(decoded.showThinking == true)
        #expect(decoded.showToolCalls == true)
        #expect(decoded.showTokenMetrics == true)
        #expect(decoded.showSubagentCards == true)
        #expect(decoded.showTimestamps == true)
        #expect(decoded.autoExpandThinking == false)
        #expect(decoded.compactMode == false)

        let legacyConfig = try JSONDecoder().decode(AppConfig.self, from: Data("{}".utf8))
        #expect(legacyConfig.directChatDisplay == DirectChatDisplaySettings())
    }

    @Test("Usage includes all measured conversations without counting unmeasured messages as free replies")
    func conversationUsage() {
        let prompt = DirectChatMessage(role: .user, content: "Question")
        let answer = DirectChatMessage(role: .assistant, content: "Answer", usage: TokenUsage(
            promptTokens: 14, completionTokens: 5, costUSD: 0.01, cachedPromptTokens: 3))
        let specialist = DirectChatMessage(role: .assistant, content: "Report", usage: TokenUsage(
            promptTokens: 31, completionTokens: 8, costUSD: 0.02, isEstimated: true))
        let usage = DirectChatSessionMetrics.compute(conversations: [[prompt, answer], [], [specialist]])
        #expect(usage == DirectChatSessionMetrics.compute(from: [prompt, answer, specialist]))
        #expect(usage.messageCount == 3)
        #expect(usage.measuredMessageCount == 2)
        #expect(usage.totalTokens == 58)
        #expect(usage.cachedPromptTokens == 3)
        #expect(usage.hasEstimatedCost)
        #expect(DirectChatSessionMetrics.compute(conversations: [[], [prompt]]).measuredMessageCount == 0)
    }

    @Test("DirectChatMessage accumulates usage and DirectChatSessionMetrics formats tokens & USD")
    func usageAccumulationAndFormatting() {
        var msg = DirectChatMessage(role: .assistant, content: "Done")
        msg.addUsage(TokenUsage(promptTokens: 1000, completionTokens: 200, costUSD: 0.003, isEstimated: false, cachedPromptTokens: 400))
        msg.addUsage(TokenUsage(promptTokens: 500, completionTokens: 300, costUSD: 0.002, isEstimated: true, cachedPromptTokens: 200))

        #expect(msg.usage?.promptTokens == 1500)
        #expect(msg.usage?.completionTokens == 500)
        #expect(msg.usage?.totalTokens == 2000)
        #expect(msg.usage?.cachedPromptTokens == 600)
        #expect(msg.usage?.isEstimated == true)

        let metrics = DirectChatSessionMetrics.compute(from: [msg])
        #expect(metrics.totalTokens == 2000)
        #expect(abs(metrics.costUSD - 0.005) < 0.0001)
        #expect(DirectChatSessionMetrics.formatTokens(2000) == "2.0k")
        #expect(DirectChatSessionMetrics.formatUSD(0.005) == "$0.0050")
    }

    @Test("DirectChatSessionStore persists messages and clears stale working flags on reload")
    func directChatStorePersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-directchat-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = DirectChatSessionStore(fileURL: tmpDir.appendingPathComponent("direct_chat.json"))
        let userMsg = DirectChatMessage(role: .user, content: "Hello in-app!")
        let workingAssistant = DirectChatMessage(
            role: .assistant,
            content: "",
            thinkingBlocks: [DirectChatThinkingBlock(stepIndex: 1, text: "Reasoning...")],
            toolSteps: [DirectChatToolStep(toolName: "WEB_SEARCH", inputSummary: "swift", status: .running)],
            isWorking: true,
            activePhaseLabel: "Searching..."
        )
        store.save([userMsg, workingAssistant])

        let loaded = store.load()
        #expect(loaded.count == 2)
        #expect(loaded[0].content == "Hello in-app!")
        #expect(loaded[1].isWorking == false)
        #expect(loaded[1].activePhaseLabel == nil)
        #expect(loaded[1].toolSteps.first?.status == .failed)
        #expect(loaded[1].thinkingBlocks.first?.text == "Reasoning...")
    }

    @Test("SubagentRunner.runToolLoop emits live thinking, tool call, and tool result activity events")
    func subagentLiveActivityEvents() async throws {
        let actor = EventRecorder()
        let stepCounter = StepBox()

        let result = try await SubagentRunner.runToolLoop(
            systemPrompt: "You are a worker.",
            userPrompt: "Search for docs.",
            maxSteps: 4,
            onEvent: { event, _ in
                await actor.append(event)
            },
            complete: { _ in
                let step = await stepCounter.next()
                if step == 0 {
                    return ChatCompletionResult(
                        text: "[[WEB_SEARCH]]{\"query\":\"swift\"}[[/WEB_SEARCH]]",
                        usage: TokenUsage(promptTokens: 100, completionTokens: 40, costUSD: 0.001),
                        reasoning: "I should run a web search first."
                    )
                }
                return ChatCompletionResult(
                    text: "Found the Swift documentation.",
                    usage: TokenUsage(promptTokens: 150, completionTokens: 50, costUSD: 0.0015),
                    reasoning: "Now synthesize the result."
                )
            },
            handleToolCall: { reply in
                if SubagentRunner.extractToolBlock(named: "WEB_SEARCH", from: reply) != nil {
                    return "[WEB_SEARCH_RESULT] swift.org"
                }
                return nil
            }
        )

        #expect(result.text == "Found the Swift documentation.")
        let recorded = await actor.all()
        #expect(recorded.contains(where: { $0.kind == .thinking && ($0.detail?.contains("web search") == true) }))
        #expect(recorded.contains(where: { $0.kind == .toolCall && $0.title == "WEB_SEARCH" }))
        #expect(recorded.contains(where: { $0.kind == .toolResult && $0.succeeded == true }))
    }

    @Test("Telegram IncomingTelegramMessage preserves both photo attachment and text caption, and local chat interceptor bypasses MTProto")
    func telegramPhotoWithCaptionAndLocalInterceptor() async throws {
        let incoming = IncomingTelegramMessage(
            chatID: "123456",
            senderID: 123456,
            senderUsername: "owner",
            senderName: "Owner",
            messageID: "99",
            text: "What is written on this receipt?",
            isVoice: false,
            mediaPath: "/tmp/tg_photo_123456_99.jpg",
            mediaKind: .photo,
            mediaMimeType: "image/jpeg",
            isOwner: true
        )
        #expect(incoming.hasMedia == true)
        #expect(incoming.mediaKind == .photo)
        #expect(incoming.text == "What is written on this receipt?")

        let daemon = TelegramAgentDaemon()
        let captured = CapturedTextBox()
        daemon.isLocalChatID = { $0 == "app-direct-chat" }
        daemon.localChatMessageInterceptor = { chatID, text in
            guard chatID == "app-direct-chat" else { return nil }
            await captured.set(text)
            return "local-msg-1"
        }

        let returnedID = try await daemon.sendMessage(chatID: "app-direct-chat", text: "Hello direct chat!")
        #expect(returnedID == "local-msg-1")
        #expect(await captured.get() == "Hello direct chat!")
    }
}

private actor EventRecorder {
    private var items: [SubagentActivityEvent] = []
    func append(_ event: SubagentActivityEvent) { items.append(event) }
    func all() -> [SubagentActivityEvent] { items }
}

private actor StepBox {
    private var count = 0
    func next() -> Int {
        defer { count += 1 }
        return count
    }
}

private actor CapturedTextBox {
    private var value: String?
    func set(_ v: String) { value = v }
    func get() -> String? { value }
}
