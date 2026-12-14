import Foundation

// MARK: - Proactive Loop Schedule & Action Mode

public enum ProactiveLoopSchedule: Codable, Equatable, Sendable {
    case oneShot(fireAt: Date)
    case interval(seconds: Int)
    /// Daily schedule at local `hour` (0...23) and `minute` (0...59).
    /// Optional `weekdays` uses Calendar weekday numbering: 1 = Sunday ... 7 = Saturday. `nil` or empty = every day.
    case daily(hour: Int, minute: Int, weekdays: [Int]?)
    /// Event-driven trigger fired immediately by an incoming local HTTP POST `/webhooks/<slug>`.
    case webhook(slug: String)
    /// Event-driven trigger fired once per local day when the owner first comes online (Telegram or Mac) at or after `afterHour` (0...23).
    case onFirstOnline(afterHour: Int)

    public var summary: String {
        switch self {
        case .oneShot(let fireAt):
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            return "once at \(formatter.string(from: fireAt))"
        case .interval(let seconds):
            if seconds % 3600 == 0 {
                let hrs = seconds / 3600
                return hrs == 1 ? "every 1 hour" : "every \(hrs) hours"
            } else if seconds % 60 == 0 {
                let mins = seconds / 60
                return mins == 1 ? "every 1 min" : "every \(mins) mins"
            }
            return "every \(seconds)s"
        case .daily(let hour, let minute, let weekdays):
            let hh = String(format: "%02d", hour)
            let mm = String(format: "%02d", minute)
            if let weekdays, !weekdays.isEmpty, weekdays.count < 7 {
                let names = weekdays.sorted().compactMap { Self.weekdayShortName($0) }.joined(separator: ",")
                return "at \(hh):\(mm) (\(names))"
            }
            return "daily at \(hh):\(mm)"
        case .webhook(let slug):
            return "webhook /webhooks/\(slug)"
        case .onFirstOnline(let afterHour):
            return String(format: "first online after %02d:00", afterHour)
        }
    }

    private static func weekdayShortName(_ weekday: Int) -> String? {
        switch weekday {
        case 1: "Sun"
        case 2: "Mon"
        case 3: "Tue"
        case 4: "Wed"
        case 5: "Thu"
        case 6: "Fri"
        case 7: "Sat"
        default: nil
        }
    }
}

public enum ProactiveLoopActionMode: String, Codable, CaseIterable, Sendable {
    /// Wakes the owner's agent loop with full tools (Mail/Calendar/Notes/Mac/VM/Primary TG).
    case agentTurn = "agent_turn"
    /// Sends a direct Telegram reminder message without consuming LLM tokens.
    case simpleReminder = "simple_reminder"

    public var displayName: String {
        switch self {
        case .agentTurn: "Agent Task"
        case .simpleReminder: "Reminder"
        }
    }
}

// MARK: - Proactive Loop Model

public struct ProactiveLoop: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var prompt: String
    public var schedule: ProactiveLoopSchedule
    public var actionMode: ProactiveLoopActionMode
    public var enabled: Bool
    public var ownerChatID: String
    public var ledgerTaskID: String? = nil
    public var respectQuietHours: Bool
    public var allowCallEscalation: Bool
    public var maxRuns: Int?
    public var runCount: Int
    public let createdAt: Date
    public var lastRunAt: Date?
    public var nextRunAt: Date?
    /// Earliest timestamp when an event-driven loop (such as `on_first_online` / `on_wake_up`) is allowed to fire.
    /// Prevents a wake-up plan created in the evening from firing immediately during the same session.
    public var notBefore: Date?
    public var pendingBody: String?
    public var attemptID: String?
    public var deliveryStarted: Bool?

    public func deliveryText(_ text: String, now: Date) -> String {
        guard case .oneShot(let due) = schedule, now.timeIntervalSince(due) >= 60 else { return text }
        return "Overdue · \(name) · originally due \(due.formatted(date: .abbreviated, time: .shortened))\n\n" + text
    }

    public var lastStatus: String?
    public var lastError: String?
    /// Optional lightweight shell command run before waking the LLM (No-Agent Pre-Check).
    /// If non-empty stdout + exit 0, the output is passed to the LLM; otherwise the run is skipped at zero token cost.
    public var preCheckCommand: String?
    /// Optional per-loop secret token for authenticating incoming `/webhooks/<slug>` requests.
    public var webhookSecret: String?

    public init(
        id: String = "loop-\(String(UUID().uuidString.prefix(8)).lowercased())",
        name: String,
        prompt: String,
        schedule: ProactiveLoopSchedule,
        actionMode: ProactiveLoopActionMode = .agentTurn,
        enabled: Bool = true,
        ownerChatID: String,
        respectQuietHours: Bool = true,
        allowCallEscalation: Bool = false,
        maxRuns: Int? = nil,
        runCount: Int = 0,
        createdAt: Date = Date(),
        lastRunAt: Date? = nil,
        nextRunAt: Date? = nil,
        notBefore: Date? = nil,
        lastStatus: String? = nil,
        lastError: String? = nil,
        preCheckCommand: String? = nil,
        webhookSecret: String? = nil
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.actionMode = actionMode
        self.enabled = enabled
        self.ownerChatID = ownerChatID
        self.respectQuietHours = respectQuietHours
        self.allowCallEscalation = allowCallEscalation
        self.maxRuns = maxRuns
        self.runCount = runCount
        self.createdAt = createdAt
        self.lastRunAt = lastRunAt
        self.nextRunAt = nextRunAt
        self.notBefore = notBefore
        self.lastStatus = lastStatus
        self.lastError = lastError
        self.preCheckCommand = preCheckCommand
        self.webhookSecret = webhookSecret
    }

    /// Computes the next fire date strictly after `reference` (or at `fireAt` for one-shot).
    public func computeNextRun(after reference: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        if let maxRuns, runCount >= maxRuns { return nil }

        switch schedule {
        case .oneShot(let fireAt):
            return runCount == 0 ? fireAt : nil

        case .interval(let rawSeconds):
            let clamped = max(60, rawSeconds)
            return reference.addingTimeInterval(TimeInterval(clamped))

        case .daily(let rawHour, let rawMinute, let rawWeekdays):
            let hour = min(max(rawHour, 0), 23)
            let minute = min(max(rawMinute, 0), 59)
            let allowedWeekdays: Set<Int>? = {
                guard let rawWeekdays else { return nil }
                let filtered = Set(rawWeekdays.filter { (1...7).contains($0) })
                return filtered.isEmpty ? nil : filtered
            }()

            // Search up to 8 days ahead in local calendar
            let startOfDay = calendar.startOfDay(for: reference)
            for dayOffset in 0...8 {
                guard let candidateDay = calendar.date(byAdding: .day, value: dayOffset, to: startOfDay) else { continue }
                if let allowedWeekdays {
                    let weekday = calendar.component(.weekday, from: candidateDay)
                    if !allowedWeekdays.contains(weekday) { continue }
                }
                var comps = calendar.dateComponents([.year, .month, .day], from: candidateDay)
                comps.hour = hour
                comps.minute = minute
                comps.second = 0
                if let candidateDate = calendar.date(from: comps), candidateDate > reference {
                    return candidateDate
                }
            }
            return nil

        case .webhook, .onFirstOnline:
            // Event-driven triggers do not fire on a timer schedule
            return nil
        }
    }
}

// MARK: - Agent Tool Payload Parsing

public struct ProactiveLoopCreateRequest: Equatable, Sendable {
    public let name: String
    public let prompt: String
    public let schedule: ProactiveLoopSchedule
    public let actionMode: ProactiveLoopActionMode
    public let respectQuietHours: Bool
    public let allowCallEscalation: Bool
    public let maxRuns: Int?
    public let notBefore: Date?
    public let preCheckCommand: String?
    public let webhookSecret: String?

    public init(
        name: String,
        prompt: String,
        schedule: ProactiveLoopSchedule,
        actionMode: ProactiveLoopActionMode = .agentTurn,
        respectQuietHours: Bool = true,
        allowCallEscalation: Bool = false,
        maxRuns: Int? = nil,
        notBefore: Date? = nil,
        preCheckCommand: String? = nil,
        webhookSecret: String? = nil
    ) {
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.actionMode = actionMode
        self.respectQuietHours = respectQuietHours
        self.allowCallEscalation = allowCallEscalation
        self.maxRuns = maxRuns
        self.notBefore = notBefore
        self.preCheckCommand = preCheckCommand
        self.webhookSecret = webhookSecret
    }

    public static func sanitizeWebhookSlug(_ raw: String) -> String {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = lowered.map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_") {
                return ch
            }
            return "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return String(collapsed.prefix(64))
    }

    public static func parse(
        from rawBlock: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        defaultWakeAfterHour: Int? = nil
    ) -> Result<ProactiveLoopCreateRequest, ProactiveLoopParseError> {
        let cleaned = stripMarkdownCodeFences(rawBlock)
        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalidJSON)
        }

        let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prompt = (json["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty, !prompt.isEmpty else {
            return .failure(.missingFields("Both 'name' and 'prompt' are required."))
        }

        let scheduleType = ((json["schedule_type"] as? String) ?? (json["type"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let schedule: ProactiveLoopSchedule
        var isOneShotWakePlan = false
        switch scheduleType {
        case "one_shot", "oneshot", "once", "timer", "reminder":
            if let delaySeconds = intValue(json["delay_seconds"] ?? json["in_seconds"]), delaySeconds > 0 {
                schedule = .oneShot(fireAt: now.addingTimeInterval(TimeInterval(delaySeconds)))
            } else if let delayMinutes = intValue(json["delay_minutes"] ?? json["in_minutes"]), delayMinutes > 0 {
                schedule = .oneShot(fireAt: now.addingTimeInterval(TimeInterval(delayMinutes * 60)))
            } else if let fireAtStr = json["fire_at"] as? String, let parsedDate = parseISO8601(fireAtStr) {
                schedule = .oneShot(fireAt: parsedDate)
            } else {
                return .failure(.invalidSchedule("one_shot requires 'delay_seconds', 'delay_minutes', or ISO-8601 'fire_at'."))
            }

        case "interval", "every", "recurring", "loop":
            let seconds: Int?
            if let s = intValue(json["interval_seconds"]) {
                seconds = s
            } else if let m = intValue(json["interval_minutes"]) {
                seconds = m * 60
            } else if let h = intValue(json["interval_hours"]) {
                seconds = h * 3600
            } else {
                seconds = nil
            }
            guard let seconds, seconds >= 60 else {
                return .failure(.invalidSchedule("interval requires 'interval_seconds' >= 60 (or 'interval_minutes' >= 1)."))
            }
            schedule = .interval(seconds: seconds)

        case "daily", "cron":
            guard let hour = intValue(json["hour"]), (0...23).contains(hour) else {
                return .failure(.invalidSchedule("daily requires 'hour' between 0 and 23."))
            }
            let minute = intValue(json["minute"]) ?? 0
            guard (0...59).contains(minute) else {
                return .failure(.invalidSchedule("daily requires 'minute' between 0 and 59."))
            }
            let weekdays: [Int]?
            if let rawDays = json["weekdays"] as? [Any] {
                let parsed = rawDays.compactMap { intValue($0) }.filter { (1...7).contains($0) }
                weekdays = parsed.isEmpty ? nil : parsed
            } else {
                weekdays = nil
            }
            schedule = .daily(hour: hour, minute: minute, weekdays: weekdays)

        case "webhook", "event", "trigger":
            let rawSlug = ((json["webhook_slug"] as? String) ?? (json["slug"] as? String) ?? (json["event"] as? String) ?? name)
            let slug = sanitizeWebhookSlug(rawSlug)
            guard !slug.isEmpty else {
                return .failure(.invalidSchedule("webhook requires a valid 'webhook_slug' or 'slug'."))
            }
            schedule = .webhook(slug: slug)

        case "on_wake_up", "on_next_wake_up", "when_awake", "wake_up", "wakeup":
            isOneShotWakePlan = true
            let fallbackAfter = defaultWakeAfterHour ?? 5
            let afterHour = intValue(json["after_hour"] ?? json["hour"]) ?? fallbackAfter
            guard (0...23).contains(afterHour) else {
                return .failure(.invalidSchedule("on_wake_up requires 'after_hour' between 0 and 23."))
            }
            schedule = .onFirstOnline(afterHour: afterHour)

        case "on_first_online", "first_online":
            let fallbackAfter = defaultWakeAfterHour ?? 7
            let afterHour = intValue(json["after_hour"] ?? json["hour"]) ?? fallbackAfter
            guard (0...23).contains(afterHour) else {
                return .failure(.invalidSchedule("on_first_online requires 'after_hour' between 0 and 23."))
            }
            schedule = .onFirstOnline(afterHour: afterHour)

        default:
            return .failure(.invalidSchedule("Unsupported schedule_type '\(scheduleType)'. Use 'one_shot', 'interval', 'daily', 'webhook', 'on_wake_up', or 'on_first_online'."))
        }

        let rawMode = (json["action_mode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "agent_turn"
        let actionMode = ProactiveLoopActionMode(rawValue: rawMode) ?? .agentTurn
        let explicitQuiet = json["respect_quiet_hours"] as? Bool
        let respectQuietHours = explicitQuiet ?? (isOneShotWakePlan ? false : true)
        let allowCallEscalation = (json["allow_call_escalation"] as? Bool) ?? false
        let explicitMaxRuns = intValue(json["max_runs"]).flatMap { $0 > 0 ? $0 : nil }
        let maxRuns = explicitMaxRuns ?? (isOneShotWakePlan ? 1 : nil)
        let explicitNotBefore = (json["not_before"] as? String).flatMap(parseISO8601)
        let notBefore: Date? = {
            if let explicitNotBefore { return explicitNotBefore }
            guard case .onFirstOnline(let afterHour) = schedule else { return nil }
            if isOneShotWakePlan || maxRuns == 1 {
                return nextWakeNotBefore(afterHour: afterHour, now: now, calendar: calendar)
            }
            return nil
        }()
        let rawPreCheck = ((json["pre_check_command"] as? String) ?? (json["precheck_command"] as? String) ?? (json["no_agent_command"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let preCheckCommand = rawPreCheck?.isEmpty == false ? String(rawPreCheck!.prefix(500)) : nil
        let rawSecret = (json["webhook_secret"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let webhookSecret = rawSecret?.isEmpty == false ? String(rawSecret!.prefix(200)) : nil

        return .success(ProactiveLoopCreateRequest(
            name: String(name.prefix(80)),
            prompt: String(prompt.prefix(2000)),
            schedule: schedule,
            actionMode: actionMode,
            respectQuietHours: respectQuietHours,
            allowCallEscalation: allowCallEscalation,
            maxRuns: maxRuns,
            notBefore: notBefore,
            preCheckCommand: preCheckCommand,
            webhookSecret: webhookSecret
        ))
    }

    /// Computes the earliest date a wake-up plan created at `now` may fire:
    /// if `now` is already at or past `afterHour`, defers to tomorrow at `afterHour:00` so it never misfires in the same session;
    /// if `now` is before `afterHour` (e.g. 01:30 AM before bed), defers to today at `afterHour:00` so nocturnal checks don't trigger it.
    public static func nextWakeNotBefore(afterHour: Int, now: Date, calendar: Calendar = .current) -> Date {
        let clamped = min(max(afterHour, 0), 23)
        let currentHour = calendar.component(.hour, from: now)
        let dayOffset = currentHour >= clamped ? 1 : 0
        let baseDay = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: clamped, minute: 0, second: 0, of: baseDay) ?? now
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd HH:mm"
        if let d = local.date(from: trimmed) { return d }
        local.dateFormat = "yyyy-MM-dd'T'HH:mm"
        if let d = local.date(from: trimmed) { return d }
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return local.date(from: trimmed)
    }

    private static func stripMarkdownCodeFences(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let nl = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: nl)...])
            }
            if text.hasSuffix("```") {
                text = String(text.dropLast(3))
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum ProactiveLoopParseError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSON
    case missingFields(String)
    case invalidSchedule(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "Invalid JSON payload."
        case .missingFields(let detail):
            return detail
        case .invalidSchedule(let detail):
            return detail
        }
    }
}
