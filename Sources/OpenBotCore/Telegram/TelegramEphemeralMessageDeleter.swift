import Foundation

/// Schedules automatic deletion of temporary Telegram messages (such as security check
/// prompts, user "yes/no" replies, and confirmation acknowledgements) after a short delay
/// so they do not clutter the chat history.
public actor TelegramEphemeralMessageDeleter {
    public static let defaultDelaySeconds: TimeInterval = 7.0

    private let transport: TelegramMessagingTransport
    private let defaultDelaySeconds: TimeInterval
    private var scheduledTasks: [UUID: Task<Void, Never>] = [:]

    public init(
        transport: TelegramMessagingTransport,
        defaultDelaySeconds: TimeInterval = TelegramEphemeralMessageDeleter.defaultDelaySeconds
    ) {
        self.transport = transport
        self.defaultDelaySeconds = max(0, defaultDelaySeconds)
    }

    /// Schedules deletion of the given message IDs in `chatID` after `delaySeconds`.
    /// Empty/whitespace-only IDs and duplicates are ignored.
    /// Individual deletion failures are swallowed so remaining messages are still cleaned up.
    @discardableResult
    public func scheduleDeletion(
        chatID: String,
        messageIDs: [String?],
        delaySeconds: TimeInterval? = nil
    ) -> UUID? {
        let trimmedChatID = chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedChatID.isEmpty else { return nil }

        var seen = Set<String>()
        var uniqueIDs: [String] = []
        for raw in messageIDs {
            guard let id = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty,
                  seen.insert(id).inserted else {
                continue
            }
            uniqueIDs.append(id)
        }
        guard !uniqueIDs.isEmpty else { return nil }

        let delay = max(0, delaySeconds ?? defaultDelaySeconds)
        let taskID = UUID()
        let transport = self.transport

        let task = Task { [weak self] in
            if delay > 0 {
                let nanos = UInt64((delay * 1_000_000_000).rounded())
                try? await Task.sleep(nanoseconds: nanos)
            }
            guard !Task.isCancelled else {
                await self?.removeTask(id: taskID)
                return
            }
            for messageID in uniqueIDs {
                guard !Task.isCancelled else { break }
                try? await transport.deleteMessage(chatID: trimmedChatID, messageID: messageID)
            }
            await self?.removeTask(id: taskID)
        }

        scheduledTasks[taskID] = task
        return taskID
    }

    /// Cancels all pending scheduled deletions (e.g., on app shutdown or daemon stop).
    public func cancelAll() {
        for task in scheduledTasks.values {
            task.cancel()
        }
        scheduledTasks.removeAll()
    }

    public func pendingCount() -> Int {
        scheduledTasks.count
    }

    private func removeTask(id: UUID) {
        scheduledTasks.removeValue(forKey: id)
    }
}
