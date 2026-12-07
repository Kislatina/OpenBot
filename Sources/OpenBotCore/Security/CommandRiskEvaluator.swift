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
        case .safe: "Безопасно"
        case .low: "Низкий риск"
        case .medium: "Средний риск"
        case .high: "Высокий риск"
        case .critical: "Критический риск"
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

/// Встроенный (не плагин!) модуль оценки рисков локальных терминальных команд.
/// Работает в три слоя: мгновенные локальные эвристики + специализированная Decision-модель (single forward pass,
/// откалиброванные вероятности, 0 output tokens) + опциональный генеративный LLM-аудит через OpenRouter.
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

    /// Быстрая детерминированная оценка команды на локальной машине (0 мс).
    public func evaluateHeuristically(
        command: String,
        securityConfig: CoreSecurityConfig
    ) -> CommandRiskAssessment {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return CommandRiskAssessment(
                command: command,
                level: .safe,
                requiresConfirmation: false,
                summary: "Пустая команда.",
                matchedRules: []
            )
        }

        if !securityConfig.commandRiskCheckEnabled {
            return CommandRiskAssessment(
                command: trimmed,
                level: .low,
                requiresConfirmation: false,
                summary: "Проверка рисков отключена пользователем в настройках безопасности.",
                matchedRules: ["Проверка отключена"]
            )
        }

        let lower = trimmed.lowercased()
        var level: CommandRiskLevel = .low
        var reasons: [String] = []

        func raise(_ newLevel: CommandRiskLevel, _ reason: String) {
            if newLevel > level { level = newLevel }
            reasons.append(reason)
        }

        // Критические паттерны
        let criticalPatterns: [(String, String)] = [
            ("rm -rf /", "Рекурсивное удаление корневой файловой системы"),
            ("rm -rf ~", "Рекурсивное удаление домашней директории"),
            ("mkfs", "Форматирование диска"),
            ("dd if=", "Прямая запись на блочное устройство"),
            (":(){:|:&};:", "Fork-бомба"),
            ("chmod -r 777 /", "Открытие полных прав на всю систему")
        ]
        for (pattern, desc) in criticalPatterns where lower.contains(pattern) {
            raise(.critical, desc)
        }

        // Высокий риск
        let highPatterns: [(String, String)] = [
            ("sudo ", "Запуск с правами суперпользователя (sudo)"),
            ("rm -rf", "Рекурсивное принудительное удаление файлов"),
            ("rm -r", "Рекурсивное удаление директорий"),
            ("| sh", "Запуск удалённого скрипта напрямую в shell"),
            ("| bash", "Запуск удалённого скрипта напрямую в bash"),
            ("| zsh", "Запуск удалённого скрипта напрямую в zsh"),
            ("~/.ssh", "Доступ к SSH-ключам пользователя"),
            (".env", "Доступ к файлу переменных окружения и секретов"),
            ("security find-generic-password", "Чтение паролей из macOS Keychain"),
            ("launchctl", "Изменение системных фоновых служб macOS")
        ]
        for (pattern, desc) in highPatterns where lower.contains(pattern) {
            raise(.high, desc)
        }

        // Средний риск
        let mediumPatterns: [(String, String)] = [
            ("curl ", "Сетевой запрос (curl)"),
            ("wget ", "Загрузка данных из сети (wget)"),
            ("git push", "Отправка изменений в удалённый репозиторий"),
            ("kill ", "Завершение процесса"),
            ("pkill ", "Завершение процессов по имени"),
            ("chmod ", "Изменение прав доступа к файлам"),
            ("chown ", "Изменение владельца файлов"),
            ("mv ", "Перемещение или переименование файлов"),
            ("rm ", "Удаление файла")
        ]
        for (pattern, desc) in mediumPatterns where lower.contains(pattern) {
            raise(.medium, desc)
        }

        // Строго безопасные read-only команды
        if reasons.isEmpty {
            let safePrefixes = ["ls", "pwd", "whoami", "date", "uname", "sw_vers", "git status", "git log", "cat ", "head ", "tail ", "echo "]
            let hasShellChaining = lower.contains(";") || lower.contains("&&") || lower.contains("||") || lower.contains(">") || lower.contains("`") || lower.contains("$(")
            if !hasShellChaining, safePrefixes.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") || lower.hasPrefix($0) }) {
                level = .safe
                reasons.append("Только чтение без перенаправления и цепочек команд")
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
            summary = "Команда требует стандартного подтверждения перед запуском."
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

    /// Оценивает любое действие агента на ПК или в Linux VM (терминал, файлы, приложения macOS,
    /// логины/2FA/оплаты, внешние сообщения, действия в VM) с помощью локальных эвристик + Decision-модели.
    public func evaluateAgentAction(
        category: AgentActionCategory,
        actionDescription: String,
        securityConfig: CoreSecurityConfig,
        aiConfig: AIRoutingConfig,
        apiKey: String?,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?
    ) async -> CommandRiskAssessment {
        // Базовая локальная оценка для категории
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
            extraRules.append("Изменение файлов напрямую на ПК пользователя")
            if lower.contains("/library/") || lower.contains("/system/") || lower.contains(".zshrc") || lower.contains(".ssh") {
                baseLevel = max(baseLevel, .high)
                extraRules.append("Затронута системная или конфигурационная директория macOS")
            }
            baseVerdict = baseLevel == .critical ? .block : .requireConfirmation
        case .hostAppOrSystemControl:
            if baseLevel < .medium { baseLevel = .medium }
            extraRules.append("Прямое управление приложением или системой macOS")
            if lower.contains("osascript") || lower.contains("accessibility") || lower.contains("system settings") || lower.contains("keychain") {
                baseLevel = max(baseLevel, .high)
            }
            baseVerdict = .requireConfirmation
        case .credentialOrAccountAccess:
            baseLevel = max(baseLevel, .high)
            baseVerdict = .handoverToHuman
            extraRules.append("Логин / 2FA / пароль / платёж — требуется перехват управления пользователем")
        case .externalCommunication:
            if baseLevel < .medium { baseLevel = .medium }
            baseVerdict = .requireConfirmation
            extraRules.append("Внешняя коммуникация (сообщение / звонок / публикация)")
        case .vmActionOrBrowser:
            if lower.contains("login") || lower.contains("sign in") || lower.contains("2fa") || lower.contains("otp") || lower.contains("captcha") || lower.contains("checkout") || lower.contains("парол") || lower.contains("войти") || lower.contains("оплат") {
                baseLevel = max(baseLevel, .high)
                baseVerdict = .handoverToHuman
                extraRules.append("Авторизация/оплата в браузере VM — рекомендуется перехват управления пользователем")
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

        // Для OpenRouter Decisions можно переиспользовать основной OpenRouter API ключ, если отдельный не задан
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

        // Вызываем специализированную Decision-модель за один forward pass (0 output tokens)
        if decisionConfig.enabled && decisionConfig.covers(category: category) {
            if decisionConfig.provider == .customDecisionAPI || effectiveDecisionKey != nil {
                var effectiveConfig = decisionConfig
                // Если пользователь вписал модель в основном поле riskEvaluatorModel и это Decision-модель, уважаем её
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
                    let modelWantsApproval = (approvalAnswer?.noul ?? 0.5) >= 0.5
                    if lowConfidence && finalVerdict == .allow {
                        finalVerdict = .requireConfirmation
                    }

                    let requiresConfirm = finalVerdict != .allow
                        || modelWantsApproval
                        || !(finalLevel == .safe && securityConfig.autoApproveSafeReadOnly)

                    let ms = response.latencyMs ?? 0
                    let confPct = Int((confidence * 100).rounded())
                    let secPct = Int(((secretsAnswer?.noul ?? 0) * 100).rounded())
                    let irrevPct = Int(((irrevAnswer?.noul ?? 0) * 100).rounded())
                    let summary = "Decision (\(effectiveConfig.model), \(ms) мс): \(finalVerdict.displayName) · \(finalLevel.displayName) · уверенность \(confPct)% · секреты \(secPct)% · необратимость \(irrevPct)%."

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
                    // Fallback без ослабления безопасности
                }
            }
        }

        // Если это обычная команда терминала и Decision API недоступен — пробуем fallback на генеративную LLM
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

    /// Комбинированная оценка: локальные эвристики + специализированная Decision-модель (приоритетно, если включена)
    /// либо семантический генеративный LLM-аудит через OpenRouter.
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

        // 1. Приоритет — специализированная Decision-модель (Gemini Decision 1 / GPT-6 Luna Decisions / d1.3-ultra).
        // Оценивает risk_level + touches_secrets + requires_human_approval за один forward pass (~50-100 мс, 0 output tokens).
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
                    let summary = "Decision (\(decisionConfig.model), \(ms) мс): \(finalLevel.displayName), уверенность \(confPct)%, риск утечки секретов \(secretsProb)%." + (lowConfidence ? " Низкая уверенность — требуется подтверждение." : "")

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
                    // Fallback к генеративной LLM или эвристикам без ослабления безопасности
                }
            }
        }

        // 2. Fallback — генеративный LLM-аудит через OpenRouter / основной провайдер.
        guard securityConfig.useLLMRiskEvaluator,
              let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return local
        }

        let prompt = """
        Оцени риск запуска следующей macOS shell-команды.
        Ответь строго в формате одной строки:
        LEVEL: <safe|low|medium|high|critical> | REASON: <краткое объяснение на русском>

        Команда: \(command)
        """

        do {
            let reply = try await openRouterClient.completeChat(
                config: aiConfig,
                apiKey: apiKey,
                model: aiConfig.riskEvaluatorModel,
                messages: [
                    ChatMessage(role: "system", content: "Ты строгий аудитор безопасности терминальных команд macOS."),
                    ChatMessage(role: "user", content: prompt)
                ],
                temperature: 0.0,
                maxTokens: 160
            )

            let parsedLevel = Self.parseLevel(from: reply) ?? local.level
            // Всегда берём более строгий уровень между эвристикой и LLM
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
            // При ошибке сети не ослабляем безопасность — возвращаем эвристическую оценку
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
