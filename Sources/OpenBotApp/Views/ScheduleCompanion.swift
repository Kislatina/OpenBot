import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

struct ScheduleCompanion: View {
    @Environment(AppState.self) private var state
    @Environment(WorkspaceFind.self) private var find
    @State private var highlighted: String?
    @State private var confirmRepair = false
    @State private var confirmArchive = false
    @State private var choosingBackupFolder = false

    var body: some View {
        let query = find.query(state.schedule.companionSearch)
        let rules = state.proactiveCompanionState.directives.flatMap {
            [$0.title, $0.instructions, $0.scope.displayName] + $0.sources + $0.targetChats
        }
        let history = state.recentAuditLogs.prefix(6).flatMap { [$0.summary, $0.trigger, $0.modelUsed] }
        let sections: [(String, [String])] = [
            ("Companion", ["Proactive check-ins Last scan Alerts today Activity Mac Telegram Typical wake time Completed scans Scan Now", state.proactiveCompanionState.lastScanSummary ?? ""]),
            ("Daily analysis", ["Morning Evening review chats commitments facts"]),
            ("Timing", ["Check for updates when I return Learn wake time from Telegram presence Morning briefing when I first come online Earliest briefing Check every Consider me away after Alerts per day Time between alerts"]),
            ("Sources and actions", ["Prepare drafts and research for commitments Read personal Telegram chats Watch new direct messages completed tasks Include groups Include broadcast channels Check connected calendars mail and notes"]),
            ("Watch rules", rules + ["Latest dry run", state.lastDryRunVerdict ?? ""]),
            ("Scan history", history + ["Scans Recorded cost Silent Alert"]),
            ("Maintenance", ["System health Run Doctor Repair All Archive Expired Memories Export Backup folder"])
        ]
        let ids = sections.filter { name, fields in
            (name != "Scan history" || !state.recentAuditLogs.isEmpty)
                && (query.matches(name) || fields.contains(where: query.matches))
        }.map(\.0)
        Form {
            if ids.isEmpty { ContentUnavailableView.search(text: query.text) }
            if ids.contains("Companion") {
                overview
                    .id("Companion")
            }
            if ids.contains("Daily analysis") { dailyAnalysis.id("Daily analysis") }
            CompanionPreferences(ids: ids)
            if ids.contains("Watch rules") { watchRules.id("Watch rules") }
            if ids.contains("Scan history") { audit.id("Scan history") }
            if ids.contains("Maintenance") { maintenance.id("Maintenance") }
        }
        .formStyle(.grouped)
        .onChange(of: query) { highlighted = nil }
        .searchResults(ids, current: highlighted) { highlighted = $0 }
        .onChange(of: state.config.proactiveCompanion) { state.savePreference(\.proactiveCompanion) }
    }

    private var overview: some View {
        @Bindable var model = state
        return Section {
            Toggle("Proactive check-ins", isOn: $model.config.proactiveCompanion.enabled)
            LabeledContent("Last scan") {
                if let date = state.proactiveCompanionState.lastPassiveScanAt {
                    Text(date, style: .relative)
                } else { Text("Never") }
            }
            LabeledContent("Alerts today", value: "\(state.proactiveCompanionState.nudgesToday) of \(state.config.proactiveCompanion.maxProactiveNudgesPerDay)")
            DisclosureGroup("Activity") {
                LabeledContent("Mac", value: state.ownerPresenceState.displayName)
                LabeledContent("Telegram", value: state.proactiveCompanionState.telegramOnline ? "Online" : "Offline")
                LabeledContent("Typical bedtime", value: state.proactiveCompanionState.typicalSleepTimeFormatted ?? "Learning")
                LabeledContent("Typical wake time", value: state.proactiveCompanionState.typicalWakeUpTimeFormatted ?? "Learning")
                LabeledContent("Completed scans", value: state.proactiveCompanionState.totalScansCompleted.formatted())
                if let summary = state.proactiveCompanionState.lastScanSummary, !summary.isEmpty {
                    Text(summary).textSelection(.enabled)
                }
            }
        } header: {
            HStack {
                Text("Companion")
                Spacer()
                Button(state.isRunningCompanionScan ? "Scanning…" : "Scan Now", obIcon: "arrow.clockwise") {
                    state.runProactiveCompanionScanNow()
                }
                .disabled(state.isRunningCompanionScan || !state.telegramAgentState.isRunning || !state.hasDeliveryOwner)
            }
        } footer: {
            Text("Checks for commitments and useful updates. Manual scans require a running Telegram agent and a numeric owner ID.")
        }
    }

    private var dailyAnalysis: some View {
        @Bindable var model = state
        return Section {
            Toggle("Daily analysis", isOn: $model.config.dailyAnalysis.enabled)
                .onChange(of: state.config.dailyAnalysis.enabled) { state.applyDailyAnalysisEnabledToggle() }
            if state.config.dailyAnalysis.enabled {
                sweep(.morning, "Morning")
                sweep(.evening, "Evening")
            }
        } header: {
            Text("Daily analysis")
        } footer: {
            Text("Twice a day, review chats and enabled sources for new commitments and facts. Missed checks can run after wake. Manage individual schedules in Agenda.")
        }
    }

    private func sweep(_ kind: DailyAnalysisLoopFactory.SweepKind, _ label: String) -> some View {
        let morning = kind == .morning
        let date = Binding<Date>(get: {
            let config = state.config.dailyAnalysis
            let hour = morning ? config.morningHour : config.eveningHour
            let minute = morning ? config.morningMinute : config.eveningMinute
            return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        }, set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            guard let hour = parts.hour, let minute = parts.minute else { return }
            if morning {
                state.config.dailyAnalysis.morningHour = hour
                state.config.dailyAnalysis.morningMinute = minute
            } else {
                state.config.dailyAnalysis.eveningHour = hour
                state.config.dailyAnalysis.eveningMinute = minute
            }
            state.applyDailyAnalysisTimeChange()
        })
        return DatePicker(selection: date, displayedComponents: .hourAndMinute) {
            Text(label)
            if let loop = state.proactiveLoops.first(where: { DailyAnalysisLoopFactory.systemKind(of: $0) == kind }) {
                if !loop.enabled {
                    Text("Paused in Agenda")
                } else if let next = loop.nextRunAt {
                    Text("Next \(next.formatted(date: .abbreviated, time: .shortened)) · \(loop.runCount) runs")
                }
            } else if !state.hasReminderOwner {
                Text("Requires a Telegram owner ID")
            } else {
                Text("No schedule. Turn daily analysis off and on to recreate it.")
            }
        }
        .accessibilityLabel("\(label) analysis time")
    }

    private var watchRules: some View {
        let directives = state.proactiveCompanionState.directives
        return Section("Watch rules (\(directives.count(where: \.enabled)) enabled)") {
            if directives.isEmpty {
                Text("Ask OpenBot in Telegram what to watch for, such as unread messages or missed commitments.")
                    .foregroundStyle(.secondary)
            }
            ForEach(directives) { CompanionRuleRow(directive: $0) }
            if let verdict = state.lastDryRunVerdict {
                LabeledContent("Latest dry run", value: verdict).textSelection(.enabled)
            }
        }
    }

    private var audit: some View {
        let stats = state.companionAuditLogStore.stats()
        return Section("Scan history") {
            LabeledContent("Scans", value: "\(stats.totalScans) total · \(stats.notifiedScans) alerts · \(stats.silentScans) silent")
            LabeledContent("Recorded cost", value: stats.totalCostUSD.formatted(.currency(code: "USD").precision(.fractionLength(4))))
            ForEach(state.recentAuditLogs.prefix(6)) { entry in
                DisclosureGroup {
                    Text(entry.summary).textSelection(.enabled)
                } label: {
                    VStack(alignment: .leading) {
                        Text("\(entry.trigger) · \(entry.modelUsed)")
                        Text("\(entry.timestamp.formatted()) · \(entry.isDryRun ? "Dry run" : entry.notifiedOwner ? "Alert" : "Silent")")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var maintenance: some View {
        Section("Maintenance") {
            HStack {
                Text("System health")
                Spacer()
                Button(state.isRunningDoctor ? "Checking…" : "Run Doctor") { state.runDoctorNow() }
                    .disabled(state.isRunningDoctor)
                Button("Repair All…") { confirmRepair = true }.disabled(state.isRunningDoctor)
                    .confirmationDialog("Run automated repairs?", isPresented: $confirmRepair, titleVisibility: .visible) {
                        Button("Repair All") { state.runDoctorNow(action: "repair") }
                        Button("Cancel", role: .cancel) {}
                    }
            }
            if let report = state.latestDoctorReport {
                ForEach(report.results) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(item.subsystem.displayName) · \(item.status.badge)").font(.headline)
                        Text(item.summary).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            if let note = state.lastWakeRecoveryNote { Text(note).foregroundStyle(.secondary) }
            Button("Archive Expired Memories…", obIcon: "archivebox") { confirmArchive = true }
                .disabled(!state.config.memoryVaultPlugin.enabled)
                .confirmationDialog("Archive expired temporary notes?", isPresented: $confirmArchive, titleVisibility: .visible) {
                    Button("Archive") { state.compactExpiredMemoriesNow() }
                    Button("Cancel", role: .cancel) {}
                }
            Button("Export Backup…", obIcon: "square.and.arrow.up") { choosingBackupFolder = true }
                .fileImporter(isPresented: $choosingBackupFolder, allowedContentTypes: [.folder]) { result in
                    do {
                        let url = try result.get()
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        state.exportBackupToDirectory(url)
                    } catch { state.statusBanner = error.localizedDescription }
                }
        }
    }
}

private struct CompanionPreferences: View {
    let ids: [String]
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var model = state
        let settings = $model.config.proactiveCompanion
        if ids.contains("Timing") { timing.id("Timing") }
        if ids.contains("Sources and actions") {
            Section("Sources and actions") {
                Toggle("Prepare drafts and research for commitments", isOn: settings.autoPrepareCommitments)
                Toggle("Read personal Telegram chats", isOn: settings.scanPrimaryTelegram)
                if settings.scanPrimaryTelegram.wrappedValue {
                    Toggle("Watch new direct messages for commitments and completed tasks", isOn: settings.realtimePrimaryTelegramWatcher)
                    Toggle("Include groups", isOn: settings.includeGroupsInPassiveScan)
                    Toggle("Include broadcast channels", isOn: settings.includeChannelsInPassiveScan)
                }
                Toggle("Check connected calendars, mail and notes", isOn: settings.scanPersonalConnectors)
            }.id("Sources and actions")
        }
    }

    private var timing: some View {
        @Bindable var model = state
        let settings = $model.config.proactiveCompanion
        return Section("Timing") {
            Toggle("Check for updates when I return", isOn: settings.presenceDetectionEnabled)
            Toggle("Learn wake time from Telegram presence", isOn: settings.trackTelegramPresence)
            Toggle("Morning briefing when I first come online", isOn: settings.morningWakeUpBriefingEnabled)
                .disabled(!settings.presenceDetectionEnabled.wrappedValue)
            if settings.morningWakeUpBriefingEnabled.wrappedValue {
                LabeledContent("Earliest briefing") {
                    OBDropdownPicker(label: "Earliest briefing", selection: settings.wakeUpEarliestHour,
                        options: (4...12).map { OBDropdownOption(value: $0, title: String(format: "%02d:00", $0)) }).fixedSize()
                }
                .disabled(!settings.presenceDetectionEnabled.wrappedValue)
            }
            minutes("Check every", settings.passiveScanIntervalMinutes, choices: [15, 30, 45, 60, 120, 180, 360])
            minutes("Consider me away after", settings.awayThresholdMinutes, choices: [10, 30, 45, 60, 120, 240])
            Stepper("Alerts per day: \(settings.maxProactiveNudgesPerDay.wrappedValue)", value: settings.maxProactiveNudgesPerDay, in: 1...24)
            Stepper("Time between alerts: \(settings.minMinutesBetweenNudges.wrappedValue) min",
                    value: settings.minMinutesBetweenNudges, in: 15...360, step: 15)
        }
    }

    private func minutes(_ label: String, _ value: Binding<Int>, choices: [Int]) -> some View {
        LabeledContent(label) {
            OBDropdownPicker(label: label, selection: value,
                options: Set(choices + [value.wrappedValue]).sorted().map { OBDropdownOption(value: $0, title: "\($0) min") }).fixedSize()
        }
    }
}

private struct CompanionRuleRow: View {
    @Environment(AppState.self) private var state
    let directive: CompanionDirective
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle(isOn: Binding(get: { directive.enabled }, set: { state.toggleCompanionDirective(id: directive.id, enabled: $0) })) {
                Text(directive.title).font(.headline)
                Text("\(directive.priority.rawValue.capitalized) · \(directive.scope.displayName)")
            }
            Text(directive.instructions).textSelection(.enabled)
            if directive.onlyIfUnread { Text("Unread only").foregroundStyle(.secondary) }
            if directive.bypassQuietHoursAndCooldown {
                Label("Ignores quiet hours and cooldown", obIcon: "exclamationmark.triangle")
                    .foregroundStyle(OBColor.warning)
            }
            if !directive.sources.isEmpty { Text("Sources: \(directive.sources.joined(separator: ", "))") }
            if !directive.targetChats.isEmpty { Text("Chats: \(directive.targetChats.joined(separator: ", "))") }
            if let date = directive.lastTriggeredAt {
                Text("Triggered \(directive.triggerCount) times · \(date.formatted())").foregroundStyle(.secondary)
            }
            HStack {
                Button("Dry Run") { state.runDirectiveDryRun(directiveID: directive.id) }
                    .disabled(state.isRunningCompanionScan || !state.hasDeliveryOwner)
                Button("Delete Rule…", role: .destructive) { deleting = true }
                    .confirmationDialog("Delete “\(directive.title)”?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete Rule", role: .destructive) { state.deleteCompanionDirective(id: directive.id) }
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }
    }
}
