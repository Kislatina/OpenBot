import AppKit
import OpenBotCore
import SwiftUI

struct OverviewView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    @AppStorage("chiefAvatar") private var chiefAvatar = ""
    @AppStorage("chiefTint") private var chiefTint = ResidentAgent.Tint.pearl
    @State private var editingAvatar = false

    private var chief: ResidentAgent {
        var preview = ResidentAgent(name: "Chief", tint: chiefTint)
        preview.avatarJSON = chiefAvatar.isEmpty ? nil : chiefAvatar
        return preview
    }

    var body: some View {
        OBPageContainer {
            heroCard
            statusSection
            sandboxCard
        }
        .sheet(isPresented: $editingAvatar) {
            AvatarEditor(preview: chief) { avatar in
                chiefAvatar = avatar.avatarJSON ?? ""
                chiefTint = avatar.tint
                Task { await state.syncAgentProfileIdentityIfNeeded(force: false) }
            }
        }
    }

    // MARK: - Hero Card

    private var heroCard: some View {
        let isOnline = state.telegramAgentState.isRunning
        let isLinked = state.secondaryTGState.isConnected
        let statusColor: Color = isOnline ? OBColor.positive : (isLinked ? OBColor.warning : .secondary)

        return HStack(alignment: .center, spacing: 18) {
            Button { editingAvatar = true } label: {
                AgentFace(size: 54).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Edit Chief’s avatar").accessibilityLabel("Edit Chief’s avatar")

            VStack(alignment: .leading, spacing: 7) {
                Text("OpenBot")
                    .font(.system(size: 23, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    OBStatusDot(color: statusColor, isLive: isOnline, size: 6.5)

                    Text(heroStatusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(OBColor.surfaceSubtle(scheme))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                )
            }

            Spacer(minLength: 16)

            HStack(spacing: 8) {
                if isOnline {
                    Button("Stop") {
                        state.stopTelegramAgent()
                    }
                    .buttonStyle(.bordered)
                } else if isLinked {
                    Button("Start Agent") {
                        state.startTelegramAgent()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Connect Telegram") {
                        state.navigate(to: .init(section: .telegram, pane: .agent))
                    }
                    .buttonStyle(.borderedProminent)
                }

                Menu {
                    Button("Edit Chief’s Avatar…", systemImage: "person.crop.circle") { editingAvatar = true }
                    Button {
                        Task { await state.verifyAIConnection() }
                    } label: {
                        Label(
                            state.isCheckingAI ? "Checking AI…" : "Check AI Connection",
                            systemImage: "network"
                        )
                    }
                    .disabled(state.isCheckingAI)

                    Button {
                        state.saveConfig()
                    } label: {
                        Label("Save Configuration", systemImage: "checkmark.circle")
                    }

                    Divider()

                    Button {
                        state.navigate(to: .init(section: .telegram, pane: .agent))
                    } label: {
                        Label("Telegram Settings", systemImage: "paperplane")
                    }

                    Button {
                        state.selectedSection = .memory
                        openWindow(id: "main")
                    } label: {
                        Label("Open Memory Vault", systemImage: "brain.head.profile")
                    }
                } label: {
                    OBIconView(icon: .dotsHorizontal, size: 14)
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .background(
                            Circle()
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 32, height: 32)
                .help("More actions")
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.hero, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.hero, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }

    private var heroStatusText: String {
        if state.telegramAgentState.isRunning {
            return state.telegramAgentState.label
        }
        if state.secondaryTGState.isConnected {
            return "Standby · Telegram linked"
        }
        return "Standby · Connect Telegram to start"
    }

    // MARK: - Unified Status List

    private var statusSection: some View {
        OBSection(
            "Status",
            footer: "OpenBot runs locally on your Mac. Provider API keys and Telegram sessions are stored in macOS Keychain."
        ) {
            OBNavigationRow(
                icon: "paperplane.fill",
                title: "Telegram",
                value: telegramStatusValue,
                valueColor: state.telegramAgentState.isRunning ? .primary : .secondary,
                statusDot: telegramStatusDot,
                isLive: state.telegramAgentState.isRunning
            ) {
                state.navigate(to: .init(section: .telegram, pane: .agent))
            }

            OBDivider(inset: 54)

            OBNavigationRow(
                icon: "cpu",
                title: state.config.ai.provider.displayName,
                value: state.config.ai.primaryModel,
                statusDot: (state.hasAIKey || state.config.ai.provider == .ollama) ? OBColor.positive : OBColor.warning
            ) {
                state.navigate(to: .init(section: .aiAndCalls, pane: .provider))
            }

            OBDivider(inset: 54)

            OBNavigationRow(
                icon: "waveform",
                title: "Voice & Calls",
                value: voiceStatusValue,
                statusDot: (state.realtimeValidation.isReady || state.sttEnvironment.isReadyToTranscribe) ? OBColor.positive : nil
            ) {
                state.navigate(to: .init(section: .localVoice, pane: .engine))
            }

            OBDivider(inset: 54)

            OBNavigationRow(
                icon: "brain.head.profile",
                title: "Memory",
                value: "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links"
            ) {
                state.selectedSection = .memory
                openWindow(id: "main")
            }

            OBDivider(inset: 54)

            OBNavigationRow(
                icon: "wand.and.stars",
                title: "Skills",
                value: skillsStatusValue
            ) {
                state.selectedSection = .skills
                openWindow(id: "main")
            }

            OBDivider(inset: 54)

            OBNavigationRow(
                icon: "puzzlepiece.extension.fill",
                title: "Extensions",
                value: extensionsStatusValue
            ) {
                state.navigate(to: .init(section: .extensions, pane: .catalog))
            }

            OBDivider(inset: 54)

            OBNavigationRow(
                icon: "shield.lefthalf.filled",
                title: "Security",
                value: state.config.security.commandRiskCheckEnabled ? "Risk guard active" : "Guard disabled",
                valueColor: state.config.security.commandRiskCheckEnabled ? .secondary : OBColor.critical,
                statusDot: state.config.security.commandRiskCheckEnabled ? OBColor.positive : OBColor.critical
            ) {
                state.navigate(to: .init(section: .security, pane: .protection))
            }
        }
    }

    private var telegramStatusValue: String {
        if state.telegramAgentState.isRunning {
            return state.telegramAgentState.label
        }
        if state.secondaryTGState.isConnected {
            return "Connected (Standby)"
        }
        return "Not connected"
    }

    private var telegramStatusDot: Color {
        if state.telegramAgentState.isRunning { return OBColor.positive }
        if state.secondaryTGState.isConnected { return OBColor.warning }
        return .secondary
    }

    private var voiceStatusValue: String {
        let sttReady = state.sttEnvironment.isReadyToTranscribe
        let callsReady = state.realtimeValidation.isReady
        switch (callsReady, sttReady) {
        case (true, true):
            return "Realtime (\(state.config.realtimeVoice.voice)) · Local STT ready"
        case (true, false):
            return "Realtime (\(state.config.realtimeVoice.voice))"
        case (false, true):
            return "Local STT ready"
        case (false, false):
            return "Setup required"
        }
    }

    private var skillsStatusValue: String {
        let enabled = state.skills.filter(\.isEnabled).count
        if state.skills.isEmpty {
            return "Catalog ready"
        }
        return "\(enabled) of \(state.skills.count) active"
    }

    private var extensionsStatusValue: String {
        let active = state.pluginsCatalog.filter { $0.status == .active }.count
        return "\(active) of \(state.pluginsCatalog.count) active"
    }

    // MARK: - Linux Sandbox Spotlight Card

    private var sandboxCard: some View {
        let isRunning = state.vmState.isRunning
        let dotColor: Color = isRunning ? OBColor.positive : (state.vmState.isPaused ? OBColor.info : .secondary)

        return Button {
            if isRunning {
                state.openVMDisplayWindow()
            } else {
                state.navigate(to: .init(section: .agentVM, pane: .desktop))
            }
        } label: {
            HStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .fill(OBColor.consoleBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .strokeBorder(OBColor.consoleBorder, lineWidth: 1)
                        )

                    VStack(spacing: 6) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(isRunning ? OBColor.consoleText : OBColor.consoleMuted)

                        HStack(spacing: 5) {
                            OBStatusDot(color: dotColor, isLive: isRunning, size: 5.5)
                            Text(state.vmState.label)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(OBColor.consoleMuted)
                        }
                    }
                }
                .frame(width: 148, height: 84)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Agent Linux Sandbox")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(
                        isRunning
                            ? "Ubuntu ARM64 desktop is live (\(state.config.agentVMPlugin.cpuCount) vCPU · \(state.config.agentVMPlugin.memoryGB) GB). Click to view or take control."
                            : "Isolated Ubuntu ARM64 environment (\(state.config.agentVMPlugin.cpuCount) vCPU · \(state.config.agentVMPlugin.memoryGB) GB) powered by Apple Virtualization."
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(OBInteractiveCardStyle())
    }
}
