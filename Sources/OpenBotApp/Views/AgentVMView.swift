import AppKit
import OpenBotCore
import SwiftUI
#if canImport(Virtualization)
@preconcurrency import Virtualization
#endif

struct AgentVMView: View {
    @Environment(AppState.self) private var state
    @State private var forceShowRawScreen = false

    var body: some View {
        @Bindable var bindable = state

        Form {
            // MARK: - Status & Lifecycle
            Section {
                HStack(spacing: 12) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.vmState.label)
                            .font(.headline)
                        Text("Apple Virtualization.framework · Host: \(state.vmReadiness.hostCPUCount) CPU / \(state.vmReadiness.hostMemoryGB) GB RAM")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            if !state.vmReadiness.bootableOSImagePresent && !state.vmReadiness.kernelPresent {
                                Button {
                                    Task { await state.downloadAndInstallUbuntuVM() }
                                } label: {
                                    if case .downloadingImage = state.vmState {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text("Install Ubuntu ARM64")
                                    }
                                }
                                .buttonStyle(.glassProminent)
                                .disabled(state.vmState.isBusy || state.vmReadiness.qemuImgPath == nil)
                            } else {
                                Button("Reinstall VM") {
                                    Task { await state.reinstallAgentVM() }
                                }
                                .buttonStyle(.glass)
                                .disabled(state.vmState.isBusy || state.vmState.isRunning)

                                Button("Refresh cloud-init") {
                                    state.prepareAgentVM()
                                }
                                .buttonStyle(.glass)
                                .disabled(state.vmState.isBusy || state.vmState.isRunning)
                            }

                            if state.vmState.isRunning {
                                Button {
                                    Task { await state.installVMDesktop() }
                                } label: {
                                    if state.isInstallingVMDesktop {
                                        HStack(spacing: 4) {
                                            ProgressView().controlSize(.small)
                                            Text("Installing GUI...")
                                        }
                                    } else {
                                        Text("Install GUI")
                                    }
                                }
                                .buttonStyle(.glass)
                                .disabled(state.isInstallingVMDesktop)

                                Button("Pause (0% CPU)") {
                                    Task { await state.pauseAgentVM() }
                                }
                                .buttonStyle(.glass)

                                Button("Stop", role: .destructive) {
                                    Task { await state.stopAgentVM() }
                                }
                                .buttonStyle(.glass)
                            } else if state.vmState.isPaused {
                                Button("Resume") {
                                    Task { await state.resumeAgentVM() }
                                }
                                .buttonStyle(.glassProminent)

                                Button("Stop", role: .destructive) {
                                    Task { await state.stopAgentVM() }
                                }
                                .buttonStyle(.glass)
                            } else {
                                Button("Start VM") {
                                    Task { await state.startAgentVM() }
                                }
                                .buttonStyle(.glassProminent)
                                .disabled(!state.vmReadiness.readyToBoot || state.vmState.isBusy)
                            }
                        }
                    }
                }

                if !state.vmReadiness.entitlementPresent {
                    Label(
                        "Process is running without the com.apple.security.virtualization entitlement. Build and open OpenBot.app (./scripts/build-app.sh) instead of `swift run`.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.red)
                }

                if let msg = state.vmStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                // Readiness pills
                HStack(spacing: 8) {
                    readinessPill("Virtualization", ok: state.vmReadiness.virtualizationSupported)
                    readinessPill("Entitlement", ok: state.vmReadiness.entitlementPresent)
                    readinessPill("Ubuntu OS", ok: state.vmReadiness.bootableOSImagePresent || state.vmReadiness.kernelPresent)
                    readinessPill("cloud-init ISO", ok: state.vmReadiness.cloudInitISOPresent)
                    if state.vmState.isActive {
                        readinessPill("GUI Ready", ok: state.vmGuestStatus.isDesktopReady)
                    } else {
                        readinessPill("Rosetta Linux", ok: state.vmReadiness.rosettaAvailable)
                    }
                }
            } header: {
                Text("Isolated Linux VM for Agent")
            } footer: {
                if !state.vmReadiness.bootableOSImagePresent && !state.vmReadiness.kernelPresent {
                    if state.vmReadiness.qemuImgPath == nil {
                        Text("Installing Ubuntu 24.04 ARM64 requires qemu-img. Install it in Terminal: brew install qemu, then click \"Install Ubuntu ARM64\".")
                    } else {
                        Text("Click \"Install Ubuntu ARM64\" — OpenBot will automatically download the official Ubuntu 24.04 LTS ARM64 image (~600 MB), convert it to a bootable UEFI disk, and build a cloud-init ISO (cidata.iso) with the vsock agent.")
                    }
                }
            }

            // MARK: - Human Takeover
            Section {
                HStack(spacing: 12) {
                    Image(systemName: state.vmControlMode.isHumanInControl ? "hand.raised.fill" : "cpu")
                        .font(.title3)
                        .foregroundStyle(state.vmControlMode.isHumanInControl ? .orange : .green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.vmControlMode.label)
                            .font(.subheadline.weight(.semibold))
                        Text("Taking over pauses the agent immediately and gives you direct access to the Linux VM display with keyboard, mouse, and shared clipboard (SPICE) — so you can sign in to accounts or complete 2FA.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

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
                        .buttonStyle(.glass)

                        Button("Return to Agent") {
                            state.releaseVMControlToAgent()
                        }
                        .buttonStyle(.glassProminent)
                    } else {
                        Button("Take Over Control") {
                            forceShowRawScreen = false
                            state.takeOverVMControl(reason: "Account login / manual actions")
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            } header: {
                Text("Human Takeover")
            }

            // MARK: - Compute & Storage
            Section("Resources & Network") {
                Toggle("Enable Linux VM Plugin", isOn: $bindable.config.agentVMPlugin.enabled)
                    .onChange(of: state.config.agentVMPlugin.enabled) { _, _ in state.saveConfig() }

                TextField("VM Name", text: $bindable.config.agentVMPlugin.vmName)
                    .textFieldStyle(.roundedBorder)

                Stepper("vCPU: \(state.config.agentVMPlugin.cpuCount) cores", value: $bindable.config.agentVMPlugin.cpuCount, in: 1...max(2, state.vmReadiness.hostCPUCount))
                Stepper("Memory: \(state.config.agentVMPlugin.memoryGB) GB", value: $bindable.config.agentVMPlugin.memoryGB, in: 2...max(4, state.vmReadiness.hostMemoryGB / 2))
                Stepper("rootfs.img Disk Size: \(state.config.agentVMPlugin.diskSizeGB) GB (sparse)", value: $bindable.config.agentVMPlugin.diskSizeGB, in: 8...128, step: 4)

                Toggle("Smart auto-pause when idle (0% CPU · instant wake)", isOn: $bindable.config.agentVMPlugin.smartAutoPauseEnabled)
                    .onChange(of: state.config.agentVMPlugin.smartAutoPauseEnabled) { _, _ in state.saveConfig() }

                if state.config.agentVMPlugin.smartAutoPauseEnabled {
                    Stepper(
                        "Pause after: \(state.config.agentVMPlugin.idlePauseMinutes) min idle",
                        value: $bindable.config.agentVMPlugin.idlePauseMinutes,
                        in: 1...30
                    )
                }

                Picker("Network Mode", selection: $bindable.config.agentVMPlugin.networkMode) {
                    ForEach(AgentVMNetworkMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                HStack {
                    TextField("Shared /workspace (VirtioFS)", text: $bindable.config.agentVMPlugin.sharedWorkspacePath)
                        .textFieldStyle(.roundedBorder)
                    Button("Open") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.sharedWorkspacePath))
                    }
                }

                HStack {
                    TextField("VM Image Storage", text: $bindable.config.agentVMPlugin.vmStoragePath)
                        .textFieldStyle(.roundedBorder)
                    Button("Open") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.vmStoragePath))
                    }
                }
            }

            // MARK: - Agent Capabilities Inside VM
            Section {
                Toggle("Execute shell commands via vsock agent (port \(AgentVMPlugin.vsockAgentPort))", isOn: $bindable.config.agentVMPlugin.capabilities.allowShellExecution)
                Toggle("Python 3 + uv (fast script and tool execution)", isOn: $bindable.config.agentVMPlugin.capabilities.installPythonAndUV)
                Toggle("Node.js 22 LTS + npm", isOn: $bindable.config.agentVMPlugin.capabilities.installNodeAndNPM)
                Toggle("Git + ripgrep + fd + tree (code & repositories)", isOn: $bindable.config.agentVMPlugin.capabilities.installGitAndRipgrep)
                Toggle("Playwright + headless Chromium (web automation & scraping)", isOn: $bindable.config.agentVMPlugin.capabilities.installBrowserAutomation)
                Toggle("FFmpeg + ImageMagick + Poppler (audio, video, PDF)", isOn: $bindable.config.agentVMPlugin.capabilities.installFFmpegAndMediaTools)
                Toggle("Interactive desktop (1440×900 display, keyboard, mouse, SPICE clipboard for takeover)", isOn: $bindable.config.agentVMPlugin.capabilities.enableInteractiveDesktopTakeover)
                Toggle("Mount Obsidian Vault at /vault (strictly Read-Only)", isOn: $bindable.config.agentVMPlugin.capabilities.mountObsidianVaultReadOnly)
                Toggle("Rosetta 2 for running x86_64 binaries in ARM64 Linux", isOn: $bindable.config.agentVMPlugin.capabilities.enableRosettaX86Translation)
                Toggle("Check commands inside VM with Command Risk Guard", isOn: $bindable.config.agentVMPlugin.enforceRiskGuardInsideVM)
            } header: {
                Text("Agent Capabilities Inside VM")
            } footer: {
                Text("Preparing the VM generates openbot-vm-bootstrap.sh, which automatically installs the selected tool stack, mounts /workspace, and starts the vsock exec daemon.")
            }

            // MARK: - Live Command Execution in VM
            Section("Execute Command in VM (vsock + Risk Guard)") {
                HStack {
                    TextField("Command for Linux VM", text: $bindable.vmCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    Button("Run") {
                        Task { await state.runCommandInAgentVM() }
                    }
                    .buttonStyle(.glass)
                    .disabled(state.vmCommandInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let result = state.latestVMCommandResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(
                                result.executed ? "Exit code: \(result.exitCode)" : "Not executed",
                                systemImage: result.executed && result.exitCode == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(result.executed && result.exitCode == 0 ? .green : .orange)
                            Spacer()
                            if let risk = result.riskAssessment {
                                Text("Risk: \(risk.level.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if !result.stdout.isEmpty {
                            Text(result.stdout)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        if !result.stderr.isEmpty {
                            Text(result.stderr)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            if !state.vmSerialLogs.isEmpty {
                Section("Serial Console VM") {
                    ScrollView {
                        Text(state.vmSerialLogs)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 90, maxHeight: 180)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            state.refreshVMReadiness()
        }
        .sheet(isPresented: $bindable.isVMTakeoverSheetPresented) {
            VStack(spacing: 0) {
                HStack {
                    Label("Linux VM Control Takeover · Agent Paused", systemImage: "hand.raised.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Spacer()
                    if state.vmState.isActive {
                        Button {
                            Task { await state.installVMDesktop() }
                        } label: {
                            if state.isInstallingVMDesktop {
                                HStack(spacing: 4) {
                                    ProgressView().controlSize(.small)
                                    Text("Installing XFCE + Firefox...")
                                }
                            } else {
                                Text("Install Desktop (GUI)")
                            }
                        }
                        .buttonStyle(.glass)
                        .disabled(state.isInstallingVMDesktop)
                    }
                    Button("Return Control to Agent") {
                        state.releaseVMControlToAgent()
                    }
                    .buttonStyle(.glassProminent)
                }
                .padding(14)
                .background(.bar)

                Divider()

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
            .onChange(of: state.vmGuestStatus.isDesktopReady) { _, ready in
                if ready {
                    forceShowRawScreen = false
                }
            }
        }
    }

    private var vmBootingPlaceholder: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text(state.vmGuestStatus.headline)
                .font(.title3.weight(.semibold))
            Text(state.vmGuestStatus.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            if let startedAt = state.vmBootStartedAt {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.caption)
                    Text("Elapsed:")
                        .font(.caption)
                    Text(startedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
            }

            Text("The display will open automatically as soon as the XFCE4 desktop and browser finish loading.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            Button("Show display before boot finishes") {
                forceShowRawScreen = true
            }
            .buttonStyle(.link)
            .font(.caption)
            .padding(.top, 4)
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private func vmCLIOnlyPlaceholder(detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
            Text("VM is currently running in console mode (no GUI)")
                .font(.title3.weight(.semibold))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            HStack(spacing: 12) {
                Button {
                    Task { await state.installVMDesktop() }
                } label: {
                    if state.isInstallingVMDesktop {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Installing XFCE4 + Firefox...")
                        }
                    } else {
                        Text("Install Desktop (XFCE4 + Firefox)")
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.isInstallingVMDesktop)

                Button("Open Console Screen") {
                    forceShowRawScreen = true
                }
                .buttonStyle(.glass)
            }
            .padding(.top, 4)
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private func vmGUIErrorPlaceholder(detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 38))
                .foregroundStyle(.red)
            Text("Failed to automatically start the graphical display")
                .font(.title3.weight(.semibold))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            HStack(spacing: 12) {
                Button("Retry GUI Installation") {
                    Task { await state.installVMDesktop() }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.isInstallingVMDesktop)

                Button("Force Open Display") {
                    forceShowRawScreen = true
                }
                .buttonStyle(.glass)
            }
            .padding(.top, 4)
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private var vmNotRunningPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer.and.macbook")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Linux VM is not currently running")
                .font(.title3.weight(.semibold))
            Text("Control has already been taken over (agent is paused). Start the VM — once the XFCE4 desktop and browser finish loading, the display will open automatically.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            if state.vmReadiness.readyToBoot {
                Button("Start VM and Open Display") {
                    forceShowRawScreen = false
                    Task { await state.startAgentVM() }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.vmState.isBusy)
                .padding(.top, 4)
            }
        }
        .frame(minWidth: 760, minHeight: 460)
        .padding(32)
    }

    private var statusColor: Color {
        switch state.vmState {
        case .running: .green
        case .paused: .teal
        case .downloadingImage, .starting, .stopping: .blue
        case .error: .red
        case .stopped, .notProvisioned: .orange
        }
    }

    private func readinessPill(_ title: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .font(.caption2)
                .foregroundStyle(ok ? .green : .secondary)
            Text(title)
                .font(.caption2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: Capsule())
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
