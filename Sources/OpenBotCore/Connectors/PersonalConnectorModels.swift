import Foundation

// MARK: - Connector Source

public enum ConnectorSource: String, Codable, CaseIterable, Sendable, Identifiable {
    case appleMail = "apple_mail"
    case appleCalendar = "apple_calendar"
    case appleNotes = "apple_notes"
    case gmail = "gmail"
    case googleCalendar = "google_calendar"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleMail: "Apple Mail"
        case .appleCalendar: "Apple Calendar"
        case .appleNotes: "Apple Notes"
        case .gmail: "Gmail"
        case .googleCalendar: "Google Calendar"
        }
    }

    public var shortBadge: String {
        switch self {
        case .appleMail: "Apple Mail"
        case .appleCalendar: "Apple Cal"
        case .appleNotes: "Apple Notes"
        case .gmail: "Gmail"
        case .googleCalendar: "Google Cal"
        }
    }

    public var systemImage: String {
        switch self {
        case .appleMail: "envelope"
        case .appleCalendar: "calendar"
        case .appleNotes: "note.text"
        case .gmail: "envelope.badge"
        case .googleCalendar: "calendar.badge.clock"
        }
    }

    public var isGoogle: Bool {
        self == .gmail || self == .googleCalendar
    }
}

// MARK: - Mail, Calendar, and Notes Items

public struct ConnectorMailMessage: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let source: ConnectorSource
    public let subject: String
    public let sender: String
    public let date: Date?
    public let snippet: String
    public let isUnread: Bool
    public let mailbox: String

    public init(
        id: String,
        source: ConnectorSource,
        subject: String,
        sender: String,
        date: Date? = nil,
        snippet: String = "",
        isUnread: Bool = false,
        mailbox: String = "INBOX"
    ) {
        self.id = id
        self.source = source
        self.subject = subject
        self.sender = sender
        self.date = date
        self.snippet = snippet
        self.isUnread = isUnread
        self.mailbox = mailbox
    }
}

public struct ConnectorCalendarEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let source: ConnectorSource
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let location: String?
    public let calendarName: String
    public let notes: String?

    public init(
        id: String,
        source: ConnectorSource,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        calendarName: String = "Primary",
        notes: String? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.calendarName = calendarName
        self.notes = notes
    }
}

public struct ConnectorNoteItem: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let source: ConnectorSource
    public let title: String
    public let folder: String
    public let bodyPreview: String
    public let modifiedAt: Date?

    public init(
        id: String,
        source: ConnectorSource = .appleNotes,
        title: String,
        folder: String = "Notes",
        bodyPreview: String = "",
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.folder = folder
        self.bodyPreview = bodyPreview
        self.modifiedAt = modifiedAt
    }
}

// MARK: - Sync & Permission Snapshot

public enum AppleCalendarPermissionState: String, Codable, Equatable, Sendable {
    case notDetermined = "Not requested"
    case fullAccess = "Full Access"
    case writeOnly = "Write Only"
    case denied = "Denied"
    case restricted = "Restricted"

    public var isReadable: Bool {
        self == .fullAccess
    }
}

public struct PersonalConnectorsSyncResult: Equatable, Sendable {
    public let mail: [ConnectorMailMessage]
    public let events: [ConnectorCalendarEvent]
    public let notes: [ConnectorNoteItem]
    public let warnings: [String]
    public let syncedAt: Date

    public init(
        mail: [ConnectorMailMessage] = [],
        events: [ConnectorCalendarEvent] = [],
        notes: [ConnectorNoteItem] = [],
        warnings: [String] = [],
        syncedAt: Date = Date()
    ) {
        self.mail = mail
        self.events = events
        self.notes = notes
        self.warnings = warnings
        self.syncedAt = syncedAt
    }
}

// MARK: - Google OAuth Models

public struct GoogleOAuthPKCEChallenge: Equatable, Sendable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let state: String

    public init(codeVerifier: String, codeChallenge: String, state: String) {
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.state = state
    }
}

public struct GoogleOAuthTokenResponse: Codable, Equatable, Sendable {
    public let accessToken: String
    public let expiresIn: Int?
    public let refreshToken: String?
    public let scope: String?
    public let tokenType: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
        case tokenType = "token_type"
    }

    public init(
        accessToken: String,
        expiresIn: Int? = nil,
        refreshToken: String? = nil,
        scope: String? = nil,
        tokenType: String? = "Bearer"
    ) {
        self.accessToken = accessToken
        self.expiresIn = expiresIn
        self.refreshToken = refreshToken
        self.scope = scope
        self.tokenType = tokenType
    }
}

// MARK: - Agent Query Models

public enum ConnectorQueryAction: Equatable, Sendable {
    case mail(query: String?)
    case calendar(days: Int)
    case notes(query: String?)
    case createNote(title: String, body: String, folder: String?)
    case createEvent(title: String, start: Date, end: Date, location: String?, targetGoogle: Bool)
}

// MARK: - Connector Errors

public enum PersonalConnectorError: Error, LocalizedError, Equatable, Sendable {
    case pluginDisabled
    case readOnlyEnforced(String)
    case appleScriptFailed(String)
    case invalidScriptOutput(String)
    case appleCalendarAccessDenied
    case googleClientIDMissing
    case googleNotAuthenticated
    case googleOAuthFailed(String)
    case googleAPIError(Int, String)
    case invalidQuery(String)

    public var errorDescription: String? {
        switch self {
        case .pluginDisabled:
            return "Mail, Calendar & Notes plugin is disabled."
        case .readOnlyEnforced(let action):
            return "Read-only mode is enforced. Disable read-only in Connectors settings to allow \(action)."
        case .appleScriptFailed(let message):
            return "macOS Automation failed: \(message)"
        case .invalidScriptOutput(let detail):
            return "Could not parse macOS connector output: \(detail)"
        case .appleCalendarAccessDenied:
            return "Apple Calendar access is not granted. Enable OpenBot in System Settings → Privacy & Security → Calendars."
        case .googleClientIDMissing:
            return "Google OAuth Client ID is missing. Add a Desktop OAuth Client ID from Google Cloud Console."
        case .googleNotAuthenticated:
            return "Google account is not connected. Click 'Sign in with Google' in Connectors settings."
        case .googleOAuthFailed(let detail):
            return "Google OAuth error: \(detail)"
        case .googleAPIError(let code, let detail):
            return "Google API error (HTTP \(code)): \(detail)"
        case .invalidQuery(let detail):
            return "Invalid connector query: \(detail)"
        }
    }
}
