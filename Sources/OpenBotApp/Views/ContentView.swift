import OpenBotCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var toastDismissTask: Task<Void, Never>?

    var body: some View {
        @Bindable var bindableState = state

        NavigationSplitView {
            List(selection: $bindableState.selectedSection) {
                Section("Workspace") {
                    sidebarRow(.overview)
                    sidebarRow(
                        .cronInbox,
                        count: {
                            let activeTasks = state.taskLedgerItems.filter { $0.status.isActive }.count
                            return activeTasks > 0 ? activeTasks : nil
                        }()
                    )
                }

                Section("Capabilities") {
                    sidebarRow(
                        .aiAndCalls,
                        dotColor: (state.hasAIKey || state.config.ai.provider == .ollama) ? OBColor.positive : nil
                    )
                    sidebarRow(
                        .telegram,
                        dotColor: telegramDotColor,
                        isLive: state.telegramAgentState.isRunning
                    )
                    sidebarRow(
                        .localVoice,
                        dotColor: state.sttEnvironment.isReadyToTranscribe ? OBColor.positive : nil
                    )
                    sidebarRow(
                        .memory,
                        count: state.memoryGraph.notes.isEmpty ? nil : state.memoryGraph.notes.count
                    )
                    sidebarRow(
                        .skills,
                        count: state.skills.isEmpty ? nil : state.skills.filter(\.isEnabled).count
                    )
                    sidebarRow(
                        .connectors,
                        dotColor: connectorsDotColor
                    )
                    sidebarRow(
                        .socialMedia,
                        dotColor: socialMediaDotColor
                    )
                    sidebarRow(
                        .documents,
                        dotColor: documentsDotColor
                    )
                }

                Section("Runtime") {
                    sidebarRow(
                        .agentVM,
                        dotColor: vmDotColor,
                        isLive: state.vmState.isRunning
                    )
                    sidebarRow(
                        .security,
                        dotColor: state.config.security.commandRiskCheckEnabled ? OBColor.positive : OBColor.critical
                    )
                    sidebarRow(.plugins)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 268)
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
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        state.selectedSection = .telegram
                    } label: {
                        HStack(spacing: 6) {
                            OBStatusDot(
                                color: telegramDotColor ?? .secondary,
                                isLive: state.telegramAgentState.isRunning,
                                size: 6
                            )
                            Text(state.telegramAgentState.isRunning ? "Agent Online" : "Agent Standby")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .buttonStyle(.glass)
                    .help("Open Telegram Agent status")

                    Button {
                        state.saveConfig()
                    } label: {
                        Label("Save", systemImage: "checkmark")
                    }
                    .buttonStyle(.glassProminent)
                    .help("Save configuration (⌘S)")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var telegramDotColor: Color? {
        if state.telegramAgentState.isRunning { return OBColor.positive }
        if state.secondaryTGState.isConnected { return OBColor.warning }
        return nil
    }

    private var vmDotColor: Color? {
        if state.vmState.isRunning { return OBColor.positive }
        if state.vmState.isPaused { return OBColor.info }
        if state.vmReadiness.readyToBoot { return .secondary }
        return nil
    }

    private var connectorsDotColor: Color? {
        guard state.config.personalConnectorsPlugin.enabled else { return nil }
        if state.config.personalConnectorsPlugin.hasAnySourceEnabled {
            return OBColor.positive
        }
        return OBColor.warning
    }

    private var socialMediaDotColor: Color? {
        let anyVideoEnabled = state.config.youtubePlugin.enabled
            || state.config.tiktokPlugin.enabled
            || state.config.instagramPlugin.enabled
        let anyPostEnabled = state.config.twitterPlugin.enabled
            || state.config.threadsPlugin.enabled
        guard anyVideoEnabled || anyPostEnabled else { return nil }
        if state.socialMediaEnv.isReady || (!anyVideoEnabled && anyPostEnabled) {
            return OBColor.positive
        }
        return OBColor.warning
    }

    private var documentsDotColor: Color? {
        guard state.config.documentOfficePlugin.enabled else { return nil }
        return state.documentOfficeEnv.isNativeReady ? OBColor.positive : OBColor.warning
    }

    @ViewBuilder
    private func sidebarRow(
        _ section: SidebarSection,
        dotColor: Color? = nil,
        isLive: Bool = false,
        count: Int? = nil
    ) -> some View {
        HStack(spacing: 8) {
            Label(section.title, systemImage: section.systemImage)
                .font(.system(size: 13, weight: .medium))

            Spacer(minLength: 4)

            if let count {
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if let dotColor {
                OBStatusDot(color: dotColor, isLive: isLive, size: 6)
            }
        }
        .tag(section)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch state.selectedSection {
        case .overview:
            OverviewView()
        case .cronInbox:
            CronInboxView()
        case .aiAndCalls:
            AIRoutingView()
        case .telegram:
            TelegramView()
        case .localVoice:
            LocalVoiceSTTView()
        case .memory:
            MemoryVaultView()
        case .skills:
            SkillsView()
        case .connectors:
            PersonalConnectorsView()
        case .socialMedia:
            SocialMediaView()
        case .documents:
            DocumentOfficeView()
        case .agentVM:
            AgentVMView()
        case .security:
            SecurityView()
        case .plugins:
            PluginsView()
        }
    }
}
