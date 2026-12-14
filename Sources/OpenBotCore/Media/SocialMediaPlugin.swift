import Foundation

/// Unified media intelligence engine powering the modular YouTube, TikTok,
/// Instagram Reels, X (Twitter), and Threads plugins.
///
/// Capabilities:
/// - Video metadata, descriptions, chapters, tags, and engagement statistics (YouTube, TikTok, Instagram Reels)
/// - Rich post, thread, X Article, quoted post, poll, and image alt-text extraction (X / Twitter, Threads, Instagram)
/// - Top comments & replies extraction (with author, likes, pinned/favorited badges)
/// - Channel / creator profile inspection with recent uploads
/// - Subtitle extraction (WebVTT / SRT) with automatic fallback to offline LocalVoiceSTTPlugin
/// - Audio track export (m4a / mp3 / wav) and optional video saving (mp4)
public final class SocialMediaPlugin: Sendable {
    public let localSTT: LocalVoiceSTTPlugin
    public let runtimeDirectoryPath: String

    public init(
        localSTT: LocalVoiceSTTPlugin = LocalVoiceSTTPlugin(),
        runtimeDirectoryPath: String = SocialMediaPlugin.defaultRuntimePath()
    ) {
        self.localSTT = localSTT
        self.runtimeDirectoryPath = runtimeDirectoryPath
    }

    public static func defaultRuntimePath() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("OpenBot", isDirectory: true)
            .appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent("social-media", isDirectory: true)
            .path
    }

    public func venvDirectory() -> URL {
        URL(fileURLWithPath: runtimeDirectoryPath, isDirectory: true)
            .appendingPathComponent(".venv", isDirectory: true)
    }

    public func venvPythonURL() -> URL {
        venvDirectory().appendingPathComponent("bin/python3")
    }

    public func venvYtdlpURL() -> URL {
        venvDirectory().appendingPathComponent("bin/yt-dlp")
    }

    // MARK: - Environment Inspection & Runtime Installer

    public func inspectEnvironment() -> SocialMediaEnvironmentStatus {
        let fm = FileManager.default
        let venvPy = venvPythonURL()
        let venvYtdlp = venvYtdlpURL()
        let venvInstalled = fm.isExecutableFile(atPath: venvPy.path)
        let venvYtdlpInstalled = fm.isExecutableFile(atPath: venvYtdlp.path)

        let ytdlpPath = venvYtdlpInstalled ? venvYtdlp.path : findExecutable(named: "yt-dlp", extraCandidates: [
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/yt-dlp").path
        ])
        let ffmpegPath = findExecutable(named: "ffmpeg", extraCandidates: [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg"
        ])
        let uvPath = findExecutable(named: "uv", extraCandidates: [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uv").path,
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin/uv").path
        ])
        let pythonPath = findExecutable(named: "python3", extraCandidates: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ])

        return SocialMediaEnvironmentStatus(
            ytdlpPath: ytdlpPath,
            ffmpegPath: ffmpegPath,
            uvPath: uvPath,
            pythonPath: pythonPath,
            venvInstalled: venvInstalled,
            venvYtdlpInstalled: venvYtdlpInstalled
        )
    }

    /// Creates an isolated Python environment and installs/upgrades `yt-dlp`.
    public func installRuntime(
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> SocialMediaEnvironmentStatus {
        let env = inspectEnvironment()
        guard env.uvPath != nil || env.pythonPath != nil else {
            throw SocialMediaPluginError.missingPythonOrUV
        }

        let fm = FileManager.default
        let runtimeDir = URL(fileURLWithPath: runtimeDirectoryPath, isDirectory: true)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)

        let venvDir = venvDirectory()
        let venvPy = venvPythonURL()

        if let uv = env.uvPath {
            if !fm.isExecutableFile(atPath: venvPy.path) {
                onLog?("Creating isolated yt-dlp environment with uv...")
                _ = try await runProcess(executable: uv, arguments: ["venv", venvDir.path], onOutput: onLog)
            }
            onLog?("Installing/updating yt-dlp...")
            _ = try await runProcess(
                executable: uv,
                arguments: ["pip", "install", "--python", venvPy.path, "-U", "yt-dlp"],
                onOutput: onLog
            )
        } else if let python = env.pythonPath {
            if !fm.isExecutableFile(atPath: venvPy.path) {
                onLog?("Creating isolated yt-dlp venv with python3...")
                _ = try await runProcess(executable: python, arguments: ["-m", "venv", venvDir.path], onOutput: onLog)
            }
            onLog?("Installing/updating yt-dlp with pip...")
            _ = try await runProcess(
                executable: venvPy.path,
                arguments: ["-m", "pip", "install", "-U", "yt-dlp"],
                onOutput: onLog
            )
        }

        onLog?("yt-dlp runtime is ready for YouTube, TikTok, Instagram Reels, X (Twitter), and Threads.")
        return inspectEnvironment()
    }

    // MARK: - Core Operations

    /// Full media & post context pipeline: metadata, post text / description, creator/channel,
    /// quoted posts, attachments, comments/replies, and transcript (subtitles first, with automatic
    /// Local STT fallback on spoken audio).
    public func analyzeVideo(
        url rawURL: String,
        includeComments: Bool? = nil,
        maxComments: Int? = nil,
        transcribe: Bool = true,
        forceSTT: Bool = false,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig(),
        sttConfig: LocalVoiceSTTPluginConfig
    ) async throws -> MediaVideoContext {
        let normalizedURL = normalizeMediaURL(rawURL)
        guard let platform = SocialMediaPlatform.detect(from: normalizedURL) else {
            throw SocialMediaPluginError.unsupportedURL(rawURL)
        }
        try ensureEnabled(
            platform: platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )

        let env = inspectEnvironment()

        // Native post-first pipeline for X (Twitter) and Threads (works even for text/image posts without yt-dlp)
        if platform == .twitter || platform == .threads {
            let wantReplies: Bool
            let replyLimit: Int
            let wantAutoSTT: Bool
            let cookies: BrowserCookiesSource

            if platform == .twitter {
                wantReplies = includeComments ?? twitterConfig.fetchRepliesByDefault
                replyLimit = max(1, min(100, maxComments ?? twitterConfig.maxReplies))
                wantAutoSTT = twitterConfig.autoTranscribeVideoAudio
                cookies = twitterConfig.browserCookiesSource
            } else {
                wantReplies = includeComments ?? threadsConfig.fetchRepliesByDefault
                replyLimit = max(1, min(100, maxComments ?? threadsConfig.maxReplies))
                wantAutoSTT = threadsConfig.autoTranscribeVideoAudio
                cookies = threadsConfig.browserCookiesSource
            }

            let baseContext: MediaVideoContext
            if platform == .twitter {
                baseContext = try await SocialPostExtractors.fetchTwitterPost(url: normalizedURL)
            } else {
                baseContext = try await SocialPostExtractors.fetchThreadsPost(
                    url: normalizedURL,
                    includeReplies: wantReplies,
                    maxReplies: replyLimit
                )
            }

            var warnings = baseContext.warnings
            var transcriptText: String?
            var transcriptSource: MediaTranscriptSource = .none

            let videoAttachmentURL = baseContext.mediaAttachments.first(where: { $0.kind == "video" })?.url
            let hasVideo = videoAttachmentURL != nil

            if transcribe && (hasVideo || forceSTT) && (forceSTT || wantAutoSTT) {
                if sttConfig.enabled, let ffmpeg = env.ffmpegPath {
                    let sttEnv = localSTT.inspectEnvironment(config: sttConfig)
                    if sttEnv.isReadyToTranscribe {
                        do {
                            let tempAudio: URL
                            if let directVideoURL = videoAttachmentURL {
                                tempAudio = try await extractAudioFromDirectURLForSTT(
                                    videoURL: directVideoURL,
                                    ffmpegPath: ffmpeg
                                )
                            } else if let ytdlp = env.activeYtdlpPath {
                                tempAudio = try await exportTempAudioForSTT(
                                    url: normalizedURL,
                                    cookies: cookies,
                                    ytdlpPath: ytdlp,
                                    ffmpegPath: ffmpeg
                                )
                            } else {
                                throw SocialMediaPluginError.missingYtdlp
                            }
                            defer {
                                try? FileManager.default.removeItem(at: tempAudio.deletingLastPathComponent())
                            }
                            let sttResult = try await localSTT.transcribeAudio(at: tempAudio, config: sttConfig)
                            let cleaned = sttResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleaned.isEmpty {
                                transcriptText = cleaned
                                transcriptSource = .localSTT
                            }
                        } catch {
                            warnings.append("Video audio STT transcription failed: \(error.localizedDescription)")
                        }
                    } else if hasVideo {
                        warnings.append("Post contains video; install Local Voice STT in Voice (STT) to transcribe spoken audio offline.")
                    }
                } else if hasVideo && env.ffmpegPath == nil {
                    warnings.append("Post contains video, but ffmpeg is missing for audio transcription.")
                }
            }

            return MediaVideoContext(
                id: baseContext.id,
                platform: baseContext.platform,
                postKind: baseContext.postKind,
                url: baseContext.url,
                title: baseContext.title,
                description: baseContext.description,
                uploadDate: baseContext.uploadDate,
                durationSeconds: baseContext.durationSeconds,
                viewCount: baseContext.viewCount,
                likeCount: baseContext.likeCount,
                commentCount: baseContext.commentCount,
                repostCount: baseContext.repostCount,
                bookmarkCount: baseContext.bookmarkCount,
                language: baseContext.language,
                tags: baseContext.tags,
                chapters: baseContext.chapters,
                channel: baseContext.channel,
                quotedPost: baseContext.quotedPost,
                mediaAttachments: baseContext.mediaAttachments,
                comments: wantReplies ? Array(baseContext.comments.prefix(replyLimit)) : [],
                transcript: transcriptText,
                transcriptSource: transcriptSource,
                savedVideoPath: baseContext.savedVideoPath,
                exportedAudioPath: baseContext.exportedAudioPath,
                warnings: warnings,
                fetchedAt: Date()
            )
        }

        // Video-first pipeline (YouTube, TikTok, Instagram Reels)
        let wantComments: Bool
        let commentLimit: Int
        let cookies: BrowserCookiesSource
        let wantAutoSTT: Bool
        let subLangs: [String]

        switch platform {
        case .youtube:
            wantComments = includeComments ?? youtubeConfig.fetchCommentsByDefault
            commentLimit = max(1, min(200, maxComments ?? youtubeConfig.maxComments))
            cookies = youtubeConfig.browserCookiesSource
            wantAutoSTT = youtubeConfig.autoTranscribeWhenNoSubtitles
            subLangs = youtubeConfig.preferredSubtitleLanguages
        case .tiktok:
            wantComments = includeComments ?? tiktokConfig.fetchCommentsByDefault
            commentLimit = max(1, min(200, maxComments ?? tiktokConfig.maxComments))
            cookies = tiktokConfig.browserCookiesSource
            wantAutoSTT = tiktokConfig.autoTranscribeAudio
            subLangs = ["en", "ru"]
        case .instagram:
            wantComments = includeComments ?? instagramConfig.fetchCommentsByDefault
            commentLimit = max(1, min(200, maxComments ?? instagramConfig.maxComments))
            cookies = instagramConfig.browserCookiesSource
            wantAutoSTT = instagramConfig.autoTranscribeAudio
            subLangs = ["en", "ru"]
        case .twitter, .threads:
            // Handled above
            fatalError("Unreachable")
        }

        let isPost = platform == .instagram && SocialPostExtractors.instagramPostCode(normalizedURL) != nil
        var post: MediaVideoContext?
        var postError: Error?
        if isPost {
            do {
                let context = try await SocialPostExtractors.fetchInstagramFallback(url: normalizedURL)
                if !forceSTT && (context.mediaAttachments.count > 1 || !context.mediaAttachments.contains { $0.kind == "video" }) {
                    return context
                }
                post = context
            } catch {
                postError = error
            }
        }

        guard let ytdlp = env.activeYtdlpPath else {
            if let post { return post }
            if let postError { throw postError }
            if platform == .instagram {
                return try await SocialPostExtractors.fetchInstagramFallback(url: normalizedURL)
            }
            throw SocialMediaPluginError.missingYtdlp
        }

        var args: [String] = [
            "--dump-single-json",
            "--no-playlist",
            "--skip-download",
            "--no-warnings"
        ]
        appendCookieArgs(cookies, to: &args)
        if wantComments {
            args.append("--write-comments")
            if platform == .youtube {
                args.append(contentsOf: ["--extractor-args", "youtube:comment_sort=top;max_comments=\(commentLimit),all,20,5"])
            }
        }
        args.append(normalizedURL)

        let rawJSON: String
        var context: MediaVideoContext
        do {
            rawJSON = try await runProcess(
                executable: ytdlp,
                arguments: args,
                extraPathDirs: env.ffmpegPath.map { [URL(fileURLWithPath: $0).deletingLastPathComponent().path] } ?? []
            )
            context = try Self.parseYtdlpVideoJSON(
                extractJSONPayload(from: rawJSON), platform: platform, maxComments: commentLimit
            )
        } catch {
            if let post { return post }
            if let postError {
                throw SocialMediaPluginError.processFailed(
                    exitCode: 1,
                    output: "Instagram post unavailable (\(postError.localizedDescription)). Ask for photos or screenshots."
                )
            }
            if platform == .instagram, let fallback = try? await SocialPostExtractors.fetchInstagramFallback(url: normalizedURL) {
                return fallback
            }
            if platform == .instagram,
               cookies == .none,
               error.localizedDescription.contains("429") {
                throw SocialMediaPluginError.processFailed(
                    exitCode: 429,
                    output: "Instagram rate-limited anonymous access (HTTP 429). Enable browser cookies in Settings → Social Media → Instagram or forward the video file."
                )
            }
            throw error
        }
        var warnings = context.warnings

        // Transcript pipeline: subtitles first (fast & zero-cost), then local STT fallback
        var transcriptText: String?
        var transcriptSource: MediaTranscriptSource = .none

        if transcribe {
            if !forceSTT {
                if let subResult = try? await extractSubtitles(
                    url: normalizedURL,
                    languages: subLangs,
                    cookies: cookies,
                    ytdlpPath: ytdlp,
                    ffmpegPath: env.ffmpegPath
                ) {
                    transcriptText = subResult.text
                    transcriptSource = subResult.isAuto ? .autoSubtitles : .subtitles
                }
            }

            if transcriptText == nil && (forceSTT || wantAutoSTT) {
                if sttConfig.enabled && env.ffmpegPath != nil {
                    let sttEnv = localSTT.inspectEnvironment(config: sttConfig)
                    if sttEnv.isReadyToTranscribe {
                        do {
                            let tempAudio = try await exportTempAudioForSTT(
                                url: normalizedURL,
                                cookies: cookies,
                                ytdlpPath: ytdlp,
                                ffmpegPath: env.ffmpegPath!
                            )
                            defer {
                                try? FileManager.default.removeItem(at: tempAudio.deletingLastPathComponent())
                            }
                            let sttResult = try await localSTT.transcribeAudio(at: tempAudio, config: sttConfig)
                            let cleaned = sttResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleaned.isEmpty {
                                transcriptText = cleaned
                                transcriptSource = .localSTT
                            }
                        } catch {
                            warnings.append("Local STT transcription fallback failed: \(error.localizedDescription)")
                        }
                    } else {
                        warnings.append("No captions found; Local Voice STT is not installed yet (install it in Voice (STT) for offline audio transcription).")
                    }
                } else if env.ffmpegPath == nil {
                    warnings.append("No captions found and ffmpeg is missing for audio transcription.")
                } else {
                    warnings.append("No captions found and Local Voice STT plugin is disabled.")
                }
            }
        }

        context = MediaVideoContext(
            id: context.id,
            platform: context.platform,
            postKind: context.postKind,
            url: context.url,
            title: context.title,
            description: context.description,
            uploadDate: context.uploadDate,
            durationSeconds: context.durationSeconds,
            viewCount: context.viewCount,
            likeCount: context.likeCount,
            commentCount: context.commentCount,
            repostCount: context.repostCount,
            bookmarkCount: context.bookmarkCount,
            language: context.language,
            tags: context.tags,
            chapters: context.chapters,
            channel: context.channel,
            quotedPost: context.quotedPost,
            mediaAttachments: context.mediaAttachments,
            comments: context.comments,
            transcript: transcriptText,
            transcriptSource: transcriptSource,
            savedVideoPath: context.savedVideoPath,
            exportedAudioPath: context.exportedAudioPath,
            warnings: warnings,
            fetchedAt: Date()
        )
        return context
    }

    /// Fetches channel or creator profile metadata along with recent uploads.
    public func fetchChannel(
        target rawTarget: String,
        platformHint: SocialMediaPlatform? = nil,
        limit: Int = 10,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig()
    ) async throws -> MediaChannelInfo {
        let clampedLimit = max(1, min(30, limit))
        let resolved = try Self.resolveChannelURL(target: rawTarget, platformHint: platformHint)
        try ensureEnabled(
            platform: resolved.platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )

        let env = inspectEnvironment()
        guard let ytdlp = env.activeYtdlpPath else {
            throw SocialMediaPluginError.missingYtdlp
        }

        let cookies = browserCookies(
            for: resolved.platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )
        var args: [String] = [
            "--dump-single-json",
            "--flat-playlist",
            "--playlist-end", "\(clampedLimit)",
            "--no-warnings"
        ]
        appendCookieArgs(cookies, to: &args)
        args.append(resolved.url)

        let rawJSON = try await runProcess(
            executable: ytdlp,
            arguments: args,
            extraPathDirs: env.ffmpegPath.map { [URL(fileURLWithPath: $0).deletingLastPathComponent().path] } ?? []
        )

        return try Self.parseYtdlpChannelJSON(
            extractJSONPayload(from: rawJSON),
            platform: resolved.platform,
            fallbackURL: resolved.url
        )
    }

    /// Exports the audio track of a supported social video/reel/post to disk.
    public func exportAudio(
        url rawURL: String,
        formatOverride: MediaAudioFormat? = nil,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig()
    ) async throws -> MediaFileExportResult {
        let normalizedURL = normalizeMediaURL(rawURL)
        guard let platform = SocialMediaPlatform.detect(from: normalizedURL) else {
            throw SocialMediaPluginError.unsupportedURL(rawURL)
        }
        try ensureEnabled(
            platform: platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )

        let allowAudio: Bool
        let defaultFormat: MediaAudioFormat
        let baseDir: String
        switch platform {
        case .youtube:
            allowAudio = youtubeConfig.allowAudioExport
            defaultFormat = youtubeConfig.audioFormat
            baseDir = youtubeConfig.saveDirectoryPath
        case .tiktok:
            allowAudio = tiktokConfig.allowAudioExport
            defaultFormat = tiktokConfig.audioFormat
            baseDir = tiktokConfig.saveDirectoryPath
        case .instagram:
            allowAudio = instagramConfig.allowAudioExport
            defaultFormat = instagramConfig.audioFormat
            baseDir = instagramConfig.saveDirectoryPath
        case .twitter:
            allowAudio = twitterConfig.allowAudioExport
            defaultFormat = twitterConfig.audioFormat
            baseDir = twitterConfig.saveDirectoryPath
        case .threads:
            allowAudio = threadsConfig.allowAudioExport
            defaultFormat = threadsConfig.audioFormat
            baseDir = threadsConfig.saveDirectoryPath
        }
        guard allowAudio else {
            throw SocialMediaPluginError.audioExportDisabled(platform)
        }

        let env = inspectEnvironment()
        guard let ytdlp = env.activeYtdlpPath else { throw SocialMediaPluginError.missingYtdlp }
        guard let ffmpeg = env.ffmpegPath else { throw SocialMediaPluginError.missingFFmpeg }

        let format = formatOverride ?? defaultFormat
        let cookies = browserCookies(
            for: platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )
        let outputDir = URL(fileURLWithPath: baseDir, isDirectory: true).appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let outputTemplate = outputDir.appendingPathComponent("%(title).80B [%(id)s].%(ext)s").path
        var args: [String] = [
            "-x",
            "--audio-format", format.rawValue,
            "--audio-quality", "0",
            "--no-playlist",
            "--no-warnings",
            "--restrict-filenames",
            "-o", outputTemplate,
            "--print", "OPENBOT_TITLE:%(title)s",
            "--print", "after_move:OPENBOT_FILE:%(filepath)s"
        ]
        appendCookieArgs(cookies, to: &args)
        args.append(normalizedURL)

        let output = try await runProcess(
            executable: ytdlp,
            arguments: args,
            extraPathDirs: [URL(fileURLWithPath: ffmpeg).deletingLastPathComponent().path]
        )

        let parsed = parsePrintedTitleAndFile(from: output)
        guard let filePath = parsed.filePath, FileManager.default.fileExists(atPath: filePath) else {
            throw SocialMediaPluginError.fileNotProduced("audio .\(format.rawValue)")
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: filePath)[.size] as? Int64) ?? 0
        return MediaFileExportResult(
            platform: platform,
            sourceURL: normalizedURL,
            title: parsed.title ?? URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent,
            filePath: filePath,
            fileSizeBytes: fileSize,
            formatDescription: format.rawValue.uppercased()
        )
    }

    /// Saves a supported social video/reel to disk when requested.
    public func downloadVideo(
        url rawURL: String,
        qualityOverride: MediaVideoQuality? = nil,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig()
    ) async throws -> MediaFileExportResult {
        let normalizedURL = normalizeMediaURL(rawURL)
        guard let platform = SocialMediaPlatform.detect(from: normalizedURL) else {
            throw SocialMediaPluginError.unsupportedURL(rawURL)
        }
        try ensureEnabled(
            platform: platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )

        let allowVideo: Bool
        let defaultQuality: MediaVideoQuality
        let baseDir: String
        switch platform {
        case .youtube:
            allowVideo = youtubeConfig.allowVideoDownloads
            defaultQuality = youtubeConfig.maxVideoQuality
            baseDir = youtubeConfig.saveDirectoryPath
        case .tiktok:
            allowVideo = tiktokConfig.allowVideoDownloads
            defaultQuality = tiktokConfig.maxVideoQuality
            baseDir = tiktokConfig.saveDirectoryPath
        case .instagram:
            allowVideo = instagramConfig.allowVideoDownloads
            defaultQuality = instagramConfig.maxVideoQuality
            baseDir = instagramConfig.saveDirectoryPath
        case .twitter:
            allowVideo = twitterConfig.allowVideoDownloads
            defaultQuality = twitterConfig.maxVideoQuality
            baseDir = twitterConfig.saveDirectoryPath
        case .threads:
            allowVideo = threadsConfig.allowVideoDownloads
            defaultQuality = threadsConfig.maxVideoQuality
            baseDir = threadsConfig.saveDirectoryPath
        }
        guard allowVideo else {
            throw SocialMediaPluginError.downloadsDisabled(platform)
        }

        let env = inspectEnvironment()
        guard let ytdlp = env.activeYtdlpPath else { throw SocialMediaPluginError.missingYtdlp }

        let quality = qualityOverride ?? defaultQuality
        let cookies = browserCookies(
            for: platform,
            youtubeConfig: youtubeConfig,
            tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig,
            twitterConfig: twitterConfig,
            threadsConfig: threadsConfig
        )
        let outputDir = URL(fileURLWithPath: baseDir, isDirectory: true).appendingPathComponent("Videos", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let outputTemplate = outputDir.appendingPathComponent("%(title).80B [%(id)s].%(ext)s").path
        var args: [String] = [
            "-f", quality.ytdlpFormatSelector,
            "--merge-output-format", "mp4",
            "--no-playlist",
            "--no-warnings",
            "--restrict-filenames",
            "-o", outputTemplate,
            "--print", "OPENBOT_TITLE:%(title)s",
            "--print", "after_move:OPENBOT_FILE:%(filepath)s"
        ]
        appendCookieArgs(cookies, to: &args)
        args.append(normalizedURL)

        let output = try await runProcess(
            executable: ytdlp,
            arguments: args,
            extraPathDirs: env.ffmpegPath.map { [URL(fileURLWithPath: $0).deletingLastPathComponent().path] } ?? []
        )

        let parsed = parsePrintedTitleAndFile(from: output)
        guard let filePath = parsed.filePath, FileManager.default.fileExists(atPath: filePath) else {
            throw SocialMediaPluginError.fileNotProduced("video mp4")
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: filePath)[.size] as? Int64) ?? 0
        return MediaFileExportResult(
            platform: platform,
            sourceURL: normalizedURL,
            title: parsed.title ?? URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent,
            filePath: filePath,
            fileSizeBytes: fileSize,
            formatDescription: "MP4 (\(quality.rawValue))"
        )
    }

    /// Transcribes a local audio or video file on disk using offline LocalVoiceSTTPlugin (Parakeet / Whisper MLX).
    /// Automatically extracts a clean 16 kHz mono WAV track via ffmpeg when given a video container.
    public func transcribeLocalFile(
        at rawPath: String,
        sttConfig: LocalVoiceSTTPluginConfig
    ) async throws -> VoiceTranscriptionResult {
        let expandedPath = NSString(string: rawPath.trimmingCharacters(in: .whitespacesAndNewlines)).expandingTildeInPath
        let fileURL = URL(fileURLWithPath: expandedPath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw LocalSTTError.audioFileNotFound(fileURL.path)
        }

        let ext = fileURL.pathExtension.lowercased()
        let videoExtensions: Set<String> = ["mp4", "mov", "mkv", "webm", "m4v", "avi", "flv", "ts", "wmv"]
        if videoExtensions.contains(ext) {
            let env = inspectEnvironment()
            guard let ffmpeg = env.ffmpegPath else {
                throw SocialMediaPluginError.missingFFmpeg
            }
            let fm = FileManager.default
            let tempDir = fm.temporaryDirectory.appendingPathComponent("openbot-local-file-stt-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tempDir) }

            let tempWav = tempDir.appendingPathComponent("audio.wav")
            _ = try await runProcess(
                executable: ffmpeg,
                arguments: [
                    "-y",
                    "-i", fileURL.path,
                    "-vn",
                    "-acodec", "pcm_s16le",
                    "-ar", "16000",
                    "-ac", "1",
                    tempWav.path
                ]
            )
            guard fm.fileExists(atPath: tempWav.path) else {
                throw SocialMediaPluginError.fileNotProduced("extracted audio wav for local transcription")
            }
            return try await localSTT.transcribeAudio(at: tempWav, config: sttConfig)
        }

        return try await localSTT.transcribeAudio(at: fileURL, config: sttConfig)
    }

    // MARK: - Agent [[MEDIA_QUERY]] Parsing & Execution

    public static func parseAgentQuery(_ raw: String) throws -> SocialMediaQueryAction {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialMediaPluginError.invalidQuery("Empty media query.")
        }

        // 1. Support JSON payloads from native JSON Schema tool calling
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return try parseJSONAgentQuery(obj)
        }

        let firstLine = trimmed.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? trimmed

        // Support pipe-delimited form: `action | target [| option]`
        // as well as whitespace form: `action target [option]`
        let parts: [String]
        if firstLine.contains("|") {
            parts = firstLine
                .split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        } else {
            parts = firstLine
                .split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        guard let rawVerb = parts.first, !rawVerb.isEmpty else {
            throw SocialMediaPluginError.invalidQuery("Missing media action.")
        }

        // If the model wrote just a URL directly, default to full `analyze`.
        if SocialMediaPlatform.detect(from: rawVerb) != nil {
            return .analyze(url: rawVerb, includeComments: true, maxComments: nil, transcribe: true)
        }

        let verb = rawVerb.lowercased()
        let target = parts.count >= 2 ? parts[1] : ""
        let option = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : nil

        guard !target.isEmpty else {
            throw SocialMediaPluginError.invalidQuery("Missing URL, handle, or file path for '\(verb)'.")
        }

        switch verb {
        case "analyze", "context", "full":
            let maxC = option.flatMap { Int($0) }
            return .analyze(url: target, includeComments: true, maxComments: maxC, transcribe: true)

        case "info", "meta", "metadata":
            return .info(url: target)

        case "comments", "comment":
            let limit = option.flatMap { Int($0) }
            return .comments(url: target, limit: limit)

        case "transcript", "transcribe", "stt", "captions":
            let forceSTT = option?.lowercased() == "stt" || option?.lowercased() == "force_stt"
            return .transcript(url: target, forceSTT: forceSTT)

        case "transcribe_file", "transcribe_local", "local_stt":
            return .transcribeFile(path: target)

        case "channel", "profile", "creator":
            var platformHint: SocialMediaPlatform? = SocialMediaPlatform.detect(from: target)
            var limit = 10
            if let opt = option {
                let lowerOpt = opt.lowercased()
                if let n = Int(opt) {
                    limit = max(1, min(30, n))
                } else if lowerOpt == "youtube" || lowerOpt == "yt" {
                    platformHint = .youtube
                } else if lowerOpt == "tiktok" || lowerOpt == "tt" {
                    platformHint = .tiktok
                } else if lowerOpt == "instagram" || lowerOpt == "ig" || lowerOpt == "reels" || lowerOpt == "reel" {
                    platformHint = .instagram
                } else if lowerOpt == "twitter" || lowerOpt == "x" {
                    platformHint = .twitter
                } else if lowerOpt == "threads" || lowerOpt == "th" {
                    platformHint = .threads
                }
            }
            return .channel(target: target, platformHint: platformHint, limit: limit)

        case "export_audio", "download_audio", "extract_audio", "audio":
            let fmt = option.flatMap { MediaAudioFormat(rawValue: $0.lowercased()) }
            return .exportAudio(url: target, format: fmt)

        case "download_video", "download", "save", "save_video":
            let quality = option.flatMap { MediaVideoQuality(rawValue: $0.lowercased()) }
            return .downloadVideo(url: target, quality: quality)

        default:
            throw SocialMediaPluginError.invalidQuery(
                "Unsupported action '\(verb)'. Use analyze, info, comments, transcript, transcribe_file, channel, download_audio/export_audio, or download_video."
            )
        }
    }

    private static func parseJSONAgentQuery(_ obj: [String: Any]) throws -> SocialMediaQueryAction {
        let rawAction = (obj["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "analyze"
        let url = (obj["url"] as? String ?? obj["target"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filePath = (obj["file_path"] as? String ?? obj["path"] as? String ?? obj["file"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch rawAction {
        case "transcribe_file", "transcribe_local", "local_stt":
            let resolvedPath = !filePath.isEmpty ? filePath : url
            guard !resolvedPath.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'file_path' for '\(rawAction)'.")
            }
            return .transcribeFile(path: resolvedPath)

        case "analyze", "context", "full":
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' for '\(rawAction)'.")
            }
            let maxC = obj["max_comments"] as? Int ?? obj["limit"] as? Int
            let includeComments = (obj["include_comments"] as? Bool) ?? true
            let transcribe = (obj["transcribe"] as? Bool) ?? true
            return .analyze(url: url, includeComments: includeComments, maxComments: maxC, transcribe: transcribe)

        case "info", "meta", "metadata":
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' for '\(rawAction)'.")
            }
            return .info(url: url)

        case "comments", "comment":
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' for '\(rawAction)'.")
            }
            let limit = obj["max_comments"] as? Int ?? obj["limit"] as? Int
            return .comments(url: url, limit: limit)

        case "transcript", "transcribe", "stt", "captions":
            if url.isEmpty && !filePath.isEmpty {
                return .transcribeFile(path: filePath)
            }
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' for '\(rawAction)'.")
            }
            let forceSTT = (obj["force_stt"] as? Bool) ?? false
            return .transcript(url: url, forceSTT: forceSTT)

        case "channel", "profile", "creator":
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' or handle for 'channel'.")
            }
            var platformHint = SocialMediaPlatform.detect(from: url)
            if let platStr = (obj["platform"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                switch platStr {
                case "youtube", "yt": platformHint = .youtube
                case "tiktok", "tt": platformHint = .tiktok
                case "instagram", "ig", "reels", "reel": platformHint = .instagram
                case "twitter", "x": platformHint = .twitter
                case "threads", "th": platformHint = .threads
                default: break
                }
            }
            let limit = max(1, min(30, obj["limit"] as? Int ?? 10))
            return .channel(target: url, platformHint: platformHint, limit: limit)

        case "export_audio", "download_audio", "extract_audio", "audio":
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' for '\(rawAction)'.")
            }
            let fmtStr = (obj["audio_format"] as? String ?? obj["format"] as? String)?.lowercased()
            let fmt = fmtStr.flatMap { MediaAudioFormat(rawValue: $0) }
            return .exportAudio(url: url, format: fmt)

        case "download_video", "download", "save", "save_video":
            guard !url.isEmpty else {
                throw SocialMediaPluginError.invalidQuery("Missing 'url' for '\(rawAction)'.")
            }
            let qStr = (obj["quality"] as? String)?.lowercased()
            let quality = qStr.flatMap { MediaVideoQuality(rawValue: $0) }
            return .downloadVideo(url: url, quality: quality)

        default:
            throw SocialMediaPluginError.invalidQuery(
                "Unsupported action '\(rawAction)'. Use analyze, info, comments, transcript, transcribe_file, channel, download_audio, or download_video."
            )
        }
    }

    public func executeAgentQuery(
        _ rawBlock: String,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig(),
        sttConfig: LocalVoiceSTTPluginConfig
    ) async -> String {
        var unused: [ChatMediaAttachment] = []
        return await executeAgentQuery(
            rawBlock, youtubeConfig: youtubeConfig, tiktokConfig: tiktokConfig,
            instagramConfig: instagramConfig, twitterConfig: twitterConfig, threadsConfig: threadsConfig,
            sttConfig: sttConfig, visualAttachments: &unused, maxDimension: nil
        )
    }

    public func executeAgentQuery(
        _ rawBlock: String,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig(),
        sttConfig: LocalVoiceSTTPluginConfig,
        visualAttachments: inout [ChatMediaAttachment],
        maxDimension: Int?
    ) async -> String {
        do {
            let action = try Self.parseAgentQuery(rawBlock)
            switch action {
            case .analyze(let url, let includeComments, let maxComments, let transcribe):
                let ctx = try await analyzeVideo(
                    url: url,
                    includeComments: includeComments,
                    maxComments: maxComments,
                    transcribe: transcribe,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig,
                    sttConfig: sttConfig
                )
                var text = Self.formatVideoContext(ctx)
                if let maxDimension, ctx.platform == .instagram, ctx.postKind == .post {
                    let images = await Self.loadInstagramPhotos(ctx, maxDimension: maxDimension)
                    visualAttachments.append(contentsOf: images)
                    text += images.isEmpty
                        ? "\nNo photos attached. Do not infer unseen slide contents."
                        : "\nAttached images in order: " + images.compactMap(\.label).joined(separator: ", ")
                }
                return text

            case .info(let url):
                let ctx = try await analyzeVideo(
                    url: url,
                    includeComments: false,
                    maxComments: nil,
                    transcribe: false,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig,
                    sttConfig: sttConfig
                )
                return Self.formatVideoContext(ctx)

            case .comments(let url, let limit):
                let ctx = try await analyzeVideo(
                    url: url,
                    includeComments: true,
                    maxComments: limit,
                    transcribe: false,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig,
                    sttConfig: sttConfig
                )
                return Self.formatCommentsOnly(ctx)

            case .transcript(let url, let forceSTT):
                let ctx = try await analyzeVideo(
                    url: url,
                    includeComments: false,
                    maxComments: nil,
                    transcribe: true,
                    forceSTT: forceSTT,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig,
                    sttConfig: sttConfig
                )
                return Self.formatTranscriptOnly(ctx)

            case .channel(let target, let platformHint, let limit):
                let channel = try await fetchChannel(
                    target: target,
                    platformHint: platformHint,
                    limit: limit,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig
                )
                return Self.formatChannelInfo(channel)

            case .exportAudio(let url, let format):
                let result = try await exportAudio(
                    url: url,
                    formatOverride: format,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig
                )
                return Self.formatFileExport(result, kind: "Audio")

            case .downloadVideo(let url, let quality):
                let result = try await downloadVideo(
                    url: url,
                    qualityOverride: quality,
                    youtubeConfig: youtubeConfig,
                    tiktokConfig: tiktokConfig,
                    instagramConfig: instagramConfig,
                    twitterConfig: twitterConfig,
                    threadsConfig: threadsConfig
                )
                return Self.formatFileExport(result, kind: "Video")

            case .transcribeFile(let path):
                let stt = try await transcribeLocalFile(at: path, sttConfig: sttConfig)
                let fileName = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath).lastPathComponent
                let durationStr = stt.durationSeconds > 0 ? Self.formatDuration(stt.durationSeconds) : "unknown"
                let text = stt.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return """
                [Local Media Transcript] \(fileName)
                Path: \(NSString(string: path).expandingTildeInPath)
                Model: \(stt.modelID) (offline Local Voice STT)
                Duration: \(durationStr) · Processed in \(String(format: "%.1fs", stt.processingSeconds))

                \(text.isEmpty ? "(No speech detected)" : text)
                """
            }
        } catch {
            return "Media plugin error: \(error.localizedDescription)"
        }
    }

    // MARK: - System Prompt Injection

    public static func buildPromptSection(
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig = InstagramPluginConfig(),
        twitterConfig: TwitterPluginConfig = TwitterPluginConfig(),
        threadsConfig: ThreadsPluginConfig = ThreadsPluginConfig()
    ) -> String {
        var enabledPlatforms: [String] = []
        if youtubeConfig.enabled && youtubeConfig.injectContextIntoAgent {
            enabledPlatforms.append("YouTube")
        }
        if tiktokConfig.enabled && tiktokConfig.injectContextIntoAgent {
            enabledPlatforms.append("TikTok")
        }
        if instagramConfig.enabled && instagramConfig.injectContextIntoAgent {
            enabledPlatforms.append("Instagram Reels, photo posts and carousels")
        }
        if twitterConfig.enabled && twitterConfig.injectContextIntoAgent {
            enabledPlatforms.append("X (Twitter)")
        }
        if threadsConfig.enabled && threadsConfig.injectContextIntoAgent {
            enabledPlatforms.append("Threads")
        }
        guard !enabledPlatforms.isEmpty else { return "" }

        let platformList = enabledPlatforms.joined(separator: ", ")
        let lines: [String] = [
            "You HAVE access to the Social Media Intelligence plugin(s) for: \(platformList).",
            "When the user shares a link from \(platformList) or asks about a video, Reel, post, thread, quoted post, comments/replies, transcript, creator profile, audio export, or saving media, output ONLY the block:",
            "[[MEDIA_QUERY]]",
            "<action> | <url_or_handle> [| <option>]",
            "[[/MEDIA_QUERY]]",
            "Supported actions:",
            "- `analyze | <url>` — full context: post text or description, creator/channel info, quoted post, media attachments/polls, captions or local STT audio transcript, and top comments/replies.",
            "- `info | <url>` — fast metadata, post body, stats, chapters, and creator info.",
            "- `comments | <url> [| <limit>]` — extract top comments or thread replies with authors and like counts.",
            "- `transcript | <url> [| stt]` — extract captions or force local STT speech-to-text transcription (for videos and Reels).",
            "- `channel | <channel_url_or_@handle> [| youtube|tiktok|instagram|twitter|threads|<limit>]` — inspect a creator's channel/profile and recent videos.",
            "- `export_audio | <url> [| m4a|mp3|wav]` — export audio track to disk.",
            "- `download_video | <url> [| 1080p|720p|480p|best]` — save the video/Reel file to disk when requested.",
            "- `transcribe_file | <local_audio_or_video_path>` — transcribe any local audio/video file on Mac offline via Local Voice STT.",
            "After receiving [MEDIA_RESULT], synthesize a clear, accurate response using the post text, transcript, quoted context, attachments, creator info, and comments/replies."
        ]
        return lines.joined(separator: "\n")
    }

    // MARK: - Channel Resolution & JSON Parsers (Public for Unit Testing)

    public static func resolveChannelURL(
        target rawTarget: String,
        platformHint: SocialMediaPlatform?
    ) throws -> (platform: SocialMediaPlatform, url: String) {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialMediaPluginError.unsupportedURL(rawTarget)
        }

        if let detected = SocialMediaPlatform.detect(from: trimmed) {
            if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
                return (detected, trimmed)
            }
            // Strip explicit prefix like `yt:@mkbhd`, `tt:@creator`, `ig:@user`, `x:@handle`, `th:@user`
            let stripped = trimmed
                .replacingOccurrences(
                    of: #"^(youtube|yt|tiktok|tt|instagram|ig|reels|reel|twitter|x|threads|th):"#,
                    with: "",
                    options: [.regularExpression, .caseInsensitive]
                )
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (detected, buildProfileURL(platform: detected, rawHandle: stripped))
        }

        guard let hint = platformHint else {
            throw SocialMediaPluginError.unsupportedURL(rawTarget)
        }
        return (hint, buildProfileURL(platform: hint, rawHandle: trimmed))
    }

    private static func buildProfileURL(platform: SocialMediaPlatform, rawHandle: String) -> String {
        let bare = rawHandle.hasPrefix("@") ? String(rawHandle.dropFirst()) : rawHandle
        let atHandle = "@\(bare)"
        switch platform {
        case .youtube:
            return "https://www.youtube.com/\(atHandle)/videos"
        case .tiktok:
            return "https://www.tiktok.com/\(atHandle)"
        case .instagram:
            return "https://www.instagram.com/\(bare)/reels/"
        case .twitter:
            return "https://x.com/\(bare)"
        case .threads:
            return "https://www.threads.net/\(atHandle)"
        }
    }

    public static func parseYtdlpVideoJSON(
        _ data: Data,
        platform: SocialMediaPlatform,
        maxComments: Int = 30
    ) throws -> MediaVideoContext {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SocialMediaPluginError.invalidJSONOutput("Root JSON is not an object.")
        }

        let id = stringValue(root["id"]) ?? UUID().uuidString
        let url = stringValue(root["webpage_url"]) ?? stringValue(root["original_url"]) ?? ""
        let title = stringValue(root["title"]) ?? stringValue(root["fulltitle"]) ?? "Untitled \(platform.displayName) Video"
        let description = stringValue(root["description"]) ?? ""
        let uploadDate = formatUploadDate(stringValue(root["upload_date"]))
        let duration = doubleValue(root["duration"])
        let viewCount = intValue(root["view_count"])
        let likeCount = intValue(root["like_count"])
        let commentCount = intValue(root["comment_count"])
        let language = stringValue(root["language"])
        let tags = (root["tags"] as? [Any])?.compactMap { stringValue($0) } ?? []

        // Chapters (YouTube)
        var chapters: [MediaChapter] = []
        if let rawChapters = root["chapters"] as? [[String: Any]] {
            for ch in rawChapters {
                if let chTitle = stringValue(ch["title"]), let start = doubleValue(ch["start_time"]) {
                    chapters.append(MediaChapter(
                        title: chTitle,
                        startSeconds: start,
                        endSeconds: doubleValue(ch["end_time"])
                    ))
                }
            }
        }

        // Channel / Creator info
        let channelName = stringValue(root["channel"]) ?? stringValue(root["uploader"]) ?? stringValue(root["creator"])
        let channelHandle = stringValue(root["uploader_id"]) ?? stringValue(root["channel_handle"])
        let channelURL = stringValue(root["channel_url"]) ?? stringValue(root["uploader_url"])
        let channelID = stringValue(root["channel_id"])
        let followerCount = intValue(root["channel_follower_count"])
        let isVerified = root["channel_is_verified"] as? Bool

        let channel: MediaChannelInfo? = channelName.map {
            MediaChannelInfo(
                platform: platform,
                id: channelID,
                name: $0,
                handle: channelHandle,
                url: channelURL,
                followerCount: followerCount,
                isVerified: isVerified
            )
        }

        // Comments
        var parsedComments: [MediaComment] = []
        if let rawComments = root["comments"] as? [[String: Any]] {
            for item in rawComments {
                guard let text = stringValue(item["text"]), !text.isEmpty else { continue }
                let cid = stringValue(item["id"]) ?? UUID().uuidString
                let author = stringValue(item["author"]) ?? "Anonymous"
                let authorHandle = stringValue(item["author_id"])
                let likes = intValue(item["like_count"])
                let ts = intValue(item["timestamp"])
                let isPinned = (item["is_pinned"] as? Bool) ?? false
                let isFavorited = (item["is_favorited"] as? Bool) ?? false
                let parent = stringValue(item["parent"])
                parsedComments.append(MediaComment(
                    id: cid,
                    author: author,
                    authorHandle: authorHandle,
                    text: text,
                    likeCount: likes,
                    timestamp: ts,
                    isPinned: isPinned,
                    isFavorited: isFavorited,
                    parentID: (parent == nil || parent == "root") ? nil : parent
                ))
            }
        }

        // Sort pinned first, then by like count descending, and cap to maxComments
        parsedComments.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return (lhs.likeCount ?? 0) > (rhs.likeCount ?? 0)
        }
        if parsedComments.count > maxComments {
            parsedComments = Array(parsedComments.prefix(maxComments))
        }

        let postKind: MediaPostKind
        if platform == .instagram && (url.lowercased().contains("/reel/") || url.lowercased().contains("/reels/")) {
            postKind = .reel
        } else {
            postKind = .video
        }

        return MediaVideoContext(
            id: id,
            platform: platform,
            postKind: postKind,
            url: url,
            title: title,
            description: description,
            uploadDate: uploadDate,
            durationSeconds: duration,
            viewCount: viewCount,
            likeCount: likeCount,
            commentCount: commentCount,
            language: language,
            tags: tags,
            chapters: chapters,
            channel: channel,
            comments: parsedComments
        )
    }

    public static func parseYtdlpChannelJSON(
        _ data: Data,
        platform: SocialMediaPlatform,
        fallbackURL: String
    ) throws -> MediaChannelInfo {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SocialMediaPluginError.invalidJSONOutput("Channel JSON is not an object.")
        }

        let name = stringValue(root["channel"])
            ?? stringValue(root["uploader"])
            ?? stringValue(root["title"])
            ?? "Unknown \(platform.displayName) Channel"
        let id = stringValue(root["channel_id"]) ?? stringValue(root["id"])
        let handle = stringValue(root["uploader_id"]) ?? stringValue(root["channel_handle"])
        let url = stringValue(root["channel_url"]) ?? stringValue(root["webpage_url"]) ?? fallbackURL
        let description = stringValue(root["description"])
        let followers = intValue(root["channel_follower_count"])
        let verified = root["channel_is_verified"] as? Bool

        var videos: [MediaChannelVideoSummary] = []
        if let entries = root["entries"] as? [[String: Any]] {
            for entry in entries {
                let vid = stringValue(entry["id"]) ?? UUID().uuidString
                let vTitle = stringValue(entry["title"]) ?? "Untitled"
                let vURL = stringValue(entry["url"])
                    ?? stringValue(entry["webpage_url"])
                    ?? (platform == .youtube ? "https://www.youtube.com/watch?v=\(vid)" : fallbackURL)
                videos.append(MediaChannelVideoSummary(
                    id: vid,
                    title: vTitle,
                    url: vURL,
                    durationSeconds: doubleValue(entry["duration"]),
                    viewCount: intValue(entry["view_count"]),
                    uploadDate: formatUploadDate(stringValue(entry["upload_date"]))
                ))
            }
        }

        return MediaChannelInfo(
            platform: platform,
            id: id,
            name: name,
            handle: handle,
            url: url,
            description: description,
            followerCount: followers,
            isVerified: verified,
            recentVideos: videos
        )
    }

    /// Strips WebVTT / SRT headers, timestamps, cue tags, and consecutive duplicate rolling lines.
    public static func cleanWebVTT(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        var cleaned: [String] = []
        var lastLine = ""

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed == "WEBVTT" || trimmed.hasPrefix("Kind:") || trimmed.hasPrefix("Language:") || trimmed.hasPrefix("NOTE") {
                continue
            }
            if trimmed.contains("-->") { continue }
            if Int(trimmed) != nil { continue }

            // Strip inline HTML/VTT tags like <00:00:01.200><c>word</c>
            let noTags = trimmed.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            let decoded = noTags
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !decoded.isEmpty else { continue }
            if decoded == lastLine { continue }
            cleaned.append(decoded)
            lastLine = decoded
        }

        return cleaned.joined(separator: " ")
    }

    // MARK: - Human & Agent Formatters

    public static func formatVideoContext(_ ctx: MediaVideoContext) -> String {
        var lines: [String] = [
            "[\(ctx.platform.displayName)] \(ctx.title)",
            "URL: \(ctx.url)"
        ]

        if let ch = ctx.channel {
            var chParts: [String] = [ch.name]
            if let handle = ch.handle, !handle.isEmpty { chParts.append("(\(handle))") }
            if let followers = ch.followerCount { chParts.append("· \(formatCount(followers)) followers") }
            lines.append("Channel: \(chParts.joined(separator: " "))")
            if let chURL = ch.url, !chURL.isEmpty {
                lines.append("Channel URL: \(chURL)")
            }
        }

        var metaParts: [String] = []
        if ctx.postKind != .video { metaParts.append("Type: \(ctx.postKind.displayName)") }
        if let date = ctx.uploadDate { metaParts.append("Posted: \(date)") }
        if let dur = ctx.durationSeconds { metaParts.append("Duration: \(formatDuration(dur))") }
        if let views = ctx.viewCount { metaParts.append("Views: \(formatCount(views))") }
        if let likes = ctx.likeCount { metaParts.append("Likes: \(formatCount(likes))") }
        if let reposts = ctx.repostCount { metaParts.append("Reposts: \(formatCount(reposts))") }
        if let cc = ctx.commentCount { metaParts.append("Comments/Replies: \(formatCount(cc))") }
        if let bookmarks = ctx.bookmarkCount { metaParts.append("Bookmarks: \(formatCount(bookmarks))") }
        if !metaParts.isEmpty {
            lines.append(metaParts.joined(separator: " · "))
        }

        if !ctx.tags.isEmpty {
            lines.append("Tags: \(ctx.tags.prefix(12).joined(separator: ", "))")
        }

        if !ctx.description.isEmpty {
            lines.append("")
            let bodyLabel = (ctx.platform == .twitter || ctx.platform == .threads) ? "Post Content:" : "Description:"
            lines.append(bodyLabel)
            lines.append(String(ctx.description.prefix(2400)))
        }

        if let quoted = ctx.quotedPost {
            lines.append("")
            let qHeader = quoted.authorHandle.map { "\(quoted.author) (\($0))" } ?? quoted.author
            lines.append("Quoted Post (\(qHeader)):")
            lines.append(String(quoted.text.prefix(800)))
            if let qURL = quoted.url, !qURL.isEmpty {
                lines.append("Quoted URL: \(qURL)")
            }
        }

        if !ctx.mediaAttachments.isEmpty {
            lines.append("")
            lines.append("Attachments (\(ctx.mediaAttachments.count)):")
            let isPost = ctx.platform == .instagram && ctx.postKind == .post
            let selected = isPost ? SocialPostExtractors.instagramSlide(ctx.url) : nil
            for (offset, item) in ctx.mediaAttachments.prefix(isPost ? 20 : 8).enumerated() {
                var detailParts: [String] = []
                if isPost { detailParts.append("Slide \(offset + 1)\(selected == offset + 1 ? " (selected)" : ""):") }
                detailParts.append(item.kind.capitalized)
                if let dur = item.durationSeconds {
                    detailParts.append("(\(formatDuration(dur)))")
                }
                if let desc = item.description, !desc.isEmpty {
                    detailParts.append("— \(desc.prefix(220))")
                } else if !isPost, let url = item.url, !url.isEmpty {
                    detailParts.append("— \(url)")
                }
                lines.append("- \(detailParts.joined(separator: " "))")
            }
        }

        if !ctx.chapters.isEmpty {
            lines.append("")
            lines.append("Chapters (\(ctx.chapters.count)):")
            for ch in ctx.chapters.prefix(15) {
                lines.append("- \(formatDuration(ch.startSeconds)) \(ch.title)")
            }
        }

        if let transcript = ctx.transcript, !transcript.isEmpty {
            lines.append("")
            lines.append("Transcript (\(ctx.transcriptSource.displayName)):")
            lines.append(String(transcript.prefix(4500)))
        }

        if !ctx.comments.isEmpty {
            lines.append("")
            lines.append("Top Comments (\(ctx.comments.count)):")
            for comment in ctx.comments.prefix(20) {
                let likes = comment.likeCount.map { " [♥ \($0)]" } ?? ""
                let pinned = comment.isPinned ? " [PINNED]" : ""
                let body = comment.text.replacingOccurrences(of: "\n", with: " ")
                lines.append("- \(comment.author)\(pinned)\(likes): \(body.prefix(240))")
            }
        }

        if !ctx.warnings.isEmpty {
            lines.append("")
            lines.append("Notes:")
            for w in ctx.warnings {
                lines.append("- \(w)")
            }
        }

        return lines.joined(separator: "\n")
    }

    public static func formatCommentsOnly(_ ctx: MediaVideoContext) -> String {
        var lines: [String] = [
            "[\(ctx.platform.displayName) Comments] \(ctx.title)",
            "Fetched \(ctx.comments.count) top comments:"
        ]
        if ctx.comments.isEmpty {
            lines.append("No comments were returned (comments may be disabled or require browser cookies).")
        } else {
            for comment in ctx.comments {
                let likes = comment.likeCount.map { " [♥ \($0)]" } ?? ""
                let pinned = comment.isPinned ? " [PINNED]" : ""
                let body = comment.text.replacingOccurrences(of: "\n", with: " ")
                lines.append("• \(comment.author)\(pinned)\(likes): \(body.prefix(300))")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatTranscriptOnly(_ ctx: MediaVideoContext) -> String {
        var lines: [String] = [
            "[\(ctx.platform.displayName) Transcript] \(ctx.title)",
            "Source: \(ctx.transcriptSource.displayName)"
        ]
        if let transcript = ctx.transcript, !transcript.isEmpty {
            lines.append("")
            lines.append(transcript)
        } else {
            lines.append("No transcript available.")
            for w in ctx.warnings {
                lines.append("- \(w)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatChannelInfo(_ ch: MediaChannelInfo) -> String {
        var lines: [String] = [
            "[\(ch.platform.displayName) Channel] \(ch.name)"
        ]
        if let handle = ch.handle, !handle.isEmpty { lines.append("Handle: \(handle)") }
        if let url = ch.url, !url.isEmpty { lines.append("URL: \(url)") }
        if let followers = ch.followerCount { lines.append("Followers / Subscribers: \(formatCount(followers))") }
        if let desc = ch.description, !desc.isEmpty {
            lines.append("")
            lines.append("Bio / Description:")
            lines.append(String(desc.prefix(800)))
        }
        if !ch.recentVideos.isEmpty {
            lines.append("")
            lines.append("Recent Videos (\(ch.recentVideos.count)):")
            for v in ch.recentVideos {
                var meta: [String] = []
                if let dur = v.durationSeconds { meta.append(formatDuration(dur)) }
                if let views = v.viewCount { meta.append("\(formatCount(views)) views") }
                let metaStr = meta.isEmpty ? "" : " (\(meta.joined(separator: " · ")))"
                lines.append("• \(v.title)\(metaStr) — \(v.url)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatFileExport(_ result: MediaFileExportResult, kind: String) -> String {
        let sizeMB = Double(result.fileSizeBytes) / (1024 * 1024)
        return """
        [\(result.platform.displayName) \(kind) Saved]
        Title: \(result.title)
        Format: \(result.formatDescription)
        Size: \(String(format: "%.2f MB", sizeMB))
        Path: \(result.filePath)
        """
    }

    /// Formats a media analysis as a structured Markdown note for the Obsidian Vault.
    public static func formatMarkdownForVault(_ ctx: MediaVideoContext) -> String {
        var lines: [String] = [
            "Source: \(ctx.url)",
            "Platform: \(ctx.platform.displayName)"
        ]
        if let ch = ctx.channel {
            lines.append("Creator: [[\(ch.name)]]\(ch.url.map { " (\($0))" } ?? "")")
        }
        if let dur = ctx.durationSeconds {
            lines.append("Duration: \(formatDuration(dur))")
        }
        lines.append("")
        if !ctx.description.isEmpty {
            let heading = (ctx.platform == .twitter || ctx.platform == .threads) ? "## Post Content" : "## Description"
            lines.append(heading)
            lines.append(ctx.description)
            lines.append("")
        }
        if let quoted = ctx.quotedPost {
            let qHeader = quoted.authorHandle.map { "\(quoted.author) (\($0))" } ?? quoted.author
            lines.append("## Quoted Post — \(qHeader)")
            lines.append("> \(quoted.text.replacingOccurrences(of: "\n", with: "\n> "))")
            lines.append("")
        }
        if !ctx.mediaAttachments.isEmpty {
            lines.append("## Attachments")
            for item in ctx.mediaAttachments {
                let desc = item.description.map { " — \($0)" } ?? ""
                let url = item.url.map { " (\($0))" } ?? ""
                lines.append("- **\(item.kind.capitalized)**\(desc)\(url)")
            }
            lines.append("")
        }
        if let transcript = ctx.transcript, !transcript.isEmpty {
            lines.append("## Transcript (\(ctx.transcriptSource.displayName))")
            lines.append(transcript)
            lines.append("")
        }
        if !ctx.comments.isEmpty {
            lines.append("## Top Comments")
            for comment in ctx.comments.prefix(15) {
                let likes = comment.likeCount.map { " (\($0) likes)" } ?? ""
                lines.append("- **\(comment.author)**\(likes): \(comment.text.replacingOccurrences(of: "\n", with: " "))")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private Helpers

    private func ensureEnabled(
        platform: SocialMediaPlatform,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig,
        twitterConfig: TwitterPluginConfig,
        threadsConfig: ThreadsPluginConfig
    ) throws {
        switch platform {
        case .youtube:
            guard youtubeConfig.enabled else { throw SocialMediaPluginError.pluginDisabled(.youtube) }
        case .tiktok:
            guard tiktokConfig.enabled else { throw SocialMediaPluginError.pluginDisabled(.tiktok) }
        case .instagram:
            guard instagramConfig.enabled else { throw SocialMediaPluginError.pluginDisabled(.instagram) }
        case .twitter:
            guard twitterConfig.enabled else { throw SocialMediaPluginError.pluginDisabled(.twitter) }
        case .threads:
            guard threadsConfig.enabled else { throw SocialMediaPluginError.pluginDisabled(.threads) }
        }
    }

    private func browserCookies(
        for platform: SocialMediaPlatform,
        youtubeConfig: YouTubePluginConfig,
        tiktokConfig: TikTokPluginConfig,
        instagramConfig: InstagramPluginConfig,
        twitterConfig: TwitterPluginConfig,
        threadsConfig: ThreadsPluginConfig
    ) -> BrowserCookiesSource {
        switch platform {
        case .youtube: youtubeConfig.browserCookiesSource
        case .tiktok: tiktokConfig.browserCookiesSource
        case .instagram: instagramConfig.browserCookiesSource
        case .twitter: twitterConfig.browserCookiesSource
        case .threads: threadsConfig.browserCookiesSource
        }
    }

    private func normalizeMediaURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed
        }
        let lower = trimmed.lowercased()
        let knownDomains = [
            "youtube.com", "youtu.be",
            "tiktok.com",
            "instagram.com", "instagr.am",
            "twitter.com", "x.com", "fxtwitter.com", "vxtwitter.com", "fixupx.com",
            "threads.net", "threads.com"
        ]
        if knownDomains.contains(where: { lower.contains($0) }) {
            return "https://\(trimmed)"
        }
        return trimmed
    }

    private func appendCookieArgs(_ source: BrowserCookiesSource, to args: inout [String]) {
        guard source != .none else { return }
        args.append(contentsOf: ["--cookies-from-browser", source.rawValue])
    }

    private func extractSubtitles(
        url: String,
        languages: [String],
        cookies: BrowserCookiesSource,
        ytdlpPath: String,
        ffmpegPath: String?
    ) async throws -> (text: String, isAuto: Bool)? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("openbot-subs-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let langList = languages.isEmpty ? "en,ru" : languages.joined(separator: ",")
        let outTemplate = tempDir.appendingPathComponent("sub.%(ext)s").path

        // First try manual subtitles, then auto subtitles
        for (isAuto, flag) in [(false, "--write-subs"), (true, "--write-auto-subs")] {
            var args: [String] = [
                "--skip-download",
                "--no-playlist",
                "--no-warnings",
                flag,
                "--sub-langs", langList,
                "--sub-format", "vtt/srt/best",
                "-o", outTemplate
            ]
            appendCookieArgs(cookies, to: &args)
            args.append(url)

            _ = try? await runProcess(
                executable: ytdlpPath,
                arguments: args,
                extraPathDirs: ffmpegPath.map { [URL(fileURLWithPath: $0).deletingLastPathComponent().path] } ?? []
            )

            let files = (try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)) ?? []
            if let subFile = files.first(where: { $0.pathExtension.lowercased() == "vtt" || $0.pathExtension.lowercased() == "srt" }),
               let raw = try? String(contentsOf: subFile, encoding: .utf8) {
                let cleaned = Self.cleanWebVTT(raw)
                if !cleaned.isEmpty {
                    return (cleaned, isAuto)
                }
            }
        }
        return nil
    }

    private func exportTempAudioForSTT(
        url: String,
        cookies: BrowserCookiesSource,
        ytdlpPath: String,
        ffmpegPath: String
    ) async throws -> URL {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("openbot-stt-audio-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let outTemplate = tempDir.appendingPathComponent("audio.%(ext)s").path
        var args: [String] = [
            "-x",
            "--audio-format", "m4a",
            "--audio-quality", "5",
            "--no-playlist",
            "--no-warnings",
            "-o", outTemplate,
            "--print", "after_move:OPENBOT_FILE:%(filepath)s"
        ]
        appendCookieArgs(cookies, to: &args)
        args.append(url)

        let output = try await runProcess(
            executable: ytdlpPath,
            arguments: args,
            extraPathDirs: [URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent().path]
        )

        if let filePath = parsePrintedTitleAndFile(from: output).filePath,
           fm.fileExists(atPath: filePath) {
            return URL(fileURLWithPath: filePath)
        }

        let files = (try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)) ?? []
        if let first = files.first {
            return first
        }
        throw SocialMediaPluginError.fileNotProduced("temporary audio for STT")
    }

    /// Extracts audio from a direct video URL (e.g. from X/Twitter or Threads video attachments)
    /// using ffmpeg so LocalVoiceSTTPlugin can transcribe spoken content without requiring yt-dlp.
    private func extractAudioFromDirectURLForSTT(
        videoURL: String,
        ffmpegPath: String
    ) async throws -> URL {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("openbot-direct-stt-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let outFile = tempDir.appendingPathComponent("audio.m4a")
        _ = try await runProcess(
            executable: ffmpegPath,
            arguments: [
                "-y",
                "-i", videoURL,
                "-vn",
                "-acodec", "aac",
                "-b:a", "96k",
                outFile.path
            ]
        )
        guard fm.fileExists(atPath: outFile.path) else {
            throw SocialMediaPluginError.fileNotProduced("direct audio for STT")
        }
        return outFile
    }

    private func extractJSONPayload(from rawOutput: String) throws -> Data {
        if let start = rawOutput.firstIndex(of: "{"),
           let end = rawOutput.lastIndex(of: "}"),
           start <= end {
            let slice = String(rawOutput[start...end])
            if let data = slice.data(using: .utf8) {
                return data
            }
        }
        throw SocialMediaPluginError.invalidJSONOutput(rawOutput)
    }

    private func parsePrintedTitleAndFile(from output: String) -> (title: String?, filePath: String?) {
        var title: String?
        var filePath: String?
        for line in output.components(separatedBy: .newlines) {
            if line.hasPrefix("OPENBOT_TITLE:") {
                title = String(line.dropFirst("OPENBOT_TITLE:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line.hasPrefix("OPENBOT_FILE:") {
                filePath = String(line.dropFirst("OPENBOT_FILE:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (title, filePath)
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func formatUploadDate(_ yyyymmdd: String?) -> String? {
        guard let raw = yyyymmdd, raw.count == 8 else { return yyyymmdd }
        let y = raw.prefix(4)
        let m = raw.dropFirst(4).prefix(2)
        let d = raw.suffix(2)
        return "\(y)-\(m)-\(d)"
    }

    private static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private static func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    // MARK: - Process Runner

    private func findExecutable(named name: String, extraCandidates: [String]) -> String? {
        let fm = FileManager.default
        for path in extraCandidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let full = String(dir) + "/" + name
                if fm.isExecutableFile(atPath: full) {
                    return full
                }
            }
        }
        return nil
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        extraPathDirs: [String] = [],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                let basePath = env["PATH"] ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = (extraPathDirs + ["/opt/homebrew/bin", "/usr/local/bin", basePath]).joined(separator: ":")
                env["PYTHONUNBUFFERED"] = "1"
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                final class LockedBuffer: @unchecked Sendable {
                    private let lock = NSLock()
                    private var value = ""
                    func append(_ chunk: String) {
                        lock.lock()
                        value += chunk
                        lock.unlock()
                    }
                    func snapshot() -> String {
                        lock.lock()
                        defer { lock.unlock() }
                        return value
                    }
                }

                let buffer = LockedBuffer()
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                    buffer.append(chunk)
                    onOutput?(chunk)
                }

                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let tail = pipe.fileHandleForReading.readDataToEndOfFile()
                    if let tailStr = String(data: tail, encoding: .utf8), !tailStr.isEmpty {
                        buffer.append(tailStr)
                        onOutput?(tailStr)
                    }
                    let finalOutput = buffer.snapshot()
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: finalOutput)
                    } else {
                        continuation.resume(throwing: SocialMediaPluginError.processFailed(
                            exitCode: process.terminationStatus,
                            output: finalOutput
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
