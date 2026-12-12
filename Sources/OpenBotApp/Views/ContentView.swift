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
        @Bindable var state = state
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 310)
        } detail: {
            ZStack(alignment: .topTrailing) {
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
                                insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.96)),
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
            .navigationTitle(state.selectedSection == .chat ? state.selectedResident?.name ?? "OpenBot" : state.selectedSection.title)
            .toolbar {
                if state.selectedSection != .chat {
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
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(item: $state.editingResident) { profile in
            ResidentEditor(draft: profile)
        }
        .onChange(of: showCompanion, initial: true) {
            if showCompanion {
                NotchController.shared.install(state: state) { openWindow(id: "main") }
            } else {
                NotchController.shared.hide()
            }
        }
    }

    // MARK: - Sidebar

    private var selection: Binding<String?> {
        Binding(get: {
            state.selectedSection == .chat ? state.selectedResident?.chatID ?? AppState.directChatID
                : state.selectedSection.rawValue
        }, set: { value in
            guard let value else { return }
            if let section = SidebarSection(rawValue: value) { state.selectedSection = section }
            else { state.openChat(state.residents.first { $0.chatID == value }) }
        })
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            sidebarSearchField.padding(.horizontal, 12).padding(.vertical, 9)
            List(selection: selection) {
                Section {
                    if !filtered([.chat]).isEmpty || "OpenBot".localizedCaseInsensitiveContains(sidebarQuery) {
                        agentRow(nil)
                    }
                    ForEach(state.residents.filter {
                        sidebarQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(sidebarQuery)
                            || $0.scope.title.localizedCaseInsensitiveContains(sidebarQuery)
                    }) { agent in
                        agentRow(agent)
                            .contextMenu {
                                Button("Edit Agent…") { state.editingResident = agent }
                            }
                    }
                    if let error = state.rosterError { Text(error).font(.caption).foregroundStyle(.red) }
                } header: {
                    HStack {
                        Text("Agents")
                        Spacer()
                        Button { state.editingResident = ResidentAgent() } label: {
                            Image(systemName: "plus").frame(width: 22, height: 22).background(.quaternary, in: Circle())
                        }.buttonStyle(.plain).help("Create agent").disabled(state.rosterError != nil)
                    }
                }
                group("Workspace", [.overview, .cronInbox, .memory, .skills, .extensions])
                group("Settings", [.aiAndCalls, .localVoice, .telegram, .agentVM, .security])
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            HStack(spacing: 8) {
                Image(systemName: "macbook").foregroundStyle(.secondary)
                Toggle("Notch companion", isOn: $showCompanion)
                    .toggleStyle(.switch).controlSize(.small)
            }.padding(.horizontal, 17).padding(.vertical, 10)
            sidebarFooter.padding(.horizontal, 10).padding(.bottom, 10)
        }
    }

    private func agentRow(_ agent: ResidentAgent?) -> some View {
        let mood = state.mood(for: agent)
        return HStack(spacing: 10) {
            AgentFace(tint: agent?.tint ?? .pearl, mood: mood, size: 31, live: mood == .working)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent?.name ?? "OpenBot").font(.system(size: 13, weight: .medium))
                Text(mood == .working ? state.phase(for: agent) : agent?.scope.title ?? "Main agent")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
            if mood != .idle && mood != .success {
                Image(systemName: mood.symbol).foregroundStyle(mood.light).font(.caption)
            }
        }
        .padding(.vertical, 3)
        .tag(agent?.chatID ?? AppState.directChatID)
    }

    @ViewBuilder private func group(_ name: String, _ items: [SidebarSection]) -> some View {
        let matches = filtered(items)
        if !matches.isEmpty {
            Section(name) {
                ForEach(matches) { item in
                    SidebarDestination(section: item)
                        .padding(.vertical, 3)
                        .badge(item == .cronInbox ? state.taskLedgerItems.filter { $0.status.isActive }.count : 0)
                        .tag(item.rawValue)
                }
            }
        }
    }

    private var sidebarSearchField: some View {
        HStack(spacing: 7) {
            OBIconView(icon: .search, size: 13)
                .foregroundStyle(.secondary)

            TextField("Search agents and settings", text: $sidebarQuery)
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
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(.quaternary.opacity(0.55), in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.45), lineWidth: 0.5))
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
                        Text(isOnline ? "Telegram online" : (isLinked ? "Telegram standby" : "Telegram"))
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
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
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

private struct SidebarDestination: View {
    let section: SidebarSection
    @State private var hovered = false

    private var glyph: HoverIcon.Glyph {
        switch section {
        case .overview: .home
        case .cronInbox: .activity
        case .memory: .brain
        case .skills: .sparkles
        case .extensions: .plug
        case .aiAndCalls: .cpu
        case .localVoice: .voice
        case .telegram: .telegram
        case .agentVM: .terminal
        case .security: .security
        case .chat: .stack
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            HoverIcon(glyph: glyph, size: 18, active: hovered)
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            Text(section.title).font(.body.weight(.medium))
            Spacer(minLength: 0)
        }
        .frame(minHeight: 24)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}
