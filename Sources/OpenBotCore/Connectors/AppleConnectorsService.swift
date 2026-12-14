import EventKit
import Foundation

// MARK: - Script Runner Abstraction (Injectable for Unit Tests)

public protocol AppleScriptExecuting: Sendable {
    func runJXA(_ script: String) async throws -> String
}

public struct ProcessAppleScriptExecutor: AppleScriptExecuting, Sendable {
    public init() {}

    public func runJXA(_ script: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-l", "JavaScript", "-"]

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()

            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            process.terminationHandler = { proc in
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
                continuation.resume(throwing: PersonalConnectorError.appleScriptFailed(error.localizedDescription))
            }
        }
    }
}

// MARK: - Apple Connectors Service (Mail, Calendar via EventKit, Notes)

public final class AppleConnectorsService: @unchecked Sendable {
    private let scriptExecutor: AppleScriptExecuting
    private let eventStoreLock = NSLock()
    private var cachedEventStore: EKEventStore?

    public init(scriptExecutor: AppleScriptExecuting = ProcessAppleScriptExecutor()) {
        self.scriptExecutor = scriptExecutor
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

    // MARK: - Apple Mail (JXA)

    public func fetchMail(query: String? = nil, limit: Int = 15, sent: Bool = false) async throws -> [ConnectorMailMessage] {
        let clampedLimit = max(1, min(50, limit))
        let script = Self.buildFetchAppleMailScript(query: query, limit: clampedLimit, sent: sent)
        let raw = try await scriptExecutor.runJXA(script)
        return try Self.parseAppleMailJSON(raw)
    }

    public static func buildFetchAppleMailScript(query: String?, limit: Int, sent: Bool = false) -> String {
        let queryLiteral = jsonStringLiteral(query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        return """
        (() => {
          const mail = Application("Mail");
          const query = \(queryLiteral);
          const limit = \(limit);
          const results = [];
          const inbox = mail.\(sent ? "sentMailbox" : "inbox");
          const messages = inbox.messages();
          const maxScan = Math.min(messages.length, Math.max(limit * 4, 40));
          for (let i = 0; i < maxScan && results.length < limit; i++) {
            try {
              const m = messages[i];
              const subject = String(m.subject() || "(No Subject)");
              const sender = String(m.sender() || "Unknown");
              const readStatus = Boolean(m.readStatus());
              let isoDate = null;
              try {
                const d = m.\(sent ? "dateSent" : "dateReceived")();
                if (d) isoDate = d.toISOString();
              } catch (_) {}
              let snippet = "";
              try {
                const content = String(m.content() || "").split(/\\n(?:>|On .+ wrote:)/)[0].replace(/\\s+/g, " ").trim();
                snippet = content.slice(0, 220);
              } catch (_) {}
              if (query.length > 0) {
                const hay = (subject + " " + sender + " " + snippet).toLowerCase();
                if (hay.indexOf(query) === -1) continue;
              }
              let msgId = String(i);
              try { msgId = String(m.id()); } catch (_) {}
              results.push({
                id: "apple-mail-" + msgId,
                subject: subject,
                sender: sender,
                dateISO: isoDate,
                snippet: snippet,
                isUnread: !readStatus,
                mailbox: "\(sent ? "Sent" : "Inbox")"
              });
            } catch (_) {}
          }
          return JSON.stringify(results);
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
        }

        do {
            let decoded = try JSONDecoder().decode([RawMailItem].self, from: data)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let fallbackFormatter = ISO8601DateFormatter()

            return decoded.map { item in
                let parsedDate = item.dateISO.flatMap { isoFormatter.date(from: $0) ?? fallbackFormatter.date(from: $0) }
                return ConnectorMailMessage(
                    id: item.id,
                    source: .appleMail,
                    subject: item.subject,
                    sender: item.sender,
                    date: parsedDate,
                    snippet: item.snippet ?? "",
                    isUnread: item.isUnread ?? false,
                    mailbox: item.mailbox ?? "Inbox"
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
