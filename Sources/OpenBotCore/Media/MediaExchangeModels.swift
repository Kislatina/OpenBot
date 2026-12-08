import Foundation

// MARK: - Media Kind & Storage Scope

/// Canonical media category for bidirectional Telegram & local media exchange.
public enum TelegramMediaKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case photo
    case video
    case videoNote = "video_note"
    case animation
    case voice
    case audio
    case document
    case sticker

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .photo: "Photo"
        case .video: "Video"
        case .videoNote: "Video Note"
        case .animation: "GIF / Animation"
        case .voice: "Voice Message"
        case .audio: "Audio"
        case .document: "Document"
        case .sticker: "Sticker"
        }
    }

    /// True if this media kind carries visual content that can be rendered as image(s) for multimodal LLMs.
    public var supportsVisualInspection: Bool {
        switch self {
        case .photo, .video, .videoNote, .animation, .sticker:
            return true
        case .voice, .audio, .document:
            return false
        }
    }

    /// True if this media kind may contain a spoken audio track worth transcribing via Local Voice STT.
    public var supportsAudioTranscription: Bool {
        switch self {
        case .voice, .audio, .video, .videoNote:
            return true
        case .photo, .animation, .document, .sticker:
            return false
        }
    }

    /// Infers a canonical media kind from a local file path extension or MIME type.
    public static func infer(fromFilePath path: String, mimeType: String? = nil) -> TelegramMediaKind {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let mime = (mimeType ?? "").lowercased()

        if mime.hasPrefix("image/") || ["jpg", "jpeg", "png", "webp", "heic", "heif", "tiff", "tif", "bmp"].contains(ext) {
            if ext == "gif" || mime == "image/gif" {
                return .animation
            }
            return .photo
        }
        if ext == "gif" || mime == "image/gif" {
            return .animation
        }
        if mime.hasPrefix("video/") || ["mp4", "mov", "m4v", "mkv", "webm", "avi"].contains(ext) {
            return .video
        }
        if ext == "ogg" || ext == "oga" || ext == "opus" || mime == "audio/ogg" {
            return .voice
        }
        if mime.hasPrefix("audio/") || ["mp3", "m4a", "wav", "flac", "aac", "aiff"].contains(ext) {
            return .audio
        }
        return .document
    }

    /// True when the file path points to a still image format decodable by macOS ImageIO.
    public static func isImageFile(path: String, mimeType: String? = nil) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let mime = (mimeType ?? "").lowercased()
        if ["jpg", "jpeg", "png", "webp", "heic", "heif", "tiff", "tif", "bmp", "gif"].contains(ext) {
            return true
        }
        return mime.hasPrefix("image/")
    }

    /// True when the file path points to a video/animation format decodable by AVFoundation.
    public static func isVideoFile(path: String, mimeType: String? = nil) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let mime = (mimeType ?? "").lowercased()
        if ["mp4", "mov", "m4v", "mkv", "webm", "avi"].contains(ext) {
            return true
        }
        return mime.hasPrefix("video/")
    }
}

/// Lifecycle state of a tracked media item: ephemeral context-only inbox vs permanently saved in library.
public enum MediaItemScope: String, Codable, Equatable, Sendable {
    case inbox
    case saved
}

// MARK: - Media Library Item

/// Persistent metadata record for an incoming (ephemeral inbox) or permanently saved media file.
public struct MediaLibraryItem: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var scope: MediaItemScope
    public var kind: TelegramMediaKind
    public var title: String
    public var category: String
    public var tags: [String]
    public var summary: String
    public var filePath: String
    public var originalFileName: String?
    public var mimeType: String?
    public var sizeBytes: Int64
    public var width: Int?
    public var height: Int?
    public var durationSeconds: Double?
    public var sourceChatID: String?
    public var sourceMessageID: String?
    public var groupedID: String?
    public var vaultNotePath: String?
    public let createdAt: Date
    public var savedAt: Date?

    public init(
        id: String = MediaLibraryItem.generateID(),
        scope: MediaItemScope = .inbox,
        kind: TelegramMediaKind,
        title: String,
        category: String = "General",
        tags: [String] = [],
        summary: String = "",
        filePath: String,
        originalFileName: String? = nil,
        mimeType: String? = nil,
        sizeBytes: Int64 = 0,
        width: Int? = nil,
        height: Int? = nil,
        durationSeconds: Double? = nil,
        sourceChatID: String? = nil,
        sourceMessageID: String? = nil,
        groupedID: String? = nil,
        vaultNotePath: String? = nil,
        createdAt: Date = Date(),
        savedAt: Date? = nil
    ) {
        self.id = id
        self.scope = scope
        self.kind = kind
        self.title = title
        self.category = category
        self.tags = tags
        self.summary = summary
        self.filePath = filePath
        self.originalFileName = originalFileName
        self.mimeType = mimeType
        self.sizeBytes = max(0, sizeBytes)
        self.width = width
        self.height = height
        self.durationSeconds = durationSeconds
        self.sourceChatID = sourceChatID
        self.sourceMessageID = sourceMessageID
        self.groupedID = groupedID
        self.vaultNotePath = vaultNotePath
        self.createdAt = createdAt
        self.savedAt = savedAt
    }

    public static func generateID() -> String {
        "med_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased())"
    }

    public var formattedSize: String {
        let b = Double(sizeBytes)
        if b >= 1_048_576 {
            return String(format: "%.1f MB", b / 1_048_576.0)
        } else if b >= 1024 {
            return String(format: "%.0f KB", b / 1024.0)
        }
        return "\(sizeBytes) B"
    }

    public var dimensionsText: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width)x\(height)"
    }

    /// Compact single-line descriptor safe for persisting in SQLite session history and agent prompts.
    public var compactContextDescriptor: String {
        var meta: [String] = [kind.rawValue, "id=\(id)", "scope=\(scope.rawValue)"]
        if let dims = dimensionsText { meta.append(dims) }
        if let dur = durationSeconds, dur > 0 {
            meta.append(String(format: "%.1fs", dur))
        }
        if sizeBytes > 0 { meta.append(formattedSize) }
        if let originalFileName, !originalFileName.isEmpty {
            meta.append("file=\"\(originalFileName)\"")
        }
        meta.append("path=\"\(filePath)\"")
        return "[\(meta.joined(separator: " | "))]"
    }
}

// MARK: - Outgoing Telegram Media Request

public enum OutgoingTelegramMediaMode: String, Codable, Equatable, Sendable {
    case auto
    case photo
    case video
    case videoNote = "video_note"
    case animation
    case audio
    case voice
    case document
    case album
}

public struct OutgoingTelegramMediaRequest: Equatable, Sendable {
    public let filePaths: [String]
    public let mediaIDs: [String]
    public let caption: String?
    public let mode: OutgoingTelegramMediaMode
    public let forceDocument: Bool
    public let spoiler: Bool
    public let silent: Bool
    public let replyToMessageID: String?

    public init(
        filePaths: [String] = [],
        mediaIDs: [String] = [],
        caption: String? = nil,
        mode: OutgoingTelegramMediaMode = .auto,
        forceDocument: Bool = false,
        spoiler: Bool = false,
        silent: Bool = false,
        replyToMessageID: String? = nil
    ) {
        self.filePaths = filePaths
        self.mediaIDs = mediaIDs
        self.caption = caption
        self.mode = mode
        self.forceDocument = forceDocument
        self.spoiler = spoiler
        self.silent = silent
        self.replyToMessageID = replyToMessageID
    }

    public static func parse(from rawJSON: String) -> Result<OutgoingTelegramMediaRequest, MediaExchangeError> {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.invalidPayload("Empty tg_send_media payload."))
        }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Allow plain path fallback if model passed a bare path string
            return .success(OutgoingTelegramMediaRequest(filePaths: [trimmed]))
        }

        var paths: [String] = []
        if let single = (obj["file_path"] as? String ?? obj["path"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !single.isEmpty {
            paths.append(single)
        }
        if let arr = (obj["file_paths"] as? [String] ?? obj["paths"] as? [String]) {
            for p in arr {
                let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && !paths.contains(t) { paths.append(t) }
            }
        }

        var ids: [String] = []
        if let singleID = (obj["media_id"] as? String ?? obj["id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !singleID.isEmpty {
            ids.append(singleID)
        }
        if let arrIDs = obj["media_ids"] as? [String] {
            for mid in arrIDs {
                let t = mid.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && !ids.contains(t) { ids.append(t) }
            }
        }

        guard !paths.isEmpty || !ids.isEmpty else {
            return .failure(.invalidPayload("Provide at least one `file_path` (or `file_paths`) or `media_id` (or `media_ids`)."))
        }

        let caption = (obj["caption"] as? String ?? obj["text"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawMode = ((obj["kind"] as? String) ?? (obj["mode"] as? String) ?? "auto")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let mode = OutgoingTelegramMediaMode(rawValue: rawMode) ?? .auto
        let forceDocument = (obj["force_document"] as? Bool) ?? (mode == .document)
        let spoiler = (obj["spoiler"] as? Bool) ?? false
        let silent = (obj["silent"] as? Bool) ?? false
        let replyTo: String?
        if let rStr = obj["reply_to_message_id"] as? String, !rStr.isEmpty {
            replyTo = rStr
        } else if let rInt = obj["reply_to_message_id"] as? Int {
            replyTo = String(rInt)
        } else {
            replyTo = nil
        }

        return .success(OutgoingTelegramMediaRequest(
            filePaths: paths,
            mediaIDs: ids,
            caption: caption?.isEmpty == true ? nil : caption,
            mode: mode,
            forceDocument: forceDocument,
            spoiler: spoiler,
            silent: silent,
            replyToMessageID: replyTo
        ))
    }
}

public struct TelegramSentMediaResult: Equatable, Sendable {
    public let messageIDs: [String]
    public let sentCount: Int
    public let resolvedPaths: [String]

    public init(messageIDs: [String], sentCount: Int, resolvedPaths: [String]) {
        self.messageIDs = messageIDs
        self.sentCount = sentCount
        self.resolvedPaths = resolvedPaths
    }
}

// MARK: - Media Exchange Errors

public enum MediaExchangeError: Error, LocalizedError, Equatable, Sendable {
    case invalidPayload(String)
    case fileNotFound(String)
    case directoryNotSupported(String)
    case blockedSensitivePath(String)
    case fileTooLarge(sizeMB: Double, limitMB: Int)
    case mediaNotFound(String)
    case processingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload(let msg):
            return msg
        case .fileNotFound(let path):
            return "Media file not found: \(path)"
        case .directoryNotSupported(let path):
            return "Cannot send a directory as media: \(path)"
        case .blockedSensitivePath(let path):
            return "Security policy blocked sending sensitive file: \(path)"
        case .fileTooLarge(let sizeMB, let limitMB):
            return String(format: "File is %.1f MB, which exceeds the configured %d MB limit.", sizeMB, limitMB)
        case .mediaNotFound(let id):
            return "No inbox or saved media item found with id '\(id)'."
        case .processingFailed(let msg):
            return "Media processing failed: \(msg)"
        }
    }
}
