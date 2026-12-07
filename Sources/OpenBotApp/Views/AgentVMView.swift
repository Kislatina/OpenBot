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
                        Text("Apple Virtualization.framework · Хост: \(state.vmReadiness.hostCPUCount) CPU / \(state.vmReadiness.hostMemoryGB) ГБ RAM")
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
                                        Text("Установить Ubuntu ARM64")
                                    }
                                }
                                .buttonStyle(.glassProminent)
                                .disabled(state.vmState.isBusy || state.vmReadiness.qemuImgPath == nil)
                            } else {
                                Button("Переустановить VM") {
                                    Task { await state.reinstallAgentVM() }
                                }
                                .buttonStyle(.glass)
                                .disabled(state.vmState.isBusy || state.vmState.isRunning)

                                Button("Обновить cloud-init") {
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
                                            Text("Установка GUI...")
                                        }
                                    } else {
                                        Text("Установить GUI")
                                    }
                                }
                                .buttonStyle(.glass)
                                .disabled(state.isInstallingVMDesktop)

                                Button("Пауза (0% CPU)") {
                                    Task { await state.pauseAgentVM() }
                                }
                                .buttonStyle(.glass)

                                Button("Остановить", role: .destructive) {
                                    Task { await state.stopAgentVM() }
                                }
                                .buttonStyle(.glass)
                            } else if state.vmState.isPaused {
                                Button("Разбудить") {
                                    Task { await state.resumeAgentVM() }
                                }
                                .buttonStyle(.glassProminent)

                                Button("Остановить", role: .destructive) {
                                    Task { await state.stopAgentVM() }
                                }
                                .buttonStyle(.glass)
                            } else {
                                Button("Запустить VM") {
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
                        "Процесс запущен без entitlement com.apple.security.virtualization. Соберите и откройте OpenBot.app (./scripts/build-app.sh), а не `swift run`.",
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
                        readinessPill("GUI готов", ok: state.vmGuestStatus.isDesktopReady)
                    } else {
                        readinessPill("Rosetta Linux", ok: state.vmReadiness.rosettaAvailable)
                    }
                }
            } header: {
                Text("Изолированная Linux VM для агента")
            } footer: {
                if !state.vmReadiness.bootableOSImagePresent && !state.vmReadiness.kernelPresent {
                    if state.vmReadiness.qemuImgPath == nil {
                        Text("Для установки Ubuntu 24.04 ARM64 нужен qemu-img. Установите его в терминале: brew install qemu, затем нажмите «Установить Ubuntu ARM64».")
                    } else {
                        Text("Нажмите «Установить Ubuntu ARM64» — OpenBot автоматически скачает официальный Ubuntu 24.04 LTS ARM64 (~600 МБ), сконвертирует в загрузочный UEFI-диск и соберёт cloud-init ISO (cidata.iso) с vsock-агентом.")
                    }
                }
            }

            // MARK: - Human Takeover (Перехват управления в любой момент)
            Section {
                HStack(spacing: 12) {
                    Image(systemName: state.vmControlMode.isHumanInControl ? "hand.raised.fill" : "cpu")
                        .font(.title3)
                        .foregroundStyle(state.vmControlMode.isHumanInControl ? .orange : .green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.vmControlMode.label)
                            .font(.subheadline.weight(.semibold))
                        Text("При перехвате агент мгновенно ставится на паузу, а вы получаете прямой экран Linux VM с клавиатурой, мышью и общим буфером обмена (SPICE) — можно спокойно залогиниться в свой аккаунт или пройти 2FA.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    if state.vmControlMode.isHumanInControl {
                        Button("Открыть экран VM") {
                            forceShowRawScreen = false
                            if state.vmState.isPaused {
                                Task { await state.resumeAgentVM() }
                            } else if state.vmState.isRunning && !state.vmGuestStatus.isDesktopReady {
                                state.startVMReadinessMonitor()
                            }
                            state.isVMTakeoverSheetPresented = true
                        }
                        .buttonStyle(.glass)

                        Button("Вернуть агенту") {
                            state.releaseVMControlToAgent()
                        }
                        .buttonStyle(.glassProminent)
                    } else {
                        Button("Перехватить управление") {
                            forceShowRawScreen = false
                            state.takeOverVMControl(reason: "Вход в аккаунт / ручные действия")
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            } header: {
                Text("Перехват управления (Human Takeover)")
            }

            // MARK: - Compute & Storage
            Section("Ресурсы и сеть") {
                Toggle("Включить плагин Linux VM", isOn: $bindable.config.agentVMPlugin.enabled)
                    .onChange(of: state.config.agentVMPlugin.enabled) { _, _ in state.saveConfig() }

                TextField("Имя VM", text: $bindable.config.agentVMPlugin.vmName)
                    .textFieldStyle(.roundedBorder)

                Stepper("vCPU: \(state.config.agentVMPlugin.cpuCount) ядер", value: $bindable.config.agentVMPlugin.cpuCount, in: 1...max(2, state.vmReadiness.hostCPUCount))
                Stepper("Оперативная память: \(state.config.agentVMPlugin.memoryGB) ГБ", value: $bindable.config.agentVMPlugin.memoryGB, in: 2...max(4, state.vmReadiness.hostMemoryGB / 2))
                Stepper("Размер диска rootfs.img: \(state.config.agentVMPlugin.diskSizeGB) ГБ (sparse)", value: $bindable.config.agentVMPlugin.diskSizeGB, in: 8...128, step: 4)

                Toggle("Умный автосон при простое (0% CPU · мгновенное пробуждение)", isOn: $bindable.config.agentVMPlugin.smartAutoPauseEnabled)
                    .onChange(of: state.config.agentVMPlugin.smartAutoPauseEnabled) { _, _ in state.saveConfig() }

                if state.config.agentVMPlugin.smartAutoPauseEnabled {
                    Stepper(
                        "Засыпать через: \(state.config.agentVMPlugin.idlePauseMinutes) мин бездействия",
                        value: $bindable.config.agentVMPlugin.idlePauseMinutes,
                        in: 1...30
                    )
                }

                Picker("Сетевой режим", selection: $bindable.config.agentVMPlugin.networkMode) {
                    ForEach(AgentVMNetworkMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                HStack {
                    TextField("Общий /workspace (VirtioFS)", text: $bindable.config.agentVMPlugin.sharedWorkspacePath)
                        .textFieldStyle(.roundedBorder)
                    Button("Открыть") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.sharedWorkspacePath))
                    }
                }

                HStack {
                    TextField("Хранилище образов VM", text: $bindable.config.agentVMPlugin.vmStoragePath)
                        .textFieldStyle(.roundedBorder)
                    Button("Открыть") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: state.config.agentVMPlugin.vmStoragePath))
                    }
                }
            }

            // MARK: - Agent Capabilities Inside VM
            Section {
                Toggle("Выполнение shell-команд через vsock-агент (порт \(AgentVMPlugin.vsockAgentPort))", isOn: $bindable.config.agentVMPlugin.capabilities.allowShellExecution)
                Toggle("Python 3 + uv (быстрый запуск скриптов и инструментов)", isOn: $bindable.config.agentVMPlugin.capabilities.installPythonAndUV)
                Toggle("Node.js 22 LTS + npm", isOn: $bindable.config.agentVMPlugin.capabilities.installNodeAndNPM)
                Toggle("Git + ripgrep + fd + tree (работа с кодом и репозиториями)", isOn: $bindable.config.agentVMPlugin.capabilities.installGitAndRipgrep)
                Toggle("Playwright + headless Chromium (веб-автоматизация и парсинг)", isOn: $bindable.config.agentVMPlugin.capabilities.installBrowserAutomation)
                Toggle("FFmpeg + ImageMagick + Poppler (аудио, видео, PDF)", isOn: $bindable.config.agentVMPlugin.capabilities.installFFmpegAndMediaTools)
                Toggle("Интерактивный рабочий стол (экран 1440×900, клавиатура, мышь, SPICE-буфер обмена для перехвата)", isOn: $bindable.config.agentVMPlugin.capabilities.enableInteractiveDesktopTakeover)
                Toggle("Проброс Obsidian Vault в /vault (строго Read-Only)", isOn: $bindable.config.agentVMPlugin.capabilities.mountObsidianVaultReadOnly)
                Toggle("Rosetta 2 для запуска x86_64 бинарников в ARM64 Linux", isOn: $bindable.config.agentVMPlugin.capabilities.enableRosettaX86Translation)
                Toggle("Проверять команды внутри VM через Command Risk Guard", isOn: $bindable.config.agentVMPlugin.enforceRiskGuardInsideVM)
            } header: {
                Text("Функционал агента внутри VM")
            } footer: {
                Text("При подготовке VM генерируется openbot-vm-bootstrap.sh, который автоматически ставит выбранный стек инструментов, монтирует /workspace и поднимает vsock exec-демон.")
            }

            // MARK: - Live Command Execution in VM
            Section("Выполнение команды в VM (vsock + Risk Guard)") {
                HStack {
                    TextField("Команда для Linux VM", text: $bindable.vmCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    Button("Выполнить") {
                        Task { await state.runCommandInAgentVM() }
                    }
                    .buttonStyle(.glass)
                    .disabled(state.vmCommandInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let result = state.latestVMCommandResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(
                                result.executed ? "Exit code: \(result.exitCode)" : "Не выполнено",
                                systemImage: result.executed && result.exitCode == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(result.executed && result.exitCode == 0 ? .green : .orange)
                            Spacer()
                            if let risk = result.riskAssessment {
                                Text("Риск: \(risk.level.displayName)")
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
                    Label("Перехват управления Linux VM · Агент на паузе", systemImage: "hand.raised.fill")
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
                                    Text("Установка XFCE + Firefox...")
                                }
                            } else {
                                Text("Установить рабочий стол (GUI)")
                            }
                        }
                        .buttonStyle(.glass)
                        .disabled(state.isInstallingVMDesktop)
                    }
                    Button("Вернуть управление агенту") {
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
                    Text("Прошло времени:")
                        .font(.caption)
                    Text(startedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
            }

            Text("Экран откроется автоматически сразу после того, как загрузится графический рабочий стол XFCE4 и браузер.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            Button("Показать экран до завершения загрузки") {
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
            Text("VM сейчас работает в консольном режиме (без GUI)")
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
                            Text("Установка XFCE4 + Firefox...")
                        }
                    } else {
                        Text("Установить рабочий стол (XFCE4 + Firefox)")
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.isInstallingVMDesktop)

                Button("Открыть консольный экран") {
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
            Text("Не удалось автоматически запустить графический экран")
                .font(.title3.weight(.semibold))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            HStack(spacing: 12) {
                Button("Повторить установку GUI") {
                    Task { await state.installVMDesktop() }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.isInstallingVMDesktop)

                Button("Открыть экран принудительно") {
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
            Text("Linux VM сейчас не запущена")
                .font(.title3.weight(.semibold))
            Text("Управление уже перехвачено (агент на паузе). Запустите VM — как только система загрузит графический рабочий стол XFCE4 и браузер, экран откроется автоматически.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            if state.vmReadiness.readyToBoot {
                Button("Запустить VM и открыть экран") {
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
/// Нативный экран Linux VM на базе Apple `VZVirtualMachineView` с поддержкой клавиатуры, мыши и динамического ресайза.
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
