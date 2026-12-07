import Foundation
import Network

// MARK: - No-Agent Pre-Check Evaluator

public enum ProactivePreCheckOutcome: Equatable, Sendable {
    /// Pre-check exited 0 with non-empty output -> wake the LLM with this context.
    case triggered(output: String)
    /// Pre-check exited non-zero or returned empty stdout -> skip LLM turn (0 tokens spent).
    case skipped(reason: String)
    /// Pre-check command was rejected by the security policy.
    case blocked(reason: String)
}

/// Runs lightweight No-Agent Pre-Check scripts before waking the LLM for a proactive loop.
/// Enforces read-only/low-risk heuristics via `CommandRiskEvaluator` so unattended pre-checks
/// can never execute destructive or privileged commands.
public final class ProactivePreCheckEvaluator: Sendable {
    private let riskEvaluator: CommandRiskEvaluator
    private let timeoutSeconds: TimeInterval

    public init(
        riskEvaluator: CommandRiskEvaluator = CommandRiskEvaluator(),
        timeoutSeconds: TimeInterval = 15
    ) {
        self.riskEvaluator = riskEvaluator
        self.timeoutSeconds = max(1, min(timeoutSeconds, 60))
    }

    /// Validates whether a command is safe to run unattended as a No-Agent Pre-Check.
    public func validateSafety(command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty pre-check command." }

        let assessment = riskEvaluator.evaluateHeuristically(
            command: trimmed,
            securityConfig: CoreSecurityConfig(commandRiskCheckEnabled: true, autoApproveSafeReadOnly: true)
        )
        if assessment.level >= .high || assessment.verdict == .block {
            return "Blocked by risk policy (\(assessment.level.displayName)): \(assessment.summary)"
        }

        // Reject mutating filesystem/process commands in unattended pre-checks
        let lower = trimmed.lowercased()
        let forbiddenUnattended: [(String, String)] = [
            ("rm ", "file deletion"),
            ("mv ", "file move/rename"),
            ("chmod ", "permission change"),
            ("chown ", "ownership change"),
            ("kill ", "process termination"),
            ("pkill ", "process termination"),
            ("killall ", "process termination"),
            ("git push", "remote git push"),
            ("git reset", "git reset"),
            (" > ", "file redirection write"),
            (">>", "file redirection append")
        ]
        for (pattern, desc) in forbiddenUnattended where lower.contains(pattern) {
            return "Unattended No-Agent Pre-Check cannot perform \(desc)."
        }

        return nil
    }

    /// Executes the pre-check shell command if it passes safety validation.
    public func evaluate(command: String) async -> ProactivePreCheckOutcome {
        if let rejection = validateSafety(command: command) {
            return .blocked(reason: rejection)
        }

        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let timeout = self.timeoutSeconds

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", trimmed]

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                let finished = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in
                    finished.signal()
                }

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: .skipped(reason: "Pre-check launch failed: \(error.localizedDescription)"))
                    return
                }

                if finished.wait(timeout: .now() + timeout) == .timedOut {
                    process.terminate()
                    continuation.resume(returning: .skipped(reason: "Pre-check timed out after \(Int(timeout))s"))
                    return
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if process.terminationStatus != 0 {
                    continuation.resume(returning: .skipped(reason: "Pre-check exited with status \(process.terminationStatus)"))
                    return
                }

                guard !stdout.isEmpty else {
                    continuation.resume(returning: .skipped(reason: "No-agent pre-check returned no changes"))
                    return
                }

                let bounded = stdout.count > 4000 ? String(stdout.prefix(4000)) + "\n...[truncated]" : stdout
                continuation.resume(returning: .triggered(output: bounded))
            }
        }
    }
}

// MARK: - Local HTTP Webhook Receiver

public struct WebhookEvent: Equatable, Sendable {
    public let slug: String
    public let method: String
    public let headers: [String: String]
    public let body: String
    public let receivedAt: Date
    public let remoteEndpoint: String

    public init(
        slug: String,
        method: String = "POST",
        headers: [String: String] = [:],
        body: String = "",
        receivedAt: Date = Date(),
        remoteEndpoint: String = "127.0.0.1"
    ) {
        self.slug = slug
        self.method = method
        self.headers = headers
        self.body = body
        self.receivedAt = receivedAt
        self.remoteEndpoint = remoteEndpoint
    }

    /// Extracts bearer token from `Authorization: Bearer <token>` or `X-OpenBot-Webhook-Secret`.
    public var presentedSecret: String? {
        if let explicit = headers["x-openbot-webhook-secret"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        if let auth = headers["authorization"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           auth.lowercased().hasPrefix("bearer ") {
            let token = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            return token.isEmpty ? nil : token
        }
        return nil
    }
}

public struct WebhookDispatchResult: Equatable, Sendable {
    public let statusCode: Int
    public let message: String
    public let triggeredLoopIDs: [String]

    public init(statusCode: Int, message: String, triggeredLoopIDs: [String] = []) {
        self.statusCode = statusCode
        self.message = message
        self.triggeredLoopIDs = triggeredLoopIDs
    }
}

public enum WebhookReceiverError: Error, LocalizedError, Sendable {
    case invalidPort(UInt16)
    case listenerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPort(let p): return "Invalid webhook listener port: \(p)"
        case .listenerFailed(let msg): return "Webhook listener failed: \(msg)"
        }
    }
}

/// Localhost-bound HTTP/1.1 webhook receiver for Event-Driven Proactive Loops.
/// Listens strictly on `127.0.0.1` (`POST /webhooks/<slug>` and `GET /health`).
public final class WebhookReceiver: @unchecked Sendable {
    public static let defaultPort: UInt16 = 18790
    public static let maxRequestBytes: Int = 65_536

    public typealias EventHandler = @Sendable (WebhookEvent) async -> WebhookDispatchResult

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "ai.openbot.webhook-receiver", qos: .userInitiated)
    private var listener: NWListener?
    private var boundPort: UInt16?
    private var globalSecret: String?
    private var eventHandler: EventHandler?

    public init(globalSecret: String? = nil) {
        self.globalSecret = globalSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var actualPort: UInt16? {
        lock.lock()
        defer { lock.unlock() }
        return boundPort
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listener != nil
    }

    public func updateGlobalSecret(_ secret: String?) {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = secret?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.globalSecret = trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Starts listening on `127.0.0.1:<port>`. Pass `port: 0` to let the OS pick an ephemeral port (useful for tests).
    public func start(port: UInt16 = defaultPort, onEvent: @escaping EventHandler) async throws -> UInt16 {
        stop()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port
        if port == 0 {
            nwPort = .any
        } else if let specific = NWEndpoint.Port(rawValue: port) {
            nwPort = specific
        } else {
            throw WebhookReceiverError.invalidPort(port)
        }
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        let newListener = try NWListener(using: params)

        lock.withLock {
            self.eventHandler = onEvent
            self.listener = newListener
        }

        return try await withCheckedThrowingContinuation { continuation in
            let resumed = LockedFlag()

            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let resolvedPort = newListener.port?.rawValue ?? port
                    self?.lock.lock()
                    self?.boundPort = resolvedPort
                    self?.lock.unlock()
                    if resumed.setIfFalse() {
                        continuation.resume(returning: resolvedPort)
                    }
                case .failed(let error):
                    if resumed.setIfFalse() {
                        continuation.resume(throwing: WebhookReceiverError.listenerFailed(error.localizedDescription))
                    }
                case .cancelled:
                    if resumed.setIfFalse() {
                        continuation.resume(throwing: WebhookReceiverError.listenerFailed("Listener cancelled"))
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
        }
    }

    public func stop() {
        lock.lock()
        let active = listener
        listener = nil
        boundPort = nil
        lock.unlock()
        active?.cancel()
    }

    // MARK: - Constant-Time Token Verification

    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhs.count {
            diff |= lhs[i] ^ rhs[i]
        }
        return diff == 0
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveFullHTTPRequest(connection: connection, buffer: Data())
    }

    private func receiveFullHTTPRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            if accumulated.count > Self.maxRequestBytes {
                self.sendJSONResponse(
                    connection: connection,
                    statusCode: 413,
                    payload: ["ok": false, "error": "Payload too large"]
                )
                return
            }

            // Check if we have full HTTP headers + declared Content-Length body
            if let separatorRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated[..<separatorRange.lowerBound]
                let bodyStart = separatorRange.upperBound
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let expectedLength = Self.parseContentLength(from: headerText)
                let receivedBodyLength = accumulated.count - bodyStart

                if receivedBodyLength >= expectedLength || isComplete {
                    let bodyData = accumulated[bodyStart..<min(accumulated.count, bodyStart + expectedLength)]
                    self.processHTTPRequest(
                        headerText: headerText,
                        bodyData: Data(bodyData),
                        remoteEndpoint: String(describing: connection.endpoint),
                        connection: connection
                    )
                    return
                }
            }

            if isComplete {
                self.sendJSONResponse(
                    connection: connection,
                    statusCode: 400,
                    payload: ["ok": false, "error": "Malformed HTTP request"]
                )
                return
            }

            self.receiveFullHTTPRequest(connection: connection, buffer: accumulated)
        }
    }

    private func processHTTPRequest(
        headerText: String,
        bodyData: Data,
        remoteEndpoint: String,
        connection: NWConnection
    ) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendJSONResponse(connection: connection, statusCode: 400, payload: ["ok": false, "error": "Empty request"])
            return
        }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            sendJSONResponse(connection: connection, statusCode: 400, payload: ["ok": false, "error": "Invalid request line"])
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        if method == "GET" && path == "/health" {
            sendJSONResponse(connection: connection, statusCode: 200, payload: ["ok": true, "service": "openbot-webhooks"])
            return
        }

        guard method == "POST", path.hasPrefix("/webhooks/") else {
            sendJSONResponse(connection: connection, statusCode: 404, payload: ["ok": false, "error": "Use POST /webhooks/<slug> or GET /health"])
            return
        }

        let rawSlug = String(path.dropFirst("/webhooks/".count))
        let slug = ProactiveLoopCreateRequest.sanitizeWebhookSlug(rawSlug)
        guard !slug.isEmpty else {
            sendJSONResponse(connection: connection, statusCode: 400, payload: ["ok": false, "error": "Missing webhook slug"])
            return
        }

        let bodyString = String(data: bodyData, encoding: .utf8) ?? ""
        let event = WebhookEvent(
            slug: slug,
            method: method,
            headers: headers,
            body: bodyString,
            receivedAt: Date(),
            remoteEndpoint: remoteEndpoint
        )

        lock.lock()
        let configuredSecret = globalSecret
        let handler = eventHandler
        lock.unlock()

        if let configuredSecret, !configuredSecret.isEmpty {
            guard let presented = event.presentedSecret,
                  Self.constantTimeEquals(presented, configuredSecret) else {
                sendJSONResponse(connection: connection, statusCode: 401, payload: ["ok": false, "error": "Unauthorized webhook token"])
                return
            }
        }

        guard let handler else {
            sendJSONResponse(connection: connection, statusCode: 503, payload: ["ok": false, "error": "Webhook handler unavailable"])
            return
        }

        Task {
            let result = await handler(event)
            self.sendJSONResponse(
                connection: connection,
                statusCode: result.statusCode,
                payload: [
                    "ok": (200...299).contains(result.statusCode),
                    "message": result.message,
                    "triggered_loops": result.triggeredLoopIDs
                ]
            )
        }
    }

    private func sendJSONResponse(connection: NWConnection, statusCode: Int, payload: [String: Any]) {
        let bodyData = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        let statusText: String
        switch statusCode {
        case 200: statusText = "OK"
        case 202: statusText = "Accepted"
        case 400: statusText = "Bad Request"
        case 401: statusText = "Unauthorized"
        case 404: statusText = "Not Found"
        case 413: statusText = "Payload Too Large"
        case 503: statusText = "Service Unavailable"
        default: statusText = "Error"
        }

        let header = "HTTP/1.1 \(statusCode) \(statusText)\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var responseData = Data(header.utf8)
        responseData.append(bodyData)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func parseContentLength(from headerText: String) -> Int {
        for line in headerText.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let raw = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                if let val = Int(raw), val >= 0 {
                    return val
                }
            }
        }
        return 0
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func setIfFalse() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if value { return false }
        value = true
        return true
    }
}
