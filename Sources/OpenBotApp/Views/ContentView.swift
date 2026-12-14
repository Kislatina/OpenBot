import OpenBotCore
import SwiftUI

struct ContentView: View {
    var settings = false
    @State private var settingsQuery = ""
    @State private var settingsFind = WorkspaceFind()
    @State private var columns: NavigationSplitViewVisibility = .all
    private var current: SidebarSection { settings ? state.settingsSection : state.selectedSection }
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @OBReducedMotion private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @AppStorage("showCompanion") private var showCompanion = true
    @AppStorage("appearance") private var theme = Appearance.system
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        @Bindable var state = state
        NavigationSplitView(columnVisibility: $columns) {
            Group {
                if settings {
                    SettingsSidebar(query: $settingsQuery, find: settingsFind)
                } else {
                    ConversationSidebar()
                }
            }
            .scrollContentBackground(.hidden)
            .frame(minWidth: 210, idealWidth: 240, maxWidth: 310)
            .padding([.horizontal, .bottom], 8)
            .background {
                let panel = RoundedRectangle(cornerRadius: 14, style: .continuous)
                ZStack {
                    theme.canvas(scheme)
                    panel
                        .fill(scheme == .dark
                              ? Color(red: 0.067, green: 0.078, blue: 0.094)
                              : theme.canvas(scheme).mix(with: .white, by: 0.55))
                        .overlay(panel.strokeBorder(.primary.opacity(0.08), lineWidth: 1))
                        .padding(8)
                }
                .ignoresSafeArea()
            }
            .navigationSplitViewColumnWidth(min: 226, ideal: 256, max: 326)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            searchableDetail
                .navigationTitle(settings || current != .chat ? current.title : state.selectedResident?.name ?? "Chief")
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button("Toggle Sidebar", obIcon: "sidebar.left") {
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
                                columns = columns == .detailOnly ? .all : .detailOnly
                            }
                        }
                        .help("Toggle sidebar")
                    }
                }
        }
        .preferredColorScheme(theme.scheme)
        .environment(\.appearanceCanvas, theme.canvas(scheme))
        .transaction { if reduceMotion { $0.disablesAnimations = true; $0.animation = nil } }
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
            guard !settings else { return }
            if showCompanion {
                NotchController.shared.install(state: state) { openWindow(id: "main") }
            } else {
                NotchController.shared.hide()
            }
        }
    }

    @ViewBuilder private var searchableDetail: some View {
        if settings {
            detail
                .workspaceSearch("Search settings", text: $settingsQuery, find: settingsFind, title: current.title,
                                 resultCount: SettingsDestination.results(for: settingsFind.query(settingsQuery)).count) {
                    if !current.panes.isEmpty { panePicker.obPageFade(for: current) }
                } actions: { EmptyView() }
                .onDisappear { state.flushConfigChanges() }
                .onChange(of: settingsFind.expanded) {
                    if settingsFind.expanded { columns = .all }
                }
        } else {
            detail
        }
    }

    private var panePicker: some View {
        OBSegmentedControl(
            label: current.title,
            options: current.panes.map { OBSegmentedOption(value: $0, title: $0.rawValue) },
            selection: Binding(
                get: { state.settingsPane ?? .provider },
                set: { state.navigate(to: SettingsDestination(section: current, pane: $0)) }
            )
        )
    }

    private var detail: some View {
        detailContent
            .obPageFade(for: current)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas(scheme))
            .overlay(alignment: current == .chat ? .topTrailing : .bottomTrailing) {
                if activeState == .key, let banner = state.statusBanner, !banner.isEmpty {
                    OBToastBanner(message: banner) { state.statusBanner = nil }
                        .padding(16)
                        .transition(reduceMotion ? .identity : .move(edge: current == .chat ? .top : .bottom).combined(with: .opacity))
                        .task(id: banner) {
                            AccessibilityNotification.Announcement(banner).post()
                            do { try await Task.sleep(for: .seconds(4)) } catch { return }
                            if banner == state.statusBanner { state.statusBanner = nil }
                        }
                }
            }
            .animation(reduceMotion ? nil : OBMotion.fluid, value: state.statusBanner)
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
