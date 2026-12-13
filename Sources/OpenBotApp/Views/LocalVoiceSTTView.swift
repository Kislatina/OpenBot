import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

struct LocalVoiceSTTView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @State private var isImporterPresented: Bool = false

    var body: some View {
        OBPageContainer(pageID: state.settingsPane) {
            OBPageHeader(
                title: "Transcription",
                subtitle: SidebarSection.localVoice.subtitle,
                icon: "waveform"
            ) {
                OBStatusBadge(
                    text: state.sttEnvironment.isReadyToTranscribe
                        ? "\(state.config.localVoiceSTTPlugin.primaryEngine.shortName) Ready"
                        : "Setup Required",
                    color: state.sttEnvironment.isReadyToTranscribe ? OBColor.positive : OBColor.warning
                )
            }

            switch state.settingsPane {
            case .tinyASR: tinyASRSection
            case .parakeet: parakeetFallbackSection
            case .audio: audioTestSection
            default:
                engineSection
                pipelineSection
            }

            if !state.sttInstallLogs.isEmpty {
                OBSection("Installation Log") {
                    OBConsoleBox(
                        title: "MLX Environment Setup",
                        text: state.sttInstallLogs,
                        minHeight: 90,
                        maxHeight: 180
                    )
                    .padding(16)
                }
            }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [
                .audio,
                .mpeg4Audio,
                .wav,
                .mp3,
                UTType(filenameExtension: "ogg") ?? .audio,
                UTType(filenameExtension: "opus") ?? .audio
            ],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                Task {
                    defer {
                        if accessed { url.stopAccessingSecurityScopedResource() }
                    }
                    await state.transcribeLocalAudioFile(url: url)
                }
            }
        }
        .task(id: state.config.localVoiceSTTPlugin) { await state.inspectSTTForDisplay() }
    }

    // MARK: - Engine & Environment

    private var engineSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Offline Speech Engine",
            footer: "TinyASR (Rust, ~32 MiB) is the fast default engine. When Parakeet MLX fallback is installed, OpenBot can automatically or agent-intelligently re-transcribe unclear speech with Parakeet."
        ) {
            OBRow(
                title: "Enable Local Voice Processing",
                subtitle: "Run speech-to-text completely offline on this Mac"
            ) {
                Toggle("Enable local voice processing", isOn: $bindable.config.localVoiceSTTPlugin.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.localVoiceSTTPlugin.enabled) { _, _ in
                        state.savePreference(\.localVoiceSTTPlugin.enabled)
                    }
            }

            OBDivider()

            OBRow(
                title: "Default STT Engine",
                subtitle: "Switch anytime from Telegram with /voice stt tinyasr|parakeet|whisper"
            ) {
                Picker("Default STT Engine", selection: $bindable.config.localVoiceSTTPlugin.primaryEngine) {
                    ForEach(LocalSTTEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
                .onChange(of: state.config.localVoiceSTTPlugin.primaryEngine) { _, _ in
                    state.savePreference(\.localVoiceSTTPlugin.primaryEngine)
                }
            }

            if let status = state.sttStatusMessage, !status.isEmpty {
                OBDivider()
                OBInlineNotice(message: status, tone: .info)
                    .padding(16)
            }
        }
    }

    // MARK: - TinyASR (Rust Default)

    private var tinyASRSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "TinyASR (dkaraush/tinyasr · Fast Default)",
            footer: "Zero-dependency Rust library with built-in Silero VAD & end-of-turn detection (~46 MB RAM). Also powers live streaming STT in Pipeline voice calls."
        ) {
            OBRow(
                title: "TinyASR Multilingual Model",
                subtitle: "Stored locally in Application Support (~30–36 MiB)"
            ) {
                Picker("TinyASR Model", selection: $bindable.config.localVoiceSTTPlugin.tinyASRModel) {
                    ForEach(TinyASRModelPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
                .onChange(of: state.config.localVoiceSTTPlugin.tinyASRModel) { _, _ in
                    state.savePreference(\.localVoiceSTTPlugin.tinyASRModel)
                }
            }

            OBDivider()

            OBRow(title: "Beam Search Width", subtitle: "1 = fastest greedy · 4 = balanced high accuracy") {
                Stepper(
                    "Beam \(state.config.localVoiceSTTPlugin.tinyASRBeamWidth)",
                    value: $bindable.config.localVoiceSTTPlugin.tinyASRBeamWidth,
                    in: 1...8
                )
                .font(.system(size: 13).monospacedDigit())
            }

            OBDivider()

            OBRow(title: "Smart Paragraph Formatting (tinypar)", subtitle: "Uses 700 KB tinypar model to break long transcripts into paragraphs") {
                Toggle("Smart paragraph formatting", isOn: $bindable.config.localVoiceSTTPlugin.tinyASRUseParagrapher)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            OBDivider()

            VStack(alignment: .leading, spacing: 12) {
                Text("TinyASR Readiness")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        OBCheckChip(title: "cargo (Rust)", isReady: state.sttEnvironment.cargoPath != nil)
                        OBCheckChip(title: "clang", isReady: state.sttEnvironment.clangPath != nil)
                        OBCheckChip(title: "ffmpeg", isReady: state.sttEnvironment.ffmpegPath != nil)
                        OBCheckChip(title: "libtinyasr.dylib", isReady: state.sttEnvironment.tinyASRLibraryInstalled)
                        OBCheckChip(title: "Model + VAD", isReady: state.sttEnvironment.tinyASRModelCached && state.sttEnvironment.tinyASRVADCached)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await state.installTinyASR() }
                    } label: {
                        if state.isInstallingTinyASR {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Building TinyASR...")
                            }
                        } else {
                            Label(
                                state.sttEnvironment.isTinyASRReady ? "Rebuild / Download TinyASR Model" : "Install TinyASR (Rust + Model)",
                                systemImage: "bolt.circle"
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.isInstallingTinyASR || !state.sttEnvironment.canInstallTinyASR)

                    Button("Check Environment") {
                        }
                    .buttonStyle(.bordered)
                }
            }
            .padding(16)
        }
    }

    // MARK: - Parakeet / Whisper MLX (High-Accuracy Fallback)

    private var parakeetFallbackSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Parakeet / Whisper MLX (High-Accuracy Fallback)",
            footer: "When enabled, OpenBot automatically falls back to Parakeet MLX on poor transcripts, and the agent can explicitly invoke VOICE_RETRANSCRIBE if speech looks misheard."
        ) {
            OBRow(
                title: "Enable Parakeet MLX Fallback",
                subtitle: "Allow automatic and agent-triggered re-transcription with Parakeet"
            ) {
                Toggle("Enable Parakeet fallback", isOn: $bindable.config.localVoiceSTTPlugin.enableParakeetFallback)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.localVoiceSTTPlugin.enableParakeetFallback) { _, _ in
                        state.savePreference(\.localVoiceSTTPlugin.enableParakeetFallback)
                    }
            }

            if state.config.localVoiceSTTPlugin.enableParakeetFallback {
                OBDivider()

                OBRow(
                    title: "Auto-Fallback on Low-Quality Output",
                    subtitle: "Automatically re-run with Parakeet if TinyASR returns empty or garbled text"
                ) {
                    Toggle("Auto-fallback", isOn: $bindable.config.localVoiceSTTPlugin.autoFallbackToParakeetOnLowQuality)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.localVoiceSTTPlugin.autoFallbackToParakeetOnLowQuality) { _, _ in
                            state.savePreference(\.localVoiceSTTPlugin.autoFallbackToParakeetOnLowQuality)
                        }
                }
            }

            OBDivider()

            OBRow(
                title: "MLX Fallback Model",
                subtitle: state.config.localVoiceSTTPlugin.modelPreset.estimatedSizeDescription
            ) {
                Picker("Local STT Model", selection: $bindable.config.localVoiceSTTPlugin.modelPreset) {
                    ForEach(LocalSTTModelPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 260)
                .onChange(of: state.config.localVoiceSTTPlugin.modelPreset) { _, _ in
                }
            }

            OBDivider()

            OBFieldGroup(label: "Custom HuggingFace Model ID (optional)") {
                TextField("Leave blank to use preset", text: $bindable.config.localVoiceSTTPlugin.customModelID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            OBDivider()

            VStack(alignment: .leading, spacing: 12) {
                Text("MLX Readiness")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        OBCheckChip(title: "Apple Silicon", isReady: state.sttEnvironment.isAppleSilicon)
                        OBCheckChip(title: "ffmpeg", isReady: state.sttEnvironment.ffmpegPath != nil)
                        OBCheckChip(title: "uv / python3", isReady: state.sttEnvironment.uvPath != nil || state.sttEnvironment.pythonPath != nil)
                        OBCheckChip(title: state.config.localVoiceSTTPlugin.modelPreset.backendPackage, isReady: state.sttEnvironment.backendInstalled)
                        OBCheckChip(title: "Weights Cached", isReady: state.sttEnvironment.modelCachedLocally)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await state.installLocalSTT(preloadWeights: true) }
                    } label: {
                        if state.isInstallingSTT {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Installing MLX...")
                            }
                        } else {
                            Label(
                                state.sttEnvironment.backendInstalled ? "Update Parakeet / MLX Weights" : "Install Parakeet v3 / MLX",
                                systemImage: "arrow.down.circle"
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.isInstallingSTT || !state.sttEnvironment.canInstall)
                }
            }
            .padding(16)
        }
    }

    // MARK: - Pipeline Options

    private var pipelineSection: some View {
        @Bindable var bindable = state
        return OBSection("Agent Integration") {
            OBRow(title: "Auto-transcribe incoming Telegram voice messages") {
                Toggle("Auto-transcribe", isOn: $bindable.config.localVoiceSTTPlugin.autoTranscribeTelegramVoice)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            OBDivider()

            OBRow(title: "Save voice transcripts to Obsidian Vault", subtitle: "Stores Markdown notes inside the Voice/ folder") {
                Toggle("Save transcripts", isOn: $bindable.config.localVoiceSTTPlugin.saveTranscriptsToMemory)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            OBDivider()

            OBRow(title: "Recognition Language") {
                Picker("Recognition language", selection: $bindable.config.localVoiceSTTPlugin.languageHint) {
                    Text("Auto-detect").tag("auto")
                    Text("Russian (ru)").tag("ru")
                    Text("English (en)").tag("en")
                }
                .labelsHidden()
                .frame(width: 180)
            }

            if state.config.localVoiceSTTPlugin.modelPreset.isParakeet {
                OBDivider()

                OBRow(title: "Parakeet Decoding Mode") {
                    Picker("Decoding mode", selection: $bindable.config.localVoiceSTTPlugin.decodingMode) {
                        Text("Greedy (fastest)").tag("greedy")
                        Text("Beam Search (higher accuracy)").tag("beam")
                    }
                    .labelsHidden()
                    .frame(width: 230)
                }
            }
        }
    }

    // MARK: - Live Audio Test

    private var audioTestSection: some View {
        OBSection("Local Audio Transcription Test") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        isImporterPresented = true
                    } label: {
                        if state.isTranscribingVoice {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Transcribing Audio")
                            }
                        } else {
                            Label("Choose Audio File (.ogg, .m4a, .wav, .mp3)", systemImage: "waveform")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.isTranscribingVoice || !state.sttEnvironment.isReadyToTranscribe)

                    if !state.sttEnvironment.isReadyToTranscribe {
                        Text("Install the MLX environment above first.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if let transcript = state.latestTranscript {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(transcript.modelID)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Processed in \(String(format: "%.2f", transcript.processingSeconds))s · Audio \(String(format: "%.1f", transcript.durationSeconds))s")
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text(transcript.text.isEmpty ? "(empty transcript)" : transcript.text)
                            .font(.system(size: 13))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .fill(OBColor.surfaceSubtle(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                    )
                }
            }
            .padding(16)
        }
    }
}
