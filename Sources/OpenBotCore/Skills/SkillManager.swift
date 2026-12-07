import Foundation

/// Менеджер скиллов OpenBot: хранит скиллы в формате `<skillsDir>/<slug>/SKILL.md`
/// (совместимом с экосистемой Agent Skills: YAML frontmatter + Markdown-инструкции).
/// Поддерживает создание, редактирование, удаление, установку из встроенного каталога,
/// по URL (включая GitHub blob -> raw), из локальной папки/файла, из Git-репозитория и из сырого текста.
public final class SkillManager: Sendable {
    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    // MARK: - Starter Catalog (Built-in Presets)

    public static let starterPresets: [SkillPreset] = [
        SkillPreset(
            id: "daily-briefing",
            name: "Утренний брифинг",
            description: "Собирает краткую утреннюю сводку: заметки из Obsidian Vault, задачи, статус Mac и важные напоминания.",
            category: "Продуктивность",
            iconName: "sun.max",
            triggers: ["брифинг", "сводка", "утро", "briefing"],
            tags: ["productivity", "daily", "summary"],
            instructions: """
            # Утренний брифинг

            Когда пользователь просит утренний брифинг или сводку дня:
            1. Проверь ключевые заметки и задачи из долгосрочной памяти (Obsidian Vault).
            2. При необходимости проверь локальные файлы задач или календарь на Mac через безопасную read-only команду.
            3. Сформируй компактную структурированную сводку на русском языке:
               - **Главный фокус дня** (1–3 приоритета)
               - **Открытые задачи и договорённости**
               - **Напоминания / риски**
            4. Не пиши длинных вступлений — сразу к делу, удобно для чтения в Telegram.
            """
        ),
        SkillPreset(
            id: "code-reviewer",
            name: "Ревью кода и Git",
            description: "Анализирует git diff, PR или файлы проекта: находит баги, гонки, проблемы безопасности и предлагает конкретные правки.",
            category: "Разработка",
            iconName: "chevron.left.forwardslash.chevron.right",
            triggers: ["ревью", "review", "git diff", "проверь код"],
            tags: ["dev", "git", "code-review"],
            instructions: """
            # Ревью кода и Git

            Когда пользователь просит проверить код, коммит или `git diff`:
            1. Сначала собери контекст (`git status`, `git diff` или нужные файлы) через `[[HOST_EXEC]]` или `[[VM_EXEC]]`.
            2. Проверь изменения по чеклисту:
               - Логические ошибки, граничные случаи, обработка nil/ошибок.
               - Безопасность: секреты в коде, shell-инъекции, небезопасные пути.
               - Производительность и конкурентность (race conditions, блокировки main thread).
            3. Оформи ответ структурированно:
               - **Критично** (если есть)
               - **Замечания и улучшения**
               - **Итог** (готово к мержу или что поправить)
            4. Указывай конкретные файлы и строки.
            """
        ),
        SkillPreset(
            id: "mac-power-user",
            name: "Автоматизация macOS",
            description: "Помогает управлять macOS: приложения, буфер обмена, скриншоты, поиск файлов (mdfind), Homebrew и системная диагностика.",
            category: "macOS",
            iconName: "laptopcomputer",
            triggers: ["mac", "macos", "finder", "brew", "система"],
            tags: ["macos", "automation", "system"],
            instructions: """
            # Автоматизация macOS

            Используй встроенные утилиты macOS через `[[HOST_EXEC]]`:
            - Открытие приложений и ссылок: `open -a "AppName"`, `open "https://..."`
            - Быстрый поиск файлов через Spotlight: `mdfind "запрос"`
            - Буфер обмена: `pbpaste` / `pbcopy`
            - Информация о системе и диске: `df -h`, `vm_stat`, `pmset -g batt`, `sw_vers`
            - Пакеты Homebrew: `brew list`, `brew outdated`

            Правила безопасности:
            - Предпочитай read-only диагностику перед любыми изменениями.
            - Не удаляй файлы без явного подтверждения пользователя (Decision Guard также запросит подтверждение).
            - Давай краткий и понятный отчёт по результатам команды.
            """
        ),
        SkillPreset(
            id: "research-analyst",
            name: "Ресёрч-аналитик",
            description: "Проводит структурированный разбор темы, сравнивает варианты с плюсами/минусами и сохраняет выводы в Obsidian Vault.",
            category: "Исследования",
            iconName: "magnifyingglass.circle",
            triggers: ["ресёрч", "исследуй", "сравни", "анализ", "research"],
            tags: ["research", "analysis", "obsidian"],
            instructions: """
            # Ресёрч-аналитик

            Когда пользователь просит изучить тему, сравнить инструменты или подготовить аналитическую справку:
            1. Уточни ключевой критерий выбора (если неочевиден, сделай разумное допущение и укажи его).
            2. Структурируй ответ:
               - **Краткий вывод (TL;DR)** — 2–3 предложения и чёткая рекомендация.
               - **Сравнение вариантов** — плюсы, минусы, стоимость/сложность.
               - **Следующие шаги** — конкретный план действий.
            3. Избегай воды и общих фраз — опирайся на факты, цифры и практические компромиссы.
            """
        ),
        SkillPreset(
            id: "meeting-notes",
            name: "Конспект встреч и голосовых",
            description: "Превращает расшифровки звонков, голосовых сообщений и сырых заметок в структурированный протокол с задачами (Action Items).",
            category: "Память",
            iconName: "note.text",
            triggers: ["конспект", "итоги встречи", "протокол", "action items"],
            tags: ["notes", "voice", "meetings"],
            instructions: """
            # Конспект встреч и голосовых

            Когда пользователь присылает голосовое сообщение, транскрипт звонка или сырые заметки с просьбой оформить итоги:
            1. Выдели суть без потери важных деталей, имён, дат и цифр.
            2. Оформи в следующем формате:
               - **Тема и контекст** (1–2 предложения)
               - **Ключевые решения** (маркированный список)
               - **Задачи (Action Items)** — кто, что и к какому сроку
               - **Открытые вопросы** (если остались)
            3. Предложи сохранить конспект в Obsidian Vault (или напомни, что можно сохранить через `/remember`).
            """
        )
    ]

    // MARK: - Directory & Slug Helpers

    public func ensureDirectoryExists(at path: String) throws -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static func slugify(_ input: String) -> String {
        let translitMap: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
            "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
            "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
            "ф": "f", "х": "h", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch",
            "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
        ]

        let lowered = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var buffer = ""
        for ch in lowered {
            if let mapped = translitMap[ch] {
                buffer.append(mapped)
            } else if ch.isASCII && (ch.isLetter || ch.isNumber) {
                buffer.append(ch)
            } else if ch == "-" || ch == "_" || ch == " " || ch == "/" || ch == "." {
                if !buffer.hasSuffix("-") {
                    buffer.append("-")
                }
            }
        }
        let cleaned = buffer.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(cleaned.prefix(48))
    }

    /// Преобразует обычную GitHub-ссылку (`/blob/...`) в `raw.githubusercontent.com/...`.
    public static func normalizeSkillDownloadURL(_ rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // GitHub blob URL -> raw URL
        if trimmed.contains("github.com/") && trimmed.contains("/blob/") {
            let converted = trimmed
                .replacingOccurrences(of: "https://github.com/", with: "https://raw.githubusercontent.com/")
                .replacingOccurrences(of: "http://github.com/", with: "https://raw.githubusercontent.com/")
                .replacingOccurrences(of: "/blob/", with: "/")
            return URL(string: converted)
        }

        return URL(string: trimmed)
    }

    public static func isLikelyGitRepoURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasSuffix(".git") { return true }
        if (trimmed.hasPrefix("https://github.com/") || trimmed.hasPrefix("http://github.com/")
            || trimmed.hasPrefix("https://gitlab.com/"))
            && !trimmed.contains("/blob/")
            && !trimmed.contains("/raw/")
            && !trimmed.hasSuffix(".md") {
            let parts = trimmed
                .replacingOccurrences(of: "https://github.com/", with: "")
                .replacingOccurrences(of: "http://github.com/", with: "")
                .replacingOccurrences(of: "https://gitlab.com/", with: "")
                .split(separator: "/")
            return parts.count == 2
        }
        return false
    }

    // MARK: - Load Skills

    public func loadSkills(
        at directoryPath: String,
        disabledIDs: Set<String> = [],
        alwaysActiveIDs: Set<String> = []
    ) throws -> [AgentSkill] {
        let dirURL = try ensureDirectoryExists(at: directoryPath)
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        var skills: [AgentSkill] = []
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            if values?.isDirectory == true {
                let skillFile = item.appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skillFile.path),
                      let content = try? String(contentsOf: skillFile, encoding: .utf8) else {
                    continue
                }
                let slug = item.lastPathComponent
                let modDate = (try? skillFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let parsed = parseSkillMarkdown(
                    content,
                    fallbackSlug: slug,
                    directoryPath: item.path,
                    skillFilePath: skillFile.path,
                    updatedAt: modDate,
                    disabledIDs: disabledIDs,
                    alwaysActiveIDs: alwaysActiveIDs
                )
                skills.append(parsed)
            } else if item.pathExtension.lowercased() == "md" {
                guard let content = try? String(contentsOf: item, encoding: .utf8) else { continue }
                let slug = Self.slugify(item.deletingPathExtension().lastPathComponent)
                guard !slug.isEmpty else { continue }
                let modDate = values?.contentModificationDate ?? Date()
                let parsed = parseSkillMarkdown(
                    content,
                    fallbackSlug: slug,
                    directoryPath: dirURL.path,
                    skillFilePath: item.path,
                    updatedAt: modDate,
                    disabledIDs: disabledIDs,
                    alwaysActiveIDs: alwaysActiveIDs
                )
                skills.append(parsed)
            }
        }

        return skills.sorted { lhs, rhs in
            if lhs.alwaysActive != rhs.alwaysActive { return lhs.alwaysActive && !rhs.alwaysActive }
            if lhs.isEnabled != rhs.isEnabled { return lhs.isEnabled && !rhs.isEnabled }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Create & Update & Delete

    public func createSkill(
        slug rawSlug: String? = nil,
        name: String,
        description: String,
        instructions: String,
        triggers: [String] = [],
        tags: [String] = [],
        version: String = "1.0.0",
        author: String = "User",
        source: SkillSource = .local,
        alwaysActive: Bool = false,
        overwrite: Bool = false,
        inDirectory directoryPath: String
    ) throws -> AgentSkill {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slugSource = (rawSlug?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? rawSlug!
            : trimmedName
        let slug = Self.slugify(slugSource)
        guard !slug.isEmpty else {
            throw SkillManagerError.invalidNameOrSlug
        }

        let dirURL = try ensureDirectoryExists(at: directoryPath)
        let skillDir = dirURL.appendingPathComponent(slug, isDirectory: true)
        let skillFile = skillDir.appendingPathComponent("SKILL.md")
        let fm = FileManager.default

        if fm.fileExists(atPath: skillFile.path) && !overwrite {
            throw SkillManagerError.skillAlreadyExists(slug)
        }

        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)

        let cleanName = trimmedName.isEmpty ? slug : trimmedName
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let markdown = renderSkillMarkdown(
            name: cleanName,
            description: cleanDescription.isEmpty ? "Пользовательский скилл \(cleanName)." : cleanDescription,
            triggers: triggers,
            tags: tags,
            version: version,
            author: author,
            source: source,
            alwaysActive: alwaysActive,
            instructions: cleanInstructions.isEmpty ? "# \(cleanName)\n\nОпишите здесь инструкции для агента." : cleanInstructions
        )

        try markdown.write(to: skillFile, atomically: true, encoding: .utf8)

        return AgentSkill(
            id: slug,
            name: cleanName,
            description: cleanDescription.isEmpty ? "Пользовательский скилл \(cleanName)." : cleanDescription,
            instructions: cleanInstructions.isEmpty ? "# \(cleanName)\n\nОпишите здесь инструкции для агента." : cleanInstructions,
            triggers: triggers,
            tags: tags,
            version: version,
            author: author,
            source: source,
            isEnabled: true,
            alwaysActive: alwaysActive,
            directoryPath: skillDir.path,
            skillFilePath: skillFile.path,
            updatedAt: Date()
        )
    }

    public func updateSkill(_ skill: AgentSkill) throws -> AgentSkill {
        let skillFileURL = URL(fileURLWithPath: skill.skillFilePath)
        let parentDir = skillFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let markdown = renderSkillMarkdown(
            name: skill.name,
            description: skill.description,
            triggers: skill.triggers,
            tags: skill.tags,
            version: skill.version,
            author: skill.author,
            source: skill.source,
            alwaysActive: skill.alwaysActive,
            instructions: skill.instructions
        )
        try markdown.write(to: skillFileURL, atomically: true, encoding: .utf8)

        return AgentSkill(
            id: skill.id,
            name: skill.name,
            description: skill.description,
            instructions: skill.instructions,
            triggers: skill.triggers,
            tags: skill.tags,
            version: skill.version,
            author: skill.author,
            source: skill.source,
            isEnabled: skill.isEnabled,
            alwaysActive: skill.alwaysActive,
            directoryPath: skill.directoryPath,
            skillFilePath: skill.skillFilePath,
            updatedAt: Date()
        )
    }

    public func deleteSkill(id: String, inDirectory directoryPath: String) throws {
        let dirURL = try ensureDirectoryExists(at: directoryPath)
        let fm = FileManager.default
        let skillDir = dirURL.appendingPathComponent(id, isDirectory: true)
        let singleFile = dirURL.appendingPathComponent("\(id).md")

        if fm.fileExists(atPath: skillDir.path) {
            try fm.removeItem(at: skillDir)
        } else if fm.fileExists(atPath: singleFile.path) {
            try fm.removeItem(at: singleFile)
        } else {
            throw SkillManagerError.skillNotFound(id)
        }
    }

    // MARK: - Install Methods

    public func installPreset(
        _ presetID: String,
        inDirectory directoryPath: String,
        overwrite: Bool = true
    ) throws -> AgentSkill {
        guard let preset = Self.starterPresets.first(where: { $0.id.lowercased() == presetID.lowercased() }) else {
            throw SkillManagerError.skillNotFound(presetID)
        }
        return try createSkill(
            slug: preset.id,
            name: preset.name,
            description: preset.description,
            instructions: preset.instructions,
            triggers: preset.triggers,
            tags: preset.tags,
            version: "1.0.0",
            author: "OpenBot",
            source: .builtInPreset(preset.id),
            alwaysActive: false,
            overwrite: overwrite,
            inDirectory: directoryPath
        )
    }

    /// Установка скилла из сырого текста `SKILL.md` (с frontmatter или без него).
    public func installFromRawMarkdown(
        _ rawMarkdown: String,
        preferredSlug: String? = nil,
        source: SkillSource = .local,
        overwrite: Bool = true,
        inDirectory directoryPath: String
    ) throws -> AgentSkill {
        let trimmed = rawMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SkillManagerError.invalidSkillContent("Пустой файл SKILL.md.")
        }

        let tempParsed = parseSkillMarkdown(
            trimmed,
            fallbackSlug: preferredSlug ?? "custom-skill",
            directoryPath: directoryPath,
            skillFilePath: "",
            updatedAt: Date()
        )

        let slug = Self.slugify(preferredSlug?.isEmpty == false ? preferredSlug! : tempParsed.name)
        guard !slug.isEmpty else {
            throw SkillManagerError.invalidNameOrSlug
        }

        return try createSkill(
            slug: slug,
            name: tempParsed.name,
            description: tempParsed.description,
            instructions: tempParsed.instructions,
            triggers: tempParsed.triggers,
            tags: tempParsed.tags,
            version: tempParsed.version,
            author: tempParsed.author,
            source: source,
            alwaysActive: tempParsed.alwaysActive,
            overwrite: overwrite,
            inDirectory: directoryPath
        )
    }

    /// Импорт скилла (или нескольких скиллов) из локальной директории или файла `.md`.
    public func installFromLocalPath(
        _ sourcePath: String,
        inDirectory directoryPath: String,
        overwrite: Bool = true
    ) throws -> SkillInstallResult {
        let expanded = (sourcePath as NSString).expandingTildeInPath
        let sourceURL = URL(fileURLWithPath: expanded)
        let fm = FileManager.default

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw SkillManagerError.noSkillFileFound(sourcePath)
        }

        let targetRoot = try ensureDirectoryExists(at: directoryPath)

        if !isDir.boolValue {
            let raw = try String(contentsOf: sourceURL, encoding: .utf8)
            let fallbackName = sourceURL.lastPathComponent.uppercased() == "SKILL.MD"
                ? sourceURL.deletingLastPathComponent().lastPathComponent
                : sourceURL.deletingPathExtension().lastPathComponent
            let installed = try installFromRawMarkdown(
                raw,
                preferredSlug: fallbackName,
                source: .local,
                overwrite: overwrite,
                inDirectory: directoryPath
            )
            return SkillInstallResult(
                installedSkills: [installed],
                summary: "Установлен скилл «\(installed.name)» (/\(installed.id))."
            )
        }

        // Если это директория — ищем SKILL.md прямо внутри или в подпапках (до глубины 3)
        let discoveredSkillFiles = findSkillFiles(in: sourceURL, maxDepth: 3)
        guard !discoveredSkillFiles.isEmpty else {
            throw SkillManagerError.noSkillFileFound(sourcePath)
        }

        var installed: [AgentSkill] = []
        for skillFile in discoveredSkillFiles {
            let parentDir = skillFile.deletingLastPathComponent()
            let raw = try String(contentsOf: skillFile, encoding: .utf8)
            let fallbackSlug = Self.slugify(parentDir.lastPathComponent)
            let parsed = parseSkillMarkdown(
                raw,
                fallbackSlug: fallbackSlug.isEmpty ? "imported-skill" : fallbackSlug,
                directoryPath: parentDir.path,
                skillFilePath: skillFile.path,
                updatedAt: Date()
            )
            let slug = fallbackSlug.isEmpty ? Self.slugify(parsed.name) : fallbackSlug
            guard !slug.isEmpty else { continue }

            let destDir = targetRoot.appendingPathComponent(slug, isDirectory: true)
            if fm.fileExists(atPath: destDir.path) {
                if overwrite {
                    try fm.removeItem(at: destDir)
                } else {
                    continue
                }
            }

            // Копируем всю папку скилла (включая scripts/, references/, если есть)
            try fm.copyItem(at: parentDir, to: destDir)
            let destFile = destDir.appendingPathComponent("SKILL.md")
            let reloaded = parseSkillMarkdown(
                raw,
                fallbackSlug: slug,
                directoryPath: destDir.path,
                skillFilePath: destFile.path,
                updatedAt: Date()
            )
            installed.append(reloaded)
        }

        guard !installed.isEmpty else {
            throw SkillManagerError.noSkillFileFound(sourcePath)
        }

        let names = installed.map { "«\($0.name)» (/\($0.id))" }.joined(separator: ", ")
        return SkillInstallResult(
            installedSkills: installed,
            summary: "Установлено скиллов (\(installed.count)): \(names)."
        )
    }

    /// Установка скилла по URL (прямой `SKILL.md`, GitHub `blob` URL или Git-репозиторий).
    public func installFromURLOrGit(
        _ rawURL: String,
        inDirectory directoryPath: String,
        overwrite: Bool = true
    ) async throws -> SkillInstallResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SkillManagerError.invalidURL(rawURL)
        }

        // Если передали короткий пресет без URL (например "daily-briefing")
        if !trimmed.contains("://") && !trimmed.contains("/") && !trimmed.hasPrefix("~") {
            if let preset = Self.starterPresets.first(where: { $0.id.lowercased() == trimmed.lowercased() }) {
                let skill = try installPreset(preset.id, inDirectory: directoryPath, overwrite: overwrite)
                return SkillInstallResult(
                    installedSkills: [skill],
                    summary: "Установлен скилл из каталога OpenBot: «\(skill.name)» (/\(skill.id))."
                )
            }
        }

        // Если это Git-репозиторий — клонируем во временную папку и импортируем все найденные SKILL.md
        if Self.isLikelyGitRepoURL(trimmed) {
            return try await installFromGitRepository(trimmed, inDirectory: directoryPath, overwrite: overwrite)
        }

        guard let url = Self.normalizeSkillDownloadURL(trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw SkillManagerError.invalidURL(trimmed)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("OpenBot-SkillManager/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw SkillManagerError.downloadFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SkillManagerError.downloadFailed("HTTP \(http.statusCode)")
        }

        guard let content = String(data: data, encoding: .utf8), !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkillManagerError.invalidSkillContent("Сервер вернул пустой или не-UTF8 ответ.")
        }

        // Определяем slug из пути URL (если это .../my-skill/SKILL.md -> my-skill)
        let lastComponent = url.lastPathComponent
        let preferredSlug: String
        if lastComponent.uppercased() == "SKILL.MD" {
            preferredSlug = url.deletingLastPathComponent().lastPathComponent
        } else {
            preferredSlug = url.deletingPathExtension().lastPathComponent
        }

        let installed = try installFromRawMarkdown(
            content,
            preferredSlug: preferredSlug,
            source: .url(trimmed),
            overwrite: overwrite,
            inDirectory: directoryPath
        )

        return SkillInstallResult(
            installedSkills: [installed],
            summary: "Установлен скилл «\(installed.name)» (/\(installed.id)) по URL."
        )
    }

    private func installFromGitRepository(
        _ repoURL: String,
        inDirectory directoryPath: String,
        overwrite: Bool
    ) async throws -> SkillInstallResult {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-skill-git-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cloneResult = await runGitClone(repoURL: repoURL, destination: tempDir)
        guard cloneResult.exitCode == 0 else {
            throw SkillManagerError.gitCloneFailed(cloneResult.stderr.isEmpty ? "git exit \(cloneResult.exitCode)" : cloneResult.stderr)
        }

        let localResult = try installFromLocalPath(tempDir.path, inDirectory: directoryPath, overwrite: overwrite)
        // Помечаем источник как .git(repoURL)
        var updated: [AgentSkill] = []
        for var skill in localResult.installedSkills {
            skill.source = .git(repoURL)
            if let saved = try? updateSkill(skill) {
                updated.append(saved)
            } else {
                updated.append(skill)
            }
        }
        let names = updated.map { "«\($0.name)» (/\($0.id))" }.joined(separator: ", ")
        return SkillInstallResult(
            installedSkills: updated,
            summary: "Установлено из Git (\(updated.count)): \(names)."
        )
    }

    private func runGitClone(repoURL: String, destination: URL) async -> (exitCode: Int32, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                proc.arguments = ["clone", "--depth", "1", repoURL, destination.path]
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, errText))
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                }
            }
        }
    }

    private func findSkillFiles(in root: URL, maxDepth: Int) -> [URL] {
        var found: [URL] = []
        let fm = FileManager.default

        func walk(_ dir: URL, depth: Int) {
            if depth > maxDepth { return }
            let direct = dir.appendingPathComponent("SKILL.md")
            if fm.fileExists(atPath: direct.path) {
                found.append(direct)
                return
            }
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for child in children {
                if child.lastPathComponent == ".git" { continue }
                if (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    walk(child, depth: depth + 1)
                }
            }
        }

        walk(root, depth: 0)
        return found
    }

    // MARK: - SKILL.md Frontmatter Parser & Renderer

    public func parseSkillMarkdown(
        _ raw: String,
        fallbackSlug: String,
        directoryPath: String,
        skillFilePath: String,
        updatedAt: Date = Date(),
        disabledIDs: Set<String> = [],
        alwaysActiveIDs: Set<String> = []
    ) -> AgentSkill {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var metadata: [String: String] = [:]
        var body = normalized

        if normalized.hasPrefix("---\n") {
            let afterOpen = normalized.index(normalized.startIndex, offsetBy: 4)
            if let closeRange = normalized.range(of: "\n---", range: afterOpen..<normalized.endIndex) {
                let frontmatter = String(normalized[afterOpen..<closeRange.lowerBound])
                var bodyStart = closeRange.upperBound
                if bodyStart < normalized.endIndex && normalized[bodyStart] == "\n" {
                    bodyStart = normalized.index(after: bodyStart)
                }
                body = String(normalized[bodyStart...]).trimmingCharacters(in: .whitespacesAndNewlines)

                for line in frontmatter.components(separatedBy: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                    guard let colon = trimmed.firstIndex(of: ":") else { continue }
                    let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                    var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                        if value.count >= 2 {
                            value = String(value.dropFirst().dropLast())
                        }
                    }
                    metadata[key] = value
                }
            }
        }

        let name = metadata["name"]?.isEmpty == false ? metadata["name"]! : fallbackSlug
        let description = metadata["description"]?.isEmpty == false
            ? metadata["description"]!
            : extractFirstSentence(from: body, fallback: "Скилл \(name)")
        let triggers = parseList(metadata["triggers"])
        let tags = parseList(metadata["tags"])
        let version = metadata["version"]?.isEmpty == false ? metadata["version"]! : "1.0.0"
        let author = metadata["author"]?.isEmpty == false ? metadata["author"]! : "User"
        let source = metadata["source"].map(SkillSource.fromRawTag) ?? .local
        let frontmatterAlways = (metadata["always_active"]?.lowercased() == "true")
            || (metadata["alwaysactive"]?.lowercased() == "true")

        let isEnabled = !disabledIDs.contains(fallbackSlug)
        let alwaysActive = alwaysActiveIDs.contains(fallbackSlug) || frontmatterAlways

        return AgentSkill(
            id: fallbackSlug,
            name: name,
            description: description,
            instructions: body,
            triggers: triggers,
            tags: tags,
            version: version,
            author: author,
            source: source,
            isEnabled: isEnabled,
            alwaysActive: alwaysActive,
            directoryPath: directoryPath,
            skillFilePath: skillFilePath,
            updatedAt: updatedAt
        )
    }

    public func renderSkillMarkdown(
        name: String,
        description: String,
        triggers: [String],
        tags: [String],
        version: String,
        author: String,
        source: SkillSource,
        alwaysActive: Bool,
        instructions: String
    ) -> String {
        let escapedName = yamlQuote(name)
        let escapedDesc = yamlQuote(description)
        let triggersList = triggers
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let tagsList = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var lines: [String] = [
            "---",
            "name: \(escapedName)",
            "description: \(escapedDesc)",
            "version: \(yamlQuote(version.isEmpty ? "1.0.0" : version))",
            "author: \(yamlQuote(author.isEmpty ? "User" : author))",
            "source: \(yamlQuote(source.rawTag))"
        ]

        if !triggersList.isEmpty {
            lines.append("triggers: [\(triggersList.map(yamlQuote).joined(separator: ", "))]")
        }
        if !tagsList.isEmpty {
            lines.append("tags: [\(tagsList.map(yamlQuote).joined(separator: ", "))]")
        }
        if alwaysActive {
            lines.append("always_active: true")
        }

        lines.append("---")
        lines.append("")
        lines.append(instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        lines.append("")

        return lines.joined(separator: "\n")
    }

    private func yamlQuote(_ value: String) -> String {
        let singleLine = value.replacingOccurrences(of: "\n", with: " ")
        let escaped = singleLine
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func parseList(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        return cleaned
            .split(separator: ",")
            .map { item in
                var s = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
                    if s.count >= 2 { s = String(s.dropFirst().dropLast()) }
                }
                return s
            }
            .filter { !$0.isEmpty }
    }

    private func extractFirstSentence(from body: String, fallback: String) -> String {
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("```") {
                continue
            }
            return String(trimmed.prefix(160))
        }
        return fallback
    }

    // MARK: - Prompt Builder Helper

    /// Собирает секцию системного промпта для скиллов:
    /// 1) Полные инструкции для активных в чате и `alwaysActive` скиллов.
    /// 2) Компактный каталог остальных включённых скиллов + инструкции по `[[SKILL_READ]]` и `[[SKILL_CREATE]]`.
    public static func buildSkillsPromptSection(
        allSkills: [AgentSkill],
        sessionActiveSkillIDs: [String],
        allowAgentSelfCreate: Bool
    ) -> String {
        let enabledSkills = allSkills.filter(\.isEnabled)
        let activeSet = Set(sessionActiveSkillIDs)

        let activeSkills = enabledSkills.filter { $0.alwaysActive || activeSet.contains($0.id) }
        let catalogSkills = enabledSkills.filter { !($0.alwaysActive || activeSet.contains($0.id)) }

        var blocks: [String] = []

        if !activeSkills.isEmpty {
            let renderedActive = activeSkills.map { skill in
                """
                ### Скилл: \(skill.name) (`/\(skill.id)`)
                \(skill.instructions)
                """
            }.joined(separator: "\n\n")
            blocks.append("""
            [АКТИВНЫЕ СКИЛЛЫ — СТРОГО СЛЕДУЙ ИХ ИНСТРУКЦИЯМ]
            \(renderedActive)
            """)
        }

        if !catalogSkills.isEmpty {
            let catalogLines = catalogSkills.map { skill in
                let trig = skill.triggers.isEmpty ? "" : " [триггеры: \(skill.triggers.joined(separator: ", "))]"
                return "- `\(skill.id)` (\(skill.name)): \(skill.description)\(trig)"
            }.joined(separator: "\n")

            blocks.append("""
            У тебя есть установленные скиллы (специализированные инструкции). Если задача пользователя подходит под один из них, сначала загрузи его полные инструкции, выведя ТОЛЬКО блок:
            [[SKILL_READ]]
            <id-скилла>
            [[/SKILL_READ]]
            Доступные скиллы:
            \(catalogLines)
            """)
        }

        if allowAgentSelfCreate {
            blocks.append("""
            Если пользователь просит создать новый скилл для тебя (например «создай скилл для...»), выведи ТОЛЬКО блок:
            [[SKILL_CREATE]]
            ---
            slug: short-latin-id
            name: Название скилла
            description: Когда применять скилл (1 предложение)
            triggers: [ключевое слово 1, ключевое слово 2]
            tags: [tag1, tag2]
            ---
            # Название скилла
            Подробные пошаговые инструкции в Markdown...
            [[/SKILL_CREATE]]
            После получения [SKILL_CREATED] кратко подтверди пользователю, что скилл создан и доступен как `/<slug>`.
            """)
        }

        return blocks.joined(separator: "\n\n")
    }
}
