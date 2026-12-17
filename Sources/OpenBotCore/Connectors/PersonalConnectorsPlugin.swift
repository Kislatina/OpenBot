import Foundation

public final class PersonalConnectorsPlugin: Sendable {
    public let apple: AppleConnectorsService
    public let google: GoogleConnectorsService

    public init(
        apple: AppleConnectorsService = AppleConnectorsService(),
        google: GoogleConnectorsService = GoogleConnectorsService()
    ) {
        self.apple = apple
        self.google = google
    }

    // MARK: - Unified Read Operations

    public func syncAll(
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async -> PersonalConnectorsSyncResult {
        guard config.enabled else {
            return PersonalConnectorsSyncResult(warnings: ["Mail, Calendar & Notes plugin is disabled."])
        }

        var warnings: [String] = []
        let mailResult = await fetchMail(query: nil, config: config, secretStore: secretStore, bypassCache: true)
        warnings.append(contentsOf: mailResult.warnings)

        let eventsResult = await fetchCalendarEvents(days: nil, config: config, secretStore: secretStore)
        warnings.append(contentsOf: eventsResult.warnings)

        let notesResult = await fetchNotes(query: nil, config: config)
        warnings.append(contentsOf: notesResult.warnings)

        return PersonalConnectorsSyncResult(
            mail: mailResult.items,
            events: eventsResult.items,
            notes: notesResult.items,
            warnings: warnings,
            syncedAt: Date()
        )
    }

    public func fetchAppleMailAccounts(
        config: PersonalConnectorsPluginConfig,
        bypassCache: Bool = false
    ) async throws -> [AppleMailAccount] {
        guard config.enabled else {
            throw PersonalConnectorError.pluginDisabled
        }
        return try await apple.fetchMailAccounts(
            lifecycleMode: config.appleMailLifecycleMode,
            silenceSounds: config.appleMailSilenceSoundsDuringFetch,
            bypassCache: bypassCache
        )
    }

    /// Extracts optional `account:<name-or-email>` directive(s) from a mail query string.
    public static func splitMailQueryAndAccountFilter(_ query: String?) -> (cleanQuery: String?, accountFilters: [String]) {
        guard let raw = query?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return (nil, [])
        }
        var accounts: [String] = []
        var remaining: [String] = []
        for token in raw.split(whereSeparator: { $0.isWhitespace }) {
            let str = String(token)
            if str.lowercased().hasPrefix("account:") {
                let value = String(str.dropFirst("account:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    accounts.append(value)
                    continue
                }
            }
            remaining.append(str)
        }
        let cleaned = remaining.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? nil : cleaned, accounts)
    }

    public func fetchMail(
        sent: Bool = false,
        query: String?,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore,
        bypassCache: Bool = false
    ) async -> (items: [ConnectorMailMessage], warnings: [String]) {
        guard config.enabled else {
            return ([], [PersonalConnectorError.pluginDisabled.localizedDescription])
        }

        let parsed = Self.splitMailQueryAndAccountFilter(query)
        let effectiveAccountFilter = parsed.accountFilters.isEmpty
            ? config.appleMailAccountFilter
            : parsed.accountFilters

        var allMessages: [ConnectorMailMessage] = []
        var warnings: [String] = []

        if config.appleMailEnabled {
            do {
                let appleMail = try await apple.fetchMail(
                    query: parsed.cleanQuery,
                    limit: config.appleMailMaxMessages,
                    sent: sent,
                    accountFilter: effectiveAccountFilter,
                    lifecycleMode: config.appleMailLifecycleMode,
                    silenceSounds: config.appleMailSilenceSoundsDuringFetch,
                    cacheTTLSeconds: config.appleMailCacheTTLSeconds,
                    bypassCache: bypassCache
                )
                allMessages.append(contentsOf: appleMail)
            } catch {
                warnings.append("Apple Mail: \(error.localizedDescription)")
            }
        }

        if config.gmailEnabled {
            do {
                let gmail = try await google.fetchGmailMessages(
                    query: sent ? "in:sent from:me" : parsed.cleanQuery,
                    limit: config.gmailMaxMessages,
                    config: config,
                    secretStore: secretStore
                )
                allMessages.append(contentsOf: gmail)
            } catch {
                warnings.append("Gmail: \(error.localizedDescription)")
            }
        }

        allMessages.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return (allMessages, warnings)
    }

    public func fetchCalendarEvents(
        days: Int?,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async -> (items: [ConnectorCalendarEvent], warnings: [String]) {
        guard config.enabled else {
            return ([], [PersonalConnectorError.pluginDisabled.localizedDescription])
        }

        var allEvents: [ConnectorCalendarEvent] = []
        var warnings: [String] = []

        if config.appleCalendarEnabled {
            do {
                let appleEvents = try apple.fetchCalendarEvents(
                    lookaheadDays: days ?? config.appleCalendarLookaheadDays
                )
                allEvents.append(contentsOf: appleEvents)
            } catch {
                warnings.append("Apple Calendar: \(error.localizedDescription)")
            }
        }

        if config.googleCalendarEnabled {
            do {
                let googleEvents = try await google.fetchCalendarEvents(
                    lookaheadDays: days ?? config.googleCalendarLookaheadDays,
                    config: config,
                    secretStore: secretStore
                )
                allEvents.append(contentsOf: googleEvents)
            } catch {
                warnings.append("Google Calendar: \(error.localizedDescription)")
            }
        }

        allEvents.sort { $0.startDate < $1.startDate }
        return (allEvents, warnings)
    }

    public func fetchNotes(
        query: String?,
        config: PersonalConnectorsPluginConfig
    ) async -> (items: [ConnectorNoteItem], warnings: [String]) {
        guard config.enabled else {
            return ([], [PersonalConnectorError.pluginDisabled.localizedDescription])
        }
        guard config.appleNotesEnabled else {
            return ([], [])
        }

        do {
            let folderFilter = config.appleNotesFolderFilter.trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = try await apple.fetchNotes(
                query: query,
                folderFilter: folderFilter.isEmpty ? nil : folderFilter,
                limit: config.appleNotesMaxNotes
            )
            let sorted = notes.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
            return (sorted, [])
        } catch {
            return ([], ["Apple Notes: \(error.localizedDescription)"])
        }
    }

    // MARK: - Write Operations (Guarded by readOnlyEnforced)

    public func createNote(
        title: String,
        body: String,
        folder: String? = nil,
        config: PersonalConnectorsPluginConfig
    ) async throws -> ConnectorNoteItem {
        guard config.enabled else { throw PersonalConnectorError.pluginDisabled }
        guard !config.readOnlyEnforced else {
            throw PersonalConnectorError.readOnlyEnforced("creating Apple Notes")
        }
        return try await apple.createNote(title: title, body: body, folder: folder)
    }

    public func createCalendarEvent(
        title: String,
        startDate: Date,
        endDate: Date,
        location: String? = nil,
        notes: String? = nil,
        targetGoogle: Bool,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async throws -> ConnectorCalendarEvent {
        guard config.enabled else { throw PersonalConnectorError.pluginDisabled }
        guard !config.readOnlyEnforced else {
            throw PersonalConnectorError.readOnlyEnforced("creating calendar events")
        }

        if targetGoogle && config.googleCalendarEnabled {
            return try await google.createCalendarEvent(
                title: title,
                startDate: startDate,
                endDate: endDate,
                location: location,
                notes: notes,
                config: config,
                secretStore: secretStore
            )
        }
        return try apple.createCalendarEvent(
            title: title,
            startDate: startDate,
            endDate: endDate,
            location: location,
            notes: notes
        )
    }

    // MARK: - Agent [[CONNECTOR_QUERY]] Parsing & Execution

    public static func parseAgentQuery(_ raw: String) throws -> ConnectorQueryAction {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PersonalConnectorError.invalidQuery("Empty connector query.")
        }

        // Native function-calling JSON payload support:
        // e.g. {"source":"gmail","action":"search","query":"invoice","limit":10}
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return try parseJSONAgentQuery(json)
        }

        // Pipe-delimited create commands:
        // create_note | Title | Body [| Folder]
        // create_event | Title | 2026-12-08T10:00:00Z | 2026-12-08T11:00:00Z [| Location] [| google]
        if trimmed.lowercased().hasPrefix("create_note") {
            let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count >= 3, !parts[1].isEmpty else {
                throw PersonalConnectorError.invalidQuery("Use `create_note | <title> | <body> [| <folder>]`.")
            }
            let folder = parts.count >= 4 && !parts[3].isEmpty ? parts[3] : nil
            return .createNote(title: parts[1], body: parts[2], folder: folder)
        }

        if trimmed.lowercased().hasPrefix("create_event") {
            let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count >= 4, !parts[1].isEmpty else {
                throw PersonalConnectorError.invalidQuery("Use `create_event | <title> | <ISO8601 start> | <ISO8601 end> [| <location>] [| google|apple]`.")
            }
            let iso = ISO8601DateFormatter()
            guard let start = iso.date(from: parts[2]),
                  let end = iso.date(from: parts[3]) else {
                throw PersonalConnectorError.invalidQuery("Start and end dates must be valid ISO-8601 timestamps.")
            }
            let location = parts.count >= 5 && !parts[4].isEmpty ? parts[4] : nil
            let targetGoogle = parts.count >= 6 && parts[5].lowercased() == "google"
            return .createEvent(title: parts[1], start: start, end: end, location: location, targetGoogle: targetGoogle)
        }

        let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
        let tokens = firstLine.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
        guard let verbToken = tokens.first else {
            throw PersonalConnectorError.invalidQuery("Missing connector verb.")
        }
        let verb = verbToken.lowercased()
        let arg = tokens.count > 1 ? String(tokens[1]).trimmingCharacters(in: .whitespacesAndNewlines) : nil

        switch verb {
        case "mail", "email", "inbox":
            return .mail(query: arg?.isEmpty == false ? arg : nil)
        case "calendar", "events", "schedule":
            let days = arg.flatMap { Int($0) } ?? 7
            return .calendar(days: max(1, min(90, days)))
        case "notes", "note":
            return .notes(query: arg?.isEmpty == false ? arg : nil)
        default:
            throw PersonalConnectorError.invalidQuery("Unsupported connector action '\(verb)'. Use mail, calendar, notes, create_note, or create_event.")
        }
    }

    private static func parseJSONAgentQuery(_ json: [String: Any]) throws -> ConnectorQueryAction {
        let action = (json["action"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let source = (json["source"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let rawQuery = (json["query"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let query: String? = (rawQuery?.isEmpty == false) ? rawQuery : nil

        let daysValue: Int? = {
            if let d = json["days"] as? Int { return d }
            if let s = json["days"] as? String, let d = Int(s) { return d }
            return nil
        }()

        if action == "create_note" {
            let title = (json["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let body = (json["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let folderRaw = (json["folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                throw PersonalConnectorError.invalidQuery("create_note requires a non-empty 'title'.")
            }
            return .createNote(title: title, body: body, folder: folderRaw?.isEmpty == false ? folderRaw : nil)
        }

        if action == "create_event" {
            let title = (json["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let startStr = (json["start"] as? String ?? json["start_date"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let endStr = (json["end"] as? String ?? json["end_date"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let iso = ISO8601DateFormatter()
            guard !title.isEmpty, let start = iso.date(from: startStr), let end = iso.date(from: endStr) else {
                throw PersonalConnectorError.invalidQuery("create_event requires 'title' and ISO-8601 'start'/'end' timestamps.")
            }
            let locationRaw = (json["location"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetGoogle = source.contains("google")
            return .createEvent(
                title: title,
                start: start,
                end: end,
                location: locationRaw?.isEmpty == false ? locationRaw : nil,
                targetGoogle: targetGoogle
            )
        }

        let cleanMailQuery: String? = {
            guard let q = query else { return nil }
            return ["mail", "email", "inbox", "messages", "all"].contains(q.lowercased()) ? nil : q
        }()

        let cleanNotesQuery: String? = {
            guard let q = query else { return nil }
            return ["notes", "note", "all"].contains(q.lowercased()) ? nil : q
        }()

        switch source {
        case "apple_mail", "gmail", "mail", "email", "inbox":
            return .mail(query: cleanMailQuery)
        case "apple_calendar", "google_calendar", "calendar", "events", "schedule":
            return .calendar(days: max(1, min(90, daysValue ?? 7)))
        case "apple_notes", "notes", "note":
            return .notes(query: cleanNotesQuery)
        default:
            break
        }

        switch action {
        case "mail", "email", "inbox":
            return .mail(query: cleanMailQuery)
        case "calendar", "events", "schedule", "upcoming":
            return .calendar(days: max(1, min(90, daysValue ?? 7)))
        case "notes", "note":
            return .notes(query: cleanNotesQuery)
        case "list", "search", "read", "":
            if let lowerQ = query?.lowercased() {
                if ["calendar", "events", "schedule", "upcoming"].contains(lowerQ) {
                    return .calendar(days: max(1, min(90, daysValue ?? 7)))
                }
                if ["notes", "note"].contains(lowerQ) {
                    return .notes(query: nil)
                }
            }
            return .mail(query: cleanMailQuery)
        default:
            throw PersonalConnectorError.invalidQuery("Unsupported connector action '\(action)'. Use mail, calendar, notes, list, search, upcoming, create_note, or create_event.")
        }
    }

    public func executeAgentQuery(
        _ rawBlock: String,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async -> String {
        do {
            let action = try Self.parseAgentQuery(rawBlock)
            switch action {
            case .mail(let query):
                let result = await fetchMail(query: query, config: config, secretStore: secretStore)
                return Self.formatMailSummary(result.items, warnings: result.warnings, query: query)

            case .calendar(let days):
                let result = await fetchCalendarEvents(days: days, config: config, secretStore: secretStore)
                return Self.formatCalendarSummary(result.items, warnings: result.warnings, days: days)

            case .notes(let query):
                let result = await fetchNotes(query: query, config: config)
                return Self.formatNotesSummary(result.items, warnings: result.warnings, query: query)

            case .createNote(let title, let body, let folder):
                let created = try await createNote(title: title, body: body, folder: folder, config: config)
                return "Created Apple Note '\(created.title)' in folder '\(created.folder)'."

            case .createEvent(let title, let start, let end, let location, let targetGoogle):
                let created = try await createCalendarEvent(
                    title: title,
                    startDate: start,
                    endDate: end,
                    location: location,
                    targetGoogle: targetGoogle,
                    config: config,
                    secretStore: secretStore
                )
                return "Created \(created.source.displayName) event '\(created.title)' starting \(Self.shortDateTime(created.startDate))."
            }
        } catch {
            return "Connector error: \(error.localizedDescription)"
        }
    }

    // MARK: - System Prompt Injection

    public static func buildPromptSection(config: PersonalConnectorsPluginConfig) -> String {
        guard config.enabled, config.injectContextIntoAgent, config.hasAnySourceEnabled else {
            return ""
        }

        var enabledSources: [String] = []
        if config.appleMailEnabled { enabledSources.append("Apple Mail") }
        if config.gmailEnabled { enabledSources.append("Gmail") }
        if config.appleCalendarEnabled { enabledSources.append("Apple Calendar") }
        if config.googleCalendarEnabled { enabledSources.append("Google Calendar") }
        if config.appleNotesEnabled { enabledSources.append("Apple Notes") }

        var lines: [String] = [
            "You HAVE access to the user's connected personal sources (\(enabledSources.joined(separator: ", "))) via the Mail, Calendar & Notes plugin.",
            "To query connected sources, output ONLY the block:",
            "[[CONNECTOR_QUERY]]",
            "<query>",
            "[[/CONNECTOR_QUERY]]",
            "Supported queries:",
            "- `mail [account:<name-or-email>] [optional search terms]` — list or search recent emails across all connected Apple Mail accounts and Gmail.",
            "- `calendar [days]` — list upcoming events for the next N days (default 7) across Apple Calendar and Google Calendar.",
            "- `notes [optional search terms]` — list or search Apple Notes."
        ]

        if !config.readOnlyEnforced {
            lines.append("- `create_note | <title> | <body> [| <folder>]` — create a new Apple Note.")
            lines.append("- `create_event | <title> | <ISO8601 start> | <ISO8601 end> [| <location>] [| google|apple]` — create a calendar event.")
        } else {
            lines.append("Note: Read-only mode is enforced for connectors; do not attempt to create notes or calendar events.")
        }

        lines.append("After receiving [CONNECTOR_RESULT], synthesize a concise, helpful answer for the user.")
        return lines.joined(separator: "\n")
    }

    // MARK: - Human-Readable Formatters

    public static func formatMailSummary(
        _ messages: [ConnectorMailMessage],
        warnings: [String],
        query: String?
    ) -> String {
        var lines: [String] = []
        let heading = query.map { "Mail results for '\($0)' (\(messages.count)):" } ?? "Recent mail (\(messages.count)):"
        lines.append(heading)

        if messages.isEmpty {
            lines.append("No matching emails found.")
        } else {
            for msg in messages.prefix(15) {
                let unreadMark = msg.isUnread ? "[UNREAD] " : ""
                let dateStr = msg.date.map { " · \(shortDateTime($0))" } ?? ""
                let sourceBadge = msg.account.map { "\(msg.source.shortBadge) · \($0)" } ?? msg.source.shortBadge
                lines.append("• [\(sourceBadge)] \(unreadMark)\(msg.subject) — \(msg.sender)\(dateStr)")
                if !msg.snippet.isEmpty {
                    lines.append("  \(msg.snippet.prefix(140))")
                }
            }
        }

        if !warnings.isEmpty {
            lines.append("")
            lines.append("Warnings:")
            for w in warnings {
                lines.append("- \(w)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatCalendarSummary(
        _ events: [ConnectorCalendarEvent],
        warnings: [String],
        days: Int
    ) -> String {
        var lines: [String] = ["Upcoming events (next \(days) days · \(events.count)):"]

        if events.isEmpty {
            lines.append("No upcoming events found.")
        } else {
            for ev in events.prefix(20) {
                let timeLabel = ev.isAllDay
                    ? "\(shortDate(ev.startDate)) (All day)"
                    : "\(shortDateTime(ev.startDate)) – \(shortTime(ev.endDate))"
                let loc = ev.location.map { " @ \($0)" } ?? ""
                lines.append("• [\(ev.source.shortBadge)] \(timeLabel): \(ev.title)\(loc)")
            }
        }

        if !warnings.isEmpty {
            lines.append("")
            lines.append("Warnings:")
            for w in warnings {
                lines.append("- \(w)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatNotesSummary(
        _ notes: [ConnectorNoteItem],
        warnings: [String],
        query: String?
    ) -> String {
        var lines: [String] = []
        let heading = query.map { "Apple Notes matching '\($0)' (\(notes.count)):" } ?? "Recent Apple Notes (\(notes.count)):"
        lines.append(heading)

        if notes.isEmpty {
            lines.append("No matching notes found.")
        } else {
            for note in notes.prefix(15) {
                let mod = note.modifiedAt.map { " · \(shortDateTime($0))" } ?? ""
                lines.append("• [\(note.folder)] \(note.title)\(mod)")
                if !note.bodyPreview.isEmpty {
                    lines.append("  \(note.bodyPreview.prefix(140))")
                }
            }
        }

        if !warnings.isEmpty {
            lines.append("")
            lines.append("Warnings:")
            for w in warnings {
                lines.append("- \(w)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func shortDateTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm"
        return f.string(from: date)
    }

    private static func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f.string(from: date)
    }

    private static func shortTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
