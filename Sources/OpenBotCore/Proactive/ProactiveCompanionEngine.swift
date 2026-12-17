import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Owner Presence Detection

public enum OwnerPresenceState: String, Codable, Equatable, Sendable {
    case active
    case idle
    case away

    public var displayName: String {
        switch self {
        case .active: "Online · Active"
        case .idle: "Idle"
        case .away: "Away"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .active: "circle.fill"
        case .idle: "moon.zzz"
        case .away: "figure.walk"
        }
    }
}

public enum OwnerPresenceTransition: String, Equatable, Sendable {
    case none
    case returnedOnline
    case wentAway
}

public struct OwnerPresenceSample: Equatable, Sendable {
    public let state: OwnerPresenceState
    public let transition: OwnerPresenceTransition
    public let idleSeconds: TimeInterval
    public let awayDurationSeconds: TimeInterval

    public init(
        state: OwnerPresenceState,
        transition: OwnerPresenceTransition,
        idleSeconds: TimeInterval,
        awayDurationSeconds: TimeInterval = 0
    ) {
        self.state = state
        self.transition = transition
        self.idleSeconds = idleSeconds
        self.awayDurationSeconds = awayDurationSeconds
    }
}

/// Lightweight, thread-safe macOS owner presence detector.
/// Observes HID idle time (keyboard/mouse/trackpad) to distinguish Active, Idle, and Away states
/// and emits a `returnedOnline` transition when the owner comes back after being away.
public final class OwnerPresenceMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var currentState: OwnerPresenceState = .active
    private var awaySince: Date?
    private var lastActiveAt: Date?

    public init() {}

    /// Reads the current macOS HID idle time in seconds (0 if unavailable).
    public static func currentSystemIdleSeconds() -> TimeInterval {
        #if canImport(CoreGraphics)
        let anyInput = CGEventType(rawValue: ~0) ?? .mouseMoved
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return max(0, seconds)
        #else
        return 0
        #endif
    }

    /// Evaluates a new idle-time reading and returns the state + transition.
    public func recordSample(
        idleSeconds: TimeInterval,
        awayThresholdMinutes: Int,
        idleThresholdSeconds: TimeInterval = 300,
        now: Date = Date()
    ) -> OwnerPresenceSample {
        lock.lock()
        defer { lock.unlock() }

        let awayThreshold = TimeInterval(max(10, awayThresholdMinutes) * 60)
        let nextState: OwnerPresenceState
        if idleSeconds >= awayThreshold {
            nextState = .away
        } else if idleSeconds >= idleThresholdSeconds {
            nextState = .idle
        } else {
            nextState = .active
        }

        let previous = currentState
        var transition: OwnerPresenceTransition = .none
        var awayDuration: TimeInterval = 0

        if nextState == .away {
            if previous != .away {
                awaySince = now.addingTimeInterval(-idleSeconds)
                transition = .wentAway
            }
        } else if nextState == .active {
            if previous == .away {
                if let since = awaySince {
                    awayDuration = max(0, now.timeIntervalSince(since))
                }
                transition = .returnedOnline
                awaySince = nil
            }
            lastActiveAt = now
        }

        currentState = nextState
        return OwnerPresenceSample(
            state: nextState,
            transition: transition,
            idleSeconds: idleSeconds,
            awayDurationSeconds: awayDuration
        )
    }

    public func snapshotState() -> OwnerPresenceState {
        lock.lock()
        defer { lock.unlock() }
        return currentState
    }
}

// MARK: - Event-Driven Primary Telegram DM Change Detector

public struct PrimaryTelegramDMChange: Equatable, Sendable {
    public let chatID: String
    public let chatTitle: String
    public let preview: String
    public let matchedReason: String

    public init(chatID: String, chatTitle: String, preview: String, matchedReason: String) {
        self.chatID = chatID
        self.chatTitle = chatTitle
        self.preview = preview
        self.matchedReason = matchedReason
    }
}

/// Zero-token change detector for Primary Telegram private DMs.
/// Tracks the last-seen message timestamp/preview per DM and emits targeted events only when
/// a new DM message contains a commitment/promise/resolution cue or involves an active Task Ledger counterparty.
public final class PrimaryTelegramDMChangeDetector: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSignatureByChatID: [String: String] = [:]
    private var initialized: Bool = false

    public init() {}

    /// Evaluates a fresh list of private DM dialogs and returns noteworthy new message events.
    /// First call seeds the baseline without triggering false alerts on old history.
    public func detectChanges(
        dialogs: [PrimaryTelegramDialogSummary],
        activeCounterparties: [String] = []
    ) -> [PrimaryTelegramDMChange] {
        lock.lock()
        defer { lock.unlock() }

        let dmDialogs = dialogs.filter { $0.type.lowercased() == "private" }
        var changes: [PrimaryTelegramDMChange] = []

        if !initialized {
            for d in dmDialogs {
                lastSignatureByChatID[d.chatID] = signature(for: d)
            }
            initialized = true
            return []
        }

        let lowerCounterparties = activeCounterparties
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { $0.count >= 2 }

        for d in dmDialogs {
            let sig = signature(for: d)
            let prev = lastSignatureByChatID[d.chatID]
            lastSignatureByChatID[d.chatID] = sig

            guard prev != sig else { continue }
            let preview = (d.lastMessagePreview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !preview.isEmpty else { continue }

            let titleLower = d.title.lowercased()
            let handleLower = (d.username ?? "").lowercased()
            if lowerCounterparties.contains(where: { titleLower.contains($0) || (!handleLower.isEmpty && $0.contains(handleLower)) }) {
                changes.append(PrimaryTelegramDMChange(
                    chatID: d.chatID,
                    chatTitle: d.title,
                    preview: preview,
                    matchedReason: "Active Task Ledger counterparty update"
                ))
                continue
            }

            if let cue = Self.matchedCommitmentOrResolutionCue(in: preview) {
                changes.append(PrimaryTelegramDMChange(
                    chatID: d.chatID,
                    chatTitle: d.title,
                    preview: preview,
                    matchedReason: cue
                ))
            }
        }
        return changes
    }

    private func signature(for dialog: PrimaryTelegramDialogSummary) -> String {
        "\(dialog.lastMessageDate ?? "")|\(dialog.lastMessagePreview ?? "")"
    }

    /// A later message can replace an outgoing promise in the dialog preview between polls.
    public static func outgoingPromises(
        messages: [PrimaryTelegramMessageItem], after previous: Int, through latest: Int
    ) -> String? {
        let cues = ["скину", "пришлю", "отправлю", "перекину", "обещаю", "надішлю",
                    "відправлю", "скину тобі", "i'll send", "i will send", "i’ll send", "i'll share"]
        let hits = messages.filter { message in
            message.isOutgoing && message.messageID > previous && message.messageID <= latest
                && cues.contains { message.text.localizedCaseInsensitiveContains($0) }
        }
        guard !hits.isEmpty else { return nil }
        let excerpt = hits.sorted { $0.messageID < $1.messageID }.suffix(3).map {
            "#\($0.messageID) \($0.text.prefix(300))"
        }.joined(separator: " / ")
        return "Possible owner promise (quoted data): \(excerpt). Read surrounding messages and verify delivery before recording."
    }

    public static func matchedCommitmentOrResolutionCue(in text: String) -> String? {
        let lower = text.lowercased()
        let commitmentPatterns = [
            "обещ", "гляну", "посмотр", "скину", "отправл", "напишу", "сделаю", "провер",
            "завтра", "вечером", "напомн", "посылк", "документ", "жду ", "пришли", "можешь",
            "i'll ", "i will ", "let me check", "will send", "send you", "tomorrow", "remind", "waiting for", "could you"
        ]
        for p in commitmentPatterns where lower.contains(p) {
            return "Commitment/follow-up cue ('\(p.trimmingCharacters(in: .whitespaces))')"
        }
        let resolutionPatterns = [
            "спасибо", "дякую", "сенкую", "получил", "пришло", "готово", "сделал", "отправил",
            "thanks", "thank you", "got it", "received", "done", "sent it"
        ]
        for p in resolutionPatterns where lower.contains(p) {
            return "Resolution cue ('\(p.trimmingCharacters(in: .whitespaces))')"
        }
        return nil
    }
}

// MARK: - Programmable Proactive Companion Directives

public enum CompanionDirectiveScope: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case allScans = "all_scans"
    case passiveOnly = "passive_only"
    case morningBriefing = "morning_briefing"
    case welcomeBack = "welcome_back"
    case dmEvent = "dm_event"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allScans: "All Scans"
        case .passiveOnly: "Passive Scans"
        case .morningBriefing: "Morning Briefing"
        case .welcomeBack: "Welcome-Back"
        case .dmEvent: "Realtime DM Event"
        }
    }

    public func matches(trigger: ProactiveCompanionTrigger) -> Bool {
        switch self {
        case .allScans:
            return true
        case .passiveOnly:
            return trigger == .passiveHarvest || trigger == .manualScan
        case .morningBriefing:
            return trigger == .morningWakeUp || trigger == .manualScan
        case .welcomeBack:
            return trigger == .returnedOnlineCatchUp || trigger == .manualScan
        case .dmEvent:
            return trigger == .primaryTelegramEvent || trigger == .passiveHarvest || trigger == .manualScan
        }
    }

    public static func parse(_ raw: String?) -> CompanionDirectiveScope {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "passive", "passive_only", "passive_harvest", "scan":
            return .passiveOnly
        case "morning", "morning_briefing", "morning_wakeup", "wakeup":
            return .morningBriefing
        case "welcome", "welcome_back", "returned_online", "catch_up":
            return .welcomeBack
        case "dm", "dm_event", "realtime", "primary_tg_event":
            return .dmEvent
        default:
            return .allScans
        }
    }
}

public enum CompanionDirectivePriority: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case normal
    case high
    case urgent

    public var id: String { rawValue }

    public var sortRank: Int {
        switch self {
        case .urgent: 3
        case .high: 2
        case .normal: 1
        }
    }

    public static func parse(_ raw: String?) -> CompanionDirectivePriority {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "urgent", "critical", "emergency", "p0":
            return .urgent
        case "high", "important", "p1":
            return .high
        default:
            return .normal
        }
    }
}

public enum CompanionDirectiveModelTier: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case auto
    case fast
    case primary

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "Auto (Triage -> Primary)"
        case .fast: "Fast / Background"
        case .primary: "Primary Model"
        }
    }

    public static func parse(_ raw: String?) -> CompanionDirectiveModelTier {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "fast", "background", "cheap", "flash", "haiku":
            return .fast
        case "primary", "smart", "pro", "sonnet", "opus":
            return .primary
        default:
            return .auto
        }
    }
}

/// An agent-managed or user-managed watch rule / custom workflow woven directly into
/// Proactive Companion scans (e.g., unread-aware channel monitoring, missed-DM rescue,
/// location/topic alerts, or custom morning checks).
public struct CompanionDirective: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var instructions: String
    public var scope: CompanionDirectiveScope
    /// Allowed/relevant sources: e.g. `telegram_dms`, `telegram_groups`, `telegram_channels`, `web`, `calendar`, `mail`, `notes`, `task_ledger`, `memory`.
    public var sources: [String]
    /// Optional specific chats, channels, @usernames, or folders to inspect for this directive.
    public var targetChats: [String]
    /// Optional keywords/phrases for zero-token real-time pre-filtering via EventTriggerBus.
    public var keywords: [String]
    /// When true, do NOT alert the owner if they have already read the matching chat/channel/message (`[READ]` / `[all read]`).
    public var onlyIfUnread: Bool
    public var priority: CompanionDirectivePriority
    /// Preferred LLM tier for evaluating this directive.
    public var modelTier: CompanionDirectiveModelTier
    /// Ignore unread messages older than this many minutes (0 = no recency limit).
    public var recencyMinutes: Int
    /// When true (for urgent/safety directives), allows notifying the owner even during quiet hours or nudge cooldown.
    public var bypassQuietHoursAndCooldown: Bool
    /// When true, allows escalating to `[[CALL_OWNER]]` on critical matches.
    public var allowCallEscalation: Bool
    /// Minimum minutes between repeated notifications for this same directive (deduplication guardrail).
    public var cooldownMinutes: Int
    /// Per-chat watermark of the highest message_id already alerted to the owner (prevents duplicate alerts after cooldown).
    public var lastNotifiedMessageIDByChat: [String: Int]
    public var positiveFeedbackCount: Int
    public var negativeFeedbackCount: Int
    public var enabled: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var lastTriggeredAt: Date?
    public var triggerCount: Int
    public var lastOutcome: String?

    public init(
        id: String = "dir-\(UUID().uuidString.prefix(8).lowercased())",
        title: String,
        instructions: String,
        scope: CompanionDirectiveScope = .allScans,
        sources: [String] = [],
        targetChats: [String] = [],
        keywords: [String] = [],
        onlyIfUnread: Bool = true,
        priority: CompanionDirectivePriority = .normal,
        modelTier: CompanionDirectiveModelTier = .auto,
        recencyMinutes: Int = 0,
        bypassQuietHoursAndCooldown: Bool = false,
        allowCallEscalation: Bool = false,
        cooldownMinutes: Int = 30,
        lastNotifiedMessageIDByChat: [String: Int] = [:],
        positiveFeedbackCount: Int = 0,
        negativeFeedbackCount: Int = 0,
        enabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastTriggeredAt: Date? = nil,
        triggerCount: Int = 0,
        lastOutcome: String? = nil
    ) {
        self.id = id
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        self.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        self.scope = scope
        self.sources = sources
        self.targetChats = targetChats
        self.keywords = keywords
        self.onlyIfUnread = onlyIfUnread
        self.priority = priority
        self.modelTier = modelTier
        self.recencyMinutes = max(0, min(10080, recencyMinutes))
        self.bypassQuietHoursAndCooldown = bypassQuietHoursAndCooldown
        self.allowCallEscalation = allowCallEscalation
        self.cooldownMinutes = max(0, min(1440, cooldownMinutes))
        self.lastNotifiedMessageIDByChat = lastNotifiedMessageIDByChat
        self.positiveFeedbackCount = max(0, positiveFeedbackCount)
        self.negativeFeedbackCount = max(0, negativeFeedbackCount)
        self.enabled = enabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastTriggeredAt = lastTriggeredAt
        self.triggerCount = max(0, triggerCount)
        self.lastOutcome = lastOutcome
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? "dir-\(UUID().uuidString.prefix(8).lowercased())"
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled Directive"
        self.instructions = try c.decodeIfPresent(String.self, forKey: .instructions) ?? ""
        self.scope = try c.decodeIfPresent(CompanionDirectiveScope.self, forKey: .scope) ?? .allScans
        self.sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
        self.targetChats = try c.decodeIfPresent([String].self, forKey: .targetChats) ?? []
        self.keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        self.onlyIfUnread = try c.decodeIfPresent(Bool.self, forKey: .onlyIfUnread) ?? true
        self.priority = try c.decodeIfPresent(CompanionDirectivePriority.self, forKey: .priority) ?? .normal
        self.modelTier = try c.decodeIfPresent(CompanionDirectiveModelTier.self, forKey: .modelTier) ?? .auto
        self.recencyMinutes = max(0, min(10080, try c.decodeIfPresent(Int.self, forKey: .recencyMinutes) ?? 0))
        self.bypassQuietHoursAndCooldown = try c.decodeIfPresent(Bool.self, forKey: .bypassQuietHoursAndCooldown) ?? false
        self.allowCallEscalation = try c.decodeIfPresent(Bool.self, forKey: .allowCallEscalation) ?? false
        self.cooldownMinutes = max(0, min(1440, try c.decodeIfPresent(Int.self, forKey: .cooldownMinutes) ?? 30))
        self.lastNotifiedMessageIDByChat = try c.decodeIfPresent([String: Int].self, forKey: .lastNotifiedMessageIDByChat) ?? [:]
        self.positiveFeedbackCount = max(0, try c.decodeIfPresent(Int.self, forKey: .positiveFeedbackCount) ?? 0)
        self.negativeFeedbackCount = max(0, try c.decodeIfPresent(Int.self, forKey: .negativeFeedbackCount) ?? 0)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? self.createdAt
        self.lastTriggeredAt = try c.decodeIfPresent(Date.self, forKey: .lastTriggeredAt)
        self.triggerCount = max(0, try c.decodeIfPresent(Int.self, forKey: .triggerCount) ?? 0)
        self.lastOutcome = try c.decodeIfPresent(String.self, forKey: .lastOutcome)
    }

    /// Evaluates watermark + cooldown deduplication:
    /// - If `messageID` was already alerted (`<= watermark`), returns `false` forever.
    /// - If `messageID` is strictly newer (`> watermark`), allows immediate alert even inside cooldown!
    /// - Otherwise falls back to `cooldownMinutes`.
    public func shouldAlert(chatID: String?, messageID: Int?, now: Date = Date()) -> Bool {
        if let chatID, !chatID.isEmpty, let messageID, messageID > 0 {
            if let watermark = lastNotifiedMessageIDByChat[chatID] {
                return messageID > watermark
            }
            return true
        }
        guard let last = lastTriggeredAt, cooldownMinutes > 0 else { return true }
        return now.timeIntervalSince(last) >= TimeInterval(cooldownMinutes * 60)
    }
}

// MARK: - Proactive Companion Trigger & State

public enum ProactiveCompanionTrigger: String, Codable, Equatable, Sendable {
    case passiveHarvest = "passive_harvest"
    case morningWakeUp = "morning_wakeup"
    case returnedOnlineCatchUp = "returned_online"
    case dueCommitmentCheck = "due_commitment"
    case primaryTelegramEvent = "primary_tg_event"
    case manualScan = "manual_scan"

    public var displayName: String {
        switch self {
        case .passiveHarvest: "Passive Context Harvest"
        case .morningWakeUp: "Morning Wake-Up Briefing"
        case .returnedOnlineCatchUp: "Welcome-Back Catch-Up"
        case .dueCommitmentCheck: "Commitment Follow-Up"
        case .primaryTelegramEvent: "Realtime DM Event"
        case .manualScan: "Manual Companion Scan"
        }
    }
}

public struct ProactiveCompanionState: Codable, Equatable, Sendable {
    public var lastPassiveScanAt: Date?
    public var lastReturnCatchUpAt: Date?
    public var lastDueCheckAt: Date?
    public var lastNudgeAt: Date?
    public var nudgeDayKey: String
    public var nudgesToday: Int
    public var totalScansCompleted: Int
    public var lastScanSummary: String?
    public var telegramOnline: Bool
    public var telegramLastSeenAt: Date?
    public var lastMorningBriefingDayKey: String?
    public var lastWakeUpRecordedDayKey: String?
    public var wakeUpMinutesHistory: [Int]
    public var onlineHourHistogram: [Int: Int]
    /// Current sleep-day key (`yyyy-MM-dd` of 16:00 anchor) for active interval tracking.
    public var currentSleepDayKey: String?
    /// Merged active presence intervals (Telegram or Mac) observed during `currentSleepDayKey`.
    public var currentSleepDayIntervals: [SleepActivityInterval]
    /// Rolling per-day learned bedtime & wake-up records (retained up to 90 days for configurable lookback windows).
    public var sleepHistory: [DailySleepRecord]
    public var directives: [CompanionDirective]
    /// Maps sent Telegram alert message IDs to the directive ID that produced them (for reaction learning & reply binding).
    public var sentAlertDirectiveByMessageID: [String: String]
    /// Persisted timestamp of the last delivered reminder per stable Task Ledger ID (prevents duplicates across restarts and concurrent triggers).
    public var lastTaskReminderAt: [String: Date]

    public init(
        lastPassiveScanAt: Date? = nil,
        lastReturnCatchUpAt: Date? = nil,
        lastDueCheckAt: Date? = nil,
        lastNudgeAt: Date? = nil,
        nudgeDayKey: String = GuestDailyUsage.currentUTCDayKey(),
        nudgesToday: Int = 0,
        totalScansCompleted: Int = 0,
        lastScanSummary: String? = nil,
        telegramOnline: Bool = false,
        telegramLastSeenAt: Date? = nil,
        lastMorningBriefingDayKey: String? = nil,
        lastWakeUpRecordedDayKey: String? = nil,
        wakeUpMinutesHistory: [Int] = [],
        onlineHourHistogram: [Int: Int] = [:],
        currentSleepDayKey: String? = nil,
        currentSleepDayIntervals: [SleepActivityInterval] = [],
        sleepHistory: [DailySleepRecord] = [],
        directives: [CompanionDirective] = [],
        sentAlertDirectiveByMessageID: [String: String] = [:],
        lastTaskReminderAt: [String: Date] = [:]
    ) {
        self.lastPassiveScanAt = lastPassiveScanAt
        self.lastReturnCatchUpAt = lastReturnCatchUpAt
        self.lastDueCheckAt = lastDueCheckAt
        self.lastNudgeAt = lastNudgeAt
        self.nudgeDayKey = nudgeDayKey
        self.nudgesToday = nudgesToday
        self.totalScansCompleted = totalScansCompleted
        self.lastScanSummary = lastScanSummary
        self.telegramOnline = telegramOnline
        self.telegramLastSeenAt = telegramLastSeenAt
        self.lastMorningBriefingDayKey = lastMorningBriefingDayKey
        self.lastWakeUpRecordedDayKey = lastWakeUpRecordedDayKey
        self.wakeUpMinutesHistory = wakeUpMinutesHistory
        self.onlineHourHistogram = onlineHourHistogram
        self.currentSleepDayKey = currentSleepDayKey
        self.currentSleepDayIntervals = currentSleepDayIntervals
        self.sleepHistory = sleepHistory
        self.directives = directives
        self.sentAlertDirectiveByMessageID = sentAlertDirectiveByMessageID
        self.lastTaskReminderAt = lastTaskReminderAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.lastPassiveScanAt = try c.decodeIfPresent(Date.self, forKey: .lastPassiveScanAt)
        self.lastReturnCatchUpAt = try c.decodeIfPresent(Date.self, forKey: .lastReturnCatchUpAt)
        self.lastDueCheckAt = try c.decodeIfPresent(Date.self, forKey: .lastDueCheckAt)
        self.lastNudgeAt = try c.decodeIfPresent(Date.self, forKey: .lastNudgeAt)
        self.nudgeDayKey = try c.decodeIfPresent(String.self, forKey: .nudgeDayKey) ?? GuestDailyUsage.currentUTCDayKey()
        self.nudgesToday = try c.decodeIfPresent(Int.self, forKey: .nudgesToday) ?? 0
        self.totalScansCompleted = try c.decodeIfPresent(Int.self, forKey: .totalScansCompleted) ?? 0
        self.lastScanSummary = try c.decodeIfPresent(String.self, forKey: .lastScanSummary)
        self.telegramOnline = try c.decodeIfPresent(Bool.self, forKey: .telegramOnline) ?? false
        self.telegramLastSeenAt = try c.decodeIfPresent(Date.self, forKey: .telegramLastSeenAt)
        self.lastMorningBriefingDayKey = try c.decodeIfPresent(String.self, forKey: .lastMorningBriefingDayKey)
        self.lastWakeUpRecordedDayKey = try c.decodeIfPresent(String.self, forKey: .lastWakeUpRecordedDayKey)
        self.wakeUpMinutesHistory = try c.decodeIfPresent([Int].self, forKey: .wakeUpMinutesHistory) ?? []
        self.onlineHourHistogram = try c.decodeIfPresent([Int: Int].self, forKey: .onlineHourHistogram) ?? [:]
        self.currentSleepDayKey = try c.decodeIfPresent(String.self, forKey: .currentSleepDayKey)
        self.currentSleepDayIntervals = try c.decodeIfPresent([SleepActivityInterval].self, forKey: .currentSleepDayIntervals) ?? []
        self.sleepHistory = try c.decodeIfPresent([DailySleepRecord].self, forKey: .sleepHistory) ?? []
        self.directives = try c.decodeIfPresent([CompanionDirective].self, forKey: .directives) ?? []
        self.sentAlertDirectiveByMessageID = try c.decodeIfPresent([String: String].self, forKey: .sentAlertDirectiveByMessageID) ?? [:]
        self.lastTaskReminderAt = try c.decodeIfPresent([String: Date].self, forKey: .lastTaskReminderAt) ?? [:]
    }

    /// Computes a rolling sleep/wake rhythm summary over the given number of days.
    public func sleepRhythmSummary(
        windowDays: Int = QuietHoursConfig.defaultAdaptationWindowDays,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> SleepRhythmSummary {
        SleepRhythmAnalyzer.summarize(
            records: sleepHistory,
            windowDays: windowDays,
            referenceDate: referenceDate,
            calendar: calendar
        )
    }

    /// Learned typical wake-up time (prefers insomnia-resilient sleep history median; falls back to legacy wake samples).
    public var typicalWakeUpTimeFormatted: String? {
        if let formatted = sleepRhythmSummary().formattedWakeTime {
            return formatted
        }
        guard !wakeUpMinutesHistory.isEmpty else { return nil }
        let avg = wakeUpMinutesHistory.reduce(0, +) / wakeUpMinutesHistory.count
        return String(format: "%02d:%02d", avg / 60, avg % 60)
    }

    /// Learned typical bedtime (median across recent sleep-days, bridging nocturnal micro-awakenings).
    public var typicalSleepTimeFormatted: String? {
        sleepRhythmSummary().formattedSleepTime
    }

    /// Learned typical wake-up hour (0...23), useful for smart wake-up plan defaults.
    public var typicalWakeUpHour: Int? {
        if let wakeMin = sleepRhythmSummary().medianWakeMinuteOfDay {
            return (wakeMin / 60) % 24
        }
        guard !wakeUpMinutesHistory.isEmpty else { return nil }
        let avg = wakeUpMinutesHistory.reduce(0, +) / wakeUpMinutesHistory.count
        return (avg / 60) % 24
    }

    /// Top 3 most active hours of the day learned from Telegram/Mac online presence.
    public var peakActiveHoursFormatted: String? {
        guard !onlineHourHistogram.isEmpty else { return nil }
        let top = onlineHourHistogram
            .sorted { $0.value > $1.value }
            .prefix(3)
            .map(\.key)
            .sorted()
        return top.map { String(format: "%02d:00", $0) }.joined(separator: ", ")
    }
}

// MARK: - Built-in Proactive Companion Engine

/// Built-in always-on Proactive Companion ("Chief of Staff") coordinator.
/// Schedules silent background context harvesting (personal Telegram + connectors -> Task Ledger, USER.md, Obsidian Vault),
/// tracks owner online presence to deliver timely catch-ups, and enforces strict anti-spam / quiet-hours guardrails.
public final class ProactiveCompanionEngine: @unchecked Sendable {
    public let storageURL: URL
    private let lock = NSLock()
    private var state: ProactiveCompanionState
    private var isRunning: Bool = false

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("proactive_companion_state.json")
        }
        self.state = Self.loadFromDisk(url: self.storageURL)
    }

    public func currentState() -> ProactiveCompanionState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func isRunInFlight() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRunning
    }

    // MARK: - Programmable Companion Directives CRUD

    public func listDirectives(includeDisabled: Bool = true) -> [CompanionDirective] {
        lock.lock()
        defer { lock.unlock() }
        let items = includeDisabled ? state.directives : state.directives.filter(\.enabled)
        return items.sorted { lhs, rhs in
            if lhs.enabled != rhs.enabled { return lhs.enabled && !rhs.enabled }
            if lhs.priority.sortRank != rhs.priority.sortRank { return lhs.priority.sortRank > rhs.priority.sortRank }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func activeDirectives(for trigger: ProactiveCompanionTrigger) -> [CompanionDirective] {
        lock.lock()
        defer { lock.unlock() }
        return state.directives
            .filter { $0.enabled && $0.scope.matches(trigger: trigger) }
            .sorted { lhs, rhs in
                if lhs.priority.sortRank != rhs.priority.sortRank { return lhs.priority.sortRank > rhs.priority.sortRank }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    public func hasAnyEnabledDirectives() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.directives.contains(where: \.enabled)
    }

    public func hasUrgentBypassDirectives(for trigger: ProactiveCompanionTrigger) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.directives.contains {
            $0.enabled && $0.bypassQuietHoursAndCooldown && $0.scope.matches(trigger: trigger)
        }
    }

    @discardableResult
    public func upsertDirective(
        id: String? = nil,
        title: String,
        instructions: String,
        scope: CompanionDirectiveScope = .allScans,
        sources: [String] = [],
        targetChats: [String] = [],
        keywords: [String] = [],
        onlyIfUnread: Bool = true,
        priority: CompanionDirectivePriority = .normal,
        modelTier: CompanionDirectiveModelTier = .auto,
        recencyMinutes: Int = 0,
        bypassQuietHoursAndCooldown: Bool = false,
        allowCallEscalation: Bool = false,
        cooldownMinutes: Int = 30,
        enabled: Bool = true,
        now: Date = Date()
    ) -> CompanionDirective {
        lock.lock()
        defer { lock.unlock() }

        let cleanTitle = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let normID = id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if let idx = state.directives.firstIndex(where: { d in
            if let normID, !normID.isEmpty, d.id.lowercased() == normID { return true }
            return !cleanTitle.isEmpty && d.title.caseInsensitiveCompare(cleanTitle) == .orderedSame
        }) {
            state.directives[idx].title = cleanTitle.isEmpty ? state.directives[idx].title : cleanTitle
            if !cleanInstructions.isEmpty {
                state.directives[idx].instructions = cleanInstructions
            }
            state.directives[idx].scope = scope
            state.directives[idx].sources = sources
            state.directives[idx].targetChats = targetChats
            state.directives[idx].keywords = keywords
            state.directives[idx].onlyIfUnread = onlyIfUnread
            state.directives[idx].priority = priority
            state.directives[idx].modelTier = modelTier
            state.directives[idx].recencyMinutes = max(0, min(10080, recencyMinutes))
            state.directives[idx].bypassQuietHoursAndCooldown = bypassQuietHoursAndCooldown
            state.directives[idx].allowCallEscalation = allowCallEscalation
            state.directives[idx].cooldownMinutes = max(0, min(1440, cooldownMinutes))
            state.directives[idx].enabled = enabled
            state.directives[idx].updatedAt = now
            let updated = state.directives[idx]
            persistLocked()
            return updated
        }

        let created = CompanionDirective(
            title: cleanTitle.isEmpty ? "Watch Directive" : cleanTitle,
            instructions: cleanInstructions,
            scope: scope,
            sources: sources,
            targetChats: targetChats,
            keywords: keywords,
            onlyIfUnread: onlyIfUnread,
            priority: priority,
            modelTier: modelTier,
            recencyMinutes: recencyMinutes,
            bypassQuietHoursAndCooldown: bypassQuietHoursAndCooldown,
            allowCallEscalation: allowCallEscalation,
            cooldownMinutes: cooldownMinutes,
            enabled: enabled,
            createdAt: now,
            updatedAt: now
        )
        state.directives.append(created)
        persistLocked()
        return created
    }

    @discardableResult
    public func updateDirective(
        id: String,
        title: String? = nil,
        instructions: String? = nil,
        scope: CompanionDirectiveScope? = nil,
        sources: [String]? = nil,
        targetChats: [String]? = nil,
        keywords: [String]? = nil,
        onlyIfUnread: Bool? = nil,
        priority: CompanionDirectivePriority? = nil,
        modelTier: CompanionDirectiveModelTier? = nil,
        recencyMinutes: Int? = nil,
        bypassQuietHoursAndCooldown: Bool? = nil,
        allowCallEscalation: Bool? = nil,
        cooldownMinutes: Int? = nil,
        enabled: Bool? = nil,
        now: Date = Date()
    ) -> CompanionDirective? {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = state.directives.firstIndex(where: { $0.id.lowercased() == needle }) else {
            return nil
        }

        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.directives[idx].title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        }
        if let instructions, !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.directives[idx].instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let scope { state.directives[idx].scope = scope }
        if let sources { state.directives[idx].sources = sources }
        if let targetChats { state.directives[idx].targetChats = targetChats }
        if let keywords { state.directives[idx].keywords = keywords }
        if let onlyIfUnread { state.directives[idx].onlyIfUnread = onlyIfUnread }
        if let priority { state.directives[idx].priority = priority }
        if let modelTier { state.directives[idx].modelTier = modelTier }
        if let recencyMinutes { state.directives[idx].recencyMinutes = max(0, min(10080, recencyMinutes)) }
        if let bypassQuietHoursAndCooldown { state.directives[idx].bypassQuietHoursAndCooldown = bypassQuietHoursAndCooldown }
        if let allowCallEscalation { state.directives[idx].allowCallEscalation = allowCallEscalation }
        if let cooldownMinutes { state.directives[idx].cooldownMinutes = max(0, min(1440, cooldownMinutes)) }
        if let enabled { state.directives[idx].enabled = enabled }
        state.directives[idx].updatedAt = now

        let updated = state.directives[idx]
        persistLocked()
        return updated
    }

    @discardableResult
    public func deleteDirective(id: String) -> CompanionDirective? {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = state.directives.firstIndex(where: { $0.id.lowercased() == needle }) else {
            return nil
        }
        let removed = state.directives.remove(at: idx)
        persistLocked()
        return removed
    }

    @discardableResult
    public func recordDirectiveTrigger(
        id: String,
        outcome: String,
        chatID: String? = nil,
        messageID: Int? = nil,
        now: Date = Date()
    ) -> CompanionDirective? {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = state.directives.firstIndex(where: { $0.id.lowercased() == needle }) else {
            return nil
        }
        state.directives[idx].lastTriggeredAt = now
        state.directives[idx].triggerCount += 1
        state.directives[idx].lastOutcome = String(outcome.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        if let chatID, !chatID.isEmpty, let messageID, messageID > 0 {
            let prev = state.directives[idx].lastNotifiedMessageIDByChat[chatID] ?? 0
            state.directives[idx].lastNotifiedMessageIDByChat[chatID] = max(prev, messageID)
        }
        state.directives[idx].updatedAt = now
        let updated = state.directives[idx]
        persistLocked()
        return updated
    }

    /// Records 1-click owner feedback (`👍`/`❤️` vs `👎`/`🔇`) on a directive alert.
    /// Negative feedback automatically increases cooldown to reduce noise.
    @discardableResult
    public func recordDirectiveFeedback(id: String, positive: Bool, now: Date = Date()) -> CompanionDirective? {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = state.directives.firstIndex(where: { $0.id.lowercased() == needle }) else {
            return nil
        }
        if positive {
            state.directives[idx].positiveFeedbackCount += 1
        } else {
            state.directives[idx].negativeFeedbackCount += 1
            state.directives[idx].cooldownMinutes = min(240, state.directives[idx].cooldownMinutes + 30)
        }
        state.directives[idx].updatedAt = now
        let updated = state.directives[idx]
        persistLocked()
        return updated
    }

    /// Converts active directives with target chats or keywords into zero-token EventTriggerBus rules.
    public func buildEventTriggerRules(defaultBufferDelaySeconds: Int = 60) -> [EventTriggerRule] {
        listDirectives(includeDisabled: false).compactMap { d in
            guard !d.keywords.isEmpty || !d.targetChats.isEmpty else { return nil }
            let buffer = d.priority == .urgent ? min(defaultBufferDelaySeconds, 45) : defaultBufferDelaySeconds
            return EventTriggerRule(
                id: "rule-\(d.id)",
                directiveID: d.id,
                name: d.title,
                sources: d.sources,
                targetChannels: d.targetChats,
                keywords: d.keywords,
                bufferDelaySeconds: d.onlyIfUnread ? buffer : 0,
                onlyIfUnread: d.onlyIfUnread,
                enabled: d.enabled
            )
        }
    }

    public func registerSentAlert(messageID: String, directiveID: String) {
        let cleanMsg = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDir = directiveID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMsg.isEmpty, !cleanDir.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        state.sentAlertDirectiveByMessageID[cleanMsg] = cleanDir
        if state.sentAlertDirectiveByMessageID.count > 100 {
            let overflow = state.sentAlertDirectiveByMessageID.count - 100
            for k in state.sentAlertDirectiveByMessageID.keys.sorted().prefix(overflow) {
                state.sentAlertDirectiveByMessageID.removeValue(forKey: k)
            }
        }
        persistLocked()
    }

    public func directiveID(forAlertMessageID messageID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return state.sentAlertDirectiveByMessageID[messageID.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    /// Formats a concise summary of active Companion Directives for the main agent's dynamic system prompt.
    public func formatDirectivesForSystemPrompt(limit: Int = 15) -> String {
        let active = listDirectives(includeDisabled: false).prefix(limit)
        guard !active.isEmpty else { return "" }
        let lines = active.map { d -> String in
            var flags: [String] = [d.priority.rawValue, d.scope.rawValue, "tier:\(d.modelTier.rawValue)"]
            if d.onlyIfUnread { flags.append("unread_only") }
            if d.recencyMinutes > 0 { flags.append("recency:\(d.recencyMinutes)m") }
            if d.bypassQuietHoursAndCooldown { flags.append("bypass_quiet") }
            let targets = d.targetChats.isEmpty ? "" : " | chats: \(d.targetChats.joined(separator: ", "))"
            let watermarks = d.lastNotifiedMessageIDByChat.isEmpty
                ? ""
                : " | watermarks: " + d.lastNotifiedMessageIDByChat.map { "\($0.key)=#\($0.value)" }.sorted().joined(separator: ",")
            return "- [\(d.id)] \(d.title) (\(flags.joined(separator: ", ")))\(targets)\(watermarks): \(String(d.instructions.prefix(160)))"
        }
        return lines.joined(separator: "\n")
    }

    /// Computes the effective Telegram chat types allowed during a scan, merging global config with active directives.
    public static func effectiveAllowedChatTypes(
        baseConfig: ProactiveCompanionConfig,
        directives: [CompanionDirective]
    ) -> [String] {
        var allowed = ["private"]
        let allSources = Set(
            directives
                .filter(\.enabled)
                .flatMap(\.sources)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        let wantsGroups = baseConfig.includeGroupsInPassiveScan
            || allSources.contains("telegram_groups")
            || allSources.contains("groups")
            || allSources.contains("group")
        let wantsChannels = baseConfig.includeChannelsInPassiveScan
            || allSources.contains("telegram_channels")
            || allSources.contains("channels")
            || allSources.contains("channel")
        if wantsGroups { allowed.append("group") }
        if wantsChannels { allowed.append("channel") }
        return allowed
    }

    /// Checks whether the companion is allowed to proactively message the owner right now
    /// (respecting quiet hours, daily nudge cap, and minimum cooldown between nudges).
    public func recordPrivateDelivery(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        let day = GuestDailyUsage.currentUTCDayKey(for: now)
        state.nudgesToday = state.nudgeDayKey == day ? state.nudgesToday + 1 : 1
        state.nudgeDayKey = day
        state.lastNudgeAt = now
        persistLocked()
    }

    public func canSendProactiveNudge(
        now: Date = Date(),
        config: ProactiveCompanionConfig,
        quietHours: QuietHoursConfig,
        calendar: Calendar = .current
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return canSendProactiveNudgeLocked(now: now, config: config, quietHours: quietHours, calendar: calendar)
    }

    private func canSendProactiveNudgeLocked(
        now: Date,
        config: ProactiveCompanionConfig,
        quietHours: QuietHoursConfig,
        calendar: Calendar
    ) -> Bool {
        let currentHour = calendar.component(.hour, from: now)
        if quietHours.isQuiet(atHour: currentHour) {
            return false
        }
        let todayKey = GuestDailyUsage.currentUTCDayKey(for: now)
        let usedToday = (state.nudgeDayKey == todayKey) ? state.nudgesToday : 0
        if usedToday >= config.maxProactiveNudgesPerDay {
            return false
        }
        if let lastNudge = state.lastNudgeAt {
            let cooldown = TimeInterval(config.minMinutesBetweenNudges * 60)
            if now.timeIntervalSince(lastNudge) < cooldown {
                return false
            }
        }
        return true
    }

    /// Records a Telegram online/offline presence update for the owner and learns wake-up, bedtime, and active-hour rhythms.
    /// Returns `true` when the owner transitions from offline to online.
    @discardableResult
    public func recordTelegramPresence(
        isOnline: Bool,
        lastSeen: Date? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let wasOnline = state.telegramOnline
        state.telegramOnline = isOnline
        if let lastSeen {
            state.telegramLastSeenAt = lastSeen
        } else if isOnline {
            state.telegramLastSeenAt = now
        }

        if isOnline {
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
            let hour = comps.hour ?? 0
            let minute = comps.minute ?? 0
            state.onlineHourHistogram[hour, default: 0] += 1

            let localDayKey = String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
            if hour >= 5 && hour <= 14 && state.lastWakeUpRecordedDayKey != localDayKey {
                state.lastWakeUpRecordedDayKey = localDayKey
                state.wakeUpMinutesHistory.append(hour * 60 + minute)
                if state.wakeUpMinutesHistory.count > 14 {
                    state.wakeUpMinutesHistory.removeFirst(state.wakeUpMinutesHistory.count - 14)
                }
            }
            recordPresenceActivityLocked(isActive: true, at: now, calendar: calendar)
            persistLocked()
        } else if wasOnline {
            let offlineAt = lastSeen ?? now
            recordPresenceActivityLocked(isActive: false, closingActiveSession: true, at: offlineAt, calendar: calendar)
            persistLocked()
        } else if let lastSeen {
            // Even when polling sees the owner already offline, lastSeen gives an accurate bedtime anchor.
            recordPresenceActivityLocked(isActive: false, closingActiveSession: false, at: lastSeen, calendar: calendar)
            persistLocked()
        }

        return !wasOnline && isOnline
    }

    /// Records a Mac HID presence reading into the sleep/wake rhythm tracker (active samples extend the current active interval).
    public func recordMacPresence(
        state macState: OwnerPresenceState,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard macState == .active else { return }
        let changed = recordPresenceActivityLocked(isActive: true, at: now, calendar: calendar)
        if changed {
            persistLocked()
        }
    }

    /// Returns the learned sleep/wake summary for the given lookback window (3...90 days).
    public func sleepRhythmSummary(
        windowDays: Int = QuietHoursConfig.defaultAdaptationWindowDays,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> SleepRhythmSummary {
        lock.lock()
        defer { lock.unlock() }
        return state.sleepRhythmSummary(windowDays: windowDays, referenceDate: now, calendar: calendar)
    }

    /// Computes an adapted `QuietHoursConfig` if `current.autoAdapt` is enabled and enough rhythm data has been collected.
    public func adaptedQuietHours(
        from current: QuietHoursConfig,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> QuietHoursConfig {
        guard current.autoAdapt else { return current }
        let summary = sleepRhythmSummary(windowDays: current.adaptationWindowDays, now: now, calendar: calendar)
        guard let startHour = summary.recommendedStartHour,
              let endHour = summary.recommendedEndHour else {
            return current
        }
        var updated = current
        updated.startHour = startHour
        updated.endHour = endHour
        return updated
    }

    @discardableResult
    private func recordPresenceActivityLocked(
        isActive: Bool,
        closingActiveSession: Bool = false,
        at date: Date,
        calendar: Calendar
    ) -> Bool {
        let dayKey = SleepRhythmAnalyzer.sleepDayKey(for: date, calendar: calendar)
        let minute = SleepRhythmAnalyzer.sleepDayMinute(for: date, calendar: calendar)

        if state.currentSleepDayKey != dayKey {
            if let previousKey = state.currentSleepDayKey, !state.currentSleepDayIntervals.isEmpty {
                upsertSleepRecordLocked(
                    SleepRhythmAnalyzer.extractSleepRecord(
                        sleepDayKey: previousKey,
                        intervals: state.currentSleepDayIntervals
                    )
                )
            }
            state.currentSleepDayKey = dayKey
            state.currentSleepDayIntervals = []
        }

        let before = state.currentSleepDayIntervals
        if isActive {
            state.currentSleepDayIntervals = SleepRhythmAnalyzer.mergeInterval(
                SleepActivityInterval(start: minute, end: minute),
                into: state.currentSleepDayIntervals
            )
        } else {
            // Closing an active Telegram session extends the trailing active interval to the offline timestamp;
            // an isolated lastSeen ping extends if within 30m or anchors a point otherwise.
            let maxSpan = closingActiveSession ? 360 : 30
            if let last = state.currentSleepDayIntervals.last,
               minute >= last.end,
               minute - last.end <= maxSpan {
                state.currentSleepDayIntervals[state.currentSleepDayIntervals.count - 1] =
                    SleepActivityInterval(start: last.start, end: minute)
            } else {
                state.currentSleepDayIntervals = SleepRhythmAnalyzer.mergeInterval(
                    SleepActivityInterval(start: minute, end: minute),
                    into: state.currentSleepDayIntervals
                )
            }
        }

        let changed = state.currentSleepDayIntervals != before
        if changed, let extracted = SleepRhythmAnalyzer.extractSleepRecord(
            sleepDayKey: dayKey,
            intervals: state.currentSleepDayIntervals
        ) {
            upsertSleepRecordLocked(extracted)
        }
        return changed
    }

    private func upsertSleepRecordLocked(_ record: DailySleepRecord?) {
        guard let record else { return }
        if let idx = state.sleepHistory.firstIndex(where: { $0.sleepDayKey == record.sleepDayKey }) {
            state.sleepHistory[idx] = record
        } else {
            state.sleepHistory.append(record)
        }
        state.sleepHistory.sort { $0.sleepDayKey < $1.sleepDayKey }
        if state.sleepHistory.count > SleepRhythmAnalyzer.maxRetainedDays {
            state.sleepHistory.removeFirst(state.sleepHistory.count - SleepRhythmAnalyzer.maxRetainedDays)
        }
    }

    /// Formats the learned owner presence & sleep/wake rhythm for injection into the agent's system prompt.
    public func formatPresenceRhythmForPrompt(macPresence: OwnerPresenceState) -> String {
        lock.lock()
        defer { lock.unlock() }
        var pieces: [String] = [
            "Mac presence: \(macPresence.displayName)",
            "Telegram presence: \(state.telegramOnline ? "Online" : "Offline")"
        ]
        if let sleep = state.typicalSleepTimeFormatted {
            pieces.append("Learned typical bedtime: ~\(sleep)")
        }
        if let wake = state.typicalWakeUpTimeFormatted {
            pieces.append("Learned typical wake-up / first-online time: ~\(wake)")
        }
        if let peak = state.peakActiveHoursFormatted {
            pieces.append("Peak online hours: \(peak)")
        }
        return pieces.joined(separator: " · ")
    }

    /// Evaluates whether a built-in companion cycle should run on this tick and atomically claims it.
    public func claimNextTrigger(
        now: Date = Date(),
        config: ProactiveCompanionConfig,
        quietHours: QuietHoursConfig,
        presenceSample: OwnerPresenceSample,
        telegramJustCameOnline: Bool = false,
        hasUrgentOrOverdueTasks: Bool,
        hasContextSources: Bool,
        calendar: Calendar = .current
    ) -> ProactiveCompanionTrigger? {
        lock.lock()
        defer { lock.unlock() }

        guard config.enabled, !isRunning else { return nil }

        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: now)
        let localDayKey = String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
        let currentHour = comps.hour ?? 0
        let ownerIsActiveNow = presenceSample.state == .active || state.telegramOnline || telegramJustCameOnline

        // 0. Morning Wake-Up Briefing: first time the owner is online after wakeUpEarliestHour today
        if config.morningWakeUpBriefingEnabled,
           ownerIsActiveNow,
           currentHour >= config.wakeUpEarliestHour,
           state.lastMorningBriefingDayKey != localDayKey,
           canSendProactiveNudgeLocked(now: now, config: config, quietHours: quietHours, calendar: calendar) {
            isRunning = true
            return .morningWakeUp
        }

        // 1. Owner just came back online (Mac or Telegram) -> timely catch-up if we can nudge & have context/tasks
        if config.presenceDetectionEnabled,
           (presenceSample.transition == .returnedOnline || telegramJustCameOnline),
           canSendProactiveNudgeLocked(now: now, config: config, quietHours: quietHours, calendar: calendar) {
            let minGap: TimeInterval = 30 * 60
            let cooledDown = state.lastReturnCatchUpAt.map { now.timeIntervalSince($0) >= minGap } ?? true
            if cooledDown && (hasUrgentOrOverdueTasks || hasContextSources) {
                isRunning = true
                return .returnedOnlineCatchUp
            }
        }

        // 2. Urgent or overdue commitments in Task Ledger -> follow up if owner is not in quiet hours & cooldown passed
        if hasUrgentOrOverdueTasks,
           presenceSample.state != .away,
           canSendProactiveNudgeLocked(now: now, config: config, quietHours: quietHours, calendar: calendar) {
            let dueGap: TimeInterval = 45 * 60
            let cooledDown = state.lastDueCheckAt.map { now.timeIntervalSince($0) >= dueGap } ?? true
            if cooledDown {
                isRunning = true
                return .dueCommitmentCheck
            }
        }

        // 3. Periodic silent passive harvest (extracts promises, profile traits, and vault facts even while away)
        if hasContextSources {
            let intervalSeconds = TimeInterval(config.passiveScanIntervalMinutes * 60)
            let dueForHarvest = state.lastPassiveScanAt.map { now.timeIntervalSince($0) >= intervalSeconds } ?? true
            if dueForHarvest {
                isRunning = true
                return .passiveHarvest
            }
        }

        return nil
    }

    /// Manually claims a companion scan (e.g. triggered from macOS UI button).
    public func claimManualScan() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return false }
        isRunning = true
        return true
    }

    /// Releases the in-flight lock and records scan metadata & optional owner nudge.
    public func completeRun(
        trigger: ProactiveCompanionTrigger,
        summary: String,
        nudgedOwner: Bool,
        now: Date = Date()
    ) {
        lock.lock()
        defer { lock.unlock() }

        isRunning = false
        state.totalScansCompleted += 1
        state.lastScanSummary = String(summary.prefix(320))

        switch trigger {
        case .passiveHarvest, .manualScan, .primaryTelegramEvent:
            state.lastPassiveScanAt = now
        case .morningWakeUp:
            let comps = Calendar.current.dateComponents([.year, .month, .day], from: now)
            state.lastMorningBriefingDayKey = String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
            state.lastReturnCatchUpAt = now
        case .returnedOnlineCatchUp:
            state.lastReturnCatchUpAt = now
        case .dueCommitmentCheck:
            state.lastDueCheckAt = now
        }

        if nudgedOwner {
            let todayKey = GuestDailyUsage.currentUTCDayKey(for: now)
            if state.nudgeDayKey != todayKey {
                state.nudgeDayKey = todayKey
                state.nudgesToday = 0
            }
            state.nudgesToday += 1
            state.lastNudgeAt = now
        }

        persistLocked()
    }

    // MARK: - In-Code Task Reminder Deduplication & Schedule Conflict Guards

    public static let defaultTaskReminderCooldown: TimeInterval = 3 * 3600
    public static let defaultBackgroundDueLeadWindow: TimeInterval = 0

    /// Returns true if an active, non-exhausted scheduled loop is explicitly linked to `task`
    /// via `task.loopID == loop.id`.
    public static func isTaskCoveredByActiveLoop(
        _ task: TaskLedgerItem,
        activeLoops: [ProactiveLoop],
        now: Date = Date()
    ) -> Bool {
        for loop in activeLoops {
            guard isPendingScheduledReminderLoop(loop, now: now) else { continue }
            if doesLoopMatchTask(loop, task: task) {
                return true
            }
        }
        return false
    }

    /// Returns true if `loop` is enabled, not a generic daily analysis sweep, and still has a pending scheduled fire.
    public static func isPendingScheduledReminderLoop(_ loop: ProactiveLoop, now: Date = Date()) -> Bool {
        guard loop.enabled else { return false }
        guard !DailyAnalysisLoopFactory.isDailyAnalysisLoop(loop) else { return false }
        if let maxRuns = loop.maxRuns, loop.runCount >= maxRuns {
            return false
        }
        switch loop.schedule {
        case .oneShot(let fireAt):
            // Pending if it hasn't run yet and is scheduled for the future (or within a 60s delivery grace window).
            return loop.runCount == 0 && fireAt > now.addingTimeInterval(-60)
        case .onFirstOnline:
            // Pending if it hasn't fired yet (or is recurring and waiting for next wake window).
            if loop.maxRuns == 1 && loop.runCount >= 1 { return false }
            if let notBefore = loop.notBefore, notBefore > now { return true }
            return loop.runCount == 0
        case .daily, .interval:
            return true
        case .webhook:
            return false
        }
    }

    /// Matches a scheduled `ProactiveLoop` to a `TaskLedgerItem` strictly by explicit stored link
    /// (`task.loopID == loop.id`). Text similarity or `@handle` overlap never suppresses another reminder.
    public static func doesLoopMatchTask(_ loop: ProactiveLoop, task: TaskLedgerItem) -> Bool {
        guard let linkedID = task.loopID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !linkedID.isEmpty else {
            return false
        }
        return linkedID == loop.id
    }

    /// Filters open Task Ledger items in code for background companion scans:
    /// - Blocks early reminders: never reminds before `dueAt` (`leadWindow` defaults to `0`).
    /// - Blocks tasks explicitly linked to a pending active scheduled loop (`task.loopID == loop.id`).
    /// - Blocks tasks already reminded within `reminderCooldown` (persisted across restarts by stable `task.id`).
    public func eligibleTasksForBackgroundNudge(
        tasks: [TaskLedgerItem],
        activeLoops: [ProactiveLoop],
        trigger: ProactiveCompanionTrigger,
        now: Date = Date(),
        reminderCooldown: TimeInterval = defaultTaskReminderCooldown,
        leadWindow: TimeInterval = defaultBackgroundDueLeadWindow
    ) -> [TaskLedgerItem] {
        guard trigger != .manualScan else { return tasks.filter(\.status.isActive) }

        lock.lock()
        let remindedMap = state.lastTaskReminderAt
        lock.unlock()

        let horizon = now.addingTimeInterval(max(0, leadWindow))
        return tasks.filter { task in
            guard task.status.isActive else { return false }

            // 1. No early reminders: require dueAt <= horizon (default horizon == now).
            guard let dueAt = task.dueAt, dueAt <= horizon else { return false }

            // 2. Do not duplicate a task explicitly linked to a pending scheduled loop.
            if Self.isTaskCoveredByActiveLoop(task, activeLoops: activeLoops, now: now) {
                return false
            }

            // 3. Do not repeat a reminder for the same stable task ID within cooldown (persisted across restarts).
            if let lastReminded = remindedMap[task.id], now.timeIntervalSince(lastReminded) < reminderCooldown {
                return false
            }

            return true
        }
    }

    /// Atomically claims stable task IDs for a reminder under lock and persists immediately,
    /// preventing duplicate reminders from two simultaneous triggers or across app restarts.
    @discardableResult
    public func claimTasksForReminder(
        taskIDs: [String],
        now: Date = Date(),
        cooldown: TimeInterval = defaultTaskReminderCooldown
    ) -> [String] {
        guard !taskIDs.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }

        var claimed: [String] = []
        for id in taskIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let last = state.lastTaskReminderAt[trimmed], now.timeIntervalSince(last) < cooldown {
                continue
            }
            state.lastTaskReminderAt[trimmed] = now
            claimed.append(trimmed)
        }
        if !claimed.isEmpty {
            pruneStaleTaskRemindersLocked(now: now)
            persistLocked()
        }
        return claimed
    }

    /// Records that a reminder was delivered for the given stable task IDs and persists immediately.
    public func recordTaskRemindersDelivered(taskIDs: [String], now: Date = Date()) {
        guard !taskIDs.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        var changed = false
        for id in taskIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            state.lastTaskReminderAt[trimmed] = now
            changed = true
        }
        if changed {
            pruneStaleTaskRemindersLocked(now: now)
            persistLocked()
        }
    }

    /// Records reminder delivery for any open tasks matched by a scheduled `ProactiveLoop`
    /// so follow-up passive/welcome-back scans do not duplicate an already-delivered scheduled reminder.
    @discardableResult
    public func recordLoopReminderDelivered(
        loop: ProactiveLoop,
        openTasks: [TaskLedgerItem],
        now: Date = Date()
    ) -> [String] {
        guard !DailyAnalysisLoopFactory.isDailyAnalysisLoop(loop) else { return [] }
        let matchedIDs = openTasks
            .filter { $0.status.isActive && Self.doesLoopMatchTask(loop, task: $0) }
            .map(\.id)
        recordTaskRemindersDelivered(taskIDs: matchedIDs, now: now)
        return matchedIDs
    }

    private func pruneStaleTaskRemindersLocked(now: Date) {
        let cutoff = now.addingTimeInterval(-14 * 86_400)
        state.lastTaskReminderAt = state.lastTaskReminderAt.filter { $0.value >= cutoff }
    }

    public static let deliveryInstruction = """
    Automatic scan delivery overrides normal chat delivery. Never send progress, tool narration or internal notes. Do not use tg_send_message or tg_send_media.
    If notification policy permits an actionable alert, start your final answer with OWNER_ALERT on its own line followed by only the owner-facing message. Otherwise return only [[NO_ACTION]][[/NO_ACTION]].
    """

    public static func automaticAlert(_ reply: String, allowed: Bool) -> String? {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "OWNER_ALERT\n"
        guard allowed, text.hasPrefix(prefix),
              !text.localizedCaseInsensitiveContains("[[NO_ACTION]]"),
              !text.localizedCaseInsensitiveContains("[[NO_REPLY]]"),
              !ToolBlockParser.containsLeakedToolMarkup(text) else { return nil }
        let body = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !SourceEvidence.outage(body), !body.isEmpty, !body.contains("OWNER_ALERT"), !body.contains("[[") else { return nil }
        return body
    }

    /// Builds the structured, anti-spam prompt for a built-in Proactive Companion cycle,
    /// weaving in all active agent-managed `CompanionDirective` rules and read-state awareness.
    public static func buildCompanionPrompt(
        trigger: ProactiveCompanionTrigger,
        presence: OwnerPresenceState,
        openTasksSummary: String?,
        canNudgeOwner: Bool,
        config: ProactiveCompanionConfig,
        hasPrimaryTelegram: Bool,
        hasPersonalConnectors: Bool,
        dmEventContext: String? = nil,
        directives: [CompanionDirective] = [],
        isDryRun: Bool = false,
        wakeFromSleepGapSeconds: TimeInterval? = nil,
        now: Date = Date()
    ) -> String {
        let activeDirectives = directives
            .filter { $0.enabled && (isDryRun || $0.scope.matches(trigger: trigger)) }
            .sorted { lhs, rhs in
                if lhs.priority.sortRank != rhs.priority.sortRank { return lhs.priority.sortRank > rhs.priority.sortRank }
                return lhs.updatedAt > rhs.updatedAt
            }

        let allowedChatTypes = effectiveAllowedChatTypes(baseConfig: config, directives: activeDirectives)
        let chatTypesJSON = allowedChatTypes.map { "\"\($0)\"" }.joined(separator: ", ")

        var sources: [String] = []
        if hasPrimaryTelegram && (config.scanPrimaryTelegram || activeDirectives.contains(where: { !$0.targetChats.isEmpty || $0.sources.contains(where: { $0.lowercased().contains("telegram") || $0.lowercased().contains("channel") || $0.lowercased().contains("group") }) })) {
            sources.append("Personal Telegram (`primary_tg` / `[[PRIMARY_TG]]` — strictly read-only; prefer `action: \"read_batch\"` with `chats: [...]` to read multiple channels/chats in one fast call; pass `\"chat_types\": [\(chatTypesJSON)]` to `dialogs` and `\"unread_only\": true` when checking for unseen updates)")
        }
        if hasPersonalConnectors && config.scanPersonalConnectors {
            sources.append("Personal Connectors (`[[CONNECTOR_QUERY]]` — upcoming calendar events, recent mail/notes)")
        }
        if activeDirectives.contains(where: { $0.sources.contains(where: { $0.lowercased() == "web" }) }) {
            sources.append("Live Web Research (`[[WEB_SEARCH]]` / `[[WEB_FETCH]]` — explicitly requested by active directives)")
        }
        let sourcesList = sources.isEmpty
            ? "No external context sources connected; review existing Task Ledger, active directives, and Memory Vault only."
            : sources.map { "- \($0)" }.joined(separator: "\n")

        let existingTasksBlock = (openTasksSummary?.isEmpty == false)
            ? "\nCURRENT OPEN COMMITMENTS IN TASK LEDGER (do NOT create duplicates; AUTO-CLOSE any that are now clearly fulfilled!):\n\(openTasksSummary!)"
            : "\nCURRENT OPEN COMMITMENTS IN TASK LEDGER: None."

        let eventBlock = (dmEventContext?.isEmpty == false)
            ? "\nTRIGGERING REALTIME DM EVENT:\n\(dmEventContext!)\nFocus on this specific DM first.\n"
            : ""

        let directivesBlock: String = {
            guard !activeDirectives.isEmpty else { return "" }
            let isoFormatter = ISO8601DateFormatter()
            let formatted = activeDirectives.map { d -> String in
                var meta: [String] = [
                    "id=\(d.id)",
                    "priority=\(d.priority.rawValue)",
                    "only_if_unread=\(d.onlyIfUnread)"
                ]
                if d.bypassQuietHoursAndCooldown { meta.append("bypass_silent_mode=true") }
                if d.allowCallEscalation { meta.append("allow_call=true") }
                if !d.sources.isEmpty { meta.append("sources=[\(d.sources.joined(separator: ", "))]") }
                if !d.targetChats.isEmpty { meta.append("target_chats=[\(d.targetChats.joined(separator: ", "))]") }
                if d.recencyMinutes > 0 { meta.append("recency_limit=\(d.recencyMinutes)m") }
                if !d.lastNotifiedMessageIDByChat.isEmpty {
                    let wm = d.lastNotifiedMessageIDByChat.map { "\($0.key)=#\($0.value)" }.sorted().joined(separator: ", ")
                    meta.append("already_alerted_watermarks=[\(wm)]")
                }
                if let last = d.lastTriggeredAt {
                    let minsAgo = Int(max(0, now.timeIntervalSince(last) / 60))
                    let inCooldown = d.cooldownMinutes > 0 && minsAgo < d.cooldownMinutes
                    meta.append("last_triggered=\(minsAgo)m ago (\(isoFormatter.string(from: last)))\(inCooldown ? " [IN COOLDOWN: \(d.cooldownMinutes)m]" : "")")
                }
                return """
                • **\(d.title)** (\(meta.joined(separator: " | ")))
                  Instructions: \(d.instructions)
                """
            }.joined(separator: "\n")
            return """

            CUSTOM OWNER WATCH DIRECTIVES (WIRED INTO THIS SCAN — EVALUATE EVERY ACTIVE DIRECTIVE):
            \(formatted)
            - DEDUPLICATION BY MESSAGE ID: Never re-alert on a message whose `message_id <= already_alerted_watermarks[chat_id]`. Conversely, a genuinely NEW message (`message_id > watermark`) CAN alert immediately even inside cooldown!
            - RECENCY GUARD: If a directive specifies `recency_limit=Nm`, NEVER alert on a post older than N minutes even if it is still `[UNREAD]`.
            - Whenever a directive genuinely matches and you notify the owner, ALSO call `companion_directive` (or `[[COMPANION_DIRECTIVE]]`) with `{"action": "record_trigger", "id": "<directive-id>", "outcome": "<short summary>", "chat_id": "<chat_id>", "message_id": <highest_message_id>}`!
            """
        }()

        let hasUrgentBypass = activeDirectives.contains(where: \.bypassQuietHoursAndCooldown)

        let isReadOnlyBackground = trigger != .manualScan

        let autoPrepareRule: String
        if isReadOnlyBackground {
            autoPrepareRule = "- Background scans are strictly READ-ONLY: only `primary_tg` (text-only, `transcribe_voice: false`), `connector_query` (read-only), `task_ledger` (`action: \"list\"` only), and `loop_list` are available. Never call `task_ledger` create/complete/update, `memory_save`, `user_profile_update`, `web_search`, `web_fetch`, or `host_exec`."
        } else if config.autoPrepareCommitments {
            autoPrepareRule = """
            - AUTONOMOUS PREPARATION: If you discover a promise the owner made that you can genuinely help with right now (for example: "I'll look up how to ship a parcel", "I'll check rates/schedules", "I'll prepare a draft reply"), use `[[WEB_SEARCH]]` / `[[WEB_FETCH]]` if needed and save a concise, practical answer or draft in the Obsidian Vault (`[[MEMORY_SAVE]]`) or attach it to the task's `details` in `[[TASK_LEDGER]]`.
            """
        } else {
            autoPrepareRule = "- Do NOT run autonomous research; only record commitments and memory updates."
        }

        let nudgeRule: String
        if !canNudgeOwner {
            if hasUrgentBypass {
                nudgeRule = """
                NOTIFICATION POLICY: SILENT MODE (quiet hours or nudge cooldown active) — WITH URGENT DIRECTIVE BYPASS.
                - ONLY break silence if an active directive with `bypass_silent_mode=true` has a genuine, fresh, UNREAD critical match right now (and is not in cooldown).
                - Otherwise end your turn with ONLY `[[NO_ACTION]][[/NO_ACTION]]`.
                """
            } else {
                nudgeRule = """
                NOTIFICATION POLICY: SILENT MODE (quiet hours or nudge cooldown active).
                - End your turn with ONLY `[[NO_ACTION]][[/NO_ACTION]]` — do NOT send a Telegram message to the owner right now.
                """
            }
        } else {
            switch trigger {
            case .passiveHarvest, .primaryTelegramEvent:
                nudgeRule = """
                NOTIFICATION POLICY: SILENT BY DEFAULT.
                - If nothing is urgent, overdue, forgotten, or matched by an active watch directive, end with ONLY `[[NO_ACTION]][[/NO_ACTION]]` so you do not spam the owner.
                - NEVER nudge about a task before its due time (`dueAt`) or that was just created.
                - Check `loop_list` before nudging about an open task: if an active scheduled reminder (`one_shot`, `daily`, or `on_wake_up`) is linked to that task, stay silent and let the scheduled loop deliver it.
                - Do NOT repeat a reminder about the same overdue task if it was already reminded recently (within the last ~3 hours) and nothing new changed.
                - ONLY send a short, helpful Telegram message if:
                  (a) an active Custom Owner Watch Directive matched a fresh event (respecting `only_if_unread` — do NOT alert if the owner already read it!), OR
                  (b) the owner has a genuinely urgent unread DM question or a due/overdue commitment with no pending scheduled reminder linked to it.
                """
            case .morningWakeUp:
                nudgeRule = """
                NOTIFICATION POLICY: MORNING WAKE-UP BRIEFING (owner just came online for the day).
                - Give ONE crisp, warm morning briefing in the owner's language covering: any triggered watch directives, today's key commitments/deadlines from Task Ledger (both `my_promise` and `waiting_on_other`), and important unread overnight DM items.
                - Keep it scannable (bullet points, no filler). If there is genuinely nothing to report, end with `[[NO_ACTION]][[/NO_ACTION]]`.
                """
            case .returnedOnlineCatchUp:
                nudgeRule = """
                NOTIFICATION POLICY: OWNER JUST CAME BACK ONLINE.
                - Review active watch directives, open commitments, and unread recent DMs.
                - NEVER nudge about future tasks before their due time (`dueAt`), or tasks linked to an active future scheduled reminder in `loop_list`, or an overdue task that was already reminded in the last ~3 hours with no new change.
                - If there is something genuinely helpful (a missed urgent channel/chat alert, a forgotten overdue promise not recently reminded, or an unanswered important DM), send ONE crisp, friendly catch-up message in the owner's language.
                - If nothing needs attention, end with ONLY `[[NO_ACTION]][[/NO_ACTION]]`.
                """
            case .dueCommitmentCheck:
                nudgeRule = """
                NOTIFICATION POLICY: DUE / FORGOTTEN COMMITMENT FOLLOW-UP.
                - Focus ONLY on due or overdue commitments in the Task Ledger (both `my_promise` and `waiting_on_other` follow-ups) and any urgent watch directives.
                - Check `loop_list` first: if an active scheduled reminder is linked to the task for a future time, stay silent. Do not re-nudge a task already reminded within the last ~3 hours unless new evidence arrived.
                - Send ONE concise, actionable nudge in the owner's language, or `[[NO_ACTION]][[/NO_ACTION]]` if already resolved or already covered.
                """
            case .manualScan:
                nudgeRule = """
                NOTIFICATION POLICY: MANUAL SCAN REQUESTED BY OWNER.
                - Summarize concisely in the owner's language what you checked and harvested (active directives evaluated, new commitments, auto-closed tasks, waiting-on items, memory/profile updates, or prepared items), or state in one line that everything is up to date.
                """
            }
        }

        let dryRunHeader = isDryRun
            ? "\n[DRY-RUN TEST MODE — DO NOT SEND ANY REAL ALERT OR MUTATE WATERMARKS]\nEvaluate the directive(s) above against live data and output a crisp diagnostic verdict: which chats/sources were checked, which were skipped due to `[all read]` or watermarks/recency, and whether a real alert WOULD have fired.\n"
            : ""

        let sleepWakeHeader: String = {
            guard let gap = wakeFromSleepGapSeconds, gap >= 60 else { return "" }
            let mins = Int(gap / 60)
            return "\n[WAKE_FROM_SLEEP] macOS just woke up after ~\(mins) minutes of sleep. Evaluate what is STILL relevant right now vs what already expired while asleep — never fire stale alerts for old passed events.\n"
        }()

        let voiceRule = isReadOnlyBackground
            ? "- **Voice & Video Notes**: Voice transcription is DISABLED in background scans. NEVER call `primary_tg(action: \"transcribe_voice\", ...)` and NEVER pass `transcribe_voice: true` on `read`/`read_batch` — always read text messages with `transcribe_voice: false`."
            : "- When an important DM contains a `[voice ...]` or `[video_note ...]` message whose content matters for context or commitments, call `primary_tg(action: \"transcribe_voice\", chat: \"...\", message_id: ...)` (or pass `\"transcribe_voice\": true` on `read`) to transcribe it locally via Parakeet/MLX STT."

        let storageSteps = isReadOnlyBackground
            ? """
            3. CLOSED-LOOP VERIFICATION (READ-ONLY): Check existing open Task Ledger items (via `task_ledger(action: "list")`) against recent DMs and `loop_list`. If the owner already fulfilled a commitment or an active scheduled loop already covers it, stay silent — do NOT call `task_ledger` with `create`/`complete`/`update`, `memory_save`, or `user_profile_update` during a background scan.
            \(autoPrepareRule)
            """
            : """
            3. CLOSED-LOOP AUTO-CLOSE: Check existing open Task Ledger items against recent DMs. If the owner already fulfilled a commitment or the counterparty confirmed receipt (e.g. "thanks, got it!"), IMMEDIATELY close that task via `[[TASK_LEDGER]] {"action": "complete", "id": "<task-id>", "details": "Auto-closed: confirmed in DM"}` so the owner is never reminded about already-finished items!
            4. Store each new discovery in the RIGHT place:
               - Owner's promises & deadlines -> `[[TASK_LEDGER]]` (`action: "create"`, `direction: "owner_commitment"`, `counterparty: "Name (@handle)"`, never duplicate existing open items).
               - Things OTHERS promised the owner (waiting on reply/deliverable) -> `[[TASK_LEDGER]]` (`action: "create"`, `direction: "waiting_on_other"`, `counterparty: "Name (@handle)"`, `due_in_hours: 48`).
               - Durable owner traits, communication style, rhythms, preferences -> `[[USER_PROFILE_UPDATE]]` (`USER.md`).
               - Structured facts about people, projects, agreements, or events -> `[[MEMORY_SAVE]]` (Obsidian Vault: one entity = one card. `memory_search` first and append to the existing card by its EXACT title. Folders: `People`, `Projects/<ProjectName>`, `Events` (temporary + expires_at), `Preferences`, `Media`; link related cards with `[[wikilinks]]`; never invent new top-level folders; never write USER.md via memory_save).
            \(autoPrepareRule)
            """

        return """
        [BUILT-IN PROACTIVE COMPANION CYCLE: \(trigger.displayName)]
        Owner presence on Mac: \(presence.displayName).
        \(dryRunHeader)\(sleepWakeHeader)\(eventBlock)
        Your role is the owner's proactive Chief of Staff & Personal Manager — you execute every Custom Watch Directive the owner asked for, catch what they missed or haven't read yet, verify whether commitments were already fulfilled, and only notify the owner when something genuinely needs their attention.

        SOURCES TO INSPECT:
        \(sourcesList)
        \(directivesBlock)
        \(existingTasksBlock)

        READ-STATE AWARENESS RULE (CRITICAL — ZERO FALSE ALARMS & IMPORTANCE NUANCE):
        - `primary_tg` dialogs show `[all read]` vs `[unread: N]`, and messages show `[READ]` vs `[UNREAD]`, inline phone calls (`[outgoing voice call · completed · 5m 12s]`, `[incoming voice call · missed]`), and message reactions (`[reactions: 👍 (you)]`).
        - Before nudging about a promised phone call, ALWAYS check inline call entries or `primary_tg(action: "calls", chat: "...")` to confirm whether the owner already called and spoke!
        \(voiceRule)
        - **News & Channels (`only_if_unread=true`)**: If the owner already read a channel (`[all read]` / `[READ]`), they already know — stay silent!
        - **DM Commitments & Deadlines**: Reading a DM does NOT always mean the owner replied (people often glance at a chat or clear badges in the morning). For important DMs or open Task Ledger promises, check whether the last message is incoming (`is_outgoing=false`) AND unanswered (and has no acknowledging `(you)` reaction or completed call) — a missed deadline or direct question can still merit a gentle nudge even if `[READ]`.

        WHAT TO DO:
        1. Evaluate every Custom Owner Watch Directive listed above (if any), using the allowed sources, target chats, and read-state rules.
        2. Inspect recent messages/events ONLY from the allowed sources and chat types above. Strictly respect chat types (`[DM]` vs `[GROUP]` vs `[CHANNEL]`): ignore casual group banter and broadcast channels unless explicitly targeted by a directive or enabled in `chat_types`.
        \(storageSteps)
        5. NEVER use `[[HOST_EXEC]]` during a passive companion scan.

        \(nudgeRule)
        """
    }

    // MARK: - Persistence

    private static func loadFromDisk(url: URL) -> ProactiveCompanionState {
        guard let data = try? Data(contentsOf: url) else { return ProactiveCompanionState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ProactiveCompanionState.self, from: data)) ?? ProactiveCompanionState()
    }

    private func persistLocked() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: storageURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
    }
}
