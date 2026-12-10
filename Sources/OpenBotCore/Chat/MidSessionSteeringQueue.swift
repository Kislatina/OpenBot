import Foundation

/// Safe checkpoint inside an active agent turn where queued owner follow-up messages
/// can be injected without breaking in-flight LLM calls or tool-call/result pairing.
public enum SteeringCheckpoint: String, Equatable, Sendable {
    /// Immediately after tool results have been appended to `workingMessages` and before the next LLM step.
    case afterTools
    /// Immediately after the LLM produced a text response with no tool calls, before sending it to the user.
    case beforeFinalReply
}

/// A single follow-up message sent by the owner while an agent turn is already running.
public struct MidSessionSteeringItem: Equatable, Sendable {
    public let text: String
    public let attachments: [ChatMediaAttachment]
    public let receivedAt: Date
    public let sourceMessageID: String?

    public init(
        text: String,
        attachments: [ChatMediaAttachment] = [],
        receivedAt: Date = Date(),
        sourceMessageID: String? = nil
    ) {
        self.text = text
        self.attachments = attachments
        self.receivedAt = receivedAt
        self.sourceMessageID = sourceMessageID
    }
}

/// Aggregated batch of mid-session follow-up messages drained at a safe checkpoint.
public struct DrainedSteeringBatch: Equatable, Sendable {
    public let items: [MidSessionSteeringItem]
    /// Combined raw owner text suitable for persisting to conversation history.
    public let combinedHistoryText: String
    /// Prompt-formatted user message to append to `workingMessages`.
    public let formattedInjectionMessage: String
    /// Visual frames attached to the follow-up messages, if any.
    public let attachments: [ChatMediaAttachment]

    public init(
        items: [MidSessionSteeringItem],
        combinedHistoryText: String,
        formattedInjectionMessage: String,
        attachments: [ChatMediaAttachment]
    ) {
        self.items = items
        self.combinedHistoryText = combinedHistoryText
        self.formattedInjectionMessage = formattedInjectionMessage
        self.attachments = attachments
    }
}

/// Per-chat queue that buffers owner messages arriving mid-session so the active turn
/// is never aborted, and instead incorporates new input cleanly at safe checkpoints
/// (after tool execution or after thinking finishes before sending a reply).
public struct MidSessionSteeringQueue: Sendable {
    private var activeChats: Set<String> = []
    private var pendingByChat: [String: [MidSessionSteeringItem]] = [:]

    public init() {}

    /// Marks `chatID` as having an active in-flight agent turn.
    public mutating func beginTurn(chatID: String) {
        activeChats.insert(chatID)
    }

    /// Marks `chatID` as no longer in an active turn and returns any straggler items
    /// that arrived right as the turn finished (so the caller can start a follow-up turn).
    @discardableResult
    public mutating func endTurn(chatID: String) -> [MidSessionSteeringItem] {
        activeChats.remove(chatID)
        return pendingByChat.removeValue(forKey: chatID) ?? []
    }

    /// Returns true if an agent turn is currently active for `chatID`.
    public func isTurnActive(chatID: String) -> Bool {
        activeChats.contains(chatID)
    }

    /// Returns the number of queued mid-session items waiting for `chatID`.
    public func pendingCount(chatID: String) -> Int {
        pendingByChat[chatID]?.count ?? 0
    }

    /// Enqueues a follow-up item for `chatID` in strict FIFO order.
    public mutating func enqueue(_ item: MidSessionSteeringItem, chatID: String) {
        let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !item.attachments.isEmpty else { return }
        pendingByChat[chatID, default: []].append(item)
    }

    /// Clears all pending items for `chatID` (for example on `/new` or `/clear`).
    public mutating func clearPending(chatID: String) {
        pendingByChat.removeValue(forKey: chatID)
    }

    /// Drains all currently queued items for `chatID` and formats them for injection
    /// at the specified checkpoint. Returns `nil` if nothing is queued.
    public mutating func drain(
        chatID: String,
        checkpoint: SteeringCheckpoint
    ) -> DrainedSteeringBatch? {
        guard let items = pendingByChat.removeValue(forKey: chatID), !items.isEmpty else {
            return nil
        }

        let textParts = items
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let combinedHistoryText = textParts.joined(separator: "\n")
        let attachments = items.flatMap(\.attachments)

        let body: String
        if !combinedHistoryText.isEmpty {
            body = combinedHistoryText
        } else {
            body = "[Owner attached \(attachments.count) visual item(s).]"
        }

        let header: String
        switch checkpoint {
        case .afterTools:
            header = "[MID_SESSION_USER_UPDATE]\nWhile you were running tools, the owner sent an additional message. Do NOT discard the progress you already made — seamlessly incorporate this new context/request into your current task:"
        case .beforeFinalReply:
            header = "[MID_SESSION_USER_UPDATE]\nWhile you were composing your response (before it was sent to the owner), the owner sent an additional message. Incorporate this new context/request and respond to the complete request (call tools if needed):"
        }

        return DrainedSteeringBatch(
            items: items,
            combinedHistoryText: combinedHistoryText.isEmpty ? body : combinedHistoryText,
            formattedInjectionMessage: "\(header)\n\n\(body)",
            attachments: attachments
        )
    }
}
