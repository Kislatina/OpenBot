import OpenBotCore
import SwiftUI

struct UsagePreferences: View {
    @Environment(AppState.self) private var state
    @State private var includeResidents = true

    @State private var stats = DirectChatSessionMetrics.compute(from: [])

    /// A streaming text change does not change usage. Recalculate for a new message or new totals.
    private struct Transcript: Equatable {
        let count: Int
        let lastID: String?
        let usage: TokenUsage?

        init(_ messages: [DirectChatMessage]) {
            count = messages.count
            lastID = messages.last?.id
            usage = messages.last?.usage
        }
    }

    @concurrent private static func aggregate(_ conversations: [[DirectChatMessage]]) async -> DirectChatSessionMetrics {
        DirectChatSessionMetrics.compute(conversations: conversations)
    }

    var body: some View {
        let conversations = [state.directChatMessages] + (includeResidents ? Array(state.residentMessages.values) : [])
        let measured = stats.measuredMessageCount
        let loops = state.proactiveLoops
        let runs = state.proactiveRunHistory
        let skills = state.skills
        OBPageContainer {
            if let account = state.chatGPT.account, !account.windows.isEmpty {
                PreferenceCard {
                    OBRow(title: "Codex usage", subtitle: account.plan.capitalized) {
                        Button("Refresh", systemImage: "arrow.clockwise") { state.chatGPT.refresh() }
                            .buttonStyle(.glass).disabled(state.chatGPT.busy)
                    }
                    ForEach(account.windows.indices, id: \.self) { index in
                        let window = account.windows[index]
                        let duration = Duration.seconds((window.windowDurationMins ?? 0) * 60)
                        VStack(spacing: 8) {
                            HStack {
                                Text("\(window.usedPercent)% used").bold()
                                if duration > .zero {
                                    Text(duration.formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated)))
                                }
                                Spacer()
                                if let reset = window.resetsAt {
                                    Text("Resets \(Date(timeIntervalSince1970: reset).formatted(date: .abbreviated, time: .shortened))")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            ProgressView(value: Double(min(100, max(0, window.usedPercent))), total: 100)
                                .tint(window.usedPercent >= 90 ? .red : OBColor.accent)
                        }.padding([.horizontal, .bottom], 16)
                    }
                }
            }
            PreferenceCard {
                OBRow(title: "Current conversations", subtitle: "Recorded usage from saved messages. Clearing a chat removes its totals.") {
                    OBSegmentedControl(label: "Usage for", options: [OBSegmentedOption(value: false, title: "Chief"),
                                                 OBSegmentedOption(value: true, title: "All agents")], selection: $includeResidents)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(measured == 0 ? "No token data yet" : "\(stats.totalTokens.formatted()) tokens")
                        .font(.title2.weight(.semibold)).monospacedDigit()
                    GeometryReader { proxy in
                        let total = stats.promptTokens + stats.completionTokens
                        Capsule().fill(total == 0 ? Color.secondary.opacity(0.12) : OBColor.accent.opacity(0.32))
                            .overlay(alignment: .leading) {
                                Capsule().fill(OBColor.accent).frame(width: proxy.size.width * CGFloat(stats.promptTokens) / CGFloat(max(total, 1)))
                            }
                    }.frame(height: 9)
                    HStack(spacing: 24) {
                        Label("\(stats.promptTokens.formatted()) input", systemImage: "circle.fill").tint(OBColor.accent)
                        Label("\(stats.completionTokens.formatted()) output", systemImage: "circle.fill").foregroundStyle(.secondary)
                        Spacer()
                        if measured > 0 {
                            Text((stats.hasEstimatedCost ? "Estimated " : "") + DirectChatSessionMetrics.formatUSD(stats.costUSD))
                        }
                    }.font(.callout)
                }.padding(16)
            }

            PreferenceCard {
                HStack(spacing: 12) {
                    ring("Cached input", stats.cachedPromptTokens, stats.promptTokens, OBColor.accent)
                    ring("Enabled loops", loops.filter(\.enabled).count, loops.count, .orange)
                    ring("Enabled skills", skills.filter(\.isEnabled).count, skills.count, .teal)
                }.padding(.vertical, 24)
            }

            Text("Background activity").font(.headline).padding(.leading, 14)
            PreferenceCard {
                OBRow(title: "Recent runs", subtitle: "Up to 80 recent entries in local history") { Text(runs.count.formatted()) }
                Divider().padding(.horizontal)
                OBRow(title: "Last run") {
                    if let last = runs.max(by: { $0.startedAt < $1.startedAt }) {
                        Text(last.loopName).lineLimit(1)
                        Text(last.startedAt, style: .relative).foregroundStyle(.secondary)
                    } else { Text("No runs yet").foregroundStyle(.secondary) }
                }
                Divider().padding(.horizontal)
                OBRow(title: "Check-ins today") { Text(state.proactiveCompanionState.nudgesToday.formatted()) }
            }
        }
        .task(id: conversations.map(Transcript.init)) {
            let result = await Self.aggregate(conversations)
            if !Task.isCancelled { stats = result }
        }
        .task {
            if state.chatGPT.enabled { state.chatGPT.refresh() }
            await state.refreshSchedule()
        }
    }

    private func ring(_ label: String, _ count: Int, _ total: Int, _ color: Color) -> some View {
        let fraction = total > 0 ? Double(count) / Double(total) : 0
        return VStack(spacing: 6) {
            ZStack {
                Circle().stroke(color.opacity(0.13), lineWidth: 8)
                Circle().trim(from: 0, to: min(1, fraction)).stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(total > 0 ? fraction.formatted(.percent.precision(.fractionLength(0))) : "—")
                    .font(.title2.weight(.medium)).monospacedDigit()
            }.frame(width: 96, height: 96).padding(.bottom, 10)
            Text(label).font(.headline)
            Text(total == 0 ? "No data" : "\(count.formatted()) of \(total.formatted())")
                .foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}
