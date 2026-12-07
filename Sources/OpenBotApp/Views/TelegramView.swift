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
                        Button("Disconnect", role: .destructive) {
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
                        state.hasSecondaryTGHash ? "API Hash saved in Keychain" : "Secondary account API Hash",
                        text: $secondaryAPIHashInput
                    )
                    .textFieldStyle(.roundedBorder)

                    Button("Save to Keychain") {
                        state.saveSecret(secondaryAPIHashInput, for: .secondaryTelegramAPIHash)
                        secondaryAPIHashInput = ""
                    }
                    .disabled(secondaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                TextField("Agent account phone number (+...)", text: $bindable.config.secondaryTelegram.phoneNumber)
                    .textFieldStyle(.roundedBorder)

                TextField("Your @username or ID (who the agent messages & calls)", text: $bindable.config.secondaryTelegram.ownerUsernameOrID)
                    .textFieldStyle(.roundedBorder)

                Toggle("Proactive messages", isOn: $bindable.config.secondaryTelegram.allowProactiveMessages)
                    .onChange(of: state.config.secondaryTelegram.allowProactiveMessages) { _, _ in
                        state.saveConfig()
                    }
                Toggle("Outgoing calls to user", isOn: $bindable.config.secondaryTelegram.allowOutgoingCalls)
                    .onChange(of: state.config.secondaryTelegram.allowOutgoingCalls) { _, _ in
                        state.saveConfig()
                    }
                Toggle("Accept incoming calls from user", isOn: $bindable.config.secondaryTelegram.allowIncomingCalls)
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
                            Text("Live Telegram Agent: \(state.telegramAgentState.label)")
                                .font(.subheadline.weight(.medium))
                            Text("While running, the account stays continuously online, replies to messages and voice notes, and handles voice calls for \(state.config.secondaryTelegram.ownerUsernameOrID.isEmpty ? "all private chats" : state.config.secondaryTelegram.ownerUsernameOrID).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if state.telegramAgentState.isRunning || state.telegramAgentState.isBusy {
                            Button("Stop (Offline)") {
                                state.stopTelegramAgent()
                            }
                            .buttonStyle(.glass)
                        } else {
                            Button("Start (Online)") {
                                state.startTelegramAgent()
                            }
                            .buttonStyle(.glassProminent)
                        }
                    }

                    if state.telegramAgentState.isRunning {
                        HStack(spacing: 10) {
                            Image(systemName: state.telegramCallState.isInCall ? "phone.connection.fill" : "phone.fill")
                                .foregroundStyle(state.telegramCallState.isInCall ? .green : .secondary)
                            Text("Calls: \(state.telegramCallState.label)")
                                .font(.caption)
                                .foregroundStyle(state.telegramCallState.isInCall ? .primary : .secondary)
                            Spacer()
                            if state.telegramCallState.isInCall {
                                Button("End Call", role: .destructive) {
                                    Task { await state.endActiveTelegramCall() }
                                }
                                .buttonStyle(.glass)
                            } else {
                                Button("Call Me") {
                                    Task { await state.initiateCallToOwner(purpose: "Test call from OpenBot to check in") }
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
                    Text("Secondary Telegram Account (Agent Account)")
                    Spacer()
                    Text("CORE")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            } footer: {
                Text("Dedicated Telegram account for the agent (real MTProto). The verification code usually arrives in the 'Telegram' chat on a device where this account is already signed in. Sessions are stored in ~/Library/Application Support/OpenBot/sessions.")
            }

            // MARK: - Primary Account Context Plugin (Optional)
            Section {
                Toggle("Enable Primary Account Plugin", isOn: $bindable.config.primaryTelegramPlugin.enabled)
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
                            Button("Disconnect", role: .destructive) {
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

                    Toggle("Strict Read-Only Mode", isOn: $bindable.config.primaryTelegramPlugin.readOnlyEnforced)

                    TextField("Primary account API ID", text: $bindable.config.primaryTelegramPlugin.apiID)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        SecureField(
                            state.hasPrimaryTGHash ? "API Hash saved in Keychain" : "Primary account API Hash",
                            text: $primaryAPIHashInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("Save to Keychain") {
                            state.saveSecret(primaryAPIHashInput, for: .primaryTelegramAPIHash)
                            primaryAPIHashInput = ""
                        }
                        .disabled(primaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    TextField("Primary account phone number (+...)", text: $bindable.config.primaryTelegramPlugin.phoneNumber)
                        .textFieldStyle(.roundedBorder)

                    Stepper(
                        "Context depth per chat: \(state.config.primaryTelegramPlugin.maxContextMessagesPerChat) messages",
                        value: $bindable.config.primaryTelegramPlugin.maxContextMessagesPerChat,
                        in: 10...300,
                        step: 10
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Excluded chats & folders (never read by the agent)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack {
                            TextField("e.g., Banks, Saved Messages", text: $excludedChatInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Add") {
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
                    Text("Primary Telegram Account (Context)")
                    Spacer()
                    Text("PLUGIN")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            } footer: {
                Text("Optional plugin: lets the agent understand context from your main conversations. Runs in strict read-only mode by default.")
            }

            // MARK: - Live Task Progress in Telegram
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("In-Chat Task Execution Format")
                            .font(.subheadline.weight(.medium))
                        Text("1) Quick ack \"Sure, give me a couple of minutes — I'll get on it and report back\" → 2) Second message edits live (phase + last 3 commands) → 3) Temporary status deletes automatically when done.")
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
                            Label("Test Live Status", systemImage: "play.fill")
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
                                    Text("edited \(msg.editCount) times · auto-deletes on completion")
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
                Text("Live Task Progress in Telegram")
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
                    Text(length != nil ? "\(delivery) (\(length!) digits)" : delivery)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    TextField("Telegram code", text: $secondaryCodeInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Verify Code") {
                        let code = secondaryCodeInput
                        secondaryCodeInput = ""
                        Task { await state.submitSecondaryTelegramCode(code) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(secondaryCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Resend Code") {
                        Task { await state.startSecondaryTelegramAuth(forceSMS: false) }
                    }
                    .buttonStyle(.glass)

                    Button("Cancel") {
                        secondaryCodeInput = ""
                        state.cancelSecondaryTelegramAuth()
                    }
                }
            }
        case .awaitingTwoFactorPassword(_, let hint):
            VStack(alignment: .leading, spacing: 8) {
                if let hint, !hint.isEmpty {
                    Text("2FA password hint: \(hint)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    SecureField("2FA cloud password", text: $secondary2FAInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Sign In") {
                        let pwd = secondary2FAInput
                        secondary2FAInput = ""
                        Task { await state.submitSecondaryTelegram2FA(pwd) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(secondary2FAInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Cancel") {
                        secondary2FAInput = ""
                        state.cancelSecondaryTelegramAuth()
                    }
                }
            }
        case .connected:
            EmptyView()
        default:
            Button("Connect Secondary Account") {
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
                    Text(length != nil ? "\(delivery) (\(length!) digits)" : delivery)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    TextField("Telegram code", text: $primaryCodeInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Verify Code") {
                        let code = primaryCodeInput
                        primaryCodeInput = ""
                        Task { await state.submitPrimaryTelegramCode(code) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(primaryCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Resend Code") {
                        Task { await state.startPrimaryTelegramAuth(forceSMS: false) }
                    }
                    .buttonStyle(.glass)

                    Button("Cancel") {
                        primaryCodeInput = ""
                        state.cancelPrimaryTelegramAuth()
                    }
                }
            }
        case .awaitingTwoFactorPassword(_, let hint):
            VStack(alignment: .leading, spacing: 8) {
                if let hint, !hint.isEmpty {
                    Text("2FA password hint: \(hint)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    SecureField("2FA cloud password", text: $primary2FAInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Sign In") {
                        let pwd = primary2FAInput
                        primary2FAInput = ""
                        Task { await state.submitPrimaryTelegram2FA(pwd) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(primary2FAInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Cancel") {
                        primary2FAInput = ""
                        state.cancelPrimaryTelegramAuth()
                    }
                }
            }
        case .connected:
            EmptyView()
        default:
            Button("Connect Primary Account (read-only)") {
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
