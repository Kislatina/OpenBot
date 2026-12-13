import OpenBotCore
import SwiftUI

private enum MediaQuickAction: String, CaseIterable, Identifiable {
    case analyze = "analyze"
    case comments = "comments"
    case transcript = "transcript"
    case channel = "channel"
    case exportAudio = "export_audio"
    case downloadVideo = "download_video"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .analyze: "Full Context"
        case .comments: "Comments"
        case .transcript: "Transcript / STT"
        case .channel: "Channel / Profile"
        case .exportAudio: "Export Audio"
        case .downloadVideo: "Save Video"
        }
    }
}

struct SocialMediaView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    @State private var quickURLInput: String = ""
    @State private var quickAction: MediaQuickAction = .analyze

    var body: some View {
        @Bindable var bindableState = state

        OBPageContainer {
            OBPageHeader(
                title: "Social Media",
                subtitle: "YouTube, TikTok, Instagram Reels, photos and carousels, X (Twitter), and Threads understanding, STT transcripts, and export"
            ) {
                HStack(spacing: 10) {
                    OBStatusBadge(
                        text: headerStatusText,
                        color: headerStatusColor
                    )

                    Button {
                        state.refreshSocialMediaEnvironment()
                    } label: {
                        HStack(spacing: 5) {
                            OBIconView(icon: .refresh, size: 12.5)
                            Text("Refresh")
                        }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            if let message = state.socialMediaStatusMessage, !message.isEmpty {
                OBInlineNotice(
                    message: message,
                    tone: message.lowercased().contains("error") || message.lowercased().contains("failed") ? .warning : .info
                ) {
                    state.socialMediaStatusMessage = nil
                }
            }

            // MARK: - Media Extractor Runtime (yt-dlp + ffmpeg + Local STT)

            OBSection(
                "Extractor Runtime",
                footer: "Uses yt-dlp for YouTube, TikTok, and Instagram Reels, native HTTP/JSON extractors for Instagram photos, X (Twitter) and Threads posts, ffmpeg for audio export, and Local Voice STT (Parakeet v3 / MLX) for offline speech-to-text."
            ) {
                OBRow(
                    title: "yt-dlp Extractor",
                    subtitle: state.socialMediaEnv.ytdlpPath ?? "Not installed — install isolated runtime below or run `brew install yt-dlp`"
                ) {
                    HStack(spacing: 8) {
                        OBTag(
                            text: state.socialMediaEnv.isReady ? "Ready" : "Missing",
                            tint: state.socialMediaEnv.isReady ? OBColor.positive : OBColor.warning
                        )

                        Button {
                            Task { await state.installSocialMediaRuntime() }
                        } label: {
                            HStack(spacing: 6) {
                                if state.isInstallingSocialMediaRuntime {
                                    ProgressView().controlSize(.small)
                                }
                                Text(state.socialMediaEnv.venvYtdlpInstalled ? "Update yt-dlp" : "Install yt-dlp Runtime")
                            }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(state.isInstallingSocialMediaRuntime || !state.socialMediaEnv.canInstallRuntime)
                    }
                }

                OBDivider()

                OBRow(
                    title: "ffmpeg (Audio Export & Remux)",
                    subtitle: state.socialMediaEnv.ffmpegPath ?? "Not found — install with `brew install ffmpeg` for audio export"
                ) {
                    OBTag(
                        text: state.socialMediaEnv.ffmpegPath != nil ? "Ready" : "Missing",
                        tint: state.socialMediaEnv.ffmpegPath != nil ? OBColor.positive : OBColor.warning
                    )
                }

                OBDivider()

                OBRow(
                    title: "Local Voice STT (Offline Transcription)",
                    subtitle: state.sttEnvironment.isReadyToTranscribe
                        ? "Ready (\(state.sttEnvironment.activeModelID)) — automatic audio-to-text fallback active"
                        : "Optional: install Local Voice STT to transcribe TikToks, Reels, and video posts offline"
                ) {
                    OBTag(
                        text: state.sttEnvironment.isReadyToTranscribe ? "Ready" : "Not Installed",
                        tint: state.sttEnvironment.isReadyToTranscribe ? OBColor.positive : .secondary
                    )
                }

                if !state.socialMediaInstallLogs.isEmpty {
                    OBDivider()
                    ScrollView {
                        Text(state.socialMediaInstallLogs)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(12)
                    }
                    .frame(maxHeight: 120)
                    .background(OBColor.surfaceSubtle(scheme))
                }
            }

            // MARK: - YouTube Plugin

            OBSection(
                "YouTube Plugin",
                footer: "Telegram commands: `/yt <url>`, `/yt comments <url>`, `/yt transcript <url>`, `/yt channel @handle`, `/yt audio <url>`, `/yt save <url>`."
            ) {
                OBRow(
                    title: "Enable YouTube Integration",
                    subtitle: "Allow OpenBot to inspect videos, descriptions, chapters, comments, channels, and transcripts"
                ) {
                    Toggle("Enable YouTube Integration", isOn: $bindableState.config.youtubePlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe via Local STT",
                    subtitle: "When YouTube captions are unavailable, export audio and transcribe offline"
                ) {
                    Toggle("Auto-Transcribe via Local STT", isOn: $bindableState.config.youtubePlugin.autoTranscribeWhenNoSubtitles)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Fetch Top Comments by Default",
                    subtitle: "Include up to \(state.config.youtubePlugin.maxComments) top comments in full video context"
                ) {
                    HStack(spacing: 12) {
                        Stepper(
                            "\(state.config.youtubePlugin.maxComments)",
                            value: $bindableState.config.youtubePlugin.maxComments,
                            in: 5...100,
                            step: 5
                        )
                        .frame(width: 96)

                        Toggle("Fetch Top Comments by Default", isOn: $bindableState.config.youtubePlugin.fetchCommentsByDefault)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Allow Video Saving & Audio Export",
                    subtitle: "Permit saving MP4 videos and exporting audio tracks when requested"
                ) {
                    HStack(spacing: 12) {
                        Toggle("Video", isOn: $bindableState.config.youtubePlugin.allowVideoDownloads)
                            .toggleStyle(.checkbox)
                        Toggle("Audio", isOn: $bindableState.config.youtubePlugin.allowAudioExport)
                            .toggleStyle(.checkbox)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Video Quality & Audio Format",
                    subtitle: "Default output formats for saved YouTube media"
                ) {
                    HStack(spacing: 8) {
                        OBDropdownPicker(label: "Video quality",
                            selection: $bindableState.config.youtubePlugin.maxVideoQuality,
                            options: MediaVideoQuality.allCases.map { OBDropdownOption(value: $0, title: $0.displayName) },
                            minWidth: 148,
                            maxWidth: 160
                        )

                        OBDropdownPicker(label: "Audio format",
                            selection: $bindableState.config.youtubePlugin.audioFormat,
                            options: MediaAudioFormat.allCases.map { OBDropdownOption(value: $0, title: $0.rawValue.uppercased()) },
                            minWidth: 82,
                            maxWidth: 92
                        )
                    }
                }

                OBDivider()

                OBRow(
                    title: "Browser Cookies (Optional)",
                    subtitle: "Use local browser session for age-restricted or member videos"
                ) {
                    OBDropdownPicker(label: "YouTube browser",
                        selection: $bindableState.config.youtubePlugin.browserCookiesSource,
                        options: BrowserCookiesSource.allCases.map { OBDropdownOption(value: $0, title: $0.displayName) },
                        minWidth: 180,
                        maxWidth: 210
                    )
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.youtubePlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .youtube)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            // MARK: - TikTok Plugin

            OBSection(
                "TikTok Plugin",
                footer: "Telegram commands: `/tt <url>`, `/tt comments <url>`, `/tt transcript <url>`, `/tt channel @username`, `/tt audio <url>`, `/tt save <url>`."
            ) {
                OBRow(
                    title: "Enable TikTok Integration",
                    subtitle: "Analyze TikTok clips, descriptions, creator profiles, comments, and spoken audio context"
                ) {
                    Toggle("Enable TikTok Integration", isOn: $bindableState.config.tiktokPlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe Spoken Audio (Local STT)",
                    subtitle: "Extract audio and convert speech to text locally for full TikTok understanding"
                ) {
                    Toggle("Auto-Transcribe Spoken Audio (Local STT)", isOn: $bindableState.config.tiktokPlugin.autoTranscribeAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Fetch Comments by Default",
                    subtitle: "Include up to \(state.config.tiktokPlugin.maxComments) comments in TikTok analysis"
                ) {
                    HStack(spacing: 12) {
                        Stepper(
                            "\(state.config.tiktokPlugin.maxComments)",
                            value: $bindableState.config.tiktokPlugin.maxComments,
                            in: 5...100,
                            step: 5
                        )
                        .frame(width: 96)

                        Toggle("Fetch Comments by Default", isOn: $bindableState.config.tiktokPlugin.fetchCommentsByDefault)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Allow Video Saving & Audio Export",
                    subtitle: "Permit saving TikTok MP4 clips and exporting audio tracks locally"
                ) {
                    HStack(spacing: 12) {
                        Toggle("Video", isOn: $bindableState.config.tiktokPlugin.allowVideoDownloads)
                            .toggleStyle(.checkbox)
                        Toggle("Audio", isOn: $bindableState.config.tiktokPlugin.allowAudioExport)
                            .toggleStyle(.checkbox)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Browser Cookies (Optional)",
                    subtitle: "Recommended if TikTok rate-limits comments or profile metadata"
                ) {
                    OBDropdownPicker(label: "TikTok browser",
                        selection: $bindableState.config.tiktokPlugin.browserCookiesSource,
                        options: BrowserCookiesSource.allCases.map { OBDropdownOption(value: $0, title: $0.displayName) },
                        minWidth: 180,
                        maxWidth: 210
                    )
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.tiktokPlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .tiktok)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            // MARK: - Instagram Plugin

            OBSection(
                "Instagram Plugin",
                footer: "Telegram commands: `/ig <url>`, `/reels <url>`, `/ig comments <url>`, `/ig transcript <url>`, `/ig channel @username`, `/ig audio <url>`, `/ig save <url>`."
            ) {
                OBRow(
                    title: "Enable Instagram Integration",
                    subtitle: "Analyze Reels, photos and carousel slides. Chat can send public post images to your vision model."
                ) {
                    Toggle("Enable Instagram Integration", isOn: $bindableState.config.instagramPlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe Spoken Audio (Local STT)",
                    subtitle: "Extract Reels audio and transcribe speech locally for full spoken understanding"
                ) {
                    Toggle("Auto-Transcribe Spoken Audio (Local STT)", isOn: $bindableState.config.instagramPlugin.autoTranscribeAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Fetch Comments by Default",
                    subtitle: "Include up to \(state.config.instagramPlugin.maxComments) comments in Reels analysis"
                ) {
                    HStack(spacing: 12) {
                        Stepper(
                            "\(state.config.instagramPlugin.maxComments)",
                            value: $bindableState.config.instagramPlugin.maxComments,
                            in: 5...100,
                            step: 5
                        )
                        .frame(width: 96)

                        Toggle("Fetch Comments by Default", isOn: $bindableState.config.instagramPlugin.fetchCommentsByDefault)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Allow Video Saving & Audio Export",
                    subtitle: "Permit saving Reels MP4 clips and exporting audio tracks locally"
                ) {
                    HStack(spacing: 12) {
                        Toggle("Video", isOn: $bindableState.config.instagramPlugin.allowVideoDownloads)
                            .toggleStyle(.checkbox)
                        Toggle("Audio", isOn: $bindableState.config.instagramPlugin.allowAudioExport)
                            .toggleStyle(.checkbox)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Browser Cookies (Recommended)",
                    subtitle: "Use local browser session for private, age-gated, or rate-limited Instagram Reels"
                ) {
                    OBDropdownPicker(label: "Instagram browser",
                        selection: $bindableState.config.instagramPlugin.browserCookiesSource,
                        options: BrowserCookiesSource.allCases.map { OBDropdownOption(value: $0, title: $0.displayName) },
                        minWidth: 180,
                        maxWidth: 210
                    )
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.instagramPlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .instagram)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            // MARK: - X (Twitter) Plugin

            OBSection(
                "X (Twitter) Plugin",
                footer: "Telegram commands: `/x <url>`, `/twitter <url>`, `/x transcript <url>`, `/x audio <url>`, `/x save <url>`. Works natively on text posts, X Articles, quoted tweets, polls, and photo alt text even without yt-dlp."
            ) {
                OBRow(
                    title: "Enable X (Twitter) Integration",
                    subtitle: "Read X / Twitter posts, articles, quoted tweets, polls, media alt text, and video speech"
                ) {
                    Toggle("Enable X (Twitter) Integration", isOn: $bindableState.config.twitterPlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe Video Posts (Local STT)",
                    subtitle: "When a post includes video, transcribe spoken audio locally via Local Voice STT"
                ) {
                    Toggle("Auto-Transcribe Video Posts (Local STT)", isOn: $bindableState.config.twitterPlugin.autoTranscribeVideoAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Allow Video Saving & Audio Export",
                    subtitle: "Permit saving X video posts and exporting audio tracks to disk"
                ) {
                    HStack(spacing: 12) {
                        Toggle("Video", isOn: $bindableState.config.twitterPlugin.allowVideoDownloads)
                            .toggleStyle(.checkbox)
                        Toggle("Audio", isOn: $bindableState.config.twitterPlugin.allowAudioExport)
                            .toggleStyle(.checkbox)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.twitterPlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .twitter)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            // MARK: - Threads Plugin

            OBSection(
                "Threads Plugin",
                footer: "Telegram commands: `/th <url>`, `/threads <url>`, `/th comments <url>`, `/th transcript <url>`, `/th save <url>`. Extracts post text, thread replies, quoted posts, and attached media natively."
            ) {
                OBRow(
                    title: "Enable Threads Integration",
                    subtitle: "Understand Meta Threads posts, thread continuations, replies, quoted posts, and video speech"
                ) {
                    Toggle("Enable Threads Integration", isOn: $bindableState.config.threadsPlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe Video Posts (Local STT)",
                    subtitle: "When a Threads post includes video, transcribe spoken audio locally"
                ) {
                    Toggle("Auto-Transcribe Video Posts (Local STT)", isOn: $bindableState.config.threadsPlugin.autoTranscribeVideoAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Include Thread Replies by Default",
                    subtitle: "Fetch up to \(state.config.threadsPlugin.maxReplies) replies and thread continuations"
                ) {
                    HStack(spacing: 12) {
                        Stepper(
                            "\(state.config.threadsPlugin.maxReplies)",
                            value: $bindableState.config.threadsPlugin.maxReplies,
                            in: 5...100,
                            step: 5
                        )
                        .frame(width: 96)

                        Toggle("Include Thread Replies by Default", isOn: $bindableState.config.threadsPlugin.fetchRepliesByDefault)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Allow Video Saving & Audio Export",
                    subtitle: "Permit saving Threads video clips and exporting audio tracks locally"
                ) {
                    HStack(spacing: 12) {
                        Toggle("Video", isOn: $bindableState.config.threadsPlugin.allowVideoDownloads)
                            .toggleStyle(.checkbox)
                        Toggle("Audio", isOn: $bindableState.config.threadsPlugin.allowAudioExport)
                            .toggleStyle(.checkbox)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.threadsPlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .threads)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            // MARK: - Live Inspector / Quick Test

            OBSection(
                "Quick Media Inspector",
                footer: "Paste any YouTube, TikTok, Instagram Reel, X (Twitter), or Threads URL (or handle like `yt:@mkbhd`, `ig:@user`, `x:@handle`, `th:@user`) to test extraction."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        TextField("YouTube, TikTok, Instagram Reel, X/Twitter, or Threads URL...", text: $quickURLInput)
                            .textFieldStyle(.roundedBorder)

                        OBDropdownPicker(label: "Media action",
                            selection: $quickAction,
                            options: MediaQuickAction.allCases.map { OBDropdownOption(value: $0, title: $0.label) },
                            minWidth: 148,
                            maxWidth: 165
                        )

                        Button {
                            let target = quickURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !target.isEmpty else { return }
                            Task {
                                await state.runSocialMediaQuery(rawQuery: "\(quickAction.rawValue) | \(target)")
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if state.isRunningSocialMediaQuery {
                                    ProgressView().controlSize(.small)
                                }
                                Text(state.isRunningSocialMediaQuery ? "Running..." : "Run")
                            }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(quickURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.isRunningSocialMediaQuery)
                    }

                    if !state.latestSocialMediaOutput.isEmpty {
                        ScrollView {
                            Text(state.latestSocialMediaOutput)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(12)
                        }
                        .frame(minHeight: 140, maxHeight: 320)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                        )
                    }
                }
                .padding(16)
            }
        }
    }

    private var enabledPlatformNames: [String] {
        var active: [String] = []
        if state.config.youtubePlugin.enabled { active.append("YouTube") }
        if state.config.tiktokPlugin.enabled { active.append("TikTok") }
        if state.config.instagramPlugin.enabled { active.append("Reels") }
        if state.config.twitterPlugin.enabled { active.append("X") }
        if state.config.threadsPlugin.enabled { active.append("Threads") }
        return active
    }

    private var needsYtdlp: Bool {
        state.config.youtubePlugin.enabled
            || state.config.tiktokPlugin.enabled
            || state.config.instagramPlugin.enabled
    }

    private var headerStatusText: String {
        let active = enabledPlatformNames
        if active.isEmpty { return "All Disabled" }
        if needsYtdlp && !state.socialMediaEnv.isReady { return "yt-dlp Missing" }
        if active.count <= 2 { return "\(active.joined(separator: " + ")) Active" }
        return "\(active.count) of 5 Platforms Active"
    }

    private var headerStatusColor: Color {
        if enabledPlatformNames.isEmpty { return .secondary }
        if needsYtdlp && !state.socialMediaEnv.isReady { return OBColor.warning }
        return OBColor.positive
    }
}
