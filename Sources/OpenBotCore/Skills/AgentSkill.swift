import Foundation

// MARK: - Skill Source

public enum SkillSource: Codable, Equatable, Sendable {
    case builtInPreset(String)
    case local
    case url(String)
    case git(String)
    case agentCreated

    public var displayName: String {
        switch self {
        case .builtInPreset: "Каталог OpenBot"
        case .local: "Локальный"
        case .url: "URL"
        case .git: "Git"
        case .agentCreated: "Создан агентом"
        }
    }

    public var rawTag: String {
        switch self {
        case .builtInPreset(let presetID): "preset:\(presetID)"
        case .local: "local"
        case .url(let u): "url:\(u)"
        case .git(let repo): "git:\(repo)"
        case .agentCreated: "agent"
        }
    }

    public static func fromRawTag(_ raw: String) -> SkillSource {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("preset:") {
            return .builtInPreset(String(trimmed.dropFirst("preset:".count)))
        }
        if trimmed.hasPrefix("url:") {
            return .url(String(trimmed.dropFirst("url:".count)))
        }
        if trimmed.hasPrefix("git:") {
            return .git(String(trimmed.dropFirst("git:".count)))
        }
        if trimmed == "agent" {
            return .agentCreated
        }
        return .local
    }
}

// MARK: - Agent Skill

public struct AgentSkill: Equatable, Sendable, Identifiable {
    /// Уникальный slug (имя папки скилла, используется также как `/<id>` команда в чате)
    public let id: String
    public var name: String
    public var description: String
    public var instructions: String
    public var triggers: [String]
    public var tags: [String]
    public var version: String
    public var author: String
    public var source: SkillSource
    public var isEnabled: Bool
    public var alwaysActive: Bool
    public let directoryPath: String
    public let skillFilePath: String
    public let updatedAt: Date

    public init(
        id: String,
        name: String,
        description: String,
        instructions: String,
        triggers: [String] = [],
        tags: [String] = [],
        version: String = "1.0.0",
        author: String = "User",
        source: SkillSource = .local,
        isEnabled: Bool = true,
        alwaysActive: Bool = false,
        directoryPath: String,
        skillFilePath: String,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.instructions = instructions
        self.triggers = triggers
        self.tags = tags
        self.version = version
        self.author = author
        self.source = source
        self.isEnabled = isEnabled
        self.alwaysActive = alwaysActive
        self.directoryPath = directoryPath
        self.skillFilePath = skillFilePath
        self.updatedAt = updatedAt
    }

    /// Slash-команда для прямого вызова скилла в чате, например `/daily-briefing`
    public var slashCommand: String {
        "/\(id)"
    }
}

// MARK: - Built-in Skill Preset (Starter Catalog)

public struct SkillPreset: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let category: String
    public let iconName: String
    public let triggers: [String]
    public let tags: [String]
    public let instructions: String

    public init(
        id: String,
        name: String,
        description: String,
        category: String,
        iconName: String,
        triggers: [String],
        tags: [String],
        instructions: String
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.category = category
        self.iconName = iconName
        self.triggers = triggers
        self.tags = tags
        self.instructions = instructions
    }
}

// MARK: - Errors & Results

public enum SkillManagerError: Error, LocalizedError, Sendable {
    case invalidNameOrSlug
    case skillNotFound(String)
    case skillAlreadyExists(String)
    case invalidURL(String)
    case downloadFailed(String)
    case gitCloneFailed(String)
    case noSkillFileFound(String)
    case invalidSkillContent(String)

    public var errorDescription: String? {
        switch self {
        case .invalidNameOrSlug:
            return "Некорректное имя или идентификатор скилла. Используйте латинские буквы, цифры и дефис."
        case .skillNotFound(let id):
            return "Скилл «\(id)» не найден."
        case .skillAlreadyExists(let id):
            return "Скилл с идентификатором «\(id)» уже существует."
        case .invalidURL(let url):
            return "Некорректный URL скилла: \(url)"
        case .downloadFailed(let details):
            return "Не удалось скачать скилл: \(details)"
        case .gitCloneFailed(let details):
            return "Не удалось клонировать Git-репозиторий: \(details)"
        case .noSkillFileFound(let path):
            return "В «\(path)» не найдено ни одного файла SKILL.md."
        case .invalidSkillContent(let reason):
            return "Некорректный формат SKILL.md: \(reason)"
        }
    }
}

public struct SkillInstallResult: Equatable, Sendable {
    public let installedSkills: [AgentSkill]
    public let summary: String

    public init(installedSkills: [AgentSkill], summary: String) {
        self.installedSkills = installedSkills
        self.summary = summary
    }
}
