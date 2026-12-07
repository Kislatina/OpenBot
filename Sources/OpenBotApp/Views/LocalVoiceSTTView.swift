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
                Toggle("Включить локальную обработку голосовых", isOn: $bindable.config.localVoiceSTTPlugin.enabled)
                    .onChange(of: state.config.localVoiceSTTPlugin.enabled) { _, _ in state.saveConfig() }

                Picker("Локальная модель STT", selection: $bindable.config.localVoiceSTTPlugin.modelPreset) {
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

                TextField("Кастомный HuggingFace ID (опционально)", text: $bindable.config.localVoiceSTTPlugin.customModelID)
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 10) {
                    envPill("Apple Silicon", ok: state.sttEnvironment.isAppleSilicon)
                    envPill("ffmpeg", ok: state.sttEnvironment.ffmpegPath != nil)
                    envPill("uv / python3", ok: state.sttEnvironment.uvPath != nil || state.sttEnvironment.pythonPath != nil)
                    envPill(state.config.localVoiceSTTPlugin.modelPreset.backendPackage, ok: state.sttEnvironment.backendInstalled)
                    envPill("Веса локально", ok: state.sttEnvironment.modelCachedLocally)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await state.installLocalSTT(preloadWeights: true) }
                    } label: {
                        if state.isInstallingSTT {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(
                                state.sttEnvironment.backendInstalled ? "Обновить окружение и веса" : "Установить Parakeet v3 / MLX",
                                systemImage: "arrow.down.circle"
                            )
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(state.isInstallingSTT || !state.sttEnvironment.canInstall)

                    Button("Проверить среду") {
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
                Text("Локальное распознавание речи (100% офлайн на Mac)")
            } footer: {
                Text("Голосовые сообщения пользователя из Telegram (.ogg/.opus) расшифровываются локально на Apple Silicon через MLX без отправки аудио в облако.")
            }

            // MARK: - Pipeline Options
            Section("Интеграция с агентом") {
                Toggle("Автоматически расшифровывать входящие голосовые из Telegram", isOn: $bindable.config.localVoiceSTTPlugin.autoTranscribeTelegramVoice)
                Toggle("Сохранять расшифровки голосовых в Obsidian Vault (папка Voice/)", isOn: $bindable.config.localVoiceSTTPlugin.saveTranscriptsToMemory)

                Picker("Язык распознавания", selection: $bindable.config.localVoiceSTTPlugin.languageHint) {
                    Text("Автоопределение").tag("auto")
                    Text("Русский (ru)").tag("ru")
                    Text("English (en)").tag("en")
                }

                if state.config.localVoiceSTTPlugin.modelPreset.isParakeet {
                    Picker("Режим декодирования Parakeet", selection: $bindable.config.localVoiceSTTPlugin.decodingMode) {
                        Text("Greedy (максимальная скорость)").tag("greedy")
                        Text("Beam Search (повышенная точность)").tag("beam")
                    }
                }
            }

            // MARK: - Live Audio Test
            Section("Тест локальной расшифровки голосового") {
                HStack {
                    Button {
                        isImporterPresented = true
                    } label: {
                        if state.isTranscribingVoice {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Выбрать аудиофайл (.ogg, .m4a, .wav, .mp3)", systemImage: "waveform")
                        }
                    }
                    .buttonStyle(.glass)
                    .disabled(state.isTranscribingVoice || !state.sttEnvironment.isReadyToTranscribe)

                    if !state.sttEnvironment.isReadyToTranscribe {
                        Text("Сначала установите окружение выше")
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
                            Text("Обработка: \(String(format: "%.2f", transcript.processingSeconds)) с · Аудио: \(String(format: "%.1f", transcript.durationSeconds)) с")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(transcript.text.isEmpty ? "(пустая расшифровка)" : transcript.text)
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
                Section("Лог установки окружения и модели") {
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
