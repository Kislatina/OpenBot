import Foundation

public struct HostCommandExecutionResult: Equatable, Sendable {
    public let command: String
    public let executed: Bool
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let riskAssessment: CommandRiskAssessment

    public init(
        command: String,
        executed: Bool,
        exitCode: Int32,
        stdout: String,
        stderr: String,
        riskAssessment: CommandRiskAssessment
    ) {
        self.command = command
        self.executed = executed
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.riskAssessment = riskAssessment
    }
}

public enum HostCommandApprovalReply: Equatable, Sendable {
    case approve
    case reject
    case unrelated
}

public enum HostCommandApprovalParser {
    private static let approveTokens: Set<String> = [
        "yes", "y", "ok", "okay", "approve", "approved", "run", "execute",
        "confirm", "confirmed", "allow", "proceed", "go", "sure",
        "+", "✅", "👍"
    ]

    private static let rejectTokens: Set<String> = [
        "no", "n", "cancel", "reject", "rejected", "deny", "stop", "abort",
        "skip", "-", "❌", "👎"
    ]

    /// Parses a short Telegram reply from the user (including a transcribed voice reply)
    /// to a host command confirmation request on macOS.
    public static func parse(_ rawText: String) -> HostCommandApprovalReply {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let voicePrefix = "[User voice message, transcribed by local STT]:"
        if let range = text.range(of: voicePrefix) {
            text = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let cleaned = text
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r.!?,;:«»\"'"))

        guard !cleaned.isEmpty else { return .unrelated }
        if approveTokens.contains(cleaned) {
            return .approve
        }
        if rejectTokens.contains(cleaned) {
            return .reject
        }
        return .unrelated
    }
}

/// Executes commands directly on the user's macOS host with mandatory checks via CommandRiskEvaluator.
public final class HostCommandExecutor: Sendable {
    private let riskEvaluator: CommandRiskEvaluator

    public init(riskEvaluator: CommandRiskEvaluator = CommandRiskEvaluator()) {
        self.riskEvaluator = riskEvaluator
    }

    /// Classifies the macOS action category for accurate risk evaluation in CommandRiskEvaluator / Decision Guard.
    public func classifyCategory(for command: String) -> AgentActionCategory {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        let appControlPrefixes = [
            "open ", "osascript", "screencapture", "pbcopy", "pbpaste",
            "pmset", "say ", "afplay", "shortcuts ", "defaults ", "killall ",
            "caffeinate", "networksetup", "airport", "bluetoothconnector"
        ]
        if appControlPrefixes.contains(where: { lower.hasPrefix($0) || lower.contains(" \($0)") }) {
            return .hostAppOrSystemControl
        }

        let fsChangePrefixes = [
            "rm ", "mv ", "cp ", "mkdir ", "rmdir ", "touch ",
            "chmod ", "chown ", "ln ", "tee "
        ]
        if fsChangePrefixes.contains(where: { lower.hasPrefix($0) || lower.contains(" \($0)") })
            || lower.contains(" > ") || lower.contains(">>") {
            return .hostFileSystemChange
        }

        return .hostTerminalCommand
    }

    /// Evaluates the risk of running a command on the user's Mac (heuristics + Decision API / LLM).
    public func evaluate(
        command: String,
        securityConfig: CoreSecurityConfig,
        aiConfig: AIRoutingConfig,
        apiKey: String?,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?
    ) async -> CommandRiskAssessment {
        if SkillActionPolicy.reservedHostAction(command) {
            return CommandRiskAssessment(command: command, level: .high, verdict: .block,
                requiresConfirmation: false, summary: "Use the installed Developer or Music action from an owner message. Do not retry via shell.",
                matchedRules: ["Dedicated skill action"])
        }
        let category = classifyCategory(for: command)
        return await riskEvaluator.evaluateAgentAction(
            category: category,
            actionDescription: command,
            securityConfig: securityConfig,
            aiConfig: aiConfig,
            apiKey: apiKey,
            decisionConfig: decisionConfig,
            decisionAPIKey: decisionAPIKey
        )
    }

    /// Executes an already evaluated (or user-approved) command on the Mac via a restricted non-login shell.
    /// Commands with a `.block` verdict are never executed.
    public func executeApprovedCommand(
        _ command: String,
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 30,
        assessment: CommandRiskAssessment
    ) async -> HostCommandExecutionResult {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return HostCommandExecutionResult(
                command: command,
                executed: false,
                exitCode: -1,
                stdout: "",
                stderr: "Empty command.",
                riskAssessment: assessment
            )
        }

        if assessment.verdict == .block || assessment.level == .critical || SkillActionPolicy.reservedHostAction(trimmed) {
            return HostCommandExecutionResult(
                command: trimmed,
                executed: false,
                exitCode: 126,
                stdout: "",
                stderr: "Command blocked by security guard: \(assessment.summary)",
                riskAssessment: assessment
            )
        }

        let cwd = workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Self.runZshCommandSync(
                    trimmed,
                    workingDirectory: cwd,
                    timeoutSeconds: max(1, timeoutSeconds),
                    assessment: assessment
                )
                continuation.resume(returning: result)
            }
        }
    }

    private static func runZshCommandSync(
        _ command: String,
        workingDirectory: URL,
        timeoutSeconds: TimeInterval,
        assessment: CommandRiskAssessment
    ) -> HostCommandExecutionResult {
        let process = Process()
        ProtectedHostShell.configure(process, command: command)
        process.currentDirectoryURL = workingDirectory

        var env = ProcessInfo.processInfo.environment
        let defaultPath = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(existing):\(defaultPath)"
        } else {
            env["PATH"] = defaultPath
        }
        env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        final class LockedBuffer: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func append(_ chunk: Data) {
                lock.lock()
                data.append(chunk)
                lock.unlock()
            }
            func snapshot() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return data
            }
        }

        let stdoutBuf = LockedBuffer()
        let stderrBuf = LockedBuffer()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                stdoutBuf.append(chunk)
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                stderrBuf.append(chunk)
            }
        }

        let finishedSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            finishedSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            return HostCommandExecutionResult(
                command: command,
                executed: false,
                exitCode: -1,
                stdout: "",
                stderr: "Failed to launch /bin/zsh: \(error.localizedDescription)",
                riskAssessment: assessment
            )
        }

        let waitResult = finishedSemaphore.wait(timeout: .now() + timeoutSeconds)
        var timedOut = false
        if waitResult == .timedOut {
            timedOut = true
            process.terminate()
            _ = finishedSemaphore.wait(timeout: .now() + 2)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        let trailingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        if !trailingOut.isEmpty { stdoutBuf.append(trailingOut) }
        let trailingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        if !trailingErr.isEmpty { stderrBuf.append(trailingErr) }

        let stdoutText = String(data: stdoutBuf.snapshot(), encoding: .utf8) ?? ""
        var stderrText = String(data: stderrBuf.snapshot(), encoding: .utf8) ?? ""
        if timedOut {
            let note = "Command timed out (\(Int(timeoutSeconds))s) and was terminated."
            stderrText = stderrText.isEmpty ? note : "\(stderrText)\n\(note)"
        }

        return HostCommandExecutionResult(
            command: command,
            executed: true,
            exitCode: timedOut ? 124 : process.terminationStatus,
            stdout: stdoutText,
            stderr: stderrText,
            riskAssessment: assessment
        )
    }
}

/// Keep the session database and the trusted Python runtime outside agent shell access.
enum ProtectedHostShell {
    static func overlapsTelegram(_ url: URL, includingParents: Bool = false) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenBot").resolvingSymlinksInPath().path.lowercased()
        return ["/sessions", "/runtime/telegram"].contains { suffix in
            let protected = root + suffix
            return path == protected || path.hasPrefix(protected + "/")
                || (includingParents && (path == "/" || protected.hasPrefix(path + "/")))
        }
    }


    static func configure(_ process: Process, command: String) {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenBot").resolvingSymlinksInPath().path
        let policy = """
        (version 1)
        (allow default)
        (deny file-read* file-write* (subpath (param "PRIVATE_ROOT")))
        (deny process-info* mach-priv-task-port)
        (allow process-info-pidinfo (target self))
        """
        process.arguments = ["-D", "PRIVATE_ROOT=" + root, "-p", policy, "/bin/zsh", "-f", "-c", command]
    }
}
