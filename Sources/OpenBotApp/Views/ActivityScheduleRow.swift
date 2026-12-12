import OpenBotCore
import SwiftUI

struct ActivityScheduleRow: View {
    @Environment(AppState.self) private var state
    let loop: ProactiveLoop
    let task: TaskLedgerItem?
    @State private var expanded = false
    @State private var editing = false
    @State private var deleting = false
    @State private var running = false

    private var system: Bool { DailyAnalysisLoopFactory.isDailyAnalysisLoop(loop) }

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 3) {
                if loop.enabled, let next = loop.nextRunAt, !loop.isFinished {
                    Text(next, style: .time).font(.system(size: 15, weight: .medium, design: .rounded))
                        .monospacedDigit()
                    Text(next.formatted(.dateTime.month(.abbreviated).day())).font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: loop.isFinished ? "checkmark.circle" : loop.enabled ? "bell" : "pause.circle")
                    Text(loop.isFinished ? "Finished" : loop.enabled ? "Waiting" : "Paused").font(.caption)
                }
            }.frame(width: 84).foregroundStyle(loop.enabled ? Color.primary : Color.secondary)
            Rectangle().fill(.primary.opacity(0.1)).frame(width: 1, height: 32)
            VStack(alignment: .leading, spacing: 5) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(task == nil ? loop.name : "Reminder")
                            .font(.system(size: 14, weight: .medium)).multilineTextAlignment(.leading)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }.buttonStyle(.plain).help("Show schedule details")
                Text(loop.schedule.summary + (loop.respectQuietHours ? " · Quiet hours" : ""))
                    .font(.callout).foregroundStyle(.secondary)
                if expanded {
                    Text("\(loop.actionMode.displayName) · \(loop.runCount) runs")
                    if let last = loop.lastStatus { Text(last).textSelection(.enabled) }
                    Text(loop.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let error = loop.lastError {
                    Text(error).foregroundStyle(OBColor.critical).lineLimit(expanded ? nil : 2)
                }
            }
            Spacer(minLength: 4)
            if !loop.isFinished {
                Button(loop.enabled ? "Pause" : "Resume", systemImage: loop.enabled ? "pause.fill" : "play.fill") {
                    state.toggleProactiveLoop(id: loop.id, enabled: !loop.enabled)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help(loop.enabled ? "Pause schedule" : "Resume schedule")
                .disabled(!loop.enabled && task?.status.isActive == false)
            }
            Menu {
                if !system && !loop.isFinished {
                    Button("Edit Schedule…") { editing = true }
                }
                Button("Run Now…") { running = true }
                    .disabled(task?.status.isActive == false || !state.telegramAgentState.isRunning)
                Button("Copy Schedule ID") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(loop.id, forType: .string)
                }
                Divider()
                Button("Delete Schedule…", role: .destructive) { deleting = true }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width: 24)
        }
        .padding(.vertical, 16).padding(.horizontal, 8)
        .help(loop.id)
        .sheet(isPresented: $editing) {
            ScheduleEditor(loop: loop, taskID: task?.id)
        }
        .confirmationDialog("Delete this schedule? The task will be kept.", isPresented: $deleting) {
            Button("Delete Schedule", role: .destructive) { state.deleteProactiveLoop(id: loop.id) }
        }
        .confirmationDialog("Run this schedule now? A one-time reminder will be consumed.", isPresented: $running) {
            Button("Run Now") { Task { await state.runProactiveLoopNow(id: loop.id) } }
        }
    }
}

private struct ScheduleEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State var loop: ProactiveLoop
    let taskID: String?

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
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Schedule").font(.headline)
            Text("\(loop.id) · \(loop.actionMode.displayName)").font(.caption).foregroundStyle(.secondary)
            TextField("Name", text: $loop.name)
            TextField("Message or instructions", text: $loop.prompt, axis: .vertical).lineLimit(3...8)
            timing
            if taskID != nil { Text("Changing the reminder keeps the task deadline.").font(.caption) }
            Toggle("Respect quiet hours", isOn: $loop.respectQuietHours)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    state.saveSchedule(loop, taskID: taskID)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(loop.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          loop.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 440)
    }
}
