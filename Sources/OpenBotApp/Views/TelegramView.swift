import OpenBotCore
import SwiftUI

struct TelegramView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    // Secondary (Agent) Account transient inputs
    @State private var secondaryAPIHashInput: String = ""
    @State private var secondaryCodeInput: String = ""
    @State private var secondary2FAInput: String = ""

    // Primary (Context Plugin) Account transient inputs
    @State private var primaryAPIHashInput: String = ""
    @State private var primaryCodeInput: String = ""
    @State private var primary2FAInput: String = ""
    @State private var excludedChatInput: String = ""

    // Confirmation alert before enabling external guest communication mode
    @State private var showEnableGuestAccessWarning: Bool = false

    var body: some View {
        OBPageContainer {
            OBPageHeader(
                title: "Telegram",
                subtitle: SidebarSection.telegram.subtitle,
                icon: "paperplane.fill"
            ) {
                OBStatusBadge(
                    text: state.telegramAgentState.isRunning ? "Daemon Online" : state.secondaryTGState.label,
                    color: state.telegramAgentState.isRunning ? OBColor.positive : statusColor(for: state.secondaryTGState),
                    isLive: state.telegramAgentState.isRunning
                )
            }

            secondaryAccountSection
            guestAccessSection
            dailyAnalysisSection
            proactiveLoopsSection
            primaryContextSection
            liveProgressSection
        }
        .alert("Enable Guest Communication Mode?", isPresented: $showEnableGuestAccessWarning) {
            Button("Cancel", role: .cancel) {}
            Button("Enable Guest Mode", role: .destructive) {
                state.setGuestAccessEnabled(true)
            }
        } message: {
            Text("External Telegram users will be able to trigger approval notifications and, once approved, chat with OpenBot using your AI API budget. Even though guests run in an isolated sandbox without tool access, external messages still carry prompt-injection, spam, and unexpected API cost risks. Enable only if you intend to let other people message your bot.")
        }
    }

    // MARK: - Secondary Telegram Account (Core)

    private var secondaryAccountSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Secondary Telegram Account (Agent)",
            footer: "Dedicated MTProto account for the agent. Verification codes arrive in the Telegram service chat on a signed-in device. Sessions live in ~/Library/Application Support/OpenBot/sessions.",
            trailing: {
                OBTag(text: "Core")
            }
        ) {
            OBRow(title: "Session Status") {
                HStack(spacing: 10) {
                    if state.secondaryTGState.isBusy {
                        ProgressView().controlSize(.small)
                        Text(state.secondaryTGState.label)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    } else {
                        OBStatusBadge(
                            text: state.secondaryTGState.label,
                            color: statusColor(for: state.secondaryTGState)
                        )
                    }

                    if state.secondaryTGState.isConnected {
                        Button("Disconnect", role: .destructive) {
                            Task { await state.disconnectSecondaryTelegram() }
                        }
                        .buttonStyle(.obDestructive(compact: true))
                    }
                }
            }

            if let notice = state.secondaryTGNotice, !notice.isEmpty {
                OBInlineNotice(message: notice, tone: .critical)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }

            OBDivider()

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("API ID (my.telegram.org)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("12345678", text: $bindable.config.secondaryTelegram.apiID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Agent Phone Number")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("+...", text: $bindable.config.secondaryTelegram.phoneNumber)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            OBDivider()

            OBFieldGroup(
                label: "API Hash (macOS Keychain)",
                badge: state.hasSecondaryTGHash ? "Saved" : nil,
                badgeColor: OBColor.positive
            ) {
                HStack(spacing: 8) {
                    SecureField(
                        state.hasSecondaryTGHash ? "API Hash stored in Keychain — enter new value to replace" : "Secondary account API Hash",
                        text: $secondaryAPIHashInput
                    )
                    .textFieldStyle(.roundedBorder)

                    Button("Save Key") {
                        state.saveSecret(secondaryAPIHashInput, for: .secondaryTelegramAPIHash)
                        secondaryAPIHashInput = ""
                    }
                    .buttonStyle(.obSecondary)
                    .disabled(secondaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            OBDivider()

            OBFieldGroup(
                label: "Owner Numeric Telegram User ID (Required)",
                helper: "Strictly numeric Telegram User ID (e.g. 123456789). Usernames are never accepted for owner authorization to prevent username-takeover impersonation."
            ) {
                TextField("123456789", text: $bindable.config.secondaryTelegram.ownerUsernameOrID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onChange(of: state.config.secondaryTelegram.ownerUsernameOrID) { _, _ in
                        state.saveConfig()
                    }
            }

            if !state.config.secondaryTelegram.ownerUsernameOrID.isEmpty,
               OwnerIdentityVerifier.parseNumericOwnerID(state.config.secondaryTelegram.ownerUsernameOrID) == nil {
                OBInlineNotice(
                    message: "Owner ID must be strictly numeric (no @username). Until a numeric Telegram User ID is set, all incoming messages are treated as untrusted external guests.",
                    tone: .critical
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }

            OBDivider()

            OBRow(title: "Proactive messages", subtitle: "Allow the agent to initiate Telegram check-ins") {
                Toggle("Proactive messages", isOn: $bindable.config.secondaryTelegram.allowProactiveMessages)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.secondaryTelegram.allowProactiveMessages) { _, _ in
                        state.saveConfig()
                    }
            }

            OBDivider()

            OBRow(title: "Outgoing calls to user") {
                Toggle("Outgoing calls to user", isOn: $bindable.config.secondaryTelegram.allowOutgoingCalls)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.secondaryTelegram.allowOutgoingCalls) { _, _ in
                        state.saveConfig()
                    }
            }

            OBDivider()

            OBRow(title: "Accept incoming calls from user") {
                Toggle("Accept incoming calls from user", isOn: $bindable.config.secondaryTelegram.allowIncomingCalls)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.secondaryTelegram.allowIncomingCalls) { _, _ in
                        state.saveConfig()
                    }
            }

            OBDivider()

            OBRow(
                title: "Block calls from non-owners",
                subtitle: "Actively decline incoming calls from anyone other than the verified owner"
            ) {
                Toggle("Block calls from non-owners", isOn: $bindable.config.secondaryTelegram.restrictCallsToOwnerOnly)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.secondaryTelegram.restrictCallsToOwnerOnly) { _, _ in
                        state.saveConfig()
                    }
            }

            OBDivider()

            OBRow(
                title: "Enforce Telegram call privacy (MTProto)",
                subtitle: "Applies account.setPrivacy for PhoneCall & PhoneP2P when calls are disabled or owner-only"
            ) {
                HStack(spacing: 10) {
                    if state.telegramAgentState.isRunning {
                        Button("Sync Privacy") {
                            Task { await state.syncTelegramCallPrivacyNow() }
                        }
                        .buttonStyle(.obSecondary(compact: true))
                    }
                    Toggle("Enforce Telegram call privacy", isOn: $bindable.config.secondaryTelegram.enforceTelegramCallPrivacy)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.secondaryTelegram.enforceTelegramCallPrivacy) { _, _ in
                            state.saveConfig()
                        }
                }
            }

            OBDivider()

            OBRow(
                title: "Auto-sync OpenBot avatar & birthday",
                subtitle: "Sets the agent's Telegram photo to the OpenBot logo and birthday to \(state.config.secondaryTelegram.profileBirthday.displayString)"
            ) {
                HStack(spacing: 10) {
                    if state.telegramAgentState.isRunning {
                        Button(state.isSyncingProfileIdentity ? "Syncing..." : "Sync Profile") {
                            Task { await state.syncAgentProfileIdentityIfNeeded(force: true) }
                        }
                        .buttonStyle(.obSecondary(compact: true))
                        .disabled(state.isSyncingProfileIdentity)
                    }
                    Toggle("Auto-sync profile identity", isOn: $bindable.config.secondaryTelegram.autoSyncProfileIdentity)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.secondaryTelegram.autoSyncProfileIdentity) { _, _ in
                            state.saveConfig()
                        }
                }
            }

            if !state.secondaryTGState.isConnected {
                OBDivider()
                secondaryAuthControls
                    .padding(16)
            } else {
                OBDivider()

                // Live Daemon Control
                OBRow(
                    title: "Live Telegram Agent",
                    subtitle: "Keeps the account online, replies to messages and voice notes, and handles calls for \(state.config.secondaryTelegram.ownerUsernameOrID.isEmpty ? "all private chats" : state.config.secondaryTelegram.ownerUsernameOrID)."
                ) {
                    HStack(spacing: 10) {
                        OBStatusBadge(
                            text: state.telegramAgentState.label,
                            color: agentStatusColor,
                            isLive: state.telegramAgentState.isRunning
                        )

                        if state.telegramAgentState.isRunning || state.telegramAgentState.isBusy {
                            Button("Stop Agent") {
                                state.stopTelegramAgent()
                            }
                            .buttonStyle(.obSecondary)
                        } else {
                            Button("Start Agent") {
                                state.startTelegramAgent()
                            }
                            .buttonStyle(.obPrimary)
                        }
                    }
                }

                if state.telegramAgentState.isRunning {
                    OBDivider()

                    OBRow(
                        title: "Voice Calls",
                        subtitle: state.telegramCallState.label
                    ) {
                        if state.telegramCallState.isInCall {
                            Button("End Call", role: .destructive) {
                                Task { await state.endActiveTelegramCall() }
                            }
                            .buttonStyle(.obDestructive)
                        } else {
                            Button("Call Me") {
                                Task { await state.initiateCallToOwner(purpose: "Test call from OpenBot to check in") }
                            }
                            .buttonStyle(.obSecondary)
                            .disabled(!state.config.secondaryTelegram.allowOutgoingCalls || !state.realtimeValidation.isReady)
                        }
                    }
                }

                if !state.telegramAgentLogs.isEmpty {
                    OBDivider()

                    OBConsoleBox(
                        title: "Agent Daemon Logs",
                        text: state.telegramAgentLogs,
                        minHeight: 72,
                        maxHeight: 150
                    )
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Zero-Trust External Users & Guest Access

    private var guestAccessSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "External Users & Guest Isolation",
            footer: "Disabled by default so OpenBot only responds to the verified owner. When enabled, unknown senders never reach the LLM — OpenBot notifies you for approval, and approved guests run in an isolated sandbox (no Mac/VM/memory/connector tools) guarded by the Decision Model and daily spend limits. Manage from Telegram with /users.",
            trailing: {
                if state.config.guestAccess.enabled {
                    OBTag(
                        text: "\(state.externalUsers.filter { $0.status == .approved }.count) Approved",
                        tint: OBColor.warning
                    )
                } else {
                    OBTag(text: "Disabled")
                }
            }
        ) {
            OBRow(
                title: "Guest communication mode",
                subtitle: "Allow OpenBot to handle non-owner Telegram messages, request approval, and chat with approved guests"
            ) {
                Toggle(
                    "Guest communication mode",
                    isOn: Binding(
                        get: { state.config.guestAccess.enabled },
                        set: { newValue in
                            if newValue {
                                showEnableGuestAccessWarning = true
                            } else {
                                state.setGuestAccessEnabled(false)
                            }
                        }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
            }

            if !state.config.guestAccess.enabled {
                OBInlineNotice(
                    message: "Guest mode is disabled. All Telegram messages from non-owner accounts are completely ignored.",
                    tone: .info
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            } else {
                OBInlineNotice(
                    message: "Guest mode is active. Unknown senders can trigger approval prompts and approved guests consume your AI API budget.",
                    tone: .warning
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                OBDivider()

                OBRow(
                    title: "Notify owner on unknown messages",
                    subtitle: "Send a sanitized preview to your Telegram chat with quick /users approve or deny commands"
                ) {
                    Toggle("Notify owner", isOn: $bindable.config.guestAccess.notifyOwnerOnUnknownMessage)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.guestAccess.notifyOwnerOnUnknownMessage) { _, _ in
                            state.saveConfig()
                        }
                }

                OBDivider()

                OBRow(
                    title: "Fail-closed if Decision Guard fails",
                    subtitle: "Block guest messages if the Decision API is unreachable instead of falling back to local heuristics"
                ) {
                    Toggle("Fail-closed", isOn: $bindable.config.guestAccess.failClosedOnDecisionError)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.guestAccess.failClosedOnDecisionError) { _, _ in
                            state.saveConfig()
                        }
                }

                OBDivider()

                OBFieldGroup(
                    label: "Guest Model Override (Optional)",
                    helper: "Leave blank to use the low-cost Background Model (\(state.config.ai.backgroundModel))."
                ) {
                    TextField(state.config.ai.backgroundModel, text: $bindable.config.guestAccess.guestModelOverride)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onSubmit { state.saveConfig() }
                }

                if !state.externalUsers.isEmpty {
                    ForEach(state.externalUsers) { user in
                        OBDivider()
                        OBRow(
                            title: user.formattedIdentity,
                            subtitle: "\(user.status.displayName) · \(user.tier.displayName) · Today: \(String(format: "$%.3f/$%.2f", user.dailyUsage.estimatedCostUSD, user.limits.dailyBudgetUSD)) (\(user.dailyUsage.messagesCount)/\(user.limits.dailyMaxMessages) msgs) · Strikes: \(user.strikeCount)"
                        ) {
                            HStack(spacing: 6) {
                                if user.status != .approved {
                                    Button("Basic") {
                                        state.approveExternalUser(id: user.senderID, tier: .basic)
                                    }
                                    .buttonStyle(.obSecondary(compact: true))

                                    Button("Trusted") {
                                        state.approveExternalUser(id: user.senderID, tier: .trusted, replyMode: .onBehalfOfOwner)
                                    }
                                    .buttonStyle(.obPrimary(compact: true))
                                } else {
                                    Button("Revoke", role: .destructive) {
                                        state.revokeExternalUser(id: user.senderID)
                                    }
                                    .buttonStyle(.obDestructive(compact: true))
                                }

                                if user.status != .blocked {
                                    Button("Block", role: .destructive) {
                                        Task { await state.blockExternalUser(id: user.senderID) }
                                    }
                                    .buttonStyle(.obSecondary(compact: true))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Daily Analysis (Twice-Daily Capture Audit)

    private var dailyAnalysisSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Daily Analysis",
            footer: "Built-in twice-daily capture audit. Each sweep reviews everything since the previous sweep across your OpenBot chats (plus personal Telegram, mail and calendar when enabled), records promises, facts and habits that would otherwise be lost, prepares forgotten commitments, and stays silent unless you need to act. If the Mac is asleep or off, one catch-up sweep runs at the next opportunity. The two system loops appear in Proactive Loops below; deleting one is respected — turn this off and on again to recreate it.",
            trailing: {
                OBTag(text: "System")
            }
        ) {
            OBRow(
                title: "Enable Daily Analysis",
                subtitle: "Recommended: sweep at \(state.config.dailyAnalysis.timesSummary) — record what the day contained before it is forgotten"
            ) {
                Toggle("Enable Daily Analysis", isOn: $bindable.config.dailyAnalysis.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.dailyAnalysis.enabled) { _, _ in
                        state.applyDailyAnalysisEnabledToggle()
                    }
            }

            if state.config.dailyAnalysis.enabled {
                OBDivider()

                OBRow(
                    title: "Morning Sweep",
                    subtitle: dailyLoopStatusSubtitle(for: .morning, fallbackTime: "Sweep the overnight window every morning")
                ) {
                    DatePicker("Morning sweep time", selection: morningTimeBinding, displayedComponents: [.hourAndMinute])
                        .labelsHidden()
                }

                OBDivider()

                OBRow(
                    title: "Evening Sweep",
                    subtitle: dailyLoopStatusSubtitle(for: .evening, fallbackTime: "Sweep today's conversations every evening")
                ) {
                    DatePicker("Evening sweep time", selection: eveningTimeBinding, displayedComponents: [.hourAndMinute])
                        .labelsHidden()
                }
            } else {
                OBDivider()
                OBRow(
                    title: "Daily Analysis is off",
                    subtitle: "The system sweep loops are paused. Turn this on to resume recording promises, facts and habits twice a day."
                ) {
                    EmptyView()
                }
            }
        }
    }

    private func dailyLoopStatusSubtitle(for kind: DailyAnalysisLoopFactory.SweepKind, fallbackTime: String) -> String {
        guard let loop = state.proactiveLoops.first(where: { DailyAnalysisLoopFactory.systemKind(of: $0) == kind }) else {
            return fallbackTime
        }
        guard loop.enabled else {
            return "Paused in Proactive Loops · \(fallbackTime)"
        }
        if let nextRunAt = loop.nextRunAt {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            return "Next sweep \(formatter.string(from: nextRunAt)) · Runs: \(loop.runCount)"
        }
        return fallbackTime
    }

    private func timeDate(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    private var morningTimeBinding: Binding<Date> {
        Binding(
            get: {
                timeDate(
                    hour: state.config.dailyAnalysis.morningHour,
                    minute: state.config.dailyAnalysis.morningMinute
                )
            },
            set: { newValue in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                state.config.dailyAnalysis.morningHour = comps.hour ?? 9
                state.config.dailyAnalysis.morningMinute = comps.minute ?? 0
                state.applyDailyAnalysisTimeChange()
            }
        )
    }

    private var eveningTimeBinding: Binding<Date> {
        Binding(
            get: {
                timeDate(
                    hour: state.config.dailyAnalysis.eveningHour,
                    minute: state.config.dailyAnalysis.eveningMinute
                )
            },
            set: { newValue in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                state.config.dailyAnalysis.eveningHour = comps.hour ?? 21
                state.config.dailyAnalysis.eveningMinute = comps.minute ?? 0
                state.applyDailyAnalysisTimeChange()
            }
        )
    }

    // MARK: - Proactive Loops & Scheduled Tasks

    private var proactiveLoopsSection: some View {
        OBSection(
            "Proactive Loops & Timers",
            footer: "Scheduled background tasks and reminders created by you or the agent (agent_turn loops require explicit confirmation). Manage from Telegram with /loops or stop all immediately with /loops stopall.",
            trailing: {
                HStack(spacing: 8) {
                    if state.proactiveLoops.contains(where: \.enabled) {
                        Button("Pause All", role: .destructive) {
                            state.pauseAllProactiveLoops()
                        }
                        .buttonStyle(.obDestructive(compact: true))
                    }
                    OBTag(text: "\(state.proactiveLoops.filter(\.enabled).count) Active")
                }
            }
        ) {
            if state.proactiveLoops.isEmpty {
                OBRow(
                    title: "No proactive loops scheduled",
                    subtitle: "Ask OpenBot in Telegram to set a timer, daily briefing, or recurring background check."
                ) {
                    EmptyView()
                }
            } else {
                ForEach(Array(state.proactiveLoops.enumerated()), id: \.element.id) { index, loop in
                    if index > 0 { OBDivider() }
                    OBRow(
                        title: "\(loop.name) (\(loop.id))",
                        subtitle: "\(loop.schedule.summary) · \(loop.actionMode.displayName) · Runs: \(loop.runCount)\(loop.lastStatus.map { " · \($0)" } ?? "")"
                    ) {
                        HStack(spacing: 6) {
                            Button("Run") {
                                Task { await state.runProactiveLoopNow(id: loop.id) }
                            }
                            .buttonStyle(.obSecondary(compact: true))

                            Button(loop.enabled ? "Pause" : "Resume") {
                                state.toggleProactiveLoop(id: loop.id, enabled: !loop.enabled)
                            }
                            .buttonStyle(.obSecondary(compact: true))

                            Button("Delete", role: .destructive) {
                                state.deleteProactiveLoop(id: loop.id)
                            }
                            .buttonStyle(.obDestructive(compact: true))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Primary Account Context Plugin

    private var primaryContextSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Primary Telegram Account (Context)",
            footer: "Optional plugin that lets the agent read recent context from your personal chats. Strict read-only mode is enabled by default.",
            trailing: {
                OBTag(text: "Plugin")
            }
        ) {
            OBRow(
                title: "Enable Primary Account Plugin",
                subtitle: "Read conversation context without sending messages from your personal account"
            ) {
                Toggle("Enable Primary Account Plugin", isOn: $bindable.config.primaryTelegramPlugin.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.primaryTelegramPlugin.enabled) { _, enabled in
                        if !enabled {
                            Task { await state.disconnectPrimaryTelegram() }
                        }
                        state.saveConfig()
                    }
            }

            if state.config.primaryTelegramPlugin.enabled {
                OBDivider()

                OBRow(title: "Connection Status") {
                    HStack(spacing: 10) {
                        if state.primaryTGState.isBusy {
                            ProgressView().controlSize(.small)
                            Text(state.primaryTGState.label)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        } else {
                            OBStatusBadge(
                                text: state.primaryTGState.label,
                                color: statusColor(for: state.primaryTGState)
                            )
                        }

                        if state.primaryTGState.isConnected {
                            Button("Disconnect", role: .destructive) {
                                Task { await state.disconnectPrimaryTelegram() }
                            }
                            .buttonStyle(.obDestructive(compact: true))
                        }
                    }
                }

                if let notice = state.primaryTGNotice, !notice.isEmpty {
                    OBInlineNotice(message: notice, tone: .critical)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }

                OBDivider()

                OBRow(title: "Strict Read-Only Mode", subtitle: "Blocks all outgoing actions on the primary session") {
                    Toggle("Strict Read-Only Mode", isOn: $bindable.config.primaryTelegramPlugin.readOnlyEnforced)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.primaryTelegramPlugin.readOnlyEnforced) { _, _ in
                            state.saveConfig()
                        }
                }

                OBDivider()

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Primary API ID")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("API ID", text: $bindable.config.primaryTelegramPlugin.apiID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Primary Phone Number")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("+...", text: $bindable.config.primaryTelegramPlugin.phoneNumber)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                OBDivider()

                OBFieldGroup(
                    label: "Primary API Hash (macOS Keychain)",
                    badge: state.hasPrimaryTGHash ? "Saved" : nil,
                    badgeColor: OBColor.positive
                ) {
                    HStack(spacing: 8) {
                        SecureField(
                            state.hasPrimaryTGHash ? "API Hash stored in Keychain" : "Primary account API Hash",
                            text: $primaryAPIHashInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("Save Key") {
                            state.saveSecret(primaryAPIHashInput, for: .primaryTelegramAPIHash)
                            primaryAPIHashInput = ""
                        }
                        .buttonStyle(.obSecondary)
                        .disabled(primaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Context Time Period",
                    subtitle: "How far back the agent may read messages from your personal account"
                ) {
                    Picker("Context Time Period", selection: $bindable.config.primaryTelegramPlugin.contextPeriod) {
                        ForEach(PrimaryTelegramContextPeriod.allCases) { period in
                            Text(period.displayName).tag(period)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 220)
                    .onChange(of: state.config.primaryTelegramPlugin.contextPeriod) { _, _ in
                        state.saveConfig()
                    }
                }

                if state.config.primaryTelegramPlugin.contextPeriod == .customDays {
                    OBDivider()

                    OBRow(
                        title: "Custom Lookback Window",
                        subtitle: "Allow reading messages from the last N days"
                    ) {
                        let days = state.config.primaryTelegramPlugin.customContextPeriodDays
                        Stepper(
                            days == 1 ? "1 day" : "\(days) days",
                            value: $bindable.config.primaryTelegramPlugin.customContextPeriodDays,
                            in: PrimaryTelegramPluginConfig.minCustomPeriodDays...PrimaryTelegramPluginConfig.maxCustomPeriodDays,
                            step: 1
                        )
                        .font(.system(size: 13).monospacedDigit())
                        .onChange(of: state.config.primaryTelegramPlugin.customContextPeriodDays) { _, _ in
                            state.saveConfig()
                        }
                    }
                }

                OBDivider()

                OBRow(
                    title: "Unlimited Messages per Chat",
                    subtitle: "Allow pulling any number of messages within the selected time period"
                ) {
                    Toggle("Unlimited Messages per Chat", isOn: $bindable.config.primaryTelegramPlugin.unlimitedContextMessages)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.config.primaryTelegramPlugin.unlimitedContextMessages) { _, _ in
                            state.saveConfig()
                        }
                }

                if !state.config.primaryTelegramPlugin.unlimitedContextMessages {
                    OBDivider()

                    OBFieldGroup(label: "Max Messages per Chat") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Stepper(
                                    "\(state.config.primaryTelegramPlugin.maxContextMessagesPerChat) messages",
                                    value: $bindable.config.primaryTelegramPlugin.maxContextMessagesPerChat,
                                    in: 10...PrimaryTelegramPluginConfig.maxConfigurableMessagesPerChat,
                                    step: 10
                                )
                                .font(.system(size: 13).monospacedDigit())
                                .onChange(of: state.config.primaryTelegramPlugin.maxContextMessagesPerChat) { _, _ in
                                    state.saveConfig()
                                }

                                Spacer()
                            }

                            HStack(spacing: 6) {
                                Text("Quick presets:")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                ForEach([20, 50, 100, 250, 500, 1000], id: \.self) { preset in
                                    let isSelected = state.config.primaryTelegramPlugin.maxContextMessagesPerChat == preset
                                    Button("\(preset)") {
                                        state.config.primaryTelegramPlugin.maxContextMessagesPerChat = preset
                                        state.saveConfig()
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium).monospacedDigit())
                                    .foregroundStyle(isSelected ? OBColor.accent : .secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                            .fill(isSelected ? OBColor.accent.opacity(0.14) : OBColor.surfaceSubtle(scheme))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                            .strokeBorder(isSelected ? OBColor.accent.opacity(0.45) : OBColor.border(scheme), lineWidth: 0.75)
                                    )
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text("Active scope: \(state.config.primaryTelegramPlugin.contextScopeSummary)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, state.config.primaryTelegramPlugin.unlimitedContextMessages && state.config.primaryTelegramPlugin.contextPeriod == .allTime ? 8 : 12)

                if state.config.primaryTelegramPlugin.unlimitedContextMessages && state.config.primaryTelegramPlugin.contextPeriod == .allTime {
                    OBInlineNotice(
                        message: "Tip: Combine Unlimited Messages with a period like Last 30 Days to keep queries fast and focused. A safety ceiling of 5,000 messages per query still applies.",
                        tone: .info
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }

                OBDivider()

                OBFieldGroup(label: "Excluded Chats & Folders (never read)") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("e.g., Banks, Saved Messages", text: $excludedChatInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Add Exclusion") {
                                let trimmed = excludedChatInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                if !state.config.primaryTelegramPlugin.excludedChatFilters.contains(trimmed) {
                                    state.config.primaryTelegramPlugin.excludedChatFilters.append(trimmed)
                                    state.saveConfig()
                                }
                                excludedChatInput = ""
                            }
                            .buttonStyle(.obSecondary)
                            .disabled(excludedChatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if !state.config.primaryTelegramPlugin.excludedChatFilters.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(state.config.primaryTelegramPlugin.excludedChatFilters, id: \.self) { item in
                                        HStack(spacing: 5) {
                                            Text(item)
                                                .font(.system(size: 11.5, weight: .medium))
                                            Button {
                                                state.config.primaryTelegramPlugin.excludedChatFilters.removeAll { $0 == item }
                                                state.saveConfig()
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Remove \(item)")
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                                .fill(OBColor.surfaceSubtle(scheme))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                if !state.primaryTGState.isConnected {
                    OBDivider()
                    primaryAuthControls
                        .padding(16)
                }
            }
        }
    }

    // MARK: - Live Task Progress Preview

    private var liveProgressSection: some View {
        OBSection("Live Task Progress Format") {
            OBRow(
                title: "In-Chat Status Updates",
                subtitle: "1) Instant ack message → 2) Live-edited progress message with phase and last 3 commands → 3) Temporary status auto-deletes on completion."
            ) {
                Button {
                    Task { await state.runTelegramLiveProgressDemo() }
                } label: {
                    if state.isSimulatingTelegramTask {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Simulating")
                        }
                    } else {
                        Label("Run Preview", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.obSecondary)
                .disabled(state.isSimulatingTelegramTask)
            }

            if !state.liveProgressMessages.isEmpty {
                OBDivider()

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(state.liveProgressMessages) { msg in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(msg.text)
                                .font(.system(size: 12.5))
                                .lineSpacing(2)
                                .textSelection(.enabled)

                            if msg.editCount > 0 {
                                Text("Edited \(msg.editCount) times · auto-deletes on completion")
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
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

    // MARK: - Auth Controls

    @ViewBuilder
    private var secondaryAuthControls: some View {
        switch state.secondaryTGState {
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Connecting to Telegram MTProto...")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
        case .awaitingCode(_, _, let delivery, let length):
            VStack(alignment: .leading, spacing: 8) {
                if let delivery, !delivery.isEmpty {
                    Text(length != nil ? "\(delivery) (\(length!) digits)" : delivery)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    TextField("Verification code", text: $secondaryCodeInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                    Button("Verify Code") {
                        let code = secondaryCodeInput
                        secondaryCodeInput = ""
                        Task { await state.submitSecondaryTelegramCode(code) }
                    }
                    .buttonStyle(.obPrimary)
                    .disabled(secondaryCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Resend") {
                        Task { await state.startSecondaryTelegramAuth(forceSMS: false) }
                    }
                    .buttonStyle(.obSecondary)

                    Button("Cancel") {
                        secondaryCodeInput = ""
                        state.cancelSecondaryTelegramAuth()
                    }
                    .buttonStyle(.obSecondary)
                }
            }
        case .awaitingTwoFactorPassword(_, let hint):
            VStack(alignment: .leading, spacing: 8) {
                if let hint, !hint.isEmpty {
                    Text("2FA password hint: \(hint)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    SecureField("2FA cloud password", text: $secondary2FAInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Sign In") {
                        let pwd = secondary2FAInput
                        secondary2FAInput = ""
                        Task { await state.submitSecondaryTelegram2FA(pwd) }
                    }
                    .buttonStyle(.obPrimary)
                    .disabled(secondary2FAInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Cancel") {
                        secondary2FAInput = ""
                        state.cancelSecondaryTelegramAuth()
                    }
                    .buttonStyle(.obSecondary)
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
            .buttonStyle(.obPrimary)
        }
    }

    @ViewBuilder
    private var primaryAuthControls: some View {
        switch state.primaryTGState {
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Connecting primary account...")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
        case .awaitingCode(_, _, let delivery, let length):
            VStack(alignment: .leading, spacing: 8) {
                if let delivery, !delivery.isEmpty {
                    Text(length != nil ? "\(delivery) (\(length!) digits)" : delivery)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    TextField("Verification code", text: $primaryCodeInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                    Button("Verify Code") {
                        let code = primaryCodeInput
                        primaryCodeInput = ""
                        Task { await state.submitPrimaryTelegramCode(code) }
                    }
                    .buttonStyle(.obPrimary)
                    .disabled(primaryCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Resend") {
                        Task { await state.startPrimaryTelegramAuth(forceSMS: false) }
                    }
                    .buttonStyle(.obSecondary)

                    Button("Cancel") {
                        primaryCodeInput = ""
                        state.cancelPrimaryTelegramAuth()
                    }
                    .buttonStyle(.obSecondary)
                }
            }
        case .awaitingTwoFactorPassword(_, let hint):
            VStack(alignment: .leading, spacing: 8) {
                if let hint, !hint.isEmpty {
                    Text("2FA password hint: \(hint)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    SecureField("2FA cloud password", text: $primary2FAInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Sign In") {
                        let pwd = primary2FAInput
                        primary2FAInput = ""
                        Task { await state.submitPrimaryTelegram2FA(pwd) }
                    }
                    .buttonStyle(.obPrimary)
                    .disabled(primary2FAInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Cancel") {
                        primary2FAInput = ""
                        state.cancelPrimaryTelegramAuth()
                    }
                    .buttonStyle(.obSecondary)
                }
            }
        case .connected:
            EmptyView()
        default:
            Button("Connect Primary Account (Read-Only)") {
                let pendingHash = primaryAPIHashInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !pendingHash.isEmpty {
                    state.saveSecret(pendingHash, for: .primaryTelegramAPIHash)
                    primaryAPIHashInput = ""
                }
                Task { await state.startPrimaryTelegramAuth() }
            }
            .buttonStyle(.obSecondary)
        }
    }

    // MARK: - Status Colors

    private func statusColor(for tgState: TelegramConnectionState) -> Color {
        switch tgState {
        case .connected: OBColor.positive
        case .error, .missingCredentials: OBColor.warning
        case .awaitingCode, .awaitingTwoFactorPassword, .connecting: OBColor.info
        case .disconnected: .secondary
        }
    }

    private var agentStatusColor: Color {
        switch state.telegramAgentState {
        case .online: OBColor.positive
        case .starting: OBColor.info
        case .error: OBColor.critical
        case .stopped: .secondary
        }
    }
}
