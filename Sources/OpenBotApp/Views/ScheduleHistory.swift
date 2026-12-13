import OpenBotCore
import SwiftUI

enum HistorySelection: Hashable {
    case run(Int64)
    case agent(String)
}

struct ScheduleHistory: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var navigation = state.schedule
        let query = navigation.runSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let runs = state.proactiveRunHistory.filter {
            (navigation.outcome == nil || $0.outcome == navigation.outcome) && $0.matches(query)
        }
        let agents = state.subagentRuns.filter { agent in
            let outcome: ProactiveRunRecord.Outcome? = switch agent.status {
            case .completed: .completed
            case .failed: .failed
            case .running, .cancelled: nil
            }
            return (navigation.outcome == nil || navigation.outcome == outcome)
                && (query.isEmpty || [agent.role, agent.id, agent.task, agent.result, agent.error]
                    .contains { $0?.localizedStandardContains(query) == true })
        }
        let ids = runs.map { HistorySelection.run($0.id) } + agents.map { HistorySelection.agent($0.id) }
        let selected = navigation.historySelection.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    OBSearchField(placeholder: "Search history", text: $navigation.runSearch)
                    Picker("Run status", selection: $navigation.outcome) {
                        Text("All").tag(nil as ProactiveRunRecord.Outcome?)
                        ForEach(ProactiveRunRecord.Outcome.allCases, id: \.self) { outcome in
                            Text(outcome.rawValue).tag(Optional(outcome))
                        }
                    }
                    .labelsHidden().fixedSize().accessibilityLabel("Run status")
                }
                .padding(10)
                Divider()
                List(selection: Binding(get: { selected }, set: { if let id = $0 { navigation.historySelection = id } })) {
                    if !runs.isEmpty {
                        Section("Schedules") {
                            ForEach(runs) { run in
                                HistoryRow(title: run.loopName, status: run.status, date: run.startedAt,
                                           symbol: run.outcome.symbol, color: run.outcome.color)
                                    .tag(HistorySelection.run(run.id))
                            }
                        }
                    }
                    if !agents.isEmpty {
                        Section("Background Tasks") {
                            ForEach(agents) { agent in
                                HistoryRow(title: agent.role, status: agent.status.rawValue.capitalized, date: agent.startedAt,
                                           symbol: "person.crop.circle", color: agent.status == .failed ? OBColor.critical : .secondary)
                                    .tag(HistorySelection.agent(agent.id))
                            }
                        }
                    }
                }
                .listStyle(.sidebar).scrollContentBackground(.hidden)
                .accessibilityLabel("Run history")
            }
            .frame(minWidth: 240, idealWidth: 290, maxWidth: 350)
            Group {
                switch selected {
                case .run(let id):
                    if let run = runs.first(where: { $0.id == id }) {
                        ScheduleRunInspector(run: run).id(id)
                    }
                case .agent(let id):
                    if let agent = agents.first(where: { $0.id == id }) {
                        AgentHistoryDetail(agent: agent).id(id)
                    }
                case nil:
                    if !query.isEmpty || navigation.outcome != nil {
                        ContentUnavailableView {
                            Label("No Matching Runs", obIcon: "magnifyingglass")
                        } description: {
                            Text("Search the latest 80 schedule runs and recent background tasks.")
                        } actions: {
                            Button("Clear Filters") { navigation.runSearch = ""; navigation.outcome = nil }
                        }
                    } else {
                        ContentUnavailableView {
                            Label { Text("No Runs Yet") } icon: { OBImage(name: "clock.arrow.circlepath", size: 44) }
                        } description: {
                            Text("Schedule results and background tasks will appear here.")
                        }
                    }
                }
            }
            .frame(minWidth: 344, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selected, initial: true) {
            // Pin a concrete selection so new runs never replace the text being read.
            if let selected { navigation.historySelection = selected }
        }
    }
}

private extension ProactiveRunRecord.Outcome {
    var symbol: String {
        switch self {
        case .completed: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .skipped: "forward.end.circle"
        }
    }

    var color: Color {
        switch self {
        case .completed: OBColor.positive
        case .failed: OBColor.critical
        case .skipped: .secondary
        }
    }
}

private struct HistoryRow: View {
    let title: String
    let status: String
    let date: Date
    let symbol: String
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            OBImage(name: symbol).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                Text(status).lineLimit(1)
                Text(date, format: .dateTime.month(.abbreviated).day().hour().minute()).monospacedDigit()
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct ScheduleRunInspector: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    let run: ProactiveRunRecord
    @State private var runNow = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(run.loopName).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Label(run.status, obIcon: run.outcome.symbol)
                    .foregroundStyle(run.outcome.color).font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    Text(run.startedAt, format: .dateTime.year().month().day().hour().minute().second())
                    let duration = max(0, run.finishedAt.timeIntervalSince(run.startedAt))
                    Text("\(run.triggerType.capitalized) · \(duration.formatted(.number.precision(.fractionLength(1)))) s")
                    Text(run.loopID).font(.caption.monospaced()).textSelection(.enabled)
                }
                .foregroundStyle(.secondary).monospacedDigit()
                if let loop = state.proactiveLoops.first(where: { $0.id == run.loopID }) {
                    let closed = state.activityItems.first(where: { item in
                        item.schedules.contains(where: { $0.id == loop.id })
                    })?.task?.status.isActive == false
                    Button("Run Again…", obIcon: "arrow.clockwise") { runNow = true }
                        .disabled(closed || !state.telegramAgentState.isRunning || state.runningScheduleIDs.contains(loop.id))
                        .help(closed ? "Reopen the linked task first" : "Run this schedule using the Telegram agent")
                        .confirmScheduleRun(loop, isPresented: $runNow)
                }
                Divider()
                if let error = run.error, !error.isEmpty { output("Details", text: error, color: run.outcome.color) }
                if let preCheck = run.preCheckOutput, !preCheck.isEmpty {
                    output("Pre-check", text: preCheck, monospace: true)
                }
                if let result = run.resultPreview, !result.isEmpty { output("Result", text: result) }
                if [run.error, run.preCheckOutput, run.resultPreview].allSatisfy({ $0?.isEmpty != false }) {
                    Text("No output was recorded.").foregroundStyle(.secondary)
                }
                Divider()
                followUp
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(22)
        }
    }

    private func output(_ title: String, text: String, color: Color = .primary, monospace: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: text).textSelection(.enabled).foregroundStyle(color)
                .font(monospace ? .callout.monospaced() : .body).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var followUp: some View {
        let navigation = state.schedule
        let busy = navigation.sending.contains(run.id)
        let ready = state.telegramAgentState.isRunning && state.hasReminderOwner
        let prompt = Binding<String>(
            get: { navigation.followUps[run.id] ?? "" },
            set: { navigation.followUps[run.id] = $0.isEmpty ? nil : $0 }
        )
        return VStack(alignment: .leading, spacing: 10) {
            Text("Continue in Telegram").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Send the run context to your owner chat. Leave the instruction blank to request a summary and next step.")
                .foregroundStyle(.secondary).font(.callout)
            TextField("Optional instruction", text: prompt, axis: .vertical)
                .lineLimit(2...5).textFieldStyle(.roundedBorder)
            if !ready {
                Text("Set a numeric owner ID and start the Telegram agent to send.")
                    .foregroundStyle(.secondary).font(.callout)
                Button("Telegram Settings…", obIcon: "gearshape") {
                    state.navigate(to: .init(section: .telegram, pane: .agent))
                    openWindow(id: "preferences")
                }
                .buttonStyle(.link)
            }
            Button(busy ? "Sending…" : "Continue in Telegram", obIcon: "paperplane") {
                guard navigation.sending.insert(run.id).inserted else { return }
                let instruction = prompt.wrappedValue
                Task {
                    defer { navigation.sending.remove(run.id) }
                    let submitted = await state.continueProactiveRunInChat(run: run, followUpPrompt: instruction)
                    if submitted && prompt.wrappedValue == instruction { prompt.wrappedValue = "" }
                }
            }
            .buttonStyle(.borderedProminent).disabled(!ready || busy)
        }
    }
}

private struct AgentHistoryDetail: View {
    let agent: SubagentRunRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(agent.role).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("\(agent.status.rawValue.capitalized) · \(agent.startedAt.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
                Text(agent.task)
                if let error = agent.error { Text(error).foregroundStyle(OBColor.critical) }
                if let result = agent.result { Divider(); Text(result) }
                if !agent.events.isEmpty {
                    Divider()
                    Text("Activity").font(.headline)
                    ForEach(agent.events) { event in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.title).fontWeight(.medium)
                            if let detail = event.detail { Text(detail).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 660, alignment: .leading)
            .padding(22)
        }
    }
}
