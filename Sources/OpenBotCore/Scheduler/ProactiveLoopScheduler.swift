import Foundation

public enum ProactiveLoopSchedulerError: Error, LocalizedError, Sendable {
    case maxActiveLoopsReached(Int)
    case loopNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .maxActiveLoopsReached(let maxCount):
            return "Maximum active loops limit reached (\(maxCount)). Delete or pause an existing loop first."
        case .loopNotFound(let id):
            return "Loop '\(id)' not found."
        }
    }
}

/// Manages persistent proactive loops, timers, and scheduled background tasks for the owner.
/// Stored in `~/Library/Application Support/OpenBot/proactive_loops.json`.
public final class ProactiveLoopScheduler: @unchecked Sendable {
    public static let minIntervalSeconds = 60
    public static let maxActiveLoops = 50
    public static let maxDailyRuns = 200
    public static let maxConcurrentRuns = 4

    public let storageURL: URL
    private let lock = NSLock()
    private var loops: [ProactiveLoop] = []
    private var inFlightIDs: Set<String> = []
    private var dailyRunDayKey: String = GuestDailyUsage.currentUTCDayKey()
    private var dailyRunCount: Int = 0

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("proactive_loops.json")
        }
        self.loops = loadFromDisk()
        for i in loops.indices where loops[i].attemptID != nil && loops[i].enabled {
            let local = loops[i].ownerChatID == "app-direct-chat"
            if loops[i].deliveryStarted == true && !local ||
                loops[i].pendingBody == nil && loops[i].actionMode == .agentTurn {
                loops[i].enabled = false
                loops[i].lastStatus = "Interrupted · review before resuming"
            }
        }
    }

    // MARK: - CRUD

    public func allLoops(includeDisabled: Bool = true) -> [ProactiveLoop] {
        lock.lock()
        defer { lock.unlock() }
        let filtered = includeDisabled ? loops : loops.filter(\.enabled)
        return filtered.sorted { lhs, rhs in
            if lhs.enabled != rhs.enabled { return lhs.enabled && !rhs.enabled }
            return (lhs.nextRunAt ?? .distantFuture) < (rhs.nextRunAt ?? .distantFuture)
        }
    }

    public func loop(withID id: String) -> ProactiveLoop? {
        lock.lock()
        defer { lock.unlock() }
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return loops.first { $0.id.lowercased() == needle }
    }

    @discardableResult
    public func createLoop(
        from request: ProactiveLoopCreateRequest,
        ownerChatID: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> ProactiveLoop {
        lock.lock()
        defer { lock.unlock() }

        let activeCount = loops.filter(\.enabled).count
        guard activeCount < Self.maxActiveLoops else {
            throw ProactiveLoopSchedulerError.maxActiveLoopsReached(Self.maxActiveLoops)
        }

        var normalizedSchedule = request.schedule
        if case .interval(let secs) = normalizedSchedule, secs < Self.minIntervalSeconds {
            normalizedSchedule = .interval(seconds: Self.minIntervalSeconds)
        }

        var loop = ProactiveLoop(
            name: request.name,
            prompt: request.prompt,
            schedule: normalizedSchedule,
            actionMode: request.actionMode,
            enabled: true,
            ownerChatID: ownerChatID,
            respectQuietHours: request.respectQuietHours,
            allowCallEscalation: request.allowCallEscalation,
            maxRuns: request.maxRuns,
            createdAt: now,
            notBefore: request.notBefore,
            preCheckCommand: request.preCheckCommand,
            webhookSecret: request.webhookSecret
        )
        loop.nextRunAt = loop.computeNextRun(after: now, calendar: calendar)
        try writeLocked(loops + [loop])
        loops.append(loop)
        return loop
    }

    @discardableResult
    public func setEnabled(id: String, enabled: Bool, now: Date = Date(), calendar: Calendar = .current) throws -> ProactiveLoop {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = loops.firstIndex(where: { $0.id.lowercased() == needle }) else {
            throw ProactiveLoopSchedulerError.loopNotFound(id)
        }
        if enabled && !loops[idx].enabled {
            let activeCount = loops.filter(\.enabled).count
            guard activeCount < Self.maxActiveLoops else {
                throw ProactiveLoopSchedulerError.maxActiveLoopsReached(Self.maxActiveLoops)
            }
        }
        var updated = loops[idx]
        updated.enabled = enabled
        if enabled { updated.nextRunAt = updated.computeNextRun(after: now, calendar: calendar) }
        return try replaceLocked(at: idx, with: updated)
    }

    @discardableResult
    public func updateLoop(
        id: String,
        name: String? = nil,
        prompt: String? = nil,
        schedule: ProactiveLoopSchedule? = nil,
        actionMode: ProactiveLoopActionMode? = nil,
        enabled: Bool? = nil,
        respectQuietHours: Bool? = nil,
        allowCallEscalation: Bool? = nil,
        preCheckCommand: String?? = nil,
        ledgerTaskID: String? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> ProactiveLoop {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = loops.firstIndex(where: { $0.id.lowercased() == needle }) else {
            throw ProactiveLoopSchedulerError.loopNotFound(id)
        }

        var updated = loops[idx]
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        }
        if let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ledgerTaskID { updated.ledgerTaskID = ledgerTaskID }
        if var newSchedule = schedule {
            if case .interval(let secs) = newSchedule, secs < Self.minIntervalSeconds {
                newSchedule = .interval(seconds: Self.minIntervalSeconds)
            }
            updated.schedule = newSchedule
            updated.nextRunAt = updated.computeNextRun(after: now, calendar: calendar)
        }
        if let actionMode {
            updated.actionMode = actionMode
        }
        if updated.prompt != loops[idx].prompt || updated.schedule != loops[idx].schedule
            || updated.actionMode != loops[idx].actionMode {
            updated.attemptID = nil
            updated.pendingBody = nil
            updated.deliveryStarted = nil
        }
        if let enabled {
            if enabled && !updated.enabled {
                let activeCount = loops.filter(\.enabled).count
                guard activeCount < Self.maxActiveLoops else {
                    throw ProactiveLoopSchedulerError.maxActiveLoopsReached(Self.maxActiveLoops)
                }
            }
            updated.enabled = enabled
            if enabled {
                updated.nextRunAt = updated.computeNextRun(after: now, calendar: calendar)
            }
        }
        if let respectQuietHours {
            updated.respectQuietHours = respectQuietHours
        }
        if let allowCallEscalation {
            updated.allowCallEscalation = allowCallEscalation
        }
        if let preCheckCommand {
            let trimmed = preCheckCommand?.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.preCheckCommand = (trimmed?.isEmpty == false) ? trimmed : nil
        }

        return try replaceLocked(at: idx, with: updated)
    }

    private func replaceLocked(at index: Int, with loop: ProactiveLoop) throws -> ProactiveLoop {
        var next = loops
        next[index] = loop
        try writeLocked(next)
        loops = next
        return loop
    }

    @discardableResult
    public func deleteLoop(id: String) throws -> ProactiveLoop {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = loops.firstIndex(where: { $0.id.lowercased() == needle }) else {
            throw ProactiveLoopSchedulerError.loopNotFound(id)
        }
        var next = loops
        let removed = next.remove(at: idx)
        try writeLocked(next)
        loops = next
        inFlightIDs.remove(removed.id)
        return removed
    }

    @discardableResult
    public func clearDisabledLoops() -> Int {
        lock.lock()
        defer { lock.unlock() }

        let before = loops.count
        loops.removeAll { !$0.enabled }
        let removed = before - loops.count
        if removed > 0 {
            persistLocked()
        }
        return removed
    }

    /// Emergency kill switch: immediately pauses ALL active proactive loops.
    @discardableResult
    public func pauseAllLoops() -> Int {
        lock.lock()
        defer { lock.unlock() }
        var paused = 0
        for idx in loops.indices where loops[idx].enabled {
            loops[idx].enabled = false
            loops[idx].lastStatus = "Paused by kill switch"
            paused += 1
        }
        if paused > 0 {
            persistLocked()
        }
        return paused
    }

    /// Sleep/Wake recovery: coalesces overdue interval loops after a macOS sleep gap so waking up
    /// does not trigger a storm of duplicate runs. Staggers overdue interval loops smoothly instead.
    @discardableResult
    public func coalesceOverdueAfterWake(
        now: Date = Date(),
        staggerSeconds: TimeInterval = 45,
        calendar: Calendar = .current
    ) -> Int {
        lock.lock()
        defer { lock.unlock() }

        var coalesced = 0
        var offset: TimeInterval = staggerSeconds
        for idx in loops.indices where loops[idx].enabled {
            guard let nextRun = loops[idx].nextRunAt, nextRun < now else { continue }
            switch loops[idx].schedule {
            case .interval:
                // Reschedule smoothly after wake instead of firing all missed intervals at once
                loops[idx].nextRunAt = now.addingTimeInterval(offset)
                loops[idx].lastStatus = "Coalesced after macOS wake"
                offset += staggerSeconds
                coalesced += 1
            case .daily, .oneShot, .webhook, .onFirstOnline:
                break
            }
        }
        if coalesced > 0 {
            persistLocked()
        }
        return coalesced
    }

    // MARK: - Due Evaluation & Execution Tracking

    /// Returns loops that are currently due to fire, atomically marking them in-flight to prevent overlap.
    /// Enforces:
    /// 1) Numeric owner ID match (`verifiedOwnerID`) on `loop.ownerChatID` before firing.
    /// 2) Global concurrency cap (`maxConcurrentRuns`) and global daily run cap (`maxDailyRuns`).
    /// 3) Quiet hours deferral.
    public func claimDueLoops(
        localOnly: Bool = false,
        now: Date = Date(),
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        verifiedOwnerID: Int64? = nil,
        calendar: Calendar = .current
    ) -> [ProactiveLoop] {
        lock.lock()
        defer { lock.unlock() }

        let today = GuestDailyUsage.currentUTCDayKey(for: now)
        if dailyRunDayKey != today {
            dailyRunDayKey = today
            dailyRunCount = 0
        }

        let currentHour = calendar.component(.hour, from: now)
        let isQuietNow = quietHours.isQuiet(atHour: currentHour)
        var due: [ProactiveLoop] = []
        var mutated = false

        for idx in loops.indices {
            guard inFlightIDs.count < Self.maxConcurrentRuns else { break }
            guard (dailyRunCount + inFlightIDs.count) < Self.maxDailyRuns else { break }
            guard loops[idx].enabled else { continue }
            guard !inFlightIDs.contains(loops[idx].id) else { continue }

            let local = loops[idx].ownerChatID == "app-direct-chat"
            if localOnly && !local { continue }
            // Webhook-driven loops only fire on incoming events, never on timer ticks
            if case .webhook = loops[idx].schedule {
                continue
            }

            // Re-verify loop target belongs strictly to the numeric owner ID
            if !local, let verifiedOwnerID, loops[idx].ownerChatID != String(verifiedOwnerID) {
                loops[idx].enabled = false
                loops[idx].lastStatus = "Disabled (ownerChatID mismatch)"
                mutated = true
                continue
            }

            guard let nextRun = loops[idx].nextRunAt else {
                loops[idx].nextRunAt = loops[idx].computeNextRun(after: now, calendar: calendar)
                mutated = true
                continue
            }
            guard nextRun <= now else { continue }

            // Check quiet hours unless critical call escalation overrides them
            let bypassQuiet = loops[idx].allowCallEscalation && quietHours.allowCriticalCalls
            if isQuietNow && loops[idx].respectQuietHours && !bypassQuiet {
                switch loops[idx].schedule {
                case .interval:
                    // Coalesce missed interval ticks and advance past now
                    loops[idx].nextRunAt = loops[idx].computeNextRun(after: now, calendar: calendar)
                case .oneShot, .daily:
                    loops[idx].nextRunAt = nextQuietHoursEnd(after: now, endHour: quietHours.endHour, calendar: calendar)
                case .webhook, .onFirstOnline:
                    break
                }
                loops[idx].lastStatus = "Deferred (quiet hours)"
                mutated = true
                continue
            }

            var claimed = loops[idx]
            claimed.attemptID = claimed.attemptID ?? UUID().uuidString
            claimed.lastStatus = claimed.pendingBody == nil ? "Running" : "Waiting for delivery"
            do { _ = try replaceLocked(at: idx, with: claimed) } catch { continue }
            inFlightIDs.insert(loops[idx].id)
            due.append(loops[idx])
        }

        if mutated {
            persistLocked()
        }
        return due
    }

    /// Claims all enabled webhook loops matching `slug` for immediate event-driven execution.
    /// Enforces owner ID verification, concurrency cap, daily run cap, and quiet hours.
    /// Claims enabled `.onFirstOnline(afterHour:)` loops once per local day when the owner is online
    /// at or after `afterHour`. Allows any open-source user to compose custom wake-up routines.
    public func claimFirstOnlineLoops(
        now: Date = Date(),
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        verifiedOwnerID: Int64? = nil,
        calendar: Calendar = .current
    ) -> [ProactiveLoop] {
        lock.lock()
        defer { lock.unlock() }

        let todayUTC = GuestDailyUsage.currentUTCDayKey(for: now)
        if dailyRunDayKey != todayUTC {
            dailyRunDayKey = todayUTC
            dailyRunCount = 0
        }

        let currentHour = calendar.component(.hour, from: now)
        let isQuietNow = quietHours.isQuiet(atHour: currentHour)
        var matched: [ProactiveLoop] = []
        var mutated = false

        for idx in loops.indices {
            guard inFlightIDs.count < Self.maxConcurrentRuns else { break }
            guard (dailyRunCount + inFlightIDs.count) < Self.maxDailyRuns else { break }
            guard loops[idx].enabled else { continue }
            guard !inFlightIDs.contains(loops[idx].id) else { continue }

            guard case .onFirstOnline(let afterHour) = loops[idx].schedule else { continue }
            if let maxRuns = loops[idx].maxRuns, loops[idx].runCount >= maxRuns {
                loops[idx].enabled = false
                mutated = true
                continue
            }
            if let notBefore = loops[idx].notBefore, now < notBefore {
                continue
            }
            guard currentHour >= afterHour else { continue }

            if let lastRun = loops[idx].lastRunAt, calendar.isDate(lastRun, inSameDayAs: now) {
                continue
            }

            if let verifiedOwnerID, loops[idx].ownerChatID != String(verifiedOwnerID) {
                loops[idx].enabled = false
                loops[idx].lastStatus = "Disabled (ownerChatID mismatch)"
                mutated = true
                continue
            }

            let bypassQuiet = loops[idx].allowCallEscalation && quietHours.allowCriticalCalls
            if isQuietNow && loops[idx].respectQuietHours && !bypassQuiet {
                continue
            }

            inFlightIDs.insert(loops[idx].id)
            loops[idx].lastStatus = "Running (first online)"
            mutated = true
            matched.append(loops[idx])
        }

        if mutated {
            persistLocked()
        }
        return matched
    }

    public func claimForWebhook(
        slug rawSlug: String,
        now: Date = Date(),
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        verifiedOwnerID: Int64? = nil,
        calendar: Calendar = .current
    ) -> [ProactiveLoop] {
        let needle = ProactiveLoopCreateRequest.sanitizeWebhookSlug(rawSlug)
        guard !needle.isEmpty else { return [] }

        lock.lock()
        defer { lock.unlock() }

        let today = GuestDailyUsage.currentUTCDayKey(for: now)
        if dailyRunDayKey != today {
            dailyRunDayKey = today
            dailyRunCount = 0
        }

        let currentHour = calendar.component(.hour, from: now)
        let isQuietNow = quietHours.isQuiet(atHour: currentHour)
        var matched: [ProactiveLoop] = []
        var mutated = false

        for idx in loops.indices {
            guard inFlightIDs.count < Self.maxConcurrentRuns else { break }
            guard (dailyRunCount + inFlightIDs.count) < Self.maxDailyRuns else { break }
            guard loops[idx].enabled else { continue }
            guard !inFlightIDs.contains(loops[idx].id) else { continue }

            guard case .webhook(let loopSlug) = loops[idx].schedule,
                  loopSlug.lowercased() == needle else {
                continue
            }

            if let verifiedOwnerID, loops[idx].ownerChatID != String(verifiedOwnerID) {
                loops[idx].enabled = false
                loops[idx].lastStatus = "Disabled (ownerChatID mismatch)"
                mutated = true
                continue
            }

            let bypassQuiet = loops[idx].allowCallEscalation && quietHours.allowCriticalCalls
            if isQuietNow && loops[idx].respectQuietHours && !bypassQuiet {
                loops[idx].lastStatus = "Webhook skipped (quiet hours)"
                mutated = true
                continue
            }

            inFlightIDs.insert(loops[idx].id)
            matched.append(loops[idx])
        }

        if mutated {
            persistLocked()
        }
        return matched
    }

    /// Claims a specific loop for immediate manual execution (`/loops run <id>`).
    public func claimForManualRun(id: String) -> ProactiveLoop? {
        lock.lock()
        defer { lock.unlock() }
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let loop = loops.first(where: { $0.id.lowercased() == needle }) else {
            return nil
        }
        guard !inFlightIDs.contains(loop.id) else { return nil }
        inFlightIDs.insert(loop.id)
        return loop
    }

    public func beginDelivery(id: String, body: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let i = loops.firstIndex(where: { $0.id == id }), inFlightIDs.contains(id) else {
            throw CancellationError()
        }
        var next = loops[i]
        guard next.enabled || next.attemptID == nil else { throw CancellationError() }
        next.pendingBody = body
        next.attemptID = next.attemptID ?? UUID().uuidString
        next.deliveryStarted = true
        next.lastStatus = "Delivering"
        _ = try replaceLocked(at: i, with: next)
    }

    /// Marks an in-flight loop execution finished, updates run counters, and schedules the next run.
    public func completeRun(
        id: String,
        succeeded: Bool,
        status: String,
        error: String? = nil,
        finishedAt: Date = Date(),
        calendar: Calendar = .current
    ) {
        lock.lock()
        defer { lock.unlock() }

        inFlightIDs.remove(id)
        let today = GuestDailyUsage.currentUTCDayKey(for: finishedAt)
        if dailyRunDayKey != today {
            dailyRunDayKey = today
            dailyRunCount = 0
        }
        dailyRunCount += 1
        guard let idx = loops.firstIndex(where: { $0.id == id }) else { return }

        loops[idx].deliveryStarted = nil
        if !succeeded, case .oneShot = loops[idx].schedule {
            loops[idx].lastStatus = status
            loops[idx].lastError = error
            loops[idx].nextRunAt = finishedAt.addingTimeInterval(300)
            if loops[idx].actionMode == .agentTurn && loops[idx].pendingBody == nil {
                loops[idx].enabled = false
            }
            persistLocked()
            return
        }
        loops[idx].attemptID = nil
        loops[idx].pendingBody = nil
        loops[idx].runCount += 1
        loops[idx].lastRunAt = finishedAt
        loops[idx].lastStatus = status
        loops[idx].lastError = succeeded ? nil : error

        // Disable one-shot or maxRuns-exhausted loops; otherwise compute next run strictly after finishedAt
        if case .oneShot = loops[idx].schedule {
            loops[idx].enabled = false
            loops[idx].nextRunAt = nil
        } else if let maxRuns = loops[idx].maxRuns, loops[idx].runCount >= maxRuns {
            loops[idx].enabled = false
            loops[idx].nextRunAt = nil
        } else if loops[idx].enabled {
            loops[idx].nextRunAt = loops[idx].computeNextRun(after: finishedAt, calendar: calendar)
        }

        persistLocked()
    }

    // MARK: - Formatting

    public func formatLoopList(includeDisabled: Bool = true) -> String {
        let items = allLoops(includeDisabled: includeDisabled)
        if items.isEmpty {
            return "No proactive loops scheduled."
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"

        return items.map { loop in
            let stateIcon = loop.enabled ? "🟢" : "⏸"
            let nextText = loop.nextRunAt.map { df.string(from: $0) } ?? (loop.schedule.summary.hasPrefix("webhook") ? "on event" : "—")
            let modeTag = loop.actionMode.displayName
            let preCheckTag = (loop.preCheckCommand?.isEmpty == false) ? " · no-agent pre-check" : ""
            return "\(stateIcon) `\(loop.id)` · **\(loop.name)** [\(modeTag)\(preCheckTag)]\n   Schedule: \(loop.schedule.summary) · Next: \(nextText) · Runs: \(loop.runCount)"
        }.joined(separator: "\n")
    }

    // MARK: - Private Helpers

    private func nextQuietHoursEnd(after now: Date, endHour: Int, calendar: Calendar) -> Date {
        let clampedEnd = ((endHour % 24) + 24) % 24
        let startOfDay = calendar.startOfDay(for: now)
        for dayOffset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: startOfDay) else { continue }
            var comps = calendar.dateComponents([.year, .month, .day], from: day)
            comps.hour = clampedEnd
            comps.minute = 0
            comps.second = 5
            if let candidate = calendar.date(from: comps), candidate > now {
                return candidate
            }
        }
        return now.addingTimeInterval(3600)
    }

    private func loadFromDisk() -> [ProactiveLoop] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([ProactiveLoop].self, from: data)
        } catch {
            return []
        }
    }

    private func persistLocked() {
        try? writeLocked(loops)
    }

    private func writeLocked(_ loops: [ProactiveLoop]) throws {
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if dir.lastPathComponent == "OpenBot" {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: storageURL.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw CocoaError(.fileWriteNoPermission)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(loops)
        try data.write(to: storageURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
    }
}
