import Foundation
import CryptoKit

public enum WebMonitorError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL(String)
    case blockedPrivateHost(String)
    case invalidCondition(String)
    case maxMonitorsReached(Int)
    case monitorNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let msg): return msg
        case .blockedPrivateHost(let host): return "Blocked private or loopback host '\(host)'."
        case .invalidCondition(let msg): return msg
        case .maxMonitorsReached(let limit): return "Maximum active website monitors reached (\(limit)). Delete or pause one first."
        case .monitorNotFound(let id): return "Website monitor '\(id)' not found."
        }
    }
}

/// Zero-token proactive Website Monitor service.
/// Polls public HTTP/HTTPS pages on configurable schedules using conditional GET (`ETag` / `Last-Modified`),
/// evaluates keyword appearance/disappearance, content diffs, regex/numeric thresholds, and HTTP status changes,
/// and persists baselines in `~/Library/Application Support/OpenBot/web_monitors.json`.
public final class WebMonitorService: @unchecked Sendable {
    public typealias HTTPFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public static let maxMonitors = 50
    public static let minIntervalSeconds = 60
    public static let maxSnapshotCharacters = 16_000
    public static let maxDownloadBytes = 500_000

    public let storageURL: URL
    private let fetcher: HTTPFetcher
    private let lock = NSLock()
    private var monitors: [WebMonitorRule] = []
    private var inFlightIDs: Set<String> = []

    public init(
        storageURL: URL? = nil,
        session: URLSession = .shared,
        fetcher: HTTPFetcher? = nil
    ) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("web_monitors.json")
        }
        if let fetcher {
            self.fetcher = fetcher
        } else {
            self.fetcher = { request in
                try await session.data(for: request)
            }
        }
        self.monitors = loadFromDisk()
    }

    // MARK: - CRUD

    public func allMonitors(includeDisabled: Bool = true) -> [WebMonitorRule] {
        lock.lock()
        defer { lock.unlock() }
        let items = includeDisabled ? monitors : monitors.filter(\.enabled)
        return items.sorted { lhs, rhs in
            if lhs.enabled != rhs.enabled { return lhs.enabled && !rhs.enabled }
            return (lhs.nextCheckAt ?? .distantFuture) < (rhs.nextCheckAt ?? .distantFuture)
        }
    }

    public func monitor(withID id: String) -> WebMonitorRule? {
        lock.lock()
        defer { lock.unlock() }
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return monitors.first { $0.id.lowercased() == needle }
    }

    @discardableResult
    public func createMonitor(from request: WebMonitorCreateRequest, now: Date = Date()) throws -> WebMonitorRule {
        let rule = try Self.makeRule(from: request, now: now)
        lock.lock()
        defer { lock.unlock() }
        guard monitors.filter(\.enabled).count < Self.maxMonitors else {
            throw WebMonitorError.maxMonitorsReached(Self.maxMonitors)
        }
        try saveLocked(monitors + [rule])
        return rule
    }

    /// Keep a paused monitor paused and preserve its check history. Only changes to the
    /// inspected page or its matching rules invalidate a previously collected baseline.
    @discardableResult
    public func updateMonitor(id: String, from request: WebMonitorCreateRequest, now: Date = Date()) throws -> WebMonitorRule {
        let input = try Self.makeRule(from: request, now: now)
        lock.lock()
        defer { lock.unlock() }
        guard let index = monitors.firstIndex(where: { $0.id == id }) else {
            throw WebMonitorError.monitorNotFound(id)
        }
        guard !inFlightIDs.contains(id) else {
            throw WebMonitorError.invalidCondition("A check is in progress. Try saving again when it finishes.")
        }
        var rule = monitors[index]
        let needsBaseline = rule.url != input.url || rule.condition != input.condition
            || rule.keywords != input.keywords || rule.matchAllKeywords != input.matchAllKeywords
            || rule.caseSensitive != input.caseSensitive || rule.regexPattern != input.regexPattern
            || rule.cssElementID != input.cssElementID || rule.scopeMarkerStart != input.scopeMarkerStart
            || rule.scopeMarkerEnd != input.scopeMarkerEnd || rule.numericBelow != input.numericBelow
            || rule.numericAbove != input.numericAbove
        if needsBaseline {
            rule.lastCheckedAt = nil
            rule.lastTriggeredAt = nil
            rule.lastHTTPStatus = nil
            rule.lastContentHash = nil
            rule.lastSnapshotText = nil
            rule.lastRegexValue = nil
            rule.lastMatchedKeywords = []
            rule.lastETag = nil
            rule.lastModifiedHeader = nil
            rule.consecutiveErrors = 0
            rule.lastError = nil
            rule.lastStatusMessage = "Waiting for a new baseline"
            rule.nextCheckAt = rule.enabled ? now : nil
        } else if rule.enabled, rule.intervalSeconds != input.intervalSeconds {
            rule.nextCheckAt = max(now, (rule.lastCheckedAt ?? now).addingTimeInterval(TimeInterval(input.intervalSeconds)))
        }
        rule.name = input.name
        rule.url = input.url
        rule.condition = input.condition
        rule.keywords = input.keywords
        rule.matchAllKeywords = input.matchAllKeywords
        rule.caseSensitive = input.caseSensitive
        rule.regexPattern = input.regexPattern
        rule.cssElementID = input.cssElementID
        rule.scopeMarkerStart = input.scopeMarkerStart
        rule.scopeMarkerEnd = input.scopeMarkerEnd
        rule.numericBelow = input.numericBelow
        rule.numericAbove = input.numericAbove
        rule.intervalSeconds = input.intervalSeconds
        rule.cooldownSeconds = input.cooldownSeconds
        rule.notifyOnce = input.notifyOnce
        rule.analyzeWithAgent = input.analyzeWithAgent
        rule.agentInstructions = input.agentInstructions
        rule.respectQuietHours = input.respectQuietHours
        var next = monitors
        next[index] = rule
        try saveLocked(next)
        return rule
    }

    private static func makeRule(from request: WebMonitorCreateRequest, now: Date) throws -> WebMonitorRule {
        let normalizedURL = try validatePublicURL(request.url)

        let cleanKeywords = request.keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if (request.condition == .keywordAppears || request.condition == .keywordDisappears), cleanKeywords.isEmpty {
            throw WebMonitorError.invalidCondition("Condition '\(request.condition.rawValue)' requires at least one keyword.")
        }
        if request.condition == .regexMatch {
            let pat = (request.regexPattern ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pat.isEmpty else {
                throw WebMonitorError.invalidCondition("Condition 'regex_match' requires a non-empty 'regex_pattern'.")
            }
            if (try? NSRegularExpression(pattern: pat, options: request.caseSensitive ? [] : [.caseInsensitive])) == nil {
                throw WebMonitorError.invalidCondition("Invalid regular expression: '\(pat)'.")
            }
        }

        if let lower = request.numericAbove, let upper = request.numericBelow, lower >= upper {
            throw WebMonitorError.invalidCondition("The lower threshold must be less than the upper threshold.")
        }
        guard [request.numericBelow, request.numericAbove].compactMap({ $0 }).allSatisfy(\.isFinite) else {
            throw WebMonitorError.invalidCondition("Use finite numbers for the thresholds.")
        }

        let trimmedName = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = trimmedName.isEmpty ? (URL(string: normalizedURL)?.host ?? normalizedURL) : String(trimmedName.prefix(80))

        return WebMonitorRule(
            name: effectiveName,
            url: normalizedURL,
            condition: request.condition,
            keywords: cleanKeywords,
            matchAllKeywords: request.matchAllKeywords,
            caseSensitive: request.caseSensitive,
            regexPattern: request.regexPattern?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            cssElementID: request.cssElementID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            scopeMarkerStart: request.scopeMarkerStart?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            scopeMarkerEnd: request.scopeMarkerEnd?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            numericBelow: request.numericBelow,
            numericAbove: request.numericAbove,
            intervalSeconds: max(Self.minIntervalSeconds, request.intervalSeconds),
            cooldownSeconds: max(60, request.cooldownSeconds),
            notifyOnce: request.notifyOnce,
            analyzeWithAgent: request.analyzeWithAgent,
            agentInstructions: request.agentInstructions?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            respectQuietHours: request.respectQuietHours,
            enabled: true,
            createdAt: now,
            nextCheckAt: now,
            lastStatusMessage: "Created — awaiting first baseline check"
        )
    }

    @discardableResult
    public func setEnabled(id: String, enabled: Bool, now: Date = Date()) throws -> WebMonitorRule {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = monitors.firstIndex(where: { $0.id.lowercased() == needle }) else {
            throw WebMonitorError.monitorNotFound(id)
        }
        if enabled && !monitors[idx].enabled {
            let activeCount = monitors.filter(\.enabled).count
            guard activeCount < Self.maxMonitors else {
                throw WebMonitorError.maxMonitorsReached(Self.maxMonitors)
            }
        }
        var next = monitors
        next[idx].enabled = enabled
        next[idx].nextCheckAt = enabled ? now : nil
        next[idx].lastStatusMessage = enabled ? "Resumed" : "Paused"
        try saveLocked(next)
        return next[idx]
    }

    @discardableResult
    public func deleteMonitor(id: String) throws -> WebMonitorRule {
        lock.lock()
        defer { lock.unlock() }

        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = monitors.firstIndex(where: { $0.id.lowercased() == needle }) else {
            throw WebMonitorError.monitorNotFound(id)
        }
        var next = monitors
        let removed = next.remove(at: idx)
        try saveLocked(next)
        inFlightIDs.remove(removed.id)
        return removed
    }

    // MARK: - Due Claiming & Execution

    /// Claims enabled monitors whose `nextCheckAt <= now`, respecting quiet hours and preventing overlap.
    public func claimDueMonitors(
        now: Date = Date(),
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        maxBatch: Int = 4,
        calendar: Calendar = .current
    ) -> [WebMonitorRule] {
        lock.lock()
        defer { lock.unlock() }

        let currentHour = calendar.component(.hour, from: now)
        let isQuietNow = quietHours.isQuiet(atHour: currentHour)
        var due: [WebMonitorRule] = []

        for idx in monitors.indices {
            guard due.count < maxBatch else { break }
            guard monitors[idx].enabled else { continue }
            guard !inFlightIDs.contains(monitors[idx].id) else { continue }
            if isQuietNow && monitors[idx].respectQuietHours { continue }

            let nextAt = monitors[idx].nextCheckAt ?? monitors[idx].createdAt
            guard nextAt <= now else { continue }

            inFlightIDs.insert(monitors[idx].id)
            due.append(monitors[idx])
        }
        return due
    }

    /// Executes a single live HTTP check for the given monitor ID and persists updated baseline/status.
    public func checkMonitor(id: String, now: Date = Date(), bypassCooldown: Bool = false) async throws -> WebMonitorCheckResult {
        guard let snapshot = claimSpecificMonitor(id: id) else {
            guard let current = monitor(withID: id) else {
                throw WebMonitorError.monitorNotFound(id)
            }
            return WebMonitorCheckResult(
                monitor: current,
                triggered: false,
                reason: "Check already in progress."
            )
        }
        return await executeClaimedMonitor(snapshot, now: now, bypassCooldown: bypassCooldown)
    }

    /// Executes an already-claimed monitor from `claimDueMonitors`.
    public func executeClaimedMonitor(
        _ monitor: WebMonitorRule,
        now: Date = Date(),
        bypassCooldown: Bool = false
    ) async -> WebMonitorCheckResult {
        defer { releaseInFlight(id: monitor.id) }

        guard let validURLString = try? Self.validatePublicURL(monitor.url),
              let url = URL(string: validURLString) else {
            return recordError(
                id: monitor.id,
                message: "Blocked or invalid URL: \(monitor.url)",
                now: now
            )
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,application/xhtml+xml,application/json,text/plain;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let etag = monitor.lastETag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastMod = monitor.lastModifiedHeader, !lastMod.isEmpty {
            request.setValue(lastMod, forHTTPHeaderField: "If-Modified-Since")
        }

        do {
            let (data, response) = try await fetcher(request)
            let http = response as? HTTPURLResponse
            let statusCode = http?.statusCode ?? 200
            let etag = http?.value(forHTTPHeaderField: "ETag")
            let lastMod = http?.value(forHTTPHeaderField: "Last-Modified")

            if statusCode == 304 {
                let updated = commitNotModified(id: monitor.id, now: now)
                return WebMonitorCheckResult(
                    monitor: updated,
                    triggered: false,
                    notModified304: true,
                    httpStatus: 304,
                    reason: "HTTP 304 Not Modified (unchanged)"
                )
            }

            let clippedData = data.prefix(Self.maxDownloadBytes)
            let rawBody = String(data: clippedData, encoding: .utf8) ?? String(decoding: clippedData, as: UTF8.self)
            let extracted = Self.extractScopedReadableText(
                fromRawBody: rawBody,
                cssElementID: monitor.cssElementID,
                scopeMarkerStart: monitor.scopeMarkerStart,
                scopeMarkerEnd: monitor.scopeMarkerEnd
            )

            return commitAndEvaluate(
                id: monitor.id,
                httpStatus: statusCode,
                extractedText: extracted,
                etag: etag,
                lastModified: lastMod,
                now: now,
                bypassCooldown: bypassCooldown
            )
        } catch let error as URLError {
            let message = switch error.code {
            case .notConnectedToInternet: "No internet connection. Try again when you’re online."
            case .timedOut: "The website took too long to respond."
            case .cannotFindHost, .cannotConnectToHost: "Couldn’t reach the website. Check the address and try again."
            default: error.localizedDescription
            }
            return recordError(id: monitor.id, message: message, now: now)
        } catch {
            return recordError(id: monitor.id, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Core Evaluation Engine

    private func commitAndEvaluate(
        id: String,
        httpStatus: Int,
        extractedText: String,
        etag: String?,
        lastModified: String?,
        now: Date,
        bypassCooldown: Bool
    ) -> WebMonitorCheckResult {
        lock.lock()
        defer { lock.unlock() }

        guard let idx = monitors.firstIndex(where: { $0.id == id }) else {
            let fallback = WebMonitorRule(id: id, name: id, url: "")
            return WebMonitorCheckResult(monitor: fallback, triggered: false, reason: "Monitor was deleted.")
        }

        var rule = monitors[idx]
        let isFirstCheck = rule.condition == .statusChange ? rule.lastHTTPStatus == nil : rule.lastContentHash == nil
        let prevStatus = rule.lastHTTPStatus
        let prevHash = rule.lastContentHash
        let prevSnapshot = rule.lastSnapshotText
        let prevMatchedKeywords = Set(rule.lastMatchedKeywords)
        let prevRegexValue = rule.lastRegexValue

        let normalizedText = String(extractedText.prefix(Self.maxSnapshotCharacters))
        let contentHash = Self.sha256Hex(normalizedText)

        let withinCooldown: Bool = {
            guard !bypassCooldown, let lastTrig = rule.lastTriggeredAt else { return false }
            return now.timeIntervalSince(lastTrig) < TimeInterval(rule.cooldownSeconds)
        }()

        var triggered = false
        var reason = "No change detected."
        var diffSummary: String?
        var matchedSnippet: String?
        var isBaselineSeed = false

        // Track currently matched keywords for keyword conditions
        let currentMatchedKeywords = Self.findMatchingKeywords(
            in: normalizedText,
            keywords: rule.keywords,
            caseSensitive: rule.caseSensitive
        )

        var currentRegexValue: String? = prevRegexValue

        // Evaluate non-2xx errors unless condition is statusChange
        if rule.condition != .statusChange && !(200...299).contains(httpStatus) {
            rule.checkCount += 1
            rule.consecutiveErrors += 1
            rule.lastCheckedAt = now
            rule.nextCheckAt = now.addingTimeInterval(TimeInterval(rule.intervalSeconds))
            rule.lastHTTPStatus = httpStatus
            rule.lastError = "HTTP \(httpStatus)"
            rule.lastStatusMessage = "HTTP \(httpStatus) error"
            monitors[idx] = rule
            persistLocked()
            return WebMonitorCheckResult(
                monitor: rule,
                triggered: false,
                httpStatus: httpStatus,
                reason: "HTTP \(httpStatus) (non-2xx response)",
                error: "HTTP \(httpStatus)"
            )
        }

        switch rule.condition {
        case .statusChange:
            if isFirstCheck {
                isBaselineSeed = true
                reason = "Baseline HTTP status recorded: \(httpStatus)."
            } else if let prevStatus, prevStatus != httpStatus {
                if !withinCooldown {
                    triggered = true
                    reason = "HTTP status changed from \(prevStatus) to \(httpStatus)."
                } else {
                    reason = "HTTP status changed (\(prevStatus) -> \(httpStatus)), suppressed by cooldown."
                }
            } else {
                reason = "HTTP status unchanged (\(httpStatus))."
            }

        case .contentChanged:
            if isFirstCheck {
                isBaselineSeed = true
                reason = "Baseline content snapshot recorded (\(normalizedText.count) chars)."
            } else if prevHash != contentHash {
                let diff = Self.computeTextDiff(previous: prevSnapshot ?? "", current: normalizedText, maxLines: 14)
                diffSummary = diff
                if !withinCooldown {
                    triggered = true
                    reason = "Page content changed."
                } else {
                    reason = "Page content changed, suppressed by cooldown."
                }
            } else {
                reason = "Page content unchanged."
            }

        case .keywordAppears:
            let matchedNow: Bool = rule.matchAllKeywords
                ? (currentMatchedKeywords.count == rule.keywords.count && !rule.keywords.isEmpty)
                : !currentMatchedKeywords.isEmpty
            let newlyAppeared = Set(currentMatchedKeywords).subtracting(prevMatchedKeywords)

            if matchedNow {
                let firstHit = newlyAppeared.first ?? currentMatchedKeywords.first ?? ""
                matchedSnippet = Self.extractContextSnippet(in: normalizedText, around: firstHit, caseSensitive: rule.caseSensitive)
                if isFirstCheck || !newlyAppeared.isEmpty || (!withinCooldown && rule.lastTriggeredAt == nil) {
                    if !withinCooldown {
                        triggered = true
                        let list = (newlyAppeared.isEmpty ? currentMatchedKeywords : Array(newlyAppeared).sorted()).joined(separator: ", ")
                        reason = "Keyword appeared: \(list)"
                    } else {
                        reason = "Keyword present, suppressed by cooldown."
                    }
                } else {
                    reason = "Keyword still present (already alerted)."
                }
            } else {
                reason = isFirstCheck
                    ? "Baseline checked — target keyword(s) not present yet."
                    : "Target keyword(s) not found."
            }

        case .keywordDisappears:
            if isFirstCheck {
                isBaselineSeed = true
                if currentMatchedKeywords.isEmpty {
                    reason = "Baseline checked — keyword(s) already absent."
                } else {
                    reason = "Baseline checked — watching for disappearance of: \(currentMatchedKeywords.joined(separator: ", "))."
                }
            } else {
                let disappeared = prevMatchedKeywords.subtracting(Set(currentMatchedKeywords))
                let conditionMet: Bool = rule.matchAllKeywords
                    ? (!prevMatchedKeywords.isEmpty && currentMatchedKeywords.isEmpty)
                    : !disappeared.isEmpty
                if conditionMet {
                    if !withinCooldown {
                        triggered = true
                        let list = Array(disappeared).sorted().joined(separator: ", ")
                        reason = "Keyword disappeared: \(list)"
                    } else {
                        reason = "Keyword disappeared, suppressed by cooldown."
                    }
                } else {
                    reason = currentMatchedKeywords.isEmpty
                        ? "Keyword remains absent."
                        : "Keyword still present: \(currentMatchedKeywords.joined(separator: ", "))."
                }
            }

        case .regexMatch:
            let pattern = rule.regexPattern ?? ""
            if let matchInfo = Self.firstRegexMatch(in: normalizedText, pattern: pattern, caseSensitive: rule.caseSensitive) {
                currentRegexValue = matchInfo.capturedValue
                matchedSnippet = Self.extractContextSnippet(in: normalizedText, around: matchInfo.fullMatch, caseSensitive: rule.caseSensitive)

                let numericPass: Bool
                var thresholdDetail = ""
                if rule.numericBelow != nil || rule.numericAbove != nil {
                    if let num = Self.parseFirstNumber(from: matchInfo.capturedValue) {
                        let belowOK = rule.numericBelow.map { num < $0 } ?? true
                        let aboveOK = rule.numericAbove.map { num > $0 } ?? true
                        numericPass = belowOK && aboveOK
                        thresholdDetail = " (value \(num))"
                    } else {
                        numericPass = false
                    }
                } else {
                    numericPass = true
                }

                if numericPass {
                    let valueChanged = (prevRegexValue != matchInfo.capturedValue)
                    if (isFirstCheck || valueChanged) && !withinCooldown {
                        triggered = true
                        if let prev = prevRegexValue, !isFirstCheck, prev != matchInfo.capturedValue {
                            reason = "Regex match changed: '\(prev)' -> '\(matchInfo.capturedValue)'\(thresholdDetail)"
                        } else {
                            reason = "Regex matched: '\(matchInfo.capturedValue)'\(thresholdDetail)"
                        }
                    } else if withinCooldown {
                        reason = "Regex matched '\(matchInfo.capturedValue)', suppressed by cooldown."
                    } else {
                        reason = "Regex match unchanged ('\(matchInfo.capturedValue)')."
                    }
                } else {
                    reason = "Regex matched '\(matchInfo.capturedValue)', outside numeric threshold."
                }
            } else {
                currentRegexValue = nil
                reason = isFirstCheck ? "Baseline checked — regex did not match yet." : "Regex did not match."
            }
        }

        // Persist updated rule state
        rule.checkCount += 1
        rule.consecutiveErrors = 0
        rule.lastError = nil
        rule.lastCheckedAt = now
        rule.lastHTTPStatus = httpStatus
        rule.lastContentHash = contentHash
        rule.lastSnapshotText = normalizedText
        rule.lastMatchedKeywords = currentMatchedKeywords
        rule.lastRegexValue = currentRegexValue
        if let etag, !etag.isEmpty { rule.lastETag = etag }
        if let lastModified, !lastModified.isEmpty { rule.lastModifiedHeader = lastModified }

        if triggered {
            rule.triggerCount += 1
            rule.lastTriggeredAt = now
            if rule.notifyOnce {
                rule.enabled = false
                rule.nextCheckAt = nil
                rule.lastStatusMessage = "Triggered & auto-paused: \(reason)"
            } else {
                rule.nextCheckAt = now.addingTimeInterval(TimeInterval(rule.intervalSeconds))
                rule.lastStatusMessage = "Triggered: \(reason)"
            }
        } else {
            rule.nextCheckAt = rule.enabled ? now.addingTimeInterval(TimeInterval(rule.intervalSeconds)) : nil
            rule.lastStatusMessage = reason
        }

        monitors[idx] = rule
        persistLocked()

        return WebMonitorCheckResult(
            monitor: rule,
            triggered: triggered,
            isBaselineSeed: isBaselineSeed,
            httpStatus: httpStatus,
            reason: reason,
            diffSummary: diffSummary,
            matchedSnippet: matchedSnippet
        )
    }

    // MARK: - Unified Tool Payload Handler (`[[WEB_WATCH]]` / `web_watch`)

    /// Executes a JSON tool payload (`action`: `list` | `create` | `check` | `pause` | `resume` | `delete`)
    /// and returns a concise structured text result suitable for LLM tool feedback.
    public func handleToolPayload(_ rawPayload: String, now: Date = Date()) async -> String {
        var cleaned = rawPayload.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if cleaned.isEmpty {
            return "[WEB_WATCH_LIST]\n" + formatMonitorList(includeDisabled: true)
        }

        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "[WEB_WATCH_ERROR] Invalid JSON payload."
        }

        let action = ((json["action"] as? String) ?? "list")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch action {
        case "list", "status":
            let includeDisabled = (json["include_disabled"] as? Bool) ?? true
            return "[WEB_WATCH_LIST]\n" + formatMonitorList(includeDisabled: includeDisabled)

        case "create", "add", "watch":
            let url = (json["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !url.isEmpty else {
                return "[WEB_WATCH_ERROR] 'url' is required for action='create'."
            }
            let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var keywords: [String] = []
            if let arr = json["keywords"] as? [String] {
                keywords = arr
            } else if let single = json["keyword"] as? String, !single.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                keywords = [single]
            }
            let regexPattern = (json["regex_pattern"] as? String) ?? (json["regex"] as? String)
            let rawCondition = (json["condition"] as? String) ?? (json["mode"] as? String)
            let inferredCondition: WebMonitorCondition
            if let rawCondition, !rawCondition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                inferredCondition = WebMonitorCondition.parse(rawCondition)
            } else if !keywords.isEmpty {
                inferredCondition = .keywordAppears
            } else if let regexPattern, !regexPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                inferredCondition = .regexMatch
            } else {
                inferredCondition = .contentChanged
            }

            let intervalSeconds: Int = {
                if let s = Self.parseInt(json["interval_seconds"]) { return s }
                if let m = Self.parseInt(json["interval_minutes"]) { return m * 60 }
                if let h = Self.parseInt(json["interval_hours"]) { return h * 3600 }
                return 900
            }()
            let cooldownSeconds: Int = {
                if let s = Self.parseInt(json["cooldown_seconds"]) { return s }
                if let m = Self.parseInt(json["cooldown_minutes"]) { return m * 60 }
                return 3600
            }()

            let req = WebMonitorCreateRequest(
                name: name,
                url: url,
                condition: inferredCondition,
                keywords: keywords,
                matchAllKeywords: (json["match_all_keywords"] as? Bool) ?? false,
                caseSensitive: (json["case_sensitive"] as? Bool) ?? false,
                regexPattern: regexPattern,
                cssElementID: (json["css_element_id"] as? String) ?? (json["element_id"] as? String),
                scopeMarkerStart: json["scope_marker_start"] as? String,
                scopeMarkerEnd: json["scope_marker_end"] as? String,
                numericBelow: Self.parseDouble(json["numeric_below"]),
                numericAbove: Self.parseDouble(json["numeric_above"]),
                intervalSeconds: intervalSeconds,
                cooldownSeconds: cooldownSeconds,
                notifyOnce: (json["notify_once"] as? Bool) ?? false,
                analyzeWithAgent: (json["analyze_with_agent"] as? Bool) ?? false,
                agentInstructions: json["agent_instructions"] as? String,
                respectQuietHours: (json["respect_quiet_hours"] as? Bool) ?? true
            )

            do {
                let created = try createMonitor(from: req, now: now)
                let runInitial = (json["check_now"] as? Bool) ?? true
                if runInitial {
                    let firstCheck = await executeClaimedMonitor(created, now: now, bypassCooldown: false)
                    let note = firstCheck.triggered
                        ? "Initial check ALREADY TRIGGERED: \(firstCheck.reason)"
                        : "Initial baseline check: \(firstCheck.reason)"
                    return "[WEB_WATCH_CREATED id=\"\(created.id)\"]\nName: \(created.name)\nURL: \(created.url)\nCondition: \(created.conditionSummary)\nSchedule: \(created.intervalSummary)\n\(note)"
                }
                return "[WEB_WATCH_CREATED id=\"\(created.id)\"]\nName: \(created.name)\nURL: \(created.url)\nCondition: \(created.conditionSummary)\nSchedule: \(created.intervalSummary)"
            } catch {
                return "[WEB_WATCH_ERROR] \(error.localizedDescription)"
            }

        case "check", "run", "test":
            guard let id = (json["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                return "[WEB_WATCH_ERROR] 'id' is required for action='check'."
            }
            do {
                let result = try await checkMonitor(id: id, now: now, bypassCooldown: true)
                var lines = [
                    "[WEB_WATCH_CHECK id=\"\(result.monitor.id)\" triggered=\(result.triggered)]",
                    "Name: \(result.monitor.name)",
                    "URL: \(result.monitor.url)",
                    "Reason: \(result.reason)"
                ]
                if let status = result.httpStatus { lines.append("HTTP: \(status)") }
                if let snippet = result.matchedSnippet { lines.append("Snippet: \(snippet)") }
                if let diff = result.diffSummary { lines.append("Diff:\n\(diff)") }
                return lines.joined(separator: "\n")
            } catch {
                return "[WEB_WATCH_ERROR] \(error.localizedDescription)"
            }

        case "pause", "disable":
            guard let id = (json["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                return "[WEB_WATCH_ERROR] 'id' is required for action='pause'."
            }
            do {
                let updated = try setEnabled(id: id, enabled: false, now: now)
                return "[WEB_WATCH_UPDATED id=\"\(updated.id)\"] Paused '\(updated.name)'."
            } catch {
                return "[WEB_WATCH_ERROR] \(error.localizedDescription)"
            }

        case "resume", "enable":
            guard let id = (json["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                return "[WEB_WATCH_ERROR] 'id' is required for action='resume'."
            }
            do {
                let updated = try setEnabled(id: id, enabled: true, now: now)
                return "[WEB_WATCH_UPDATED id=\"\(updated.id)\"] Resumed '\(updated.name)'."
            } catch {
                return "[WEB_WATCH_ERROR] \(error.localizedDescription)"
            }

        case "delete", "remove":
            guard let id = (json["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                return "[WEB_WATCH_ERROR] 'id' is required for action='delete'."
            }
            do {
                let removed = try deleteMonitor(id: id)
                return "[WEB_WATCH_DELETED id=\"\(removed.id)\"] Deleted '\(removed.name)'."
            } catch {
                return "[WEB_WATCH_ERROR] \(error.localizedDescription)"
            }

        default:
            return "[WEB_WATCH_ERROR] Unsupported action '\(action)'. Use list, create, check, pause, resume, or delete."
        }
    }

    private static func parseInt(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    // MARK: - Formatting

    public func formatMonitorList(includeDisabled: Bool = true) -> String {
        let items = allMonitors(includeDisabled: includeDisabled)
        if items.isEmpty {
            return "No website monitors configured."
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"

        return items.map { m in
            let icon = m.enabled ? "🟢" : "⏸"
            let nextText = m.nextCheckAt.map { df.string(from: $0) } ?? "—"
            let modeTag = m.analyzeWithAgent ? " · AI analysis" : " · 0-token"
            let onceTag = m.notifyOnce ? " · once" : ""
            let statusLine = m.lastStatusMessage.map { "\n   Status: \($0)" } ?? ""
            return "\(icon) `\(m.id)` · **\(m.name)** [\(m.conditionSummary)\(modeTag)\(onceTag)]\n   URL: \(m.url)\n   Schedule: \(m.intervalSummary) · Next: \(nextText) · Checks: \(m.checkCount) · Triggers: \(m.triggerCount)\(statusLine)"
        }.joined(separator: "\n")
    }

    // MARK: - Static Helpers (URL Validation, HTML Extraction, Diff, Regex)

    public static func validatePublicURL(_ raw: String) throws -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WebMonitorError.invalidURL("URL cannot be empty.")
        }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            guard !trimmed.contains("://") else { throw WebMonitorError.invalidURL("Use an HTTP or HTTPS address.") }
            trimmed = "https://" + trimmed
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            throw WebMonitorError.invalidURL("Invalid http/https URL: '\(raw)'.")
        }
        if WebResearchService.isBlockedPrivateHost(host) {
            throw WebMonitorError.blockedPrivateHost(host)
        }
        return url.absoluteString
    }

    public static func extractScopedReadableText(
        fromRawBody raw: String,
        cssElementID: String? = nil,
        scopeMarkerStart: String? = nil,
        scopeMarkerEnd: String? = nil
    ) -> String {
        var working = raw

        // Optional HTML element ID scoping (lightweight, regex-based)
        if let elID = cssElementID?.trimmingCharacters(in: .whitespacesAndNewlines), !elID.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: elID)
            let pattern = #"<([a-zA-Z0-9]+)\b[^>]*\bid\s*=\s*["']"# + escaped + #"["'][^>]*>([\s\S]*?)</\1\s*>"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
               match.numberOfRanges >= 3,
               let range = Range(match.range(at: 2), in: working) {
                working = String(working[range])
            }
        }

        // Convert HTML to line-preserving readable text (if it looks like HTML)
        let plain: String
        if working.contains("<") && working.contains(">") {
            plain = extractLinePreservingText(fromHTML: working)
        } else {
            plain = working
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Optional plain-text start/end marker scoping
        var scoped = plain
        if let startMarker = scopeMarkerStart?.trimmingCharacters(in: .whitespacesAndNewlines), !startMarker.isEmpty,
           let startRange = scoped.range(of: startMarker, options: [.caseInsensitive]) {
            scoped = String(scoped[startRange.lowerBound...])
        }
        if let endMarker = scopeMarkerEnd?.trimmingCharacters(in: .whitespacesAndNewlines), !endMarker.isEmpty,
           let endRange = scoped.range(of: endMarker, options: [.caseInsensitive]) {
            scoped = String(scoped[..<endRange.upperBound])
        }

        return scoped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func extractLinePreservingText(fromHTML html: String) -> String {
        var text = html
        let stripBlockPatterns = [
            #"<script\b[^>]*>[\s\S]*?</script>"#,
            #"<style\b[^>]*>[\s\S]*?</style>"#,
            #"<noscript\b[^>]*>[\s\S]*?</noscript>"#,
            #"<!--[\s\S]*?-->"#
        ]
        for pattern in stripBlockPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            }
        }
        // Replace block-level closing/break tags with newlines so diffs are structured line-by-line
        if let blockRegex = try? NSRegularExpression(
            pattern: #"</?(?:p|div|br|li|tr|h[1-6]|section|article|header|footer|dd|dt)\b[^>]*>"#,
            options: [.caseInsensitive]
        ) {
            text = blockRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\n")
        }
        if let tagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#) {
            text = tagRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        text = WebResearchService.decodeHTMLEntities(text)

        let lines = text
            .components(separatedBy: .newlines)
            .map { line -> String in
                line.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    public static func computeTextDiff(previous: String, current: String, maxLines: Int = 14) -> String {
        let prevLines = previous.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let currLines = current.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        let prevSet = Set(prevLines)
        let currSet = Set(currLines)

        let added = currLines.filter { !prevSet.contains($0) }
        let removed = prevLines.filter { !currSet.contains($0) }

        var output: [String] = []
        let halfCap = max(2, maxLines / 2)
        for line in added.prefix(halfCap) {
            output.append("+ \(String(line.prefix(180)))")
        }
        if added.count > halfCap {
            output.append("+ ... (\(added.count - halfCap) more added line(s))")
        }
        for line in removed.prefix(halfCap) {
            output.append("- \(String(line.prefix(180)))")
        }
        if removed.count > halfCap {
            output.append("- ... (\(removed.count - halfCap) more removed line(s))")
        }

        if output.isEmpty {
            return "Text order or whitespace changed (\(prevLines.count) -> \(currLines.count) lines)."
        }
        return output.joined(separator: "\n")
    }

    public static func extractContextSnippet(
        in text: String,
        around needle: String,
        caseSensitive: Bool = false,
        radius: Int = 110
    ) -> String? {
        guard !needle.isEmpty else { return nil }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        guard let range = text.range(of: needle, options: options) else { return nil }
        let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        let prefix = start > text.startIndex ? "…" : ""
        let suffix = end < text.endIndex ? "…" : ""
        let raw = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ")
        return "\(prefix)\(raw)\(suffix)"
    }

    public static func findMatchingKeywords(in text: String, keywords: [String], caseSensitive: Bool) -> [String] {
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        return keywords.filter { kw in
            !kw.isEmpty && text.range(of: kw, options: options) != nil
        }
    }

    public static func firstRegexMatch(
        in text: String,
        pattern: String,
        caseSensitive: Bool
    ) -> (fullMatch: String, capturedValue: String)? {
        guard !pattern.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let full = ns.substring(with: match.range)
        if match.numberOfRanges >= 2, match.range(at: 1).location != NSNotFound {
            return (full, ns.substring(with: match.range(at: 1)))
        }
        return (full, full)
    }

    public static func parseFirstNumber(from text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
        guard let regex = try? NSRegularExpression(pattern: #"-?\d+(?:\.\d+)?"#),
              let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
              let range = Range(match.range, in: cleaned) else {
            return nil
        }
        return Double(cleaned[range])
    }

    public static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    // MARK: - Private State & Persistence

    private func claimSpecificMonitor(id: String) -> WebMonitorRule? {
        lock.lock()
        defer { lock.unlock() }
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let rule = monitors.first(where: { $0.id.lowercased() == needle }) else {
            return nil
        }
        guard !inFlightIDs.contains(rule.id) else { return nil }
        inFlightIDs.insert(rule.id)
        return rule
    }

    private func releaseInFlight(id: String) {
        lock.lock()
        defer { lock.unlock() }
        inFlightIDs.remove(id)
    }

    private func commitNotModified(id: String, now: Date) -> WebMonitorRule {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = monitors.firstIndex(where: { $0.id == id }) else {
            return WebMonitorRule(id: id, name: id, url: "")
        }
        monitors[idx].checkCount += 1
        monitors[idx].consecutiveErrors = 0
        monitors[idx].lastError = nil
        monitors[idx].lastCheckedAt = now
        monitors[idx].nextCheckAt = monitors[idx].enabled
            ? now.addingTimeInterval(TimeInterval(monitors[idx].intervalSeconds))
            : nil
        monitors[idx].lastStatusMessage = "HTTP 304 Not Modified"
        let updated = monitors[idx]
        persistLocked()
        return updated
    }

    private func recordError(id: String, message: String, now: Date) -> WebMonitorCheckResult {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = monitors.firstIndex(where: { $0.id == id }) else {
            let fallback = WebMonitorRule(id: id, name: id, url: "")
            return WebMonitorCheckResult(monitor: fallback, triggered: false, reason: message, error: message)
        }
        monitors[idx].checkCount += 1
        monitors[idx].consecutiveErrors += 1
        monitors[idx].lastCheckedAt = now
        // Exponential backoff on consecutive errors (up to 4x interval)
        let backoffMultiplier = min(4, max(1, monitors[idx].consecutiveErrors))
        monitors[idx].nextCheckAt = monitors[idx].enabled
            ? now.addingTimeInterval(TimeInterval(monitors[idx].intervalSeconds * backoffMultiplier))
            : nil
        monitors[idx].lastError = message
        monitors[idx].lastStatusMessage = "Error: \(String(message.prefix(120)))"
        let updated = monitors[idx]
        persistLocked()
        return WebMonitorCheckResult(
            monitor: updated,
            triggered: false,
            reason: "Fetch error: \(message)",
            error: message
        )
    }

    private func loadFromDisk() -> [WebMonitorRule] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([WebMonitorRule].self, from: data)
        } catch {
            return []
        }
    }

    // Background checks can keep their latest result in memory if a write fails.
    // User edits, however, only take effect once the new list is on disk.
    private func persistLocked() {
        try? saveLocked(monitors)
    }

    private func saveLocked(_ updated: [WebMonitorRule]) throws {
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: storageURL.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw CocoaError(.fileWriteNoPermission)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(updated)
        try data.write(to: storageURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        monitors = updated
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
