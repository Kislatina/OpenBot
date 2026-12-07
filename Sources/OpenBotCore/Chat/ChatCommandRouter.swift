import Foundation

// MARK: - Command Descriptor (for /help & macOS UI)

public struct ChatCommandDescriptor: Equatable, Sendable, Identifiable {
    public let id: String
    public let usage: String
    public let aliases: [String]
    public let summary: String
    public let category: String

    public init(
        id: String,
        usage: String,
        aliases: [String] = [],
        summary: String,
        category: String
    ) {
        self.id = id
        self.usage = usage
        self.aliases = aliases
        self.summary = summary
        self.category = category
    }
}

// MARK: - Subcommands

public enum SkillsSubcommand: Equatable, Sendable {
    case list
    case catalog
    case install(target: String)
    case enable(id: String)
    case disable(id: String)
    case info(id: String)
    case create(rawSpec: String)
    case delete(id: String)
}

public enum VMSubcommand: String, Equatable, Sendable {
    case status
    case start
    case pause
    case resume
    case stop
}

// MARK: - Parsed Chat Command

public enum ChatCommand: Equatable, Sendable {
    case help
    case newSession
    case clearHistory
    case compact
    case cancel
    case status
    case model(newModel: String?)
    case skills(SkillsSubcommand)
    case useSkill(id: String, prompt: String?)
    case unuseSkill(id: String?)
    case invokeSkill(id: String, prompt: String?)
    case memory(query: String?)
    case remember(text: String)
    case vm(VMSubcommand)
    case call(purpose: String?)
    case unknown(command: String)
}

// MARK: - Chat Command Router

public enum ChatCommandRouter {
    public static let builtInCommands: [ChatCommandDescriptor] = [
        // Диалог и контекст
        ChatCommandDescriptor(
            id: "new",
            usage: "/new",
            aliases: [],
            summary: "Начать новый диалог: очистить историю, активные скиллы и ожидания",
            category: "Диалог"
        ),
        ChatCommandDescriptor(
            id: "clear",
            usage: "/clear",
            aliases: ["/reset"],
            summary: "Очистить историю сообщений текущего чата",
            category: "Диалог"
        ),
        ChatCommandDescriptor(
            id: "compact",
            usage: "/compact",
            aliases: [],
            summary: "Сжать длинный контекст чата в краткое резюме без потери сути",
            category: "Диалог"
        ),
        ChatCommandDescriptor(
            id: "cancel",
            usage: "/cancel",
            aliases: [],
            summary: "Отменить ожидающее подтверждение команды на Mac",
            category: "Диалог"
        ),

        // Скиллы
        ChatCommandDescriptor(
            id: "skills",
            usage: "/skills [catalog|install|new|info|enable|disable|delete]",
            aliases: [],
            summary: "Управление скиллами: список, каталог, установка по URL/пресету, создание и удаление",
            category: "Скиллы"
        ),
        ChatCommandDescriptor(
            id: "use",
            usage: "/use <id-скилла> [запрос]",
            aliases: ["/skill"],
            summary: "Активировать скилл в этом чате (или сразу выполнить запрос с ним). `/use off` — снять",
            category: "Скиллы"
        ),
        ChatCommandDescriptor(
            id: "unuse",
            usage: "/unuse [id-скилла]",
            aliases: [],
            summary: "Открепить конкретный скилл или все активные скиллы в этом чате",
            category: "Скиллы"
        ),

        // Память и система
        ChatCommandDescriptor(
            id: "memory",
            usage: "/memory [поиск]",
            aliases: ["/mem"],
            summary: "Статистика Obsidian Vault или быстрый поиск по заметкам",
            category: "Память"
        ),
        ChatCommandDescriptor(
            id: "remember",
            usage: "/remember <текст заметки>",
            aliases: [],
            summary: "Мгновенно сохранить факт или идею в Obsidian Vault",
            category: "Память"
        ),
        ChatCommandDescriptor(
            id: "status",
            usage: "/status",
            aliases: [],
            summary: "Сводка состояния OpenBot: AI-модель, VM, STT, память, скиллы и контекст",
            category: "Система"
        ),
        ChatCommandDescriptor(
            id: "model",
            usage: "/model [provider/model-id]",
            aliases: [],
            summary: "Показать текущую AI-модель или переключить основную модель на лету",
            category: "Система"
        ),
        ChatCommandDescriptor(
            id: "vm",
            usage: "/vm [status|start|pause|resume|stop]",
            aliases: [],
            summary: "Статус и управление локальной Linux VM из чата",
            category: "Система"
        ),
        ChatCommandDescriptor(
            id: "call",
            usage: "/call [цель звонка]",
            aliases: [],
            summary: "Позвонить владельцу голосом в Telegram (Realtime Voice)",
            category: "Система"
        ),
        ChatCommandDescriptor(
            id: "help",
            usage: "/help",
            aliases: ["/start", "/commands"],
            summary: "Показать список всех команд и доступных скиллов",
            category: "Система"
        )
    ]

    /// Разбирает входящее сообщение. Возвращает `nil`, если сообщение не является slash-командой.
    public static func parse(_ rawText: String, availableSkills: [AgentSkill] = []) -> ChatCommand? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), trimmed.count > 1 else {
            return nil
        }

        // Извлекаем первое слово (саму команду) и остаток строки (аргументы)
        let firstSpace = trimmed.firstIndex(where: { $0.isWhitespace })
        let rawCommandToken = firstSpace.map { String(trimmed[..<$0]) } ?? trimmed
        let rawArgument = firstSpace.map { String(trimmed[$0...]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""

        // Убираем ведущий "/" и возможный суффикс "@botname"
        let withoutSlash = String(rawCommandToken.dropFirst())
        let commandName = withoutSlash.split(separator: "@", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        guard !commandName.isEmpty else { return nil }

        switch commandName {
        case "help", "start", "commands":
            return .help

        case "new":
            return .newSession

        case "clear", "reset":
            return .clearHistory

        case "compact":
            return .compact

        case "cancel":
            return .cancel

        case "status":
            return .status

        case "model":
            return .model(newModel: rawArgument.isEmpty ? nil : rawArgument)

        case "memory", "mem":
            return .memory(query: rawArgument.isEmpty ? nil : rawArgument)

        case "remember":
            return .remember(text: rawArgument)

        case "call":
            return .call(purpose: rawArgument.isEmpty ? nil : rawArgument)

        case "vm":
            let sub = rawArgument.split(separator: " ", maxSplits: 1).first.map { String($0).lowercased() } ?? "status"
            switch sub {
            case "start", "up", "run": return .vm(.start)
            case "pause", "sleep": return .vm(.pause)
            case "resume", "wake": return .vm(.resume)
            case "stop", "down": return .vm(.stop)
            default: return .vm(.status)
            }

        case "unuse":
            let target = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
            return .unuseSkill(id: target.isEmpty ? nil : target.lowercased())

        case "use", "skill":
            if rawArgument.isEmpty {
                return .skills(.list)
            }
            let parts = splitFirstToken(rawArgument)
            let target = parts.first.lowercased()
            if target == "off" || target == "none" || target == "clear" {
                return .unuseSkill(id: nil)
            }
            return .useSkill(id: target, prompt: parts.rest.isEmpty ? nil : parts.rest)

        case "skills":
            return .skills(parseSkillsSubcommand(rawArgument))

        default:
            // Проверяем, не является ли команда прямым вызовом установленного скилла `/<skill-id>`
            if let matched = availableSkills.first(where: { $0.isEnabled && $0.id.lowercased() == commandName }) {
                return .invokeSkill(id: matched.id, prompt: rawArgument.isEmpty ? nil : rawArgument)
            }
            return .unknown(command: "/\(commandName)")
        }
    }

    private static func parseSkillsSubcommand(_ rawArgument: String) -> SkillsSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list }

        let (sub, rest) = splitFirstToken(trimmed)
        switch sub.lowercased() {
        case "list", "ls":
            return .list
        case "catalog", "store", "presets", "browse":
            return .catalog
        case "install", "add", "get":
            return .install(target: rest)
        case "enable", "on":
            return .enable(id: rest.lowercased())
        case "disable", "off":
            return .disable(id: rest.lowercased())
        case "info", "show", "view":
            return .info(id: rest.lowercased())
        case "new", "create":
            return .create(rawSpec: rest)
        case "delete", "remove", "rm", "uninstall":
            return .delete(id: rest.lowercased())
        default:
            // Если написали просто `/skills daily-briefing`, показываем info
            return .info(id: sub.lowercased())
        }
    }

    private static func splitFirstToken(_ text: String) -> (first: String, rest: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let spaceIdx = trimmed.firstIndex(where: { $0.isWhitespace }) else {
            return (trimmed, "")
        }
        let first = String(trimmed[..<spaceIdx])
        let rest = String(trimmed[spaceIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (first, rest)
    }

    // MARK: - Formatting Helpers

    public static func renderHelpText(availableSkills: [AgentSkill], activeSkillIDs: [String]) -> String {
        var lines: [String] = [
            "Команды OpenBot:",
            "",
            "Диалог:",
            "• /new — начать новый диалог (сброс контекста и активных скиллов)",
            "• /clear — очистить историю сообщений",
            "• /compact — сжать историю чата в краткое резюме",
            "• /cancel — отменить ожидающую команду на Mac",
            "",
            "Скиллы:",
            "• /skills — список установленных скиллов",
            "• /skills catalog — встроенный каталог готовых скиллов",
            "• /skills install <пресет или URL/Git> — установить скилл",
            "• /skills new <id> | <название> | <описание> — создать скилл",
            "• /skills enable|disable|info|delete <id> — управление",
            "• /use <id> [запрос] — активировать скилл в чате (`/use off` — снять)",
            "",
            "Память и система:",
            "• /memory [поиск] — обзор или поиск по Obsidian Vault",
            "• /remember <текст> — быстро сохранить заметку в память",
            "• /status — состояние OpenBot (AI, VM, STT, память, скиллы)",
            "• /model [id] — показать или сменить AI-модель",
            "• /vm [status|start|pause|resume|stop] — управление Linux VM",
            "• /call [цель] — позвонить тебе голосом в Telegram"
        ]

        let enabledSkills = availableSkills.filter(\.isEnabled)
        if !enabledSkills.isEmpty {
            lines.append("")
            lines.append("Быстрый вызов установленных скиллов:")
            for skill in enabledSkills.prefix(10) {
                let mark = activeSkillIDs.contains(skill.id) || skill.alwaysActive ? " [активен]" : ""
                lines.append("• /\(skill.id)\(mark) — \(skill.name)")
            }
        }

        return lines.joined(separator: "\n")
    }
}
