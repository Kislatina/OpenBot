import OpenBotCore
import SwiftUI

struct ActivityScheduleRow: View {
    @Environment(AppState.self) private var state
    let loop: ProactiveLoop
    let task: TaskLedgerItem?
    @State private var expanded = false
    @State private var deleting = false
    @State private var runNow = false

    private var system: Bool { DailyAnalysisLoopFactory.isDailyAnalysisLoop(loop) }
    private var running: Bool { state.runningScheduleIDs.contains(loop.id) }
    private var closed: Bool { task?.status.isActive == false }
    private var title: String { task?.title == loop.name ? "Reminder" : loop.name }

    var body: some View {
        HStack(spacing: 12) {
            timing.frame(minWidth: 76, idealWidth: 86)
                .foregroundStyle(loop.enabled ? Color.primary : Color.secondary)
                .accessibilityElement(children: .combine)
            Divider().frame(height: 34)
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide schedule details" : "Show schedule details")
                .accessibilityLabel("Schedule details for \(loop.name)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                Text(loop.schedule.summary + (loop.respectQuietHours ? " · Quiet hours" : ""))
                    .font(.callout).foregroundStyle(.secondary)
                if expanded {
                    Text("\(loop.actionMode.displayName) · \(loop.runCount) runs")
                    if let last = loop.lastStatus { Text(last).textSelection(.enabled) }
                    Text(loop.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    if system {
                        Button("Daily Analysis Settings") { state.schedule.tab = .companion }.buttonStyle(.link)
                    }
                }
                if let error = loop.lastError {
                    Text(error).foregroundStyle(OBColor.critical).lineLimit(expanded ? nil : 2).textSelection(.enabled)
                }
            }
            Spacer(minLength: 4)
            if running {
                ProgressView().controlSize(.small).accessibilityLabel("Running \(loop.name)")
            } else if !loop.isFinished {
                Button(loop.enabled ? "Pause" : "Resume", systemImage: loop.enabled ? "pause.fill" : "play.fill") {
                    state.toggleProactiveLoop(id: loop.id, enabled: !loop.enabled)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help(!loop.enabled && closed ? "Reopen the task before resuming" : loop.enabled ? "Pause schedule" : "Resume schedule")
                .accessibilityLabel("\(loop.enabled ? "Pause" : "Resume") \(loop.name)")
                .disabled(!loop.enabled && closed)
            }
            Menu("Schedule Actions", systemImage: "ellipsis.circle") { actions }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().accessibilityLabel("Schedule actions for \(loop.name)").help("Schedule actions")
        }
        .padding(.vertical, 11).padding(.horizontal, 6)
        .contentShape(Rectangle())
        .contextMenu { actions }
        .confirmationDialog("Delete “\(loop.name)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Schedule", role: .destructive) { state.deleteProactiveLoop(id: loop.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(task == nil ? "Past runs will stay in History." : "The linked task and its deadline will be kept.")
        }
        .confirmScheduleRun(loop, isPresented: $runNow)
    }

    private var timing: some View {
        VStack(spacing: 3) {
            if loop.enabled, let next = loop.nextRunAt, !loop.isFinished {
                Text(next, style: .time).font(.body.weight(.medium)).monospacedDigit()
                Text(next.formatted(.dateTime.month(.abbreviated).day())).font(.caption).foregroundStyle(.secondary)
            } else {
                Image(systemName: loop.isFinished ? "checkmark.circle" : loop.enabled ? "bell" : "pause.circle")
                    .accessibilityHidden(true)
                Text(loop.isFinished ? "Finished" : loop.enabled ? "Waiting" : "Paused").font(.caption)
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var actions: some View {
        if system {
            Button("Daily Analysis Settings", systemImage: "gearshape") { state.schedule.tab = .companion }
        } else if !loop.isFinished {
            Button("Edit Schedule…", systemImage: "pencil") { state.schedule.editor = .schedule(loop, taskID: task?.id) }
                .disabled(running)
        }
        Button("Show History", systemImage: "clock.arrow.circlepath") { state.schedule.showHistory(for: loop) }
        Button("Run Now…", systemImage: "play") { runNow = true }
            .disabled(closed || running || !state.telegramAgentState.isRunning)
        Button("Copy Schedule ID", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(loop.id, forType: .string)
        }
        Divider()
        Button("Delete Schedule…", systemImage: "trash", role: .destructive) { deleting = true }
            .disabled(running)
    }
}

extension View {
    func confirmScheduleRun(_ loop: ProactiveLoop, isPresented: Binding<Bool>) -> some View {
        modifier(ScheduleRunConfirmation(loop: loop, showing: isPresented))
    }
}

private struct ScheduleRunConfirmation: ViewModifier {
    @Environment(AppState.self) private var state
    let loop: ProactiveLoop
    @Binding var showing: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog("Run “\(loop.name)” now?", isPresented: $showing, titleVisibility: .visible) {
            Button("Run Now") { Task { await state.runProactiveLoopNow(id: loop.id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .oneShot = loop.schedule, !loop.isFinished {
                Text("This consumes the one-time reminder and may send a Telegram message.")
            } else {
                Text("This starts an extra run now and may send a Telegram message.")
            }
        }
    }
}

struct ScheduleEditor: View {
    @Environment(AppState.self) private var state
    @State private var loop: ProactiveLoop
    private let original: ProactiveLoop
    private let taskID: String?

    init(loop: ProactiveLoop, taskID: String?) {
        _loop = State(initialValue: loop)
        self.original = loop
        self.taskID = taskID
    }

    private var past: Bool {
        if case .oneShot(let fire) = loop.schedule, original.schedule != loop.schedule { return fire <= Date() }
        return false
    }

    @ViewBuilder private var timing: some View {
        switch loop.schedule {
        case .oneShot(let date):
            DatePicker("Remind at", selection: Binding(get: { date }, set: { loop.schedule = .oneShot(fireAt: $0) }))
        case .daily(let hour, let minute, let days):
            DatePicker("Time", selection: Binding(get: {
                Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            }, set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                loop.schedule = .daily(hour: parts.hour ?? hour, minute: parts.minute ?? minute, weekdays: days)
            }), displayedComponents: .hourAndMinute)
            LabeledContent("Repeat") { Text(loop.schedule.summary) }
        case .interval(let seconds):
            Stepper("Every \(seconds / 60) minutes", value: Binding(get: { seconds / 60 }, set: {
                loop.schedule = .interval(seconds: $0 * 60)
            }), in: 1...525600)
        case .onFirstOnline(let hour):
            Stepper("First online after \(hour):00", value: Binding(get: { hour }, set: {
                loop.schedule = .onFirstOnline(afterHour: $0)
            }), in: 0...23)
        case .webhook:
            Text(loop.schedule.summary)
        }
    }

    var body: some View {
        let valid = !loop.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !loop.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !past
        ScheduleForm(title: "Edit Schedule", action: "Save Changes", changed: loop != original, valid: valid, save: {
            try await state.saveSchedule(loop, original: original, taskID: taskID)
        }) {
            Section(loop.actionMode.displayName) {
                TextField("Name", text: $loop.name)
                TextField("Message or instructions", text: $loop.prompt, axis: .vertical).lineLimit(3...8)
            }
            Section {
                timing
                Toggle("Respect quiet hours", isOn: $loop.respectQuietHours)
            } footer: {
                if past {
                    Text("Choose a future reminder time.").foregroundStyle(OBColor.critical)
                } else if taskID != nil {
                    Text("Changing this reminder keeps the task deadline.")
                }
            }
        }
    }
}
