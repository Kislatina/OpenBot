import OpenBotCore
import SwiftUI

struct ContentView: View {
    var settings = false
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
                    SettingsSidebar()
                        .navigationSplitViewColumnWidth(min: 208, ideal: 234, max: 280)
                } else {
                    ConversationSidebar()
                        .navigationSplitViewColumnWidth(min: 210, ideal: 244, max: 310)
                }
            }
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(settings || current != .chat ? current.title : state.selectedResident?.name ?? "Chief")
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button("Toggle Sidebar", systemImage: "sidebar.left") {
                            var transaction = Transaction(animation: nil)
                            transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                columns = columns == .detailOnly ? .all : .detailOnly
                            }
                        }
                        .help("Toggle sidebar")
                    }
                    if settings {
                        if !current.panes.isEmpty {
                            ToolbarItem(placement: .principal) { panePicker }.sharedBackgroundVisibility(.hidden)
                        }
                        if current.offersSave || state.hasUnsavedSettings {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Save", systemImage: "checkmark") { state.saveSettings() }
                                    .labelStyle(.titleAndIcon)
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!state.hasUnsavedSettings)
                                    .help(state.hasUnsavedSettings ? "Save configuration (⌘S)" : "Configuration is saved")
                                    .accessibilityLabel("Save configuration")
                            }
                        }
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
