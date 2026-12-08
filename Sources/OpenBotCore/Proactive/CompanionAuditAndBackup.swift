import Foundation

// MARK: - Structured Scan Audit Log (Explainability, Dry-Run & Cost Dashboard)

public struct CompanionScanAuditEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let trigger: String
    public let modelUsed: String
    public let directivesEvaluated: [String]
    public let chatsSkippedAllRead: [String]
    public let tasksAutoClosed: Int
    public let notifiedOwner: Bool
    public let isDryRun: Bool
    public let promptTokens: Int
    public let completionTokens: Int
    public let costUSD: Double
    public let summary: String
    public let verdictDetail: String

    public init(
        id: String = "scan-\(UUID().uuidString.prefix(8).lowercased())",
        timestamp: Date = Date(),
        trigger: String,
        modelUsed: String,
        directivesEvaluated: [String] = [],
        chatsSkippedAllRead: [String] = [],
        tasksAutoClosed: Int = 0,
        notifiedOwner: Bool = false,
        isDryRun: Bool = false,
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        costUSD: Double = 0.0,
        summary: String,
        verdictDetail: String = ""
    ) {
        self.id = id
        self.timestamp = timestamp
        self.trigger = trigger
        self.modelUsed = modelUsed
        self.directivesEvaluated = directivesEvaluated
        self.chatsSkippedAllRead = chatsSkippedAllRead
        self.tasksAutoClosed = tasksAutoClosed
        self.notifiedOwner = notifiedOwner
        self.isDryRun = isDryRun
        self.promptTokens = max(0, promptTokens)
        self.completionTokens = max(0, completionTokens)
        self.costUSD = max(0.0, costUSD)
        self.summary = summary
        self.verdictDetail = verdictDetail
    }
}

public struct CompanionAuditStats: Equatable, Sendable {
    public let totalScans: Int
    public let notifiedScans: Int
    public let silentScans: Int
    public let dryRunScans: Int
    public let totalTokens: Int
    public let totalCostUSD: Double

    public init(
        totalScans: Int,
        notifiedScans: Int,
        silentScans: Int,
        dryRunScans: Int,
        totalTokens: Int,
        totalCostUSD: Double
    ) {
        self.totalScans = totalScans
        self.notifiedScans = notifiedScans
        self.silentScans = silentScans
        self.dryRunScans = dryRunScans
        self.totalTokens = totalTokens
        self.totalCostUSD = totalCostUSD
    }
}

/// Persistent JSON ring-buffer store for structured Proactive Companion scan logs.
/// Readable by both the macOS UI (Cost Dashboard / Explainability) and the agent (`audit_log` tool).
public final class CompanionAuditLogStore: @unchecked Sendable {
    public let storageURL: URL
    private let lock = NSLock()
    private var entries: [CompanionScanAuditEntry] = []
    private let maxEntries: Int

    public init(storageURL: URL? = nil, maxEntries: Int = 300) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("companion_audit_log.json")
        }
        self.maxEntries = max(20, maxEntries)
        self.entries = Self.loadFromDisk(url: self.storageURL)
    }

    public func record(_ entry: CompanionScanAuditEntry) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        persistLocked()
    }

    public func recent(limit: Int = 20) -> [CompanionScanAuditEntry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(entries.suffix(max(1, limit)).reversed())
    }

    public func search(query: String, limit: Int = 15) -> [CompanionScanAuditEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return recent(limit: limit) }
        lock.lock()
        defer { lock.unlock() }
        let matched = entries.reversed().filter { e in
            e.trigger.lowercased().contains(needle)
                || e.modelUsed.lowercased().contains(needle)
                || e.summary.lowercased().contains(needle)
                || e.verdictDetail.lowercased().contains(needle)
                || e.directivesEvaluated.contains(where: { $0.lowercased().contains(needle) })
        }
        return Array(matched.prefix(max(1, limit)))
    }

    public func stats() -> CompanionAuditStats {
        lock.lock()
        defer { lock.unlock() }
        let notified = entries.filter(\.notifiedOwner).count
        let dryRuns = entries.filter(\.isDryRun).count
        let silent = entries.count - notified - dryRuns
        let tokens = entries.reduce(0) { $0 + $1.promptTokens + $1.completionTokens }
        let cost = entries.reduce(0.0) { $0 + $1.costUSD }
        return CompanionAuditStats(
            totalScans: entries.count,
            notifiedScans: notified,
            silentScans: max(0, silent),
            dryRunScans: dryRuns,
            totalTokens: tokens,
            totalCostUSD: cost
        )
    }

    public func formatForAgent(action: String, query: String? = nil, limit: Int = 12) -> String {
        let norm = action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if norm == "stats" {
            let s = stats()
            return """
            [AUDIT_LOG_STATS]
            Total scans: \(s.totalScans) (notified=\(s.notifiedScans), silent=\(s.silentScans), dry_run=\(s.dryRunScans))
            Cumulative tokens: \(s.totalTokens) · Cumulative cost: $\(String(format: "%.4f", s.totalCostUSD))
            """
        }

        let items = (norm == "search" && (query?.isEmpty == false))
            ? search(query: query!, limit: limit)
            : recent(limit: limit)

        if items.isEmpty {
            return "[AUDIT_LOG count=0]\nNo matching Companion scan audit entries found."
        }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var lines: [String] = ["[AUDIT_LOG count=\(items.count)]"]
        for item in items {
            let mode = item.isDryRun ? "DRY-RUN" : (item.notifiedOwner ? "NOTIFIED" : "SILENT")
            let dirs = item.directivesEvaluated.isEmpty ? "none" : item.directivesEvaluated.joined(separator: ",")
            let costStr = String(format: "$%.4f", item.costUSD)
            lines.append("• [\(df.string(from: item.timestamp))] \(item.trigger) | \(mode) | model=\(item.modelUsed) | dirs=[\(dirs)] | tokens=\(item.promptTokens + item.completionTokens) (\(costStr))")
            lines.append("  Summary: \(String(item.summary.prefix(240)))")
            if !item.chatsSkippedAllRead.isEmpty {
                lines.append("  Skipped [all read]: \(item.chatsSkippedAllRead.joined(separator: ", "))")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func loadFromDisk(url: URL) -> [CompanionScanAuditEntry] {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CompanionScanAuditEntry].self, from: data)) ?? []
    }

    private func persistLocked() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(entries)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }
}

// MARK: - Unified State Backup / Export

public struct StateBackupResult: Equatable, Sendable {
    public let backupDirectory: URL
    public let copiedFiles: [String]

    public init(backupDirectory: URL, copiedFiles: [String]) {
        self.backupDirectory = backupDirectory
        self.copiedFiles = copiedFiles
    }
}

public enum OpenBotStateBackup {
    /// Exports OpenBot's non-secret configuration, directives, loops, task ledger, audit log,
    /// permission presets, and custom skills into a portable backup folder.
    /// Never exports macOS Keychain secrets or Telegram session files.
    public static func exportSnapshot(
        to parentDirectory: URL,
        appSupportDirectory: URL? = nil,
        skillsDirectoryPath: String? = nil,
        now: Date = Date()
    ) throws -> StateBackupResult {
        let fm = FileManager.default
        let appSupport = appSupportDirectory ?? (
            (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
             ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support"))
            .appendingPathComponent("OpenBot", isDirectory: true)
        )

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmmss"
        let destDir = parentDirectory.appendingPathComponent("OpenBot-Backup-\(df.string(from: now))", isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let filesToCopy = [
            "config.json",
            "proactive_companion_state.json",
            "proactive_loops.json",
            "task_ledger.db",
            "companion_audit_log.json",
            "action_permissions.json"
        ]

        var copied: [String] = []
        for fileName in filesToCopy {
            let src = appSupport.appendingPathComponent(fileName)
            if fm.fileExists(atPath: src.path) {
                let dst = destDir.appendingPathComponent(fileName)
                try fm.copyItem(at: src, to: dst)
                copied.append(fileName)
            }
        }

        if let skillsPath = skillsDirectoryPath, !skillsPath.isEmpty {
            let expanded = (skillsPath as NSString).expandingTildeInPath
            let srcSkills = URL(fileURLWithPath: expanded, isDirectory: true)
            if fm.fileExists(atPath: srcSkills.path) {
                let dstSkills = destDir.appendingPathComponent("skills", isDirectory: true)
                try fm.copyItem(at: srcSkills, to: dstSkills)
                copied.append("skills/")
            }
        }

        return StateBackupResult(backupDirectory: destDir, copiedFiles: copied)
    }
}
