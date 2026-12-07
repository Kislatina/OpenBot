import OpenBotCore
import SwiftUI

struct TelegramView: View {
    @Environment(AppState.self) private var state

    // Secondary (Agent) Account transient inputs
    @State private var secondaryAPIHashInput: String = ""
    @State private var secondaryCodeInput: String = ""
    @State private var secondary2FAInput: String = ""

    // Primary (Context Plugin) Account transient inputs
    @State private var primaryAPIHashInput: String = ""
    @State private var primaryCodeInput: String = ""
    @State private var primary2FAInput: String = ""
    @State private var excludedChatInput: String = ""

    var body: some View {
        @Bindable var bindable = state

        Form {
            // MARK: - Secondary Agent Account (Core)
            Section {
                HStack {
                    if state.secondaryTGState.isBusy {
                        ProgressView()
                            .controlSize(.small)
                        Text(state.secondaryTGState.label)
                            .foregroundStyle(.secondary)
                    } else {
                        Label(
                            state.secondaryTGState.label,
                            systemImage: state.secondaryTGState.isConnected ? "checkmark.circle.fill" : "circle.dashed"
                        )
                        .foregroundStyle(statusColor(for: state.secondaryTGState))
                    }
                    Spacer()
                    if state.secondaryTGState.isConnected {
                        Button("Отключить", role: .destructive) {
                            Task { await state.disconnectSecondaryTelegram() }
                        }
                    }
                }

                if let notice = state.secondaryTGNotice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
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
                    .onChange(of: state.config.secondaryTelegram.allowProactiveMessages) { _, _ in
                        state.saveConfig()
                    }
                Toggle("Исходящие звонки пользователю", isOn: $bindable.config.secondaryTelegram.allowOutgoingCalls)
                    .onChange(of: state.config.secondaryTelegram.allowOutgoingCalls) { _, _ in
                        state.saveConfig()
                    }
                Toggle("Принимать входящие звонки от пользователя", isOn: $bindable.config.secondaryTelegram.allowIncomingCalls)
                    .onChange(of: state.config.secondaryTelegram.allowIncomingCalls) { _, _ in
                        state.saveConfig()
                    }

                secondaryAuthControls

                if state.secondaryTGState.isConnected {
                    Divider()

                    HStack(spacing: 10) {
                        Circle()
                            .fill(agentStatusColor)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Живой агент Telegram: \(state.telegramAgentState.label)")
                                .font(.subheadline.weight(.medium))
                            Text("Когда агент запущен, аккаунт постоянно держит статус «в сети» (online), отвечает на сообщения и голосовые, а также принимает и совершает звонки для \(state.config.secondaryTelegram.ownerUsernameOrID.isEmpty ? "всех личных чатов" : state.config.secondaryTelegram.ownerUsernameOrID).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if state.telegramAgentState.isRunning || state.telegramAgentState.isBusy {
                            Button("Остановить (офлайн)") {
                                state.stopTelegramAgent()
                            }
                            .buttonStyle(.glass)
                        } else {
                            Button("Запустить (в сети)") {
                                state.startTelegramAgent()
                            }
                            .buttonStyle(.glassProminent)
                        }
                    }

                    if state.telegramAgentState.isRunning {
                        HStack(spacing: 10) {
                            Image(systemName: state.telegramCallState.isInCall ? "phone.connection.fill" : "phone.fill")
                                .foregroundStyle(state.telegramCallState.isInCall ? .green : .secondary)
                            Text("Звонки: \(state.telegramCallState.label)")
                                .font(.caption)
                                .foregroundStyle(state.telegramCallState.isInCall ? .primary : .secondary)
                            Spacer()
                            if state.telegramCallState.isInCall {
                                Button("Завершить звонок", role: .destructive) {
                                    Task { await state.endActiveTelegramCall() }
                                }
                                .buttonStyle(.glass)
                            } else {
                                Button("Позвонить мне") {
                                    Task { await state.initiateCallToOwner(purpose: "Тестовый звонок из OpenBot, спросить как дела") }
                                }
                                .buttonStyle(.glass)
                                .disabled(!state.config.secondaryTelegram.allowOutgoingCalls || !state.realtimeValidation.isReady)
                            }
                        }
                    }

                    if !state.telegramAgentLogs.isEmpty {
                        ScrollView {
                            Text(state.telegramAgentLogs)
                                .font(.system(.caption2, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(minHeight: 60, maxHeight: 130)
                        .padding(8)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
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
                Text("Отдельный Telegram-аккаунт для агента (реальный MTProto). Код подтверждения обычно приходит в чат «Telegram» на устройстве, где уже открыт этот аккаунт. Сессия хранится в ~/Library/Application Support/OpenBot/sessions.")
            }

            // MARK: - Primary Account Context Plugin (Optional)
            Section {
                Toggle("Включить плагин основного аккаунта", isOn: $bindable.config.primaryTelegramPlugin.enabled)
                    .onChange(of: state.config.primaryTelegramPlugin.enabled) { _, enabled in
                        if !enabled {
                            Task { await state.disconnectPrimaryTelegram() }
                        }
                        state.saveConfig()
                    }

                if state.config.primaryTelegramPlugin.enabled {
                    HStack {
                        if state.primaryTGState.isBusy {
                            ProgressView()
                                .controlSize(.small)
                            Text(state.primaryTGState.label)
                                .foregroundStyle(.secondary)
                        } else {
                            Label(
                                state.primaryTGState.label,
                                systemImage: state.primaryTGState.isConnected ? "checkmark.circle.fill" : "eye"
                            )
                            .foregroundStyle(statusColor(for: state.primaryTGState))
                        }
                        Spacer()
                        if state.primaryTGState.isConnected {
                            Button("Отключить", role: .destructive) {
                                Task { await state.disconnectPrimaryTelegram() }
                            }
                        }
                    }

                    if let notice = state.primaryTGNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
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

            // MARK: - Live Task Progress in Telegram
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Формат выполнения задач в чате")
                            .font(.subheadline.weight(.medium))
                        Text("1) Короткий ответ «Хорошо, пару минут — сделаю и сообщу» → 2) Второе сообщение редактируется в реальном времени (фаза + последние 3 команды) → 3) После завершения временный статус удаляется.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await state.runTelegramLiveProgressDemo() }
                    } label: {
                        if state.isSimulatingTelegramTask {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Тест лайв-статуса", systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.glass)
                    .disabled(state.isSimulatingTelegramTask)
                }

                if !state.liveProgressMessages.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(state.liveProgressMessages) { msg in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(msg.text)
                                    .font(.callout)
                                    .textSelection(.enabled)
                                if msg.editCount > 0 {
                                    Text("отредактировано \(msg.editCount) раз · удалится после завершения")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            } header: {
                Text("Живой прогресс задач в Telegram")
            }
        }
        .formStyle(.grouped)
    }

    private func statusColor(for tgState: TelegramConnectionState) -> Color {
        switch tgState {
        case .connected: .green
        case .error, .missingCredentials: .orange
        case .awaitingCode, .awaitingTwoFactorPassword, .connecting: .blue
        case .disconnected: .secondary
        }
    }

    private var agentStatusColor: Color {
        switch state.telegramAgentState {
        case .online: .green
        case .starting: .blue
        case .error: .red
        case .stopped: .secondary
        }
    }

    @ViewBuilder
    private var secondaryAuthControls: some View {
        switch state.secondaryTGState {
        case .connecting:
            EmptyView()
        case .awaitingCode(_, _, let delivery, let length):
            VStack(alignment: .leading, spacing: 8) {
                if let delivery, !delivery.isEmpty {
                    Text(length != nil ? "\(delivery) (\(length!) цифр)" : delivery)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    TextField("Код из Telegram", text: $secondaryCodeInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Подтвердить код") {
                        let code = secondaryCodeInput
                        secondaryCodeInput = ""
                        Task { await state.submitSecondaryTelegramCode(code) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(secondaryCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Повторить код") {
                        Task { await state.startSecondaryTelegramAuth(forceSMS: false) }
                    }
                    .buttonStyle(.glass)

                    Button("Отмена") {
                        secondaryCodeInput = ""
                        state.cancelSecondaryTelegramAuth()
                    }
                }
            }
        case .awaitingTwoFactorPassword(_, let hint):
            VStack(alignment: .leading, spacing: 8) {
                if let hint, !hint.isEmpty {
                    Text("Подсказка пароля 2FA: \(hint)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    SecureField("Облачный пароль 2FA", text: $secondary2FAInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Войти") {
                        let pwd = secondary2FAInput
                        secondary2FAInput = ""
                        Task { await state.submitSecondaryTelegram2FA(pwd) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(secondary2FAInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Отмена") {
                        secondary2FAInput = ""
                        state.cancelSecondaryTelegramAuth()
                    }
                }
            }
        case .connected:
            EmptyView()
        default:
            Button("Подключить вторичный аккаунт") {
                let pendingHash = secondaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !pendingHash.isEmpty {
                    state.saveSecret(pendingHash, for: .secondaryTelegramAPIHash)
                    secondaryAPIHashInput = ""
                }
                Task { await state.startSecondaryTelegramAuth() }
            }
            .buttonStyle(.glassProminent)
        }
    }

    @ViewBuilder
    private var primaryAuthControls: some View {
        switch state.primaryTGState {
        case .connecting:
            EmptyView()
        case .awaitingCode(_, _, let delivery, let length):
            VStack(alignment: .leading, spacing: 8) {
                if let delivery, !delivery.isEmpty {
                    Text(length != nil ? "\(delivery) (\(length!) цифр)" : delivery)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    TextField("Код из Telegram", text: $primaryCodeInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Подтвердить код") {
                        let code = primaryCodeInput
                        primaryCodeInput = ""
                        Task { await state.submitPrimaryTelegramCode(code) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(primaryCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Повторить код") {
                        Task { await state.startPrimaryTelegramAuth(forceSMS: false) }
                    }
                    .buttonStyle(.glass)

                    Button("Отмена") {
                        primaryCodeInput = ""
                        state.cancelPrimaryTelegramAuth()
                    }
                }
            }
        case .awaitingTwoFactorPassword(_, let hint):
            VStack(alignment: .leading, spacing: 8) {
                if let hint, !hint.isEmpty {
                    Text("Подсказка пароля 2FA: \(hint)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    SecureField("Облачный пароль 2FA", text: $primary2FAInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Войти") {
                        let pwd = primary2FAInput
                        primary2FAInput = ""
                        Task { await state.submitPrimaryTelegram2FA(pwd) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(primary2FAInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Отмена") {
                        primary2FAInput = ""
                        state.cancelPrimaryTelegramAuth()
                    }
                }
            }
        case .connected:
            EmptyView()
        default:
            Button("Подключить основной аккаунт (read-only)") {
                let pendingHash = primaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !pendingHash.isEmpty {
                    state.saveSecret(pendingHash, for: .primaryTelegramAPIHash)
                    primaryAPIHashInput = ""
                }
                Task { await state.startPrimaryTelegramAuth() }
            }
            .buttonStyle(.glass)
        }
    }
}
