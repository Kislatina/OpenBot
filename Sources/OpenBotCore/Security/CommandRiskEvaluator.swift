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
    public let level: CommandRiskLevel
    public let requiresConfirmation: Bool
    public let summary: String
    public let matchedRules: [String]
    public let evaluatedByLLM: Bool

    public init(
        command: String,
        level: CommandRiskLevel,
        requiresConfirmation: Bool,
        summary: String,
        matchedRules: [String],
        evaluatedByLLM: Bool = false
    ) {
        self.command = command
        self.level = level
        self.requiresConfirmation = requiresConfirmation
        self.summary = summary
        self.matchedRules = matchedRules
        self.evaluatedByLLM = evaluatedByLLM
    }
}

/// Встроенный (не плагин!) модуль оценки рисков локальных терминальных команд.
/// Работает в два слоя: мгновенные локальные эвристики + опциональный LLM-аудит через OpenRouter.
public final class CommandRiskEvaluator: Sendable {
    private let openRouterClient: OpenRouterClient

    public init(openRouterClient: OpenRouterClient = OpenRouterClient()) {
        self.openRouterClient = openRouterClient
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

    /// Комбинированная оценка: локальные эвристики + семантический LLM-аудит через OpenRouter (если включён и есть ключ).
    public func evaluateWithOptionalLLM(
        command: String,
        securityConfig: CoreSecurityConfig,
        aiConfig: AIRoutingConfig,
        apiKey: String?
    ) async -> CommandRiskAssessment {
        let local = evaluateHeuristically(command: command, securityConfig: securityConfig)

        guard securityConfig.commandRiskCheckEnabled,
              securityConfig.useLLMRiskEvaluator,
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
