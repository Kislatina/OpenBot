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
        "да", "давай", "выполни", "выполняй", "запусти", "запускай",
        "подтверждаю", "разрешаю", "одобряю", "ок", "окей", "хорошо",
        "ага", "угу", "го", "yes", "y", "ok", "okay", "approve", "run",
        "+", "✅", "👍"
    ]

    private static let rejectTokens: Set<String> = [
        "нет", "отмена", "отмени", "не надо", "не нужно", "не выполняй",
        "стоп", "запретить", "отклонить", "no", "n", "cancel", "reject",
        "stop", "-", "❌", "👎"
    ]

    /// Разбирает короткий ответ пользователя в Telegram (включая расшифрованный голосовой ответ)
    /// на запрос подтверждения команды на Mac.
    public static func parse(_ rawText: String) -> HostCommandApprovalReply {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let voicePrefix = "[Голосовое сообщение пользователя, расшифровано локальным STT]:"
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

/// Исполнитель команд напрямую на macOS-хосте пользователя с обязательной проверкой через CommandRiskEvaluator.
public final class HostCommandExecutor: Sendable {
    private let riskEvaluator: CommandRiskEvaluator

    public init(riskEvaluator: CommandRiskEvaluator = CommandRiskEvaluator()) {
        self.riskEvaluator = riskEvaluator
    }

    /// Определяет категорию действия на macOS для точной оценки рисков в CommandRiskEvaluator / Decision Guard.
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

    /// Оценивает риск выполнения команды на Mac пользователя (эвристики + Decision API / LLM).
    public func evaluate(
        command: String,
        securityConfig: CoreSecurityConfig,
        aiConfig: AIRoutingConfig,
        apiKey: String?,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?
    ) async -> CommandRiskAssessment {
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

    /// Выполняет уже проверенную (или подтверждённую пользователем) команду на Mac через `/bin/zsh -lc`.
    /// Команды с вердиктом `.block` никогда не выполняются.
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
                stderr: "Пустая команда.",
                riskAssessment: assessment
            )
        }

        if assessment.verdict == .block || assessment.level == .critical {
            return HostCommandExecutionResult(
                command: trimmed,
                executed: false,
                exitCode: 126,
                stdout: "",
                stderr: "Команда заблокирована модулем безопасности: \(assessment.summary)",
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
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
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
                stderr: "Не удалось запустить /bin/zsh: \(error.localizedDescription)",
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
            let note = "Команда превысила таймаут (\(Int(timeoutSeconds))с) и была завершена."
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
