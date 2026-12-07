import OpenBotCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var bindableState = state

        NavigationSplitView {
            List(selection: $bindableState.selectedSection) {
                Section("Основное") {
                    sidebarRow(.overview)
                }

                Section("Подключения") {
                    sidebarRow(.aiAndCalls, badge: state.hasAIKey ? "OK" : nil)
                    sidebarRow(.telegram, badge: state.secondaryTGState.isConnected ? "ON" : nil)
                    sidebarRow(.localVoice, badge: state.sttEnvironment.isReadyToTranscribe ? "MLX" : nil)
                    sidebarRow(.memory, badge: state.memoryGraph.notes.isEmpty ? nil : "\(state.memoryGraph.notes.count)")
                    sidebarRow(.skills, badge: state.skills.isEmpty ? nil : "\(state.skills.filter(\.isEnabled).count)")
                }

                Section("Система") {
                    sidebarRow(.agentVM, badge: state.vmState.isRunning ? "RUN" : (state.vmReadiness.storagePrepared ? "VM" : nil))
                    sidebarRow(.security, badge: state.config.security.commandRiskCheckEnabled ? "ON" : "OFF")
                    sidebarRow(.plugins)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 270)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(state.selectedSection.title)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let banner = state.statusBanner {
                            Text(banner)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                        }

                        Button {
                            state.saveConfig()
                        } label: {
                            Label("Сохранить", systemImage: "checkmark.circle")
                        }
                        .buttonStyle(.glass)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sidebarRow(_ section: SidebarSection, badge: String? = nil) -> some View {
        HStack {
            Label(section.title, systemImage: section.systemImage)
            Spacer()
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        }
        .tag(section)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch state.selectedSection {
        case .overview:
            OverviewView()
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
        case .agentVM:
            AgentVMView()
        case .security:
            SecurityView()
        case .plugins:
            PluginsView()
        }
    }
}
