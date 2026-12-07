import AppKit
import OpenBotCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        OBPageContainer {
            headerRow
            readinessStrip
            subsystemsGrid
            serverCompanionNote
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 14) {
            OBBrandMark(size: 42, radius: 10)

            VStack(alignment: .leading, spacing: 3) {
                Text("OpenBot")
                    .font(.system(size: 21, weight: .semibold))
                    .tracking(-0.35)
                Text("Local proactive AI agent for macOS. Credentials stay in macOS Keychain.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 16)

            HStack(spacing: 8) {
                Button {
                    Task { await state.verifyAIConnection() }
                } label: {
                    if state.isCheckingAI {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking AI")
                        }
                    } else {
                        Text("Check AI")
                    }
                }
                .buttonStyle(.obSecondary)
                .disabled(state.isCheckingAI)

                if state.secondaryTGState.isConnected && !state.telegramAgentState.isRunning {
                    Button("Start Agent") {
                        state.startTelegramAgent()
                    }
                    .buttonStyle(.obPrimary)
                } else {
                    Button("Configure Telegram") {
                        state.selectedSection = .telegram
                    }
                    .buttonStyle(.obPrimary)
                }
            }
        }
    }

    // MARK: - System Readiness Summary Strip

    private var readinessStrip: some View {
        HStack(spacing: 0) {
            summaryMetric(
                label: "AI Provider",
                value: state.config.ai.provider.displayName,
                detail: (state.hasAIKey || state.config.ai.provider == .ollama) ? "Key ready" : "Key required",
                dotColor: (state.hasAIKey || state.config.ai.provider == .ollama) ? OBColor.positive : OBColor.warning
            )

            verticalHairline

            summaryMetric(
                label: "Telegram Agent",
                value: state.telegramAgentState.isRunning ? "Online" : (state.secondaryTGState.isConnected ? "Standby" : "Unlinked"),
                detail: state.secondaryTGState.isConnected ? state.telegramAgentState.label : "Connect account",
                dotColor: state.telegramAgentState.isRunning ? OBColor.positive : (state.secondaryTGState.isConnected ? OBColor.warning : .secondary),
                isLive: state.telegramAgentState.isRunning
            )

            verticalHairline

            summaryMetric(
                label: "Memory Vault",
                value: "\(state.memoryGraph.notes.count) notes",
                detail: "\(state.memoryGraph.edges.count) wikilinks",
                dotColor: state.memoryGraph.notes.isEmpty ? .secondary : OBColor.positive
            )

            verticalHairline

            summaryMetric(
                label: "Linux Sandbox",
                value: state.vmState.isRunning ? "Running" : (state.vmState.isPaused ? "Paused" : (state.vmReadiness.readyToBoot ? "Ready" : "Not set up")),
                detail: "\(state.config.agentVMPlugin.cpuCount) vCPU · \(state.config.agentVMPlugin.memoryGB) GB",
                dotColor: state.vmState.isRunning ? OBColor.positive : (state.vmState.isPaused ? OBColor.info : .secondary),
                isLive: state.vmState.isRunning
            )
        }
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }

    private func summaryMetric(
        label: String,
        value: String,
        detail: String,
        dotColor: Color,
        isLive: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                OBStatusDot(color: dotColor, isLive: isLive, size: 6)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(detail)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(OBColor.divider(scheme))
            .frame(width: 1)
            .padding(.vertical, 12)
    }

    // MARK: - Subsystems Grid (Balanced 2 × 5)

    private var subsystemsGrid: some View {
        VStack(alignment: .leading, spacing: OBSpace.sm) {
            Text("Subsystems")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.5)
                .padding(.horizontal, 2)

            LazyVGrid(columns: columns, spacing: 12) {
                subsystemCard(
                    title: "AI Brain",
                    subtitle: state.config.ai.provider.displayName,
                    detail: state.config.ai.primaryModel,
                    icon: "cpu",
                    isReady: state.hasAIKey || state.config.ai.provider == .ollama,
                    section: .aiAndCalls
                )

                subsystemCard(
                    title: "Decision Model",
                    subtitle: state.config.decisionModel.provider.displayName,
                    detail: state.config.decisionModel.enabled ? state.config.decisionModel.model : "Disabled (single pass)",
                    icon: "dial.high",
                    isReady: state.config.decisionModel.enabled && (state.hasDecisionKey || state.config.decisionModel.provider == .customDecisionAPI),
                    section: .aiAndCalls
                )

                subsystemCard(
                    title: "Secondary Telegram",
                    subtitle: state.telegramAgentState.isRunning ? "Agent Online" : "Dedicated agent channel",
                    detail: state.secondaryTGState.isConnected ? state.telegramAgentState.label : state.secondaryTGState.label,
                    icon: "paperplane",
                    isReady: state.secondaryTGState.isConnected && state.telegramAgentState.isRunning,
                    isLive: state.telegramAgentState.isRunning,
                    section: .telegram
                )

                subsystemCard(
                    title: "Primary Telegram",
                    subtitle: "Context plugin (read-only)",
                    detail: state.config.primaryTelegramPlugin.enabled ? state.primaryTGState.label : "Plugin disabled",
                    icon: "person.crop.circle",
                    isReady: state.config.primaryTelegramPlugin.enabled && state.primaryTGState.isConnected,
                    section: .telegram
                )

                subsystemCard(
                    title: "Realtime Calls",
                    subtitle: state.config.realtimeVoice.provider.displayName,
                    detail: state.realtimeValidation.isReady ? "Voice: \(state.config.realtimeVoice.voice)" : "Setup required",
                    icon: "phone.badge.waveform",
                    isReady: state.realtimeValidation.isReady,
                    section: .aiAndCalls
                )

                subsystemCard(
                    title: "Local Voice STT",
                    subtitle: "Parakeet v3 / MLX offline",
                    detail: state.sttEnvironment.isReadyToTranscribe ? "Ready: \(state.config.localVoiceSTTPlugin.activeModelID)" : "Environment setup required",
                    icon: "waveform.badge.mic",
                    isReady: state.sttEnvironment.isReadyToTranscribe,
                    section: .localVoice
                )

                subsystemCard(
                    title: "Memory (Obsidian)",
                    subtitle: "Long-term Markdown graph",
                    detail: "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links",
                    icon: "brain.head.profile",
                    isReady: !state.memoryGraph.notes.isEmpty,
                    section: .memory
                )

                subsystemCard(
                    title: "Skills & Commands",
                    subtitle: "Modular SKILL.md instructions",
                    detail: state.skills.isEmpty ? "Catalog ready · /help in chat" : "\(state.skills.filter(\.isEnabled).count) active of \(state.skills.count)",
                    icon: "wand.and.stars",
                    isReady: state.config.skillsPlugin.enabled && !state.skills.filter(\.isEnabled).isEmpty,
                    section: .skills
                )

                subsystemCard(
                    title: "Agent Linux VM",
                    subtitle: "Apple Virtualization.framework",
                    detail: state.vmState.label,
                    icon: "desktopcomputer.and.macbook",
                    isReady: state.vmState.isRunning || state.vmReadiness.readyToBoot,
                    isLive: state.vmState.isRunning,
                    section: .agentVM
                )

                subsystemCard(
                    title: "Terminal Security",
                    subtitle: "Built-in core guard",
                    detail: state.config.security.commandRiskCheckEnabled ? "Risk evaluation active" : "Check disabled",
                    icon: "shield.lefthalf.filled",
                    isReady: state.config.security.commandRiskCheckEnabled,
                    isWarning: !state.config.security.commandRiskCheckEnabled,
                    section: .security
                )
            }
        }
    }

    private func subsystemCard(
        title: String,
        subtitle: String,
        detail: String,
        icon: String,
        isReady: Bool,
        isLive: Bool = false,
        isWarning: Bool = false,
        section: SidebarSection
    ) -> some View {
        let dotColor: Color = isWarning ? OBColor.critical : (isReady ? OBColor.positive : OBColor.warning)

        return Button {
            state.selectedSection = section
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, alignment: .leading)
                        .accessibilityHidden(true)

                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer()

                    OBStatusDot(color: dotColor, isLive: isLive, size: 6.5)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(detail)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.84))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
        }
        .buttonStyle(OBInteractiveCardStyle())
        .accessibilityLabel("\(title), \(subtitle), \(detail)")
    }

    // MARK: - Roadmap Note

    private var serverCompanionNote: some View {
        HStack(spacing: 12) {
            Image(systemName: "cloud")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("24/7 Server Companion — Planned")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("AI routing, Realtime calls, secondary Telegram, and Obsidian Vault are structured for future server sync. See OPENBOT_PLAN.nn.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }
}
