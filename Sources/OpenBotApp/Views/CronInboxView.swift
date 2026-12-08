import OpenBotCore
import SwiftUI

struct CronInboxView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    enum InboxTab: String, CaseIterable, Identifiable {
        case cronInbox = "Cron Inbox"
        case taskLedger = "Task Ledger"
        case webWatch = "Web Watch"
        case companion = "Companion"
        var id: String { rawValue }
    }

    enum RunStatusFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case completed = "Completed"
        case skipped = "Skipped"
        case failed = "Failed"
        var id: String { rawValue }
    }

    enum LedgerFilter: String, CaseIterable, Identifiable {
        case active = "Active"
        case done = "Done"
        case all = "All"
        var id: String { rawValue }
    }

    @State private var activeTab: InboxTab = .cronInbox
    @State private var runFilter: RunStatusFilter = .all
    @State private var ledgerFilter: LedgerFilter = .active
    @State private var searchText: String = ""

    @State private var selectedRunID: Int64?
    @State private var followUpText: String = ""
    @State private var isContinuingRun: Bool = false

    @State private var showNewTaskSheet: Bool = false
    @State private var newTaskTitle: String = ""
    @State private var newTaskDetails: String = ""
    @State private var newTaskPriority: TaskLedgerPriority = .normal
    @State private var hasDueDate: Bool = false
    @State private var newTaskDueDate: Date = Date().addingTimeInterval(3600 * 24)

    @State private var showNewMonitorSheet: Bool = false
    @State private var newMonitorName: String = ""
    @State private var newMonitorURL: String = ""
    @State private var newMonitorCondition: WebMonitorCondition = .keywordAppears
    @State private var newMonitorKeywords: String = ""
    @State private var newMonitorRegex: String = ""
    @State private var newMonitorIntervalMinutes: Int = 15
    @State private var newMonitorNotifyOnce: Bool = false
    @State private var newMonitorAnalyzeWithAgent: Bool = false

    private var filteredRuns: [ProactiveRunRecord] {
        state.proactiveRunHistory.filter { run in
            let matchesFilter: Bool
            let lowerStatus = run.status.lowercased()
            switch runFilter {
            case .all:
                matchesFilter = true
            case .completed:
                matchesFilter = run.error == nil && !lowerStatus.contains("skip") && !lowerStatus.contains("block") && !lowerStatus.contains("fail")
            case .skipped:
                matchesFilter = lowerStatus.contains("skip")
            case .failed:
                matchesFilter = run.error != nil || lowerStatus.contains("fail") || lowerStatus.contains("block")
            }
            guard matchesFilter else { return false }
            guard !searchText.isEmpty else { return true }
            let q = searchText.lowercased()
            return run.loopName.lowercased().contains(q)
                || run.status.lowercased().contains(q)
                || (run.resultPreview?.lowercased().contains(q) ?? false)
                || (run.error?.lowercased().contains(q) ?? false)
        }
    }

    private var selectedRun: ProactiveRunRecord? {
        if let id = selectedRunID, let found = filteredRuns.first(where: { $0.id == id }) {
            return found
        }
        return filteredRuns.first
    }

    private var filteredTasks: [TaskLedgerItem] {
        state.taskLedgerItems.filter { item in
            let matchesFilter: Bool
            switch ledgerFilter {
            case .active: matchesFilter = item.status.isActive
            case .done: matchesFilter = !item.status.isActive
            case .all: matchesFilter = true
            }
            guard matchesFilter else { return false }
            guard !searchText.isEmpty else { return true }
            let q = searchText.lowercased()
            return item.title.lowercased().contains(q)
                || item.details.lowercased().contains(q)
                || item.id.lowercased().contains(q)
        }
    }

    private var activeTaskCount: Int {
        state.taskLedgerItems.filter { $0.status.isActive }.count
    }

    private var activeMonitorCount: Int {
        state.webMonitors.filter(\.enabled).count
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)

            switch activeTab {
            case .cronInbox:
                cronInboxContent
            case .taskLedger:
                taskLedgerContent
            case .webWatch:
                webWatchContent
            case .companion:
                companionContent
            }
        }
        .background(OBColor.canvas(scheme))
        .onAppear {
            state.reloadCronInboxAndLedger()
            state.refreshWebMonitors()
        }
        .sheet(isPresented: $showNewTaskSheet) {
            newTaskModal
        }
        .sheet(isPresented: $showNewMonitorSheet) {
            newMonitorModal
        }
    }

    // MARK: - Top Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cron Inbox & Task Ledger")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("\(state.proactiveRunHistory.count) background runs · \(activeTaskCount) active commitments · \(state.subagentRuns.filter { $0.status == .running }.count) running subagents")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Picker("Mode", selection: $activeTab) {
                Label("Cron Inbox", systemImage: "tray.and.arrow.down").tag(InboxTab.cronInbox)
                Label("Ledger (\(activeTaskCount))", systemImage: "checklist").tag(InboxTab.taskLedger)
                Label("Web Watch (\(activeMonitorCount))", systemImage: "globe").tag(InboxTab.webWatch)
                Label("Companion", systemImage: "sparkles").tag(InboxTab.companion)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 470)

            HStack(spacing: 6) {
                if activeTab == .taskLedger {
                    Button {
                        showNewTaskSheet = true
                    } label: {
                        Label("New Task", systemImage: "plus")
                    }
                    .buttonStyle(.obPrimary(compact: true))
                } else if activeTab == .webWatch {
                    Button {
                        showNewMonitorSheet = true
                    } label: {
                        Label("New Monitor", systemImage: "plus")
                    }
                    .buttonStyle(.obPrimary(compact: true))
                }

                Button {
                    state.reloadCronInboxAndLedger()
                    state.refreshWebMonitors()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.obSecondary(compact: true))
                .help("Reload Cron Inbox and Task Ledger from SQLite")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(OBColor.surface(scheme))
    }

    // MARK: - Built-in Proactive Companion Panel

    private var companionContent: some View {
        @Bindable var bindable = state
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Live Status Card
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(state.config.proactiveCompanion.enabled ? Color.green : Color.secondary)
                        .frame(width: 36, height: 36)
                        .background(OBColor.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("Built-in Proactive Companion")
                                .font(.system(size: 14, weight: .semibold))
                            OBStatusBadge(
                                text: "Mac: \(state.ownerPresenceState.displayName)",
                                color: state.ownerPresenceState == .active ? .green : .secondary,
                                isLive: state.ownerPresenceState == .active
                            )
                            OBStatusBadge(
                                text: state.proactiveCompanionState.telegramOnline ? "TG: Online" : "TG: Offline",
                                color: state.proactiveCompanionState.telegramOnline ? .green : .secondary,
                                isLive: state.proactiveCompanionState.telegramOnline
                            )
                        }
                        Text("Passively analyzes your chats & connectors to track promises in Task Ledger, enrich USER.md and Obsidian Vault, and notify you only when something matters.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    Button {
                        state.runProactiveCompanionScanNow()
                    } label: {
                        Label(
                            state.isRunningCompanionScan ? "Scanning..." : "Scan Now",
                            systemImage: "sparkle.magnifyingglass"
                        )
                    }
                    .buttonStyle(.obPrimary(compact: true))
                    .disabled(state.isRunningCompanionScan || !state.telegramAgentState.isRunning)
                }
                .padding(16)
                .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(OBColor.border(scheme), lineWidth: 1))

                // Metrics Row
                HStack(spacing: 12) {
                    companionStatCard(
                        title: "Total Scans",
                        value: "\(state.proactiveCompanionState.totalScansCompleted)"
                    )
                    companionStatCard(
                        title: "Nudges Today",
                        value: "\(state.proactiveCompanionState.nudgesToday) / \(state.config.proactiveCompanion.maxProactiveNudgesPerDay)"
                    )
                    companionStatCard(
                        title: "Learned Wake-Up",
                        value: state.proactiveCompanionState.typicalWakeUpTimeFormatted ?? "Learning..."
                    )
                    companionStatCard(
                        title: "Watch Rules",
                        value: "\(state.proactiveCompanionState.directives.filter(\.enabled).count)"
                    )
                    companionStatCard(
                        title: "Last Scan",
                        value: state.proactiveCompanionState.lastPassiveScanAt.map { formatRelativeTime($0) } ?? "Never"
                    )
                }

                // Programmable Watch Directives Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AGENT WATCH DIRECTIVES (PROACTIVE SCAN RULES)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("Custom rules woven directly into Proactive Companion scans with Telegram read-state awareness.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        let enabledCount = state.proactiveCompanionState.directives.filter(\.enabled).count
                        OBStatusBadge(
                            text: "\(enabledCount) active",
                            color: enabledCount > 0 ? .green : .secondary,
                            isLive: enabledCount > 0
                        )
                    }

                    if state.proactiveCompanionState.directives.isEmpty {
                        Text("No custom watch directives yet. Tell OpenBot in Telegram what to watch for during scans (for example, unread news alerts or missed VIP messages) and it will register a rule here automatically.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(state.proactiveCompanionState.directives) { directive in
                                companionDirectiveRow(directive)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(OBColor.border(scheme), lineWidth: 1))

                if let lastSummary = state.proactiveCompanionState.lastScanSummary, !lastSummary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LAST SCAN SUMMARY")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(lastSummary)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(OBColor.border(scheme), lineWidth: 1))
                }

                // Configuration Card
                VStack(alignment: .leading, spacing: 12) {
                    Text("BEHAVIOR & GUARDRAILS")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Toggle("Enable Built-in Proactive Companion", isOn: $bindable.config.proactiveCompanion.enabled)
                        .onChange(of: state.config.proactiveCompanion.enabled) { _, _ in state.saveConfig() }

                    Toggle("Detect when I come online (Welcome-back catch-up)", isOn: $bindable.config.proactiveCompanion.presenceDetectionEnabled)
                        .onChange(of: state.config.proactiveCompanion.presenceDetectionEnabled) { _, _ in state.saveConfig() }

                    Toggle("Track my Telegram online status & learn daily wake-up rhythm", isOn: $bindable.config.proactiveCompanion.trackTelegramPresence)
                        .onChange(of: state.config.proactiveCompanion.trackTelegramPresence) { _, _ in state.saveConfig() }

                    HStack(spacing: 12) {
                        Toggle("Morning wake-up briefing when I first come online after", isOn: $bindable.config.proactiveCompanion.morningWakeUpBriefingEnabled)
                            .onChange(of: state.config.proactiveCompanion.morningWakeUpBriefingEnabled) { _, _ in state.saveConfig() }
                        Picker("Earliest hour", selection: $bindable.config.proactiveCompanion.wakeUpEarliestHour) {
                            ForEach(5...12, id: \.self) { h in
                                Text(String(format: "%02d:00", h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 84)
                        .onChange(of: state.config.proactiveCompanion.wakeUpEarliestHour) { _, _ in state.saveConfig() }
                    }

                    Toggle("Auto-prepare helpful drafts & research for my promises", isOn: $bindable.config.proactiveCompanion.autoPrepareCommitments)
                        .onChange(of: state.config.proactiveCompanion.autoPrepareCommitments) { _, _ in state.saveConfig() }

                    Divider()

                    Toggle("Passively analyze Primary Telegram (Read-Only, respects exclusions)", isOn: $bindable.config.proactiveCompanion.scanPrimaryTelegram)
                        .onChange(of: state.config.proactiveCompanion.scanPrimaryTelegram) { _, _ in state.saveConfig() }

                    if state.config.proactiveCompanion.scanPrimaryTelegram {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Event-driven DM watcher (catches new promises & auto-closes fulfilled tasks)", isOn: $bindable.config.proactiveCompanion.realtimePrimaryTelegramWatcher)
                                .onChange(of: state.config.proactiveCompanion.realtimePrimaryTelegramWatcher) { _, _ in state.saveConfig() }
                            Toggle("Include Group chats in passive scans (off = private 1-on-1 DMs only)", isOn: $bindable.config.proactiveCompanion.includeGroupsInPassiveScan)
                                .onChange(of: state.config.proactiveCompanion.includeGroupsInPassiveScan) { _, _ in state.saveConfig() }
                            Toggle("Include Broadcast Channels in passive scans", isOn: $bindable.config.proactiveCompanion.includeChannelsInPassiveScan)
                                .onChange(of: state.config.proactiveCompanion.includeChannelsInPassiveScan) { _, _ in state.saveConfig() }
                        }
                        .padding(.leading, 18)
                    }

                    Toggle("Passively analyze Personal Connectors (Calendar, Mail, Notes)", isOn: $bindable.config.proactiveCompanion.scanPersonalConnectors)
                        .onChange(of: state.config.proactiveCompanion.scanPersonalConnectors) { _, _ in state.saveConfig() }

                    Divider()

                    HStack(spacing: 16) {
                        Picker("Passive Scan Interval", selection: $bindable.config.proactiveCompanion.passiveScanIntervalMinutes) {
                            Text("15 min").tag(15)
                            Text("30 min").tag(30)
                            Text("45 min").tag(45)
                            Text("60 min").tag(60)
                            Text("2 hours").tag(120)
                        }
                        .frame(maxWidth: 240)
                        .onChange(of: state.config.proactiveCompanion.passiveScanIntervalMinutes) { _, _ in state.saveConfig() }

                        Picker("Away Threshold", selection: $bindable.config.proactiveCompanion.awayThresholdMinutes) {
                            Text("30 min").tag(30)
                            Text("45 min").tag(45)
                            Text("60 min").tag(60)
                            Text("2 hours").tag(120)
                        }
                        .frame(maxWidth: 220)
                        .onChange(of: state.config.proactiveCompanion.awayThresholdMinutes) { _, _ in state.saveConfig() }
                    }

                    HStack(spacing: 16) {
                        Stepper(
                            "Max proactive nudges/day: \(state.config.proactiveCompanion.maxProactiveNudgesPerDay)",
                            value: $bindable.config.proactiveCompanion.maxProactiveNudgesPerDay,
                            in: 1...24
                        )
                        .onChange(of: state.config.proactiveCompanion.maxProactiveNudgesPerDay) { _, _ in state.saveConfig() }

                        Stepper(
                            "Min cooldown: \(state.config.proactiveCompanion.minMinutesBetweenNudges) min",
                            value: $bindable.config.proactiveCompanion.minMinutesBetweenNudges,
                            in: 15...240,
                            step: 15
                        )
                        .onChange(of: state.config.proactiveCompanion.minMinutesBetweenNudges) { _, _ in state.saveConfig() }
                    }
                }
                .font(.system(size: 12.5))
                .padding(16)
                .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(OBColor.border(scheme), lineWidth: 1))

                // Self-Healing Doctor, Memory Gardener & State Backup
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Self-Healing Doctor, Memory Hygiene & Backup")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button(state.isRunningDoctor ? "Running..." : "Run Doctor") {
                            state.runDoctorNow(action: "diagnose")
                        }
                        .buttonStyle(.obSecondary(compact: true))
                        .disabled(state.isRunningDoctor)

                        Button("Auto-Repair All") {
                            state.runDoctorNow(action: "repair")
                        }
                        .buttonStyle(.obSecondary(compact: true))
                        .disabled(state.isRunningDoctor)

                        Button("Compact Memory") {
                            state.compactExpiredMemoriesNow()
                        }
                        .buttonStyle(.obSecondary(compact: true))

                        Button("Export Backup") {
                            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
                            state.exportBackupToDirectory(desktop)
                        }
                        .buttonStyle(.obSecondary(compact: true))
                    }

                    if let note = state.lastWakeRecoveryNote {
                        Text("Wake recovery: \(note)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    if let report = state.latestDoctorReport {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(report.results) { item in
                                HStack(spacing: 8) {
                                    OBStatusBadge(
                                        text: item.status.badge,
                                        color: item.status == .healthy ? .green : (item.status == .disabled ? .secondary : .orange),
                                        isLive: false
                                    )
                                    Text("\(item.subsystem.displayName): \(item.summary)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if let dryRun = state.lastDryRunVerdict {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Latest Directive Dry-Run Verdict")
                                .font(.system(size: 12, weight: .semibold))
                            Text(dryRun)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(16)
                .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(OBColor.border(scheme), lineWidth: 1))

                // Structured Scan Audit Log
                if !state.recentAuditLogs.isEmpty {
                    let stats = state.companionAuditLogStore.stats()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Scan Audit Log & Cost Dashboard")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text("Scans: \(stats.totalScans) · Notified: \(stats.notifiedScans) · Silent: \(stats.silentScans) · Total: $\(String(format: "%.4f", stats.totalCostUSD))")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ForEach(state.recentAuditLogs.prefix(6)) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                OBStatusBadge(
                                    text: entry.isDryRun ? "DRY-RUN" : (entry.notifiedOwner ? "ALERTED" : "SILENT"),
                                    color: entry.isDryRun ? .blue : (entry.notifiedOwner ? .orange : .secondary),
                                    isLive: false
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(entry.trigger) · \(entry.modelUsed)")
                                        .font(.system(size: 11.5, weight: .medium))
                                    Text(entry.summary)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                            }
                        }
                    }
                    .padding(16)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(OBColor.border(scheme), lineWidth: 1))
                }
            }
            .padding(18)
            .frame(maxWidth: 820, alignment: .leading)
        }
    }

    private func companionDirectiveRow(_ directive: CompanionDirective) -> some View {
        let priorityColor: Color = {
            switch directive.priority {
            case .urgent: return .red
            case .high: return .orange
            case .normal: return .secondary
            }
        }()

        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    OBStatusDot(color: directive.enabled ? priorityColor : .secondary, isLive: false, size: 7)
                    Text(directive.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(directive.enabled ? .primary : .secondary)
                    OBStatusBadge(text: directive.priority.rawValue.uppercased(), color: priorityColor, isLive: false)
                    OBStatusBadge(text: directive.scope.displayName, color: .secondary, isLive: false)
                    if directive.onlyIfUnread {
                        OBStatusBadge(text: "Unread Only", color: .blue, isLive: false)
                    }
                    if directive.bypassQuietHoursAndCooldown {
                        OBStatusBadge(text: "Bypass Quiet", color: .red, isLive: false)
                    }
                }

                Text(directive.instructions)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)

                HStack(spacing: 10) {
                    if !directive.sources.isEmpty {
                        Text("Sources: \(directive.sources.joined(separator: ", "))")
                    }
                    if !directive.targetChats.isEmpty {
                        Text("Chats: \(directive.targetChats.joined(separator: ", "))")
                    }
                    if directive.triggerCount > 0, let last = directive.lastTriggeredAt {
                        Text("Triggered \(directive.triggerCount)× (last \(formatRelativeTime(last)))")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button("Dry-Run") {
                    state.runDirectiveDryRun(directiveID: directive.id)
                }
                .buttonStyle(.obSecondary(compact: true))
                .disabled(state.isRunningCompanionScan)

                Toggle("", isOn: Binding(
                    get: { directive.enabled },
                    set: { state.toggleCompanionDirective(id: directive.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

                Button {
                    state.deleteCompanionDirective(id: directive.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete watch directive")
            }
        }
        .padding(11)
        .background(OBColor.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(OBColor.border(scheme), lineWidth: 1))
    }

    private func companionStatCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(OBColor.border(scheme), lineWidth: 1))
    }

    private func formatRelativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - Cron Inbox Split View

    private var cronInboxContent: some View {
        Group {
            if state.proactiveRunHistory.isEmpty && state.subagentRuns.isEmpty {
                emptyCronInboxState
            } else {
                HSplitView {
                    cronRunsSidebar
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)

                    cronRunInspector
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var emptyCronInboxState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.secondary)
            Text("Cron Inbox is Empty")
                .font(.system(size: 16, weight: .semibold))
            Text("Background proactive loops, webhook triggers, and No-Agent Pre-Check runs will appear here so you can inspect logs and continue any run directly in Telegram chat.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var cronRunsSidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Filter runs or output", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control))

                Picker("Status", selection: $runFilter) {
                    ForEach(RunStatusFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(10)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.divider(scheme))
                .frame(height: 1)

            List(filteredRuns, selection: $selectedRunID) { run in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        OBStatusDot(color: runStatusColor(run), isLive: false, size: 6)
                        Text(run.loopName)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Text(run.triggerType.uppercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: 4))
                    }

                    Text(run.status)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(run.startedAt, style: .relative)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 3)
                .tag(run.id)
            }
            .listStyle(.sidebar)
        }
    }

    private var cronRunInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OBSpace.lg) {
                if let run = selectedRun {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(run.loopName)
                                    .font(.system(size: 18, weight: .semibold))
                                HStack(spacing: 8) {
                                    statusPill(run.status, color: runStatusColor(run))
                                    Text("Loop ID: \(run.loopID)")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text("· Trigger: \(run.triggerType)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let loop = state.proactiveLoops.first(where: { $0.id == run.loopID }) {
                                Button {
                                    Task { await state.runProactiveLoopNow(id: loop.id) }
                                } label: {
                                    Label("Re-run Now", systemImage: "play.fill")
                                }
                                .buttonStyle(.obSecondary(compact: true))
                            }
                        }

                        HStack(spacing: 16) {
                            Label("Started: \(formatTimestamp(run.startedAt))", systemImage: "clock")
                            Label(
                                String(format: "Duration: %.1fs", max(0, run.finishedAt.timeIntervalSince(run.startedAt))),
                                systemImage: "timer"
                            )
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                        if let preCheck = run.preCheckOutput, !preCheck.isEmpty {
                            inspectorSection(title: "No-Agent Pre-Check Output", text: preCheck, isMonospaced: true)
                        }

                        if let preview = run.resultPreview, !preview.isEmpty {
                            inspectorSection(title: "Background Run Output", text: preview, isMonospaced: false)
                        }

                        if let err = run.error, !err.isEmpty {
                            inspectorSection(title: "Error Details", text: err, isMonospaced: true, accentColor: OBColor.critical)
                        }
                    }
                    .padding(16)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.card))
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.card)
                            .stroke(OBColor.border(scheme), lineWidth: 1)
                    )

                    // Interactive Continue-in-Chat Card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Continue Interactively in Telegram Chat", systemImage: "bubble.left.and.text.bubble.right")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("Inject this background run's full context into your Telegram session and continue the workflow right from where it stopped.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)

                        TextField("Optional follow-up instruction (leave blank to summarize & propose next step)...", text: $followUpText, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(10)
                            .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control))

                        HStack {
                            Button {
                                isContinuingRun = true
                                let instruction = followUpText
                                followUpText = ""
                                Task {
                                    await state.continueProactiveRunInChat(run: run, followUpPrompt: instruction)
                                    isContinuingRun = false
                                }
                            } label: {
                                Label(isContinuingRun ? "Sending..." : "Continue in Telegram", systemImage: "paperplane.fill")
                            }
                            .buttonStyle(.obPrimary(compact: true))
                            .disabled(isContinuingRun)

                            Spacer()

                            if !state.telegramAgentState.isRunning {
                                Text("Telegram Agent is offline")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(OBColor.warning)
                            }
                        }
                    }
                    .padding(16)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.card))
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.card)
                            .stroke(OBColor.border(scheme), lineWidth: 1)
                    )
                }

                // Background Subagent Runs Summary
                if !state.subagentRuns.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Background Subagents (\(state.subagentRuns.count))")
                            .font(.system(size: 13.5, weight: .semibold))
                        ForEach(state.subagentRuns.prefix(8)) { sub in
                            HStack(spacing: 10) {
                                OBStatusDot(color: subagentStatusColor(sub.status), isLive: sub.status == .running, size: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(sub.role) · \(sub.id)")
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text(sub.task)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                statusPill(sub.status.rawValue, color: subagentStatusColor(sub.status))
                            }
                            .padding(10)
                            .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control))
                        }
                    }
                    .padding(16)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.card))
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.card)
                            .stroke(OBColor.border(scheme), lineWidth: 1)
                    )
                }
            }
            .padding(20)
        }
    }

    // MARK: - Task Ledger View

    private var taskLedgerContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Search active tasks, promises, and follow-ups...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control))
                .frame(maxWidth: 340)

                Spacer()

                Picker("Ledger Filter", selection: $ledgerFilter) {
                    ForEach(LedgerFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.divider(scheme))
                .frame(height: 1)

            if filteredTasks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "checklist")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("No Tasks in This View")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Track open commitments, promises, and multi-session follow-ups in SQLite. The agent also updates this ledger automatically via [[TASK_LEDGER]] or /tasks.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                    Button("Add Task") {
                        showNewTaskSheet = true
                    }
                    .buttonStyle(.obPrimary(compact: true))
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredTasks) { item in
                            taskRowCard(item)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: OBSpace.pageMaxWidth)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func taskRowCard(_ item: TaskLedgerItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                let nextStatus: TaskLedgerStatus = item.status == .done ? .open : .done
                state.setLedgerTaskStatus(id: item.id, status: nextStatus)
            } label: {
                Image(systemName: item.status == .done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(item.status == .done ? OBColor.positive : .secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .strikethrough(item.status == .done || item.status == .cancelled)
                    statusPill(item.priority.displayName, color: priorityColor(item.priority))
                    statusPill(item.status.displayName, color: taskStatusColor(item.status))
                    if item.isOverdue {
                        statusPill("Overdue", color: OBColor.critical)
                    }
                }

                if !item.details.isEmpty {
                    Text(item.details)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Text(item.id)
                        .font(.system(size: 11, design: .monospaced))
                    Text("source: \(item.source)")
                        .font(.system(size: 11))
                    if let due = item.dueAt {
                        Label("Due \(formatTimestamp(due))", systemImage: "calendar")
                            .font(.system(size: 11))
                    }
                }
                .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if item.status.isActive {
                    Button {
                        Task { await state.followUpLedgerTaskInChat(item) }
                    } label: {
                        Label("Follow Up", systemImage: "paperplane")
                    }
                    .buttonStyle(.obSecondary(compact: true))
                    .help("Ask OpenBot in Telegram to follow up on this commitment")
                }

                Menu {
                    ForEach(TaskLedgerStatus.allCases) { st in
                        Button(st.displayName) {
                            state.setLedgerTaskStatus(id: item.id, status: st)
                        }
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        state.deleteLedgerTask(id: item.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
            }
        }
        .padding(14)
        .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.card))
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card)
                .stroke(item.isOverdue ? OBColor.critical.opacity(0.4) : OBColor.border(scheme), lineWidth: 1)
        )
    }

    // MARK: - New Task Modal

    private var newTaskModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Task to Ledger")
                .font(.system(size: 16, weight: .semibold))

            TextField("Task or commitment title", text: $newTaskTitle)
                .textFieldStyle(.roundedBorder)

            TextField("Details / context (optional)", text: $newTaskDetails, axis: .vertical)
                .lineLimit(3...5)
                .textFieldStyle(.roundedBorder)

            HStack {
                Text("Priority")
                    .font(.system(size: 12.5))
                Picker("Priority", selection: $newTaskPriority) {
                    ForEach(TaskLedgerPriority.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Toggle("Set due date", isOn: $hasDueDate)
            if hasDueDate {
                DatePicker("Due", selection: $newTaskDueDate)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    showNewTaskSheet = false
                }
                .buttonStyle(.obSecondary(compact: true))

                Button("Add Task") {
                    let trimmed = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    state.createLedgerTask(
                        title: trimmed,
                        details: newTaskDetails,
                        priority: newTaskPriority,
                        dueAt: hasDueDate ? newTaskDueDate : nil
                    )
                    newTaskTitle = ""
                    newTaskDetails = ""
                    newTaskPriority = .normal
                    hasDueDate = false
                    showNewTaskSheet = false
                }
                .buttonStyle(.obPrimary(compact: true))
                .disabled(newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    // MARK: - Website Monitors Tab

    private var webWatchContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if state.webMonitors.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "globe.badge.chevron.backward")
                            .font(.system(size: 32))
                            .foregroundStyle(.secondary)
                        Text("No Website Monitors")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Watch any public webpage at zero token cost for keyword appearance/disappearance, content changes, regex/price thresholds, or HTTP status shifts. You can also ask OpenBot in Telegram or use `/watch add <url> [keyword]`.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                        Button {
                            showNewMonitorSheet = true
                        } label: {
                            Label("Add Website Monitor", systemImage: "plus")
                        }
                        .buttonStyle(.obPrimary(compact: true))
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(36)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.card))
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.card)
                            .stroke(OBColor.border(scheme), lineWidth: 1)
                    )
                } else {
                    ForEach(state.webMonitors) { monitor in
                        webMonitorCard(monitor)
                    }
                }
            }
            .padding(20)
        }
    }

    private func webMonitorCard(_ monitor: WebMonitorRule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(monitor.enabled ? OBColor.positive : .secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                    .padding(.top, 5)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(monitor.name)
                            .font(.system(size: 13.5, weight: .semibold))
                        statusPill(monitor.condition.displayName, color: OBColor.info)
                        statusPill(monitor.intervalSummary, color: .secondary)
                        if monitor.analyzeWithAgent {
                            statusPill("AI Analysis", color: OBColor.accent)
                        } else {
                            statusPill("0 Tokens", color: OBColor.positive)
                        }
                        if monitor.notifyOnce {
                            statusPill("Once", color: OBColor.warning)
                        }
                    }

                    Text(monitor.url)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .textSelection(.enabled)

                    Text(monitor.conditionSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        state.checkWebMonitorNow(id: monitor.id)
                    } label: {
                        Label("Check Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.obSecondary(compact: true))

                    Button {
                        state.toggleWebMonitor(id: monitor.id, enabled: !monitor.enabled)
                    } label: {
                        Image(systemName: monitor.enabled ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(.obSecondary(compact: true))
                    .help(monitor.enabled ? "Pause monitor" : "Resume monitor")

                    Button {
                        state.deleteWebMonitor(id: monitor.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.obSecondary(compact: true))
                    .help("Delete monitor")
                }
            }

            HStack(spacing: 14) {
                Text("ID: \(monitor.id)")
                Text("Checks: \(monitor.checkCount)")
                Text("Triggers: \(monitor.triggerCount)")
                if let lastChecked = monitor.lastCheckedAt {
                    Text("Last checked: \(formatTimestamp(lastChecked))")
                }
                if let nextCheck = monitor.nextCheckAt, monitor.enabled {
                    Text("Next: \(formatTimestamp(nextCheck))")
                }
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)

            if let status = monitor.lastStatusMessage, !status.isEmpty {
                Text(status)
                    .font(.system(size: 11.5))
                    .foregroundStyle(monitor.lastError != nil ? OBColor.critical : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.card))
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card)
                .stroke(OBColor.border(scheme), lineWidth: 1)
        )
    }

    private var newMonitorModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Website Monitor")
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("URL")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("https://example.com/page", text: $newMonitorURL)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Name (optional)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("e.g. Concert Tickets or Price Page", text: $newMonitorName)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Condition")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Picker("Condition", selection: $newMonitorCondition) {
                    ForEach(WebMonitorCondition.allCases) { cond in
                        Text(cond.displayName).tag(cond)
                    }
                }
                .labelsHidden()
            }

            if newMonitorCondition == .keywordAppears || newMonitorCondition == .keywordDisappears {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Keywords (comma-separated)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("e.g. In stock, Available", text: $newMonitorKeywords)
                        .textFieldStyle(.roundedBorder)
                }
            } else if newMonitorCondition == .regexMatch {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Regular Expression")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(#"e.g. \$([0-9]+(?:\.[0-9]+)?)"#, text: $newMonitorRegex)
                        .textFieldStyle(.roundedBorder)
                }
            }

            HStack {
                Text("Check interval (minutes):")
                    .font(.system(size: 12))
                Spacer()
                Stepper("\(newMonitorIntervalMinutes) min", value: $newMonitorIntervalMinutes, in: 1...1440, step: 5)
                    .font(.system(size: 12).monospacedDigit())
            }

            Toggle("Notify once, then auto-pause", isOn: $newMonitorNotifyOnce)
                .font(.system(size: 12))
            Toggle("Analyze changes with AI agent (uses tokens)", isOn: $newMonitorAnalyzeWithAgent)
                .font(.system(size: 12))

            HStack {
                Spacer()
                Button("Cancel") {
                    showNewMonitorSheet = false
                }
                .buttonStyle(.obSecondary(compact: true))

                Button("Create Monitor") {
                    let parsedKeywords = newMonitorKeywords
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    let req = WebMonitorCreateRequest(
                        name: newMonitorName,
                        url: newMonitorURL,
                        condition: newMonitorCondition,
                        keywords: parsedKeywords,
                        regexPattern: newMonitorRegex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : newMonitorRegex,
                        intervalSeconds: max(60, newMonitorIntervalMinutes * 60),
                        notifyOnce: newMonitorNotifyOnce,
                        analyzeWithAgent: newMonitorAnalyzeWithAgent
                    )
                    state.createWebMonitor(from: req)
                    newMonitorName = ""
                    newMonitorURL = ""
                    newMonitorKeywords = ""
                    newMonitorRegex = ""
                    newMonitorIntervalMinutes = 15
                    newMonitorNotifyOnce = false
                    newMonitorAnalyzeWithAgent = false
                    showNewMonitorSheet = false
                }
                .buttonStyle(.obPrimary(compact: true))
                .disabled(newMonitorURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    // MARK: - Helpers

    private func inspectorSection(title: String, text: String, isMonospaced: Bool, accentColor: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentColor ?? .secondary)
            Text(text)
                .font(isMonospaced ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(OBColor.surfaceSubtle(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control))
        }
    }

    private func statusPill(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: OBRadius.badge))
    }

    private func runStatusColor(_ run: ProactiveRunRecord) -> Color {
        if run.error != nil || run.status.lowercased().contains("fail") || run.status.lowercased().contains("block") {
            return OBColor.critical
        }
        if run.status.lowercased().contains("skip") {
            return OBColor.warning
        }
        return OBColor.positive
    }

    private func subagentStatusColor(_ status: SubagentStatus) -> Color {
        switch status {
        case .running: return OBColor.info
        case .completed: return OBColor.positive
        case .failed: return OBColor.critical
        case .cancelled: return OBColor.warning
        }
    }

    private func priorityColor(_ priority: TaskLedgerPriority) -> Color {
        switch priority {
        case .urgent: return OBColor.critical
        case .high: return OBColor.warning
        case .normal: return OBColor.info
        case .low: return .secondary
        }
    }

    private func taskStatusColor(_ status: TaskLedgerStatus) -> Color {
        switch status {
        case .open: return OBColor.info
        case .inProgress: return OBColor.accent
        case .waiting: return OBColor.warning
        case .done: return OBColor.positive
        case .cancelled: return .secondary
        }
    }

    private func formatTimestamp(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df.string(from: date)
    }
}
