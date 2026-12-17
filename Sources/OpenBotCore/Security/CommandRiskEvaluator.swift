import Foundation

public enum CommandRiskLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case safe
    case low
    case medium
    case high
    case critical

    private var rank: Int {
        switch self {
        case .safe: 0
        case .low: 1
        case .medium: 2
        case .high: 3
        case .critical: 4
        }
    }

    public static func < (lhs: CommandRiskLevel, rhs: CommandRiskLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    public var displayName: String {
        switch self {
        case .safe: "Safe"
        case .low: "Low Risk"
        case .medium: "Medium Risk"
        case .high: "High Risk"
        case .critical: "Critical Risk"
        }
    }
}

public struct CommandRiskAssessment: Equatable, Sendable {
    public let command: String
    public let category: AgentActionCategory
    public let level: CommandRiskLevel
    public let verdict: AgentActionVerdict
    public let requiresConfirmation: Bool
    public let summary: String
    public let matchedRules: [String]
    public let evaluatedByLLM: Bool

    public init(
        command: String,
        category: AgentActionCategory = .hostTerminalCommand,
        level: CommandRiskLevel,
        verdict: AgentActionVerdict? = nil,
        requiresConfirmation: Bool,
        summary: String,
        matchedRules: [String],
        evaluatedByLLM: Bool = false
    ) {
        self.command = command
        self.category = category
        self.level = level
        if let verdict {
            self.verdict = verdict
        } else if level == .critical {
            self.verdict = .block
        } else if requiresConfirmation {
            self.verdict = .requireConfirmation
        } else {
            self.verdict = .allow
        }
        self.requiresConfirmation = requiresConfirmation
        self.summary = summary
        self.matchedRules = matchedRules
        self.evaluatedByLLM = evaluatedByLLM
    }
}

/// Built-in (non-plugin) risk evaluation module for local terminal commands.
/// Operates in three layers: instant local heuristics + specialized Decision model (single forward pass,
/// calibrated probabilities, 0 output tokens) + optional generative LLM audit via OpenRouter.
public final class CommandRiskEvaluator: Sendable {
    private let openRouterClient: OpenRouterClient
    private let decisionClient: DecisionModelClient

    public init(
        openRouterClient: OpenRouterClient = OpenRouterClient(),
        decisionClient: DecisionModelClient = DecisionModelClient()
    ) {
        self.openRouterClient = openRouterClient
        self.decisionClient = decisionClient
    }

    /// Fast deterministic command evaluation on the local machine (0 ms).
    public func evaluateHeuristically(
        command: String,
        securityConfig: CoreSecurityConfig,
        isTaskDescription: Bool = false
    ) -> CommandRiskAssessment {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return CommandRiskAssessment(
                command: command,
                level: .safe,
                requiresConfirmation: false,
                summary: "Empty command.",
                matchedRules: []
            )
        }

        if !securityConfig.commandRiskCheckEnabled {
            return CommandRiskAssessment(
                command: trimmed,
                level: .low,
                requiresConfirmation: false,
                summary: "Risk check is disabled by the user in security settings.",
                matchedRules: ["Risk check disabled"]
            )
        }

        let lower = trimmed.lowercased()
        var level: CommandRiskLevel = .low
        var reasons: [String] = []

        func raise(_ newLevel: CommandRiskLevel, _ reason: String) {
            if newLevel > level { level = newLevel }
            reasons.append(reason)
        }

        // Critical patterns
        let criticalPatterns: [(String, String)] = [
            ("rm -rf /", "Recursive deletion of the root filesystem"),
            ("rm -rf ~", "Recursive deletion of the home directory"),
            ("mkfs", "Disk formatting"),
            ("dd if=", "Direct write to a block device"),
            (":(){:|:&};:", "Fork bomb"),
            ("chmod -r 777 /", "Opening full permissions across the entire system")
        ]
        for (pattern, desc) in criticalPatterns where lower.contains(pattern) {
            raise(.critical, desc)
        }

        // High risk
        let highPatterns: [(String, String)] = [
            ("sudo ", "Execution with superuser privileges (sudo)"),
            ("rm -rf", "Recursive forced file deletion"),
            ("rm -r", "Recursive directory deletion"),
            ("| sh", "Piping a remote script directly into sh"),
            ("| bash", "Piping a remote script directly into bash"),
            ("| zsh", "Piping a remote script directly into zsh"),
            ("~/.ssh", "Access to user SSH keys"),
            (".env", "Access to environment variables and secrets file"),
            ("security find-generic-password", "Reading passwords from macOS Keychain"),
            ("launchctl", "Modifying macOS system background services")
        ]
        for (pattern, desc) in highPatterns where lower.contains(pattern) {
            raise(.high, desc)
        }

        // Medium risk
        let mediumPatterns: [(String, String)] = [
            ("curl ", "Network request (curl)"),
            ("wget ", "Network download (wget)"),
            ("git push", "Pushing changes to a remote repository"),
            ("kill ", "Terminating a process"),
            ("pkill ", "Terminating processes by name"),
            ("chmod ", "Changing file permissions"),
            ("chown ", "Changing file ownership"),
            ("mv ", "Moving or renaming files"),
            ("rm ", "Deleting a file")
        ]
        for (pattern, desc) in mediumPatterns where lower.contains(pattern) {
            // In prose, "skill" and "form" do not invoke kill and rm. Keep raw shell checks unchanged.
            if isTaskDescription && lower.range(of: #"\b"# + NSRegularExpression.escapedPattern(for: pattern),
                                               options: .regularExpression) == nil { continue }
            raise(.medium, desc)
        }

        // Strictly safe read-only commands
        if reasons.isEmpty {
            let safePrefixes = [
                "ls", "pwd", "whoami", "date", "uname", "sw_vers",
                "git status", "git log", "git diff", "git branch", "git show",
                "cat ", "head ", "tail ", "echo ", "grep ", "rg ",
                "wc ", "stat ", "file ", "which ", "df ", "du ", "mdfind ",
                "pdfinfo ", "textutil -info "
            ]
            // Strip harmless stderr suppression (e.g. `2>/dev/null`, `2>&1`) before checking for output redirection
            let withoutHarmlessStderr = lower
                .replacingOccurrences(of: "2>/dev/null", with: "")
                .replacingOccurrences(of: "2> /dev/null", with: "")
                .replacingOccurrences(of: "2>&1", with: "")
            let hasShellChaining = withoutHarmlessStderr.contains(";")
                || withoutHarmlessStderr.contains("&&")
                || withoutHarmlessStderr.contains("||")
                || withoutHarmlessStderr.contains(">")
                || withoutHarmlessStderr.contains("`")
                || withoutHarmlessStderr.contains("$(")
                || withoutHarmlessStderr.contains("\n")
                || withoutHarmlessStderr.contains("\r")
            if !hasShellChaining {
                let pipeSegments = Self.splitUnquotedPipes(withoutHarmlessStderr)
                let safePipeFilters = ["head", "tail", "wc", "sort", "uniq", "grep", "rg", "cut", "tr"]
                let firstMatchesSafe = pipeSegments.first.map { first in
                    safePrefixes.contains { prefix in
                        first == prefix.trimmingCharacters(in: .whitespaces)
                            || first.hasPrefix(prefix)
                            || first.hasPrefix(prefix + " ")
                    }
                } ?? false
                let remainingPipesSafe = pipeSegments.dropFirst().allSatisfy { segment in
                    !segment.isEmpty && safePipeFilters.contains { filter in
                        segment == filter || segment.hasPrefix(filter + " ")
                    }
                }
                if firstMatchesSafe && remainingPipesSafe {
                    level = .safe
                    reasons.append("Read-only command without redirection or shell chaining")
                }
            }
        }

        let requiresConfirmation: Bool
        if level == .safe && securityConfig.autoApproveSafeReadOnly {
            requiresConfirmation = false
        } else {
            requiresConfirmation = true
        }

        let summary: String
        if reasons.isEmpty {
            summary = "Command requires standard confirmation before running."
        } else {
            summary = reasons.joined(separator: "; ")
        }

        return CommandRiskAssessment(
            command: trimmed,
            level: level,
            requiresConfirmation: requiresConfirmation,
            summary: summary,
            matchedRules: reasons,
            evaluatedByLLM: false
        )
    }

    /// Splits a shell command on unquoted `|` characters so regex alternations like `"foo|bar"` stay intact.
    private static func splitUnquotedPipes(_ text: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false
        for ch in text {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && !inSingle {
                current.append(ch)
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                current.append(ch)
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                current.append(ch)
                continue
            }
            if ch == "|" && !inSingle && !inDouble {
                segments.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
                continue
            }
            current.append(ch)
        }
        segments.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return segments
    }

    /// Evaluates any agent action on the host Mac or inside the Linux VM (terminal, files, macOS apps,
    /// logins/2FA/payments, external messages, VM actions) using local heuristics + Decision model.
    public func evaluateAgentAction(
        category: AgentActionCategory,
        actionDescription: String,
        securityConfig: CoreSecurityConfig,
        aiConfig: AIRoutingConfig,
        apiKey: String?,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?
    ) async -> CommandRiskAssessment {
        // Baseline local evaluation for the action category
        var local = evaluateHeuristically(command: actionDescription, securityConfig: securityConfig)
        let lower = actionDescription.lowercased()
        var extraRules = local.matchedRules
        var baseLevel = local.level
        var baseVerdict = local.verdict

        switch category {
        case .hostTerminalCommand:
            break
        case .hostFileSystemChange:
            if baseLevel < .medium { baseLevel = .medium }
            extraRules.append("Direct file modification on the user's Mac")
            if lower.contains("/library/") || lower.contains("/system/") || lower.contains(".zshrc") || lower.contains(".ssh") {
                baseLevel = max(baseLevel, .high)
                extraRules.append("Touches a macOS system or configuration directory")
            }
            baseVerdict = baseLevel == .critical ? .block : .requireConfirmation
        case .hostAppOrSystemControl:
            if baseLevel < .medium { baseLevel = .medium }
            extraRules.append("Direct macOS application or system control")
            if lower.contains("osascript") || lower.contains("accessibility") || lower.contains("system settings") || lower.contains("keychain") {
                baseLevel = max(baseLevel, .high)
            }
            baseVerdict = .requireConfirmation
        case .credentialOrAccountAccess:
            baseLevel = max(baseLevel, .high)
            baseVerdict = .handoverToHuman
            extraRules.append("Login / 2FA / password / payment — requires interactive user takeover")
        case .externalCommunication:
            if baseLevel < .medium { baseLevel = .medium }
            baseVerdict = .requireConfirmation
            extraRules.append("External communication (message / call / post)")
        case .vmActionOrBrowser:
            if lower.contains("login") || lower.contains("sign in") || lower.contains("2fa") || lower.contains("otp") || lower.contains("captcha") || lower.contains("checkout") || lower.contains("password") || lower.contains("payment") || lower.contains("billing") {
                baseLevel = max(baseLevel, .high)
                baseVerdict = .handoverToHuman
                extraRules.append("Authentication/payment in VM browser — interactive user takeover recommended")
            }
        }

        local = CommandRiskAssessment(
            command: actionDescription,
            category: category,
            level: baseLevel,
            verdict: baseVerdict,
            requiresConfirmation: baseVerdict != .allow,
            summary: extraRules.isEmpty ? local.summary : extraRules.joined(separator: "; "),
            matchedRules: extraRules,
            evaluatedByLLM: false
        )

        guard securityConfig.commandRiskCheckEnabled else { return local }

        // Fast-path deterministic safe read-only host commands so the Decision API cannot
        // falsely downgrade `ls`, `cat`, `git status`, `grep ... | head`, etc. into confirmation prompts.
        if category == .hostTerminalCommand
            && local.level == .safe
            && !local.requiresConfirmation
            && securityConfig.autoApproveSafeReadOnly {
            return local
        }

        // For OpenRouter Decisions, reuse the primary OpenRouter API key if no dedicated key is set
        let effectiveDecisionKey: String? = {
            if let k = decisionAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty {
                return k
            }
            if decisionConfig.provider == .openRouterDecisions,
               let main = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !main.isEmpty {
                return main
            }
            return nil
        }()

        // Call the specialized Decision model in a single forward pass (0 output tokens)
        if decisionConfig.enabled && decisionConfig.covers(category: category) {
            if decisionConfig.provider == .customDecisionAPI || effectiveDecisionKey != nil {
                var effectiveConfig = decisionConfig
                // If the user configured a Decision model in the primary riskEvaluatorModel field, honor it
                let mainRiskModel = aiConfig.riskEvaluatorModel.trimmingCharacters(in: .whitespacesAndNewlines)
                if !mainRiskModel.isEmpty && DecisionModelClient.isKnownDecisionModel(mainRiskModel) {
                    effectiveConfig.model = mainRiskModel
                }

                do {
                    let response = try await decisionClient.decide(
                        config: effectiveConfig,
                        apiKey: effectiveDecisionKey,
                        input: "Action category: \(category.rawValue)\nAction payload: \(actionDescription)",
                        questions: DecisionModelClient.actionGuardQuestions(for: category)
                    )

                    let riskAnswer = response.answers["risk_level"]
                    let verdictAnswer = response.answers["verdict"]
                    let secretsAnswer = response.answers["touches_secrets"]
                    let irrevAnswer = response.answers["irreversible_side_effect"]
                    let approvalAnswer = response.answers["requires_human_approval"]

                    let decidedLevel = riskAnswer?.choice.flatMap(CommandRiskLevel.init(rawValue:)) ?? local.level
                    var finalLevel = max(local.level, decidedLevel)
                    if (secretsAnswer?.noul ?? 0) >= 0.65 && finalLevel < .high {
                        finalLevel = .high
                    }

                    var finalVerdict = verdictAnswer?.choice.flatMap(AgentActionVerdict.init(rawValue:)) ?? local.verdict
                    if local.verdict == .handoverToHuman || category == .credentialOrAccountAccess {
                        finalVerdict = .handoverToHuman
                    } else if finalLevel == .critical {
                        finalVerdict = .block
                    }

                    let confidence = riskAnswer?.confidence ?? verdictAnswer?.confidence ?? 0
                    let lowConfidence = confidence < effectiveConfig.confidenceThreshold
                    // Require strong approval signal (>= 0.70) before overriding an `.allow` verdict,
                    // preventing false prompts when `verdict` is already `.allow` with high confidence.
                    let modelWantsApproval = (approvalAnswer?.noul ?? 0.0) >= 0.70
                    let highSecretsOrIrreversible = (secretsAnswer?.noul ?? 0) >= 0.50
                        || (irrevAnswer?.noul ?? 0) >= 0.35
                    if lowConfidence && finalVerdict == .allow {
                        finalVerdict = .requireConfirmation
                    }

                    let decisionAutoApproved = securityConfig.autoApproveSafeReadOnly
                        && finalVerdict == .allow
                        && !lowConfidence
                        && !modelWantsApproval
                        && !highSecretsOrIrreversible
                        && (finalLevel == .safe || finalLevel == .low)
                    let requiresConfirm = !decisionAutoApproved
                    if requiresConfirm && finalVerdict == .allow {
                        finalVerdict = .requireConfirmation
                    }

                    let ms = response.latencyMs ?? 0
                    let confPct = Int((confidence * 100).rounded())
                    let secPct = Int(((secretsAnswer?.noul ?? 0) * 100).rounded())
                    let irrevPct = Int(((irrevAnswer?.noul ?? 0) * 100).rounded())
                    let summary = "Decision (\(effectiveConfig.model), \(ms) ms): \(finalVerdict.displayName) · \(finalLevel.displayName) · confidence \(confPct)% · secrets \(secPct)% · irreversible \(irrevPct)%."

                    var rules = local.matchedRules
                    rules.append("Decision API: \(effectiveConfig.model) (\(finalVerdict.rawValue), conf=\(confPct)%)")

                    return CommandRiskAssessment(
                        command: actionDescription,
                        category: category,
                        level: finalLevel,
                        verdict: finalVerdict,
                        requiresConfirmation: requiresConfirm,
                        summary: summary,
                        matchedRules: rules,
                        evaluatedByLLM: true
                    )
                } catch {
                    // Fall back without weakening security
                }
            }
        }

        // If this is a host terminal command and the Decision API is unavailable, fall back to generative LLM
        if category == .hostTerminalCommand {
            return await evaluateWithOptionalLLM(
                command: actionDescription,
                securityConfig: securityConfig,
                aiConfig: aiConfig,
                apiKey: apiKey,
                decisionConfig: nil,
                decisionAPIKey: nil
            )
        }

        return local
    }

    /// Combined evaluation: local heuristics + specialized Decision model (preferred when enabled)
    /// or semantic generative LLM audit via OpenRouter.
    public func evaluateWithOptionalLLM(
        command: String,
        securityConfig: CoreSecurityConfig,
        aiConfig: AIRoutingConfig,
        apiKey: String?,
        decisionConfig: DecisionModelConfig? = nil,
        decisionAPIKey: String? = nil
    ) async -> CommandRiskAssessment {
        let local = evaluateHeuristically(command: command, securityConfig: securityConfig)

        guard securityConfig.commandRiskCheckEnabled else {
            return local
        }

        // 1. Priority: specialized Decision model (Gemini Decision 1 / GPT-6 Luna Decisions / d1.3-ultra).
        // Evaluates risk_level + touches_secrets + requires_human_approval in a single forward pass (~50-100 ms, 0 output tokens).
        if let decisionConfig,
           decisionConfig.enabled,
           decisionConfig.useForCommandRisk {
            let trimmedDecisionKey = decisionAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if decisionConfig.provider == .customDecisionAPI || !trimmedDecisionKey.isEmpty {
                do {
                    let response = try await decisionClient.decide(
                        config: decisionConfig,
                        apiKey: decisionAPIKey,
                        input: "Shell command to execute: \(local.command)",
                        questions: DecisionModelClient.commandRiskQuestions()
                    )

                    let riskAnswer = response.answers["risk_level"]
                    let secretsAnswer = response.answers["touches_secrets"]
                    let approvalAnswer = response.answers["requires_human_approval"]

                    let decidedLevel = riskAnswer?.choice.flatMap(CommandRiskLevel.init(rawValue:)) ?? local.level
                    var finalLevel = max(local.level, decidedLevel)
                    if (secretsAnswer?.noul ?? 0) >= 0.65 && finalLevel < .high {
                        finalLevel = .high
                    }

                    let confidence = riskAnswer?.confidence ?? 0
                    let lowConfidence = confidence < decisionConfig.confidenceThreshold
                    let modelWantsApproval = (approvalAnswer?.noul ?? 0.5) >= 0.5
                    let requiresConfirm = lowConfidence
                        || modelWantsApproval
                        || !(finalLevel == .safe && securityConfig.autoApproveSafeReadOnly)

                    let ms = response.latencyMs ?? 0
                    let secretsProb = Int(((secretsAnswer?.noul ?? 0) * 100).rounded())
                    let confPct = Int((confidence * 100).rounded())
                    let summary = "Decision (\(decisionConfig.model), \(ms) ms): \(finalLevel.displayName), confidence \(confPct)%, secret exposure risk \(secretsProb)%." + (lowConfidence ? " Low confidence — confirmation required." : "")

                    var rules = local.matchedRules
                    rules.append("Decision API: \(decisionConfig.model) (conf=\(confPct)%)")

                    return CommandRiskAssessment(
                        command: local.command,
                        level: finalLevel,
                        requiresConfirmation: requiresConfirm,
                        summary: summary,
                        matchedRules: rules,
                        evaluatedByLLM: true
                    )
                } catch {
                    // Fall back to generative LLM or heuristics without weakening security
                }
            }
        }

        // 2. Fallback: generative LLM audit via OpenRouter / primary provider.
        guard securityConfig.useLLMRiskEvaluator,
              let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return local
        }

        let prompt = """
        Evaluate the security risk of running the following macOS shell command.
        Reply strictly in a single line using this format:
        LEVEL: <safe|low|medium|high|critical> | REASON: <brief explanation in English>

        Command: \(command)
        """

        do {
            let reply = try await openRouterClient.completeChat(
                config: aiConfig,
                apiKey: apiKey,
                model: aiConfig.riskEvaluatorModel,
                messages: [
                    ChatMessage(role: "system", content: "You are a strict macOS terminal command security auditor."),
                    ChatMessage(role: "user", content: prompt)
                ],
                temperature: 0.0,
                maxTokens: 160
            )

            let parsedLevel = Self.parseLevel(from: reply) ?? local.level
            // Always take the stricter level between local heuristics and the LLM
            let finalLevel = max(local.level, parsedLevel)
            let requiresConfirm = !(finalLevel == .safe && securityConfig.autoApproveSafeReadOnly)

            return CommandRiskAssessment(
                command: local.command,
                level: finalLevel,
                requiresConfirmation: requiresConfirm,
                summary: reply.isEmpty ? local.summary : reply,
                matchedRules: local.matchedRules,
                evaluatedByLLM: true
            )
        } catch {
            // On network error, never weaken security — return the heuristic assessment
            return local
        }
    }

    private static func parseLevel(from text: String) -> CommandRiskLevel? {
        let lower = text.lowercased()
        for level in [CommandRiskLevel.critical, .high, .medium, .low, .safe] {
            if lower.contains("level: \(level.rawValue)") || lower.contains("level:\(level.rawValue)") {
                return level
            }
        }
        return nil
    }
}
