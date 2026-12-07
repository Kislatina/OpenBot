import AppKit
import OpenBotCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headerCard

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                    statusCard(
                        title: "AI Brain",
                        subtitle: state.config.ai.provider.displayName,
                        detail: state.config.ai.primaryModel,
                        icon: "cpu",
                        isReady: state.hasAIKey || state.config.ai.provider == .ollama,
                        actionSection: .aiAndCalls
                    )

                    statusCard(
                        title: "Realtime Calls",
                        subtitle: state.config.realtimeVoice.provider.displayName,
                        detail: state.realtimeValidation.isReady ? "Voice: \(state.config.realtimeVoice.voice)" : "Setup required",
                        icon: "phone.badge.waveform",
                        isReady: state.realtimeValidation.isReady,
                        actionSection: .aiAndCalls
                    )

                    statusCard(
                        title: "Secondary Telegram",
                        subtitle: state.telegramAgentState.isRunning ? "Agent Online" : "Primary agent channel",
                        detail: state.secondaryTGState.isConnected ? state.telegramAgentState.label : state.secondaryTGState.label,
                        icon: "paperplane.fill",
                        isReady: state.secondaryTGState.isConnected && state.telegramAgentState.isRunning,
                        actionSection: .telegram
                    )

                    statusCard(
                        title: "Primary Telegram",
                        subtitle: "Context plugin (read-only)",
                        detail: state.config.primaryTelegramPlugin.enabled ? state.primaryTGState.label : "Plugin disabled",
                        icon: "person.crop.circle",
                        isReady: state.config.primaryTelegramPlugin.enabled && state.primaryTGState.isConnected,
                        actionSection: .telegram
                    )

                    statusCard(
                        title: "Memory (Obsidian)",
                        subtitle: "Long-term memory graph",
                        detail: "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links",
                        icon: "brain.head.profile",
                        isReady: !state.memoryGraph.notes.isEmpty,
                        actionSection: .memory
                    )

                    statusCard(
                        title: "Skills & Commands",
                        subtitle: "Modular SKILL.md instructions",
                        detail: state.skills.isEmpty ? "Catalog ready · /help in chat" : "\(state.skills.filter(\.isEnabled).count) active of \(state.skills.count)",
                        icon: "wand.and.stars",
                        isReady: state.config.skillsPlugin.enabled && !state.skills.filter(\.isEnabled).isEmpty,
                        actionSection: .skills
                    )

                    statusCard(
                        title: "Decision Model",
                        subtitle: state.config.decisionModel.provider.displayName,
                        detail: state.config.decisionModel.enabled ? state.config.decisionModel.model : "Disabled (single forward pass)",
                        icon: "dial.high",
                        isReady: state.config.decisionModel.enabled && (state.hasDecisionKey || state.config.decisionModel.provider == .customDecisionAPI),
                        actionSection: .aiAndCalls
                    )

                    statusCard(
                        title: "Local Voice STT",
                        subtitle: "Parakeet v3 / MLX offline",
                        detail: state.sttEnvironment.isReadyToTranscribe ? "Ready: \(state.config.localVoiceSTTPlugin.activeModelID)" : "Environment setup required",
                        icon: "waveform.badge.mic",
                        isReady: state.sttEnvironment.isReadyToTranscribe,
                        actionSection: .localVoice
                    )

                    statusCard(
                        title: "Agent Linux VM",
                        subtitle: "Apple Virtualization.framework",
                        detail: state.vmState.label,
                        icon: "desktopcomputer.and.macbook",
                        isReady: state.vmState.isRunning || state.vmReadiness.readyToBoot,
                        actionSection: .agentVM
                    )

                    statusCard(
                        title: "Terminal Security",
                        subtitle: "Built-in core module",
                        detail: state.config.security.commandRiskCheckEnabled ? "Risk evaluation active" : "Check disabled",
                        icon: "shield.lefthalf.filled",
                        isReady: state.config.security.commandRiskCheckEnabled,
                        actionSection: .security
                    )
                }

                futureServerNotice
            }
            .padding(28)
        }
    }

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 18) {
            appLogoView
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)

            VStack(alignment: .leading, spacing: 4) {
                Text("OpenBot")
                    .font(.title2.weight(.semibold))
                Text("Local proactive AI agent for macOS. Configure connections below — secrets are stored only in the macOS Keychain.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button("Check AI") {
                        Task { await state.verifyAIConnection() }
                    }
                    .buttonStyle(.glass)

                    Button("Configure Telegram") {
                        state.selectedSection = .telegram
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(20)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var appLogoView: some View {
        if let url = Bundle.module.url(forResource: "OpenBotIcon", withExtension: "png"),
           let nsImage = NSImage(contentsOf: url) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 56, height: 56)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func statusCard(
        title: String,
        subtitle: String,
        detail: String,
        icon: String,
        isReady: Bool,
        actionSection: SidebarSection
    ) -> some View {
        Button {
            state.selectedSection = actionSection
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundStyle(.primary)
                    Spacer()
                    Circle()
                        .fill(isReady ? Color.green : Color.orange.opacity(0.8))
                        .frame(width: 8, height: 8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var futureServerNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "cloud")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("24/7 Server Companion — On the Roadmap")
                    .font(.subheadline.weight(.medium))
                Text("AI configuration, Realtime calls, secondary Telegram, and Obsidian Vault are designed from the start for server sync. See OPENBOT_PLAN.nn for details.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
