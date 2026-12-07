import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

struct LocalVoiceSTTView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @State private var isImporterPresented: Bool = false

    var body: some View {
        OBPageContainer {
            OBPageHeader(
                title: "Voice (STT)",
                subtitle: SidebarSection.localVoice.subtitle
            ) {
                OBStatusBadge(
                    text: state.sttEnvironment.isReadyToTranscribe ? "MLX Ready" : "Setup Required",
                    color: state.sttEnvironment.isReadyToTranscribe ? OBColor.positive : OBColor.warning
                )
            }

            engineSection
            pipelineSection
            audioTestSection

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
        .onAppear {
            state.refreshSTTEnvironment()
        }
    }

    // MARK: - Engine & Environment

    private var engineSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Offline Speech Engine",
            footer: "Incoming Telegram voice messages (.ogg/.opus) transcribe locally on Apple Silicon via MLX without sending audio to any cloud."
        ) {
            OBRow(
                title: "Enable Local Voice Processing",
                subtitle: "Run speech-to-text completely offline on this Mac"
            ) {
                Toggle("Enable local voice processing", isOn: $bindable.config.localVoiceSTTPlugin.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.localVoiceSTTPlugin.enabled) { _, _ in
                        state.saveConfig()
                    }
            }

            OBDivider()

            OBRow(
                title: "Local STT Model",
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
                    state.refreshSTTEnvironment()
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
                Text("Environment Readiness")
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
                                Text("Installing Environment")
                            }
                        } else {
                            Label(
                                state.sttEnvironment.backendInstalled ? "Update Environment & Weights" : "Install Parakeet v3 / MLX",
                                systemImage: "arrow.down.circle"
                            )
                        }
                    }
                    .buttonStyle(.obPrimary)
                    .disabled(state.isInstallingSTT || !state.sttEnvironment.canInstall)

                    Button("Check Environment") {
                        state.refreshSTTEnvironment()
                    }
                    .buttonStyle(.obSecondary)
                }

                if let status = state.sttStatusMessage, !status.isEmpty {
                    OBInlineNotice(message: status, tone: .info)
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
                    .buttonStyle(.obSecondary)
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
