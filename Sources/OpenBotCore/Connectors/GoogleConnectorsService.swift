import CryptoKit
import Foundation
import Network

// MARK: - HTTP Transport Abstraction (Injectable for Unit Tests)

public protocol ConnectorHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionConnectorTransport: ConnectorHTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PersonalConnectorError.googleAPIError(-1, "Invalid HTTP response")
        }
        return (data, http)
    }
}

// MARK: - Google Workspace Connectors Service (OAuth 2.0 PKCE + Gmail + Google Calendar)

public final class GoogleConnectorsService: Sendable {
    public static let oauthAuthorizeEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let oauthTokenEndpoint = "https://oauth2.googleapis.com/token"
    public static let userInfoEndpoint = "https://www.googleapis.com/oauth2/v2/userinfo"
    public static let gmailBaseURL = "https://gmail.googleapis.com/gmail/v1/users/me"
    public static let calendarBaseURL = "https://www.googleapis.com/calendar/v3/calendars/primary"

    private let transport: ConnectorHTTPTransport

    public init(transport: ConnectorHTTPTransport = URLSessionConnectorTransport()) {
        self.transport = transport
    }

    // MARK: - PKCE & Authorization URL

    public static func generatePKCEChallenge() -> GoogleOAuthPKCEChallenge {
        let verifierBytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        let codeVerifier = base64URLEncode(Data(verifierBytes))
        let digest = SHA256.hash(data: Data(codeVerifier.utf8))
        let codeChallenge = base64URLEncode(Data(digest))
        let stateBytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
        let state = base64URLEncode(Data(stateBytes))
        return GoogleOAuthPKCEChallenge(
            codeVerifier: codeVerifier,
            codeChallenge: codeChallenge,
            state: state
        )
    }

    public static func oauthScopes(readOnly: Bool) -> [String] {
        if readOnly {
            return [
                "https://www.googleapis.com/auth/userinfo.email",
                "https://www.googleapis.com/auth/gmail.readonly",
                "https://www.googleapis.com/auth/calendar.readonly"
            ]
        } else {
            return [
                "https://www.googleapis.com/auth/userinfo.email",
                "https://www.googleapis.com/auth/gmail.readonly",
                "https://www.googleapis.com/auth/calendar.events"
            ]
        }
    }

    public static func buildAuthorizationURL(
        clientID: String,
        redirectURI: String,
        pkce: GoogleOAuthPKCEChallenge,
        readOnly: Bool
    ) throws -> URL {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw PersonalConnectorError.googleClientIDMissing
        }

        var components = URLComponents(string: oauthAuthorizeEndpoint)
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: oauthScopes(readOnly: readOnly).joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        guard let url = components?.url else {
            throw PersonalConnectorError.googleOAuthFailed("Failed to construct Google OAuth URL.")
        }
        return url
    }

    // MARK: - Loopback OAuth Sign-In Flow

    /// Starts an ephemeral localhost HTTP listener, invokes `openAuthURL` so the user completes
    /// Google Sign-In in their browser, exchanges the authorization code for tokens, and stores
    /// them securely in `secretStore`. Returns the connected Google email address.
    public func performInteractiveOAuth(
        clientID: String,
        clientSecret: String?,
        readOnly: Bool,
        secretStore: SecretStore,
        openAuthURL: @Sendable (URL) async -> Void
    ) async throws -> String {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw PersonalConnectorError.googleClientIDMissing
        }

        let pkce = Self.generatePKCEChallenge()
        let loopback = GoogleOAuthLoopbackServer(expectedState: pkce.state)
        let port = try await loopback.start()
        let redirectURI = "http://127.0.0.1:\(port)/callback"

        let authURL = try Self.buildAuthorizationURL(
            clientID: trimmedClientID,
            redirectURI: redirectURI,
            pkce: pkce,
            readOnly: readOnly
        )

        await openAuthURL(authURL)

        let code = try await loopback.waitForCode(timeoutSeconds: 180)
        let tokens = try await exchangeAuthorizationCode(
            code: code,
            clientID: trimmedClientID,
            clientSecret: clientSecret,
            redirectURI: redirectURI,
            codeVerifier: pkce.codeVerifier
        )

        try secretStore.saveSecret(tokens.accessToken, for: .googleOAuthAccessToken)
        if let refresh = tokens.refreshToken, !refresh.isEmpty {
            try secretStore.saveSecret(refresh, for: .googleOAuthRefreshToken)
        }

        let email = (try? await fetchAccountEmail(accessToken: tokens.accessToken)) ?? ""
        return email
    }

    public func exchangeAuthorizationCode(
        code: String,
        clientID: String,
        clientSecret: String?,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> GoogleOAuthTokenResponse {
        var params: [String: String] = [
            "client_id": clientID,
            "code": code,
            "code_verifier": codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params["client_secret"] = secret
        }
        return try await postTokenRequest(params: params)
    }

    public func refreshAccessToken(
        clientID: String,
        clientSecret: String?,
        refreshToken: String
    ) async throws -> GoogleOAuthTokenResponse {
        var params: [String: String] = [
            "client_id": clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params["client_secret"] = secret
        }
        return try await postTokenRequest(params: params)
    }

    private func postTokenRequest(params: [String: String]) async throws -> GoogleOAuthTokenResponse {
        guard let url = URL(string: Self.oauthTokenEndpoint) else {
            throw PersonalConnectorError.googleOAuthFailed("Invalid token endpoint URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formURLEncodedBody(params)

        let (data, http) = try await transport.data(for: request)
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw PersonalConnectorError.googleOAuthFailed("HTTP \(http.statusCode): \(body.prefix(240))")
        }

        do {
            return try JSONDecoder().decode(GoogleOAuthTokenResponse.self, from: data)
        } catch {
            throw PersonalConnectorError.googleOAuthFailed("Failed to decode token response: \(error.localizedDescription)")
        }
    }

    // MARK: - Account Profile

    public func fetchAccountEmail(accessToken: String) async throws -> String {
        guard let url = URL(string: Self.userInfoEndpoint) else { return "" }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, http) = try await transport.data(for: request)
        guard (200..<300).contains(http.statusCode) else {
            throw PersonalConnectorError.googleAPIError(http.statusCode, "Failed to fetch Google user profile.")
        }

        struct UserInfo: Decodable {
            let email: String?
        }
        let info = try JSONDecoder().decode(UserInfo.self, from: data)
        return info.email ?? ""
    }

    // MARK: - Gmail API v1

    public func fetchGmailMessages(
        query: String? = nil,
        limit: Int = 15,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async throws -> [ConnectorMailMessage] {
        let clampedLimit = max(1, min(30, limit))
        var components = URLComponents(string: "\(Self.gmailBaseURL)/messages")
        var queryItems = [URLQueryItem(name: "maxResults", value: "\(clampedLimit)")]
        if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: q))
        } else {
            queryItems.append(URLQueryItem(name: "labelIds", value: "INBOX"))
        }
        components?.queryItems = queryItems

        guard let listURL = components?.url else { return [] }
        let listData = try await authorizedRequest(url: listURL, config: config, secretStore: secretStore)

        struct GmailListResponse: Decodable {
            struct MessageRef: Decodable { let id: String }
            let messages: [MessageRef]?
        }

        let list = try JSONDecoder().decode(GmailListResponse.self, from: listData)
        guard let refs = list.messages, !refs.isEmpty else {
            return []
        }

        var results: [ConnectorMailMessage] = []
        for ref in refs.prefix(clampedLimit) {
            var msgComp = URLComponents(string: "\(Self.gmailBaseURL)/messages/\(ref.id)")
            msgComp?.queryItems = [
                URLQueryItem(name: "format", value: "metadata"),
                URLQueryItem(name: "metadataHeaders", value: "Subject"),
                URLQueryItem(name: "metadataHeaders", value: "From"),
                URLQueryItem(name: "metadataHeaders", value: "Date")
            ]
            guard let msgURL = msgComp?.url else { continue }
            if let msgData = try? await authorizedRequest(url: msgURL, config: config, secretStore: secretStore),
               let parsed = try? Self.decodeGmailMessage(data: msgData) {
                results.append(parsed)
            }
        }
        return results
    }

    public static func decodeGmailMessage(data: Data) throws -> ConnectorMailMessage {
        struct RawGmailMessage: Decodable {
            struct Header: Decodable {
                let name: String
                let value: String
            }
            struct Payload: Decodable {
                let headers: [Header]?
            }
            let id: String
            let labelIds: [String]?
            let snippet: String?
            let internalDate: String?
            let payload: Payload?
        }

        let raw = try JSONDecoder().decode(RawGmailMessage.self, from: data)
        let headers = raw.payload?.headers ?? []
        let subject = headers.first { $0.name.caseInsensitiveCompare("Subject") == .orderedSame }?.value ?? "(No Subject)"
        let sender = headers.first { $0.name.caseInsensitiveCompare("From") == .orderedSame }?.value ?? "Unknown"
        let labels = Set(raw.labelIds ?? [])
        let date: Date? = raw.internalDate.flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0 / 1000.0) }

        return ConnectorMailMessage(
            id: "gmail-\(raw.id)",
            source: .gmail,
            subject: subject,
            sender: sender,
            date: date,
            snippet: raw.snippet ?? "",
            isUnread: labels.contains("UNREAD"),
            mailbox: labels.contains("SENT") ? "Sent" : labels.contains("INBOX") ? "Inbox" : (raw.labelIds?.first ?? "Mail")
        )
    }

    // MARK: - Google Calendar API v3

    public func fetchCalendarEvents(
        lookaheadDays: Int = 7,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async throws -> [ConnectorCalendarEvent] {
        let clampedDays = max(1, min(90, lookaheadDays))
        let now = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: clampedDays, to: now)
            ?? now.addingTimeInterval(TimeInterval(clampedDays * 86_400))

        let iso = ISO8601DateFormatter()
        var components = URLComponents(string: "\(Self.calendarBaseURL)/events")
        components?.queryItems = [
            URLQueryItem(name: "timeMin", value: iso.string(from: now)),
            URLQueryItem(name: "timeMax", value: iso.string(from: end)),
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "maxResults", value: "50")
        ]

        guard let url = components?.url else { return [] }
        let data = try await authorizedRequest(url: url, config: config, secretStore: secretStore)
        return try Self.decodeGoogleCalendarEvents(data: data)
    }

    public func createCalendarEvent(
        title: String,
        startDate: Date,
        endDate: Date,
        location: String? = nil,
        notes: String? = nil,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async throws -> ConnectorCalendarEvent {
        guard let url = URL(string: "\(Self.calendarBaseURL)/events") else {
            throw PersonalConnectorError.googleAPIError(-1, "Invalid Google Calendar URL")
        }
        let iso = ISO8601DateFormatter()
        var payload: [String: Any] = [
            "summary": title,
            "start": ["dateTime": iso.string(from: startDate)],
            "end": ["dateTime": iso.string(from: max(endDate, startDate.addingTimeInterval(1800)))]
        ]
        if let location, !location.isEmpty {
            payload["location"] = location
        }
        if let notes, !notes.isEmpty {
            payload["description"] = notes
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let responseData = try await authorizedRequest(
            url: url,
            method: "POST",
            body: bodyData,
            config: config,
            secretStore: secretStore
        )

        struct CreatedEvent: Decodable { let id: String? }
        let created = try? JSONDecoder().decode(CreatedEvent.self, from: responseData)
        return ConnectorCalendarEvent(
            id: "gcal-\(created?.id ?? UUID().uuidString)",
            source: .googleCalendar,
            title: title,
            startDate: startDate,
            endDate: max(endDate, startDate.addingTimeInterval(1800)),
            isAllDay: false,
            location: location,
            calendarName: "Google Calendar",
            notes: notes
        )
    }

    public static func decodeGoogleCalendarEvents(data: Data) throws -> [ConnectorCalendarEvent] {
        struct RawResponse: Decodable {
            struct DateSlot: Decodable {
                let dateTime: String?
                let date: String?
            }
            struct EventItem: Decodable {
                let id: String
                let summary: String?
                let location: String?
                let description: String?
                let start: DateSlot?
                let end: DateSlot?
            }
            let summary: String?
            let items: [EventItem]?
        }

        let decoded = try JSONDecoder().decode(RawResponse.self, from: data)
        let calName = decoded.summary?.isEmpty == false ? decoded.summary! : "Google Calendar"

        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStandard = ISO8601DateFormatter()
        let dateOnlyFormatter = DateFormatter()
        dateOnlyFormatter.dateFormat = "yyyy-MM-dd"
        dateOnlyFormatter.timeZone = TimeZone.current

        func parseSlot(_ slot: RawResponse.DateSlot?) -> (Date, Bool)? {
            guard let slot else { return nil }
            if let dt = slot.dateTime,
               let parsed = isoFractional.date(from: dt) ?? isoStandard.date(from: dt) {
                return (parsed, false)
            }
            if let d = slot.date, let parsed = dateOnlyFormatter.date(from: d) {
                return (parsed, true)
            }
            return nil
        }

        return (decoded.items ?? []).compactMap { item in
            guard let (start, isAllDay) = parseSlot(item.start) else { return nil }
            let end = parseSlot(item.end)?.0 ?? start.addingTimeInterval(3600)
            return ConnectorCalendarEvent(
                id: "gcal-\(item.id)",
                source: .googleCalendar,
                title: item.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? item.summary!
                    : "(No Title)",
                startDate: start,
                endDate: end,
                isAllDay: isAllDay,
                location: item.location,
                calendarName: calName,
                notes: item.description.map { String($0.prefix(240)) }
            )
        }
    }

    // MARK: - Authorized Request with Automatic Refresh

    private func authorizedRequest(
        url: URL,
        method: String = "GET",
        body: Data? = nil,
        config: PersonalConnectorsPluginConfig,
        secretStore: SecretStore
    ) async throws -> Data {
        var token = try secretStore.loadSecret(for: .googleOAuthAccessToken)
        if token == nil || token?.isEmpty == true {
            if let refresh = try secretStore.loadSecret(for: .googleOAuthRefreshToken),
               !config.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let clientSecret = try? secretStore.loadSecret(for: .googleOAuthClientSecret)
                let refreshed = try await refreshAccessToken(
                    clientID: config.googleClientID,
                    clientSecret: clientSecret,
                    refreshToken: refresh
                )
                try secretStore.saveSecret(refreshed.accessToken, for: .googleOAuthAccessToken)
                token = refreshed.accessToken
            } else {
                throw PersonalConnectorError.googleNotAuthenticated
            }
        }

        guard let activeToken = token else {
            throw PersonalConnectorError.googleNotAuthenticated
        }

        func makeRequest(with bearer: String) -> URLRequest {
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            if let body {
                req.httpBody = body
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            return req
        }

        let (data, http) = try await transport.data(for: makeRequest(with: activeToken))
        if http.statusCode == 401,
           let refresh = try secretStore.loadSecret(for: .googleOAuthRefreshToken),
           !config.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clientSecret = try? secretStore.loadSecret(for: .googleOAuthClientSecret)
            let refreshed = try await refreshAccessToken(
                clientID: config.googleClientID,
                clientSecret: clientSecret,
                refreshToken: refresh
            )
            try secretStore.saveSecret(refreshed.accessToken, for: .googleOAuthAccessToken)

            let (retryData, retryHTTP) = try await transport.data(for: makeRequest(with: refreshed.accessToken))
            guard (200..<300).contains(retryHTTP.statusCode) else {
                let msg = String(data: retryData, encoding: .utf8) ?? ""
                throw PersonalConnectorError.googleAPIError(retryHTTP.statusCode, String(msg.prefix(240)))
            }
            return retryData
        }

        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw PersonalConnectorError.googleAPIError(http.statusCode, String(msg.prefix(240)))
        }
        return data
    }

    // MARK: - Helpers

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func formURLEncodedBody(_ params: [String: String]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let encoded = params
            .sorted { $0.key < $1.key }
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
        return encoded.data(using: .utf8)
    }
}

// MARK: - Local Loopback HTTP Callback Server for Google OAuth 2.0

private final class GoogleOAuthLoopbackServer: @unchecked Sendable {
    private let expectedState: String
    private let queue = DispatchQueue(label: "io.openbot.google-oauth-loopback")
    private let lock = NSLock()
    private var listener: NWListener?
    private var startResumed = false
    private var codeContinuation: CheckedContinuation<String, Error>?
    private var receivedResult: Result<String, Error>?

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue, self.markStartResumed() {
                        continuation.resume(returning: port)
                    }
                case .failed(let err):
                    if self.markStartResumed() {
                        self.stop()
                        continuation.resume(throwing: PersonalConnectorError.googleOAuthFailed(err.localizedDescription))
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
        }
    }

    private func markStartResumed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !startResumed else { return false }
        startResumed = true
        return true
    }

    func waitForCode(timeoutSeconds: UInt64) async throws -> String {
        defer { stop() }

        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    self.lock.lock()
                    if let result = self.receivedResult {
                        self.lock.unlock()
                        continuation.resume(with: result)
                    } else {
                        self.codeContinuation = continuation
                        self.lock.unlock()
                    }
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
                throw PersonalConnectorError.googleOAuthFailed("Timed out waiting for Google Sign-In callback.")
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let requestText = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let path = parts.count >= 2 ? String(parts[1]) : "/"

            let outcome: Result<String, Error>
            let responseHTML: String

            if let comps = URLComponents(string: "http://127.0.0.1\(path)"),
               let items = comps.queryItems {
                let state = items.first(where: { $0.name == "state" })?.value
                let errorParam = items.first(where: { $0.name == "error" })?.value
                let code = items.first(where: { $0.name == "code" })?.value

                if let errorParam {
                    outcome = .failure(PersonalConnectorError.googleOAuthFailed("Google denied access: \(errorParam)"))
                    responseHTML = "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Google Sign-In Cancelled</h2><p>You can close this tab and return to OpenBot.</p></body></html>"
                } else if state != self.expectedState {
                    outcome = .failure(PersonalConnectorError.googleOAuthFailed("OAuth state mismatch."))
                    responseHTML = "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>State Mismatch</h2><p>Please try signing in again from OpenBot.</p></body></html>"
                } else if let code, !code.isEmpty {
                    outcome = .success(code)
                    responseHTML = "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Connected to OpenBot</h2><p>Google Mail &amp; Calendar authorization succeeded. You may close this tab.</p></body></html>"
                } else {
                    outcome = .failure(PersonalConnectorError.googleOAuthFailed("Missing authorization code in callback."))
                    responseHTML = "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Authorization Failed</h2><p>No authorization code was received.</p></body></html>"
                }
            } else {
                outcome = .failure(PersonalConnectorError.googleOAuthFailed("Invalid callback request."))
                responseHTML = "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Invalid Request</h2></body></html>"
            }

            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n\(responseHTML)"
            connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })

            self.finish(with: outcome)
        }
    }

    private func finish(with result: Result<String, Error>) {
        lock.lock()
        guard receivedResult == nil else {
            lock.unlock()
            return
        }
        receivedResult = result
        let continuation = codeContinuation
        codeContinuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}
