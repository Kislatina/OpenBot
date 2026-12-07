import Foundation

public struct MemoryNote: Equatable, Sendable, Identifiable {
    public let id: String // относительный путь без .md или имя файла
    public let title: String
    public let fileURL: URL
    public let content: String
    public let tags: [String]
    public let outgoingLinks: [String]
    public let updatedAt: Date

    public init(
        id: String,
        title: String,
        fileURL: URL,
        content: String,
        tags: [String],
        outgoingLinks: [String],
        updatedAt: Date
    ) {
        self.id = id
        self.title = title
        self.fileURL = fileURL
        self.content = content
        self.tags = tags
        self.outgoingLinks = outgoingLinks
        self.updatedAt = updatedAt
    }
}

public struct MemoryEdge: Equatable, Hashable, Sendable, Identifiable {
    public let sourceID: String
    public let targetID: String

    public var id: String { "\(sourceID)->\(targetID)" }

    public init(sourceID: String, targetID: String) {
        self.sourceID = sourceID
        self.targetID = targetID
    }
}

public struct MemoryKnowledgeGraph: Equatable, Sendable {
    public let notes: [MemoryNote]
    public let edges: [MemoryEdge]
    public let backlinks: [String: [String]]

    public init(notes: [MemoryNote], edges: [MemoryEdge], backlinks: [String: [String]]) {
        self.notes = notes
        self.edges = edges
        self.backlinks = backlinks
    }

    public static let empty = MemoryKnowledgeGraph(notes: [], edges: [], backlinks: [:])

    public func backlinks(for noteID: String) -> [String] {
        backlinks[noteID] ?? []
    }
}

/// Плагин долгосрочной памяти в формате Obsidian Vault.
/// Хранит знания в обычных `.md` файлах с YAML frontmatter, `#тегами` и `[[wikilinks]]`,
/// строит локальный граф нейронных связей и полностью совместим с приложением Obsidian.
public final class ObsidianVaultPlugin: Sendable {
    public init() {}

    /// Инициализирует Vault (если папка пустая — создаёт базовую структуру и стартовые связанные заметки).
    public func initializeVault(at path: String) throws -> URL {
        let vaultURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let subdirs = ["Люди", "Проекты", "События", "Предпочтения"]
        for dir in subdirs {
            try fm.createDirectory(at: vaultURL.appendingPathComponent(dir, isDirectory: true), withIntermediateDirectories: true)
        }

        let indexURL = vaultURL.appendingPathComponent("Индекс памяти.md")
        if !fm.fileExists(atPath: indexURL.path) {
            let welcome = """
            ---
            type: index
            tags: [openbot, memory]
            ---

            # Индекс памяти OpenBot

            Это локальное хранилище долгосрочной памяти агента в формате Obsidian.
            Вы можете открыть эту папку прямо в Obsidian — все связи `[[wikilinks]]` и `#теги` синхронны.

            ## Основные узлы
            - [[Профиль пользователя]]
            - [[Правила коммуникации]]
            - [[Активные проекты]]
            """
            try welcome.write(to: indexURL, atomically: true, encoding: .utf8)
        }

        let profileURL = vaultURL.appendingPathComponent("Предпочтения/Профиль пользователя.md")
        if !fm.fileExists(atPath: profileURL.path) {
            let content = """
            ---
            type: profile
            tags: [user, preferences]
            ---

            # Профиль пользователя

            Связано с [[Индекс памяти]] и [[Правила коммуникации]].

            - Язык общения: Русский
            - Предпочитаемый канал: Telegram (вторичный аккаунт агента)
            """
            try content.write(to: profileURL, atomically: true, encoding: .utf8)
        }

        let commURL = vaultURL.appendingPathComponent("Предпочтения/Правила коммуникации.md")
        if !fm.fileExists(atPath: commURL.path) {
            let content = """
            ---
            type: policy
            tags: [calls, proactive]
            ---

            # Правила коммуникации

            Относится к [[Профиль пользователя]].

            - В тихие часы не звонить без критической причины.
            - Сначала писать текстом, звонить только при срочности.
            """
            try content.write(to: commURL, atomically: true, encoding: .utf8)
        }

        let projectsURL = vaultURL.appendingPathComponent("Проекты/Активные проекты.md")
        if !fm.fileExists(atPath: projectsURL.path) {
            let content = """
            ---
            type: project
            tags: [openbot, swift]
            ---

            # Активные проекты

            Связано с [[Индекс памяти]].

            - **OpenBot** — персональный проактивный агент на Swift / SwiftUI (Liquid Glass).
            """
            try content.write(to: projectsURL, atomically: true, encoding: .utf8)
        }

        return vaultURL
    }

    /// Сканирует Vault, парсит все `.md` файлы и строит граф связей и обратных ссылок.
    public func loadGraph(at path: String) throws -> MemoryKnowledgeGraph {
        let vaultURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: vaultURL.path) else {
            return .empty
        }

        var notes: [MemoryNote] = []
        if let enumerator = fm.enumerator(
            at: vaultURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "md" else { continue }
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
                let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
                let updatedAt = values?.contentModificationDate ?? Date()

                let title = fileURL.deletingPathExtension().lastPathComponent
                let tags = Self.extractTags(from: content)
                let links = Self.extractWikilinks(from: content)

                notes.append(MemoryNote(
                    id: title,
                    title: title,
                    fileURL: fileURL,
                    content: content,
                    tags: tags,
                    outgoingLinks: links,
                    updatedAt: updatedAt
                ))
            }
        }

        notes.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        let existingIDs = Set(notes.map(\.id))
        var edges: [MemoryEdge] = []
        var backlinks: [String: [String]] = [:]

        for note in notes {
            for target in note.outgoingLinks {
                if existingIDs.contains(target) && target != note.id {
                    let edge = MemoryEdge(sourceID: note.id, targetID: target)
                    if !edges.contains(edge) {
                        edges.append(edge)
                    }
                    backlinks[target, default: []].append(note.id)
                }
            }
        }

        return MemoryKnowledgeGraph(notes: notes, edges: edges, backlinks: backlinks)
    }

    /// Создаёт или перезаписывает Markdown-заметку в Vault.
    public func saveNote(
        title: String,
        folder: String? = nil,
        body: String,
        tags: [String] = [],
        links: [String] = [],
        inVaultAt path: String
    ) throws -> URL {
        let vaultURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let sanitizedTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let safeTitle = sanitizedTitle.isEmpty ? "Без названия" : sanitizedTitle

        var targetDir = vaultURL
        if let folder, !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetDir = vaultURL.appendingPathComponent(folder, isDirectory: true)
        }
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var fullText = body
        if !body.hasPrefix("---") && (!tags.isEmpty || !links.isEmpty) {
            let tagList = tags.map { $0.replacingOccurrences(of: "#", with: "") }.joined(separator: ", ")
            var header = "---\n"
            if !tagList.isEmpty {
                header += "tags: [\(tagList)]\n"
            }
            header += "---\n\n# \(safeTitle)\n\n"
            fullText = header + body
            if !links.isEmpty {
                let linkLines = links.map { "- [[\($0)]]" }.joined(separator: "\n")
                fullText += "\n\n## Связи\n\(linkLines)\n"
            }
        }

        let fileURL = targetDir.appendingPathComponent("\(safeTitle).md")
        try fullText.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }

    // MARK: - Parsers

    /// Извлекает все `[[Target]]` и `[[Target|Alias]]` ссылки из Markdown.
    public static func extractWikilinks(from markdown: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\[\[([^\[\]|#]+)(?:[#|][^\[\]]*)?\]\]"#) else {
            return []
        }
        let range = NSRange(markdown.startIndex..., in: markdown)
        var seen = Set<String>()
        var result: [String] = []

        for match in regex.matches(in: markdown, range: range) {
            if let r = Range(match.range(at: 1), in: markdown) {
                let target = markdown[r].trimmingCharacters(in: .whitespacesAndNewlines)
                if !target.isEmpty && seen.insert(target).inserted {
                    result.append(target)
                }
            }
        }
        return result
    }

    /// Извлекает теги из YAML frontmatter (`tags: [a, b]`) и inline `#tag`.
    public static func extractTags(from markdown: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []

        // 1. YAML frontmatter tags: [a, b]
        if let fmRegex = try? NSRegularExpression(pattern: #"(?m)^tags:\s*\[([^\]]+)\]"#) {
            let range = NSRange(markdown.startIndex..., in: markdown)
            for match in fmRegex.matches(in: markdown, range: range) {
                if let r = Range(match.range(at: 1), in: markdown) {
                    let raw = markdown[r].split(separator: ",")
                    for item in raw {
                        let tag = item.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
                        if !tag.isEmpty && seen.insert(tag).inserted {
                            result.append(tag)
                        }
                    }
                }
            }
        }

        // 2. Inline #tags (избегаем заголовков `# `)
        if let inlineRegex = try? NSRegularExpression(pattern: #"(?:^|\s)#([A-Za-zА-Яа-яЁё0-9_\-/]+)"#) {
            let range = NSRange(markdown.startIndex..., in: markdown)
            for match in inlineRegex.matches(in: markdown, range: range) {
                if let r = Range(match.range(at: 1), in: markdown) {
                    let tag = String(markdown[r])
                    if !tag.isEmpty && seen.insert(tag).inserted {
                        result.append(tag)
                    }
                }
            }
        }

        return result
    }
}
