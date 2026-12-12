import OpenBotCore
import SwiftUI

struct ContentView: View {
    var settings = false
    private var current: SidebarSection { settings ? state.settingsSection : state.selectedSection }
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.openWindow) private var openWindow
    @AppStorage("showCompanion") private var showCompanion = true
    @AppStorage("appearance") private var theme = Appearance.system
    @AppStorage("reduceAnimations") private var reduced = false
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
            .navigationTitle(current == .chat ? state.selectedResident?.name ?? "Chief" : current.title)
            .navigationSubtitle(settings ? current.subtitle : "")
            .toolbar {
                if current != .chat && ![.general, .speech, .usage, .notifications].contains(current) {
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
        .preferredColorScheme(theme.scheme)
        .environment(\.appearanceCanvas, theme.canvas(scheme))
        .transaction { if reduced || reduceMotion { $0.disablesAnimations = true; $0.animation = nil } }
        .navigationSplitViewStyle(.balanced)
        .sheet(item: settings ? .constant(nil) : $state.editingResident) { profile in
            ResidentEditor(draft: profile)
        }
        .onChange(of: showCompanion, initial: true) {
            guard !settings || !showCompanion else { return }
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
            current == .chat ? state.selectedResident?.chatID ?? AppState.directChatID
                : current.rawValue
        }, set: { value in
            guard let value else { return }
            if let section = SidebarSection(rawValue: value) {
                if settings { state.settingsSection = section }
                else { state.selectedSection = section }
            }
            else { state.openChat(state.residents.first { $0.chatID == value }) }
        })
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            sidebarSearchField.padding(.horizontal, 12).padding(.vertical, 9)
            List(selection: selection) {
                if settings {
                    if sidebarQuery.isEmpty || !filtered([.overview]).isEmpty {
                        HStack(spacing: 10) {
                            AgentFace(tint: .pearl, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("OpenBot").font(.headline)
                                Text("Overview").foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 5).tag(SidebarSection.overview.rawValue)
                    }
                    group("", [.general, .notifications, .speech, .usage])
                    group("How OpenBot works", [.aiAndCalls, .localVoice])
                    group("Connections & access", [.extensions, .telegram, .agentVM, .security])
                } else {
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
                    group("Workspace", [.cronInbox, .skills, .memory])
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            if !settings {
                Button {
                    openWindow(id: "preferences")
                } label: {
                    HStack {
                        Label("Settings", systemImage: "gearshape")
                        Spacer()
                        Text("⌘,").foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).frame(height: 32)
                }
                .buttonStyle(.glass)
                .padding(12)
            }
        }
    }

    private func agentRow(_ agent: ResidentAgent?) -> some View {
        let mood = state.mood(for: agent)
        return HStack(spacing: 10) {
            AgentFace(tint: agent?.tint ?? .pearl, mood: mood, size: 31, live: mood == .working)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent?.name ?? "Chief").font(.system(size: 13, weight: .medium))
                Text(mood == .working ? state.phase(for: agent) : agent?.scope.title ?? "OpenBot · Main agent")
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
                    HStack(spacing: 10) {
                        Image(systemName: item.systemImage).font(.system(size: 16)).frame(width: 22)
                        Text(item.title).font(.system(size: 14, weight: current == item ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }.frame(minHeight: 27).contentShape(Rectangle())
                        .padding(.vertical, 3)
                        .badge(item == .cronInbox ? state.activeActivityCount : 0)
                        .tag(item.rawValue)
                }
            }
        }
    }

    private var sidebarSearchField: some View {
        HStack(spacing: 7) {
            OBIconView(icon: .search, size: 13)
                .foregroundStyle(.secondary)

            TextField(settings ? "Search settings" : "Search agents and workspace", text: $sidebarQuery)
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

    // MARK: - Detail Router

    @ViewBuilder
    private var detailContent: some View {
        switch current {
        case .general: GeneralPreferences()
        case .speech: VoicePreferences()
        case .usage: UsagePreferences()
        case .notifications: NotificationPreferences()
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
