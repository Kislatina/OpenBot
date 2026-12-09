import Foundation

/// A single bounded diagnostic record for a failed agent tool invocation.
public struct ToolDiagnosticEntry: Codable, Equatable, Sendable {
    public let timestamp: String
    public let chatID: String
    public let toolName: String
    public let receivedKeys: [String]
    public let payloadLength: Int
    public let payloadPreview: String
    public let errorPreview: String

    public init(
        timestamp: String,
        chatID: String,
        toolName: String,
        receivedKeys: [String],
        payloadLength: Int,
        payloadPreview: String,
        errorPreview: String
    ) {
        self.timestamp = timestamp
        self.chatID = chatID
        self.toolName = toolName
        self.receivedKeys = receivedKeys
        self.payloadLength = payloadLength
        self.payloadPreview = payloadPreview
        self.errorPreview = errorPreview
    }
}

/// Lightweight, bounded JSONL logger for failed agent tool calls so recurring
/// schema/argument/provider failures can be diagnosed quickly from disk.
public final class ToolDiagnosticLogger: @unchecked Sendable {
    public let fileURL: URL
    public let maxEntries: Int
    private let lock = NSLock()

    public init(fileURL: URL? = nil, maxEntries: Int = 200) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("tool_diagnostics.jsonl")
        }
        self.maxEntries = max(20, maxEntries)
    }

    /// Records a failed tool invocation with extracted top-level JSON keys and truncated previews.
    public func recordFailure(
        chatID: String,
        toolName: String,
        payload: String,
        errorOutput: String,
        now: Date = Date()
    ) {
        let keys = Self.extractTopLevelJSONKeys(from: payload)
        let entry = ToolDiagnosticEntry(
            timestamp: ISO8601DateFormatter().string(from: now),
            chatID: chatID,
            toolName: toolName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            receivedKeys: keys,
            payloadLength: payload.count,
            payloadPreview: Self.compactPreview(payload, limit: 300),
            errorPreview: Self.compactPreview(errorOutput, limit: 300)
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let lineData = try? encoder.encode(entry),
              let lineString = String(data: lineData, encoding: .utf8) else {
            return
        }

        lock.lock()
        defer { lock.unlock() }

        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var lines: [String] = []
        if let existing = try? String(contentsOf: fileURL, encoding: .utf8) {
            lines = existing
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map(String.init)
        }
        lines.append(lineString)
        if lines.count > maxEntries {
            lines.removeFirst(lines.count - maxEntries)
        }
        let content = lines.joined(separator: "\n") + "\n"
        try? content.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    public func readRecent(limit: Int = 50) -> [ToolDiagnosticEntry] {
        lock.lock()
        defer { lock.unlock() }

        guard let existing = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        let entries = existing
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line -> ToolDiagnosticEntry? in
                guard let data = String(line).data(using: .utf8) else { return nil }
                return try? decoder.decode(ToolDiagnosticEntry.self, from: data)
            }
        return Array(entries.suffix(max(1, limit)))
    }

    private static func extractTopLevelJSONKeys(from payload: String) -> [String] {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return dict.keys.sorted()
    }

    private static func compactPreview(_ text: String, limit: Int) -> String {
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        if collapsed.count <= limit {
            return collapsed
        }
        return String(collapsed.prefix(limit)) + "…"
    }
}
