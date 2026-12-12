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
        Group {
            if settings {
                NavigationSplitView {
                    sidebarContent.navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 310)
                } detail: {
                    detail
                        .navigationTitle(current.title)
                        .navigationSubtitle(current.subtitle)
                        .toolbar {
                            if ![.general, .speech, .usage, .notifications].contains(current) {
                                Button("Save", systemImage: "checkmark") { state.saveConfig() }
                                    .help("Save configuration (⌘S)")
                            }
                        }
                }
            } else {
                HStack(spacing: 0) {
                    ConversationSidebar()
                    detail
                        .overlay(alignment: .bottomTrailing) {
                            if current != .chat {
                                Button("Save configuration", systemImage: "checkmark") { state.saveConfig() }
                                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                                    .help("Save configuration (⌘S)").padding(12)
                            }
                        }
                }
                .ignoresSafeArea(.container, edges: .top)
                .background(theme.canvas(scheme))
            }
        }
        .preferredColorScheme(theme.scheme)
        .environment(\.appearanceCanvas, theme.canvas(scheme))
        .transaction { if reduced || reduceMotion { $0.disablesAnimations = true; $0.animation = nil } }
        .navigationSplitViewStyle(.balanced)
        .confirmationDialog("Delete this specialist and its local chat?", isPresented: Binding(
            get: { !settings && state.pendingResidentDeletion != nil },
            set: { if !$0 { state.pendingResidentDeletion = nil } }
        ), titleVisibility: .visible, presenting: state.pendingResidentDeletion) { profile in
            Button("Delete \(profile.name)", role: .destructive) {
                guard state.residents.contains(profile) else { return }
                do { try state.deleteResident(profile) }
                catch { state.statusBanner = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        }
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

    private var detail: some View {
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
    }

    // MARK: - Sidebar

    private var selection: Binding<String?> {
        Binding(get: { current.rawValue }, set: { value in
            if let value, let section = SidebarSection(rawValue: value) { state.settingsSection = section }
        })
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            sidebarSearchField.padding(.horizontal, 12).padding(.vertical, 9)
            List(selection: selection) {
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
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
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

            TextField("Search settings", text: $sidebarQuery)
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
