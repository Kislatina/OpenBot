import CryptoKit
import Foundation

// MARK: - Prompt Cache Models

public struct FrozenPrefixEntry: Equatable, Sendable {
    public let chatID: String
    public let prefixText: String
    public let sha256Hex: String
    public let estimatedTokens: Int
    public let frozenAt: Date
    public var lastUsedAt: Date
    public var hitCount: Int

    public init(
        chatID: String,
        prefixText: String,
        sha256Hex: String,
        estimatedTokens: Int,
        frozenAt: Date,
        lastUsedAt: Date,
        hitCount: Int = 0
    ) {
        self.chatID = chatID
        self.prefixText = prefixText
        self.sha256Hex = sha256Hex
        self.estimatedTokens = estimatedTokens
        self.frozenAt = frozenAt
        self.lastUsedAt = lastUsedAt
        self.hitCount = hitCount
    }

    public func remainingTTL(ttlSeconds: TimeInterval, now: Date = Date()) -> TimeInterval {
        max(0, ttlSeconds - now.timeIntervalSince(lastUsedAt))
    }

    public func isExpired(ttlSeconds: TimeInterval, now: Date = Date()) -> Bool {
        remainingTTL(ttlSeconds: ttlSeconds, now: now) <= 0
    }
}

public struct PromptCacheSnapshot: Equatable, Sendable {
    public let enabled: Bool
    public let ttlSeconds: TimeInterval
    public let activeSessions: Int
    public let cacheHits: Int
    public let cacheMisses: Int
    public let prefixRefreshes: Int
    public let providerPromptTokens: Int
    public let providerCachedTokens: Int
    public let providerCacheCreationTokens: Int
    public let estimatedTokensSavedByCache: Int
    public let prunedToolMessagesCount: Int
    public let prunedToolCharsSaved: Int
    public let currentSessionEntry: FrozenPrefixEntry?

    public var hitRatePercent: Double {
        let total = cacheHits + cacheMisses
        guard total > 0 else { return 0 }
        return (Double(cacheHits) / Double(total)) * 100.0
    }

    public var providerTokenHitRatePercent: Double {
        guard providerPromptTokens > 0 else { return 0 }
        return min(100.0, (Double(providerCachedTokens) / Double(providerPromptTokens)) * 100.0)
    }

    public var estimatedPrunedTokensSaved: Int {
        prunedToolCharsSaved / 4
    }

    public init(
        enabled: Bool,
        ttlSeconds: TimeInterval,
        activeSessions: Int,
        cacheHits: Int,
        cacheMisses: Int,
        prefixRefreshes: Int,
        providerPromptTokens: Int = 0,
        providerCachedTokens: Int,
        providerCacheCreationTokens: Int,
        estimatedTokensSavedByCache: Int,
        prunedToolMessagesCount: Int,
        prunedToolCharsSaved: Int,
        currentSessionEntry: FrozenPrefixEntry? = nil
    ) {
        self.enabled = enabled
        self.ttlSeconds = ttlSeconds
        self.activeSessions = activeSessions
        self.cacheHits = cacheHits
        self.cacheMisses = cacheMisses
        self.prefixRefreshes = prefixRefreshes
        self.providerPromptTokens = providerPromptTokens
        self.providerCachedTokens = providerCachedTokens
        self.providerCacheCreationTokens = providerCacheCreationTokens
        self.estimatedTokensSavedByCache = estimatedTokensSavedByCache
        self.prunedToolMessagesCount = prunedToolMessagesCount
        self.prunedToolCharsSaved = prunedToolCharsSaved
        self.currentSessionEntry = currentSessionEntry
    }
}

public struct PreparedPromptMessages: Equatable, Sendable {
    public let messages: [ChatMessage]
    public let frozenPrefixText: String?
    public let wasCacheHit: Bool
    public let pruningReport: ToolPruningReport

    public init(
        messages: [ChatMessage],
        frozenPrefixText: String?,
        wasCacheHit: Bool,
        pruningReport: ToolPruningReport
    ) {
        self.messages = messages
        self.frozenPrefixText = frozenPrefixText
        self.wasCacheHit = wasCacheHit
        self.pruningReport = pruningReport
    }
}

// MARK: - Tool-Result Pruner

public struct ToolPruningReport: Equatable, Sendable {
    public let prunedCount: Int
    public let savedChars: Int

    public var estimatedSavedTokens: Int {
        savedChars / 4
    }

    public static let none = ToolPruningReport(prunedCount: 0, savedChars: 0)

    public init(prunedCount: Int, savedChars: Int) {
        self.prunedCount = prunedCount
        self.savedChars = savedChars
    }
}

/// Automatically compacts old, heavy tool-result messages in a conversation window
/// while preserving the most recent tool outputs verbatim and keeping final conclusions intact.
public enum ToolResultPruner {
    /// Known OpenBot tool feedback prefixes produced during multi-step agent loops.
    public static let toolResultPrefixes: [String] = [
        "[HOST_RESULT",
        "[HOST_BLOCKED",
        "[VM_RESULT",
        "[PRIMARY_TG_",
        "[CONNECTOR_RESULT]",
        "[MEDIA_RESULT]",
        "[MEDIA_LIBRARY_RESULT]",
        "[TG_SEND_MEDIA_RESULT]",
        "[SKILL_CONTENT",
        "[SESSION_SEARCH_RESULT]",
        "[SESSION_RECENT_RESULT]",
        "[LOOP_LIST_RESULT]",
        "[TASK_LEDGER_RESULT]",
        "[NO_AGENT_PRECHECK_OUTPUT]",
        "[WEBHOOK_PAYLOAD]"
    ]

    public static func isToolResultMessage(_ message: ChatMessage) -> Bool {
        if message.role == "tool" { return true }
        guard message.role == "user" else { return false }
        let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return toolResultPrefixes.contains { trimmed.hasPrefix($0) }
    }

    /// Prunes older tool-result messages exceeding `thresholdChars`, keeping the last
    /// `keepRecentCount` tool-result messages completely intact.
    public static func prune(
        messages: [ChatMessage],
        keepRecentCount: Int = 2,
        thresholdChars: Int = 600,
        headKeepChars: Int = 180,
        tailKeepChars: Int = 120
    ) -> (messages: [ChatMessage], report: ToolPruningReport) {
        let toolIndices = messages.indices.filter { isToolResultMessage(messages[$0]) }
        let safeKeep = max(0, keepRecentCount)
        guard toolIndices.count > safeKeep else {
            return (messages, .none)
        }

        let pruneableIndices = Set(toolIndices.dropLast(safeKeep))
        var updated = messages
        var prunedCount = 0
        var savedChars = 0

        for idx in pruneableIndices {
            let original = updated[idx].content
            guard original.count > thresholdChars else { continue }
            guard !original.hasPrefix("[PRUNED_TOOL_RESULT") else { continue }

            let headerTag = extractLeadingTag(from: original) ?? "TOOL_RESULT"
            let head = String(original.prefix(max(40, headKeepChars)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = String(original.suffix(max(40, tailKeepChars)))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let compacted = """
            [PRUNED_TOOL_RESULT source=\(headerTag) original_chars=\(original.count)]
            \(head)
            ... (\(original.count - head.count - tail.count) chars omitted to preserve context window) ...
            \(tail)
            """

            if compacted.count < original.count {
                savedChars += (original.count - compacted.count)
                prunedCount += 1
                updated[idx] = ChatMessage(
                    role: updated[idx].role,
                    content: compacted,
                    toolCalls: updated[idx].toolCalls,
                    toolCallID: updated[idx].toolCallID,
                    toolName: updated[idx].toolName
                )
            }
        }

        return (updated, ToolPruningReport(prunedCount: prunedCount, savedChars: savedChars))
    }

    private static func extractLeadingTag(from content: String) -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") else {
            return nil
        }
        let inner = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
        return inner.split(separator: " ").first.map(String.init)
    }
}

// MARK: - Prompt Cache Controller

/// Stabilizes the static system prompt prefix (agent identity, tool schemas, USER.md,
/// vault summary, enabled skills) per chat session so LLM providers hit their Prompt Cache,
/// while moving volatile per-turn context (timestamp, live loop counts, task ledger) into a
/// separate dynamic suffix. Also tracks TTL, hit rate, provider cached tokens, and tool pruning.
public final class PromptCacheController: @unchecked Sendable {
    /// Leading marker for volatile per-turn context appended at the tail of the message array
    /// so it never sits between the frozen system prefix and conversation history.
    public static let dynamicContextMarker = "[LIVE_TURN_CONTEXT]"

    private let lock = NSLock()
    private var entries: [String: FrozenPrefixEntry] = [:]

    private var cacheHits: Int = 0
    private var cacheMisses: Int = 0
    private var prefixRefreshes: Int = 0
    private var providerPromptTokens: Int = 0
    private var providerCachedTokens: Int = 0
    private var providerCacheCreationTokens: Int = 0
    private var estimatedTokensSavedByCache: Int = 0
    private var prunedToolMessagesCount: Int = 0
    private var prunedToolCharsSaved: Int = 0

    public init() {}

    /// Returns true if a message is a volatile trailing live-context block that should NOT
    /// receive a provider cache breakpoint.
    public static func isVolatileDynamicContextMessage(_ message: ChatMessage) -> Bool {
        message.role == "user" && message.content.hasPrefix(dynamicContextMarker)
    }

    /// Freezes or reuses the stable prefix for `chatID`.
    /// When `enabled` is true and a non-expired frozen prefix exists for `chatID`,
    /// the previously frozen prefix is reused byte-for-byte to preserve provider prompt cache hits
    /// (even if vault/profile files changed mid-session) until TTL expires or `invalidate` is called.
    public func resolveStablePrefix(
        chatID: String,
        candidatePrefix: String,
        enabled: Bool,
        ttlSeconds: TimeInterval = 300,
        now: Date = Date()
    ) -> (prefix: String, wasCacheHit: Bool) {
        lock.lock()
        defer { lock.unlock() }

        guard enabled else {
            return (candidatePrefix, false)
        }

        if var existing = entries[chatID], !existing.isExpired(ttlSeconds: ttlSeconds, now: now) {
            existing.lastUsedAt = now
            existing.hitCount += 1
            entries[chatID] = existing
            cacheHits += 1
            estimatedTokensSavedByCache += existing.estimatedTokens
            return (existing.prefixText, true)
        }

        let hadPrevious = entries[chatID] != nil
        let hash = Self.sha256Hex(candidatePrefix)
        let estTokens = max(1, candidatePrefix.count / 4)
        entries[chatID] = FrozenPrefixEntry(
            chatID: chatID,
            prefixText: candidatePrefix,
            sha256Hex: hash,
            estimatedTokens: estTokens,
            frozenAt: now,
            lastUsedAt: now,
            hitCount: 0
        )
        cacheMisses += 1
        if hadPrevious {
            prefixRefreshes += 1
        }
        return (candidatePrefix, false)
    }

    /// Assembles the final message array with:
    /// 1. Frozen static system prefix (cacheable)
    /// 2. Conversation history (append-only for maximal prefix cache hits; old tool results are pruned
    ///    on cold turns or when exceeding `emergencyPruneToolCharsBudget` so hot mid-loop prefixes are never mutated)
    /// 3. Dynamic per-turn context placed at the tail (never between static prefix and history, so
    ///    minute-by-minute timestamp changes never invalidate cached conversation history)
    public func prepareMessages(
        chatID: String,
        stableSystemPrefix: String,
        dynamicSystemSuffix: String,
        conversationMessages: [ChatMessage],
        cacheEnabled: Bool = true,
        ttlSeconds: TimeInterval = 300,
        pruneToolResults: Bool = true,
        keepRecentToolResults: Int = 2,
        pruneThresholdChars: Int = 600,
        preservePrefixOnCacheHit: Bool = true,
        emergencyPruneToolCharsBudget: Int = 40_000,
        now: Date = Date()
    ) -> PreparedPromptMessages {
        let (resolvedPrefix, wasHit) = resolveStablePrefix(
            chatID: chatID,
            candidatePrefix: stableSystemPrefix,
            enabled: cacheEnabled,
            ttlSeconds: ttlSeconds,
            now: now
        )

        var assembled: [ChatMessage] = [
            ChatMessage(role: "system", content: resolvedPrefix)
        ]

        let shouldPrune: Bool
        if !pruneToolResults {
            shouldPrune = false
        } else if cacheEnabled && wasHit && preservePrefixOnCacheHit {
            let totalToolChars = conversationMessages.reduce(0) { sum, msg in
                ToolResultPruner.isToolResultMessage(msg) ? sum + msg.content.count : sum
            }
            shouldPrune = totalToolChars > emergencyPruneToolCharsBudget
        } else {
            shouldPrune = true
        }

        let pruningReport: ToolPruningReport
        if shouldPrune {
            let (pruned, report) = ToolResultPruner.prune(
                messages: conversationMessages,
                keepRecentCount: keepRecentToolResults,
                thresholdChars: pruneThresholdChars
            )
            assembled.append(contentsOf: pruned)
            pruningReport = report
            if report.prunedCount > 0 {
                lock.lock()
                prunedToolMessagesCount += report.prunedCount
                prunedToolCharsSaved += report.savedChars
                lock.unlock()
            }
        } else {
            assembled.append(contentsOf: conversationMessages)
            pruningReport = .none
        }

        let trimmedDynamic = dynamicSystemSuffix.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDynamic.isEmpty {
            if conversationMessages.isEmpty {
                assembled.append(ChatMessage(role: "system", content: trimmedDynamic))
            } else {
                let tailContent = trimmedDynamic.hasPrefix(Self.dynamicContextMarker)
                    ? trimmedDynamic
                    : "\(Self.dynamicContextMarker)\n\(trimmedDynamic)"
                assembled.append(ChatMessage(role: "user", content: tailContent))
            }
        }

        return PreparedPromptMessages(
            messages: assembled,
            frozenPrefixText: cacheEnabled ? resolvedPrefix : nil,
            wasCacheHit: wasHit,
            pruningReport: pruningReport
        )
    }

    /// Records provider-reported prompt and cached token counts from an API completion response.
    public func recordProviderUsage(_ usage: TokenUsage) {
        guard usage.promptTokens > 0 || usage.cachedPromptTokens > 0 || usage.cacheCreationTokens > 0 else { return }
        lock.lock()
        providerPromptTokens += usage.promptTokens
        providerCachedTokens += usage.cachedPromptTokens
        providerCacheCreationTokens += usage.cacheCreationTokens
        lock.unlock()
    }

    /// Invalidates the frozen prefix for a specific chat (e.g. on `/new`, `/clear`, `/compact`),
    /// or all chats when `chatID == nil` (e.g. when `USER.md` or skills are explicitly updated).
    public func invalidate(chatID: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let chatID {
            entries.removeValue(forKey: chatID)
        } else {
            entries.removeAll()
        }
    }

    public func snapshot(
        for chatID: String? = nil,
        enabled: Bool = true,
        ttlSeconds: TimeInterval = 300,
        now: Date = Date()
    ) -> PromptCacheSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let activeCount = entries.values.filter { !$0.isExpired(ttlSeconds: ttlSeconds, now: now) }.count
        let sessionEntry = chatID.flatMap { entries[$0] }
        return PromptCacheSnapshot(
            enabled: enabled,
            ttlSeconds: ttlSeconds,
            activeSessions: activeCount,
            cacheHits: cacheHits,
            cacheMisses: cacheMisses,
            prefixRefreshes: prefixRefreshes,
            providerPromptTokens: providerPromptTokens,
            providerCachedTokens: providerCachedTokens,
            providerCacheCreationTokens: providerCacheCreationTokens,
            estimatedTokensSavedByCache: estimatedTokensSavedByCache,
            prunedToolMessagesCount: prunedToolMessagesCount,
            prunedToolCharsSaved: prunedToolCharsSaved,
            currentSessionEntry: sessionEntry
        )
    }

    public func formatUsageReport(
        chatID: String? = nil,
        enabled: Bool = true,
        ttlSeconds: TimeInterval = 300,
        now: Date = Date()
    ) -> String {
        let snap = snapshot(for: chatID, enabled: enabled, ttlSeconds: ttlSeconds, now: now)
        let providerRateText = snap.providerPromptTokens > 0
            ? "\(String(format: "%.1f", snap.providerTokenHitRatePercent))% (\(snap.providerCachedTokens) / \(snap.providerPromptTokens) prompt tokens read · \(snap.providerCacheCreationTokens) created)"
            : "\(snap.providerCachedTokens) read · \(snap.providerCacheCreationTokens) created"
        var lines: [String] = [
            "⚡ Prompt Cache & Context Efficiency",
            "• Prompt Cache: \(snap.enabled ? "Enabled (TTL \(Int(snap.ttlSeconds))s)" : "Disabled")",
            "• Prefix Reuse Hits / Misses: \(snap.cacheHits) / \(snap.cacheMisses) (\(String(format: "%.1f", snap.hitRatePercent))%)",
            "• Provider Token Cache Hit: \(providerRateText)",
            "• Active Frozen Sessions: \(snap.activeSessions) (refreshes: \(snap.prefixRefreshes))",
            "• Estimated Cached Prefix Tokens Reused: ~\(snap.estimatedTokensSavedByCache)",
            "• Auto Tool-Result Pruning: \(snap.prunedToolMessagesCount) old outputs compacted (~\(snap.estimatedPrunedTokensSaved) tokens saved)"
        ]
        if let entry = snap.currentSessionEntry {
            let rem = Int(entry.remainingTTL(ttlSeconds: ttlSeconds, now: now))
            let status = rem > 0 ? "\(rem)s TTL left" : "expired (will refresh on next turn)"
            lines.append("• This Chat Prefix: `\(entry.sha256Hex.prefix(12))` (~\(entry.estimatedTokens) tokens, \(entry.hitCount) hits, \(status))")
        }
        return lines.joined(separator: "\n")
    }

    public static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
