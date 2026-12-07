import OpenBotCore
import SwiftUI

struct AIRoutingView: View {
    @Environment(AppState.self) private var state

    @State private var aiAPIKeyInput: String = ""
    @State private var realtimeAPIKeyInput: String = ""

    var body: some View {
        @Bindable var bindable = state

        Form {
            // MARK: - Main Brain (OpenRouter / LLM)
            Section {
                Picker("Провайдер", selection: $bindable.config.ai.provider) {
                    ForEach(AIProviderKind.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .onChange(of: state.config.ai.provider) { _, newProvider in
                    state.config.ai.baseURL = newProvider.defaultBaseURL
                }

                TextField("Base URL", text: $bindable.config.ai.baseURL)
                    .textFieldStyle(.roundedBorder)

                if state.config.ai.provider != .ollama {
                    HStack {
                        SecureField(
                            state.hasAIKey ? "Ключ сохранён в Keychain (введите новый для замены)" : "sk-or-v1-...",
                            text: $aiAPIKeyInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("Сохранить в Keychain") {
                            state.saveSecret(aiAPIKeyInput, for: .aiProviderAPIKey)
                            aiAPIKeyInput = ""
                        }
                        .disabled(aiAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if state.hasAIKey {
                            Button("Удалить", role: .destructive) {
                                state.deleteSecret(for: .aiProviderAPIKey)
                            }
                        }
                    }
                }

                TextField("Основная модель (чат и планирование)", text: $bindable.config.ai.primaryModel)
                    .textFieldStyle(.roundedBorder)

                TextField("Фоновая модель (память и саммаризация)", text: $bindable.config.ai.backgroundModel)
                    .textFieldStyle(.roundedBorder)

                TextField("Модель оценки рисков (терминал)", text: $bindable.config.ai.riskEvaluatorModel)
                    .textFieldStyle(.roundedBorder)

                if !state.fetchedModels.isEmpty {
                    Picker("Выбрать из загруженных моделей", selection: $bindable.config.ai.primaryModel) {
                        ForEach(state.fetchedModels.prefix(80)) { model in
                            Text(model.id).tag(model.id)
                        }
                    }
                }

                HStack {
                    Button {
                        Task { await state.verifyAIConnection() }
                    } label: {
                        if state.isCheckingAI {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Проверить подключение и загрузить модели")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(state.isCheckingAI)

                    if let health = state.aiHealth {
                        Label(
                            health.message,
                            systemImage: health.isConnected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(health.isConnected ? .green : .orange)
                    }
                }
            } header: {
                Text("Основной AI-роутинг (текст, планирование, память)")
            } footer: {
                Text("Разделение моделей по ролям экономит бюджет: основная отвечает за сложные решения, а быстрая модель обслуживает граф памяти и аудит команд.")
            }

            // MARK: - Live Test Chat
            Section("Быстрый тест ответа") {
                HStack {
                    TextField("Тестовый запрос", text: $bindable.testPromptInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Отправить") {
                        Task { await state.runTestChatPrompt() }
                    }
                    .buttonStyle(.glass)
                    .disabled(state.isRunningTestPrompt || state.testPromptInput.isEmpty)
                }

                if state.isRunningTestPrompt {
                    ProgressView("Ожидание ответа...")
                        .controlSize(.small)
                } else if !state.testPromptReply.isEmpty {
                    Text(state.testPromptReply)
                        .font(.callout)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            // MARK: - Realtime Voice Calls (Decoupled Provider!)
            Section {
                Toggle("Включить голосовые Realtime-звонки", isOn: $bindable.config.realtimeVoice.enabled)
                    .onChange(of: state.config.realtimeVoice.enabled) { _, _ in
                        state.refreshRealtimeValidation()
                    }

                if state.config.realtimeVoice.enabled {
                    Picker("Провайдер звонков", selection: $bindable.config.realtimeVoice.provider) {
                        ForEach(RealtimeVoiceProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .onChange(of: state.config.realtimeVoice.provider) { _, newProvider in
                        state.config.realtimeVoice.endpointURL = newProvider.defaultEndpoint
                        state.config.realtimeVoice.model = newProvider.defaultModel
                        state.config.realtimeVoice.voice = newProvider.defaultVoices.first ?? "default"
                        state.refreshRealtimeValidation()
                    }

                    TextField("WebSocket Endpoint", text: $bindable.config.realtimeVoice.endpointURL)
                        .textFieldStyle(.roundedBorder)

                    TextField("Realtime модель", text: $bindable.config.realtimeVoice.model)
                        .textFieldStyle(.roundedBorder)

                    Picker("Голос", selection: $bindable.config.realtimeVoice.voice) {
                        ForEach(state.config.realtimeVoice.provider.defaultVoices, id: \.self) { voice in
                            Text(voice).tag(voice)
                        }
                    }

                    HStack {
                        SecureField(
                            state.hasRealtimeKey ? "Отдельный Realtime ключ сохранён в Keychain" : "API-ключ провайдера звонков (например xAI / OpenAI)",
                            text: $realtimeAPIKeyInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("Сохранить в Keychain") {
                            state.saveSecret(realtimeAPIKeyInput, for: .realtimeVoiceAPIKey)
                            realtimeAPIKeyInput = ""
                        }
                        .disabled(realtimeAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if state.hasRealtimeKey {
                            Button("Удалить", role: .destructive) {
                                state.deleteSecret(for: .realtimeVoiceAPIKey)
                            }
                        }
                    }

                    Picker("Политика эскалации", selection: $bindable.config.realtimeVoice.escalationPolicy) {
                        ForEach(CallEscalationPolicy.allCases) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }

                    if state.config.realtimeVoice.escalationPolicy == .messageThenCallIfUrgent {
                        Stepper(
                            "Звонить, если нет ответа: \(state.config.realtimeVoice.escalationDelayMinutes) мин",
                            value: $bindable.config.realtimeVoice.escalationDelayMinutes,
                            in: 1...120
                        )
                    }

                    Toggle("Тихие часы (не звонить ночью)", isOn: $bindable.config.realtimeVoice.quietHours.enabled)

                    if state.config.realtimeVoice.quietHours.enabled {
                        HStack(spacing: 16) {
                            Stepper("С \(state.config.realtimeVoice.quietHours.startHour):00", value: $bindable.config.realtimeVoice.quietHours.startHour, in: 0...23)
                            Stepper("До \(state.config.realtimeVoice.quietHours.endHour):00", value: $bindable.config.realtimeVoice.quietHours.endHour, in: 0...23)
                        }
                        Toggle("Разрешать критические звонки в тихие часы", isOn: $bindable.config.realtimeVoice.quietHours.allowCriticalCalls)
                    }

                    Label(
                        state.realtimeValidation.summary,
                        systemImage: state.realtimeValidation.isReady ? "checkmark.circle.fill" : "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(state.realtimeValidation.isReady ? .green : .secondary)
                }
            } header: {
                Text("Realtime-звонки (независимый провайдер)")
            } footer: {
                Text("Вы можете использовать OpenRouter для текстового мышления и одновременно подключить xAI Grok Realtime или OpenAI Realtime со своим ключом исключительно для живых звонков.")
            }
        }
        .formStyle(.grouped)
    }
}
