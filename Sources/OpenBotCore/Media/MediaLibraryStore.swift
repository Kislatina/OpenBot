import Foundation

// MARK: - Media Library Store (Ephemeral Inbox + Permanent Saved Library)

/// Manages both:
/// 1. Ephemeral incoming Telegram media (`scope = .inbox`) used for conversational context and auto-pruned after TTL.
/// 2. Permanently saved media (`scope = .saved`) organized in `~/Documents/OpenBotMedia` (or custom folder)
///    with searchable titles, tags, categories, visual descriptions, and optional Obsidian Vault links.
public final class MediaLibraryStore: @unchecked Sendable {
    private let lock = NSLock()
    private let indexFileURL: URL
    private var items: [MediaLibraryItem]

    public init(indexFileURL: URL? = nil) {
        if let indexFileURL {
            self.indexFileURL = indexFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            let dir = appSupport.appendingPathComponent("OpenBot", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.indexFileURL = dir.appendingPathComponent("media_library_index.json")
        }
        self.items = Self.loadFromDisk(url: self.indexFileURL)
    }

    // MARK: - Inbox Registration & Pruning

    /// Registers an incoming Telegram media file as an ephemeral context-only inbox item.
    @discardableResult
    public func registerInboxItem(
        kind: TelegramMediaKind,
        filePath: String,
        originalFileName: String? = nil,
        mimeType: String? = nil,
        sizeBytes: Int64? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationSeconds: Double? = nil,
        caption: String? = nil,
        sourceChatID: String? = nil,
        sourceMessageID: String? = nil,
        groupedID: String? = nil
    ) -> MediaLibraryItem {
        let resolvedSize: Int64
        if let sizeBytes, sizeBytes > 0 {
            resolvedSize = sizeBytes
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: filePath),
                  let num = attrs[.size] as? NSNumber {
            resolvedSize = num.int64Value
        } else {
            resolvedSize = 0
        }

        let defaultTitle: String
        if let caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaultTitle = String(caption.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        } else if let originalFileName, !originalFileName.isEmpty {
            defaultTitle = originalFileName
        } else {
            defaultTitle = "\(kind.displayName) from Telegram"
        }

        let item = MediaLibraryItem(
            scope: .inbox,
            kind: kind,
            title: defaultTitle,
            category: "Inbox",
            tags: [],
            summary: caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            filePath: filePath,
            originalFileName: originalFileName,
            mimeType: mimeType,
            sizeBytes: resolvedSize,
            width: width,
            height: height,
            durationSeconds: durationSeconds,
            sourceChatID: sourceChatID,
            sourceMessageID: sourceMessageID,
            groupedID: groupedID,
            createdAt: Date(),
            savedAt: nil
        )

        lock.lock()
        items.append(item)
        // Keep index bounded (never drop saved items; cap inbox metadata at 500 entries)
        let savedItems = items.filter { $0.scope == .saved }
        let inboxItems = items.filter { $0.scope == .inbox }
        if inboxItems.count > 500 {
            items = savedItems + Array(inboxItems.suffix(500))
        }
        persistLocked()
        lock.unlock()
        return item
    }

    /// Removes expired unsaved `.inbox` items older than `retentionDays`, deleting their ephemeral files from `inboxDirectoryPath`.
    /// Permanently `.saved` items are never touched.
    @discardableResult
    public func pruneExpiredInbox(
        retentionDays: Int,
        inboxDirectoryPath: String,
        now: Date = Date()
    ) -> Int {
        let cutoff = now.addingTimeInterval(-Double(max(1, retentionDays)) * 86_400.0)
        let standardizedInboxRoot = URL(fileURLWithPath: (inboxDirectoryPath as NSString).expandingTildeInPath)
            .standardizedFileURL.path

        lock.lock()
        var removedCount = 0
        var kept: [MediaLibraryItem] = []
        for item in items {
            if item.scope == .inbox && item.createdAt < cutoff {
                let itemPath = URL(fileURLWithPath: item.filePath).standardizedFileURL.path
                if itemPath.hasPrefix(standardizedInboxRoot) {
                    try? FileManager.default.removeItem(atPath: itemPath)
                }
                removedCount += 1
            } else {
                kept.append(item)
            }
        }
        if removedCount > 0 {
            items = kept
            persistLocked()
        }
        lock.unlock()
        return removedCount
    }

    // MARK: - Permanent Save (Promote Inbox or Save Local File)

    /// Saves an inbox media item (by `mediaID`) or any local file (by `filePath`) permanently to the Media Library
    /// (or an owner-specified `destinationDir`).
    public func saveItem(
        mediaID: String? = nil,
        filePath: String? = nil,
        title: String? = nil,
        category: String? = nil,
        tags: [String] = [],
        summary: String? = nil,
        destinationDir: String? = nil,
        copyInsteadOfMove: Bool = false,
        config: MediaExchangeConfig = MediaExchangeConfig()
    ) -> Result<MediaLibraryItem, MediaExchangeError> {
        let existingItem: MediaLibraryItem?
        if let mediaID, !mediaID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            existingItem = item(withID: mediaID.trimmingCharacters(in: .whitespacesAndNewlines))
            if existingItem == nil {
                return .failure(.mediaNotFound(mediaID))
            }
        } else {
            existingItem = nil
        }

        let sourcePathRaw = existingItem?.filePath ?? filePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sourcePathRaw.isEmpty else {
            return .failure(.invalidPayload("Provide either `media_id` or `file_path` to save."))
        }
        let expandedSource = (sourcePathRaw as NSString).expandingTildeInPath
        let sourceURL = URL(fileURLWithPath: expandedSource).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            return .failure(.fileNotFound(sourceURL.path))
        }
        if isDir.boolValue {
            return .failure(.directoryNotSupported(sourceURL.path))
        }

        let cleanCategory = sanitizeFolderName(category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let targetDirURL: URL
        if let destinationDir, !destinationDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expandedDest = (destinationDir.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            targetDirURL = URL(fileURLWithPath: expandedDest, isDirectory: true).standardizedFileURL
        } else {
            let root = URL(
                fileURLWithPath: (config.savedLibraryDirectoryPath as NSString).expandingTildeInPath,
                isDirectory: true
            ).standardizedFileURL
            targetDirURL = root.appendingPathComponent(cleanCategory, isDirectory: true)
        }

        do {
            try FileManager.default.createDirectory(at: targetDirURL, withIntermediateDirectories: true)
        } catch {
            return .failure(.processingFailed("Could not create destination folder \(targetDirURL.path): \(error.localizedDescription)"))
        }

        let itemID = existingItem?.id ?? MediaLibraryItem.generateID()
        let finalTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (existingItem?.title ?? sourceURL.deletingPathExtension().lastPathComponent)
        let ext = sourceURL.pathExtension.isEmpty ? "bin" : sourceURL.pathExtension.lowercased()
        let datePrefix = Self.dayPrefix(Date())
        let slug = sanitizeFileSlug(finalTitle)
        let shortID = itemID.replacingOccurrences(of: "med_", with: "").prefix(6)
        let destFileName = "\(datePrefix)_\(slug)_\(shortID).\(ext)"
        let destURL = targetDirURL.appendingPathComponent(destFileName)

        let standardizedInbox = URL(
            fileURLWithPath: (config.inboxDirectoryPath as NSString).expandingTildeInPath
        ).standardizedFileURL.path
        let shouldMove = !copyInsteadOfMove
            && existingItem?.scope == .inbox
            && sourceURL.path.hasPrefix(standardizedInbox)

        do {
            if destURL.path != sourceURL.path {
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                if shouldMove {
                    try FileManager.default.moveItem(at: sourceURL, to: destURL)
                } else {
                    try FileManager.default.copyItem(at: sourceURL, to: destURL)
                }
            }
        } catch {
            return .failure(.processingFailed("Failed to store media at \(destURL.path): \(error.localizedDescription)"))
        }

        let fileSize: Int64 = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? NSNumber)?.int64Value
            ?? existingItem?.sizeBytes ?? 0
        let kind = existingItem?.kind ?? TelegramMediaKind.infer(fromFilePath: destURL.path)
        let cleanTags = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })).sorted()

        let savedItem = MediaLibraryItem(
            id: itemID,
            scope: .saved,
            kind: kind,
            title: finalTitle,
            category: cleanCategory,
            tags: cleanTags.isEmpty ? (existingItem?.tags ?? []) : cleanTags,
            summary: (summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? summary!.trimmingCharacters(in: .whitespacesAndNewlines)
                : (existingItem?.summary ?? ""),
            filePath: destURL.path,
            originalFileName: existingItem?.originalFileName ?? sourceURL.lastPathComponent,
            mimeType: existingItem?.mimeType,
            sizeBytes: fileSize,
            width: existingItem?.width,
            height: existingItem?.height,
            durationSeconds: existingItem?.durationSeconds,
            sourceChatID: existingItem?.sourceChatID,
            sourceMessageID: existingItem?.sourceMessageID,
            groupedID: existingItem?.groupedID,
            vaultNotePath: existingItem?.vaultNotePath,
            createdAt: existingItem?.createdAt ?? Date(),
            savedAt: Date()
        )

        lock.lock()
        if let idx = items.firstIndex(where: { $0.id == savedItem.id }) {
            items[idx] = savedItem
        } else {
            items.append(savedItem)
        }
        persistLocked()
        lock.unlock()

        return .success(savedItem)
    }

    public func attachVaultNotePath(mediaID: String, notePath: String) {
        lock.lock()
        if let idx = items.firstIndex(where: { $0.id == mediaID }) {
            items[idx].vaultNotePath = notePath
            persistLocked()
        }
        lock.unlock()
    }

    // MARK: - Lookup, List, Search, Delete

    public func item(withID id: String) -> MediaLibraryItem? {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        lock.lock()
        defer { lock.unlock() }
        return items.first { $0.id.lowercased() == needle }
    }

    public func resolveMediaPath(mediaID: String) -> String? {
        item(withID: mediaID)?.filePath
    }

    public func list(
        scope: MediaItemScope? = nil,
        kind: TelegramMediaKind? = nil,
        category: String? = nil,
        limit: Int = 25
    ) -> [MediaLibraryItem] {
        let clampedLimit = min(max(limit, 1), 100)
        let catNeedle = category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        lock.lock()
        let filtered = items.filter { item in
            if let scope, item.scope != scope { return false }
            if let kind, item.kind != kind { return false }
            if let catNeedle, !catNeedle.isEmpty, item.category.lowercased() != catNeedle { return false }
            return true
        }
        lock.unlock()
        return Array(filtered.sorted { ($0.savedAt ?? $0.createdAt) > ($1.savedAt ?? $1.createdAt) }.prefix(clampedLimit))
    }

    public func search(
        query: String,
        scope: MediaItemScope? = nil,
        kind: TelegramMediaKind? = nil,
        limit: Int = 15
    ) -> [MediaLibraryItem] {
        let tokens = query
            .lowercased()
            .split { $0.isWhitespace || $0 == "," || $0 == ";" }
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else {
            return list(scope: scope, kind: kind, limit: limit)
        }
        let clampedLimit = min(max(limit, 1), 50)

        lock.lock()
        let candidates = items.filter { item in
            if let scope, item.scope != scope { return false }
            if let kind, item.kind != kind { return false }
            return true
        }
        lock.unlock()

        let scored: [(item: MediaLibraryItem, score: Int)] = candidates.compactMap { item in
            let titleLower = item.title.lowercased()
            let summaryLower = item.summary.lowercased()
            let categoryLower = item.category.lowercased()
            let tagsLower = item.tags.map { $0.lowercased() }
            let fileLower = (item.originalFileName ?? URL(fileURLWithPath: item.filePath).lastPathComponent).lowercased()
            let idLower = item.id.lowercased()

            var score = 0
            for token in tokens {
                if idLower == token { score += 10 }
                if titleLower.contains(token) { score += 5 }
                if tagsLower.contains(where: { $0.contains(token) }) { score += 4 }
                if categoryLower.contains(token) { score += 3 }
                if summaryLower.contains(token) { score += 2 }
                if fileLower.contains(token) { score += 2 }
            }
            guard score > 0 else { return nil }
            // Prefer permanently saved items slightly over ephemeral inbox items on ties
            if item.scope == .saved { score += 1 }
            return (item, score)
        }

        return Array(
            scored
                .sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    return (lhs.item.savedAt ?? lhs.item.createdAt) > (rhs.item.savedAt ?? rhs.item.createdAt)
                }
                .prefix(clampedLimit)
                .map(\.item)
        )
    }

    public func delete(
        mediaID: String,
        deleteFileFromDisk: Bool = true,
        config: MediaExchangeConfig = MediaExchangeConfig()
    ) -> Result<MediaLibraryItem, MediaExchangeError> {
        let needle = mediaID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        lock.lock()
        guard let idx = items.firstIndex(where: { $0.id.lowercased() == needle }) else {
            lock.unlock()
            return .failure(.mediaNotFound(mediaID))
        }
        let removed = items.remove(at: idx)
        persistLocked()
        lock.unlock()

        if deleteFileFromDisk {
            let itemPath = URL(fileURLWithPath: removed.filePath).standardizedFileURL.path
            let inboxRoot = URL(fileURLWithPath: (config.inboxDirectoryPath as NSString).expandingTildeInPath).standardizedFileURL.path
            let savedRoot = URL(fileURLWithPath: (config.savedLibraryDirectoryPath as NSString).expandingTildeInPath).standardizedFileURL.path
            if itemPath.hasPrefix(inboxRoot) || itemPath.hasPrefix(savedRoot) {
                try? FileManager.default.removeItem(atPath: itemPath)
            }
        }
        return .success(removed)
    }

    // MARK: - Unified Agent Tool Dispatcher (`[[MEDIA_LIBRARY]]` / `media_library`)

    public struct ToolExecutionOutput: Sendable {
        public let text: String
        public let visualAttachments: [ChatMediaAttachment]
        public let ok: Bool

        public init(text: String, visualAttachments: [ChatMediaAttachment] = [], ok: Bool) {
            self.text = text
            self.visualAttachments = visualAttachments
            self.ok = ok
        }
    }

    public func executeAgentQuery(
        _ rawJSON: String,
        config: MediaExchangeConfig,
        vaultPlugin: ObsidianVaultPlugin? = nil,
        vaultConfig: MemoryVaultPluginConfig? = nil
    ) async -> ToolExecutionOutput {
        guard let data = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let action = (obj["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !action.isEmpty else {
            return ToolExecutionOutput(
                text: "Error: Invalid media_library JSON. Provide {\"action\": \"save|list|search|inspect|delete\", ...}.",
                ok: false
            )
        }

        switch action {
        case "save":
            let mediaID = obj["media_id"] as? String ?? obj["id"] as? String
            let filePath = obj["file_path"] as? String ?? obj["path"] as? String
            let title = obj["title"] as? String
            let category = obj["category"] as? String ?? obj["folder"] as? String
            let tags = obj["tags"] as? [String] ?? []
            let summary = obj["summary"] as? String ?? obj["description"] as? String
            let destinationDir = obj["destination_dir"] as? String
            let copyOnly = (obj["copy_only"] as? Bool) ?? false
            let linkToVault = (obj["link_to_vault"] as? Bool) ?? false

            switch saveItem(
                mediaID: mediaID,
                filePath: filePath,
                title: title,
                category: category,
                tags: tags,
                summary: summary,
                destinationDir: destinationDir,
                copyInsteadOfMove: copyOnly,
                config: config
            ) {
            case .failure(let err):
                return ToolExecutionOutput(text: "Error: \(err.localizedDescription)", ok: false)
            case .success(let saved):
                var vaultLine = ""
                if linkToVault, let vaultPlugin, let vaultConfig, vaultConfig.enabled {
                    let noteBody = """
                    - **Media ID**: `\(saved.id)`
                    - **Type**: \(saved.kind.displayName)
                    - **Category**: \(saved.category)
                    - **File**: `\(saved.filePath)`
                    - **Size**: \(saved.formattedSize)\(saved.dimensionsText.map { " (\($0))" } ?? "")
                    \(saved.summary.isEmpty ? "" : "\n### Description\n\(saved.summary)")
                    """
                    if let noteURL = try? vaultPlugin.saveNote(
                        title: "Media - \(saved.title)",
                        folder: "Media",
                        body: noteBody,
                        tags: ["media", saved.kind.rawValue] + saved.tags,
                        links: [],
                        kind: .durable,
                        inVaultAt: vaultConfig.vaultPath
                    ) {
                        attachVaultNotePath(mediaID: saved.id, notePath: noteURL.path)
                        vaultLine = "\nVault Note: \(noteURL.path)"
                    }
                }
                let tagsLine = saved.tags.isEmpty ? "" : "\nTags: \(saved.tags.joined(separator: ", "))"
                return ToolExecutionOutput(
                    text: """
                    Saved media permanently to library.
                    ID: \(saved.id)
                    Title: \(saved.title)
                    Kind: \(saved.kind.rawValue)
                    Category: \(saved.category)
                    Path: \(saved.filePath)
                    Size: \(saved.formattedSize)\(tagsLine)\(vaultLine)
                    """,
                    ok: true
                )
            }

        case "list":
            let scopeStr = (obj["scope"] as? String)?.lowercased()
            let scope: MediaItemScope? = scopeStr == "inbox" ? .inbox : (scopeStr == "saved" ? .saved : nil)
            let kind = (obj["kind"] as? String).flatMap { TelegramMediaKind(rawValue: $0.lowercased()) }
            let category = obj["category"] as? String
            let limit = obj["limit"] as? Int ?? 20
            let results = list(scope: scope, kind: kind, category: category, limit: limit)
            if results.isEmpty {
                return ToolExecutionOutput(text: "No media items found matching the filter.", ok: true)
            }
            let lines = results.map(Self.formatItemLine)
            return ToolExecutionOutput(
                text: "Found \(results.count) media item(s):\n" + lines.joined(separator: "\n"),
                ok: true
            )

        case "search":
            let query = (obj["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let scopeStr = (obj["scope"] as? String)?.lowercased()
            let scope: MediaItemScope? = scopeStr == "inbox" ? .inbox : (scopeStr == "saved" ? .saved : nil)
            let kind = (obj["kind"] as? String).flatMap { TelegramMediaKind(rawValue: $0.lowercased()) }
            let limit = obj["limit"] as? Int ?? 15
            let results = search(query: query, scope: scope, kind: kind, limit: limit)
            if results.isEmpty {
                return ToolExecutionOutput(text: "No media items matched query '\(query)'.", ok: true)
            }
            let lines = results.map(Self.formatItemLine)
            return ToolExecutionOutput(
                text: "Matched \(results.count) media item(s) for '\(query)':\n" + lines.joined(separator: "\n"),
                ok: true
            )

        case "inspect":
            let mediaID = (obj["media_id"] as? String ?? obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawPath = (obj["file_path"] as? String ?? obj["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedItem = mediaID.flatMap { item(withID: $0) }
            let targetPath: String
            let resolvedKind: TelegramMediaKind
            let mimeType: String?
            if let resolvedItem {
                targetPath = resolvedItem.filePath
                resolvedKind = resolvedItem.kind
                mimeType = resolvedItem.mimeType
            } else if let rawPath, !rawPath.isEmpty {
                targetPath = (rawPath as NSString).expandingTildeInPath
                resolvedKind = TelegramMediaKind.infer(fromFilePath: targetPath)
                mimeType = nil
            } else {
                return ToolExecutionOutput(
                    text: "Error: Provide `media_id` or `file_path` for action='inspect'.",
                    ok: false
                )
            }

            let url = URL(fileURLWithPath: targetPath).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else {
                return ToolExecutionOutput(text: "Error: Media file no longer exists on disk at \(url.path).", ok: false)
            }

            let visual = await MediaProcessingService.prepareVisualContext(
                forFileAt: url,
                kind: resolvedKind,
                mimeType: mimeType,
                config: config
            )
            let idInfo = resolvedItem.map { "ID: \($0.id) (\($0.scope.rawValue))\nTitle: \($0.title)\n" } ?? ""
            let summary = """
            \(idInfo)Kind: \(resolvedKind.rawValue)
            Path: \(url.path)
            Visual frames attached: \(visual.attachments.count)
            Note: \(visual.note)
            """
            return ToolExecutionOutput(text: summary, visualAttachments: visual.attachments, ok: true)

        case "delete":
            guard let mediaID = (obj["media_id"] as? String ?? obj["id"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !mediaID.isEmpty else {
                return ToolExecutionOutput(text: "Error: Provide `media_id` for action='delete'.", ok: false)
            }
            let deleteDisk = (obj["delete_file"] as? Bool) ?? true
            switch delete(mediaID: mediaID, deleteFileFromDisk: deleteDisk, config: config) {
            case .failure(let err):
                return ToolExecutionOutput(text: "Error: \(err.localizedDescription)", ok: false)
            case .success(let removed):
                return ToolExecutionOutput(
                    text: "Deleted media item \(removed.id) (\"\(removed.title)\", scope=\(removed.scope.rawValue)).",
                    ok: true
                )
            }

        default:
            return ToolExecutionOutput(
                text: "Error: Unknown media_library action '\(action)'. Supported: save, list, search, inspect, delete.",
                ok: false
            )
        }
    }

    // MARK: - Helpers

    private static func formatItemLine(_ item: MediaLibraryItem) -> String {
        let tagStr = item.tags.isEmpty ? "" : " | tags: \(item.tags.joined(separator: ","))"
        let descStr = item.summary.isEmpty ? "" : " | summary: \(String(item.summary.prefix(120)))"
        return "- [\(item.id)] (\(item.scope.rawValue), \(item.kind.rawValue), \(item.category)) \"\(item.title)\" — \(item.formattedSize)\(tagStr)\(descStr) | path: \(item.filePath)"
    }

    private func sanitizeFolderName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "..", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "/:\\*?\"<>|"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "General" : cleaned
    }

    private func sanitizeFileSlug(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = raw.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped)
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        let clipped = String(collapsed.prefix(40))
        return clipped.isEmpty ? "media" : clipped
    }

    private static func dayPrefix(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: date)
    }

    private static func loadFromDisk(url: URL) -> [MediaLibraryItem] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([MediaLibraryItem].self, from: data)) ?? []
    }

    private func persistLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? FileManager.default.createDirectory(at: indexFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: indexFileURL, options: [.atomic])
    }
}
