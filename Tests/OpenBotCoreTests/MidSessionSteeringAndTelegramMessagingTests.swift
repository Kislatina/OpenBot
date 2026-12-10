import Foundation
import Testing
@testable import OpenBotCore

@Suite("Mid-Session Steering & Multi/Silent Telegram Messaging Tests")
struct MidSessionSteeringAndTelegramMessagingTests {

    @Test("MidSessionSteeringQueue buffers follow-up messages per chat and drains at safe checkpoints")
    func steeringQueueCheckpointsAndIsolation() {
        var queue = MidSessionSteeringQueue()
        let chatA = "1001"
        let chatB = "2002"

        #expect(!queue.isTurnActive(chatID: chatA))
        queue.beginTurn(chatID: chatA)
        #expect(queue.isTurnActive(chatID: chatA))
        #expect(!queue.isTurnActive(chatID: chatB))

        // Enqueue two rapid follow-up messages (e.g. forwarded link + extra note)
        queue.enqueue(
            MidSessionSteeringItem(text: "https://www.instagram.com/reel/DgvcmeZNYIm/", sourceMessageID: "42"),
            chatID: chatA
        )
        queue.enqueue(
            MidSessionSteeringItem(
                text: "Send it silently please",
                attachments: [ChatMediaAttachment(mimeType: "image/jpeg", base64Data: "AAAA", label: "ref.jpg")],
                sourceMessageID: "43"
            ),
            chatID: chatA
        )
        // Whitespace-only item with no attachments is ignored
        queue.enqueue(MidSessionSteeringItem(text: "   \n  "), chatID: chatA)
        #expect(queue.pendingCount(chatID: chatA) == 2)

        // Drain at `.afterTools` checkpoint
        let drainedTools = queue.drain(chatID: chatA, checkpoint: .afterTools)
        #expect(drainedTools != nil)
        #expect(drainedTools?.items.count == 2)
        #expect(drainedTools?.combinedHistoryText == "https://www.instagram.com/reel/DgvcmeZNYIm/\nSend it silently please")
        #expect(drainedTools?.attachments.count == 1)
        #expect(drainedTools?.formattedInjectionMessage.contains("[MID_SESSION_USER_UPDATE]") == true)
        #expect(drainedTools?.formattedInjectionMessage.contains("While you were running tools") == true)
        #expect(queue.pendingCount(chatID: chatA) == 0)
        #expect(queue.drain(chatID: chatA, checkpoint: .afterTools) == nil)

        // Enqueue another message while the model is composing its final reply
        queue.enqueue(MidSessionSteeringItem(text: "Also summarize the caption"), chatID: chatA)
        let drainedFinal = queue.drain(chatID: chatA, checkpoint: .beforeFinalReply)
        #expect(drainedFinal != nil)
        #expect(drainedFinal?.formattedInjectionMessage.contains("While you were composing your response") == true)
        #expect(drainedFinal?.combinedHistoryText == "Also summarize the caption")

        // Straggler arriving right before endTurn is returned and never dropped
        queue.enqueue(MidSessionSteeringItem(text: "One more thing"), chatID: chatA)
        let stragglers = queue.endTurn(chatID: chatA)
        #expect(!queue.isTurnActive(chatID: chatA))
        #expect(stragglers.count == 1)
        #expect(stragglers.first?.text == "One more thing")
        #expect(queue.pendingCount(chatID: chatA) == 0)
    }

    @Test("TelegramSendMessageRequest parses JSON, aliases, silent flag, reply_to_message_id, and plain text")
    func telegramSendMessageRequestParsing() {
        let full = TelegramSendMessageRequest.parse(from: """
        {"text": "Heads up, starting now.", "silent": true, "reply_to_message_id": "991"}
        """)
        #expect(full.text == "Heads up, starting now.")
        #expect(full.silent == true)
        #expect(full.replyToMessageID == "991")

        let aliases = TelegramSendMessageRequest.parse(from: """
        {"message": "Quiet FYI", "disable_notification": "true", "reply_to": 777}
        """)
        #expect(aliases.text == "Quiet FYI")
        #expect(aliases.silent == true)
        #expect(aliases.replyToMessageID == "777")

        let plain = TelegramSendMessageRequest.parse(from: "Just a plain text message")
        #expect(plain.text == "Just a plain text message")
        #expect(plain.silent == false)
        #expect(plain.replyToMessageID == nil)
    }

    @Test("tg_send_message tool is registered in OpenBotToolRegistry and supports multiple text blocks per reply")
    func toolRegistryAndMultipleBlocks() {
        let tools = OpenBotToolRegistry.buildTools(
            vmAvailable: false,
            allowOutgoingCall: false,
            skillsEnabled: false,
            allowSelfCreateSkills: false
        )
        let sendTool = tools.first(where: { $0.name == "tg_send_message" })
        #expect(sendTool != nil)
        #expect(SubagentRunner.defaultToolTags.contains("TG_SEND_MESSAGE"))

        let multiReply = """
        [[TG_SEND_MESSAGE]]
        {"text": "Message 1: downloading now", "silent": true}
        [[/TG_SEND_MESSAGE]]
        [[TG_SEND_MESSAGE]]
        {"text": "Message 2: here is the link https://example.com", "silent": false}
        [[/TG_SEND_MESSAGE]]
        """
        let extracted = ToolBlockParser.extractAll(from: multiReply, knownTags: ["TG_SEND_MESSAGE", "TG_REACT"])
        #expect(extracted.count == 2)
        let first = TelegramSendMessageRequest.parse(from: extracted[0].payload)
        let second = TelegramSendMessageRequest.parse(from: extracted[1].payload)
        #expect(first.text == "Message 1: downloading now")
        #expect(first.silent == true)
        #expect(second.text == "Message 2: here is the link https://example.com")
        #expect(second.silent == false)
    }

    @Test("TelegramAgentDaemon Python script supports silent and reply_to in send_message")
    func telegramDaemonScriptSupportsSilentSendMessage() {
        let daemon = TelegramAgentDaemon()
        let script = daemon.generateDaemonScript()
        #expect(script.contains(#"silent = bool(req.get("silent", False))"#))
        #expect(script.contains("await client.send_message(peer, str(req[\"text\"]), silent=silent, reply_to=reply_to)"))
    }
}
