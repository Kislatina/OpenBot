import Foundation
import CryptoKit

// MARK: - Extensible Zero-Token Event-Driven Trigger Foundation

/// Normalized event source kinds. Designed to be open-ended so Telegram, Mail, Calendar,
/// Webhooks, and any future connector feed into the same zero-token trigger pipeline.
public enum TriggerEventSource: Codable, Equatable, Hashable, Sendable {
    case telegramNewMessage
    case mailNewMessage
    case calendarUpcoming
    case webhook
    case webMonitor
    case customConnector(String)

    public var identifier: String {
        switch self {
        case .telegramNewMessage: "telegram_new_message"
        case .mailNewMessage: "mail_new_message"
        case .calendarUpcoming: "calendar_upcoming"
        case .webhook: "webhook"
        case .webMonitor: "web_monitor"
        case .customConnector(let name): "connector:\(name.lowercased())"
        }
    }

    public func matchesDirectiveSource(_ rawSource: String) -> Bool {
        let norm = rawSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch self {
        case .telegramNewMessage:
            return norm.contains("telegram") || norm == "channels" || norm == "channel" || norm == "dms" || norm == "groups"
        case .mailNewMessage:
            return norm == "mail" || norm == "email" || norm == "gmail" || norm == "apple_mail"
        case .calendarUpcoming:
            return norm == "calendar" || norm == "apple_calendar" || norm == "google_calendar"
        case .webhook:
            return norm == "webhook" || norm == "webhooks"
        case .webMonitor:
            return norm == "web" || norm == "website" || norm == "web_monitor" || norm == "web_watch"
        case .customConnector(let name):
            return norm == name.lowercased() || norm == "connector:\(name.lowercased())"
        }
    }
}

/// A normalized, connector-agnostic incoming event evaluated with 0 LLM tokens before waking the agent.
public struct NormalizedTriggerEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let source: TriggerEventSource
    public let channelID: String
    public let channelTitle: String
    public let channelType: String
    public let sender: String
    public let title: String
    public let body: String
    public let messageID: Int?
    public let timestamp: Date
    public let isUnread: Bool?
    public let metadata: [String: String]

    public init(
        id: String = UUID().uuidString,
        source: TriggerEventSource,
        channelID: String,
        channelTitle: String,
        channelType: String = "",
        sender: String,
        title: String = "",
        body: String,
        messageID: Int? = nil,
        timestamp: Date = Date(),
        isUnread: Bool? = true,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.source = source
        self.channelID = channelID
        self.channelTitle = channelTitle
        self.channelType = channelType
        self.sender = sender
        self.title = title
        self.body = body
        self.messageID = messageID
        self.timestamp = timestamp
        self.isUnread = isUnread
        self.metadata = metadata
    }
}

/// A zero-token pre-filter rule attached to a Companion Directive or custom connector workflow.
public struct EventTriggerRule: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let directiveID: String?
    public let name: String
    public let sources: [String]
    public let targetChannels: [String]
    public let keywords: [String]
    public let regexPatterns: [String]
    /// Grace delay (seconds) before waking the LLM so the owner has time to read the message themselves.
    public let bufferDelaySeconds: Int
    public let onlyIfUnread: Bool
    public let enabled: Bool

    public init(
        id: String,
        directiveID: String? = nil,
        name: String,
        sources: [String] = [],
        targetChannels: [String] = [],
        keywords: [String] = [],
        regexPatterns: [String] = [],
        bufferDelaySeconds: Int = 60,
        onlyIfUnread: Bool = true,
        enabled: Bool = true
    ) {
        self.id = id
        self.directiveID = directiveID
        self.name = name
        self.sources = sources
        self.targetChannels = targetChannels
        self.keywords = keywords
        self.regexPatterns = regexPatterns
        self.bufferDelaySeconds = max(0, min(600, bufferDelaySeconds))
        self.onlyIfUnread = onlyIfUnread
        self.enabled = enabled
    }

    /// Evaluates whether `event` matches this rule using pure local string/regex matching (0 LLM tokens).
    public func matches(event: NormalizedTriggerEvent) -> (matched: Bool, reason: String?) {
        guard enabled else { return (false, nil) }

        // 1. Source filter (if specified)
        if !sources.isEmpty {
            let sourceMatches = sources.contains { event.source.matchesDirectiveSource($0) }
            guard sourceMatches else { return (false, nil) }
        }

        // 2. Target channel/chat filter (if specified)
        if !targetChannels.isEmpty {
            let cidLower = event.channelID.lowercased()
            let titleLower = event.channelTitle.lowercased()
            let senderLower = event.sender.lowercased()
            let channelMatched = targetChannels.contains { rawTarget in
                let t = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let tNoAt = t.hasPrefix("@") ? String(t.dropFirst()) : t
                guard !t.isEmpty else { return false }
                return cidLower == t
                    || titleLower.contains(t)
                    || (!tNoAt.isEmpty && (titleLower.contains(tNoAt) || senderLower.contains(tNoAt)))
            }
            guard channelMatched else { return (false, nil) }
        }

        // 3. Keyword / Regex pre-filter (if specified, at least one must match)
        let haystack = "\(event.title)\n\(event.body)".lowercased()
        let hasKeywordFilters = !keywords.isEmpty || !regexPatterns.isEmpty
        if hasKeywordFilters {
            for kw in keywords {
                let needle = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !needle.isEmpty && haystack.contains(needle) {
                    return (true, "Keyword match: '\(needle)'")
                }
            }
            for pattern in regexPatterns {
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let ns = haystack as NSString
                    if regex.firstMatch(in: haystack, options: [], range: NSRange(location: 0, length: ns.length)) != nil {
                        return (true, "Regex match: /\(pattern)/")
                    }
                }
            }
            return (false, nil)
        }

        // If targetChannels was specified without keywords, any new event in that target channel matches
        if !targetChannels.isEmpty {
            return (true, "Target channel update: \(event.channelTitle)")
        }

        return (false, nil)
    }
}

public struct TriggerMatchDispatch: Equatable, Sendable {
    public let rule: EventTriggerRule
    public let event: NormalizedTriggerEvent
    public let matchReason: String

    public init(rule: EventTriggerRule, event: NormalizedTriggerEvent, matchReason: String) {
        self.rule = rule
        self.event = event
        self.matchReason = matchReason
    }
}

public struct EventTriggerEvaluationLog: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let source: String
    public let channelTitle: String
    public let outcome: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        source: String,
        channelTitle: String,
        outcome: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.channelTitle = channelTitle
        self.outcome = outcome
    }
}

/// Connector-agnostic zero-token Event Trigger Bus.
/// Evaluates incoming events from Telegram, Mail, Calendar, Webhooks, or future connectors locally,
/// applies deduplication + optional read-state buffer delay, and wakes the LLM ONLY when needed.
public actor EventTriggerBus {
    public typealias DispatchHandler = @Sendable (TriggerMatchDispatch) async -> Void
    public typealias UnreadRevalidator = @Sendable (NormalizedTriggerEvent) async -> Bool

    private var rules: [EventTriggerRule] = []
    private var seenEventKeys: [String: Date] = [:]
    private var recentLogs: [EventTriggerEvaluationLog] = []
    private var dispatchHandler: DispatchHandler?
    private var unreadRevalidator: UnreadRevalidator?

    private struct Buffered: Codable {
        let event: NormalizedTriggerEvent
        let ruleID: String
        let due: Date
    }

    private struct Journal: Codable {
        var seen: [String: Date]
        var pending: [String: Buffered]
    }

    private let storageURL: URL?
    private var pending = [String: Buffered]()
    private var scheduled = Set<String>()

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL
        if let storageURL, let data = try? Data(contentsOf: storageURL),
           let saved = try? JSONDecoder().decode(Journal.self, from: data) {
            seenEventKeys = saved.seen
            pending = saved.pending
        }
    }

    private func persist() -> Bool {
        guard let storageURL else { return true }
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Journal(seen: seenEventKeys, pending: pending)).write(to: storageURL, options: .atomic)
            return true
        } catch { return false }
    }

    private func resumePending() {
        guard dispatchHandler != nil, !rules.isEmpty else { return }
        for (key, item) in pending where scheduled.insert(key).inserted {
            Task {
                let wait = max(0, item.due.timeIntervalSinceNow)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                defer {
                    scheduled.remove(key)
                    pending[key] = nil
                    _ = persist()
                }
                guard let rule = rules.first(where: { $0.id == item.ruleID && $0.enabled }),
                      let reason = rule.matches(event: item.event).reason, let handler = dispatchHandler else { return }
                if rule.onlyIfUnread, let revalidate = unreadRevalidator, !(await revalidate(item.event)) {
                    recordPostBufferSkip(ruleName: rule.name, event: item.event)
                    return
                }
                guard rules.contains(rule) else { return }
                // A general agent turn may have side effects. Never replay an ambiguous dispatch.
                pending[key] = nil
                guard persist() else { return }
                await handler(.init(rule: rule, event: item.event, matchReason: reason))
            }
        }
    }

    public func setHandlers(
        onMatch: @escaping DispatchHandler,
        unreadRevalidator: UnreadRevalidator? = nil
    ) {
        self.dispatchHandler = onMatch
        self.unreadRevalidator = unreadRevalidator
        resumePending()
    }

    public func updateRules(_ newRules: [EventTriggerRule]) {
        self.rules = newRules
        resumePending()
    }

    public func activeRules() -> [EventTriggerRule] {
        rules.filter(\.enabled)
    }

    public func evaluationLogs(limit: Int = 30) -> [EventTriggerEvaluationLog] {
        Array(recentLogs.suffix(max(1, limit)).reversed())
    }

    /// Evaluates an incoming event synchronously against all rules (0 LLM tokens).
    /// Returns immediate or buffered dispatches; if a dispatch handler is set, invokes it after optional buffer delay.
    @discardableResult
    public func ingest(
        _ event: NormalizedTriggerEvent,
        skipBufferDelayForTesting: Bool = false
    ) async -> [TriggerMatchDispatch] {
        pruneSeenKeys()

        var matchedDispatches: [TriggerMatchDispatch] = []
        for rule in rules where rule.enabled {
            let result = rule.matches(event: event)
            guard result.matched, let reason = result.reason else { continue }

            let dedupeKey = makeDedupeKey(ruleID: rule.id, event: event)
            if seenEventKeys[dedupeKey] != nil {
                appendLog(source: event.source.identifier, channelTitle: event.channelTitle, outcome: "Deduplicated for rule '\(rule.name)'")
                continue
            }
            seenEventKeys[dedupeKey] = Date()

            let dispatch = TriggerMatchDispatch(rule: rule, event: event, matchReason: reason)
            matchedDispatches.append(dispatch)
            appendLog(source: event.source.identifier, channelTitle: event.channelTitle, outcome: "Matched rule '\(rule.name)' (\(reason))")

            if dispatchHandler != nil {
                let delay = skipBufferDelayForTesting ? 0 : rule.bufferDelaySeconds
                pending[dedupeKey] = Buffered(event: event, ruleID: rule.id, due: Date().addingTimeInterval(Double(delay)))
            }
            if persist() { resumePending() }
            else {
                pending[dedupeKey] = nil
                seenEventKeys[dedupeKey] = nil
                matchedDispatches.removeLast()
            }
        }

        if matchedDispatches.isEmpty {
            appendLog(source: event.source.identifier, channelTitle: event.channelTitle, outcome: "Ignored (0 LLM tokens — no rule matched)")
        }

        return matchedDispatches
    }

    private func recordPostBufferSkip(ruleName: String, event: NormalizedTriggerEvent) {
        appendLog(
            source: event.source.identifier,
            channelTitle: event.channelTitle,
            outcome: "Skipped after buffer delay (owner already read it — 0 LLM tokens) for '\(ruleName)'"
        )
    }

    private func makeDedupeKey(ruleID: String, event: NormalizedTriggerEvent) -> String {
        if let msgID = event.messageID {
            return "\(ruleID)|\(event.source.identifier)|\(event.channelID)|\(msgID)"
        }
        let bodyDigest = SHA256.hash(data: Data("\(event.title)|\(event.body)".utf8))
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(ruleID)|\(event.source.identifier)|\(event.channelID)|\(bodyDigest)"
    }

    private func pruneSeenKeys(ttlSeconds: TimeInterval = 3600 * 6) {
        let cutoff = Date().addingTimeInterval(-ttlSeconds)
        seenEventKeys = seenEventKeys.filter { $0.value > cutoff }
    }

    private func appendLog(source: String, channelTitle: String, outcome: String) {
        recentLogs.append(EventTriggerEvaluationLog(source: source, channelTitle: channelTitle, outcome: outcome))
        if recentLogs.count > 120 {
            recentLogs.removeFirst(recentLogs.count - 120)
        }
    }
}
