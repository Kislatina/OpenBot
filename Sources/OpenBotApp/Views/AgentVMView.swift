import AppKit
import OpenBotCore
import SwiftUI
#if canImport(Virtualization)
@preconcurrency import Virtualization
#endif

struct AgentVMView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @OBOpaquePanels private var opaquePanels

    @State private var showReinstallConfirm = false
    @State private var showSettingsSection = true
    @State private var showConsoleSection = true
    @State private var browserURLInput = ""

    var body: some View {
        OBPageContainer(pageID: state.settingsPane) {
            OBPageHeader(
                title: "Linux VM",
                subtitle: "Ubuntu desktop and shared workspace on this Mac",
                icon: "desktopcomputer"
            ) {
                OBStatusBadge(
                    text: headerStatusText,
                    color: statusColor,
                    isLive: state.vmState.isRunning
                )
            }

            if let blocking = state.vmReadiness.blockingReason {
                OBInlineNotice(
                    message: blocking,
                    tone: .critical
                )
            } else if case .error(let msg) = state.vmState, !msg.isEmpty {
                OBInlineNotice(
                    message: msg,
                    tone: .critical
                )
            }

            switch state.settingsPane {
            case .configuration: settingsSection
            case .console: serialConsoleSection
            default:
                liveDesktopSection
                if state.vmState.isActive { quickActionsSection }
            }
        }
        .task(id: state.config.agentVMPlugin) { await state.inspectVMForDisplay() }
        .confirmationDialog(
            "Reinstall Ubuntu VM?",
            isPresented: $showReinstallConfirm,
            titleVisibility: .visible
        ) {
            Button("Erase Disk & Reinstall Ubuntu", role: .destructive) {
                Task { await state.reinstallAndStartAgentVM() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the existing VM disk and downloads a fresh Ubuntu 24.04 ARM64 image with XFCE4 desktop and Firefox. Files in /workspace on your Mac are kept safe.")
        }
    }

    // MARK: - Live Desktop Section (Hero Viewport)

    private var liveDesktopSection: some View {
        OBSection("Ubuntu Desktop") {
            VStack(spacing: 0) {
                // Top action toolbar
                HStack(spacing: 8) {
                    HStack(spacing: 7) {
                        OBStatusDot(color: statusColor, isLive: state.vmState.isRunning, size: 7)
                        Text(toolbarSubtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 10)

                    toolbarButtons
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Rectangle()
                    .fill(OBColor.border(scheme))
                    .frame(height: 1)

                // 16:10 Live VM Viewport
                ZStack(alignment: .bottom) {
                    Color.black

                    #if canImport(Virtualization)
                    if state.vmState.isRunning, let liveVM = state.liveVZVirtualMachine {
                        if state.isVMDisplayPoppedOut {
                            poppedOutPlaceholder
                        } else {
                            LiveVMDisplayView(virtualMachine: liveVM)
                        }
                    } else if state.vmState.isPaused {
                        pausedPlaceholder
                    } else if case .downloadingImage(let progress) = state.vmState {
                        downloadingPlaceholder(progress: progress)
                    } else if state.vmState == .starting {
                        startingPlaceholder
                    } else if !state.vmReadiness.readyToBoot && !state.vmReadiness.rootDiskPresent {
                        notProvisionedPlaceholder
                    } else {
                        stoppedPlaceholder
                    }
                    #else
                    Text("Apple Virtualization.framework is unavailable on this system.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    #endif

                    // Non-blocking translucent status banner while booting or installing GUI
                    if state.vmState.isRunning && !state.isVMDisplayPoppedOut {
                        liveStatusOverlayBanner
                    }
                }
                .aspectRatio(16.0 / 10.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()

                // Compact control-mode footer strip
                if state.vmState.isActive {
                    Rectangle()
                        .fill(OBColor.border(scheme))
                        .frame(height: 1)

                    HStack(spacing: 10) {
                        OBImage(name: state.vmControlMode.isHumanInControl ? "hand.raised.fill" : "cpu", size: 12)
                            .font(.system(size: 12))
                            .foregroundStyle(state.vmControlMode.isHumanInControl ? OBColor.warning : OBColor.positive)

                        Text(state.vmControlMode.label)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)

                        Spacer()

                        if state.vmControlMode.isHumanInControl {
                            Button("Return to Agent") {
                                state.releaseVMControlToAgent()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button("Pause Agent (Manual Control)") {
                                state.takeOverVMControl(reason: "Manual interaction", openWindow: false)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    @ViewBuilder
    private var toolbarButtons: some View {
        if !state.vmReadiness.readyToBoot && !state.vmReadiness.rootDiskPresent {
            Button {
                Task { await state.createAndStartUbuntuVM() }
            } label: {
                if case .downloadingImage = state.vmState {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Installing...")
                    }
                } else {
                    Label("Create & Start Ubuntu VM", obIcon: "plus.circle.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(state.vmState.isBusy || state.vmReadiness.blockingReason != nil)
        } else if state.vmState.isRunning {
            Button {
                Task { await state.openBrowserInVM() }
            } label: {
                Label("Open Browser", obIcon: "safari")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!state.vmGuestStatus.isDesktopReady)

            Button {
                if state.isVMDisplayPoppedOut {
                    state.closeVMDisplayWindow()
                } else {
                    state.openVMDisplayWindow()
                }
            } label: {
                Label(
                    state.isVMDisplayPoppedOut ? "Dock Screen" : "Pop Out Window",
                    obIcon: state.isVMDisplayPoppedOut ? "rectangle.inset.filled" : "macwindow.badge.plus"
                )
            }
            .buttonStyle(.bordered)

            Button("Pause") {
                Task { await state.pauseAgentVM() }
            }
            .buttonStyle(.bordered)

            Button("Stop", role: .destructive) {
                Task { await state.stopAgentVM() }
            }
            .buttonStyle(.bordered).tint(.red)
        } else if state.vmState.isPaused {
            Button {
                Task { await state.resumeAgentVM() }
            } label: {
                Label("Resume", obIcon: "play.fill")
            }
            .buttonStyle(.borderedProminent)

            Button("Stop", role: .destructive) {
                Task { await state.stopAgentVM() }
            }
            .buttonStyle(.bordered).tint(.red)
        } else {
            Button {
                Task { await state.startAgentVM() }
            } label: {
                Label("Start VM", obIcon: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!state.vmReadiness.readyToBoot || state.vmState.isBusy)

            Button("Reinstall") {
                showReinstallConfirm = true
            }
            .buttonStyle(.bordered)
            .disabled(state.vmState.isBusy)
        }
    }

    @ViewBuilder
    private var liveStatusOverlayBanner: some View {
        switch state.vmGuestStatus {
        case .bootingSystem(let detail), .installingDesktop(let detail), .startingDesktop(let detail):
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.vmGuestStatus.headline)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
                Spacer()
                if let startedAt = state.vmBootStartedAt {
                    Text(startedAt, style: .timer)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(opaquePanels ? 1 : 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(12)

        case .cliOnly(let detail):
            HStack(spacing: 10) {
                OBImage(name: "desktopcomputer")
                    .foregroundStyle(OBColor.warning)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer()
                Button {
                    Task { await state.installVMDesktop() }
                } label: {
                    if state.isInstallingVMDesktop {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Installing...")
                        }
                    } else {
                        Text("Install Ubuntu GUI + Firefox")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.isInstallingVMDesktop)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.82))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(12)

        case .error(let detail):
            HStack(spacing: 10) {
                OBImage(name: "exclamationmark.triangle.fill")
                    .foregroundStyle(OBColor.critical)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer()
                Button("Retry GUI Setup") {
                    Task { await state.installVMDesktop() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.isInstallingVMDesktop)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(12)

        case .desktopReady, .offline:
            EmptyView()
        }
    }

    // MARK: - Viewport Placeholders

    private var notProvisionedPlaceholder: some View {
        VStack(spacing: 14) {
            OBImage(name: "desktopcomputer.and.macbook", size: 40)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.white.opacity(0.85))

            Text("Ubuntu 24.04 Desktop VM")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)

            Text("Downloads official Ubuntu 24.04 LTS ARM64 (~550 MB), boots natively via Apple Virtualization, and installs XFCE4 Desktop + Firefox Browser automatically.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            if let blocking = state.vmReadiness.blockingReason {
                Text(blocking)
                    .font(.system(size: 12))
                    .foregroundStyle(OBColor.warning)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .padding(.top, 2)
            }

            Button {
                Task { await state.createAndStartUbuntuVM() }
            } label: {
                Label("Create & Start Ubuntu VM", obIcon: "arrow.down.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(state.vmState.isBusy || state.vmReadiness.blockingReason != nil)
            .padding(.top, 4)
        }
        .padding(32)
    }

    private func downloadingPlaceholder(progress: String) -> some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)

            Text("Preparing Ubuntu 24.04 ARM64")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)

            Text(progress)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.78))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .padding(32)
    }

    private var startingPlaceholder: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)

            Text("Starting Ubuntu VM...")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(32)
    }

    private var stoppedPlaceholder: some View {
        VStack(spacing: 14) {
            OBImage(name: "power.circle", size: 42)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.white.opacity(0.75))

            Text("Ubuntu VM is Stopped")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)

            Text("Start the VM to open your Ubuntu Desktop and Firefox browser.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))

            Button {
                Task { await state.startAgentVM() }
            } label: {
                Label("Start Ubuntu Desktop", obIcon: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!state.vmReadiness.readyToBoot || state.vmState.isBusy)
            .padding(.top, 4)
        }
        .padding(32)
    }

    private var pausedPlaceholder: some View {
        VStack(spacing: 14) {
            OBImage(name: "pause.circle", size: 42)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(OBColor.info)

            Text("Ubuntu VM Paused (0% CPU)")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)

            Text("All open browser tabs and windows are preserved in memory.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))

            Button {
                Task { await state.resumeAgentVM() }
            } label: {
                Label("Resume Instantly", obIcon: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(32)
    }

    private var poppedOutPlaceholder: some View {
        VStack(spacing: 14) {
            OBImage(name: "macwindow.on.rectangle", size: 38)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.white.opacity(0.8))

            Text("Ubuntu Desktop Open in Separate Window")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)

            HStack(spacing: 10) {
                Button("Focus Window") {
                    state.openVMDisplayWindow()
                }
                .buttonStyle(.borderedProminent)

                Button("Dock Back Here") {
                    state.closeVMDisplayWindow()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(32)
    }

    // MARK: - Quick Browser & Shell Actions

    private var quickActionsSection: some View {
        @Bindable var bindable = state
        return OBSection("Quick Actions & Shell") {
            VStack(alignment: .leading, spacing: 12) {
                // Open URL directly in VM Firefox
                HStack(spacing: 8) {
                    TextField("https://example.com (optional URL to open in Firefox)", text: $browserURLInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .onSubmit {
                            let url = browserURLInput
                            Task { await state.openBrowserInVM(url: url) }
                        }

                    Button {
                        let url = browserURLInput
                        Task { await state.openBrowserInVM(url: url) }
                    } label: {
                        Label("Launch Firefox", obIcon: "safari")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await state.restartVMDesktop() }
                    } label: {
                        Label("Restart GUI", obIcon: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }

                OBDivider()

                // Quick vsock shell command runner
                HStack(spacing: 8) {
                    TextField("Run shell command inside Ubuntu VM (vsock)", text: $bindable.vmCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onSubmit {
                            Task { await state.runCommandInAgentVM() }
                        }

                    Button("Run") {
                        Task { await state.runCommandInAgentVM() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.vmCommandInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let result = state.latestVMCommandResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            OBStatusBadge(
                                text: result.executed ? "Exit \(result.exitCode)" : "Blocked",
                                color: result.executed && result.exitCode == 0 ? OBColor.positive : OBColor.warning
                            )
                            Spacer()
                            if let risk = result.riskAssessment {
                                OBTag(text: "Risk: \(risk.level.displayName)")
                            }
                        }
                        if !result.stdout.isEmpty {
                            Text(result.stdout)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        if !result.stderr.isEmpty {
                            Text(result.stderr)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .fill(OBColor.surfaceSubtle(scheme))
                    )
                }
            }
            .padding(14)
        }
    }

    // MARK: - Settings Section (Compact & Clean)

    private var settingsSection: some View {
        @Bindable var bindable = state
        return OBSection("VM Configuration") {
            DisclosureGroup(isExpanded: $showSettingsSection) {
                VStack(spacing: 0) {
                    OBDivider()

                    OBRow(title: "Enable VM Plugin for Agent") {
                        Toggle("Enable VM Plugin", isOn: $bindable.config.agentVMPlugin.enabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: state.config.agentVMPlugin.enabled) { _, _ in
                                state.savePreference(\.agentVMPlugin.enabled)
                            }
                    }

                    OBDivider()

                    OBRow(title: "Virtual CPUs") {
                        Stepper(
                            "\(state.config.agentVMPlugin.cpuCount) cores",
                            value: $bindable.config.agentVMPlugin.cpuCount,
                            in: 2...max(2, state.vmReadiness.hostCPUCount)
                        )
                        .font(.system(size: 13).monospacedDigit())
                        .onChange(of: state.config.agentVMPlugin.cpuCount) { _, _ in state.savePreference(\.agentVMPlugin.cpuCount) }
                    }

                    OBDivider()

                    OBRow(title: "Memory (4 GB recommended for Firefox)") {
                        Stepper(
                            "\(state.config.agentVMPlugin.memoryGB) GB",
                            value: $bindable.config.agentVMPlugin.memoryGB,
                            in: 2...max(4, state.vmReadiness.hostMemoryGB / 2)
                        )
                        .font(.system(size: 13).monospacedDigit())
                        .onChange(of: state.config.agentVMPlugin.memoryGB) { _, _ in state.savePreference(\.agentVMPlugin.memoryGB) }
                    }

                    OBDivider()

                    OBRow(title: "Disk Size (applied on Create / Reinstall)") {
                        Stepper(
                            "\(state.config.agentVMPlugin.diskSizeGB) GB",
                            value: $bindable.config.agentVMPlugin.diskSizeGB,
                            in: 12...128,
                            step: 4
                        )
                        .font(.system(size: 13).monospacedDigit())
                        .onChange(of: state.config.agentVMPlugin.diskSizeGB) { _, _ in state.savePreference(\.agentVMPlugin.diskSizeGB) }
                    }

                    OBDivider()

                    OBRow(title: "Network Mode") {
                        OBDropdownPicker(label: "Network Mode", selection: $bindable.config.agentVMPlugin.networkMode,
                            options: AgentVMNetworkMode.allCases.map { OBDropdownOption(value: $0, title: $0.displayName) })
                        .frame(width: 220)
                        .onChange(of: state.config.agentVMPlugin.networkMode) { _, _ in state.savePreference(\.agentVMPlugin.networkMode) }
                    }

                    OBDivider()

                    OBRow(
                        title: "Smart Auto-Pause When Idle",
                        subtitle: "Pauses VM to 0% CPU after \(state.config.agentVMPlugin.idlePauseMinutes) min idle"
                    ) {
                        Toggle("Smart Auto-Pause", isOn: $bindable.config.agentVMPlugin.smartAutoPauseEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: state.config.agentVMPlugin.smartAutoPauseEnabled) { _, _ in state.savePreference(\.agentVMPlugin.smartAutoPauseEnabled) }
                    }

                    OBDivider()

                    OBRow(title: "Shared /workspace Folder") {
                        Button("Open in Finder") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.sharedWorkspacePath))
                        }
                        .buttonStyle(.bordered)
                    }

                    OBDivider()

                    OBRow(title: "Danger Zone", subtitle: "Wipe VM disk and recreate a clean Ubuntu 24.04 Desktop image") {
                        Button("Reinstall Ubuntu VM", role: .destructive) {
                            showReinstallConfirm = true
                        }
                        .buttonStyle(.bordered).tint(.red)
                        .disabled(state.vmState.isBusy)
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Text("\(state.config.agentVMPlugin.cpuCount) vCPU · \(state.config.agentVMPlugin.memoryGB) GB RAM · \(state.config.agentVMPlugin.diskSizeGB) GB Disk · \(state.config.agentVMPlugin.networkMode.displayName)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - Serial Console (Collapsible)

    private var serialConsoleSection: some View {
        OBSection("Diagnostics & Serial Console") {
            DisclosureGroup(isExpanded: $showConsoleSection) {
                VStack(alignment: .leading, spacing: 10) {
                    if let msg = state.vmStatusMessage, !msg.isEmpty {
                        OBInlineNotice(message: msg, tone: .info)
                    }

                    OBConsoleBox(
                        title: "VM Serial Console",
                        text: state.vmSerialLogs.isEmpty ? "No serial output yet. Start the VM to see Linux boot logs." : state.vmSerialLogs,
                        minHeight: 120,
                        maxHeight: 240
                    )
                }
                .padding(14)
            } label: {
                HStack(spacing: 8) {
                    OBCheckChip(title: "Virtualization", isReady: state.vmReadiness.virtualizationSupported && state.vmReadiness.architectureSupported)
                    OBCheckChip(title: "Entitlement", isReady: state.vmReadiness.entitlementPresent)
                    OBCheckChip(title: "Ubuntu Disk", isReady: state.vmReadiness.diskHealth.isBootable)
                    if state.vmState.isActive {
                        OBCheckChip(title: "Guest Agent", isReady: state.vmGuestAgentReady)
                        OBCheckChip(title: "GUI Ready", isReady: state.vmGuestStatus.isDesktopReady)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - Helpers

    private var headerStatusText: String {
        if state.vmState.isRunning {
            if !state.vmGuestAgentReady {
                return "Booting Linux VM..."
            }
            return state.vmGuestStatus.isDesktopReady ? "Ubuntu Desktop Ready" : "Guest Agent Ready"
        }
        return state.vmState.label
    }

    private var toolbarSubtitle: String {
        if state.vmState.isRunning {
            return state.vmGuestAgentReady ? state.vmGuestStatus.headline : "Waiting for Linux guest agent..."
        }
        if let msg = state.vmStatusMessage, !msg.isEmpty {
            return msg
        }
        return "Host: \(state.vmReadiness.hostCPUCount) CPU · \(state.vmReadiness.hostMemoryGB) GB RAM"
    }

    private var statusColor: Color {
        switch state.vmState {
        case .running:
            state.vmGuestAgentReady ? (state.vmGuestStatus.isDesktopReady ? OBColor.positive : OBColor.info) : OBColor.accent
        case .paused: OBColor.info
        case .downloadingImage, .starting, .stopping: OBColor.accent
        case .error: OBColor.critical
        case .stopped, .notProvisioned: OBColor.warning
        }
    }
}
