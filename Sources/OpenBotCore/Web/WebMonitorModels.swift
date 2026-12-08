import Foundation

// MARK: - Website Monitor Condition

public enum WebMonitorCondition: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    /// Alert when one or more target keywords/phrases appear on the page.
    case keywordAppears = "keyword_appears"
    /// Alert when a previously present keyword/phrase disappears from the page (e.g. "Out of stock").
    case keywordDisappears = "keyword_disappears"
    /// Alert whenever the page's readable text (or scoped section) changes compared to the previous check.
    case contentChanged = "content_changed"
    /// Alert when a regular expression matches (or its matched value changes / crosses a numeric threshold).
    case regexMatch = "regex_match"
    /// Alert when the HTTP status code changes (e.g., 404 -> 200 or 200 -> 503).
    case statusChange = "status_change"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .keywordAppears: "Keyword Appears"
        case .keywordDisappears: "Keyword Disappears"
        case .contentChanged: "Content Changed"
        case .regexMatch: "Regex / Value Match"
        case .statusChange: "HTTP Status Change"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .keywordAppears: "text.magnifyingglass"
        case .keywordDisappears: "eye.slash"
        case .contentChanged: "doc.text.magnifyingglass"
        case .regexMatch: "number"
        case .statusChange: "antenna.radiowaves.left.and.right"
        }
    }

    public static func parse(_ raw: String?) -> WebMonitorCondition {
        let norm = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch norm {
        case "keyword_appears", "keyword", "contains", "word", "appears", "appear":
            return .keywordAppears
        case "keyword_disappears", "disappears", "disappear", "missing", "absent", "gone":
            return .keywordDisappears
        case "content_changed", "change", "changed", "diff", "any_change", "page_change":
            return .contentChanged
        case "regex_match", "regex", "pattern", "price", "value":
            return .regexMatch
        case "status_change", "status", "http_status", "uptime", "availability":
            return .statusChange
        default:
            return .contentChanged
        }
    }
}

// MARK: - Website Monitor Rule

public struct WebMonitorRule: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var url: String
    public var condition: WebMonitorCondition
    public var keywords: [String]
    public var matchAllKeywords: Bool
    public var caseSensitive: Bool
    public var regexPattern: String?
    /// Optional HTML element `id` attribute to narrow monitoring to a specific block.
    public var cssElementID: String?
    /// Optional start/end plain-text markers to narrow monitoring to a section of the page.
    public var scopeMarkerStart: String?
    public var scopeMarkerEnd: String?
    /// Optional numeric thresholds evaluated against the first numeric capture in `regexPattern`.
    public var numericBelow: Double?
    public var numericAbove: Double?
    /// Polling interval in seconds (minimum 60s).
    public var intervalSeconds: Int
    /// Minimum seconds between repeated alerts for the same monitor.
    public var cooldownSeconds: Int
    /// If true, automatically pauses the monitor after firing once.
    public var notifyOnce: Bool
    /// If true, wakes the LLM agent to analyze the change; if false, sends a zero-token alert directly.
    public var analyzeWithAgent: Bool
    /// Optional extra instructions for the agent when `analyzeWithAgent` is true.
    public var agentInstructions: String?
    public var respectQuietHours: Bool
    public var enabled: Bool

    // Runtime & baseline state
    public let createdAt: Date
    public var lastCheckedAt: Date?
    public var nextCheckAt: Date?
    public var lastTriggeredAt: Date?
    public var lastHTTPStatus: Int?
    public var lastContentHash: String?
    public var lastSnapshotText: String?
    public var lastRegexValue: String?
    public var lastMatchedKeywords: [String]
    public var lastETag: String?
    public var lastModifiedHeader: String?
    public var checkCount: Int
    public var triggerCount: Int
    public var consecutiveErrors: Int
    public var lastStatusMessage: String?
    public var lastError: String?

    public init(
        id: String = "watch-\(String(UUID().uuidString.prefix(8)).lowercased())",
        name: String,
        url: String,
        condition: WebMonitorCondition = .contentChanged,
        keywords: [String] = [],
        matchAllKeywords: Bool = false,
        caseSensitive: Bool = false,
        regexPattern: String? = nil,
        cssElementID: String? = nil,
        scopeMarkerStart: String? = nil,
        scopeMarkerEnd: String? = nil,
        numericBelow: Double? = nil,
        numericAbove: Double? = nil,
        intervalSeconds: Int = 900,
        cooldownSeconds: Int = 3600,
        notifyOnce: Bool = false,
        analyzeWithAgent: Bool = false,
        agentInstructions: String? = nil,
        respectQuietHours: Bool = true,
        enabled: Bool = true,
        createdAt: Date = Date(),
        lastCheckedAt: Date? = nil,
        nextCheckAt: Date? = nil,
        lastTriggeredAt: Date? = nil,
        lastHTTPStatus: Int? = nil,
        lastContentHash: String? = nil,
        lastSnapshotText: String? = nil,
        lastRegexValue: String? = nil,
        lastMatchedKeywords: [String] = [],
        lastETag: String? = nil,
        lastModifiedHeader: String? = nil,
        checkCount: Int = 0,
        triggerCount: Int = 0,
        consecutiveErrors: Int = 0,
        lastStatusMessage: String? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.condition = condition
        self.keywords = keywords
        self.matchAllKeywords = matchAllKeywords
        self.caseSensitive = caseSensitive
        self.regexPattern = regexPattern
        self.cssElementID = cssElementID
        self.scopeMarkerStart = scopeMarkerStart
        self.scopeMarkerEnd = scopeMarkerEnd
        self.numericBelow = numericBelow
        self.numericAbove = numericAbove
        self.intervalSeconds = max(60, intervalSeconds)
        self.cooldownSeconds = max(60, cooldownSeconds)
        self.notifyOnce = notifyOnce
        self.analyzeWithAgent = analyzeWithAgent
        self.agentInstructions = agentInstructions
        self.respectQuietHours = respectQuietHours
        self.enabled = enabled
        self.createdAt = createdAt
        self.lastCheckedAt = lastCheckedAt
        self.nextCheckAt = nextCheckAt
        self.lastTriggeredAt = lastTriggeredAt
        self.lastHTTPStatus = lastHTTPStatus
        self.lastContentHash = lastContentHash
        self.lastSnapshotText = lastSnapshotText
        self.lastRegexValue = lastRegexValue
        self.lastMatchedKeywords = lastMatchedKeywords
        self.lastETag = lastETag
        self.lastModifiedHeader = lastModifiedHeader
        self.checkCount = checkCount
        self.triggerCount = triggerCount
        self.consecutiveErrors = consecutiveErrors
        self.lastStatusMessage = lastStatusMessage
        self.lastError = lastError
    }

    public var intervalSummary: String {
        if intervalSeconds % 3600 == 0 {
            let hrs = intervalSeconds / 3600
            return hrs == 1 ? "every 1h" : "every \(hrs)h"
        } else if intervalSeconds % 60 == 0 {
            let mins = intervalSeconds / 60
            return mins == 1 ? "every 1m" : "every \(mins)m"
        }
        return "every \(intervalSeconds)s"
    }

    public var conditionSummary: String {
        switch condition {
        case .keywordAppears:
            let joined = keywords.joined(separator: ", ")
            return joined.isEmpty ? "Keyword appears" : "Appears: \(joined)"
        case .keywordDisappears:
            let joined = keywords.joined(separator: ", ")
            return joined.isEmpty ? "Keyword disappears" : "Disappears: \(joined)"
        case .contentChanged:
            if let el = cssElementID, !el.isEmpty {
                return "Content changed (#\(el))"
            }
            return "Any content change"
        case .regexMatch:
            let pat = regexPattern ?? ""
            var extras: [String] = []
            if let below = numericBelow { extras.append("< \(below)") }
            if let above = numericAbove { extras.append("> \(above)") }
            let suffix = extras.isEmpty ? "" : " (\(extras.joined(separator: ", ")))"
            return "Regex /\(pat)/\(suffix)"
        case .statusChange:
            return "HTTP status change"
        }
    }
}

// MARK: - Check Result

public struct WebMonitorCheckResult: Equatable, Sendable {
    public let monitor: WebMonitorRule
    public let triggered: Bool
    public let isBaselineSeed: Bool
    public let notModified304: Bool
    public let httpStatus: Int?
    public let reason: String
    public let diffSummary: String?
    public let matchedSnippet: String?
    public let error: String?

    public init(
        monitor: WebMonitorRule,
        triggered: Bool,
        isBaselineSeed: Bool = false,
        notModified304: Bool = false,
        httpStatus: Int? = nil,
        reason: String,
        diffSummary: String? = nil,
        matchedSnippet: String? = nil,
        error: String? = nil
    ) {
        self.monitor = monitor
        self.triggered = triggered
        self.isBaselineSeed = isBaselineSeed
        self.notModified304 = notModified304
        self.httpStatus = httpStatus
        self.reason = reason
        self.diffSummary = diffSummary
        self.matchedSnippet = matchedSnippet
        self.error = error
    }

    /// Formats a clean Telegram-ready notification when `triggered == true`.
    public func formatAlertMessage() -> String {
        var lines: [String] = [
            "🌐 **Website Monitor Triggered: \(monitor.name)**",
            "URL: \(monitor.url)",
            "Condition: \(monitor.conditionSummary)",
            "Reason: \(reason)"
        ]
        if let httpStatus {
            lines.append("HTTP Status: \(httpStatus)")
        }
        if let snippet = matchedSnippet, !snippet.isEmpty {
            lines.append("\nSnippet:\n\(snippet)")
        }
        if let diff = diffSummary, !diff.isEmpty {
            lines.append("\nChanges:\n\(diff)")
        }
        if monitor.notifyOnce && !monitor.enabled {
            lines.append("\n⏸ Auto-paused (`notify_once` completed).")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Create Request & Parsing

public struct WebMonitorCreateRequest: Equatable, Sendable {
    public let name: String
    public let url: String
    public let condition: WebMonitorCondition
    public let keywords: [String]
    public let matchAllKeywords: Bool
    public let caseSensitive: Bool
    public let regexPattern: String?
    public let cssElementID: String?
    public let scopeMarkerStart: String?
    public let scopeMarkerEnd: String?
    public let numericBelow: Double?
    public let numericAbove: Double?
    public let intervalSeconds: Int
    public let cooldownSeconds: Int
    public let notifyOnce: Bool
    public let analyzeWithAgent: Bool
    public let agentInstructions: String?
    public let respectQuietHours: Bool

    public init(
        name: String,
        url: String,
        condition: WebMonitorCondition = .contentChanged,
        keywords: [String] = [],
        matchAllKeywords: Bool = false,
        caseSensitive: Bool = false,
        regexPattern: String? = nil,
        cssElementID: String? = nil,
        scopeMarkerStart: String? = nil,
        scopeMarkerEnd: String? = nil,
        numericBelow: Double? = nil,
        numericAbove: Double? = nil,
        intervalSeconds: Int = 900,
        cooldownSeconds: Int = 3600,
        notifyOnce: Bool = false,
        analyzeWithAgent: Bool = false,
        agentInstructions: String? = nil,
        respectQuietHours: Bool = true
    ) {
        self.name = name
        self.url = url
        self.condition = condition
        self.keywords = keywords
        self.matchAllKeywords = matchAllKeywords
        self.caseSensitive = caseSensitive
        self.regexPattern = regexPattern
        self.cssElementID = cssElementID
        self.scopeMarkerStart = scopeMarkerStart
        self.scopeMarkerEnd = scopeMarkerEnd
        self.numericBelow = numericBelow
        self.numericAbove = numericAbove
        self.intervalSeconds = max(60, intervalSeconds)
        self.cooldownSeconds = max(60, cooldownSeconds)
        self.notifyOnce = notifyOnce
        self.analyzeWithAgent = analyzeWithAgent
        self.agentInstructions = agentInstructions
        self.respectQuietHours = respectQuietHours
    }
}
