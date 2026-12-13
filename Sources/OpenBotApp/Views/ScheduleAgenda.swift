import OpenBotCore
import SwiftUI

enum AgendaFilter: String, CaseIterable {
    case all = "All"
    case active = "Active"
    case overdue = "Overdue"
    case scheduled = "Scheduled"
    case paused = "Paused"
    case done = "Done"
    case cancelled = "Cancelled"

    func includes(_ item: ActivityItem, now: Date) -> Bool {
        switch self {
        case .all: true
        case .active: item.isActive
        case .overdue: item.task?.status.isActive == true && (item.task?.dueAt ?? .distantFuture) < now
        case .scheduled: item.schedules.contains(where: \.enabled)
        case .paused: item.isPaused
        case .done: item.task?.status == .done || (item.task == nil && item.schedules.allSatisfy(\.isFinished))
        case .cancelled: item.task?.status == .cancelled
        }
    }
}

struct ScheduleAgenda: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var navigation = state.schedule
        TimelineView(.everyMinute) { clock in
            let matching = state.activityItems.filter {
                navigation.agendaFilter.includes($0, now: clock.date) && $0.matches(navigation.agendaSearch)
            }
            let filtered = navigation.day.map { day in matching.filter { $0.occurs(on: day) } } ?? matching
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    OBSearchField(placeholder: "Search tasks and schedules", text: $navigation.agendaSearch)
                        .frame(maxWidth: 360)
                    Spacer(minLength: 0)
                    ScheduleFilterMenu(label: "Task filter", selection: $navigation.agendaFilter)
                    ScheduleDeliveryMenu()
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                Divider()
                HStack(spacing: 0) {
                    ScheduleMonth(items: matching, today: Calendar.current.startOfDay(for: clock.date), selection: $navigation.day)
                        .frame(width: 278)
                    Divider()
                    agenda(filtered, now: clock.date)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder private func agenda(_ filtered: [ActivityItem], now: Date) -> some View {
        @Bindable var navigation = state.schedule
        VStack(spacing: 0) {
            HStack {
                Text(navigation.day?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "All dates")
                    .font(.headline)
                Spacer()
                Text(filtered.count.formatted()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.top, 16)
            if filtered.isEmpty {
                if navigation.agendaFilter != .all || navigation.day != nil || !navigation.agendaSearch.isEmpty {
                    ContentUnavailableView {
                        Label("No Matching Tasks", obIcon: "line.3.horizontal.decrease")
                    } description: {
                        Text("Try a different day, status or search term.")
                    } actions: {
                        Button("Clear Filters") { navigation.clearAgendaFilters() }
                        Button("New Task") { navigation.editor = .task(nil) }
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Tasks Yet", obIcon: "checklist")
                    } description: {
                        Text("Add a task with an optional deadline or Telegram reminder.")
                    } actions: {
                        Button("New Task", obIcon: "plus") { navigation.editor = .task(nil) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                ScheduleActionList(title: "Agenda", items: filtered) { item in
                    VStack(spacing: 0) {
                        if let task = item.task {
                            LedgerTaskRow(item: task, hasReminders: !item.schedules.isEmpty,
                                          overdue: task.status.isActive && (task.dueAt ?? .distantFuture) < now)
                        }
                        ForEach(item.schedules) { loop in
                            if item.task != nil || loop.id != item.schedules.first?.id { Divider() }
                            ActivityScheduleRow(loop: loop, task: item.task)
                        }
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}

private struct LedgerTaskRow: View {
    @Environment(AppState.self) private var state
    let item: TaskLedgerItem
    let hasReminders: Bool
    let overdue: Bool
    @State private var deleting = false
    @State private var followingUp = false

    private var completionTitle: String {
        item.status.isActive ? "Mark “\(item.title)” done" : "Reopen “\(item.title)”"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(completionTitle, obIcon: item.status == .done ? "checkmark.circle.fill"
                   : item.status == .cancelled ? "xmark.circle" : "circle") {
                changeStatus(item.status.isActive ? .done : .open)
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            .foregroundStyle(item.status == .done ? OBColor.positive : .secondary)
            .buttonStyle(.plain)
            .help(completionTitle)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.body.weight(.medium)).strikethrough(!item.status.isActive)
                    .fixedSize(horizontal: false, vertical: true)
                if !item.details.isEmpty {
                    Text(item.details).foregroundStyle(.secondary).lineLimit(1).help(item.details)
                }
                if let person = item.counterparty, !person.isEmpty {
                    Label(person, obIcon: "person").foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { metadata }.fixedSize()
                    VStack(alignment: .leading, spacing: 3) { metadata }
                }
                .font(.callout)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if item.status.isActive {
                Button(followingUp ? "Following Up…" : "Follow Up in Telegram", obIcon: "paperplane") {
                    followingUp = true
                    Task {
                        await state.followUpLedgerTaskInChat(item)
                        followingUp = false
                    }
                }
                .labelStyle(.iconOnly)
                .disabled(followingUp || !state.telegramAgentState.isRunning)
                .help(state.telegramAgentState.isRunning ? "Follow up in Telegram" : "Start the Telegram agent to follow up")
            }
            Menu("Task Actions", obIcon: "ellipsis.circle") { actions }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().accessibilityLabel("Actions for \(item.title)").help("Task actions")
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .contextMenu { actions }
        .confirmationDialog("Delete “\(item.title)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Task", role: .destructive) { state.deleteLedgerTask(id: item.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(hasReminders ? "The task will be removed. Its schedules will be paused and kept separately."
                              : "This removes the task from the local list.")
        }
    }

    @ViewBuilder private var metadata: some View {
        Label(item.status.displayName, obIcon: item.status.isActive ? "circle.dotted" : "checklist")
            .foregroundStyle(.secondary)
        if item.priority != .normal {
            Label(item.priority.displayName, obIcon: "flag.fill")
                .foregroundStyle(item.priority == .urgent ? OBColor.critical : .secondary)
        }
        if let due = item.dueAt {
            Label("\(overdue ? "Overdue" : "Due") \(due.formatted(date: .abbreviated, time: .shortened))",
                  obIcon: overdue ? "exclamationmark.triangle" : "calendar")
                .foregroundStyle(overdue ? OBColor.critical : .secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Edit Task…", obIcon: "pencil") { state.schedule.editor = .task(item) }
        Picker("Status", selection: Binding(get: { item.status }, set: changeStatus)) {
            ForEach(TaskLedgerStatus.allCases) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.menu)
        Button("Copy Task ID", obIcon: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.id, forType: .string)
        }
        Divider()
        Button("Delete Task…", obIcon: "trash", role: .destructive) { deleting = true }
    }

    private func changeStatus(_ status: TaskLedgerStatus) {
        guard status != item.status else { return }
        state.setLedgerTaskStatus(id: item.id, status: status)
    }
}

struct LedgerTaskEditor: View {
    private struct Draft: Equatable {
        var title: String
        var details: String
        var priority: TaskLedgerPriority
        var hasDeadline: Bool
        var due: Date
        var remind = false
    }

    @Environment(AppState.self) private var state
    private let item: TaskLedgerItem?
    @State private var initial: Draft
    @State private var draft: Draft
    @FocusState private var focused: Bool

    init(item: TaskLedgerItem?, selectedDay: Date?) {
        self.item = item
        let now = Date()
        let calendar = Calendar.current
        let proposed = selectedDay.flatMap { day in
            calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day).map { max(now, $0) }
        } ?? calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let initial = Draft(title: item?.title ?? "", details: item?.details ?? "", priority: item?.priority ?? .normal,
                            hasDeadline: item?.dueAt != nil || (item == nil && selectedDay != nil), due: item?.dueAt ?? proposed)
        _initial = State(initialValue: initial)
        _draft = State(initialValue: initial)
    }

    private var reminder: Bool { draft.hasDeadline && draft.remind }
    private var valid: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!reminder || (draft.due > Date() && state.hasReminderOwner))
    }

    var body: some View {
        ScheduleForm(title: item == nil ? "New Task" : "Edit Task", action: item == nil ? "Add Task" : "Save Changes",
                     changed: draft != initial, valid: valid, save: save) {
            Section {
                TextField("Title", text: $draft.title, prompt: Text("Task or commitment"))
                    .focused($focused)
                TextField("Details", text: $draft.details, prompt: Text("Optional context"), axis: .vertical)
                    .lineLimit(2...6)
                LabeledContent("Priority") {
                    OBSegmentedControl(label: "Priority", options: TaskLedgerPriority.allCases.map {
                        OBSegmentedOption(value: $0, title: $0.displayName)
                    }, selection: $draft.priority)
                }
            }
            Section {
                Toggle("Set a deadline", isOn: $draft.hasDeadline)
                if draft.hasDeadline {
                    DatePicker("Due", selection: $draft.due)
                    if item == nil { Toggle("Remind me in Telegram", isOn: $draft.remind) }
                }
            } footer: {
                if let item, state.activityItems.contains(where: { $0.task?.id == item.id && !$0.schedules.isEmpty }) {
                    Text("Changing this deadline keeps linked reminders at their own times. Edit each reminder in Agenda.")
                } else if reminder {
                    if draft.due <= Date() {
                        Text("Choose a future time for this reminder.").foregroundStyle(OBColor.critical)
                    } else if !state.hasReminderOwner {
                        Text("Set a numeric owner ID in Telegram settings or turn off the reminder to save a local task.")
                    } else if !state.config.secondaryTelegram.allowProactiveMessages || !state.telegramAgentState.isRunning || !state.hasDeliveryOwner {
                        Text("Delivery requires proactive messages, a numeric owner ID and a running Telegram agent.")
                    }
                }
            }
        }
        .onAppear { focused = true }
    }

    private func save() async throws {
        try await state.saveLedgerTask(original: item, title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                                       details: draft.details, priority: draft.priority, dueAt: draft.hasDeadline ? draft.due : nil,
                                       remindAtDueDate: reminder)
        if item == nil { state.schedule.clearAgendaFilters() }
    }
}

private struct ScheduleMonth: View {
    let items: [ActivityItem]
    let today: Date
    @Binding var selection: Date?
    @State private var page: Date?
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var showCounts
    @State private var hovered: Date?

    @AppStorage("chiefTint") private var chiefTint = ResidentAgent.Tint.pearl

    private var accent: Color {
        chiefTint.chatColor.mix(with: scheme == .dark ? .white : .black,
                                by: scheme == .dark ? 0.32 : 0.38, in: .perceptual)
    }

    var body: some View {
        let month = calendar.dateInterval(of: .month, for: page ?? selection ?? today)?.start ?? today
        let first = calendar.dateInterval(of: .weekOfYear, for: month)?.start ?? month
        let offset = calendar.dateComponents([.day], from: first, to: month).day ?? 0
        let length = calendar.range(of: .day, in: .month, for: month)?.count ?? 31
        let weeks = (offset + length + 6) / 7
        let counts = dayCounts(calendar: calendar)
        VStack(spacing: OBSpace.md) {
            HStack(spacing: OBSpace.xs) {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                monthButton(-1, from: month)
                monthButton(1, from: month)
            }
            Grid(horizontalSpacing: OBSpace.xs, verticalSpacing: OBSpace.xs) {
                GridRow {
                    ForEach(0..<7, id: \.self) { index in
                        Text(calendar.shortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                            .font(.caption.weight(.medium)).foregroundStyle(OBColor.supportingText)
                            .lineLimit(1).minimumScaleFactor(0.7).frame(width: 32, height: 20)
                    }
                }
                ForEach(0..<weeks, id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { index in
                            let day = calendar.date(byAdding: .day, value: week * 7 + index, to: first) ?? first
                            dateButton(day, count: counts[day, default: 0], inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month))
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button {
                    page = today
                    selection = today
                } label: {
                    Label("Today", obIcon: "calendar").fontWeight(.medium).foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Button("All dates") { selection = nil }
                    .buttonStyle(.bordered).disabled(selection == nil)
            }
            Spacer(minLength: 0)
        }
        .tint(accent)
        .padding(14)
    }

    private func monthButton(_ delta: Int, from month: Date) -> some View {
        let title = delta < 0 ? "Previous month" : "Next month"
        return Button {
            page = calendar.date(byAdding: .month, value: delta, to: month)
        } label: {
            Label(title, obIcon: delta < 0 ? "chevron.left" : "chevron.right")
                .labelStyle(.iconOnly).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(Text(title))
    }

    private func dateButton(_ day: Date, count: Int, inMonth: Bool) -> some View {
        let selected = selection == day
        let current = day == today
        let shape = RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
        let intensity: Double = switch count {
        case 0: 0
        case 1: 0.16
        case 2: 0.28
        case 3...4: scheme == .dark ? 0.68 : 0.42
        case 5...7: scheme == .dark ? 0.80 : 0.56
        default: 0.94
        }
        let inverted = selected || count >= (scheme == .dark ? 3 : 8)
        let ink: Color = inverted ? (scheme == .dark ? .black : .white)
            : inMonth || count > 0 ? .primary : OBColor.supportingText
        let summary = count == 1 ? "1 item" : "\(count.formatted()) items"
        return Button {
            selection = selected ? nil : day
            page = day
        } label: {
            VStack(spacing: 0) {
                Text(day.formatted(.dateTime.day()))
                    .fontWeight(current || count > 0 || selected ? .semibold : .regular)
                if showCounts && count > 0 {
                    Text(count.formatted()).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .monospacedDigit().foregroundStyle(ink)
            .frame(width: 32, height: 32)
            .background(accent.opacity(selected ? 1 : intensity), in: shape)
            .overlay {
                if selected {
                    shape.strokeBorder(ink, lineWidth: 1.5).padding(2)
                } else if current {
                    shape.strokeBorder(inverted ? ink : accent, lineWidth: 1.5)
                } else if hovered == day {
                    shape.strokeBorder(ink.opacity(0.5))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = day } else if hovered == day { hovered = nil }
        }
        .help("\(summary) including deadlines and next runs")
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(current ? "Today, \(summary)" : summary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func dayCounts(calendar: Calendar) -> [Date: Int] {
        var counts: [Date: Int] = [:]
        for item in items {
            var days: Set<Date> = []
            if let due = item.task?.dueAt { days.insert(calendar.startOfDay(for: due)) }
            for loop in item.schedules where loop.enabled {
                if let next = loop.nextRunAt { days.insert(calendar.startOfDay(for: next)) }
            }
            for day in days { counts[day, default: 0] += 1 }
        }
        return counts
    }

}
