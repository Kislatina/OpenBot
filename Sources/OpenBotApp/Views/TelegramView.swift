import OpenBotCore
import SwiftUI

struct TelegramView: View {
    @Environment(AppState.self) private var state

    // Secondary (Agent) Account transient inputs
    @State private var secondaryAPIHashInput: String = ""
    @State private var secondaryCodeInput: String = ""
    @State private var secondary2FAInput: String = ""
    @State private var secondaryHas2FA: Bool = false

    // Primary (Context Plugin) Account transient inputs
    @State private var primaryAPIHashInput: String = ""
    @State private var primaryCodeInput: String = ""
    @State private var primary2FAInput: String = ""
    @State private var primaryHas2FA: Bool = false
    @State private var excludedChatInput: String = ""

    var body: some View {
        @Bindable var bindable = state

        Form {
            // MARK: - Secondary Agent Account (Core)
            Section {
                HStack {
                    Label(state.secondaryTGState.label, systemImage: state.secondaryTGState.isConnected ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(state.secondaryTGState.isConnected ? .green : .secondary)
                    Spacer()
                    if state.secondaryTGState.isConnected {
                        Button("Отключить", role: .destructive) {
                            state.disconnectSecondaryTelegram()
                        }
                    }
                }

                TextField("API ID (my.telegram.org)", text: $bindable.config.secondaryTelegram.apiID)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    SecureField(
                        state.hasSecondaryTGHash ? "API Hash сохранён в Keychain" : "API Hash вторичного аккаунта",
                        text: $secondaryAPIHashInput
                    )
                    .textFieldStyle(.roundedBorder)

                    Button("В Keychain") {
                        state.saveSecret(secondaryAPIHashInput, for: .secondaryTelegramAPIHash)
                        secondaryAPIHashInput = ""
                    }
                    .disabled(secondaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                TextField("Номер телефона аккаунта агента (+...)", text: $bindable.config.secondaryTelegram.phoneNumber)
                    .textFieldStyle(.roundedBorder)

                TextField("Ваш @username или ID (кому агент пишет и звонит)", text: $bindable.config.secondaryTelegram.ownerUsernameOrID)
                    .textFieldStyle(.roundedBorder)

                Toggle("Проактивные сообщения", isOn: $bindable.config.secondaryTelegram.allowProactiveMessages)
                Toggle("Исходящие звонки пользователю", isOn: $bindable.config.secondaryTelegram.allowOutgoingCalls)
                Toggle("Принимать входящие звонки от пользователя", isOn: $bindable.config.secondaryTelegram.allowIncomingCalls)

                secondaryAuthControls
            } header: {
                HStack {
                    Text("Вторичный аккаунт Telegram (аккаунт агента)")
                    Spacer()
                    Text("CORE")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            } footer: {
                Text("Отдельный Telegram-аккаунт, который не используется вами лично. Обеспечивает выделенный диалог с агентом и возможность проактивных звонков. Сессия хранится в ~/Library/Application Support/OpenBot/sessions.")
            }

            // MARK: - Primary Account Context Plugin (Optional)
            Section {
                Toggle("Включить плагин основного аккаунта", isOn: $bindable.config.primaryTelegramPlugin.enabled)
                    .onChange(of: state.config.primaryTelegramPlugin.enabled) { _, enabled in
                        if !enabled { state.disconnectPrimaryTelegram() }
                        state.saveConfig()
                    }

                if state.config.primaryTelegramPlugin.enabled {
                    HStack {
                        Label(state.primaryTGState.label, systemImage: state.primaryTGState.isConnected ? "checkmark.circle.fill" : "eye")
                            .foregroundStyle(state.primaryTGState.isConnected ? .green : .secondary)
                        Spacer()
                        if state.primaryTGState.isConnected {
                            Button("Отключить", role: .destructive) {
                                state.disconnectPrimaryTelegram()
                            }
                        }
                    }

                    Toggle("Строгий режим «только чтение» (Read-Only)", isOn: $bindable.config.primaryTelegramPlugin.readOnlyEnforced)

                    TextField("API ID основного аккаунта", text: $bindable.config.primaryTelegramPlugin.apiID)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        SecureField(
                            state.hasPrimaryTGHash ? "API Hash сохранён в Keychain" : "API Hash основного аккаунта",
                            text: $primaryAPIHashInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("В Keychain") {
                            state.saveSecret(primaryAPIHashInput, for: .primaryTelegramAPIHash)
                            primaryAPIHashInput = ""
                        }
                        .disabled(primaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    TextField("Номер телефона основного аккаунта (+...)", text: $bindable.config.primaryTelegramPlugin.phoneNumber)
                        .textFieldStyle(.roundedBorder)

                    Stepper(
                        "Глубина контекста на чат: \(state.config.primaryTelegramPlugin.maxContextMessagesPerChat) сообщений",
                        value: $bindable.config.primaryTelegramPlugin.maxContextMessagesPerChat,
                        in: 10...300,
                        step: 10
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Исключённые чаты и папки (агент их никогда не читает)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack {
                            TextField("Например: Банки, Избранное", text: $excludedChatInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Добавить") {
                                let trimmed = excludedChatInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                if !state.config.primaryTelegramPlugin.excludedChatFilters.contains(trimmed) {
                                    state.config.primaryTelegramPlugin.excludedChatFilters.append(trimmed)
                                }
                                excludedChatInput = ""
                            }
                        }

                        if !state.config.primaryTelegramPlugin.excludedChatFilters.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(state.config.primaryTelegramPlugin.excludedChatFilters, id: \.self) { item in
                                    HStack(spacing: 4) {
                                        Text(item).font(.caption)
                                        Button {
                                            state.config.primaryTelegramPlugin.excludedChatFilters.removeAll { $0 == item }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption2)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.quaternary, in: Capsule())
                                }
                            }
                        }
                    }

                    primaryAuthControls
                }
            } header: {
                HStack {
                    Text("Основной аккаунт Telegram (контекст)")
                    Spacer()
                    Text("ПЛАГИН")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            } footer: {
                Text("Опциональный плагин: позволяет агенту понимать контекст ваших основных переписок. По умолчанию работает строго в read-only режиме.")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var secondaryAuthControls: some View {
        switch state.secondaryTGState {
        case .awaitingCode:
            HStack {
                TextField("Код из Telegram", text: $secondaryCodeInput)
                    .textFieldStyle(.roundedBorder)
                Toggle("Есть 2FA", isOn: $secondaryHas2FA)
                    .toggleStyle(.checkbox)
                Button("Подтвердить код") {
                    state.submitSecondaryTelegramCode(secondaryCodeInput, requires2FA: secondaryHas2FA)
                    secondaryCodeInput = ""
                }
                .buttonStyle(.glassProminent)
            }
        case .awaitingTwoFactorPassword:
            HStack {
                SecureField("Пароль 2FA", text: $secondary2FAInput)
                    .textFieldStyle(.roundedBorder)
                Button("Войти") {
                    state.submitSecondaryTelegram2FA(secondary2FAInput)
                    secondary2FAInput = ""
                }
                .buttonStyle(.glassProminent)
            }
        case .connected:
            EmptyView()
        default:
            Button("Подключить вторичный аккаунт") {
                state.startSecondaryTelegramAuth()
            }
            .buttonStyle(.glassProminent)
        }
    }

    @ViewBuilder
    private var primaryAuthControls: some View {
        switch state.primaryTGState {
        case .awaitingCode:
            HStack {
                TextField("Код из Telegram", text: $primaryCodeInput)
                    .textFieldStyle(.roundedBorder)
                Toggle("Есть 2FA", isOn: $primaryHas2FA)
                    .toggleStyle(.checkbox)
                Button("Подтвердить код") {
                    state.submitPrimaryTelegramCode(primaryCodeInput, requires2FA: primaryHas2FA)
                    primaryCodeInput = ""
                }
                .buttonStyle(.glassProminent)
            }
        case .awaitingTwoFactorPassword:
            HStack {
                SecureField("Пароль 2FA", text: $primary2FAInput)
                    .textFieldStyle(.roundedBorder)
                Button("Войти") {
                    state.submitPrimaryTelegram2FA(primary2FAInput)
                    primary2FAInput = ""
                }
                .buttonStyle(.glassProminent)
            }
        case .connected:
            EmptyView()
        default:
            Button("Подключить основной аккаунт (read-only)") {
                state.startPrimaryTelegramAuth()
            }
            .buttonStyle(.glass)
        }
    }
}
