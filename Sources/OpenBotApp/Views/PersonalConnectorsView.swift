import OpenBotCore
import SwiftUI

private enum ConnectorPreviewTab: String, CaseIterable, Identifiable {
    case mail = "Mail"
    case calendar = "Calendar"
    case notes = "Notes"

    var id: String { rawValue }
}

struct PersonalConnectorsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    @State private var googleClientSecretInput: String = ""
    @OBReducedMotion private var previewReduced
    @State private var previewTab: ConnectorPreviewTab = .mail

    var body: some View {
        @Bindable var bindableState = state

        OBPageContainer {
            OBPageHeader(
                title: "Mail, Calendar & Notes",
                subtitle: "Apple Mail, Calendar, Notes, Gmail, and Google Calendar"
            ) {
                HStack(spacing: 10) {
                    OBStatusBadge(
                        text: headerStatusText,
                        color: headerStatusColor
                    )

                    Button {
                        Task { await state.syncPersonalConnectors() }
                    } label: {
                        HStack(spacing: 6) {
                            if state.isSyncingConnectors {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                OBImage(name: "arrow.triangle.2.circlepath")
                            }
                            Text(state.isSyncingConnectors ? "Syncing..." : "Sync Now")
                        }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(!state.config.personalConnectorsPlugin.enabled || state.isSyncingConnectors)
                }
            }

            if let message = state.connectorsStatusMessage, !message.isEmpty {
                OBInlineNotice(
                    message: message,
                    tone: state.connectorWarnings.isEmpty ? .info : .warning
                ) {
                    state.connectorsStatusMessage = nil
                }
            }

            // MARK: - General & Safety

            OBSection(
                "Plugin & Safety",
                footer: "All sources are read-only by default. Telegram commands `/mail`, `/calendar`, and `/notes` query enabled sources directly."
            ) {
                OBRow(
                    title: "Enable Mail, Calendar & Notes Plugin",
                    subtitle: "Connect Apple and Google personal productivity apps to OpenBot"
                ) {
                    Toggle("Enable Mail, Calendar & Notes Plugin", isOn: $bindableState.config.personalConnectorsPlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Enforce Read-Only Mode",
                    subtitle: "Agent can read and search Mail, Calendar, and Notes, but cannot create notes or events"
                ) {
                    Toggle("Enforce Read-Only Mode", isOn: $bindableState.config.personalConnectorsPlugin.readOnlyEnforced)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Allow Agent Queries in Chat",
                    subtitle: "Expose [[CONNECTOR_QUERY]] to the AI agent so it can check mail, schedule, and notes on demand"
                ) {
                    Toggle("Allow Agent Queries in Chat", isOn: $bindableState.config.personalConnectorsPlugin.injectContextIntoAgent)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            // MARK: - Apple Ecosystem (macOS Native)

            OBSection(
                "Apple Ecosystem (macOS Native)",
                footer: "Apple Calendar uses native EventKit permissions. Apple Mail and Apple Notes use macOS Automation (osascript) locally on your Mac."
            ) {
                OBRow(
                    title: "Apple Mail",
                    subtitle: "Read and search Inbox & Sent messages across all enabled macOS Mail.app accounts"
                ) {
                    Toggle("Apple Mail", isOn: $bindableState.config.personalConnectorsPlugin.appleMailEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                if state.config.personalConnectorsPlugin.appleMailEnabled {
                    OBDivider()

                    OBRow(
                        title: "Mail.app Background Mode",
                        subtitle: state.config.personalConnectorsPlugin.appleMailLifecycleMode.shortDescription
                    ) {
                        Picker(
                            "Mail.app Background Mode",
                            selection: $bindableState.config.personalConnectorsPlugin.appleMailLifecycleMode
                        ) {
                            ForEach(AppleMailLifecycleMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 220)
                    }

                    if state.config.personalConnectorsPlugin.appleMailLifecycleMode == .backgroundAutoQuit {
                        OBDivider()

                        OBRow(
                            title: "Silence Mail.app Sounds During Fetch",
                            subtitle: "Temporarily mutes Mail.app new-mail and action sounds while OpenBot opens it in the background"
                        ) {
                            Toggle(
                                "Silence Mail.app Sounds During Fetch",
                                isOn: $bindableState.config.personalConnectorsPlugin.appleMailSilenceSoundsDuringFetch
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }

                        OBDivider()

                        OBRow(
                            title: "Background Wake Interval",
                            subtitle: "Minimum interval between automatic background Mail.app bursts when Mail is closed"
                        ) {
                            Stepper(
                                "\(state.config.personalConnectorsPlugin.appleMailBackgroundPollMinutes) min",
                                value: $bindableState.config.personalConnectorsPlugin.appleMailBackgroundPollMinutes,
                                in: 5...120,
                                step: 5
                            )
                            .monospacedDigit()
                        }
                    }

                    OBDivider()

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Apple Mail Accounts")
                                    .font(.system(size: 13, weight: .medium))
                                Text(appleMailAccountFilterSubtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !state.config.personalConnectorsPlugin.appleMailAccountFilter.isEmpty {
                                Button("Use All") {
                                    state.config.personalConnectorsPlugin.appleMailAccountFilter = []
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button {
                                Task { await state.refreshAppleMailAccounts() }
                            } label: {
                                HStack(spacing: 5) {
                                    if state.isLoadingAppleMailAccounts {
                                        ProgressView().controlSize(.small)
                                    }
                                    Text(state.isLoadingAppleMailAccounts ? "Detecting..." : "Detect Accounts")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(state.isLoadingAppleMailAccounts || !state.config.personalConnectorsPlugin.enabled)
                        }

                        if !state.discoveredAppleMailAccounts.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(state.discoveredAppleMailAccounts) { account in
                                    let isSelected = isAppleMailAccountSelected(account)
                                    HStack(spacing: 8) {
                                        Toggle(isOn: Binding(
                                            get: { isSelected },
                                            set: { enabled in toggleAppleMailAccount(account, enabled: enabled) }
                                        )) {
                                            HStack(spacing: 6) {
                                                Text(account.displayLabel)
                                                    .font(.system(size: 12))
                                                if !account.isEnabled {
                                                    OBTag(text: "Disabled in Mail", tint: .secondary)
                                                }
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                        .disabled(!account.isEnabled)
                                        Spacer()
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                OBDivider()

                OBRow(
                    title: "Apple Calendar (EventKit)",
                    subtitle: "Read upcoming events across local and iCloud calendars"
                ) {
                    HStack(spacing: 10) {
                        OBTag(
                            text: state.appleCalendarPermission.rawValue,
                            tint: state.appleCalendarPermission.isReadable ? OBColor.positive : OBColor.warning
                        )

                        if !state.appleCalendarPermission.isReadable {
                            Button("Grant Access") {
                                Task { await state.requestAppleCalendarAccess() }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }

                        Toggle("Apple Calendar (EventKit)", isOn: $bindableState.config.personalConnectorsPlugin.appleCalendarEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Apple Notes",
                    subtitle: "Read and search notes from macOS Notes.app"
                ) {
                    Toggle("Apple Notes", isOn: $bindableState.config.personalConnectorsPlugin.appleNotesEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                if state.config.personalConnectorsPlugin.appleNotesEnabled {
                    OBDivider()

                    OBFieldGroup(
                        label: "Apple Notes Folder Filter (Optional)",
                        helper: "Leave blank to search all folders except Recently Deleted."
                    ) {
                        TextField(
                            "e.g. Work or Personal",
                            text: $bindableState.config.personalConnectorsPlugin.appleNotesFolderFilter
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Calendar Lookahead Window",
                    subtitle: "Number of upcoming days to fetch from Apple & Google Calendars"
                ) {
                    Stepper(
                        "\(state.config.personalConnectorsPlugin.appleCalendarLookaheadDays) days",
                        value: Binding(
                            get: { state.config.personalConnectorsPlugin.appleCalendarLookaheadDays },
                            set: { newVal in
                                state.config.personalConnectorsPlugin.appleCalendarLookaheadDays = newVal
                                state.config.personalConnectorsPlugin.googleCalendarLookaheadDays = newVal
                            }
                        ),
                        in: 1...60
                    )
                    .monospacedDigit()
                }
            }

            // MARK: - Google Workspace (Gmail + Google Calendar)

            OBSection(
                "Google Workspace (Gmail & Calendar)",
                footer: "Uses OAuth 2.0 PKCE with a local 127.0.0.1 callback. Access and refresh tokens are stored exclusively in macOS Keychain."
            ) {
                OBRow(
                    title: "Google Account Connection",
                    subtitle: googleAccountSubtitle
                ) {
                    HStack(spacing: 8) {
                        OBTag(
                            text: state.hasGoogleOAuthTokens ? "Connected" : "Not Connected",
                            tint: state.hasGoogleOAuthTokens ? OBColor.positive : .secondary
                        )

                        if state.hasGoogleOAuthTokens {
                            Button("Disconnect") {
                                state.disconnectGoogleAccount()
                            }
                            .buttonStyle(.bordered).tint(.red).controlSize(.small)
                        }

                        Button {
                            Task { await state.startGoogleOAuthSignIn() }
                        } label: {
                            HStack(spacing: 5) {
                                if state.isAuthenticatingGoogle {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(state.hasGoogleOAuthTokens ? "Reconnect" : "Sign in with Google")
                            }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(
                            state.isAuthenticatingGoogle ||
                            state.config.personalConnectorsPlugin.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    }
                }

                OBDivider()

                OBFieldGroup(
                    label: "Google OAuth Client ID (Desktop App)",
                    helper: "Create an OAuth 2.0 Desktop Client in Google Cloud Console and enable Gmail API & Google Calendar API."
                ) {
                    TextField(
                        "1234567890-xxxxx.apps.googleusercontent.com",
                        text: $bindableState.config.personalConnectorsPlugin.googleClientID
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                }

                OBDivider()

                OBFieldGroup(
                    label: "Google OAuth Client Secret (Optional for Desktop Clients)",
                    badge: state.hasGoogleClientSecret ? "Saved in Keychain" : nil,
                    badgeColor: OBColor.positive,
                    helper: "Some Google Desktop OAuth clients require a client secret during token exchange."
                ) {
                    HStack(spacing: 8) {
                        SecureField(
                            state.hasGoogleClientSecret ? "•••••••••••••••• (stored in Keychain)" : "GOCSPX-...",
                            text: $googleClientSecretInput
                        )
                        .textFieldStyle(.roundedBorder)
                        .autosaveSecret($googleClientSecretInput, for: .googleOAuthClientSecret)

                        if state.hasGoogleClientSecret {
                            Button("Clear") {
                                googleClientSecretInput = ""
                                state.deleteSecret(for: .googleOAuthClientSecret)
                            }
                            .buttonStyle(.bordered).tint(.red).controlSize(.small)
                        }
                    }
                }

                OBDivider()

                OBRow(
                    title: "Gmail",
                    subtitle: "Read and search recent messages via Gmail REST API v1"
                ) {
                    Toggle("Gmail", isOn: $bindableState.config.personalConnectorsPlugin.gmailEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                OBDivider()

                OBRow(
                    title: "Google Calendar",
                    subtitle: "Read upcoming events from your primary Google Calendar"
                ) {
                    Toggle("Google Calendar", isOn: $bindableState.config.personalConnectorsPlugin.googleCalendarEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            // MARK: - Live Synced Preview

            OBSection(
                "Synced Preview",
                footer: lastSyncedFooter
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        OBSegmentedControl(label: "Preview",
                            options: [
                                OBSegmentedOption(value: ConnectorPreviewTab.mail, title: "Mail", badge: "\(state.connectorMail.count)"),
                                OBSegmentedOption(value: ConnectorPreviewTab.calendar, title: "Calendar", badge: "\(state.connectorEvents.count)"),
                                OBSegmentedOption(value: ConnectorPreviewTab.notes, title: "Notes", badge: "\(state.connectorNotes.count)"),
                            ],
                            selection: $previewTab
                        )

                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    OBDivider()

                    switch previewTab {
                    case .mail:
                        mailPreviewList
                    case .calendar:
                        calendarPreviewList
                    case .notes:
                        notesPreviewList
                    }
                }
                .animation(previewReduced ? nil : OBMotion.panel, value: previewTab)
            }

            if !state.connectorWarnings.isEmpty {
                OBSection("Sync Warnings") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(state.connectorWarnings, id: \.self) { warning in
                            HStack(alignment: .top, spacing: 8) {
                                OBImage(name: "exclamationmark.triangle.fill", size: 12)
                                    .font(.system(size: 12))
                                    .foregroundStyle(OBColor.warning)
                                    .padding(.top, 2)
                                Text(warning)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .onAppear {
            state.refreshConnectorPermissions()
        }
    }

    // MARK: - Preview Lists

    @ViewBuilder
    private var mailPreviewList: some View {
        if state.connectorMail.isEmpty {
            emptyPreviewState(
                icon: "envelope",
                title: "No emails synced yet",
                subtitle: "Enable Apple Mail or Gmail above and click Sync Now."
            )
        } else {
            ForEach(Array(state.connectorMail.prefix(15).enumerated()), id: \.element.id) { index, msg in
                if index > 0 { OBDivider() }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        OBTag(
                            text: msg.source.shortBadge,
                            tint: msg.source == .gmail ? OBColor.info : .secondary
                        )
                        if let account = msg.account, !account.isEmpty {
                            OBTag(text: account, tint: .secondary)
                        }
                        if msg.isUnread {
                            OBTag(text: "Unread", tint: OBColor.accent)
                        }
                        Text(msg.subject)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        if let date = msg.date {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(msg.sender)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !msg.snippet.isEmpty {
                        Text(msg.snippet)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private var calendarPreviewList: some View {
        if state.connectorEvents.isEmpty {
            emptyPreviewState(
                icon: "calendar",
                title: "No upcoming events synced",
                subtitle: "Enable Apple Calendar or Google Calendar above and click Sync Now."
            )
        } else {
            ForEach(Array(state.connectorEvents.prefix(20).enumerated()), id: \.element.id) { index, event in
                if index > 0 { OBDivider() }
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            OBTag(
                                text: event.source.shortBadge,
                                tint: event.source == .googleCalendar ? OBColor.info : OBColor.positive
                            )
                            Text(event.title)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            Text(
                                event.isAllDay
                                    ? "\(event.startDate.formatted(date: .abbreviated, time: .omitted)) · All day"
                                    : "\(event.startDate.formatted(date: .abbreviated, time: .shortened)) – \(event.endDate.formatted(date: .omitted, time: .shortened))"
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                            if let loc = event.location, !loc.isEmpty {
                                Text("· \(loc)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer()
                    Text(event.calendarName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private var notesPreviewList: some View {
        if state.connectorNotes.isEmpty {
            emptyPreviewState(
                icon: "note.text",
                title: "No Apple Notes synced yet",
                subtitle: "Enable Apple Notes above and click Sync Now."
            )
        } else {
            ForEach(Array(state.connectorNotes.prefix(20).enumerated()), id: \.element.id) { index, note in
                if index > 0 { OBDivider() }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        OBTag(text: note.folder, tint: .secondary)
                        Text(note.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        if let mod = note.modifiedAt {
                            Text(mod.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !note.bodyPreview.isEmpty {
                        Text(note.bodyPreview)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private func emptyPreviewState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 6) {
            OBImage(name: icon, size: 20)
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    // MARK: - Apple Mail Account Selection Helpers

    private var appleMailAccountFilterSubtitle: String {
        let filter = state.config.personalConnectorsPlugin.appleMailAccountFilter
        if filter.isEmpty {
            return "Reading all enabled accounts in Mail.app. Detect accounts to pick specific mailboxes."
        }
        return "Filtering to \(filter.count) selected account\(filter.count == 1 ? "" : "s"): \(filter.joined(separator: ", "))"
    }

    private func appleMailAccountIdentifier(_ account: AppleMailAccount) -> String {
        account.primaryEmail ?? account.name
    }

    private func isAppleMailAccountSelected(_ account: AppleMailAccount) -> Bool {
        let filter = state.config.personalConnectorsPlugin.appleMailAccountFilter
        if filter.isEmpty { return account.isEnabled }
        let lowered = Set(filter.map { $0.lowercased() })
        if lowered.contains(account.name.lowercased()) { return true }
        return account.emailAddresses.contains { lowered.contains($0.lowercased()) }
    }

    private func toggleAppleMailAccount(_ account: AppleMailAccount, enabled: Bool) {
        let enabledAccounts = state.discoveredAppleMailAccounts.filter(\.isEnabled)
        var selected = Set<String>()
        if state.config.personalConnectorsPlugin.appleMailAccountFilter.isEmpty {
            for acc in enabledAccounts {
                selected.insert(appleMailAccountIdentifier(acc))
            }
        } else {
            for acc in enabledAccounts where isAppleMailAccountSelected(acc) {
                selected.insert(appleMailAccountIdentifier(acc))
            }
        }

        let token = appleMailAccountIdentifier(account)
        if enabled {
            selected.insert(token)
        } else {
            selected.remove(token)
        }

        // Empty filter means "all enabled accounts"
        if selected.count >= enabledAccounts.count {
            state.config.personalConnectorsPlugin.appleMailAccountFilter = []
        } else {
            state.config.personalConnectorsPlugin.appleMailAccountFilter = selected.sorted()
        }
    }

    // MARK: - Computed Labels

    private var headerStatusText: String {
        let cfg = state.config.personalConnectorsPlugin
        guard cfg.enabled else { return "Disabled" }
        let count = cfg.enabledSourcesCount
        return count == 0 ? "Enabled · No Sources" : "\(count) Source\(count == 1 ? "" : "s") Active"
    }

    private var headerStatusColor: Color {
        let cfg = state.config.personalConnectorsPlugin
        guard cfg.enabled else { return .secondary }
        return cfg.hasAnySourceEnabled ? OBColor.positive : OBColor.warning
    }

    private var googleAccountSubtitle: String {
        let email = state.config.personalConnectorsPlugin.googleAccountEmail
        if state.hasGoogleOAuthTokens && !email.isEmpty {
            return "Signed in as \(email)"
        }
        if state.hasGoogleOAuthTokens {
            return "OAuth tokens active in macOS Keychain"
        }
        return "Sign in to connect Gmail and Google Calendar"
    }

    private var lastSyncedFooter: String {
        if let last = state.connectorLastSyncedAt {
            return "Last synced \(last.formatted(date: .abbreviated, time: .shortened))."
        }
        return "Click Sync Now to test permissions and preview items from your connected accounts."
    }
}
