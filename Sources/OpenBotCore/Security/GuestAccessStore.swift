import Foundation

public struct GuestBudgetReservation: Equatable, Sendable {
    public let id: UUID
    public let senderID: Int64
    public let reservedTokens: Int
    public let reservedCostUSD: Double

    public init(id: UUID = UUID(), senderID: Int64, reservedTokens: Int, reservedCostUSD: Double) {
        self.id = id
        self.senderID = senderID
        self.reservedTokens = reservedTokens
        self.reservedCostUSD = reservedCostUSD
    }
}

/// Persists external (non-owner) Telegram users, their approval status, trust tier, and daily usage quotas.
/// Stored in `~/Library/Application Support/OpenBot/external_users.json` with `0o700` dir and `0o600` file permissions.
public final class GuestAccessStore: @unchecked Sendable {
    public let storageURL: URL
    private let lock = NSLock()
    private var records: [Int64: ExternalUserRecord] = [:]
    private var activeReservations: [UUID: GuestBudgetReservation] = [:]
    private var lastGlobalOwnerNotifiedAt: Date?

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("external_users.json")
        }
        self.records = loadFromDisk()
    }

    // MARK: - Queries

    public func allUsers() -> [ExternalUserRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records.values.sorted { lhs, rhs in
            if lhs.status != rhs.status {
                return statusSortOrder(lhs.status) < statusSortOrder(rhs.status)
            }
            return lhs.lastMessageAt > rhs.lastMessageAt
        }
    }

    public func user(id: Int64) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records[id]
    }

    public func findUser(byIdentifier raw: String) -> ExternalUserRecord? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let numericID = Int64(trimmed) {
            return user(id: numericID)
        }
        let handle = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
        guard !handle.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return records.values.first { ($0.username ?? "").lowercased() == handle }
    }

    // MARK: - Upsert & Approval Lifecycle

    @discardableResult
    public func recordIncomingContact(
        senderID: Int64,
        username: String?,
        displayName: String?,
        previewText: String,
        defaultLimits: GuestLimits = .basicDefault,
        now: Date = Date()
    ) -> ExternalUserRecord {
        lock.lock()
        defer { lock.unlock() }

        let sanitizedPreview = GuestTextSanitizer.sanitizeForOwnerDisplay(previewText, maxLength: 300)
        if var existing = records[senderID] {
            if let username, !username.isEmpty { existing.username = username }
            if let displayName, !displayName.isEmpty { existing.displayName = displayName }
            existing.lastMessageAt = now
            existing.lastPreviewText = sanitizedPreview
            existing.dailyUsage.rolloverIfNeeded(now: now)
            records[senderID] = existing
            persistLocked()
            return existing
        } else {
            let created = ExternalUserRecord(
                senderID: senderID,
                username: username,
                displayName: displayName,
                status: .pending,
                tier: .basic,
                replyMode: .assistant,
                limits: defaultLimits,
                dailyUsage: GuestDailyUsage(utcDayKey: GuestDailyUsage.currentUTCDayKey(for: now)),
                firstSeenAt: now,
                lastMessageAt: now,
                lastPreviewText: sanitizedPreview
            )
            records[senderID] = created
            persistLocked()
            return created
        }
    }

    public func canNotifyOwnerGlobally(cooldownSeconds: Int, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let last = lastGlobalOwnerNotifiedAt else { return true }
        return now.timeIntervalSince(last) >= Double(max(0, cooldownSeconds))
    }

    public func markOwnerNotified(senderID: Int64, at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        lastGlobalOwnerNotifiedAt = now
        guard var rec = records[senderID] else { return }
        rec.lastOwnerNotifiedAt = now
        records[senderID] = rec
        persistLocked()
    }

    @discardableResult
    public func approve(
        senderID: Int64,
        tier: GuestTrustTier,
        replyMode: GuestReplyMode = .assistant,
        limits: GuestLimits? = nil
    ) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.status = .approved
        rec.tier = tier
        rec.replyMode = replyMode
        rec.limits = limits ?? (tier == .trusted ? .trustedDefault : .basicDefault)
        rec.strikeCount = 0
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func setStatus(senderID: Int64, status: ExternalUserStatus) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.status = status
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func updateTier(senderID: Int64, tier: GuestTrustTier, resetLimitsToDefault: Bool = true) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.tier = tier
        if resetLimitsToDefault {
            rec.limits = (tier == .trusted ? .trustedDefault : .basicDefault)
        }
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func updateReplyMode(senderID: Int64, replyMode: GuestReplyMode) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.replyMode = replyMode
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func updateLimits(senderID: Int64, dailyBudgetUSD: Double, dailyMaxMessages: Int? = nil) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.limits.dailyBudgetUSD = max(0.0, dailyBudgetUSD)
        if let dailyMaxMessages {
            rec.limits.dailyMaxMessages = max(1, dailyMaxMessages)
        }
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func updatePersonaNote(senderID: Int64, note: String) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.customPersonaNote = GuestTextSanitizer.sanitizeSingleLine(note, maxLength: 300)
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func resetUsageAndStrikes(senderID: Int64, now: Date = Date()) -> ExternalUserRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.dailyUsage = GuestDailyUsage(utcDayKey: GuestDailyUsage.currentUTCDayKey(for: now))
        rec.strikeCount = 0
        records[senderID] = rec
        persistLocked()
        return rec
    }

    @discardableResult
    public func removeUser(senderID: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard records.removeValue(forKey: senderID) != nil else { return false }
        persistLocked()
        return true
    }

    // MARK: - Quota, Atomic Budget Reservation & Security Strike Enforcement

    /// Atomically checks BOTH per-user and global guest quotas and reserves a worst-case hold BEFORE calling the LLM.
    public func reserveBudget(
        senderID: Int64,
        estimatedTokens: Int,
        estimatedCostUSD: Double,
        globalDailyBudgetUSD: Double,
        globalDailyMaxMessages: Int,
        now: Date = Date()
    ) -> Result<GuestBudgetReservation, GuestQuotaError> {
        lock.lock()
        defer { lock.unlock() }

        guard var rec = records[senderID] else {
            return .failure(.exceeded("User is not registered."))
        }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        records[senderID] = rec

        let userReservedMsgs = activeReservations.values.filter { $0.senderID == senderID }.count
        let userReservedTokens = activeReservations.values.filter { $0.senderID == senderID }.reduce(0) { $0 + $1.reservedTokens }
        let userReservedUSD = activeReservations.values.filter { $0.senderID == senderID }.reduce(0.0) { $0 + $1.reservedCostUSD }

        if rec.dailyUsage.messagesCount + userReservedMsgs >= rec.limits.dailyMaxMessages {
            return .failure(.exceeded("Daily message limit reached (\(rec.limits.dailyMaxMessages)/day)."))
        }
        if rec.dailyUsage.totalTokens + userReservedTokens >= rec.limits.dailyMaxTokens {
            return .failure(.exceeded("Daily token limit reached (\(rec.limits.dailyMaxTokens) tokens/day)."))
        }
        if rec.limits.dailyBudgetUSD > 0 && (rec.dailyUsage.estimatedCostUSD + userReservedUSD) >= rec.limits.dailyBudgetUSD {
            return .failure(.exceeded(String(format: "Daily spend limit reached ($%.2f/day).", rec.limits.dailyBudgetUSD)))
        }

        // Global cap across ALL external users
        let today = GuestDailyUsage.currentUTCDayKey(for: now)
        var globalMsgs = activeReservations.count
        var globalUSD = activeReservations.values.reduce(0.0) { $0 + $1.reservedCostUSD }
        for var other in records.values {
            if other.dailyUsage.utcDayKey != today {
                other.dailyUsage.rolloverIfNeeded(now: now)
            }
            globalMsgs += other.dailyUsage.messagesCount
            globalUSD += other.dailyUsage.estimatedCostUSD
        }
        if globalDailyMaxMessages > 0 && globalMsgs >= globalDailyMaxMessages {
            return .failure(.exceeded("Global daily guest message cap reached (\(globalDailyMaxMessages)/day)."))
        }
        if globalDailyBudgetUSD > 0 && globalUSD >= globalDailyBudgetUSD {
            return .failure(.exceeded(String(format: "Global daily guest spend cap reached ($%.2f/day).", globalDailyBudgetUSD)))
        }

        let reservation = GuestBudgetReservation(
            senderID: senderID,
            reservedTokens: max(1, estimatedTokens),
            reservedCostUSD: max(0.0, estimatedCostUSD)
        )
        activeReservations[reservation.id] = reservation
        return .success(reservation)
    }

    /// Commits actual token/USD usage and releases the pre-request hold atomically.
    public func commitReservation(
        _ reservation: GuestBudgetReservation,
        promptTokens: Int,
        completionTokens: Int,
        costUSD: Double,
        now: Date = Date()
    ) {
        lock.lock()
        defer { lock.unlock() }
        activeReservations.removeValue(forKey: reservation.id)
        guard var rec = records[reservation.senderID] else { return }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        rec.dailyUsage.messagesCount += 1
        rec.dailyUsage.promptTokens += max(0, promptTokens)
        rec.dailyUsage.completionTokens += max(0, completionTokens)
        rec.dailyUsage.estimatedCostUSD += max(0.0, costUSD)
        records[reservation.senderID] = rec
        persistLocked()
    }

    /// Releases a pre-request reservation without charging when an LLM call fails before completion.
    public func releaseReservation(_ reservation: GuestBudgetReservation) {
        lock.lock()
        defer { lock.unlock() }
        activeReservations.removeValue(forKey: reservation.id)
    }

    public func checkQuota(senderID: Int64, now: Date = Date()) -> GuestQuotaCheck {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else {
            return .exceeded(reason: "User is not registered.")
        }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        records[senderID] = rec

        if rec.dailyUsage.messagesCount >= rec.limits.dailyMaxMessages {
            return .exceeded(reason: "Daily message limit reached (\(rec.limits.dailyMaxMessages)/day).")
        }
        if rec.dailyUsage.totalTokens >= rec.limits.dailyMaxTokens {
            return .exceeded(reason: "Daily token limit reached (\(rec.limits.dailyMaxTokens) tokens/day).")
        }
        if rec.limits.dailyBudgetUSD > 0 && rec.dailyUsage.estimatedCostUSD >= rec.limits.dailyBudgetUSD {
            return .exceeded(reason: String(format: "Daily spend limit reached ($%.2f/day).", rec.limits.dailyBudgetUSD))
        }
        return .allowed
    }

    public func markLimitNoticeSentToday(senderID: Int64, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return false }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        if rec.dailyUsage.limitNoticeSentToday {
            return false
        }
        rec.dailyUsage.limitNoticeSentToday = true
        records[senderID] = rec
        persistLocked()
        return true
    }

    public func recordUsage(
        senderID: Int64,
        promptTokens: Int,
        completionTokens: Int,
        costUSD: Double,
        now: Date = Date()
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        rec.dailyUsage.messagesCount += 1
        rec.dailyUsage.promptTokens += max(0, promptTokens)
        rec.dailyUsage.completionTokens += max(0, completionTokens)
        rec.dailyUsage.estimatedCostUSD += max(0.0, costUSD)
        records[senderID] = rec
        persistLocked()
    }

    public func canSendRelay(senderID: Int64, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return false }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        records[senderID] = rec
        return rec.tier == .trusted && rec.dailyUsage.relaysSentCount < rec.limits.maxRelaysPerDay
    }

    public func recordRelaySent(senderID: Int64, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return }
        rec.dailyUsage.rolloverIfNeeded(now: now)
        rec.dailyUsage.relaysSentCount += 1
        records[senderID] = rec
        persistLocked()
    }

    /// Increments security strike count and auto-revokes if `maxStrikesBeforeAutoRevoke` is reached.
    /// Returns the updated record and whether it was auto-revoked.
    @discardableResult
    public func recordSecurityStrike(
        senderID: Int64,
        maxStrikesBeforeAutoRevoke: Int
    ) -> (record: ExternalUserRecord, autoRevoked: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = records[senderID] else { return nil }
        rec.strikeCount += 1
        var autoRevoked = false
        if maxStrikesBeforeAutoRevoke > 0 && rec.strikeCount >= maxStrikesBeforeAutoRevoke && rec.status == .approved {
            rec.status = .revoked
            autoRevoked = true
        }
        records[senderID] = rec
        persistLocked()
        return (rec, autoRevoked)
    }

    // MARK: - Formatting

    public func formatUsersList() -> String {
        let users = allUsers()
        if users.isEmpty {
            return "No external users have messaged OpenBot yet."
        }
        return users.map { user in
            let icon: String = switch user.status {
            case .pending: "🟡"
            case .approved: "🟢"
            case .denied: "⚪️"
            case .revoked: "🟠"
            case .blocked: "🔴"
            }
            let tierInfo = user.status == .approved
                ? " · \(user.tier.displayName) · \(user.replyMode.displayName)"
                : ""
            let spendInfo = String(
                format: "$%.3f/$%.2f · %d/%d msgs",
                user.dailyUsage.estimatedCostUSD,
                user.limits.dailyBudgetUSD,
                user.dailyUsage.messagesCount,
                user.limits.dailyMaxMessages
            )
            let quickCmd = user.status == .approved
                ? "/users revoke \(user.senderID)"
                : (user.status == .pending ? "/users approve \(user.senderID) basic | trusted" : "/users approve \(user.senderID) basic")
            return "\(icon) \(user.formattedIdentity) — **\(user.status.displayName)**\(tierInfo)\n   Today: \(spendInfo) · Strikes: \(user.strikeCount)\n   Quick: `\(quickCmd)`"
        }.joined(separator: "\n")
    }

    // MARK: - Private

    private func statusSortOrder(_ status: ExternalUserStatus) -> Int {
        switch status {
        case .pending: 0
        case .approved: 1
        case .revoked: 2
        case .denied: 3
        case .blocked: 4
        }
    }

    private func loadFromDisk() -> [Int64: ExternalUserRecord] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return [:]
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let list = try decoder.decode([ExternalUserRecord].self, from: data)
            return Dictionary(uniqueKeysWithValues: list.map { ($0.senderID, $0) })
        } catch {
            return [:]
        }
    }

    private func persistLocked() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: storageURL.path),
               (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let sorted = records.values.sorted { $0.senderID < $1.senderID }
            let data = try encoder.encode(sorted)
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            // Non-fatal persistence error
        }
    }
}

public enum GuestQuotaError: Error, Equatable, Sendable {
    case exceeded(String)

    public var reason: String {
        switch self {
        case .exceeded(let msg): msg
        }
    }
}
