import OpenBotCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.openWindow) private var openWindow
    @AppStorage("showCompanion") private var showCompanion = true
    @State private var sidebarQuery: String = ""
    @State private var toastDismissTask: Task<Void, Never>?

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 272)
        } detail: {
            ZStack(alignment: .bottomTrailing) {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let banner = state.statusBanner, !banner.isEmpty {
                    OBToastBanner(message: banner) {
                        withAnimation(OBMotion.resolve(OBMotion.fluid, reduceMotion: reduceMotion)) {
                            state.statusBanner = nil
                        }
                    }
                    .padding(20)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96)),
                                removal: .opacity
                            )
                    )
                    .zIndex(50)
                }
            }
            .animation(OBMotion.resolve(OBMotion.fluid, reduceMotion: reduceMotion), value: state.statusBanner)
            .onChange(of: state.statusBanner) { _, newValue in
                toastDismissTask?.cancel()
                guard let newValue, !newValue.isEmpty else { return }
                toastDismissTask = Task {
                    try? await Task.sleep(for: .seconds(3.5))
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        if state.statusBanner == newValue {
                            withAnimation(OBMotion.resolve(OBMotion.panel, reduceMotion: reduceMotion)) {
                                state.statusBanner = nil
                            }
                        }
                    }
                }
            }
            .navigationTitle(state.selectedSection.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        state.saveConfig()
                    } label: {
                        Label("Save", systemImage: "checkmark")
                    }
                    .help("Save configuration (⌘S)")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: showCompanion, initial: true) {
            if showCompanion {
                NotchController.shared.install(state: state) { openWindow(id: "main") }
            } else {
                NotchController.shared.hide()
            }
        }
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            sidebarSearchField
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let topItems = filtered([.overview, .chat, .cronInbox])
                    if !topItems.isEmpty {
                        VStack(spacing: 2) {
                            ForEach(topItems) { section in
                                sidebarItem(section)
                            }
                        }
                    }

                    let agentItems = filtered([.aiAndCalls, .localVoice, .memory, .skills, .extensions])
                    if !agentItems.isEmpty {
                        sidebarGroup("Agent", sections: agentItems)
                    }

                    let systemItems = filtered([.telegram, .agentVM, .security])
                    if !systemItems.isEmpty {
                        sidebarGroup("System", sections: systemItems)
                    }

                    if topItems.isEmpty && agentItems.isEmpty && systemItems.isEmpty {
                        Text("No matching sections")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.automatic)

            sidebarFooter
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 10)
        }
    }

    private var sidebarSearchField: some View {
        HStack(spacing: 7) {
            OBIconView(icon: .search, size: 13)
                .foregroundStyle(.secondary)

            TextField("Search", text: $sidebarQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))

            if !sidebarQuery.isEmpty {
                Button {
                    sidebarQuery = ""
                } label: {
                    OBIconView(icon: .close, size: 11.5)
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
        )
    }

    private func sidebarGroup(_ title: String, sections: [SidebarSection]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)

            VStack(spacing: 2) {
                ForEach(sections) { section in
                    sidebarItem(section)
                }
            }
        }
    }

    private func sidebarItem(_ section: SidebarSection) -> some View {
        let isSelected = state.selectedSection == section
        let badge = badgeCount(for: section)

        return SidebarRowButton(
            section: section,
            isSelected: isSelected,
            badgeCount: badge
        ) {
            state.selectedSection = section
        }
    }

    private func badgeCount(for section: SidebarSection) -> Int? {
        switch section {
        case .chat:
            let runningSubs = state.subagentRuns.filter { $0.status == .running }.count
            return runningSubs > 0 ? runningSubs : nil
        case .cronInbox:
            let activeTasks = state.taskLedgerItems.filter { $0.status.isActive }.count
            return activeTasks > 0 ? activeTasks : nil
        case .memory:
            return state.memoryGraph.notes.isEmpty ? nil : state.memoryGraph.notes.count
        case .skills:
            let enabled = state.skills.filter(\.isEnabled).count
            return enabled > 0 ? enabled : nil
        default:
            return nil
        }
    }

    private func filtered(_ sections: [SidebarSection]) -> [SidebarSection] {
        let q = sidebarQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sections }
        return sections.filter {
            $0.title.lowercased().contains(q)
            || $0.searchKeywords.contains(q)
        }
    }

    // MARK: - Persistent Live Agent Footer

    private var sidebarFooter: some View {
        let isOnline = state.telegramAgentState.isRunning
        let isLinked = state.secondaryTGState.isConnected
        let dotColor: Color = isOnline ? OBColor.positive : (isLinked ? OBColor.warning : .secondary)

        return HStack(spacing: 10) {
            Button {
                state.selectedSection = .telegram
            } label: {
                HStack(spacing: 9) {
                    OBStatusDot(color: dotColor, isLive: isOnline, size: 7)

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(isOnline ? "Agent Online" : (isLinked ? "Agent Standby" : "Not Connected"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(footerSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isLinked {
                Button {
                    if isOnline {
                        state.stopTelegramAgent()
                    } else {
                        state.startTelegramAgent()
                    }
                } label: {
                    OBIconView(icon: isOnline ? .stop : .play, size: 11.5)
                        .foregroundStyle(.primary)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .help(isOnline ? "Stop Telegram Agent" : "Start Telegram Agent")
                .accessibilityLabel(isOnline ? "Stop Telegram Agent" : "Start Telegram Agent")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }

    private var footerSubtitle: String {
        if state.telegramAgentState.isRunning {
            return state.telegramAgentState.label
        }
        if state.secondaryTGState.isConnected {
            return "Ready to start"
        }
        return "Configure Telegram"
    }

    // MARK: - Detail Router

    @ViewBuilder
    private var detailContent: some View {
        switch state.selectedSection {
        case .overview:
            OverviewView()
        case .chat:
            DirectChatView()
        case .cronInbox:
            CronInboxView()
        case .aiAndCalls:
            AIRoutingView()
        case .localVoice:
            LocalVoiceSTTView()
        case .memory:
            MemoryVaultView()
        case .skills:
            SkillsView()
        case .extensions:
            ExtensionsHubView()
        case .telegram:
            TelegramView()
        case .agentVM:
            AgentVMView()
        case .security:
            SecurityView()
        }
    }
}

private struct SidebarRowButton: View {
    let section: SidebarSection
    let isSelected: Bool
    let badgeCount: Int?
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                OBIconBadge(
                    systemImage: section.systemImage,
                    size: 24,
                    iconSize: 12,
                    isSelected: isSelected,
                    isHovered: isHovered
                )

                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badgeCount {
                    Text("\(badgeCount)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                    .fill(rowBackground)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(OBMotion.resolve(OBMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
        }
        if isHovered {
            return scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.04)
        }
        return Color.clear
    }
}
