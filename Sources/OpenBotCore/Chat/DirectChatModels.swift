import Foundation

// MARK: - Direct In-App Chat Display Settings

/// User-customizable display preferences for the in-app direct chat view.
public struct DirectChatDisplaySettings: Codable, Equatable, Sendable {
    public var showThinking: Bool
    public var showToolCalls: Bool
    public var showTokenMetrics: Bool
    public var showSubagentCards: Bool
    public var showTimestamps: Bool
    public var autoExpandThinking: Bool
    public var compactMode: Bool

    public init(
        showThinking: Bool = true,
        showToolCalls: Bool = true,
        showTokenMetrics: Bool = true,
        showSubagentCards: Bool = true,
        showTimestamps: Bool = true,
        autoExpandThinking: Bool = false,
        compactMode: Bool = false
    ) {
        self.showThinking = showThinking
        self.showToolCalls = showToolCalls
        self.showTokenMetrics = showTokenMetrics
        self.showSubagentCards = showSubagentCards
        self.showTimestamps = showTimestamps
        self.autoExpandThinking = autoExpandThinking
        self.compactMode = compactMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.showThinking = try c.decodeIfPresent(Bool.self, forKey: .showThinking) ?? true
        self.showToolCalls = try c.decodeIfPresent(Bool.self, forKey: .showToolCalls) ?? true
        self.showTokenMetrics = try c.decodeIfPresent(Bool.self, forKey: .showTokenMetrics) ?? true
        self.showSubagentCards = try c.decodeIfPresent(Bool.self, forKey: .showSubagentCards) ?? true
        self.showTimestamps = try c.decodeIfPresent(Bool.self, forKey: .showTimestamps) ?? true
        self.autoExpandThinking = try c.decodeIfPresent(Bool.self, forKey: .autoExpandThinking) ?? false
        self.compactMode = try c.decodeIfPresent(Bool.self, forKey: .compactMode) ?? false
    }
}

// MARK: - Direct Chat Message & Activity Models

public enum DirectChatRole: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case system
}

public enum DirectChatToolStatus: String, Codable, Equatable, Sendable {
    case running
    case succeeded
    case failed
    case awaitingApproval
}

/// A local image attachment referenced by a direct in-app chat message.
public struct DirectChatAttachment: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let fileName: String
    public let mimeType: String
    public let filePath: String
    public let width: Int?
    public let height: Int?
    public let sizeBytes: Int64?

    public init(
        id: String = UUID().uuidString,
        fileName: String,
        mimeType: String = "image/jpeg",
        filePath: String,
        width: Int? = nil,
        height: Int? = nil,
        sizeBytes: Int64? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.filePath = filePath
        self.width = width
        self.height = height
        self.sizeBytes = sizeBytes
    }
}

/// A reasoning / thinking block captured from the LLM during an assistant turn.
public struct DirectChatThinkingBlock: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let stepIndex: Int
    public let text: String
    public let timestamp: Date
    public let durationSeconds: Double?

    public init(
        id: String = UUID().uuidString,
        stepIndex: Int,
        text: String,
        timestamp: Date = Date(),
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.stepIndex = stepIndex
        self.text = text
        self.timestamp = timestamp
        self.durationSeconds = durationSeconds
    }
}

/// A single tool invocation executed by the agent during a turn.
public struct DirectChatToolStep: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let toolName: String
    public let inputSummary: String
    public var outputSummary: String?
    public var status: DirectChatToolStatus
    public let startedAt: Date
    public var finishedAt: Date?
    public var subagentID: String?

    public init(
        id: String = UUID().uuidString,
        toolName: String,
        inputSummary: String,
        outputSummary: String? = nil,
        status: DirectChatToolStatus = .running,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        subagentID: String? = nil
    ) {
        self.id = id
        self.toolName = toolName
        self.inputSummary = inputSummary
        self.outputSummary = outputSummary
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.subagentID = subagentID
    }

    public var durationSeconds: Double? {
        guard let finishedAt else { return nil }
        return max(0, finishedAt.timeIntervalSince(startedAt))
    }
}

/// A single rich message in the in-app direct chat transcript.
public struct DirectChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let role: DirectChatRole
    public var content: String
    public var thinkingBlocks: [DirectChatThinkingBlock]
    public var toolSteps: [DirectChatToolStep]
    public var assignmentID: String?
    public var compactedContext: [ChatMessage]?
    public var subagentIDs: [String]
    public var attachments: [DirectChatAttachment]
    public var usage: TokenUsage?
    public var modelID: String?
    public let timestamp: Date
    public var isWorking: Bool
    public var activePhaseLabel: String?
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString,
        role: DirectChatRole,
        content: String,
        thinkingBlocks: [DirectChatThinkingBlock] = [],
        toolSteps: [DirectChatToolStep] = [],
        subagentIDs: [String] = [],
        attachments: [DirectChatAttachment] = [],
        usage: TokenUsage? = nil,
        modelID: String? = nil,
        timestamp: Date = Date(),
        isWorking: Bool = false,
        activePhaseLabel: String? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.thinkingBlocks = thinkingBlocks
        self.toolSteps = toolSteps
        self.subagentIDs = subagentIDs
        self.attachments = attachments
        self.usage = usage
        self.modelID = modelID
        self.timestamp = timestamp
        self.isWorking = isWorking
        self.activePhaseLabel = activePhaseLabel
        self.errorMessage = errorMessage
    }

    /// Accumulates token usage from another LLM step within the same turn.
    public mutating func addUsage(_ stepUsage: TokenUsage) {
        if let existing = usage {
            usage = TokenUsage(
                promptTokens: existing.promptTokens + stepUsage.promptTokens,
                completionTokens: existing.completionTokens + stepUsage.completionTokens,
                totalTokens: existing.totalTokens + stepUsage.totalTokens,
                costUSD: existing.costUSD + stepUsage.costUSD,
                isEstimated: existing.isEstimated || stepUsage.isEstimated,
                cachedPromptTokens: existing.cachedPromptTokens + stepUsage.cachedPromptTokens,
                cacheCreationTokens: existing.cacheCreationTokens + stepUsage.cacheCreationTokens
            )
        } else {
            usage = stepUsage
        }
    }
}

/// Aggregated token & cost totals across the current direct chat session.
public struct DirectChatSessionMetrics: Equatable, Sendable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let cachedPromptTokens: Int
    public let costUSD: Double
    public let hasEstimatedCost: Bool
    public let messageCount: Int
    public let measuredMessageCount: Int

    public static func compute(from messages: [DirectChatMessage]) -> DirectChatSessionMetrics {
        compute(conversations: [messages])
    }

    /// Traverse transcripts in place. Copying rich messages here also retains their attachments.
    public static func compute(conversations: [[DirectChatMessage]]) -> DirectChatSessionMetrics {
        var measured = 0
        var prompt = 0
        var completion = 0
        var total = 0
        var cached = 0
        var cost = 0.0
        var estimated = false
        for msg in conversations.joined() {
            guard let u = msg.usage else { continue }
            measured += 1
            prompt += u.promptTokens
            completion += u.completionTokens
            total += u.totalTokens
            cached += u.cachedPromptTokens
            cost += u.costUSD
            if u.isEstimated { estimated = true }
        }
        return DirectChatSessionMetrics(
            promptTokens: prompt,
            completionTokens: completion,
            totalTokens: total,
            cachedPromptTokens: cached,
            costUSD: cost,
            hasEstimatedCost: estimated,
            messageCount: conversations.reduce(0) { $0 + $1.count },
            measuredMessageCount: measured
        )
    }

    /// Formats a USD cost cleanly (e.g. "$0.0042", "$0.18", "$0.00").
    public static func formatUSD(_ cost: Double) -> String {
        if cost <= 0.00001 {
            return "$0.00"
        } else if cost < 0.01 {
            return String(format: "$%.4f", cost)
        } else if cost < 1.0 {
            return String(format: "$%.3f", cost)
        } else {
            return String(format: "$%.2f", cost)
        }
    }

    /// Formats a token count compactly (e.g. "840", "12.4k", "1.2M").
    public static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        } else {
            return "\(count)"
        }
    }
}

// MARK: - Persistent Direct Chat Store

/// Persists the rich in-app direct chat transcript separately from Telegram chat state.
public final class DirectChatSessionStore: Sendable {
    public let fileURL: URL
    private let maxPersistedMessages: Int

    public init(fileURL: URL? = nil, maxPersistedMessages: Int = 200) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("direct_chat_messages.json")
        }
        self.maxPersistedMessages = max(20, maxPersistedMessages)
    }

    public func load() -> [DirectChatMessage] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var decoded = try? decoder.decode([DirectChatMessage].self, from: data) else {
            return []
        }
        // Clear any stale `isWorking` flag from a previous interrupted run
        for idx in decoded.indices where decoded[idx].isWorking {
            decoded[idx].isWorking = false
            decoded[idx].activePhaseLabel = nil
            for stepIdx in decoded[idx].toolSteps.indices where decoded[idx].toolSteps[stepIdx].status == .running {
                decoded[idx].toolSteps[stepIdx].status = .failed
            }
        }
        return decoded
    }

    public func save(_ messages: [DirectChatMessage]) {
        try? saveChecked(messages)
    }

    public func appendPrivate(_ body: String, id: String, to messages: inout [DirectChatMessage]) throws {
        guard !messages.contains(where: { $0.id == id }) else { return }
        let next = messages + [DirectChatMessage(id: id, role: .assistant, content: body)]
        try saveChecked(next)
        messages = next
    }

    public func saveChecked(_ messages: [DirectChatMessage]) throws {
        let trimmed = messages.count > maxPersistedMessages
            ? Array(messages.suffix(maxPersistedMessages))
            : messages
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(trimmed)
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
