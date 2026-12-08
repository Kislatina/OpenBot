import Foundation

// MARK: - Platforms & Shared Options

public enum SocialMediaPlatform: String, Codable, CaseIterable, Sendable, Identifiable {
    case youtube = "youtube"
    case tiktok = "tiktok"
    case instagram = "instagram"
    case twitter = "twitter"
    case threads = "threads"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .youtube: "YouTube"
        case .tiktok: "TikTok"
        case .instagram: "Instagram Reels"
        case .twitter: "X (Twitter)"
        case .threads: "Threads"
        }
    }

    public var shortBadge: String {
        switch self {
        case .youtube: "YT"
        case .tiktok: "TT"
        case .instagram: "IG"
        case .twitter: "X"
        case .threads: "TH"
        }
    }

    /// Detects platform from a URL or explicit prefix.
    public static func detect(from input: String) -> SocialMediaPlatform? {
        let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("youtube.com")
            || lower.contains("youtu.be")
            || lower.contains("music.youtube.com")
            || lower.hasPrefix("youtube:")
            || lower.hasPrefix("yt:") {
            return .youtube
        }
        if lower.contains("tiktok.com")
            || lower.contains("vm.tiktok.com")
            || lower.contains("vt.tiktok.com")
            || lower.hasPrefix("tiktok:")
            || lower.hasPrefix("tt:") {
            return .tiktok
        }
        if lower.contains("instagram.com")
            || lower.contains("instagr.am")
            || lower.hasPrefix("instagram:")
            || lower.hasPrefix("ig:")
            || lower.hasPrefix("reels:")
            || lower.hasPrefix("reel:") {
            return .instagram
        }
        if lower.contains("twitter.com")
            || lower.contains("x.com")
            || lower.contains("fxtwitter.com")
            || lower.contains("vxtwitter.com")
            || lower.contains("fixupx.com")
            || lower.hasPrefix("twitter:")
            || lower.hasPrefix("x:") {
            return .twitter
        }
        if lower.contains("threads.net")
            || lower.contains("threads.com")
            || lower.hasPrefix("threads:")
            || lower.hasPrefix("th:") {
            return .threads
        }
        return nil
    }
}

public enum MediaVideoQuality: String, Codable, CaseIterable, Sendable, Identifiable {
    case best = "best"
    case p1080 = "1080p"
    case p720 = "720p"
    case p480 = "480p"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .best: "Best Available"
        case .p1080: "1080p (Full HD)"
        case .p720: "720p (HD)"
        case .p480: "480p (Compact)"
        }
    }

    /// yt-dlp format selector string.
    public var ytdlpFormatSelector: String {
        switch self {
        case .best:
            "bestvideo[ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best"
        case .p1080:
            "bestvideo[height<=1080][ext=mp4]+bestaudio[ext=m4a]/best[height<=1080][ext=mp4]/best[height<=1080]/best"
        case .p720:
            "bestvideo[height<=720][ext=mp4]+bestaudio[ext=m4a]/best[height<=720][ext=mp4]/best[height<=720]/best"
        case .p480:
            "bestvideo[height<=480][ext=mp4]+bestaudio[ext=m4a]/best[height<=480][ext=mp4]/best[height<=480]/best"
        }
    }
}

public enum MediaAudioFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case m4a = "m4a"
    case mp3 = "mp3"
    case wav = "wav"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .m4a: "M4A (AAC · Compact)"
        case .mp3: "MP3 (Universal)"
        case .wav: "WAV (Uncompressed PCM)"
        }
    }
}

public enum BrowserCookiesSource: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "none"
    case safari = "safari"
    case chrome = "chrome"
    case firefox = "firefox"
    case brave = "brave"
    case edge = "edge"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: "None (Public Access)"
        case .safari: "Safari"
        case .chrome: "Google Chrome"
        case .firefox: "Firefox"
        case .brave: "Brave"
        case .edge: "Microsoft Edge"
        }
    }
}

// MARK: - Environment Status

public struct SocialMediaEnvironmentStatus: Equatable, Sendable {
    public let ytdlpPath: String?
    public let ffmpegPath: String?
    public let uvPath: String?
    public let pythonPath: String?
    public let venvInstalled: Bool
    public let venvYtdlpInstalled: Bool

    public var activeYtdlpPath: String? {
        ytdlpPath
    }

    public var isReady: Bool {
        ytdlpPath != nil
    }

    public var canExportAudio: Bool {
        ytdlpPath != nil && ffmpegPath != nil
    }

    public var canInstallRuntime: Bool {
        uvPath != nil || pythonPath != nil
    }

    public init(
        ytdlpPath: String?,
        ffmpegPath: String?,
        uvPath: String?,
        pythonPath: String?,
        venvInstalled: Bool,
        venvYtdlpInstalled: Bool
    ) {
        self.ytdlpPath = ytdlpPath
        self.ffmpegPath = ffmpegPath
        self.uvPath = uvPath
        self.pythonPath = pythonPath
        self.venvInstalled = venvInstalled
        self.venvYtdlpInstalled = venvYtdlpInstalled
    }
}

// MARK: - Extracted Media Domain Models

public struct MediaChapter: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(startSeconds)-\(title)" }
    public let title: String
    public let startSeconds: Double
    public let endSeconds: Double?

    public init(title: String, startSeconds: Double, endSeconds: Double? = nil) {
        self.title = title
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

public struct MediaComment: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let author: String
    public let authorHandle: String?
    public let text: String
    public let likeCount: Int?
    public let timestamp: Int?
    public let isPinned: Bool
    public let isFavorited: Bool
    public let parentID: String?

    public init(
        id: String,
        author: String,
        authorHandle: String? = nil,
        text: String,
        likeCount: Int? = nil,
        timestamp: Int? = nil,
        isPinned: Bool = false,
        isFavorited: Bool = false,
        parentID: String? = nil
    ) {
        self.id = id
        self.author = author
        self.authorHandle = authorHandle
        self.text = text
        self.likeCount = likeCount
        self.timestamp = timestamp
        self.isPinned = isPinned
        self.isFavorited = isFavorited
        self.parentID = parentID
    }
}

public struct MediaChannelInfo: Codable, Equatable, Sendable {
    public let platform: SocialMediaPlatform
    public let id: String?
    public let name: String
    public let handle: String?
    public let url: String?
    public let description: String?
    public let followerCount: Int?
    public let isVerified: Bool?
    public let recentVideos: [MediaChannelVideoSummary]

    public init(
        platform: SocialMediaPlatform,
        id: String? = nil,
        name: String,
        handle: String? = nil,
        url: String? = nil,
        description: String? = nil,
        followerCount: Int? = nil,
        isVerified: Bool? = nil,
        recentVideos: [MediaChannelVideoSummary] = []
    ) {
        self.platform = platform
        self.id = id
        self.name = name
        self.handle = handle
        self.url = url
        self.description = description
        self.followerCount = followerCount
        self.isVerified = isVerified
        self.recentVideos = recentVideos
    }
}

public struct MediaChannelVideoSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let url: String
    public let durationSeconds: Double?
    public let viewCount: Int?
    public let uploadDate: String?

    public init(
        id: String,
        title: String,
        url: String,
        durationSeconds: Double? = nil,
        viewCount: Int? = nil,
        uploadDate: String? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.durationSeconds = durationSeconds
        self.viewCount = viewCount
        self.uploadDate = uploadDate
    }
}

public enum MediaTranscriptSource: String, Codable, Sendable {
    case subtitles = "subtitles"
    case autoSubtitles = "auto_subtitles"
    case localSTT = "local_stt"
    case none = "none"

    public var displayName: String {
        switch self {
        case .subtitles: "Platform Captions"
        case .autoSubtitles: "Auto-Generated Captions"
        case .localSTT: "Local Voice STT (Offline)"
        case .none: "None"
        }
    }
}

public enum MediaPostKind: String, Codable, Sendable {
    case video = "video"
    case reel = "reel"
    case post = "post"
    case thread = "thread"
    case article = "article"

    public var displayName: String {
        switch self {
        case .video: "Video"
        case .reel: "Reel"
        case .post: "Post"
        case .thread: "Thread"
        case .article: "Article"
        }
    }
}

public struct QuotedMediaPost: Codable, Equatable, Sendable {
    public let author: String
    public let authorHandle: String?
    public let text: String
    public let url: String?

    public init(
        author: String,
        authorHandle: String? = nil,
        text: String,
        url: String? = nil
    ) {
        self.author = author
        self.authorHandle = authorHandle
        self.text = text
        self.url = url
    }
}

public struct MediaAttachmentSummary: Codable, Equatable, Sendable {
    public let kind: String // "photo", "video", "gif", "poll", "link"
    public let description: String?
    public let url: String?
    public let durationSeconds: Double?

    public init(
        kind: String,
        description: String? = nil,
        url: String? = nil,
        durationSeconds: Double? = nil
    ) {
        self.kind = kind
        self.description = description
        self.url = url
        self.durationSeconds = durationSeconds
    }
}

public struct MediaVideoContext: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let platform: SocialMediaPlatform
    public let postKind: MediaPostKind
    public let url: String
    public let title: String
    public let description: String
    public let uploadDate: String?
    public let durationSeconds: Double?
    public let viewCount: Int?
    public let likeCount: Int?
    public let commentCount: Int?
    public let repostCount: Int?
    public let bookmarkCount: Int?
    public let language: String?
    public let tags: [String]
    public let chapters: [MediaChapter]
    public let channel: MediaChannelInfo?
    public let quotedPost: QuotedMediaPost?
    public let mediaAttachments: [MediaAttachmentSummary]
    public let comments: [MediaComment]
    public let transcript: String?
    public let transcriptSource: MediaTranscriptSource
    public let savedVideoPath: String?
    public let exportedAudioPath: String?
    public let warnings: [String]
    public let fetchedAt: Date

    public init(
        id: String,
        platform: SocialMediaPlatform,
        postKind: MediaPostKind = .video,
        url: String,
        title: String,
        description: String = "",
        uploadDate: String? = nil,
        durationSeconds: Double? = nil,
        viewCount: Int? = nil,
        likeCount: Int? = nil,
        commentCount: Int? = nil,
        repostCount: Int? = nil,
        bookmarkCount: Int? = nil,
        language: String? = nil,
        tags: [String] = [],
        chapters: [MediaChapter] = [],
        channel: MediaChannelInfo? = nil,
        quotedPost: QuotedMediaPost? = nil,
        mediaAttachments: [MediaAttachmentSummary] = [],
        comments: [MediaComment] = [],
        transcript: String? = nil,
        transcriptSource: MediaTranscriptSource = .none,
        savedVideoPath: String? = nil,
        exportedAudioPath: String? = nil,
        warnings: [String] = [],
        fetchedAt: Date = Date()
    ) {
        self.id = id
        self.platform = platform
        self.postKind = postKind
        self.url = url
        self.title = title
        self.description = description
        self.uploadDate = uploadDate
        self.durationSeconds = durationSeconds
        self.viewCount = viewCount
        self.likeCount = likeCount
        self.commentCount = commentCount
        self.repostCount = repostCount
        self.bookmarkCount = bookmarkCount
        self.language = language
        self.tags = tags
        self.chapters = chapters
        self.channel = channel
        self.quotedPost = quotedPost
        self.mediaAttachments = mediaAttachments
        self.comments = comments
        self.transcript = transcript
        self.transcriptSource = transcriptSource
        self.savedVideoPath = savedVideoPath
        self.exportedAudioPath = exportedAudioPath
        self.warnings = warnings
        self.fetchedAt = fetchedAt
    }
}

public struct MediaFileExportResult: Codable, Equatable, Sendable {
    public let platform: SocialMediaPlatform
    public let sourceURL: String
    public let title: String
    public let filePath: String
    public let fileSizeBytes: Int64
    public let formatDescription: String

    public init(
        platform: SocialMediaPlatform,
        sourceURL: String,
        title: String,
        filePath: String,
        fileSizeBytes: Int64,
        formatDescription: String
    ) {
        self.platform = platform
        self.sourceURL = sourceURL
        self.title = title
        self.filePath = filePath
        self.fileSizeBytes = fileSizeBytes
        self.formatDescription = formatDescription
    }
}

// MARK: - Agent Query Actions

public enum SocialMediaQueryAction: Equatable, Sendable {
    case analyze(url: String, includeComments: Bool, maxComments: Int?, transcribe: Bool)
    case info(url: String)
    case comments(url: String, limit: Int?)
    case transcript(url: String, forceSTT: Bool)
    case channel(target: String, platformHint: SocialMediaPlatform?, limit: Int)
    case exportAudio(url: String, format: MediaAudioFormat?)
    case downloadVideo(url: String, quality: MediaVideoQuality?)
    case transcribeFile(path: String)
}

// MARK: - Errors

public enum SocialMediaPluginError: Error, LocalizedError, Sendable {
    case pluginDisabled(SocialMediaPlatform)
    case unsupportedURL(String)
    case downloadsDisabled(SocialMediaPlatform)
    case audioExportDisabled(SocialMediaPlatform)
    case missingYtdlp
    case missingFFmpeg
    case missingPythonOrUV
    case invalidQuery(String)
    case processFailed(exitCode: Int32, output: String)
    case invalidJSONOutput(String)
    case fileNotProduced(String)

    public var errorDescription: String? {
        switch self {
        case .pluginDisabled(let platform):
            return "\(platform.displayName) plugin is disabled. Enable it in OpenBot -> Social Media."
        case .unsupportedURL(let url):
            return "Could not identify YouTube, TikTok, Instagram Reels, X (Twitter), or Threads from '\(url)'. Provide a valid URL or handle."
        case .downloadsDisabled(let platform):
            return "Video saving is disabled for \(platform.displayName). Enable 'Allow Video Downloads' in plugin settings."
        case .audioExportDisabled(let platform):
            return "Audio export is disabled for \(platform.displayName). Enable 'Allow Audio Export' in plugin settings."
        case .missingYtdlp:
            return "yt-dlp was not found. Click 'Install yt-dlp Runtime' in OpenBot -> Social Media or run `brew install yt-dlp`."
        case .missingFFmpeg:
            return "ffmpeg was not found (required for audio export and media merging). Install it with `brew install ffmpeg`."
        case .missingPythonOrUV:
            return "Neither uv nor python3 was found to create an isolated yt-dlp runtime."
        case .invalidQuery(let detail):
            return "Invalid media query: \(detail)"
        case .processFailed(let code, let output):
            return "Media extractor failed (exit \(code)): \(output.suffix(320))"
        case .invalidJSONOutput(let detail):
            return "Failed to parse media extractor JSON: \(detail.prefix(240))"
        case .fileNotProduced(let expected):
            return "Extractor completed but did not produce the expected file (\(expected))."
        }
    }
}
