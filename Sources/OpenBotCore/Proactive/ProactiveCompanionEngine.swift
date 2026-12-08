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
        onlineHourHistogram: [Int: Int] = [:]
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
    }

    /// Learned typical wake-up time (average of first-online-of-day samples), formatted as HH:mm.
    public var typicalWakeUpTimeFormatted: String? {
        guard !wakeUpMinutesHistory.isEmpty else { return nil }
        let avg = wakeUpMinutesHistory.reduce(0, +) / wakeUpMinutesHistory.count
        return String(format: "%02d:%02d", avg / 60, avg % 60)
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

    /// Checks whether the companion is allowed to proactively message the owner right now
    /// (respecting quiet hours, daily nudge cap, and minimum cooldown between nudges).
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

    /// Records a Telegram online/offline presence update for the owner and learns wake-up & active-hour rhythms.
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
            persistLocked()
        } else if wasOnline {
            persistLocked()
        }

        return !wasOnline && isOnline
    }

    /// Formats the learned owner presence & wake-up rhythm for injection into the agent's system prompt.
    public func formatPresenceRhythmForPrompt(macPresence: OwnerPresenceState) -> String {
        lock.lock()
        defer { lock.unlock() }
        var pieces: [String] = [
            "Mac presence: \(macPresence.displayName)",
            "Telegram presence: \(state.telegramOnline ? "Online" : "Offline")"
        ]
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

    /// Builds the structured, anti-spam prompt for a built-in Proactive Companion cycle.
    public static func buildCompanionPrompt(
        trigger: ProactiveCompanionTrigger,
        presence: OwnerPresenceState,
        openTasksSummary: String?,
        canNudgeOwner: Bool,
        config: ProactiveCompanionConfig,
        hasPrimaryTelegram: Bool,
        hasPersonalConnectors: Bool,
        dmEventContext: String? = nil
    ) -> String {
        var allowedChatTypes = ["private"]
        if config.includeGroupsInPassiveScan { allowedChatTypes.append("group") }
        if config.includeChannelsInPassiveScan { allowedChatTypes.append("channel") }
        let chatTypesJSON = allowedChatTypes.map { "\"\($0)\"" }.joined(separator: ", ")

        var sources: [String] = []
        if hasPrimaryTelegram && config.scanPrimaryTelegram {
            sources.append("Personal Telegram (`[[PRIMARY_TG]]` — strictly read-only; ALWAYS pass `\"chat_types\": [\(chatTypesJSON)]` to `dialogs` so you ONLY inspect allowed chat types! NEVER pull random group chats or channels into personal briefings unless explicitly included in `chat_types`)")
        }
        if hasPersonalConnectors && config.scanPersonalConnectors {
            sources.append("Personal Connectors (`[[CONNECTOR_QUERY]]` — upcoming calendar events, recent mail/notes)")
        }
        let sourcesList = sources.isEmpty
            ? "No external context sources connected; review existing Task Ledger and Memory Vault only."
            : sources.map { "- \($0)" }.joined(separator: "\n")

        let existingTasksBlock = (openTasksSummary?.isEmpty == false)
            ? "\nCURRENT OPEN COMMITMENTS IN TASK LEDGER (do NOT create duplicates; AUTO-CLOSE any that are now clearly fulfilled!):\n\(openTasksSummary!)"
            : "\nCURRENT OPEN COMMITMENTS IN TASK LEDGER: None."

        let eventBlock = (dmEventContext?.isEmpty == false)
            ? "\nTRIGGERING REALTIME DM EVENT:\n\(dmEventContext!)\nFocus on this specific DM first.\n"
            : ""

        let autoPrepareRule = config.autoPrepareCommitments
            ? """
            - AUTONOMOUS PREPARATION: If you discover a promise the owner made that you can genuinely help with right now (for example: "I'll look up how to ship a parcel", "I'll check rates/schedules", "I'll prepare a draft reply"), use `[[WEB_SEARCH]]` / `[[WEB_FETCH]]` if needed and save a concise, practical answer or draft in the Obsidian Vault (`[[MEMORY_SAVE]]`) or attach it to the task's `details` in `[[TASK_LEDGER]]`.
            """
            : "- Do NOT run autonomous research; only record commitments and memory updates."

        let nudgeRule: String
        if !canNudgeOwner {
            nudgeRule = """
            NOTIFICATION POLICY: SILENT MODE (quiet hours or nudge cooldown active).
            - Perform all background memory/ledger updates silently.
            - End your turn with ONLY `[[NO_ACTION]][[/NO_ACTION]]` — do NOT send a Telegram message to the owner right now.
            """
        } else {
            switch trigger {
            case .passiveHarvest, .primaryTelegramEvent:
                nudgeRule = """
                NOTIFICATION POLICY: SILENT BY DEFAULT.
                - If nothing is urgent, overdue, forgotten, or newly prepared for immediate action, end with ONLY `[[NO_ACTION]][[/NO_ACTION]]` so you do not spam the owner.
                - ONLY send a short, helpful Telegram message if:
                  (a) the owner made a promise they appear to have forgotten or a deadline is approaching soon, OR
                  (b) you proactively prepared a ready-to-use answer/draft for a recent commitment that will genuinely save them time right now.
                """
            case .morningWakeUp:
                nudgeRule = """
                NOTIFICATION POLICY: MORNING WAKE-UP BRIEFING (owner just came online for the day).
                - Give ONE crisp, warm morning briefing in the owner's language covering: today's key commitments/deadlines from Task Ledger (both `my_promise` and `waiting_on_other`), any important overnight DM items, and any prepared drafts/research.
                - Keep it scannable (bullet points, no filler). If there is genuinely nothing to report, end with `[[NO_ACTION]][[/NO_ACTION]]`.
                """
            case .returnedOnlineCatchUp:
                nudgeRule = """
                NOTIFICATION POLICY: OWNER JUST CAME BACK ONLINE.
                - Review open commitments, recent DMs, and any prepared items.
                - If there is something genuinely helpful (a forgotten promise, an approaching deadline, or a prepared result), send ONE crisp, friendly catch-up message in the owner's language.
                - If nothing needs attention, end with ONLY `[[NO_ACTION]][[/NO_ACTION]]`.
                """
            case .dueCommitmentCheck:
                nudgeRule = """
                NOTIFICATION POLICY: DUE / FORGOTTEN COMMITMENT FOLLOW-UP.
                - Focus on overdue or soon-due commitments in the Task Ledger (both `my_promise` and `waiting_on_other` follow-ups).
                - Send ONE concise, actionable nudge in the owner's language (offering concrete help or the prepared result if available), or `[[NO_ACTION]][[/NO_ACTION]]` if already resolved.
                """
            case .manualScan:
                nudgeRule = """
                NOTIFICATION POLICY: MANUAL SCAN REQUESTED BY OWNER.
                - Summarize concisely in the owner's language what you harvested (new commitments, auto-closed tasks, waiting-on items, memory/profile updates, or prepared items), or state in one line that everything is up to date.
                """
            }
        }

        return """
        [BUILT-IN PROACTIVE COMPANION CYCLE: \(trigger.displayName)]
        Owner presence on Mac: \(presence.displayName).
        \(eventBlock)
        Your role is the owner's proactive Chief of Staff & Life Companion — you complement the owner by catching what they might forget, auto-closing commitments they already fulfilled, tracking who owes them a reply, and preparing helpful follow-through ahead of time.

        SOURCES TO INSPECT:
        \(sourcesList)
        \(existingTasksBlock)

        WHAT TO DO:
        1. Inspect recent messages/events ONLY from the allowed sources and chat types above. Strictly respect chat types (`[DM]` vs `[GROUP]` vs `[CHANNEL]`): ignore casual group banter and broadcast channels unless explicitly requested.
        2. CLOSED-LOOP AUTO-CLOSE: Check existing open Task Ledger items against recent DMs. If the owner already fulfilled a commitment or the counterparty confirmed receipt (e.g. "thanks, got it!"), IMMEDIATELY close that task via `[[TASK_LEDGER]] {"action": "complete", "id": "<task-id>", "details": "Auto-closed: confirmed in DM"}` so the owner is never reminded about already-finished items!
        3. Store each new discovery in the RIGHT place:
           - Owner's promises & deadlines -> `[[TASK_LEDGER]]` (`action: "create"`, `direction: "owner_commitment"`, `counterparty: "Name (@handle)"`, never duplicate existing open items).
           - Things OTHERS promised the owner (waiting on reply/deliverable) -> `[[TASK_LEDGER]]` (`action: "create"`, `direction: "waiting_on_other"`, `counterparty: "Name (@handle)"`, `due_in_hours: 48`).
           - Durable owner traits, communication style, rhythms, preferences -> `[[USER_PROFILE_UPDATE]]` (`USER.md`).
           - Structured facts about people, projects, agreements, or events -> `[[MEMORY_SAVE]]` (Obsidian Vault folders: `People`, `Projects`, `Events`, `Preferences` with `[[wikilinks]]`).
        \(autoPrepareRule)
        4. NEVER use `[[HOST_EXEC]]` during a passive companion scan. Use only native memory, ledger, web research, Telegram, and connector tools.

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
