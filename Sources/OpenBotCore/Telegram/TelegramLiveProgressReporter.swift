import Foundation

// MARK: - Telegram Messaging Transport Abstraction

public protocol TelegramMessagingTransport: Sendable {
    func sendMessage(chatID: String, text: String) async throws -> String
    func editMessage(chatID: String, messageID: String, text: String) async throws
    func deleteMessage(chatID: String, messageID: String) async throws
}

// MARK: - Live Agent Task Progress Models

public enum AgentExecutionPhase: String, Codable, Equatable, Sendable {
    case thinking = "Thinking"
    case planning = "Planning steps"
    case runningCommand = "Running command"
    case readingMemory = "Searching memory"
    case transcribingVoice = "Transcribing voice"
    case workingInVM = "Working in Linux VM"
    case finalizing = "Preparing response"

    public var emoji: String {
        switch self {
        case .thinking: "🧠"
        case .planning: "🧭"
        case .runningCommand: "⚡️"
        case .readingMemory: "📚"
        case .transcribingVoice: "🎙"
        case .workingInVM: "🖥"
        case .finalizing: "✨"
        }
    }
}

public enum CommandStepState: String, Codable, Equatable, Sendable {
    case running
    case succeeded
    case failed

    public var symbol: String {
        switch self {
        case .running: "⏳"
        case .succeeded: "✅"
        case .failed: "❌"
        }
    }
}

public struct LiveCommandEntry: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let command: String
    public var state: CommandStepState
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        command: String,
        state: CommandStepState = .running,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.command = command
        self.state = state
        self.timestamp = timestamp
    }
}

public struct TelegramLiveProgressSnapshot: Equatable, Sendable {
    public let chatID: String
    public let ackMessageID: String?
    public let statusMessageID: String?
    public let phase: AgentExecutionPhase
    public let detailNote: String?
    public let recentCommands: [LiveCommandEntry]
    public let isFinished: Bool
    public let renderedStatusText: String

    public init(
        chatID: String,
        ackMessageID: String?,
        statusMessageID: String?,
        phase: AgentExecutionPhase,
        detailNote: String?,
        recentCommands: [LiveCommandEntry],
        isFinished: Bool,
        renderedStatusText: String
    ) {
        self.chatID = chatID
        self.ackMessageID = ackMessageID
        self.statusMessageID = statusMessageID
        self.phase = phase
        self.detailNote = detailNote
        self.recentCommands = recentCommands
        self.isFinished = isFinished
        self.renderedStatusText = renderedStatusText
    }
}

/// Manages live task execution progress updates in Telegram:
/// 1. Sends a short acknowledgement ("Got it, give me a couple of minutes — I'll handle it and let you know.").
/// 2. Sends a second status message and continuously edits it while working:
///    shows the current state (thinking / running / in VM) and the last 3 commands.
/// 3. Deletes the temporary status message upon completion and sends the final reply.
public actor TelegramLiveProgressReporter {
    private let transport: TelegramMessagingTransport
    private let maxVisibleCommands: Int
    private let minEditIntervalSeconds: TimeInterval

    private var chatID: String = ""
    private var ackMessageID: String?
    private var statusMessageID: String?
    private var phase: AgentExecutionPhase = .thinking
    private var detailNote: String?
    private var commands: [LiveCommandEntry] = []
    private var isFinished: Bool = false
    private var lastRenderedText: String = ""
    private var lastEditAt: Date = .distantPast

    public init(
        transport: TelegramMessagingTransport,
        maxVisibleCommands: Int = 3,
        minEditIntervalSeconds: TimeInterval = 0.0
    ) {
        self.transport = transport
        self.maxVisibleCommands = max(1, maxVisibleCommands)
        self.minEditIntervalSeconds = max(0, minEditIntervalSeconds)
    }

    /// Step 1: The agent received a task — replies to the user and creates an editable status message.
    @discardableResult
    public func beginTask(
        chatID: String,
        ackText: String = "Got it, give me a couple of minutes — I'll handle it and let you know.",
        initialPhase: AgentExecutionPhase = .thinking,
        detail: String? = nil
    ) async throws -> TelegramLiveProgressSnapshot {
        self.chatID = chatID
        self.phase = initialPhase
        self.detailNote = detail
        self.commands = []
        self.isFinished = false
        self.lastRenderedText = ""
        self.lastEditAt = .distantPast

        let ackID = try await transport.sendMessage(chatID: chatID, text: ackText)
        self.ackMessageID = ackID

        let initialText = renderStatusMessage()
        let statusID = try await transport.sendMessage(chatID: chatID, text: initialText)
        self.statusMessageID = statusID
        self.lastRenderedText = initialText
        self.lastEditAt = Date()

        return currentSnapshot()
    }

    /// Updates the current agent execution phase ("thinking", "in Linux VM", "searching memory", etc.).
    @discardableResult
    public func updatePhase(
        _ newPhase: AgentExecutionPhase,
        detail: String? = nil,
        forceEdit: Bool = false
    ) async throws -> TelegramLiveProgressSnapshot {
        guard !isFinished else { return currentSnapshot() }
        self.phase = newPhase
        self.detailNote = detail
        try await pushEditIfNeeded(force: forceEdit)
        return currentSnapshot()
    }

    /// Appends a new command to the feed (only the latest `maxVisibleCommands` are shown, default 3).
    @discardableResult
    public func recordCommand(
        _ command: String,
        state: CommandStepState = .running,
        phase: AgentExecutionPhase = .runningCommand
    ) async throws -> UUID {
        let entry = LiveCommandEntry(command: command, state: state)
        guard !isFinished else { return entry.id }

        self.phase = phase
        self.commands.append(entry)
        if self.commands.count > maxVisibleCommands {
            self.commands = Array(self.commands.suffix(maxVisibleCommands))
        }

        try await pushEditIfNeeded(force: true)
        return entry.id
    }

    /// Updates the state of a previously recorded command (e.g. `running` -> `succeeded` / `failed`).
    public func updateCommand(id: UUID, state: CommandStepState) async throws {
        guard !isFinished else { return }
        if let idx = commands.firstIndex(where: { $0.id == id }) {
            commands[idx].state = state
            try await pushEditIfNeeded(force: true)
        }
    }

    /// Step 3: Task finished — deletes the temporary status message and sends the final reply.
    @discardableResult
    public func finishTask(finalReply: String) async throws -> String {
        if let statusID = statusMessageID {
            try? await transport.deleteMessage(chatID: chatID, messageID: statusID)
            statusMessageID = nil
        }
        isFinished = true
        return try await transport.sendMessage(chatID: chatID, text: finalReply)
    }

    /// Silent completion path: deletes any temporary status message without sending a final text reply.
    public func finishSilently() async {
        if let statusID = statusMessageID {
            try? await transport.deleteMessage(chatID: chatID, messageID: statusID)
            statusMessageID = nil
        }
        isFinished = true
    }

    /// Failure path: also deletes the temporary status message and sends a clear error message.
    @discardableResult
    public func failTask(errorText: String) async throws -> String {
        if let statusID = statusMessageID {
            try? await transport.deleteMessage(chatID: chatID, messageID: statusID)
            statusMessageID = nil
        }
        isFinished = true
        return try await transport.sendMessage(chatID: chatID, text: "Failed to complete task: \(errorText)")
    }

    public func currentSnapshot() -> TelegramLiveProgressSnapshot {
        TelegramLiveProgressSnapshot(
            chatID: chatID,
            ackMessageID: ackMessageID,
            statusMessageID: statusMessageID,
            phase: phase,
            detailNote: detailNote,
            recentCommands: commands,
            isFinished: isFinished,
            renderedStatusText: renderStatusMessage()
        )
    }

    // MARK: - Formatting & Throttled Edit

    public func renderStatusMessage() -> String {
        var lines: [String] = []
        var header = "\(phase.emoji) \(phase.rawValue)..."
        if let detailNote, !detailNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            header += " · \(detailNote)"
        }
        lines.append(header)

        if !commands.isEmpty {
            lines.append("")
            lines.append("Recent actions (\(commands.count)/\(maxVisibleCommands)):")
            for item in commands.suffix(maxVisibleCommands) {
                let compact = item.command
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                let clipped = compact.count > 72 ? String(compact.prefix(71)) + "…" : compact
                lines.append("\(item.state.symbol) `\(clipped)`")
            }
        }

        return lines.joined(separator: "\n")
    }

    private func pushEditIfNeeded(force: Bool) async throws {
        guard let statusID = statusMessageID else { return }
        let nextText = renderStatusMessage()
        guard nextText != lastRenderedText else { return }

        let now = Date()
        if !force && minEditIntervalSeconds > 0 && now.timeIntervalSince(lastEditAt) < minEditIntervalSeconds {
            return
        }

        try await transport.editMessage(chatID: chatID, messageID: statusID, text: nextText)
        lastRenderedText = nextText
        lastEditAt = now
    }
}

// MARK: - In-Memory Transport (for Live Preview in UI & Unit Tests)

public struct SimulatedTelegramMessage: Equatable, Sendable, Identifiable {
    public let id: String
    public let chatID: String
    public var text: String
    public var isDeleted: Bool
    public var editCount: Int

    public init(id: String, chatID: String, text: String, isDeleted: Bool = false, editCount: Int = 0) {
        self.id = id
        self.chatID = chatID
        self.text = text
        self.isDeleted = isDeleted
        self.editCount = editCount
    }
}

public actor InMemoryTelegramTransport: TelegramMessagingTransport {
    private var nextID: Int = 1
    public private(set) var messages: [SimulatedTelegramMessage] = []

    public init() {}

    public func sendMessage(chatID: String, text: String) async throws -> String {
        let id = "msg_\(nextID)"
        nextID += 1
        messages.append(SimulatedTelegramMessage(id: id, chatID: chatID, text: text))
        return id
    }

    public func editMessage(chatID: String, messageID: String, text: String) async throws {
        if let idx = messages.firstIndex(where: { $0.id == messageID && $0.chatID == chatID }) {
            messages[idx].text = text
            messages[idx].editCount += 1
        }
    }

    public func deleteMessage(chatID: String, messageID: String) async throws {
        if let idx = messages.firstIndex(where: { $0.id == messageID && $0.chatID == chatID }) {
            messages[idx].isDeleted = true
        }
    }

    public func visibleMessages() -> [SimulatedTelegramMessage] {
        messages.filter { !$0.isDeleted }
    }
}
