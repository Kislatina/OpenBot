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
                title: "YouTube & TikTok",
                subtitle: SidebarSection.socialMedia.subtitle
            ) {
                HStack(spacing: 10) {
                    OBStatusBadge(
                        text: headerStatusText,
                        color: headerStatusColor
                    )

                    Button {
                        state.refreshSocialMediaEnvironment()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(OBButtonStyle(variant: .secondary, compact: true))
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
                footer: "Uses yt-dlp for metadata, comments, captions, channels, and downloads, ffmpeg for audio export, and Local Voice STT (Parakeet v3 / MLX) for offline speech-to-text when captions are unavailable."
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
                        .buttonStyle(OBButtonStyle(variant: .primary, compact: true))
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
                        : "Optional: install Local Voice STT to transcribe TikToks and uncaptioned YouTube videos offline"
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
                    Toggle("", isOn: $bindableState.config.youtubePlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe via Local STT",
                    subtitle: "When YouTube captions are unavailable, export audio and transcribe offline"
                ) {
                    Toggle("", isOn: $bindableState.config.youtubePlugin.autoTranscribeWhenNoSubtitles)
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

                        Toggle("", isOn: $bindableState.config.youtubePlugin.fetchCommentsByDefault)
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
                        Picker("Quality", selection: $bindableState.config.youtubePlugin.maxVideoQuality) {
                            ForEach(MediaVideoQuality.allCases) { q in
                                Text(q.displayName).tag(q)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 145)

                        Picker("Audio", selection: $bindableState.config.youtubePlugin.audioFormat) {
                            ForEach(MediaAudioFormat.allCases) { f in
                                Text(f.rawValue.uppercased()).tag(f)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 85)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Browser Cookies (Optional)",
                    subtitle: "Use local browser session for age-restricted or member videos"
                ) {
                    Picker("Cookies", selection: $bindableState.config.youtubePlugin.browserCookiesSource) {
                        ForEach(BrowserCookiesSource.allCases) { src in
                            Text(src.displayName).tag(src)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.youtubePlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .youtube)
                    }
                    .buttonStyle(OBButtonStyle(variant: .secondary, compact: true))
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
                    Toggle("", isOn: $bindableState.config.tiktokPlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Auto-Transcribe Spoken Audio (Local STT)",
                    subtitle: "Extract audio and convert speech to text locally for full TikTok understanding"
                ) {
                    Toggle("", isOn: $bindableState.config.tiktokPlugin.autoTranscribeAudio)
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

                        Toggle("", isOn: $bindableState.config.tiktokPlugin.fetchCommentsByDefault)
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
                    Picker("Cookies", selection: $bindableState.config.tiktokPlugin.browserCookiesSource) {
                        ForEach(BrowserCookiesSource.allCases) { src in
                            Text(src.displayName).tag(src)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                OBDivider()

                OBRow(
                    title: "Save Folder",
                    subtitle: state.config.tiktokPlugin.saveDirectoryPath
                ) {
                    Button("Reveal in Finder") {
                        state.openSocialMediaFolder(platform: .tiktok)
                    }
                    .buttonStyle(OBButtonStyle(variant: .secondary, compact: true))
                }
            }

            // MARK: - Live Inspector / Quick Test

            OBSection(
                "Quick Media Inspector",
                footer: "Paste any YouTube or TikTok video URL or channel handle (e.g. `yt:@mkbhd` or `https://www.tiktok.com/@creator`) to test extraction."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        TextField("https://www.youtube.com/watch?v=... or https://www.tiktok.com/...", text: $quickURLInput)
                            .textFieldStyle(.roundedBorder)

                        Picker("Action", selection: $quickAction) {
                            ForEach(MediaQuickAction.allCases) { act in
                                Text(act.label).tag(act)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 145)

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
                        .buttonStyle(OBButtonStyle(variant: .primary, compact: true))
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

    private var headerStatusText: String {
        let yt = state.config.youtubePlugin.enabled
        let tt = state.config.tiktokPlugin.enabled
        if !yt && !tt { return "Both Disabled" }
        if !state.socialMediaEnv.isReady { return "yt-dlp Missing" }
        if yt && tt { return "YouTube + TikTok Active" }
        return yt ? "YouTube Active" : "TikTok Active"
    }

    private var headerStatusColor: Color {
        let anyEnabled = state.config.youtubePlugin.enabled || state.config.tiktokPlugin.enabled
        if !anyEnabled { return .secondary }
        return state.socialMediaEnv.isReady ? OBColor.positive : OBColor.warning
    }
}
