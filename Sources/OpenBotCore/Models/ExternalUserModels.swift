import Foundation

// MARK: - External User Access Status & Trust Tiers

public enum ExternalUserStatus: String, Codable, CaseIterable, Sendable {
    /// First contact; messages are NEVER sent to the LLM until owner approves.
    case pending
    /// Approved by the owner to converse in the isolated guest sandbox.
    case approved
    /// Explicitly rejected by the owner; subsequent messages are silently ignored.
    case denied
    /// Previously approved, now revoked by owner or auto-revoked on security strikes.
    case revoked
    /// Blocked in OpenBot (and optionally via MTProto contacts.BlockRequest).
    case blocked

    public var displayName: String {
        switch self {
        case .pending: "Pending Approval"
        case .approved: "Approved"
        case .denied: "Denied"
        case .revoked: "Revoked"
        case .blocked: "Blocked"
        }
    }
}

public enum GuestTrustTier: String, Codable, CaseIterable, Sendable {
    /// Sandboxed conversational assistant only; zero tools.
    case basic
    /// Sandboxed conversation + safe [[RELAY_TO_OWNER]] request forwarding (still zero owner tools/memory).
    case trusted

    public var displayName: String {
        switch self {
        case .basic: "Basic Guest"
        case .trusted: "Trusted Contact"
        }
    }
}

public enum GuestReplyMode: String, Codable, CaseIterable, Sendable {
    /// Identifies openly as OpenBot, the owner's AI assistant.
    case assistant
    /// Warm delegated assistant replying on the owner's behalf (still zero owner memory/tools).
    case onBehalfOfOwner = "on_behalf_of_owner"

    public var displayName: String {
        switch self {
        case .assistant: "AI Assistant"
        case .onBehalfOfOwner: "On Behalf of Owner"
        }
    }
}

// MARK: - Quotas & Daily Usage Accounting

public struct GuestLimits: Codable, Equatable, Sendable {
    public var dailyBudgetUSD: Double
    public var dailyMaxMessages: Int
    public var dailyMaxTokens: Int
    public var maxOutputTokensPerReply: Int
    public var maxInputChars: Int
    public var cooldownSeconds: Int
    public var maxRelaysPerDay: Int

    public init(
        dailyBudgetUSD: Double,
        dailyMaxMessages: Int,
        dailyMaxTokens: Int,
        maxOutputTokensPerReply: Int,
        maxInputChars: Int,
        cooldownSeconds: Int,
        maxRelaysPerDay: Int
    ) {
        self.dailyBudgetUSD = dailyBudgetUSD
        self.dailyMaxMessages = dailyMaxMessages
        self.dailyMaxTokens = dailyMaxTokens
        self.maxOutputTokensPerReply = maxOutputTokensPerReply
        self.maxInputChars = maxInputChars
        self.cooldownSeconds = cooldownSeconds
        self.maxRelaysPerDay = maxRelaysPerDay
    }

    public static let basicDefault = GuestLimits(
        dailyBudgetUSD: 0.10,
        dailyMaxMessages: 20,
        dailyMaxTokens: 15_000,
        maxOutputTokensPerReply: 350,
        maxInputChars: 1_500,
        cooldownSeconds: 5,
        maxRelaysPerDay: 0
    )

    public static let trustedDefault = GuestLimits(
        dailyBudgetUSD: 0.50,
        dailyMaxMessages: 60,
        dailyMaxTokens: 60_000,
        maxOutputTokensPerReply: 600,
        maxInputChars: 3_000,
        cooldownSeconds: 2,
        maxRelaysPerDay: 5
    )
}

public struct GuestDailyUsage: Codable, Equatable, Sendable {
    public var utcDayKey: String
    public var messagesCount: Int
    public var promptTokens: Int
    public var completionTokens: Int
    public var estimatedCostUSD: Double
    public var relaysSentCount: Int
    public var limitNoticeSentToday: Bool

    public var totalTokens: Int { promptTokens + completionTokens }

    public init(
        utcDayKey: String = Self.currentUTCDayKey(),
        messagesCount: Int = 0,
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        estimatedCostUSD: Double = 0.0,
        relaysSentCount: Int = 0,
        limitNoticeSentToday: Bool = false
    ) {
        self.utcDayKey = utcDayKey
        self.messagesCount = messagesCount
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.estimatedCostUSD = estimatedCostUSD
        self.relaysSentCount = relaysSentCount
        self.limitNoticeSentToday = limitNoticeSentToday
    }

    public static func currentUTCDayKey(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public mutating func rolloverIfNeeded(now: Date = Date()) {
        let today = Self.currentUTCDayKey(for: now)
        if utcDayKey != today {
            self = GuestDailyUsage(utcDayKey: today)
        }
    }
}

// MARK: - External User Record

public struct ExternalUserRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int64 { senderID }
    public let senderID: Int64
    public var username: String?
    public var displayName: String?
    public var status: ExternalUserStatus
    public var tier: GuestTrustTier
    public var replyMode: GuestReplyMode
    public var customPersonaNote: String
    public var limits: GuestLimits
    public var dailyUsage: GuestDailyUsage
    public var strikeCount: Int
    public var firstSeenAt: Date
    public var lastMessageAt: Date
    public var lastOwnerNotifiedAt: Date?
    public var lastPreviewText: String?

    public init(
        senderID: Int64,
        username: String? = nil,
        displayName: String? = nil,
        status: ExternalUserStatus = .pending,
        tier: GuestTrustTier = .basic,
        replyMode: GuestReplyMode = .assistant,
        customPersonaNote: String = "",
        limits: GuestLimits = .basicDefault,
        dailyUsage: GuestDailyUsage = GuestDailyUsage(),
        strikeCount: Int = 0,
        firstSeenAt: Date = Date(),
        lastMessageAt: Date = Date(),
        lastOwnerNotifiedAt: Date? = nil,
        lastPreviewText: String? = nil
    ) {
        self.senderID = senderID
        self.username = username
        self.displayName = displayName
        self.status = status
        self.tier = tier
        self.replyMode = replyMode
        self.customPersonaNote = customPersonaNote
        self.limits = limits
        self.dailyUsage = dailyUsage
        self.strikeCount = strikeCount
        self.firstSeenAt = firstSeenAt
        self.lastMessageAt = lastMessageAt
        self.lastOwnerNotifiedAt = lastOwnerNotifiedAt
        self.lastPreviewText = lastPreviewText
    }

    public var formattedIdentity: String {
        let cleanName = GuestTextSanitizer.sanitizeSingleLine(displayName ?? "", maxLength: 60)
        let cleanUser = GuestTextSanitizer.sanitizeSingleLine(username ?? "", maxLength: 40)
        if !cleanName.isEmpty && !cleanUser.isEmpty {
            return "\(cleanName) (@\(cleanUser) · ID: \(senderID))"
        } else if !cleanUser.isEmpty {
            return "@\(cleanUser) (ID: \(senderID))"
        } else if !cleanName.isEmpty {
            return "\(cleanName) (ID: \(senderID))"
        }
        return "ID: \(senderID)"
    }
}

// MARK: - Quota Check Result

public enum GuestQuotaCheck: Equatable, Sendable {
    case allowed
    case exceeded(reason: String)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

// MARK: - Text Sanitizer (Anti-Spoofing & Anti-Tag-Smuggling)

public enum GuestTextSanitizer {
    /// Strips Unicode bidi override characters, control chars, and `[[...]]` tool tags for safe display.
    public static func sanitizeForOwnerDisplay(_ raw: String, maxLength: Int = 300) -> String {
        let strippedBidi = stripInvisibleControlAndBidi(raw)
        let strippedTags = stripToolTags(strippedBidi)
        let trimmed = strippedTags.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxLength {
            return trimmed
        }
        return String(trimmed.prefix(maxLength)) + "…"
    }

    public static func sanitizeSingleLine(_ raw: String, maxLength: Int = 80) -> String {
        let cleaned = stripInvisibleControlAndBidi(raw)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(maxLength))
    }

    /// Removes all `[[TAG]]...[[/TAG]]` blocks and stray `[[...]]` markers so guests cannot smuggle or see tool tags.
    public static func stripToolTags(_ raw: String) -> String {
        var result = raw
        if let blockRegex = try? NSRegularExpression(
            pattern: #"\[\[([A-Z0-9_]+)\]\][\s\S]*?\[\[/\1\]\]"#,
            options: []
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = blockRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        if let strayRegex = try? NSRegularExpression(pattern: #"\[\[/?[A-Z0-9_]+\]\]"#, options: []) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = strayRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return result
    }

    /// Deterministic scrubber for outbound guest replies: strips tool tags and redacts secrets/local host paths.
    public static func scrubOutboundGuestReply(_ raw: String) -> String {
        var text = stripToolTags(raw)
        let redactionPatterns: [(String, String)] = [
            (#"sk-[A-Za-z0-9_-]{16,}"#, "[redacted]"),
            (#"sk-or-v1-[A-Za-z0-9_-]{16,}"#, "[redacted]"),
            (#"AIza[A-Za-z0-9_-]{20,}"#, "[redacted]"),
            (#"xai-[A-Za-z0-9_-]{16,}"#, "[redacted]"),
            (#"/Users/[^\s\"'<>]+"#, "[redacted-path]"),
            (#"~/Library/Application Support/OpenBot[^\s\"'<>]*"#, "[redacted-path]")
        ]
        for (pattern, replacement) in redactionPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func stripInvisibleControlAndBidi(_ raw: String) -> String {
        let blockedScalars: Set<UInt32> = [
            0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0xFEFF,
            0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
            0x2066, 0x2067, 0x2068, 0x2069
        ]
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if blockedScalars.contains(scalar.value) { continue }
            if scalar.value < 0x20 && scalar.value != 0x0A && scalar.value != 0x09 { continue }
            scalars.append(scalar)
        }
        return String(scalars)
    }
}
