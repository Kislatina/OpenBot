import Foundation

public enum MemoryNoteKind: String, Codable, Equatable, Sendable {
    case durable
    case temporary
}

public struct MemoryCompactionReport: Equatable, Sendable {
    public let scannedNotes: Int
    public let archivedNotes: [String]

    public init(scannedNotes: Int, archivedNotes: [String]) {
        self.scannedNotes = scannedNotes
        self.archivedNotes = archivedNotes
    }
}

public struct MemoryNote: Equatable, Sendable, Identifiable {
    public let id: String // relative path without .md or filename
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

/// Long-term memory plugin in Obsidian Vault format.
/// Stores knowledge as plain `.md` files with YAML frontmatter, `#tags`, and `[[wikilinks]]`,
/// builds a local knowledge graph, and is fully compatible with the Obsidian app.
public final class ObsidianVaultPlugin: Sendable {
    public init() {}

    /// Initializes the Vault (creates the base folder structure and starter linked notes if missing).
    public func initializeVault(at path: String) throws -> URL {
        let vaultURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let subdirs = ["People", "Projects", "Events", "Preferences"]
        for dir in subdirs {
            try fm.createDirectory(at: vaultURL.appendingPathComponent(dir, isDirectory: true), withIntermediateDirectories: true)
        }

        let indexURL = vaultURL.appendingPathComponent("Memory Index.md")
        if !fm.fileExists(atPath: indexURL.path) {
            let welcome = """
            ---
            type: index
            tags: [openbot, memory]
            ---

            # OpenBot Memory Index

            This is the agent's local long-term memory vault in Obsidian format.
            You can open this folder directly in Obsidian — all `[[wikilinks]]` and `#tags` stay in sync.

            ## Core Nodes
            - [[User Profile]]
            - [[Communication Rules]]
            - [[Active Projects]]
            """
            try welcome.write(to: indexURL, atomically: true, encoding: .utf8)
        }

        let profileURL = vaultURL.appendingPathComponent("Preferences/User Profile.md")
        if !fm.fileExists(atPath: profileURL.path) {
            let content = """
            ---
            type: profile
            tags: [user, preferences]
            ---

            # User Profile

            Linked to [[Memory Index]] and [[Communication Rules]].

            - Preferred language: English
            - Preferred channel: Telegram (secondary agent account)
            """
            try content.write(to: profileURL, atomically: true, encoding: .utf8)
        }

        let commURL = vaultURL.appendingPathComponent("Preferences/Communication Rules.md")
        if !fm.fileExists(atPath: commURL.path) {
            let content = """
            ---
            type: policy
            tags: [calls, proactive]
            ---

            # Communication Rules

            Related to [[User Profile]].

            - Do not call during quiet hours unless there is a critical reason.
            - Send a text message first; call only when urgent.
            """
            try content.write(to: commURL, atomically: true, encoding: .utf8)
        }

        let projectsURL = vaultURL.appendingPathComponent("Projects/Active Projects.md")
        if !fm.fileExists(atPath: projectsURL.path) {
            let content = """
            ---
            type: project
            tags: [openbot, swift]
            ---

            # Active Projects

            Linked to [[Memory Index]].

            - **OpenBot** — personal proactive agent built with Swift / SwiftUI (Liquid Glass).
            """
            try content.write(to: projectsURL, atomically: true, encoding: .utf8)
        }

        _ = try UserProfileStore().ensureProfileExists(inVaultAt: path)

        return vaultURL
    }

    /// Scans the Vault, parses all `.md` files, and builds the link and backlink graph.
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

    /// Creates or overwrites a Markdown note in the Vault.
    /// Supports optional `kind` (`durable` or `temporary`) and `expiresAt` TTL for automatic memory hygiene.
    public func saveNote(
        title: String,
        folder: String? = nil,
        body: String,
        tags: [String] = [],
        links: [String] = [],
        kind: MemoryNoteKind = .durable,
        expiresAt: Date? = nil,
        inVaultAt path: String
    ) throws -> URL {
        let vaultURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let safeTitle = Self.sanitizedNoteTitle(title)

        var targetDir = vaultURL
        if let existing = try readNote(titleOrPath: safeTitle, inVaultAt: path),
           existing.title.compare(safeTitle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            // Never create a second copy of a note that already exists elsewhere in the vault:
            // overwrite it in place (keeps its folder and the graph free of duplicates).
            targetDir = existing.fileURL.deletingLastPathComponent()
        } else if let folder = Self.canonicalFolder(folder) {
            targetDir = vaultURL.appendingPathComponent(folder, isDirectory: true)
        }
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var fullText = body
        let needsFrontmatter = !body.hasPrefix("---")
        if needsFrontmatter {
            let tagList = tags.map { $0.replacingOccurrences(of: "#", with: "") }.joined(separator: ", ")
            var header = "---\n"
            let folderHead = targetDir.path.replacingOccurrences(of: vaultURL.path, with: "")
                .split(separator: "/").first.map(String.init) ?? ""
            let typeByFolder = ["People": "person", "Projects": "project-note", "Events": "event", "Media": "media", "Preferences": "policy"]
            if let type = typeByFolder[folderHead] { header += "type: \(type)\n" }
            header += "kind: \(kind.rawValue)\n"
            if let expiresAt {
                let df = ISO8601DateFormatter()
                df.formatOptions = [.withFullDate]
                header += "expires_at: \(df.string(from: expiresAt))\n"
            }
            if !tagList.isEmpty {
                header += "tags: [\(tagList)]\n"
            }
            header += "---\n\n# \(safeTitle)\n\n"
            fullText = header + Self.strippingDuplicatedHeader(from: body, title: safeTitle)
            if !links.isEmpty {
                let linkLines = links.map { "- [[\($0)]]" }.joined(separator: "\n")
                fullText += "\n\n## Links\n\(linkLines)\n"
            }
        }

        let fileURL = targetDir.appendingPathComponent("\(safeTitle).md")
        try fullText.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }

    /// Reads a note from the Vault by title, filename, or relative path (strictly confined inside the Vault root).
    public func readNote(titleOrPath: String, inVaultAt path: String) throws -> MemoryNote? {
        let query = titleOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        let graph = try loadGraph(at: path)
        let vaultRoot = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL.path
        let normalizedQuery = query
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let strippedMD = normalizedQuery.lowercased().hasSuffix(".md")
            ? String(normalizedQuery.dropLast(3))
            : normalizedQuery
        let lowerQuery = strippedMD.lowercased()

        // 1. Exact relative path match (e.g. "Preferences/User Profile")
        if let exactPath = graph.notes.first(where: { note in
            let notePath = note.fileURL.standardizedFileURL.path
            guard notePath.hasPrefix(vaultRoot) else { return false }
            let rel = String(notePath.dropFirst(vaultRoot.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let relNoExt = rel.lowercased().hasSuffix(".md") ? String(rel.dropLast(3)) : rel
            return relNoExt.lowercased() == lowerQuery
        }) {
            return exactPath
        }

        // 2. Exact title match (case-insensitive)
        if let exactTitle = graph.notes.first(where: { $0.title.lowercased() == lowerQuery }) {
            return exactTitle
        }

        // 3. Partial title match
        if let partial = graph.notes.first(where: { $0.title.lowercased().contains(lowerQuery) }) {
            return partial
        }

        return nil
    }

    /// Searches across all Markdown notes in the Vault by title, tags, and body content.
    /// Excludes archived/expired temporary notes by default so stale facts never pollute active context.
    public func searchNotes(
        query: String,
        limit: Int = 8,
        includeArchive: Bool = false,
        inVaultAt path: String
    ) throws -> [MemoryNote] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let graph = try loadGraph(at: path)
        let cappedLimit = max(1, min(limit, 30))
        let candidates = includeArchive
            ? graph.notes
            : graph.notes.filter { !$0.fileURL.path.contains("/Archive/") }

        guard !trimmed.isEmpty else {
            return Array(candidates.sorted { $0.updatedAt > $1.updatedAt }.prefix(cappedLimit))
        }

        var scored: [(note: MemoryNote, score: Double)] = []
        for note in candidates {
            let score = SemanticMemoryScorer.score(
                query: trimmed,
                title: note.title,
                tags: note.tags,
                body: note.content
            )
            if score > 0 {
                scored.append((note, score))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.note.updatedAt > rhs.note.updatedAt
        }
        let resources = CommitmentRecall.resources(query: trimmed, notes: candidates).prefix(2)
        let promoted = Set(resources.map(\.fileURL))
        return Array((Array(resources) + scored.map(\.note).filter { !promoted.contains($0.fileURL) }).prefix(cappedLimit))
    }

    /// Memory Gardener: archives expired temporary notes (`expires_at <= now`) into `Archive/Expired/`
    /// so outdated short-term facts never clutter future prompts.
    public func compactExpiredTemporaryNotes(
        inVaultAt path: String,
        now: Date = Date()
    ) throws -> MemoryCompactionReport {
        let vaultURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let graph = try loadGraph(at: path)
        let fm = FileManager.default
        let archiveDir = vaultURL
            .appendingPathComponent("Archive", isDirectory: true)
            .appendingPathComponent("Expired", isDirectory: true)

        var archived: [String] = []
        for note in graph.notes {
            if note.fileURL.path.contains("/Archive/") { continue }
            guard let expiresAt = Self.extractExpiresAt(from: note.content), expiresAt <= now else {
                continue
            }
            try fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)
            let destURL = archiveDir.appendingPathComponent(note.fileURL.lastPathComponent)
            if fm.fileExists(atPath: destURL.path) {
                try? fm.removeItem(at: destURL)
            }
            try fm.moveItem(at: note.fileURL, to: destURL)
            archived.append(note.title)
        }
        return MemoryCompactionReport(scannedNotes: graph.notes.count, archivedNotes: archived)
    }

    /// Parses `expires_at: YYYY-MM-DD` (or full ISO-8601) from YAML frontmatter.
    public static func extractExpiresAt(from markdown: String) -> Date? {
        guard markdown.hasPrefix("---"),
              let regex = try? NSRegularExpression(pattern: #"(?m)^expires_at:\s*([0-9T:\-+Z]+)\s*$"#) else {
            return nil
        }
        let range = NSRange(markdown.startIndex..., in: markdown)
        guard let match = regex.firstMatch(in: markdown, range: range),
              let r = Range(match.range(at: 1), in: markdown) else {
            return nil
        }
        let raw = String(markdown[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        let fullISO = ISO8601DateFormatter()
        if let d = fullISO.date(from: raw) { return d }
        let dateOnly = ISO8601DateFormatter()
        dateOnly.formatOptions = [.withFullDate]
        if let d = dateOnly.date(from: raw) { return d }
        return nil
    }

    /// Appends new content to an existing note in the Vault, or creates the note if it does not exist yet.
    /// Avoids duplicate lines when appending identical facts.
    public func appendToNote(
        title: String,
        folder: String? = nil,
        addition: String,
        tags: [String] = [],
        links: [String] = [],
        kind: MemoryNoteKind = .durable,
        expiresAt: Date? = nil,
        inVaultAt path: String
    ) throws -> URL {
        let cleanedAddition = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        // Accept "Title" or "Folder/Title"; the note name is always the last component.
        let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = Self.sanitizedNoteTitle(query.split(separator: "/").last.map(String.init) ?? query)
        let found = try readNote(titleOrPath: query, inVaultAt: path) ?? readNote(titleOrPath: cleanTitle, inVaultAt: path)
        if let existing = found,
           existing.title.compare(cleanTitle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            // Exact title only — a fuzzy partial match must never swallow a new fact
            // into an unrelated note.
            var updated = existing.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanedAddition.isEmpty && !updated.lowercased().contains(cleanedAddition.lowercased()) {
                updated += "\n\n" + cleanedAddition
            }
            for link in links {
                let token = "[[\(link)]]"
                if !updated.contains(token) {
                    updated += "\n- \(token)"
                }
            }
            updated += "\n"
            try updated.write(to: existing.fileURL, atomically: true, encoding: .utf8)
            return existing.fileURL
        }

        return try saveNote(
            title: cleanTitle,
            folder: folder,
            body: cleanedAddition,
            tags: tags,
            links: links,
            kind: kind,
            expiresAt: expiresAt,
            inVaultAt: path
        )
    }

    // MARK: - Folder & title policy

    /// Top-level folders the agent may write to. Anything else is a structure violation.
    public static let canonicalFolders = ["People", "Projects", "Events", "Preferences", "Media"]

    private static let folderAliases: [String: String] = [
        "people": "People", "person": "People", "persons": "People", "contacts": "People", "люди": "People", "люди и контакты": "People",
        "projects": "Projects", "project": "Projects", "проекты": "Projects", "проект": "Projects", "ideas": "Projects", "research": "Projects",
        "events": "Events", "event": "Events", "trips": "Events", "события": "Events", "событие": "Events",
        "preferences": "Preferences", "preference": "Preferences", "prefs": "Preferences", "rules": "Preferences", "policies": "Preferences",
        "calls": "Preferences", "предпочтения": "Preferences", "звонки": "Preferences", "правила": "Preferences",
        "media": "Media", "медиа": "Media"
    ]

    /// Maps a free-form folder (any case, RU/EN alias, nested path) onto the canonical vault layout.
    /// `Projects/OpenBot` keeps its sub-folder; path traversal is stripped. Unknown top-level
    /// folders are returned unchanged (use `validatedFolder` to reject them).
    public static func canonicalFolder(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let parts = raw
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        guard let head = parts.first else { return nil }
        let mapped = folderAliases[head.lowercased()] ?? head
        return ([mapped] + parts.dropFirst()).joined(separator: "/")
    }

    /// Strict variant for agent-facing tools: nil folder is allowed only if the caller handles it,
    /// an unknown top-level folder yields `nil` + the list of allowed folders.
    public static func validatedFolder(_ raw: String?) -> (folder: String?, isValid: Bool) {
        guard let canonical = canonicalFolder(raw) else { return (nil, true) }
        let head = canonical.split(separator: "/").first.map(String.init) ?? ""
        return canonicalFolders.contains(head) ? (canonical, true) : (nil, false)
    }

    /// Removes a leading `# Title` and pasted pseudo-frontmatter (`kind:` / `tags:` / `type:` lines)
    /// from a body that is about to be wrapped in real frontmatter + H1.
    static func strippingDuplicatedHeader(from body: String, title: String) -> String {
        var lines = body.components(separatedBy: "\n")
        func dropBlank() { while let f = lines.first, f.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() } }
        dropBlank()
        while let f = lines.first,
              f.hasPrefix("kind:") || f.hasPrefix("tags:") || f.hasPrefix("type:") || f.hasPrefix("expires_at:") {
            lines.removeFirst()
        }
        dropBlank()
        if let f = lines.first, f.hasPrefix("# "),
           f.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased() == title.lowercased() {
            lines.removeFirst()
            dropBlank()
        }
        return lines.joined(separator: "\n")
    }

    /// Strips `.md`, path separators and surrounding whitespace so `USER.md` never becomes `USER.md.md`.
    public static func sanitizedNoteTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.lowercased().hasSuffix(".md") { t = String(t.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines) }
        t = t.replacingOccurrences(of: "/", with: "-")
        return t.isEmpty ? "Untitled" : t
    }

    // MARK: - Parsers

    /// Extracts all `[[Target]]` and `[[Target|Alias]]` links from Markdown.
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

    /// Extracts tags from YAML frontmatter (`tags: [a, b]`) and inline `#tag` tokens.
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

        // 2. Inline #tags (excluding `# ` headings)
        if let inlineRegex = try? NSRegularExpression(pattern: #"(?:^|\s)#([\p{L}0-9_\-/]+)"#) {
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

// MARK: - Memory Save Payload Parser

/// Parsed, validated request for `memory_save` / `[[MEMORY_SAVE]]` tool calls.
public struct MemorySaveRequest: Equatable, Sendable {
    public let title: String
    public let body: String
    public let folder: String?
    public let append: Bool
    public let tags: [String]
    public let links: [String]
    public let kind: MemoryNoteKind
    public let expiresAt: Date?

    public init(
        title: String,
        body: String,
        folder: String? = nil,
        append: Bool = true,
        tags: [String] = [],
        links: [String] = [],
        kind: MemoryNoteKind = .durable,
        expiresAt: Date? = nil
    ) {
        self.title = title
        self.body = body
        self.folder = folder
        self.append = append
        self.tags = tags
        self.links = links
        self.kind = kind
        self.expiresAt = expiresAt
    }

    public static func parse(from raw: String, now: Date = Date()) -> Result<MemorySaveRequest, MemorySaveParseError> {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let json = decodeJSONObject(from: cleaned) else {
            return .failure(.invalidJSON)
        }

        let receivedKeys = json.keys.sorted()

        // Extract non-empty title (never short-circuiting on empty strings)
        var title = firstNonEmptyString(in: json, keys: ["title", "name", "note_title", "heading"]) ?? ""
        var folder = firstNonEmptyString(in: json, keys: ["folder", "directory", "category"])

        // Support `path` / `file` fallback (e.g. "Projects/My Note.md")
        if title.isEmpty, let pathVal = firstNonEmptyString(in: json, keys: ["path", "file", "filename"]) {
            let trimmedPath = pathVal.hasSuffix(".md") ? String(pathVal.dropLast(3)) : pathVal
            let components = trimmedPath.split(separator: "/").map(String.init).filter { !$0.isEmpty }
            if components.count >= 2 {
                if folder == nil {
                    folder = components.dropLast().joined(separator: "/")
                }
                title = components.last ?? ""
            } else if let only = components.first {
                title = only
            }
        }

        // Extract non-empty body across common aliases and string-array payloads
        let body = firstNonEmptyBody(
            in: json,
            keys: ["body", "content", "text", "markdown", "note", "addition", "details", "summary", "description", "fact", "value", "message"]
        ) ?? ""

        if title.isEmpty && body.isEmpty {
            return .failure(.missingFields(missingTitle: true, missingBody: true, receivedKeys: receivedKeys))
        }
        if title.isEmpty {
            return .failure(.missingFields(missingTitle: true, missingBody: false, receivedKeys: receivedKeys))
        }
        if body.isEmpty {
            return .failure(.missingFields(missingTitle: false, missingBody: true, receivedKeys: receivedKeys))
        }

        let modeStr = firstNonEmptyString(in: json, keys: ["mode"])?.lowercased()
        let append: Bool
        if modeStr == "overwrite" || modeStr == "replace" {
            append = false
        } else if let boolVal = json["append"] as? Bool {
            append = boolVal
        } else if let strVal = json["append"] as? String {
            let lower = strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            append = !["false", "0", "no", "overwrite"].contains(lower)
        } else {
            append = true
        }

        let tags = extractStringList(from: json["tags"])
        let links = extractStringList(from: json["links"])

        let kindStr = firstNonEmptyString(in: json, keys: ["kind"])?.lowercased()
        let kind: MemoryNoteKind = (kindStr == "temporary" || kindStr == "temp" || kindStr == "ephemeral") ? .temporary : .durable

        var expiresAt: Date? = nil
        if let rawExp = firstNonEmptyString(in: json, keys: ["expires_at"]) {
            let fullISO = ISO8601DateFormatter()
            let dateOnly = ISO8601DateFormatter()
            dateOnly.formatOptions = [.withFullDate]
            expiresAt = fullISO.date(from: rawExp) ?? dateOnly.date(from: rawExp)
        } else if let ttlDays = extractPositiveInt(from: json["ttl_days"]) {
            expiresAt = now.addingTimeInterval(TimeInterval(ttlDays) * 86400)
        } else if kind == .temporary {
            expiresAt = now.addingTimeInterval(7 * 86400)
        }

        return .success(MemorySaveRequest(
            title: title,
            body: body,
            folder: folder,
            append: append,
            tags: tags,
            links: links,
            kind: kind,
            expiresAt: expiresAt
        ))
    }

    private static func decodeJSONObject(from text: String) -> [String: Any]? {
        guard !text.isEmpty else { return nil }

        if let dict = parseObjectOrUnwrapString(text) {
            return dict
        }

        // Recover from raw unescaped newlines/tabs inside JSON string literals
        let escaped = escapeControlCharactersInsideJSONStrings(text)
        if escaped != text, let dict = parseObjectOrUnwrapString(escaped) {
            return dict
        }

        return nil
    }

    private static func parseObjectOrUnwrapString(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        if let dict = obj as? [String: Any] {
            return dict
        }
        // Handle double-encoded JSON string returned by some providers
        if let nested = obj as? String,
           let nestedData = nested.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
           let nestedDict = try? JSONSerialization.jsonObject(with: nestedData) as? [String: Any] {
            return nestedDict
        }
        return nil
    }

    /// Escapes raw `\n`, `\r`, and `\t` characters that appear unescaped inside JSON string literals.
    private static func escapeControlCharactersInsideJSONStrings(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count + 16)
        var inString = false
        var escaped = false

        for ch in raw {
            if inString {
                if escaped {
                    result.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    result.append(ch)
                    escaped = true
                } else if ch == "\"" {
                    result.append(ch)
                    inString = false
                } else if ch == "\n" {
                    result.append("\\n")
                } else if ch == "\r" {
                    result.append("\\r")
                } else if ch == "\t" {
                    result.append("\\t")
                } else {
                    result.append(ch)
                }
            } else {
                result.append(ch)
                if ch == "\"" {
                    inString = true
                }
            }
        }
        return result
    }

    private static func firstNonEmptyString(in json: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = json[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func firstNonEmptyBody(in json: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = json[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            } else if let lines = json[key] as? [String] {
                let joined = lines
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                if !joined.isEmpty {
                    return joined
                }
            }
        }
        return nil
    }

    private static func extractStringList(from value: Any?) -> [String] {
        if let arr = value as? [String] {
            return arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let str = value as? String {
            return str.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return []
    }

    private static func extractPositiveInt(from value: Any?) -> Int? {
        if let i = value as? Int, i > 0 { return i }
        if let d = value as? Double, d > 0 { return Int(d) }
        if let s = value as? String, let i = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)), i > 0 {
            return i
        }
        return nil
    }
}

public enum MemorySaveParseError: Error, Equatable, Sendable {
    case invalidJSON
    case missingFields(missingTitle: Bool, missingBody: Bool, receivedKeys: [String])

    public var errorMessage: String {
        switch self {
        case .invalidJSON:
            return "[MEMORY_ERROR] memory_save requires valid JSON: {\"title\": \"...\", \"folder\": \"People|Projects/<ProjectName>|Events|Preferences|Media\", \"body\": \"...\", \"append\": true}."
        case .missingFields(let missingTitle, let missingBody, let receivedKeys):
            let keysDesc = receivedKeys.isEmpty ? "none" : receivedKeys.joined(separator: ", ")
            if missingTitle && missingBody {
                return "[MEMORY_ERROR] Both 'title' and 'body' are required in memory_save (received keys: [\(keysDesc)]). Pass {\"title\": \"Note Title\", \"body\": \"Markdown content\"}."
            } else if missingTitle {
                return "[MEMORY_ERROR] Missing non-empty 'title' in memory_save (received keys: [\(keysDesc)]). Pass {\"title\": \"Note Title\", \"body\": \"Markdown content\"}."
            } else {
                return "[MEMORY_ERROR] Missing non-empty 'body' in memory_save (received keys: [\(keysDesc)]). Pass {\"title\": \"...\", \"body\": \"Markdown content\"}."
            }
        }
    }
}
