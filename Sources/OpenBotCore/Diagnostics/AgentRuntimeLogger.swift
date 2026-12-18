import Foundation

public enum AgentLogLevel: String, Sendable {
    case info = "INFO "
    case warn = "WARN "
    case error = "ERROR"
}

/// Structured, human-readable, size-rotated runtime logger for OpenBot agent turns.
/// Writes timestamped single-line entries to `~/Library/Application Support/OpenBot/logs/agent.log`
/// so failures, tool payloads, LLM latency/cost, and circuit-breaker events can be diagnosed in seconds.
public final class AgentRuntimeLogger: @unchecked Sendable {
    public let logFileURL: URL
    public let backupFileURL: URL
    public let maxFileBytes: Int
    private let lock = NSLock()
    private let timestampFormatter: DateFormatter

    public init(logFileURL: URL? = nil, maxFileBytes: Int = 2 * 1024 * 1024) {
        if let logFileURL {
            self.logFileURL = logFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.logFileURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("agent.log")
        }
        self.backupFileURL = self.logFileURL.appendingPathExtension("1")
        self.maxFileBytes = max(16 * 1024, maxFileBytes)

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.timestampFormatter = fmt
    }

    // MARK: - Turn Lifecycle Events

    public func logTurnStart(
        turnID: String,
        chatID: String,
        source: String,
        model: String,
        maxSteps: Int,
        userChars: Int,
        now: Date = Date()
    ) {
        append(
            level: .info,
            event: "TURN_START",
            details: "turn=\(turnID) chat=\(chatID) source=\(source) model=\(model) max_steps=\(maxSteps) user_chars=\(userChars)",
            now: now
        )
    }

    public func logLLMStep(
        turnID: String,
        step: Int,
        maxSteps: Int,
        model: String,
        durationSeconds: Double,
        usage: TokenUsage,
        toolNames: [String],
        replyChars: Int,
        now: Date = Date()
    ) {
        let durStr = String(format: "%.2fs", durationSeconds)
        let costStr = String(format: "$%.4f", usage.costUSD)
        let toolsDesc = toolNames.isEmpty ? "none" : toolNames.joined(separator: ",")
        append(
            level: .info,
            event: "LLM_STEP  ",
            details: "turn=\(turnID) step=\(step)/\(maxSteps) model=\(model) dur=\(durStr) in=\(usage.promptTokens) cached=\(usage.cachedPromptTokens) out=\(usage.completionTokens) cost=\(costStr) tools=[\(toolsDesc)] reply_chars=\(replyChars)",
            now: now
        )
    }

    public func logToolResult(
        turnID: String,
        step: Int,
        toolName: String,
        durationSeconds: Double,
        payload: String,
        output: String,
        succeeded: Bool,
        pausedForApproval: Bool = false,
        now: Date = Date()
    ) {
        let normalizedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let durStr = String(format: "%.2fs", durationSeconds)
        let keys = Self.extractTopLevelJSONKeys(from: payload)
        let keysDesc = keys.isEmpty ? "-" : keys.joined(separator: ",")

        if pausedForApproval {
            append(
                level: .info,
                event: "TOOL_PAUSE",
                details: "turn=\(turnID) step=\(step) tool=\(normalizedTool) dur=\(durStr) keys=[\(keysDesc)] payload_len=\(payload.count) reason=\"awaiting_approval\"",
                now: now
            )
            return
        }

        if succeeded {
            let outPreview = Self.sanitizeAndTruncate(output, limit: 180)
            append(
                level: .info,
                event: "TOOL_OK   ",
                details: "turn=\(turnID) step=\(step) tool=\(normalizedTool) dur=\(durStr) keys=[\(keysDesc)] payload_len=\(payload.count) out=\"\(outPreview)\"",
                now: now
            )
        } else {
            let payloadPreview = Self.sanitizeAndTruncate(payload, limit: 240)
            let errPreview = Self.sanitizeAndTruncate(output, limit: 240)
            append(
                level: .error,
                event: "TOOL_FAIL ",
                details: "turn=\(turnID) step=\(step) tool=\(normalizedTool) dur=\(durStr) keys=[\(keysDesc)] payload_len=\(payload.count) payload=\"\(payloadPreview)\" err=\"\(errPreview)\"",
                now: now
            )
        }
    }

    public func logLoopGuard(
        turnID: String,
        step: Int,
        verdict: String,
        toolName: String?,
        reason: String,
        isHardStop: Bool,
        now: Date = Date()
    ) {
        let toolPart = toolName.map { " tool=\($0.uppercased())" } ?? ""
        let safeReason = Self.sanitizeAndTruncate(reason, limit: 240)
        append(
            level: isHardStop ? .error : .warn,
            event: "LOOP_GUARD",
            details: "turn=\(turnID) step=\(step) verdict=\(verdict)\(toolPart) reason=\"\(safeReason)\"",
            now: now
        )
    }

    public enum SkillDiagnosticStage: String, Sendable {
        case offered
        case read
        case applied
    }

    /// Records skill lifecycle metadata (ID + version + actor + stage) without storing private user text or skill bodies.
    /// Explicitly distinguishes `offered` (shown in catalog), `read` (loaded via skill_read), and `applied` (bound/invoked/executed).
    public func logSkillEvent(
        actor: String,
        skillID: String,
        version: String,
        stage: SkillDiagnosticStage,
        mode: String,
        now: Date = Date()
    ) {
        let safeActor = Self.sanitizeAndTruncate(actor, limit: 64)
        let safeID = Self.sanitizeAndTruncate(skillID, limit: 64)
        let safeVer = Self.sanitizeAndTruncate(version, limit: 32)
        let safeMode = Self.sanitizeAndTruncate(mode, limit: 32)
        append(
            level: .info,
            event: "SKILL_USE ",
            details: "actor=\(safeActor) id=\(safeID) version=\(safeVer) stage=\(stage.rawValue) mode=\(safeMode)",
            now: now
        )
    }

    /// Compatibility wrapper mapping legacy `mode` values to explicit `SkillDiagnosticStage`.
    public func logSkillSelected(
        actor: String,
        skillID: String,
        version: String,
        mode: String,
        now: Date = Date()
    ) {
        let stage: SkillDiagnosticStage
        switch mode.lowercased() {
        case "skill_read", "read":
            stage = .read
        case "catalog", "offered":
            stage = .offered
        default:
            stage = .applied
        }
        logSkillEvent(actor: actor, skillID: skillID, version: version, stage: stage, mode: mode, now: now)
    }

    public func logTurnEnd(
        turnID: String,
        chatID: String,
        status: String,
        steps: Int,
        toolsOK: Int,
        toolsFail: Int,
        durationSeconds: Double,
        totalTokens: Int,
        totalCostUSD: Double,
        replyChars: Int,
        now: Date = Date()
    ) {
        let durStr = String(format: "%.2fs", durationSeconds)
        let costStr = String(format: "$%.4f", totalCostUSD)
        append(
            level: .info,
            event: "TURN_END  ",
            details: "turn=\(turnID) chat=\(chatID) status=\(status) steps=\(steps) tools_ok=\(toolsOK) tools_fail=\(toolsFail) dur=\(durStr) tokens=\(totalTokens) cost=\(costStr) reply_chars=\(replyChars)",
            now: now
        )
    }

    public func logTurnError(
        turnID: String,
        chatID: String,
        step: Int,
        durationSeconds: Double,
        errorDescription: String,
        now: Date = Date()
    ) {
        let durStr = String(format: "%.2fs", durationSeconds)
        let safeErr = Self.sanitizeAndTruncate(errorDescription, limit: 300)
        append(
            level: .error,
            event: "TURN_ERROR",
            details: "turn=\(turnID) chat=\(chatID) step=\(step) dur=\(durStr) err=\"\(safeErr)\"",
            now: now
        )
    }

    /// Records Decision layer diagnostics (kind, route, model usage, fallback reason, latency, input bytes).
    /// Never logs user message text, memory contents, or API keys.
    public func logDecision(
        _ diagnostics: DecisionDiagnostics,
        turnID: String? = nil,
        now: Date = Date()
    ) {
        let safeTurn = turnID.map { "turn=\(Self.sanitizeAndTruncate($0, limit: 32)) " } ?? ""
        let safeModel = diagnostics.modelID.map { Self.sanitizeAndTruncate($0, limit: 64) } ?? "-"
        let usagePart: String
        if let usage = diagnostics.usage {
            let costStr = String(format: "$%.4f", usage.costUSD)
            usagePart = " in=\(usage.promptTokens) out=\(usage.completionTokens) cost=\(costStr)"
        } else {
            usagePart = ""
        }
        let level: AgentLogLevel = (diagnostics.fallbackReason == .none || diagnostics.fallbackReason == .deterministicSkip)
            ? .info
            : .warn
        append(
            level: level,
            event: "DECISION  ",
            details: "\(safeTurn)kind=\(diagnostics.kind.rawValue) route=\(diagnostics.route) used_model=\(diagnostics.usedModel) model=\(safeModel) fallback=\(diagnostics.fallbackReason.rawValue) latency_ms=\(diagnostics.latencyMs) input_bytes=\(diagnostics.inputBytes)\(usagePart)",
            now: now
        )
    }

    // MARK: - Reading & Formatting

    public func readRecentLines(limit: Int = 80) -> [String] {
        lock.lock()
        defer { lock.unlock() }

        guard let content = try? String(contentsOf: logFileURL, encoding: .utf8) else {
            return []
        }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        return Array(lines.suffix(max(1, limit)))
    }

    // MARK: - Core Write & Rotation

    private func append(level: AgentLogLevel, event: String, details: String, now: Date) {
        lock.lock()
        defer { lock.unlock() }

        let ts = timestampFormatter.string(from: now)
        let line = "\(ts) [\(level.rawValue)] [\(event)] \(details)\n"
        guard let data = line.data(using: .utf8) else { return }

        let dir = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        rotateIfNeededLocked()

        if FileManager.default.fileExists(atPath: logFileURL.path),
           let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logFileURL, options: .atomic)
        }
    }

    private func rotateIfNeededLocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
              let fileSize = attrs[.size] as? NSNumber,
              fileSize.intValue >= maxFileBytes else {
            return
        }
        try? FileManager.default.removeItem(at: backupFileURL)
        try? FileManager.default.moveItem(at: logFileURL, to: backupFileURL)
    }

    // MARK: - Sanitization & Redaction

    public static func sanitizeAndTruncate(_ text: String, limit: Int) -> String {
        var cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\"", with: "'")

        cleaned = redactSecrets(in: cleaned)

        if cleaned.count <= limit {
            return cleaned
        }
        return String(cleaned.prefix(limit)) + "…"
    }

    public static func redactSecrets(in text: String) -> String {
        let patterns: [(String, String)] = [
            (#"Bearer\s+[A-Za-z0-9._\-+/=]{12,}"#, "Bearer [REDACTED]"),
            (#"\bsk-[A-Za-z0-9_\-]{12,}\b"#, "sk-[REDACTED]"),
            (#"\bghp_[A-Za-z0-9]{16,}\b"#, "ghp_[REDACTED]"),
            (#"\bAIza[0-9A-Za-z_\-]{20,}\b"#, "AIza[REDACTED]")
        ]
        var result = text
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: replacement)
            }
        }
        return result
    }

    private static func extractTopLevelJSONKeys(from payload: String) -> [String] {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return dict.keys.sorted()
    }
}
