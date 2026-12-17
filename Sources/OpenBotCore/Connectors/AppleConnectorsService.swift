#if canImport(AppKit)
import AppKit
#endif
import EventKit
import Foundation

// MARK: - Script Runner Abstraction (Injectable for Unit Tests)

public protocol AppleScriptExecuting: Sendable {
    func runJXA(_ script: String) async throws -> String
}

// MARK: - Mail.app Lifecycle Abstraction (Injectable for Unit Tests)

public protocol MailAppLifecycleControlling: Sendable {
    func isMailRunning() async -> Bool
    func launchMailHidden() async throws
    func hideMail() async
    func quitMail() async
}

public struct NoOpMailAppLifecycleController: MailAppLifecycleControlling, Sendable {
    private let running: Bool

    public init(isRunning: Bool = true) {
        self.running = isRunning
    }

    public func isMailRunning() async -> Bool { running }
    public func launchMailHidden() async throws {}
    public func hideMail() async {}
    public func quitMail() async {}
}

public struct MacOSMailAppLifecycleController: MailAppLifecycleControlling, Sendable {
    public static let mailBundleIdentifier = "com.apple.mail"

    public init() {}

    public func isMailRunning() async -> Bool {
#if canImport(AppKit)
        await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.mailBundleIdentifier)
                .contains { !$0.isTerminated }
        }
#else
        false
#endif
    }

    public func launchMailHidden() async throws {
#if canImport(AppKit)
        guard let mailURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.mailBundleIdentifier) else {
            throw PersonalConnectorError.appleScriptFailed("Apple Mail.app was not found on this Mac.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false

        let launchedApp = try await NSWorkspace.shared.openApplication(at: mailURL, configuration: configuration)
        await MainActor.run {
            _ = launchedApp.hide()
        }

        // Wait briefly for Mail.app to finish launching and keep it hidden.
        for _ in 0..<12 {
            let ready = await MainActor.run {
                _ = launchedApp.hide()
                return launchedApp.isFinishedLaunching
            }
            if ready { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
#endif
    }

    public func hideMail() async {
#if canImport(AppKit)
        await MainActor.run {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.mailBundleIdentifier)
            where !app.isTerminated {
                _ = app.hide()
            }
        }
#endif
    }

    public func quitMail() async {
#if canImport(AppKit)
        let runningApps = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.mailBundleIdentifier)
                .filter { !$0.isTerminated }
        }
        guard !runningApps.isEmpty else { return }

        await MainActor.run {
            for app in runningApps {
                _ = app.terminate()
            }
        }

        // Wait briefly for graceful shutdown so the next operation observes clean state.
        for _ in 0..<18 {
            let stillRunning = await MainActor.run {
                NSRunningApplication.runningApplications(withBundleIdentifier: Self.mailBundleIdentifier)
                    .contains { !$0.isTerminated }
            }
            if !stillRunning { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
#endif
    }
}

private actor MailSessionCoordinator {
    struct MailCacheKey: Hashable {
        let query: String
        let limit: Int
        let sent: Bool
        let accountFilter: [String]
    }

    struct CachedMail {
        let messages: [ConnectorMailMessage]
        let fetchedAt: Date
    }

    struct CachedAccounts {
        let accounts: [AppleMailAccount]
        let fetchedAt: Date
    }

    private var mailCache: [MailCacheKey: CachedMail] = [:]
    private var accountsCache: CachedAccounts?

    func cachedMail(for key: MailCacheKey, ttl: TimeInterval, now: Date = Date()) -> [ConnectorMailMessage]? {
        guard ttl > 0, let entry = mailCache[key] else { return nil }
        guard now.timeIntervalSince(entry.fetchedAt) <= ttl else { return nil }
        return entry.messages
    }

    func latestCachedMail(for key: MailCacheKey) -> [ConnectorMailMessage]? {
        mailCache[key]?.messages
    }

    func storeMail(_ messages: [ConnectorMailMessage], for key: MailCacheKey, now: Date = Date()) {
        mailCache[key] = CachedMail(messages: messages, fetchedAt: now)
        if mailCache.count > 40 {
            let oldestKey = mailCache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key
            if let oldestKey {
                mailCache.removeValue(forKey: oldestKey)
            }
        }
    }

    func cachedAccounts(ttl: TimeInterval, now: Date = Date()) -> [AppleMailAccount]? {
        guard ttl > 0, let entry = accountsCache else { return nil }
        guard now.timeIntervalSince(entry.fetchedAt) <= ttl else { return nil }
        return entry.accounts
    }

    func storeAccounts(_ accounts: [AppleMailAccount], now: Date = Date()) {
        accountsCache = CachedAccounts(accounts: accounts, fetchedAt: now)
    }

    func invalidateCache() {
        mailCache.removeAll()
        accountsCache = nil
    }

    func runWithLifecycle<T>(
        lifecycle: MailAppLifecycleControlling,
        mode: AppleMailLifecycleMode,
        silenceSounds: Bool,
        operation: (_ shouldSilenceSounds: Bool) async throws -> T
    ) async throws -> T? {
        let wasRunning = await lifecycle.isMailRunning()

        if !wasRunning && mode == .onlyWhenRunning {
            return nil
        }

        let launchedByOpenBot: Bool
        if !wasRunning {
            try await lifecycle.launchMailHidden()
            await lifecycle.hideMail()
            launchedByOpenBot = true
        } else {
            launchedByOpenBot = false
        }

        let shouldSilence = launchedByOpenBot && mode == .backgroundAutoQuit && silenceSounds
        do {
            let result = try await operation(shouldSilence)
            if launchedByOpenBot && mode == .backgroundAutoQuit {
                await lifecycle.quitMail()
            }
            return result
        } catch {
            if launchedByOpenBot && mode == .backgroundAutoQuit {
                await lifecycle.quitMail()
            }
            throw error
        }
    }
}

public struct ProcessAppleScriptExecutor: AppleScriptExecuting, Sendable {
    public let timeoutSeconds: TimeInterval

    public init(timeoutSeconds: TimeInterval = 25) {
        self.timeoutSeconds = max(1, timeoutSeconds)
    }

    public func runJXA(_ script: String) async throws -> String {
        let timeout = timeoutSeconds
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-l", "JavaScript", "-"]

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()

            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            final class ResumeGuard: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                private var timeoutTask: Task<Void, Never>?

                func setTimeoutTask(_ task: Task<Void, Never>) {
                    lock.lock()
                    defer { lock.unlock() }
                    if resumed {
                        task.cancel()
                    } else {
                        timeoutTask = task
                    }
                }

                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return false }
                    resumed = true
                    timeoutTask?.cancel()
                    timeoutTask = nil
                    return true
                }
            }
            let guardState = ResumeGuard()

            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if guardState.claim() {
                    if process.isRunning {
                        process.terminate()
                    }
                    continuation.resume(throwing: PersonalConnectorError.appleScriptFailed(
                        "osascript timed out after \(Int(timeout))s"
                    ))
                }
            }
            guardState.setTimeoutTask(timeoutTask)

            process.terminationHandler = { proc in
                guard guardState.claim() else { return }
                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let stderr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if proc.terminationStatus == 0 {
                    continuation.resume(returning: stdout)
                } else {
                    let message = stderr.isEmpty ? "osascript exited with status \(proc.terminationStatus)" : stderr
                    continuation.resume(throwing: PersonalConnectorError.appleScriptFailed(message))
                }
            }

            do {
                try process.run()
                if let data = script.data(using: .utf8) {
                    stdinPipe.fileHandleForWriting.write(data)
                }
                try? stdinPipe.fileHandleForWriting.close()
            } catch {
                if guardState.claim() {
                    continuation.resume(throwing: PersonalConnectorError.appleScriptFailed(error.localizedDescription))
                }
            }
        }
    }
}

// MARK: - Apple Connectors Service (Mail, Calendar via EventKit, Notes)

public final class AppleConnectorsService: @unchecked Sendable {
    private let scriptExecutor: AppleScriptExecuting
    private let mailLifecycle: MailAppLifecycleControlling
    private let mailCoordinator = MailSessionCoordinator()
    private let eventStoreLock = NSLock()
    private var cachedEventStore: EKEventStore?

    public init(
        scriptExecutor: AppleScriptExecuting = ProcessAppleScriptExecutor(),
        mailLifecycle: MailAppLifecycleControlling? = nil
    ) {
        self.scriptExecutor = scriptExecutor
        if let mailLifecycle {
            self.mailLifecycle = mailLifecycle
        } else if scriptExecutor is ProcessAppleScriptExecutor {
            self.mailLifecycle = MacOSMailAppLifecycleController()
        } else {
            // Custom script executors in unit tests should not launch/quit the real Mail.app.
            self.mailLifecycle = NoOpMailAppLifecycleController(isRunning: true)
        }
    }

    public func isMailAppRunning() async -> Bool {
        await mailLifecycle.isMailRunning()
    }

    public func invalidateMailCache() async {
        await mailCoordinator.invalidateCache()
    }

    private func eventStore() -> EKEventStore {
        eventStoreLock.lock()
        defer { eventStoreLock.unlock() }
        if let cachedEventStore {
            return cachedEventStore
        }
        let store = EKEventStore()
        cachedEventStore = store
        return store
    }

    // MARK: - Apple Calendar (EventKit)

    public func calendarAuthorizationState() -> AppleCalendarPermissionState {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return .fullAccess
        case .writeOnly:
            return .writeOnly
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    public func requestCalendarAccess() async -> AppleCalendarPermissionState {
        let store = eventStore()
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            // Fall through and inspect actual authorization status
        }
        return calendarAuthorizationState()
    }

    public func fetchCalendarEvents(lookaheadDays: Int) throws -> [ConnectorCalendarEvent] {
        let status = calendarAuthorizationState()
        guard status.isReadable else {
            throw PersonalConnectorError.appleCalendarAccessDenied
        }

        let store = eventStore()
        let clampedDays = max(1, min(90, lookaheadDays))
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: clampedDays, to: start)
            ?? start.addingTimeInterval(TimeInterval(clampedDays * 86_400))

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let ekEvents = store.events(matching: predicate)

        return ekEvents
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                ConnectorCalendarEvent(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    source: .appleCalendar,
                    title: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? event.title
                        : "(No Title)",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay,
                    location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? event.location
                        : nil,
                    calendarName: event.calendar?.title ?? "Calendar",
                    notes: event.notes
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .flatMap { $0.isEmpty ? nil : String($0.prefix(240)) }
                )
            }
    }

    public func createCalendarEvent(
        title: String,
        startDate: Date,
        endDate: Date,
        location: String? = nil,
        notes: String? = nil
    ) throws -> ConnectorCalendarEvent {
        let status = calendarAuthorizationState()
        guard status == .fullAccess || status == .writeOnly else {
            throw PersonalConnectorError.appleCalendarAccessDenied
        }

        let store = eventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = startDate
        event.endDate = max(endDate, startDate.addingTimeInterval(1800))
        event.location = location
        event.notes = notes
        event.calendar = store.defaultCalendarForNewEvents

        try store.save(event, span: .thisEvent, commit: true)
        return ConnectorCalendarEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            source: .appleCalendar,
            title: title,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: false,
            location: location,
            calendarName: event.calendar?.title ?? "Calendar",
            notes: notes
        )
    }

    // MARK: - Apple Mail (JXA — Multi-Account & Background Lifecycle)

    public func fetchMail(
        query: String? = nil,
        limit: Int = 15,
        sent: Bool = false,
        accountFilter: [String] = [],
        lifecycleMode: AppleMailLifecycleMode = .backgroundAutoQuit,
        silenceSounds: Bool = true,
        cacheTTLSeconds: Int = 120,
        bypassCache: Bool = false
    ) async throws -> [ConnectorMailMessage] {
        let clampedLimit = max(1, min(50, limit))
        let normalizedFilter = Self.normalizeAccountFilter(accountFilter)
        let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cacheKey = MailSessionCoordinator.MailCacheKey(
            query: normalizedQuery.lowercased(),
            limit: clampedLimit,
            sent: sent,
            accountFilter: normalizedFilter
        )
        let ttl = TimeInterval(max(0, cacheTTLSeconds))

        if !bypassCache, let cached = await mailCoordinator.cachedMail(for: cacheKey, ttl: ttl) {
            return cached
        }

        let fetched: [ConnectorMailMessage]? = try await mailCoordinator.runWithLifecycle(
            lifecycle: mailLifecycle,
            mode: lifecycleMode,
            silenceSounds: silenceSounds
        ) { shouldSilence in
            let script = Self.buildFetchAppleMailScript(
                query: normalizedQuery.isEmpty ? nil : normalizedQuery,
                limit: clampedLimit,
                sent: sent,
                accountFilter: normalizedFilter,
                silenceSounds: shouldSilence
            )
            let raw = try await self.scriptExecutor.runJXA(script)
            return try Self.parseAppleMailJSON(raw)
        }

        if let fetched {
            await mailCoordinator.storeMail(fetched, for: cacheKey)
            return fetched
        }

        // Passive mode when Mail.app is closed: return last cached snapshot if available, otherwise empty.
        return await mailCoordinator.latestCachedMail(for: cacheKey) ?? []
    }

    public func fetchMailAccounts(
        lifecycleMode: AppleMailLifecycleMode = .backgroundAutoQuit,
        silenceSounds: Bool = true,
        cacheTTLSeconds: Int = 300,
        bypassCache: Bool = false
    ) async throws -> [AppleMailAccount] {
        let ttl = TimeInterval(max(0, cacheTTLSeconds))
        if !bypassCache, let cached = await mailCoordinator.cachedAccounts(ttl: ttl) {
            return cached
        }

        let fetched: [AppleMailAccount]? = try await mailCoordinator.runWithLifecycle(
            lifecycle: mailLifecycle,
            mode: lifecycleMode,
            silenceSounds: silenceSounds
        ) { shouldSilence in
            let script = Self.buildFetchAppleMailAccountsScript(silenceSounds: shouldSilence)
            let raw = try await self.scriptExecutor.runJXA(script)
            return try Self.parseAppleMailAccountsJSON(raw)
        }

        if let fetched {
            await mailCoordinator.storeAccounts(fetched)
            return fetched
        }
        return await mailCoordinator.cachedAccounts(ttl: .greatestFiniteMagnitude) ?? []
    }

    public static func buildFetchAppleMailAccountsScript(silenceSounds: Bool = false) -> String {
        let silenceLiteral = silenceSounds ? "true" : "false"
        return """
        (() => {
          const mail = Application("Mail");
          const silenceSounds = \(silenceLiteral);
          let prevNewMailSound = null;
          let prevOtherSounds = null;
          if (silenceSounds) {
            try {
              prevNewMailSound = mail.newMailSound();
              prevOtherSounds = mail.shouldPlayOtherMailSounds();
              mail.newMailSound = "None";
              mail.shouldPlayOtherMailSounds = false;
            } catch (_) {}
          }
          try {
            const results = [];
            if (typeof mail.accounts === "function") {
              const accounts = mail.accounts() || [];
              for (let i = 0; i < accounts.length; i++) {
                try {
                  const acc = accounts[i];
                  let id = "account-" + i;
                  try { id = String(acc.id() || id); } catch (_) {}
                  let name = "";
                  try { name = String(acc.name() || ""); } catch (_) {}
                  let enabled = true;
                  try {
                    const en = acc.enabled();
                    if (typeof en === "boolean") enabled = en;
                  } catch (_) {}
                  let emails = [];
                  try {
                    const rawEmails = acc.emailAddresses();
                    if (Array.isArray(rawEmails)) {
                      emails = rawEmails.map(e => String(e || "").trim()).filter(e => e.length > 0);
                    }
                  } catch (_) {}
                  if (!name && emails.length > 0) name = emails[0];
                  if (!name) name = "Mail Account " + (i + 1);
                  results.push({
                    id: id,
                    name: name,
                    emailAddresses: emails,
                    isEnabled: enabled
                  });
                } catch (_) {}
              }
            }
            return JSON.stringify(results);
          } finally {
            if (silenceSounds) {
              try {
                if (prevNewMailSound !== null && typeof prevNewMailSound !== "undefined") {
                  mail.newMailSound = prevNewMailSound;
                }
                if (prevOtherSounds !== null && typeof prevOtherSounds !== "undefined") {
                  mail.shouldPlayOtherMailSounds = prevOtherSounds;
                }
              } catch (_) {}
            }
          }
        })();
        """
    }

    public static func parseAppleMailAccountsJSON(_ jsonText: String) throws -> [AppleMailAccount] {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return []
        }

        struct RawAccountItem: Decodable {
            let id: String
            let name: String
            let emailAddresses: [String]?
            let isEnabled: Bool?
        }

        do {
            let decoded = try JSONDecoder().decode([RawAccountItem].self, from: data)
            return decoded.map { item in
                AppleMailAccount(
                    id: item.id,
                    name: item.name,
                    emailAddresses: item.emailAddresses ?? [],
                    isEnabled: item.isEnabled ?? true
                )
            }
        } catch {
            throw PersonalConnectorError.invalidScriptOutput(error.localizedDescription)
        }
    }

    public static func buildFetchAppleMailScript(
        query: String?,
        limit: Int,
        sent: Bool = false,
        accountFilter: [String] = [],
        silenceSounds: Bool = false
    ) -> String {
        let queryLiteral = jsonStringLiteral(query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        let filterLiteral = jsonStringArrayLiteral(normalizeAccountFilter(accountFilter))
        let silenceLiteral = silenceSounds ? "true" : "false"
        let isSentLiteral = sent ? "true" : "false"
        return """
        (() => {
          const startedAt = Date.now();
          const mail = Application("Mail");
          const query = \(queryLiteral);
          const limit = \(limit);
          const isSent = \(isSentLiteral);
          const accountFilters = \(filterLiteral);
          const silenceSounds = \(silenceLiteral);

          let prevNewMailSound = null;
          let prevOtherSounds = null;
          if (silenceSounds) {
            try {
              prevNewMailSound = mail.newMailSound();
              prevOtherSounds = mail.shouldPlayOtherMailSounds();
              mail.newMailSound = "None";
              mail.shouldPlayOtherMailSounds = false;
            } catch (_) {}
          }

          try {
            const matchesAccountFilter = (name, emails) => {
              if (!accountFilters || accountFilters.length === 0) return true;
              const nameLower = String(name || "").toLowerCase();
              const emailLowers = (emails || []).map(e => String(e || "").toLowerCase());
              for (let i = 0; i < accountFilters.length; i++) {
                const f = accountFilters[i];
                if (!f) continue;
                if (nameLower === f || nameLower.indexOf(f) !== -1) return true;
                for (let j = 0; j < emailLowers.length; j++) {
                  if (emailLowers[j] === f || emailLowers[j].indexOf(f) !== -1) return true;
                }
              }
              return false;
            };

            const isTargetMailboxName = (rawName) => {
              const n = String(rawName || "").trim().toLowerCase();
              if (!n) return false;
              if (isSent) {
                if (
                  n === "sent" ||
                  n === "sent messages" ||
                  n === "sent mail" ||
                  n === "sent items" ||
                  n === "[gmail]/sent mail" ||
                  n === "отправленные" ||
                  n === "надіслані"
                ) return true;
                if (
                  n.endsWith("/sent") ||
                  n.endsWith("/sent mail") ||
                  n.endsWith("/sent messages") ||
                  n.endsWith("/sent items")
                ) return true;
                return false;
              }
              return n === "inbox" || n === "входящие" || n === "вхідні";
            };

            const formatAccountLabel = (accName, emails) => {
              const cleanName = String(accName || "").trim();
              const primaryEmail = (emails && emails.length > 0) ? String(emails[0] || "").trim() : "";
              if (cleanName && primaryEmail && cleanName.toLowerCase().indexOf(primaryEmail.toLowerCase()) === -1) {
                return cleanName + " (" + primaryEmail + ")";
              }
              return cleanName || primaryEmail || "";
            };

            const targets = [];
            if (typeof mail.accounts === "function") {
              try {
                const accounts = mail.accounts() || [];
                for (let a = 0; a < accounts.length; a++) {
                  if (Date.now() - startedAt > 12000) break;
                  try {
                    const acc = accounts[a];
                    let enabled = true;
                    try {
                      const en = acc.enabled();
                      if (typeof en === "boolean") enabled = en;
                    } catch (_) {}
                    if (!enabled) continue;

                    let accName = "";
                    try { accName = String(acc.name() || ""); } catch (_) {}
                    let accEmails = [];
                    try {
                      const rawEmails = acc.emailAddresses();
                      if (Array.isArray(rawEmails)) {
                        accEmails = rawEmails.map(e => String(e || "").trim()).filter(e => e.length > 0);
                      }
                    } catch (_) {}
                    if (!matchesAccountFilter(accName, accEmails)) continue;

                    const accountLabel = formatAccountLabel(accName, accEmails);
                    let matchedMailbox = null;
                    let mailboxes = [];
                    try { mailboxes = acc.mailboxes() || []; } catch (_) {}
                    for (let b = 0; b < mailboxes.length && !matchedMailbox; b++) {
                      const mb = mailboxes[b];
                      let mbName = "";
                      try { mbName = String(mb.name() || ""); } catch (_) {}
                      if (isTargetMailboxName(mbName)) {
                        matchedMailbox = mb;
                        break;
                      }
                      // Inspect one level of nested mailboxes (e.g., [Gmail]/Sent Mail)
                      try {
                        if (typeof mb.mailboxes === "function") {
                          const subMailboxes = mb.mailboxes() || [];
                          for (let s = 0; s < subMailboxes.length; s++) {
                            let subName = "";
                            try { subName = String(subMailboxes[s].name() || ""); } catch (_) {}
                            if (isTargetMailboxName(subName)) {
                              matchedMailbox = subMailboxes[s];
                              break;
                            }
                          }
                        }
                      } catch (_) {}
                    }
                    if (matchedMailbox) {
                      targets.push({ mailbox: matchedMailbox, accountLabel: accountLabel });
                    }
                  } catch (_) {}
                }
              } catch (_) {}
            }

            // Fallback to unified inbox / sentMailbox when per-account mailboxes are unavailable
            if (targets.length === 0 && accountFilters.length === 0) {
              const fallbackMailbox = mail.\(sent ? "sentMailbox" : "inbox");
              if (fallbackMailbox) {
                targets.push({ mailbox: fallbackMailbox, accountLabel: "" });
              }
            }

            const clauses = query.length > 0
              ? query.split(/\\s+or\\s+/i).map(s => s.trim()).filter(s => s.length > 0)
              : [];
            const matchesQuery = (hay) => {
              if (clauses.length === 0) return true;
              for (let c = 0; c < clauses.length; c++) {
                const clause = clauses[c];
                if (hay.indexOf(clause) !== -1) return true;
                const terms = clause.split(/\\s+/).filter(t => t.length > 1);
                if (terms.length > 1 && terms.every(t => hay.indexOf(t) !== -1)) return true;
              }
              return false;
            };

            const maxBodyProbe = 10;
            let bodyProbes = 0;
            const results = [];
            const seenIds = Object.create(null);
            const perTargetLimit = targets.length > 1
              ? Math.min(limit, Math.max(Math.ceil(limit / targets.length) * 2, 6))
              : limit;

            const resolveMessageAccount = (m, defaultLabel) => {
              if (defaultLabel) return defaultLabel;
              try {
                if (typeof m.mailbox === "function") {
                  const mb = m.mailbox();
                  if (mb && typeof mb.account === "function") {
                    const acc = mb.account();
                    if (acc) {
                      let n = "";
                      let emails = [];
                      try { n = String(acc.name() || ""); } catch (_) {}
                      try {
                        const rawEmails = acc.emailAddresses();
                        if (Array.isArray(rawEmails)) emails = rawEmails;
                      } catch (_) {}
                      return formatAccountLabel(n, emails);
                    }
                  }
                }
              } catch (_) {}
              return "";
            };

            for (let t = 0; t < targets.length; t++) {
              if (Date.now() - startedAt > 12000) break;
              const inbox = targets[t].mailbox;
              const defaultAccountLabel = targets[t].accountLabel;
              let msgList = null;
              let total = 0;
              try {
                const directLen = Number(inbox.messages.length) || 0;
                if (directLen > 0 && typeof inbox.messages[0] !== "undefined") {
                  total = directLen;
                } else {
                  msgList = inbox.messages();
                  total = (msgList && msgList.length) || 0;
                }
              } catch (_) {
                try {
                  msgList = inbox.messages();
                  total = (msgList && msgList.length) || 0;
                } catch (_) {
                  total = 0;
                }
              }
              const getMessage = (idx) => msgList ? msgList[idx] : inbox.messages[idx];
              const maxScan = Math.min(
                total,
                query.length > 0 ? Math.max(perTargetLimit * 6, 40) : Math.max(perTargetLimit * 2, 20)
              );
              let collectedForTarget = 0;
              for (let i = 0; i < maxScan && collectedForTarget < perTargetLimit; i++) {
                if (Date.now() - startedAt > 12000) break;
                try {
                  const m = getMessage(i);
                  const subject = String(m.subject() || "(No Subject)");
                  const sender = String(m.sender() || "Unknown");
                  const headerHay = (subject + " " + sender + " " + defaultAccountLabel).toLowerCase();
                  let matched = clauses.length === 0 || matchesQuery(headerHay);
                  let snippet = "";
                  if (matched) {
                    if (Date.now() - startedAt < 10000) {
                      try {
                        const content = String(m.content() || "").split(/\\n(?:>|On .+ wrote:)/)[0].replace(/\\s+/g, " ").trim();
                        snippet = content.slice(0, 220);
                      } catch (_) {}
                    }
                  } else if (bodyProbes < maxBodyProbe && Date.now() - startedAt < 8000) {
                    bodyProbes++;
                    try {
                      const content = String(m.content() || "").split(/\\n(?:>|On .+ wrote:)/)[0].replace(/\\s+/g, " ").trim();
                      snippet = content.slice(0, 220);
                      if (matchesQuery(headerHay + " " + snippet.toLowerCase())) {
                        matched = true;
                      }
                    } catch (_) {}
                  }
                  if (!matched) continue;
                  const readStatus = Boolean(m.readStatus());
                  let isoDate = null;
                  try {
                    const d = m.\(sent ? "dateSent" : "dateReceived")();
                    if (d) isoDate = d.toISOString();
                  } catch (_) {}
                  let msgId = String(t) + "-" + String(i);
                  try { msgId = String(m.id()); } catch (_) {}
                  const fullId = "apple-mail-" + msgId;
                  if (seenIds[fullId]) continue;
                  seenIds[fullId] = true;
                  const accountLabel = resolveMessageAccount(m, defaultAccountLabel);
                  results.push({
                    id: fullId,
                    subject: subject,
                    sender: sender,
                    dateISO: isoDate,
                    snippet: snippet,
                    isUnread: !readStatus,
                    mailbox: "\(sent ? "Sent" : "Inbox")",
                    account: accountLabel.length > 0 ? accountLabel : null
                  });
                  collectedForTarget++;
                } catch (_) {}
              }
            }

            results.sort((a, b) => {
              const da = a.dateISO || "";
              const db = b.dateISO || "";
              if (da === db) return 0;
              return da < db ? 1 : -1;
            });

            return JSON.stringify(results.slice(0, limit));
          } finally {
            if (silenceSounds) {
              try {
                if (prevNewMailSound !== null && typeof prevNewMailSound !== "undefined") {
                  mail.newMailSound = prevNewMailSound;
                }
                if (prevOtherSounds !== null && typeof prevOtherSounds !== "undefined") {
                  mail.shouldPlayOtherMailSounds = prevOtherSounds;
                }
              } catch (_) {}
            }
          }
        })();
        """
    }

    public static func parseAppleMailJSON(_ jsonText: String) throws -> [ConnectorMailMessage] {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return []
        }

        struct RawMailItem: Decodable {
            let id: String
            let subject: String
            let sender: String
            let dateISO: String?
            let snippet: String?
            let isUnread: Bool?
            let mailbox: String?
            let account: String?
        }

        do {
            let decoded = try JSONDecoder().decode([RawMailItem].self, from: data)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let fallbackFormatter = ISO8601DateFormatter()

            return decoded.map { item in
                let parsedDate = item.dateISO.flatMap { isoFormatter.date(from: $0) ?? fallbackFormatter.date(from: $0) }
                let trimmedAccount = item.account?.trimmingCharacters(in: .whitespacesAndNewlines)
                return ConnectorMailMessage(
                    id: item.id,
                    source: .appleMail,
                    subject: item.subject,
                    sender: item.sender,
                    date: parsedDate,
                    snippet: item.snippet ?? "",
                    isUnread: item.isUnread ?? false,
                    mailbox: item.mailbox ?? "Inbox",
                    account: trimmedAccount?.isEmpty == false ? trimmedAccount : nil
                )
            }
        } catch {
            throw PersonalConnectorError.invalidScriptOutput(error.localizedDescription)
        }
    }

    // MARK: - Apple Notes (JXA)

    public func fetchNotes(
        query: String? = nil,
        folderFilter: String? = nil,
        limit: Int = 20
    ) async throws -> [ConnectorNoteItem] {
        let clampedLimit = max(1, min(60, limit))
        let script = Self.buildFetchAppleNotesScript(
            query: query,
            folderFilter: folderFilter,
            limit: clampedLimit
        )
        let raw = try await scriptExecutor.runJXA(script)
        return try Self.parseAppleNotesJSON(raw)
    }

    public func createNote(
        title: String,
        body: String,
        folder: String? = nil
    ) async throws -> ConnectorNoteItem {
        let script = Self.buildCreateAppleNoteScript(title: title, body: body, folder: folder)
        let raw = try await scriptExecutor.runJXA(script)
        let items = try Self.parseAppleNotesJSON(raw)
        if let first = items.first {
            return first
        }
        return ConnectorNoteItem(
            id: "apple-note-\(UUID().uuidString)",
            source: .appleNotes,
            title: title,
            folder: folder?.isEmpty == false ? folder! : "Notes",
            bodyPreview: String(body.prefix(240)),
            modifiedAt: Date()
        )
    }

    public static func buildFetchAppleNotesScript(
        query: String?,
        folderFilter: String?,
        limit: Int
    ) -> String {
        let queryLiteral = jsonStringLiteral(query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        let folderLiteral = jsonStringLiteral(folderFilter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        return """
        (() => {
          const app = Application("Notes");
          const query = \(queryLiteral);
          const folderFilter = \(folderLiteral);
          const limit = \(limit);
          const results = [];
          const folders = app.folders();
          for (let f = 0; f < folders.length && results.length < limit; f++) {
            const folder = folders[f];
            let folderName = "Notes";
            try { folderName = String(folder.name() || "Notes"); } catch (_) {}
            if (folderName.toLowerCase() === "recently deleted") continue;
            if (folderFilter.length > 0 && folderName.toLowerCase().indexOf(folderFilter) === -1) continue;
            let notes = [];
            try { notes = folder.notes(); } catch (_) { continue; }
            const scanCount = Math.min(notes.length, Math.max(limit * 2, 30));
            for (let i = 0; i < scanCount && results.length < limit; i++) {
              try {
                const n = notes[i];
                const title = String(n.name() || "Untitled");
                let preview = "";
                try {
                  const pt = String(n.plaintext() || "").replace(/\\s+/g, " ").trim();
                  preview = pt.slice(0, 240);
                } catch (_) {}
                if (query.length > 0) {
                  const hay = (title + " " + folderName + " " + preview).toLowerCase();
                  if (hay.indexOf(query) === -1) continue;
                }
                let modISO = null;
                try {
                  const d = n.modificationDate();
                  if (d) modISO = d.toISOString();
                } catch (_) {}
                let noteId = folderName + "-" + i;
                try { noteId = String(n.id()); } catch (_) {}
                results.push({
                  id: noteId,
                  title: title,
                  folder: folderName,
                  bodyPreview: preview,
                  modifiedISO: modISO
                });
              } catch (_) {}
            }
          }
          return JSON.stringify(results);
        })();
        """
    }

    public static func buildCreateAppleNoteScript(
        title: String,
        body: String,
        folder: String?
    ) -> String {
        let escapedHTMLTitle = escapeHTML(title)
        let escapedHTMLBody = escapeHTML(body).replacingOccurrences(of: "\n", with: "<br>")
        let htmlLiteral = jsonStringLiteral("<h1>\(escapedHTMLTitle)</h1><div>\(escapedHTMLBody)</div>")
        let folderLiteral = jsonStringLiteral(folder?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        return """
        (() => {
          const app = Application("Notes");
          const html = \(htmlLiteral);
          const targetFolderName = \(folderLiteral);
          let targetFolder = null;
          if (targetFolderName.length > 0) {
            const folders = app.folders();
            for (let i = 0; i < folders.length; i++) {
              if (String(folders[i].name()).toLowerCase() === targetFolderName.toLowerCase()) {
                targetFolder = folders[i];
                break;
              }
            }
          }
          if (!targetFolder) {
            targetFolder = app.defaultAccount().defaultFolder();
          }
          const note = app.Note({ body: html });
          targetFolder.notes.push(note);
          return JSON.stringify([{
            id: String(note.id()),
            title: String(note.name() || ""),
            folder: String(targetFolder.name() || "Notes"),
            bodyPreview: String(note.plaintext() || "").slice(0, 240),
            modifiedISO: new Date().toISOString()
          }]);
        })();
        """
    }

    public static func parseAppleNotesJSON(_ jsonText: String) throws -> [ConnectorNoteItem] {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return []
        }

        struct RawNoteItem: Decodable {
            let id: String
            let title: String
            let folder: String?
            let bodyPreview: String?
            let modifiedISO: String?
        }

        do {
            let decoded = try JSONDecoder().decode([RawNoteItem].self, from: data)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let fallbackFormatter = ISO8601DateFormatter()

            return decoded.map { item in
                let parsedDate = item.modifiedISO.flatMap { isoFormatter.date(from: $0) ?? fallbackFormatter.date(from: $0) }
                return ConnectorNoteItem(
                    id: item.id,
                    source: .appleNotes,
                    title: item.title,
                    folder: item.folder ?? "Notes",
                    bodyPreview: item.bodyPreview ?? "",
                    modifiedAt: parsedDate
                )
            }
        } catch {
            throw PersonalConnectorError.invalidScriptOutput(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private static func normalizeAccountFilter(_ filters: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in filters {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !clean.isEmpty, !seen.contains(clean) else { continue }
            seen.insert(clean)
            result.append(clean)
        }
        return result
    }

    private static func jsonStringArrayLiteral(_ values: [String]) -> String {
        if let data = try? JSONEncoder().encode(values),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "[]"
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "\"\""
    }

    private static func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
