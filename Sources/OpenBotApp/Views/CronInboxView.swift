import OpenBotCore
import SwiftUI

/// Navigation and unsent follow-ups live for this session, independently of view recreation.
@MainActor @Observable
final class ScheduleNavigation {
    enum Tab: String, CaseIterable {
        case agenda = "Agenda"
        case history = "History"
        case websites = "Websites"
        case companion = "Companion"

        var icon: OBIcon {
            switch self {
            case .agenda: .book
            case .history: .activity
            case .websites: .globe
            case .companion: .sparkles
            }
        }
    }

    enum Editor: Identifiable {
        case task(TaskLedgerItem?)
        case schedule(ProactiveLoop, taskID: String?)
        case monitor(WebMonitorRule?)

        var id: String {
            switch self {
            case .task(let item): item?.id ?? "new-task"
            case .schedule(let loop, _): loop.id
            case .monitor(let rule): rule?.id ?? "new-monitor"
            }
        }
    }

    var tab = Tab.agenda
    var editor: Editor?
    var day: Date?
    var agendaSearch = ""
    var agendaFilter = AgendaFilter.all
    var runSearch = ""
    var outcome: ProactiveRunRecord.Outcome?
    var historySelection: HistorySelection?
    var followUps: [Int64: String] = [:]
    var sending: Set<Int64> = []
    var monitorSearch = ""
    var monitorFilter = MonitorFilter.all

    func showHistory(for loop: ProactiveLoop) {
        historySelection = nil
        outcome = nil
        runSearch = loop.id
        tab = .history
    }

    func clearAgendaFilters() {
        agendaSearch = ""
        agendaFilter = .all
        day = nil
    }
}

struct CronInboxView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appearanceCanvas) private var canvas
    @OBReducedMotion private var reduced
    @State private var reloadID = 0

    private var newItem: WorkspaceNewItem? {
        switch state.schedule.tab {
        case .agenda:
            WorkspaceNewItem(title: "New Task…", symbol: "plus") { state.schedule.editor = .task(nil) }
        case .websites:
            WorkspaceNewItem(title: "New Website Monitor…", symbol: "plus") { state.schedule.editor = .monitor(nil) }
        case .history, .companion:
            nil
        }
    }

    private var subtitle: String {
        switch state.schedule.tab {
        case .agenda: "\(state.activeActivityCount) active"
        case .history: state.schedule.runSearch.isEmpty && state.schedule.outcome == nil
            ? "\(state.proactiveRunHistory.count) recent runs" : "Filtered history"
        case .websites: "\(state.webMonitors.count(where: \.enabled)) of \(state.webMonitors.count) enabled"
        case .companion: state.config.proactiveCompanion.enabled ? "Check-ins on" : "Check-ins off"
        }
    }

    var body: some View {
        @Bindable var navigation = state.schedule
        ZStack {
            switch navigation.tab {
            case .agenda: ScheduleAgenda()
            case .history: ScheduleHistory()
            case .websites: WebsiteMonitors()
            case .companion: ScheduleCompanion()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvas)
        .animation(reduced ? nil : OBMotion.panel, value: navigation.tab)
        .navigationSubtitle(subtitle)
        .focusedSceneValue(\.workspaceNewItem, navigation.editor == nil ? newItem : nil)
        .toolbar {
            ToolbarItem(placement: .principal) {
                OBSegmentedControl(label: "Schedule view", options: ScheduleNavigation.Tab.allCases.map {
                    OBSegmentedOption(value: $0, title: $0.rawValue, icon: $0.icon)
                }, selection: $navigation.tab)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .primaryAction) {
                if let newItem {
                    Button(newItem.title, obIcon: newItem.symbol, action: newItem.perform)
                        .help("\(newItem.title) (⌘N)")
                }
                Button("Refresh Schedule", obIcon: "arrow.clockwise") { reloadID += 1 }
                    .keyboardShortcut("r")
                    .help("Reload schedule, history and monitors (⌘R)")
            }
        }
        .task(id: reloadID) {
            await state.refreshSchedule()
            if reloadID > 0 && !Task.isCancelled { state.statusBanner = "Schedule refreshed." }
        }
        .sheet(item: $navigation.editor) { editor in
            switch editor {
            case .task(let item): LedgerTaskEditor(item: item, selectedDay: navigation.day)
            case .schedule(let loop, let taskID): ScheduleEditor(loop: loop, taskID: taskID)
            case .monitor(let rule): MonitorEditor(rule: rule)
            }
        }
    }
}

/// Table rows combine their controls into one accessibility element on macOS.
/// These rows have independent buttons and menus, but no row-level selection.
struct ScheduleActionList<Item: Identifiable, Row: View>: View {
    let title: String
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        row(item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        if item.id != items.last?.id { Divider() }
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .accessibilityLabel(title)
    }
}

/// All three schedule editors share keyboard behavior, cancellation and inline save errors.
struct ScheduleForm<Fields: View>: View {
    let title: String
    let action: String
    let changed: Bool
    let valid: Bool
    var height: CGFloat = 460
    let save: () async throws -> Void
    @ViewBuilder let fields: () -> Fields

    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader).padding(.top, 20)
            Form { fields() }
                .formStyle(.grouped)
                .disabled(saving)
            if let error {
                Label(error, obIcon: "exclamationmark.triangle")
                    .foregroundStyle(OBColor.critical)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding([.horizontal, .bottom], 16)
            }
            HStack {
                if saving { ProgressView("Saving…").controlSize(.small) }
                Spacer()
                OBDraftCancelButton().disabled(saving)
                Button(action) {
                    guard !saving else { return }
                    saving = true
                    error = nil
                    Task {
                        do {
                            try await save()
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                            AccessibilityNotification.Announcement(error.localizedDescription).post()
                            saving = false
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid || !changed || saving)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(minWidth: 470, idealWidth: 530, minHeight: 380, idealHeight: height)
        .obDraftEditor(hasChanges: changed, busy: saving)
    }
}

/// The menu describes automatic delivery, which also controls scheduled website checks.
struct ScheduleDeliveryMenu: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @State private var confirmPauseAll = false

    private var delivery: String {
        if !state.config.secondaryTelegram.allowProactiveMessages { return "Delivery off" }
        if !state.hasDeliveryOwner { return "Set up Telegram" }
        if !state.telegramAgentState.isRunning { return "Telegram offline" }
        return "Delivery on"
    }

    var body: some View {
        let enabled = state.config.secondaryTelegram.allowProactiveMessages
        ScheduleGlassMenu(title: delivery, symbol: enabled ? "bell" : "bell.slash",
                          tint: enabled ? .accentColor : .secondary) {
            ScheduleMenuRow(title: "Proactive Messages", symbol: "bell.badge", checked: enabled) {
                state.config.secondaryTelegram.allowProactiveMessages.toggle()
            }
            ScheduleMenuRow(title: "Telegram Settings…", symbol: "paperplane") {
                state.navigate(to: .init(section: .telegram, pane: .agent))
                openWindow(id: "preferences")
            }
            ScheduleMenuRow(title: "Quiet Hours…", symbol: "moon") {
                state.navigate(to: .init(section: .notifications))
                openWindow(id: "preferences")
            }
            if state.schedule.tab == .agenda {
                Divider().padding(.horizontal, 9).frame(height: 9)
                ScheduleMenuRow(title: "Pause All Schedules…", symbol: "pause.circle", role: .destructive) {
                    confirmPauseAll = true
                }
                .disabled(!state.proactiveLoops.contains(where: \.enabled))
            }
        }
        .help("Automatic checks and reminders require proactive messages, a numeric owner ID and a running Telegram agent.")
        .onChange(of: state.config.secondaryTelegram.allowProactiveMessages) { state.savePreference(\.secondaryTelegram.allowProactiveMessages) }
        .confirmationDialog("Pause all schedules?", isPresented: $confirmPauseAll, titleVisibility: .visible) {
            Button("Pause All Schedules", role: .destructive) { state.pauseAllProactiveLoops() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This pauses reminders, recurring tasks and daily analysis. Website monitors keep their current settings.")
        }
    }
}
