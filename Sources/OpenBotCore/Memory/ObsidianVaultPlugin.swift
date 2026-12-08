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
        let sanitizedTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let safeTitle = sanitizedTitle.isEmpty ? "Untitled" : sanitizedTitle

        var targetDir = vaultURL
        if let folder, !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetDir = vaultURL.appendingPathComponent(folder, isDirectory: true)
        }
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var fullText = body
        let needsFrontmatter = !body.hasPrefix("---") && (!tags.isEmpty || !links.isEmpty || kind == .temporary || expiresAt != nil)
        if needsFrontmatter {
            let tagList = tags.map { $0.replacingOccurrences(of: "#", with: "") }.joined(separator: ", ")
            var header = "---\n"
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
            fullText = header + body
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
        return Array(scored.prefix(cappedLimit).map(\.note))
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
        if let existing = try readNote(titleOrPath: title, inVaultAt: path) {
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

        // Prevent folder path traversal outside the Vault root
        let safeFolder: String? = folder.flatMap { raw in
            let cleaned = raw
                .replacingOccurrences(of: "\\", with: "/")
                .split(separator: "/")
                .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
                .joined(separator: "/")
            return cleaned.isEmpty ? nil : cleaned
        }

        return try saveNote(
            title: title,
            folder: safeFolder,
            body: cleanedAddition,
            tags: tags,
            links: links,
            kind: kind,
            expiresAt: expiresAt,
            inVaultAt: path
        )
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
