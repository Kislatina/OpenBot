import OpenBotCore
import SwiftUI

struct SecurityView: View {
    @Environment(AppState.self) private var state
    @State private var showDisableConfirmAlert: Bool = false

    var body: some View {
        @Bindable var bindable = state

        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.title2)
                        .foregroundStyle(state.config.security.commandRiskCheckEnabled ? .green : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Встроенный модуль ядра (не плагин)")
                            .font(.headline)
                        Text("Оценивает риск каждой терминальной команды до её запуска на вашем Mac. Его нельзя удалить как плагин, но можно временно отключить с подтверждением.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Toggle(
                    "Проверять риск каждой терминальной команды",
                    isOn: Binding(
                        get: { state.config.security.commandRiskCheckEnabled },
                        set: { newValue in
                            if !newValue {
                                showDisableConfirmAlert = true
                            } else {
                                state.config.security.commandRiskCheckEnabled = true
                                state.saveConfig()
                                state.evaluateTestCommandLocally()
                            }
                        }
                    )
                )

                Toggle("Дополнительный LLM-аудит команд (через модель оценки рисков)", isOn: $bindable.config.security.useLLMRiskEvaluator)
                    .disabled(!state.config.security.commandRiskCheckEnabled)

                Toggle("Авто-одобрение строго безопасных read-only команд (ls, pwd, git status)", isOn: $bindable.config.security.autoApproveSafeReadOnly)
                    .disabled(!state.config.security.commandRiskCheckEnabled)
                    .onChange(of: state.config.security.autoApproveSafeReadOnly) { _, _ in
                        state.evaluateTestCommandLocally()
                    }
            } header: {
                Text("Защита локального терминала и действий на ПК")
            }

            Section("Что контролирует Decision-модель (\(state.config.ai.riskEvaluatorModel))") {
                Toggle("Терминальные команды напрямую на Mac", isOn: $bindable.config.decisionModel.useForCommandRisk)
                Toggle("Изменение и удаление файлов на Mac", isOn: $bindable.config.decisionModel.useForHostFileChanges)
                Toggle("Управление приложениями и системой macOS", isOn: $bindable.config.decisionModel.useForHostAppControl)
                Toggle("Логины, 2FA, пароли и оплаты (перехват управления)", isOn: $bindable.config.decisionModel.useForCredentialsAndLogins)
                Toggle("Внешние сообщения, звонки и публикации", isOn: $bindable.config.decisionModel.useForProactiveRouting)
                Toggle("Чувствительные действия и браузер в Linux VM", isOn: $bindable.config.decisionModel.useForVMActions)
            }
            .disabled(!state.config.security.commandRiskCheckEnabled)

            Section("Интерактивный тестер Decision Guard (ПК и Linux VM)") {
                Picker("Категория действия агента", selection: $bindable.testActionCategory) {
                    ForEach(AgentActionCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }

                HStack {
                    TextField("Опишите действие или команду агента", text: $bindable.testCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: state.testCommandInput) { _, _ in
                            state.evaluateTestCommandLocally()
                        }

                    Button("Эвристика") {
                        state.evaluateTestCommandLocally()
                    }
                    .buttonStyle(.glass)

                    Button("Decision-аудит") {
                        Task { await state.evaluateTestCommandWithLLM() }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(state.isEvaluatingRisk)
                }

                if state.isEvaluatingRisk {
                    ProgressView("Decision-модель оценивает риск и вердикт...")
                        .controlSize(.small)
                } else if let result = state.latestRiskAssessment {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(result.level.displayName)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(riskColor(result.level).opacity(0.18), in: Capsule())
                                .foregroundStyle(riskColor(result.level))

                            Text(result.verdict.displayName)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())

                            Spacer()

                            Text(result.evaluatedByLLM ? "Эвристика + Decision API" : "Локальная эвристика")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(result.summary)
                            .font(.callout)

                        if result.verdict == .handoverToHuman {
                            Button("Перехватить управление Linux VM") {
                                state.selectedSection = .agentVM
                                state.takeOverVMControl(reason: "Требуется вход / 2FA по решению Decision Guard")
                            }
                            .buttonStyle(.glassProminent)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .formStyle(.grouped)
        .alert("Отключить проверку рисков команд?", isPresented: $showDisableConfirmAlert) {
            Button("Отмена", role: .cancel) {}
            Button("Отключить на свой риск", role: .destructive) {
                state.config.security.commandRiskCheckEnabled = false
                state.saveConfig()
                state.evaluateTestCommandLocally()
            }
        } message: {
            Text("Без проверки рисков агент сможет выполнять команды в терминале без предварительной оценки угроз. Вы уверены?")
        }
    }

    private func riskColor(_ level: CommandRiskLevel) -> Color {
        switch level {
        case .safe: .green
        case .low: .blue
        case .medium: .orange
        case .high: .red
        case .critical: .purple
        }
    }
}
