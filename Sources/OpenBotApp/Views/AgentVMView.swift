import AppKit
import OpenBotCore
import SwiftUI
#if canImport(Virtualization)
@preconcurrency import Virtualization
#endif

struct AgentVMView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @State private var forceShowRawScreen = false

    var body: some View {
        @Bindable var bindable = state

        OBPageContainer {
            OBPageHeader(
                title: "Linux VM",
                subtitle: SidebarSection.agentVM.subtitle
            ) {
                OBStatusBadge(
                    text: state.vmState.label,
                    color: statusColor,
                    isLive: state.vmState.isRunning
                )
            }

            lifecycleSection
            takeoverSection
            resourcesSection
            capabilitiesSection
            commandRunnerSection

            if !state.vmSerialLogs.isEmpty {
                OBSection("Serial Console") {
                    OBConsoleBox(
                        title: "VM Serial Console",
                        text: state.vmSerialLogs,
                        minHeight: 100,
                        maxHeight: 200
                    )
                    .padding(16)
                }
            }
        }
        .onAppear {
            state.refreshVMReadiness()
        }
        .sheet(isPresented: $bindable.isVMTakeoverSheetPresented) {
            takeoverSheetContent
        }
    }

    // MARK: - Lifecycle & Readiness

    private var lifecycleSection: some View {
        let footerText: String? = {
            guard !state.vmReadiness.bootableOSImagePresent && !state.vmReadiness.kernelPresent else { return nil }
            if state.vmReadiness.qemuImgPath == nil {
                return "Installing Ubuntu 24.04 ARM64 requires qemu-img. Run `brew install qemu` in Terminal, then click Install Ubuntu ARM64."
            }
            return "Click Install Ubuntu ARM64 to download the official Ubuntu 24.04 LTS ARM64 image (~600 MB), convert it to a bootable UEFI disk, and build a cloud-init ISO with the vsock agent."
        }()

        return OBSection("Isolated Linux VM", footer: footerText) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            OBStatusDot(color: statusColor, isLive: state.vmState.isRunning, size: 7)
                            Text(state.vmState.label)
                                .font(.system(size: 14, weight: .semibold))
                        }

                        Text("Apple Virtualization.framework · Host: \(state.vmReadiness.hostCPUCount) CPU / \(state.vmReadiness.hostMemoryGB) GB RAM")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    lifecycleActionButtons
                }

                if !state.vmReadiness.entitlementPresent {
                    OBInlineNotice(
                        message: "Process is running without the com.apple.security.virtualization entitlement. Build and open OpenBot.app (./scripts/build-app.sh) instead of `swift run`.",
                        tone: .critical
                    )
                }

                if let msg = state.vmStatusMessage, !msg.isEmpty {
                    OBInlineNotice(message: msg, tone: .info)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        OBCheckChip(title: "Virtualization", isReady: state.vmReadiness.virtualizationSupported)
                        OBCheckChip(title: "Entitlement", isReady: state.vmReadiness.entitlementPresent)
                        OBCheckChip(title: "Ubuntu OS", isReady: state.vmReadiness.bootableOSImagePresent || state.vmReadiness.kernelPresent)
                        OBCheckChip(title: "cloud-init ISO", isReady: state.vmReadiness.cloudInitISOPresent)
                        if state.vmState.isActive {
                            OBCheckChip(title: "GUI Ready", isReady: state.vmGuestStatus.isDesktopReady)
                        } else {
                            OBCheckChip(title: "Rosetta Linux", isReady: state.vmReadiness.rosettaAvailable)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var lifecycleActionButtons: some View {
        HStack(spacing: 8) {
            if !state.vmReadiness.bootableOSImagePresent && !state.vmReadiness.kernelPresent {
                Button {
                    Task { await state.downloadAndInstallUbuntuVM() }
                } label: {
                    if case .downloadingImage = state.vmState {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Downloading")
                        }
                    } else {
                        Text("Install Ubuntu ARM64")
                    }
                }
                .buttonStyle(.obPrimary)
                .disabled(state.vmState.isBusy || state.vmReadiness.qemuImgPath == nil)
            } else {
                Button("Reinstall VM") {
                    Task { await state.reinstallAgentVM() }
                }
                .buttonStyle(.obSecondary)
                .disabled(state.vmState.isBusy || state.vmState.isRunning)

                Button("Refresh cloud-init") {
                    state.prepareAgentVM()
                }
                .buttonStyle(.obSecondary)
                .disabled(state.vmState.isBusy || state.vmState.isRunning)
            }

            if state.vmState.isRunning {
                Button {
                    Task { await state.installVMDesktop() }
                } label: {
                    if state.isInstallingVMDesktop {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Installing GUI")
                        }
                    } else {
                        Text("Install GUI")
                    }
                }
                .buttonStyle(.obSecondary)
                .disabled(state.isInstallingVMDesktop)

                Button("Pause (0% CPU)") {
                    Task { await state.pauseAgentVM() }
                }
                .buttonStyle(.obSecondary)

                Button("Stop", role: .destructive) {
                    Task { await state.stopAgentVM() }
                }
                .buttonStyle(.obDestructive)
            } else if state.vmState.isPaused {
                Button("Resume") {
                    Task { await state.resumeAgentVM() }
                }
                .buttonStyle(.obPrimary)

                Button("Stop", role: .destructive) {
                    Task { await state.stopAgentVM() }
                }
                .buttonStyle(.obDestructive)
            } else {
                Button("Start VM") {
                    Task { await state.startAgentVM() }
                }
                .buttonStyle(.obPrimary)
                .disabled(!state.vmReadiness.readyToBoot || state.vmState.isBusy)
            }
        }
    }

    // MARK: - Human Takeover

    private var takeoverSection: some View {
        OBSection("Human Takeover") {
            OBRow(
                title: state.vmControlMode.label,
                subtitle: "Pauses the agent immediately and opens direct keyboard, mouse, and SPICE clipboard access for logins or 2FA."
            ) {
                HStack(spacing: 8) {
                    if state.vmControlMode.isHumanInControl {
                        Button("Open VM Display") {
                            forceShowRawScreen = false
                            if state.vmState.isPaused {
                                Task { await state.resumeAgentVM() }
                            } else if state.vmState.isRunning && !state.vmGuestStatus.isDesktopReady {
                                state.startVMReadinessMonitor()
                            }
                            state.isVMTakeoverSheetPresented = true
                        }
                        .buttonStyle(.obSecondary)

                        Button("Return to Agent") {
                            state.releaseVMControlToAgent()
                        }
                        .buttonStyle(.obPrimary)
                    } else {
                        Button("Take Over Control") {
                            forceShowRawScreen = false
                            state.takeOverVMControl(reason: "Account login / manual actions")
                        }
                        .buttonStyle(.obPrimary)
                    }
                }
            }
        }
    }

    // MARK: - Resources & Network

    private var resourcesSection: some View {
        @Bindable var bindable = state
        return OBSection("Resources & Network") {
            OBRow(title: "Enable Linux VM Plugin") {
                Toggle("Enable Linux VM Plugin", isOn: $bindable.config.agentVMPlugin.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.agentVMPlugin.enabled) { _, _ in
                        state.saveConfig()
                    }
            }

            OBDivider()

            OBFieldGroup(label: "VM Name") {
                TextField("openbot-ubuntu-vm", text: $bindable.config.agentVMPlugin.vmName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            OBDivider()

            OBRow(title: "Virtual CPUs") {
                Stepper(
                    "\(state.config.agentVMPlugin.cpuCount) cores",
                    value: $bindable.config.agentVMPlugin.cpuCount,
                    in: 1...max(2, state.vmReadiness.hostCPUCount)
                )
                .font(.system(size: 13).monospacedDigit())
            }

            OBDivider()

            OBRow(title: "Memory Allocation") {
                Stepper(
                    "\(state.config.agentVMPlugin.memoryGB) GB",
                    value: $bindable.config.agentVMPlugin.memoryGB,
                    in: 2...max(4, state.vmReadiness.hostMemoryGB / 2)
                )
                .font(.system(size: 13).monospacedDigit())
            }

            OBDivider()

            OBRow(title: "Root Disk Size (sparse rootfs.img)") {
                Stepper(
                    "\(state.config.agentVMPlugin.diskSizeGB) GB",
                    value: $bindable.config.agentVMPlugin.diskSizeGB,
                    in: 8...128,
                    step: 4
                )
                .font(.system(size: 13).monospacedDigit())
            }

            OBDivider()

            OBRow(
                title: "Smart Auto-Pause When Idle",
                subtitle: "Suspends VM to 0% CPU when idle with instant wake on demand"
            ) {
                Toggle("Smart Auto-Pause", isOn: $bindable.config.agentVMPlugin.smartAutoPauseEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.agentVMPlugin.smartAutoPauseEnabled) { _, _ in
                        state.saveConfig()
                    }
            }

            if state.config.agentVMPlugin.smartAutoPauseEnabled {
                OBDivider()

                OBRow(title: "Pause After Idle Time") {
                    Stepper(
                        "\(state.config.agentVMPlugin.idlePauseMinutes) min",
                        value: $bindable.config.agentVMPlugin.idlePauseMinutes,
                        in: 1...30
                    )
                    .font(.system(size: 13).monospacedDigit())
                }
            }

            OBDivider()

            OBRow(title: "Network Mode") {
                Picker("Network Mode", selection: $bindable.config.agentVMPlugin.networkMode) {
                    ForEach(AgentVMNetworkMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }

            OBDivider()

            OBFieldGroup(label: "Shared /workspace (VirtioFS)") {
                HStack(spacing: 8) {
                    TextField("Workspace path", text: $bindable.config.agentVMPlugin.sharedWorkspacePath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                    Button("Open") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.sharedWorkspacePath))
                    }
                    .buttonStyle(.obSecondary)
                }
            }

            OBDivider()

            OBFieldGroup(label: "VM Image Storage") {
                HStack(spacing: 8) {
                    TextField("Image storage path", text: $bindable.config.agentVMPlugin.vmStoragePath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                    Button("Open") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.vmStoragePath))
                    }
                    .buttonStyle(.obSecondary)
                }
            }
        }
    }

    // MARK: - Capabilities Inside VM

    private var capabilitiesSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Agent Capabilities Inside VM",
            footer: "Preparing the VM generates openbot-vm-bootstrap.sh, installing the selected stack, mounting /workspace, and starting the vsock exec daemon."
        ) {
            capabilityRow("Execute shell commands via vsock agent (port \(AgentVMPlugin.vsockAgentPort))", isOn: $bindable.config.agentVMPlugin.capabilities.allowShellExecution)
            OBDivider()
            capabilityRow("Python 3 + uv (fast script and tool execution)", isOn: $bindable.config.agentVMPlugin.capabilities.installPythonAndUV)
            OBDivider()
            capabilityRow("Node.js 22 LTS + npm", isOn: $bindable.config.agentVMPlugin.capabilities.installNodeAndNPM)
            OBDivider()
            capabilityRow("Git + ripgrep + fd + tree (code & repositories)", isOn: $bindable.config.agentVMPlugin.capabilities.installGitAndRipgrep)
            OBDivider()
            capabilityRow("Playwright + headless Chromium (web automation)", isOn: $bindable.config.agentVMPlugin.capabilities.installBrowserAutomation)
            OBDivider()
            capabilityRow("FFmpeg + ImageMagick + Poppler (audio, video, PDF)", isOn: $bindable.config.agentVMPlugin.capabilities.installFFmpegAndMediaTools)
            OBDivider()
            capabilityRow("Interactive desktop (1440×900 display, keyboard, mouse, SPICE clipboard)", isOn: $bindable.config.agentVMPlugin.capabilities.enableInteractiveDesktopTakeover)
            OBDivider()
            capabilityRow("Mount Obsidian Vault at /vault (strictly Read-Only)", isOn: $bindable.config.agentVMPlugin.capabilities.mountObsidianVaultReadOnly)
            OBDivider()
            capabilityRow("Rosetta 2 for running x86_64 binaries in ARM64 Linux", isOn: $bindable.config.agentVMPlugin.capabilities.enableRosettaX86Translation)
            OBDivider()
            capabilityRow("Check commands inside VM with Command Risk Guard", isOn: $bindable.config.agentVMPlugin.enforceRiskGuardInsideVM)
        }
    }

    private func capabilityRow(_ title: String, isOn: Binding<Bool>) -> some View {
        OBRow(title: title) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    // MARK: - Live Command Runner

    private var commandRunnerSection: some View {
        @Bindable var bindable = state
        return OBSection("Execute Command in VM (vsock + Risk Guard)") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("Command for Linux VM", text: $bindable.vmCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))

                    Button("Run Command") {
                        Task { await state.runCommandInAgentVM() }
                    }
                    .buttonStyle(.obSecondary)
                    .disabled(state.vmCommandInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let result = state.latestVMCommandResult {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            OBStatusBadge(
                                text: result.executed ? "Exit code \(result.exitCode)" : "Not executed",
                                color: result.executed && result.exitCode == 0 ? OBColor.positive : OBColor.warning
                            )

                            Spacer()

                            if let risk = result.riskAssessment {
                                OBTag(text: "Risk: \(risk.level.displayName)")
                            }
                        }

                        if !result.stdout.isEmpty {
                            Text(result.stdout)
                                .font(.system(size: 12, design: .monospaced))
                                .lineSpacing(3)
                                .textSelection(.enabled)
                        }
                        if !result.stderr.isEmpty {
                            Text(result.stderr)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .fill(OBColor.surfaceSubtle(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                    )
                }
            }
            .padding(16)
        }
    }

    // MARK: - Takeover Sheet

    private var takeoverSheetContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                OBStatusBadge(text: "Human Control · Agent Paused", color: OBColor.warning)

                Spacer()

                if state.vmState.isActive {
                    Button {
                        Task { await state.installVMDesktop() }
                    } label: {
                        if state.isInstallingVMDesktop {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Installing XFCE + Firefox")
                            }
                        } else {
                            Text("Install Desktop (GUI)")
                        }
                    }
                    .buttonStyle(.obSecondary)
                    .disabled(state.isInstallingVMDesktop)
                }

                Button("Return Control to Agent") {
                    state.releaseVMControlToAgent()
                }
                .buttonStyle(.obPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)

            #if canImport(Virtualization)
            if state.vmState == .starting || (state.vmState.isRunning && state.vmGuestStatus.isBootingOrPreparing && !forceShowRawScreen) {
                vmBootingPlaceholder
            } else if state.vmState.isRunning, case .cliOnly(let detail) = state.vmGuestStatus, !forceShowRawScreen {
                vmCLIOnlyPlaceholder(detail: detail)
            } else if state.vmState.isRunning, case .error(let detail) = state.vmGuestStatus, !forceShowRawScreen {
                vmGUIErrorPlaceholder(detail: detail)
            } else if let liveVM = state.liveVZVirtualMachine, state.vmState.isActive {
                VirtualMachineDisplayRepresentable(virtualMachine: liveVM)
                    .frame(minWidth: 960, minHeight: 600)
            } else {
                vmNotRunningPlaceholder
            }
            #else
            vmNotRunningPlaceholder
            #endif
        }
        .background(OBColor.canvas(scheme))
        .onChange(of: state.vmGuestStatus.isDesktopReady) { _, ready in
            if ready {
                forceShowRawScreen = false
            }
        }
    }

    private var vmBootingPlaceholder: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)

            Text(state.vmGuestStatus.headline)
                .font(.system(size: 17, weight: .semibold))

            Text(state.vmGuestStatus.detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)

            if let startedAt = state.vmBootStartedAt {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 11.5))
                    Text("Elapsed:")
                        .font(.system(size: 12))
                    Text(startedAt, style: .timer)
                        .font(.system(size: 12).monospacedDigit())
                }
                .foregroundStyle(.secondary)
            }

            Text("The display opens automatically once the XFCE4 desktop and browser finish loading.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            Button("Show display before boot finishes") {
                forceShowRawScreen = true
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
            .padding(.top, 4)
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private func vmCLIOnlyPlaceholder(detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(OBColor.warning)

            Text("VM Is Running in Console Mode (No GUI)")
                .font(.system(size: 17, weight: .semibold))

            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)

            HStack(spacing: 10) {
                Button {
                    Task { await state.installVMDesktop() }
                } label: {
                    if state.isInstallingVMDesktop {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Installing XFCE4 + Firefox")
                        }
                    } else {
                        Text("Install Desktop (XFCE4 + Firefox)")
                    }
                }
                .buttonStyle(.obPrimary)
                .disabled(state.isInstallingVMDesktop)

                Button("Open Console Screen") {
                    forceShowRawScreen = true
                }
                .buttonStyle(.obSecondary)
            }
            .padding(.top, 4)
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private func vmGUIErrorPlaceholder(detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(OBColor.critical)

            Text("Failed to Start Graphical Display")
                .font(.system(size: 17, weight: .semibold))

            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)

            HStack(spacing: 10) {
                Button("Retry GUI Installation") {
                    Task { await state.installVMDesktop() }
                }
                .buttonStyle(.obPrimary)
                .disabled(state.isInstallingVMDesktop)

                Button("Force Open Display") {
                    forceShowRawScreen = true
                }
                .buttonStyle(.obSecondary)
            }
            .padding(.top, 4)
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private var vmNotRunningPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer.and.macbook")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(.secondary)

            Text("Linux VM Is Not Currently Running")
                .font(.system(size: 17, weight: .semibold))

            Text("Human control is active (agent paused). Start the VM and the display will open automatically once the desktop finishes loading.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)

            if state.vmReadiness.readyToBoot {
                Button("Start VM and Open Display") {
                    forceShowRawScreen = false
                    Task { await state.startAgentVM() }
                }
                .buttonStyle(.obPrimary)
                .disabled(state.vmState.isBusy)
                .padding(.top, 4)
            }
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private var statusColor: Color {
        switch state.vmState {
        case .running: OBColor.positive
        case .paused: OBColor.info
        case .downloadingImage, .starting, .stopping: OBColor.accent
        case .error: OBColor.critical
        case .stopped, .notProvisioned: OBColor.warning
        }
    }
}

#if canImport(Virtualization)
/// Native Linux VM display powered by Apple `VZVirtualMachineView` with keyboard, mouse, and dynamic resize support.
private struct VirtualMachineDisplayRepresentable: NSViewRepresentable {
    let virtualMachine: VZVirtualMachine

    func makeNSView(context: Context) -> VZVirtualMachineView {
        let view = VZVirtualMachineView()
        view.virtualMachine = virtualMachine
        view.capturesSystemKeys = true
        view.automaticallyReconfiguresDisplay = true
        return view
    }

    func updateNSView(_ nsView: VZVirtualMachineView, context: Context) {
        if nsView.virtualMachine !== virtualMachine {
            nsView.virtualMachine = virtualMachine
        }
    }
}
#endif
