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
    @State private var searching = false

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
        let search: Binding<String>? = switch navigation.tab {
        case .agenda: $navigation.agendaSearch
        case .websites: $navigation.monitorSearch
        case .history: $navigation.runSearch
        case .companion: nil
        }
        let prompt = switch navigation.tab {
        case .agenda: "Search tasks and schedules"
        case .websites: "Search monitors and URLs"
        case .history: "Search history"
        case .companion: ""
        }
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
        .workspaceSearch(prompt, text: search, inlineAt: 920, presentation: $searching, trailing: true) {
            OBSegmentedControl(label: "Schedule view", options: ScheduleNavigation.Tab.allCases.map {
                OBSegmentedOption(value: $0, title: $0.rawValue, icon: $0.icon)
            }, selection: $navigation.tab)
        }
        .toolbar {
            if navigation.tab != .companion && !(searching && search != nil) {
                ToolbarItem(placement: .primaryAction) { ScheduleFilters() }
                    .sharedBackgroundVisibility(.hidden)
            }
            if search != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation(reduced ? nil : .smooth(duration: 0.3)) { searching.toggle() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 32)
                            .background(searching ? Color.primary.opacity(0.14) : .clear, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .padding(2)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityLabel("Search")
                    .help("\(prompt) (⌘F)")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 0) {
                    if let newItem {
                        Button(action: newItem.perform) {
                            Image(systemName: newItem.symbol).frame(width: 34, height: 30)
                        }
                        .accessibilityLabel(newItem.title)
                        .help("\(newItem.title) (⌘N)")
                    }
                    Button { reloadID += 1 } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 34, height: 30)
                    }
                    .accessibilityLabel("Refresh Schedule")
                    .keyboardShortcut("r")
                    .help("Reload schedule, history and monitors (⌘R)")
                }
                .font(.system(size: 15, weight: .medium))
                .buttonStyle(.plain)
                .padding(2)
                .glassEffect(.regular, in: .capsule)
                .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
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
        @Bindable var model = state
        OBActionMenu {
            Toggle("Proactive Messages", systemImage: "bell.badge", isOn: $model.config.secondaryTelegram.allowProactiveMessages)
            Button("Telegram Settings…", systemImage: "paperplane") {
                state.navigate(to: .init(section: .telegram, pane: .agent))
                openWindow(id: "preferences")
            }
            Button("Quiet Hours…", systemImage: "moon") {
                state.navigate(to: .init(section: .notifications))
                openWindow(id: "preferences")
            }
            if state.schedule.tab == .agenda {
                Divider().padding(.horizontal, 9).frame(height: 9)
                Button("Pause All Schedules…", systemImage: "pause.circle", role: .destructive) {
                    confirmPauseAll = true
                }
                .disabled(!state.proactiveLoops.contains(where: \.enabled))
            }
        } label: {
            Image(systemName: !enabled ? "bell.slash" : !state.hasDeliveryOwner || !state.telegramAgentState.isRunning
                  ? "bell.badge" : "bell")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 38, height: 30)
        }
        .accessibilityLabel(delivery)
        .help("\(delivery) · Automatic checks and reminders require proactive messages, a numeric owner ID and a running Telegram agent.")
        .onChange(of: state.config.secondaryTelegram.allowProactiveMessages) { state.savePreference(\.secondaryTelegram.allowProactiveMessages) }
        .confirmationDialog("Pause all schedules?", isPresented: $confirmPauseAll, titleVisibility: .visible) {
            Button("Pause All Schedules", role: .destructive) { state.pauseAllProactiveLoops() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This pauses reminders, recurring tasks and daily analysis. Website monitors keep their current settings.")
        }
    }
}
