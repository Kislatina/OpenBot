import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

struct LocalVoiceSTTView: View {
    @Environment(AppState.self) private var state
    @State private var isImporterPresented: Bool = false

    var body: some View {
        @Bindable var bindable = state

        Form {
            // MARK: - Model & Environment Status
            Section {
                Toggle("Enable local voice processing", isOn: $bindable.config.localVoiceSTTPlugin.enabled)
                    .onChange(of: state.config.localVoiceSTTPlugin.enabled) { _, _ in state.saveConfig() }

                Picker("Local STT Model", selection: $bindable.config.localVoiceSTTPlugin.modelPreset) {
                    ForEach(LocalSTTModelPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .onChange(of: state.config.localVoiceSTTPlugin.modelPreset) { _, _ in
                    state.refreshSTTEnvironment()
                }

                Text(state.config.localVoiceSTTPlugin.modelPreset.estimatedSizeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("Custom HuggingFace ID (optional)", text: $bindable.config.localVoiceSTTPlugin.customModelID)
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 10) {
                    envPill("Apple Silicon", ok: state.sttEnvironment.isAppleSilicon)
                    envPill("ffmpeg", ok: state.sttEnvironment.ffmpegPath != nil)
                    envPill("uv / python3", ok: state.sttEnvironment.uvPath != nil || state.sttEnvironment.pythonPath != nil)
                    envPill(state.config.localVoiceSTTPlugin.modelPreset.backendPackage, ok: state.sttEnvironment.backendInstalled)
                    envPill("Weights cached", ok: state.sttEnvironment.modelCachedLocally)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await state.installLocalSTT(preloadWeights: true) }
                    } label: {
                        if state.isInstallingSTT {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(
                                state.sttEnvironment.backendInstalled ? "Update Environment & Weights" : "Install Parakeet v3 / MLX",
                                systemImage: "arrow.down.circle"
                            )
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(state.isInstallingSTT || !state.sttEnvironment.canInstall)

                    Button("Check Environment") {
                        state.refreshSTTEnvironment()
                    }
                    .buttonStyle(.glass)
                }

                if let status = state.sttStatusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Local Speech Recognition (100% Offline on Mac)")
            } footer: {
                Text("Incoming Telegram voice messages (.ogg/.opus) are transcribed locally on Apple Silicon via MLX without sending audio to the cloud.")
            }

            // MARK: - Pipeline Options
            Section("Agent Integration") {
                Toggle("Automatically transcribe incoming Telegram voice messages", isOn: $bindable.config.localVoiceSTTPlugin.autoTranscribeTelegramVoice)
                Toggle("Save voice transcripts to Obsidian Vault (Voice/ folder)", isOn: $bindable.config.localVoiceSTTPlugin.saveTranscriptsToMemory)

                Picker("Recognition language", selection: $bindable.config.localVoiceSTTPlugin.languageHint) {
                    Text("Auto-detect").tag("auto")
                    Text("Russian (ru)").tag("ru")
                    Text("English (en)").tag("en")
                }

                if state.config.localVoiceSTTPlugin.modelPreset.isParakeet {
                    Picker("Parakeet decoding mode", selection: $bindable.config.localVoiceSTTPlugin.decodingMode) {
                        Text("Greedy (maximum speed)").tag("greedy")
                        Text("Beam Search (higher accuracy)").tag("beam")
                    }
                }
            }

            // MARK: - Live Audio Test
            Section("Local Voice Transcription Test") {
                HStack {
                    Button {
                        isImporterPresented = true
                    } label: {
                        if state.isTranscribingVoice {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Choose Audio File (.ogg, .m4a, .wav, .mp3)", systemImage: "waveform")
                        }
                    }
                    .buttonStyle(.glass)
                    .disabled(state.isTranscribingVoice || !state.sttEnvironment.isReadyToTranscribe)

                    if !state.sttEnvironment.isReadyToTranscribe {
                        Text("Install the environment above first")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let transcript = state.latestTranscript {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(transcript.modelID)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Processing: \(String(format: "%.2f", transcript.processingSeconds)) s · Audio: \(String(format: "%.1f", transcript.durationSeconds)) s")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(transcript.text.isEmpty ? "(empty transcript)" : transcript.text)
                            .font(.body)
                            .textSelection(.enabled)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                }
            }

            // MARK: - Install Logs
            if !state.sttInstallLogs.isEmpty {
                Section("Environment & Model Installation Log") {
                    ScrollView {
                        Text(state.sttInstallLogs)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 80, maxHeight: 160)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.audio, .mpeg4Audio, .wav, .mp3, UTType(filenameExtension: "ogg") ?? .audio, UTType(filenameExtension: "opus") ?? .audio],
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

    private func envPill(_ title: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .font(.caption2)
                .foregroundStyle(ok ? .green : .secondary)
            Text(title)
                .font(.caption2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: Capsule())
    }
}
