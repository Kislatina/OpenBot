import Foundation
import Security
#if canImport(Virtualization)
@preconcurrency import Virtualization
#endif

public enum AgentVMControlMode: Equatable, Sendable {
    case agentAutonomous
    case humanTakeover(reason: String, startedAt: Date)

    public var isHumanInControl: Bool {
        if case .humanTakeover = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .agentAutonomous:
            "Агент работает автономно"
        case .humanTakeover(let reason, _):
            "Управление у вас (агент на паузе) · \(reason)"
        }
    }
}

public enum AgentVMState: Equatable, Sendable {
    case notProvisioned
    case downloadingImage(String)
    case stopped
    case starting
    case running(startedAt: Date)
    case paused(since: Date)
    case stopping
    case error(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    /// VM запущена или на аппаратной паузе (может быть мгновенно разбужена).
    public var isActive: Bool {
        isRunning || isPaused
    }

    public var isBusy: Bool {
        switch self {
        case .downloadingImage, .starting, .stopping:
            return true
        default:
            return false
        }
    }

    public var label: String {
        switch self {
        case .notProvisioned: "Не инициализирована"
        case .downloadingImage(let progress): progress
        case .stopped: "Остановлена"
        case .starting: "Запуск Linux VM..."
        case .running: "Запущена (Virtualization.framework · UEFI)"
        case .paused: "На паузе (0% CPU · автосон)"
        case .stopping: "Остановка..."
        case .error(let msg): "Ошибка: \(msg)"
        }
    }
}

public enum AgentVMGuestStatus: Equatable, Sendable {
    case offline
    case bootingSystem(detail: String)
    case installingDesktop(detail: String)
    case startingDesktop(detail: String)
    case desktopReady(browserName: String?, toolsInstalling: Bool)
    case cliOnly(detail: String)
    case error(String)

    public var isDesktopReady: Bool {
        if case .desktopReady = self { return true }
        return false
    }

    public var isBootingOrPreparing: Bool {
        switch self {
        case .bootingSystem, .installingDesktop, .startingDesktop:
            return true
        default:
            return false
        }
    }

    public var isBackgroundToolsInstalling: Bool {
        if case .desktopReady(_, let toolsInstalling) = self {
            return toolsInstalling
        }
        return false
    }

    public var headline: String {
        switch self {
        case .offline:
            return "Linux VM остановлена"
        case .bootingSystem:
            return "Система ещё запускается..."
        case .installingDesktop:
            return "Первичная установка рабочего стола и браузера..."
        case .startingDesktop:
            return "Запуск графического интерфейса..."
        case .desktopReady(let browser, _):
            if let browser, !browser.isEmpty {
                return "Рабочий стол готов (XFCE4 · \(browser.capitalized))"
            }
            return "Рабочий стол готов (XFCE4)"
        case .cliOnly:
            return "VM работает в консольном режиме (без GUI)"
        case .error:
            return "Ошибка запуска графического интерфейса"
        }
    }

    public var detail: String {
        switch self {
        case .offline:
            return "Запустите виртуальную машину, чтобы открыть экран."
        case .bootingSystem(let detail),
             .installingDesktop(let detail),
             .startingDesktop(let detail),
             .cliOnly(let detail),
             .error(let detail):
            return detail
        case .desktopReady(_, let toolsInstalling):
            return toolsInstalling
                ? "Рабочий стол XFCE4 и браузер готовы. Дополнительные CLI-инструменты доустанавливаются в фоне."
                : "Графический рабочий стол XFCE4 и браузер полностью готовы к работе."
        }
    }
}

public struct AgentVMHostReadiness: Equatable, Sendable {
    public let virtualizationSupported: Bool
    public let entitlementPresent: Bool
    public let hostCPUCount: Int
    public let hostMemoryGB: Int
    public let rosettaAvailable: Bool
    public let qemuImgPath: String?
    public let storagePrepared: Bool
    public let kernelPresent: Bool
    public let initrdPresent: Bool
    public let rootDiskPresent: Bool
    public let bootableOSImagePresent: Bool
    public let cloudInitISOPresent: Bool
    public let workspacePresent: Bool

    /// VM готова к запуску, если есть Virtualization + entitlement + (загрузочный UEFI-диск ИЛИ кастомное ядро vmlinuz + rootfs.img).
    public var readyToBoot: Bool {
        virtualizationSupported
            && entitlementPresent
            && (bootableOSImagePresent || (kernelPresent && rootDiskPresent))
    }

    public init(
        virtualizationSupported: Bool,
        entitlementPresent: Bool = true,
        hostCPUCount: Int,
        hostMemoryGB: Int,
        rosettaAvailable: Bool,
        qemuImgPath: String? = nil,
        storagePrepared: Bool,
        kernelPresent: Bool,
        initrdPresent: Bool,
        rootDiskPresent: Bool,
        bootableOSImagePresent: Bool = false,
        cloudInitISOPresent: Bool = false,
        workspacePresent: Bool
    ) {
        self.virtualizationSupported = virtualizationSupported
        self.entitlementPresent = entitlementPresent
        self.hostCPUCount = hostCPUCount
        self.hostMemoryGB = hostMemoryGB
        self.rosettaAvailable = rosettaAvailable
        self.qemuImgPath = qemuImgPath
        self.storagePrepared = storagePrepared
        self.kernelPresent = kernelPresent
        self.initrdPresent = initrdPresent
        self.rootDiskPresent = rootDiskPresent
        self.bootableOSImagePresent = bootableOSImagePresent
        self.cloudInitISOPresent = cloudInitISOPresent
        self.workspacePresent = workspacePresent
    }
}

public struct AgentVMPreparedArtifacts: Equatable, Sendable {
    public let storageDirectory: URL
    public let workspaceDirectory: URL
    public let rootDiskURL: URL
    public let bootstrapScriptURL: URL
    public let guestAgentScriptURL: URL
    public let cloudInitMetaURL: URL
    public let cloudInitISOURL: URL?
}

public struct AgentVMCommandResult: Equatable, Sendable {
    public let command: String
    public let executed: Bool
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let riskAssessment: CommandRiskAssessment?

    public init(
        command: String,
        executed: Bool,
        exitCode: Int32,
        stdout: String,
        stderr: String,
        riskAssessment: CommandRiskAssessment? = nil
    ) {
        self.command = command
        self.executed = executed
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.riskAssessment = riskAssessment
    }
}

public enum AgentVMError: Error, LocalizedError, Sendable {
    case virtualizationUnavailable
    case missingEntitlement
    case missingBootArtifacts(String)
    case configurationInvalid(String)
    case vmNotRunning
    case alreadyRunning
    case imageDownloadFailed(String)
    case runtimeFailure(String)

    public var errorDescription: String? {
        switch self {
        case .virtualizationUnavailable:
            return "Apple Virtualization.framework недоступен на этой системе."
        case .missingEntitlement:
            return "У процесса отсутствует entitlement `com.apple.security.virtualization`. Запустите приложение через собранный `OpenBot.app` (scripts/build-app.sh), а не напрямую через `swift run`."
        case .missingBootArtifacts(let details):
            return "Не хватает файлов Linux-образа для запуска VM: \(details)"
        case .configurationInvalid(let reason):
            return "Некорректная конфигурация VM: \(reason)"
        case .vmNotRunning:
            return "Linux VM не запущена. Сначала запустите VM."
        case .alreadyRunning:
            return "Linux VM уже запущена."
        case .imageDownloadFailed(let reason):
            return "Не удалось скачать или подготовить образ Linux: \(reason)"
        case .runtimeFailure(let msg):
            return "Ошибка виртуальной машины: \(msg)"
        }
    }
}

#if canImport(Virtualization)
private final class SendableVsockConnection: @unchecked Sendable {
    let connection: VZVirtioSocketConnection
    init(_ connection: VZVirtioSocketConnection) {
        self.connection = connection
    }
}

private final class VMDelegateBridge: NSObject, VZVirtualMachineDelegate {
    var onGuestStop: (() -> Void)?
    var onStopWithError: ((Error) -> Void)?

    func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        onGuestStop?()
    }

    func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        onStopWithError?(error)
    }
}
#endif

/// Плагин изолированной Linux VM для агента на базе нативного Apple Virtualization.framework (UEFI + Cloud-Init).
/// Загружает официальный образ Ubuntu 24.04 LTS ARM64 через `VZEFIBootLoader`, автоматически применяет
/// cloud-init (`cidata.iso`), монтирует VirtioFS `/workspace` и запускает `openbot-vm-agent.py` на `AF_VSOCK`.
public final class AgentVMPlugin: @unchecked Sendable {
    public static let vsockAgentPort: UInt32 = 5123
    public static let defaultUbuntuARM64ImageURL = "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-arm64.img"

    #if canImport(Virtualization)
    private var virtualMachine: VZVirtualMachine?
    private var vmDelegate: VMDelegateBridge?
    private var serialReadPipe: Pipe?
    private var serialWritePipe: Pipe?
    #endif

    private let logLock = NSLock()
    private var serialLogBuffer: String = ""
    private var controlMode: AgentVMControlMode = .agentAutonomous
    private var lastActivityDate: Date = Date()

    /// Колбэк живого вывода serial console (вызывается на произвольном потоке).
    public var onSerialLogUpdate: (@Sendable (String) -> Void)?
    /// Колбэк асинхронной остановки VM (guestDidStop / didStopWithError).
    public var onVMStopped: (@Sendable (String?) -> Void)?
    /// Колбэк смены состояния питания (например, при автопробуждении из паузы).
    public var onVMResumed: (@Sendable () -> Void)?

    public init() {}

    public func recordActivity() {
        logLock.lock()
        lastActivityDate = Date()
        logLock.unlock()
    }

    public func idleSeconds(now: Date = Date()) -> TimeInterval {
        logLock.lock()
        let last = lastActivityDate
        logLock.unlock()
        return max(0, now.timeIntervalSince(last))
    }

    // MARK: - Interactive Human Takeover

    public func currentControlMode() -> AgentVMControlMode {
        logLock.lock()
        defer { logLock.unlock() }
        return controlMode
    }

    @discardableResult
    public func takeOverControl(reason: String = "Ручной вход / настройка") -> AgentVMControlMode {
        let next = AgentVMControlMode.humanTakeover(reason: reason, startedAt: Date())
        logLock.lock()
        controlMode = next
        logLock.unlock()
        appendSerialLog("[OpenBot VM] Перехват управления пользователем: \(reason). Агент на паузе.\n")
        return next
    }

    @discardableResult
    public func releaseControlBackToAgent() -> AgentVMControlMode {
        logLock.lock()
        controlMode = .agentAutonomous
        logLock.unlock()
        appendSerialLog("[OpenBot VM] Управление возвращено агенту.\n")
        return .agentAutonomous
    }

    #if canImport(Virtualization)
    /// Нативный объект `VZVirtualMachine` (инициализируется на главной очереди для совместимости с `VZVirtualMachineView`).
    public var liveVirtualMachine: VZVirtualMachine? {
        virtualMachine
    }
    #endif

    // MARK: - Paths

    public func kernelURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("vmlinuz")
    }

    public func initrdURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("initrd.img")
    }

    public func rootDiskURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("rootfs.img")
    }

    public func efiVariableStoreURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("efi-vars.fd")
    }

    public func machineIdentifierURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("machine-id.bin")
    }

    public func networkMACAddressURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("mac-address.txt")
    }

    public func cloudInitISOURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("cidata.iso")
    }

    public func bootstrapScriptURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("openbot-vm-bootstrap.sh")
    }

    public func guestAgentScriptURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("openbot-vm-agent.py")
    }

    public func cloudInitURL(in config: AgentVMPluginConfig) -> URL {
        URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("user-data.yaml")
    }

    // MARK: - Host Readiness Inspection

    /// Проверяет, имеет ли текущий процесс entitlement `com.apple.security.virtualization`.
    public func hasVirtualizationEntitlement() -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        guard let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.virtualization" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }

    /// Проверяет, содержит ли `rootfs.img` реальную таблицу разделов (MBR `0x55AA` или GPT `EFI PART`),
    /// а не пустой файл из нулей.
    public func isBootableDiskImage(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 1024), header.count >= 520 else {
            return false
        }
        let hasMBRSignature = header[510] == 0x55 && header[511] == 0xAA
        let gptMagic = Data("EFI PART".utf8)
        let hasGPTHeader = header[512..<520] == gptMagic
        return hasMBRSignature || hasGPTHeader
    }

    public func inspectReadiness(config: AgentVMPluginConfig) -> AgentVMHostReadiness {
        let fm = FileManager.default
        let hostCPUs = ProcessInfo.processInfo.processorCount
        let hostRAMGB = max(1, Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)))

        var vzSupported = false
        var rosettaReady = false
        #if canImport(Virtualization)
        vzSupported = true
        #if arch(arm64)
        let availability = VZLinuxRosettaDirectoryShare.availability
        rosettaReady = (availability == .installed)
        #endif
        #endif

        let diskURL = rootDiskURL(in: config)
        let rootExists = fm.fileExists(atPath: diskURL.path)
        let bootableOS = rootExists && isBootableDiskImage(at: diskURL)

        return AgentVMHostReadiness(
            virtualizationSupported: vzSupported,
            entitlementPresent: hasVirtualizationEntitlement(),
            hostCPUCount: hostCPUs,
            hostMemoryGB: hostRAMGB,
            rosettaAvailable: rosettaReady,
            qemuImgPath: findQemuImgPath(),
            storagePrepared: fm.fileExists(atPath: bootstrapScriptURL(in: config).path),
            kernelPresent: fm.fileExists(atPath: kernelURL(in: config).path),
            initrdPresent: fm.fileExists(atPath: initrdURL(in: config).path),
            rootDiskPresent: rootExists,
            bootableOSImagePresent: bootableOS,
            cloudInitISOPresent: fm.fileExists(atPath: cloudInitISOURL(in: config).path),
            workspacePresent: fm.fileExists(atPath: config.sharedWorkspacePath)
        )
    }

    // MARK: - Storage, Cloud-Init ISO & Official Ubuntu ARM64 Image Download

    /// Создаёт директории VM, общий workspace, скрипты оснащения и NoCloud ISO (`cidata.iso`) для cloud-init.
    /// Если `rootfs.img` ещё не существует, создаёт sparse-заготовку (при скачивании Ubuntu она будет заменена реальным образом).
    public func prepareStorageAndScripts(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil
    ) throws -> AgentVMPreparedArtifacts {
        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        let workspaceDir = URL(fileURLWithPath: config.sharedWorkspacePath, isDirectory: true)

        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        // Создаём sparse raw disk image только если диска ещё нет
        let diskURL = rootDiskURL(in: config)
        if !fm.fileExists(atPath: diskURL.path) {
            fm.createFile(atPath: diskURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: diskURL)
            defer { try? handle.close() }
            let targetBytes = UInt64(max(4, config.diskSizeGB)) * 1024 * 1024 * 1024
            try handle.truncate(atOffset: targetBytes)
        }

        // Генерируем скрипт оснащения Linux-системы для агента
        let bootstrapURL = bootstrapScriptURL(in: config)
        let bootstrapContent = generateBootstrapScript(config: config)
        try bootstrapContent.write(to: bootstrapURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bootstrapURL.path)

        // Генерируем легковесный vsock exec-демон внутри VM
        let guestAgentURL = guestAgentScriptURL(in: config)
        let guestAgentContent = generateGuestAgentPythonScript()
        try guestAgentContent.write(to: guestAgentURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: guestAgentURL.path)

        // Генерируем полноценный cloud-init user-data со встроенным vsock-агентом и systemd unit
        let cloudInit = cloudInitURL(in: config)
        let cloudInitContent = generateCloudInitUserData(config: config, hasVault: obsidianVaultPath != nil)
        try cloudInitContent.write(to: cloudInit, atomically: true, encoding: .utf8)

        // Собираем NoCloud seed ISO (cidata.iso) с помощью системного hdiutil
        let isoURL = try? buildCloudInitSeedISO(config: config, userData: cloudInitContent)

        // Создаём README в общем workspace
        let workspaceReadme = workspaceDir.appendingPathComponent("README_OPENBOT_VM.md")
        if !fm.fileExists(atPath: workspaceReadme.path) {
            let readmeText = """
            # OpenBot Agent Workspace

            Эта папка проброшена внутрь Linux VM агента по пути `/workspace` через Apple VirtioFS.
            Все файлы, которые агент создаёт в `/workspace`, мгновенно доступны здесь на macOS.
            """
            try readmeText.write(to: workspaceReadme, atomically: true, encoding: .utf8)
        }

        return AgentVMPreparedArtifacts(
            storageDirectory: storageDir,
            workspaceDirectory: workspaceDir,
            rootDiskURL: diskURL,
            bootstrapScriptURL: bootstrapURL,
            guestAgentScriptURL: guestAgentURL,
            cloudInitMetaURL: cloudInit,
            cloudInitISOURL: isoURL
        )
    }

    /// Скачивает официальный Ubuntu 24.04 LTS ARM64 Cloud Image, конвертирует в raw `rootfs.img`,
    /// расширяет до `config.diskSizeGB` и собирает `cidata.iso` для автоматической настройки при первом старте.
    public func downloadAndProvisionLinuxImage(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil,
        imageURL: String = AgentVMPlugin.defaultUbuntuARM64ImageURL,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> AgentVMPreparedArtifacts {
        guard let qemuImg = findQemuImgPath() else {
            throw AgentVMError.imageDownloadFailed("Не найден `qemu-img` для конвертации облачного образа Ubuntu в raw-диск. Установите: `brew install qemu`.")
        }

        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)

        let qcowURL = storageDir.appendingPathComponent("ubuntu-24.04-arm64.qcow2")
        let partURL = storageDir.appendingPathComponent("ubuntu-24.04-arm64.qcow2.part")
        let rawDiskURL = rootDiskURL(in: config)
        let tempRawURL = storageDir.appendingPathComponent("rootfs.img.new")

        // 1. Скачиваем официальный Ubuntu ARM64 cloud image (с поддержкой докачки -C -)
        onProgress?("Скачивание Ubuntu 24.04 LTS ARM64 (~600 МБ)...")
        appendSerialLog("[OpenBot VM] Скачивание \(imageURL)...\n")

        let downloadExit = try await runCommandStreaming(
            executable: "/usr/bin/curl",
            arguments: ["-fL", "--retry", "3", "-C", "-", "--connect-timeout", "20", "-o", partURL.path, imageURL]
        ) { chunk in
            if let pct = Self.extractLastPercentage(from: chunk) {
                onProgress?("Скачивание Ubuntu 24.04 ARM64: \(pct)")
            }
        }
        guard downloadExit == 0 else {
            throw AgentVMError.imageDownloadFailed("Ошибка curl (код \(downloadExit)). Проверьте подключение к интернету.")
        }

        try? fm.removeItem(at: qcowURL)
        try fm.moveItem(at: partURL, to: qcowURL)

        // 2. Конвертируем qcow2 -> raw
        onProgress?("Конвертация образа в raw-диск (qemu-img)...")
        appendSerialLog("[OpenBot VM] Конвертация qcow2 -> raw...\n")
        try? fm.removeItem(at: tempRawURL)
        let convertExit = try await runCommandStreaming(
            executable: qemuImg,
            arguments: ["convert", "-f", "qcow2", "-O", "raw", qcowURL.path, tempRawURL.path],
            onOutput: nil
        )
        guard convertExit == 0 else {
            throw AgentVMError.imageDownloadFailed("Ошибка конвертации qemu-img (код \(convertExit)).")
        }

        // 3. Расширяем диск до нужного размера (cloud-init автоматически расширит ext4 при первом запуске)
        let targetGB = max(8, config.diskSizeGB)
        onProgress?("Расширение диска до \(targetGB) ГБ...")
        let resizeExit = try await runCommandStreaming(
            executable: qemuImg,
            arguments: ["resize", "-f", "raw", tempRawURL.path, "\(targetGB)G"],
            onOutput: nil
        )
        guard resizeExit == 0 else {
            throw AgentVMError.imageDownloadFailed("Ошибка изменения размера диска (код \(resizeExit)).")
        }

        // Заменяем старый (пустой) rootfs.img и сбрасываем EFI vars для чистой загрузки
        try? fm.removeItem(at: rawDiskURL)
        try fm.moveItem(at: tempRawURL, to: rawDiskURL)
        try? fm.removeItem(at: qcowURL)
        try? fm.removeItem(at: efiVariableStoreURL(in: config))

        // 4. Генерируем скрипты и cloud-init NoCloud ISO (cidata.iso)
        onProgress?("Генерация cloud-init (cidata.iso) и скриптов агента...")
        let artifacts = try prepareStorageAndScripts(config: config, obsidianVaultPath: obsidianVaultPath)
        appendSerialLog("[OpenBot VM] Образ Ubuntu 24.04 LTS ARM64 готов к запуску (\(targetGB) ГБ).\n")
        return artifacts
    }

    private func buildCloudInitSeedISO(config: AgentVMPluginConfig, userData: String) throws -> URL {
        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        let seedDir = storageDir.appendingPathComponent(".cidata-seed", isDirectory: true)
        let isoURL = cloudInitISOURL(in: config)

        try? fm.removeItem(at: seedDir)
        try fm.createDirectory(at: seedDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: seedDir) }

        let safeHostname = config.vmName
            .lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let hostname = safeHostname.isEmpty ? "openbot-vm" : safeHostname
        let instanceID = "openbot-\(hostname)-\(Int(Date().timeIntervalSince1970))"

        let metaData = """
        instance-id: \(instanceID)
        local-hostname: \(hostname)
        """
        try metaData.write(to: seedDir.appendingPathComponent("meta-data"), atomically: true, encoding: .utf8)
        try userData.write(to: seedDir.appendingPathComponent("user-data"), atomically: true, encoding: .utf8)

        try? fm.removeItem(at: isoURL)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        proc.arguments = [
            "makehybrid",
            "-iso",
            "-joliet",
            "-default-volume-name", "cidata",
            "-o", isoURL.path,
            seedDir.path
        ]
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0, fm.fileExists(atPath: isoURL.path) else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw AgentVMError.runtimeFailure("Не удалось создать cidata.iso: \(errText)")
        }
        return isoURL
    }

    /// Генерирует легковесный установщик оконного рабочего стола (XFCE4 минимальный + LightDM автологин + Firefox ARM64 .deb + GUI-инструменты агента).
    /// Автоматически настраивает Xorg для Apple Virtualization.framework (modesetting без glamor с автооткатом на fbdev),
    /// переключает активный VT и проверяет реальный запуск Xorg + xfce4-session.
    public func generateDesktopSetupScript() -> String {
        """
        #!/usr/bin/env bash
        set -euo pipefail
        export DEBIAN_FRONTEND=noninteractive
        APT_OPTS="-o Acquire::ForceIPv4=true -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

        set_status() {
          mkdir -p /var/lib
          printf '%s|%s\\n' "$1" "$2" > /var/lib/openbot-boot-status
          echo "[OpenBot GUI] $2"
        }

        ensure_network() {
          # Гарантируем DHCP на любом virtio-интерфейсе (даже если MAC-адрес менялся)
          if [ ! -f /etc/netplan/99-openbot-dhcp.yaml ]; then
            mkdir -p /etc/netplan
            cat > /etc/netplan/99-openbot-dhcp.yaml <<'EOF'
        network:
          version: 2
          renderer: networkd
          ethernets:
            openbot-any:
              match:
                name: "e*"
              dhcp4: true
              optional: true
        EOF
            chmod 600 /etc/netplan/99-openbot-dhcp.yaml
            netplan apply 2>/dev/null || true
          elif ! ip route show default | grep -q default; then
            netplan apply 2>/dev/null || true
          fi

          for _ in $(seq 1 30); do
            if ip route show default | grep -q default && getent hosts ports.ubuntu.com >/dev/null 2>&1; then
              return 0
            fi
            sleep 1
          done
          return 0
        }

        write_xorg_modesetting() {
          mkdir -p /etc/X11/xorg.conf.d
          rm -f /etc/X11/xorg.conf.d/10-openbot-fbdev.conf
          cat > /etc/X11/xorg.conf.d/10-openbot-display.conf <<'EOF'
        Section "Device"
            Identifier "OpenBot Display"
            Driver "modesetting"
            Option "kmsdev" "/dev/dri/card0"
            Option "AccelMethod" "none"
            Option "SWcursor" "true"
        EndSection
        EOF
        }

        write_xorg_fbdev() {
          mkdir -p /etc/X11/xorg.conf.d
          rm -f /etc/X11/xorg.conf.d/10-openbot-display.conf
          cat > /etc/X11/xorg.conf.d/10-openbot-fbdev.conf <<'EOF'
        Section "Device"
            Identifier "OpenBot VirtioFB"
            Driver "fbdev"
            Option "fbdev" "/dev/fb0"
        EndSection
        EOF
        }

        start_and_verify_gui() {
          systemctl disable --now getty@tty1.service 2>/dev/null || true
          systemctl restart lightdm || systemctl start lightdm || true
          for _ in $(seq 1 25); do
            if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1 || pgrep -x xfdesktop >/dev/null 2>&1); then
              VT=$(ps -eo args | grep -E 'Xorg.*vt[0-9]+' | grep -oE 'vt[0-9]+' | head -n1 | tr -dc '0-9' || true)
              if [ -n "$VT" ] && command -v chvt >/dev/null 2>&1; then
                chvt "$VT" 2>/dev/null || true
              fi
              return 0
            fi
            sleep 1
          done
          return 1
        }

        systemctl stop unattended-upgrades 2>/dev/null || true

        wait_apt_lock() {
          for _ in $(seq 1 60); do
            if ! pgrep -x apt-get >/dev/null 2>&1 && ! pgrep -x dpkg >/dev/null 2>&1; then
              return 0
            fi
            sleep 2
          done
        }

        set_status "installing_desktop" "Проверка сети и обновление пакетов (APT)..."
        ensure_network
        wait_apt_lock
        apt-get $APT_OPTS update -y

        set_status "installing_desktop" "Установка Xorg, LightDM, XFCE4 и SPICE..."
        echo "lightdm shared/default-x-display-manager select lightdm" | debconf-set-selections || true
        apt-get $APT_OPTS install -y --no-install-recommends \\
          xorg xserver-xorg-core xserver-xorg-legacy xserver-xorg-video-fbdev xserver-xorg-input-libinput \\
          xinit x11-xserver-utils libgl1-mesa-dri dbus-x11 dbus-user-session kbd \\
          lightdm lightdm-gtk-greeter \\
          xfce4-session xfwm4 xfce4-panel xfdesktop4 xfce4-terminal thunar \\
          xfce4-settings exo-utils libglib2.0-bin \\
          adwaita-icon-theme fonts-dejavu-core fonts-noto-color-emoji \\
          spice-vdagent xclip xdotool scrot wmctrl ca-certificates curl gpg
        apt-get $APT_OPTS install -y --no-install-recommends policykit-1-gnome || true

        # Гарантируем выбор LightDM как display manager по умолчанию
        echo "/usr/sbin/lightdm" > /etc/X11/default-display-manager
        if [ -f /usr/lib/systemd/system/lightdm.service ]; then
          ln -sf /usr/lib/systemd/system/lightdm.service /etc/systemd/system/display-manager.service
        elif [ -f /lib/systemd/system/lightdm.service ]; then
          ln -sf /lib/systemd/system/lightdm.service /etc/systemd/system/display-manager.service
        fi

        # Настраиваем Xorg для Apple Virtualization.framework (simpledrm/virtio-gpu без glamor или fbdev)
        if [ -e /dev/dri/card0 ]; then
          write_xorg_modesetting
        else
          write_xorg_fbdev
        fi

        # Нативный Firefox .deb из официального APT-репозитория Mozilla (без snapd), с резервным Falkon/Epiphany
        set_status "installing_desktop" "Установка браузера Firefox ARM64..."
        if ! command -v firefox >/dev/null 2>&1; then
          install -d -m 0755 /etc/apt/keyrings
          if curl -fsSL --retry 3 --connect-timeout 15 https://packages.mozilla.org/apt/repo-signing-key.gpg -o /etc/apt/keyrings/packages.mozilla.org.asc; then
            echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" > /etc/apt/sources.list.d/mozilla.list
            printf 'Package: *\\nPin: origin packages.mozilla.org\\nPin-Priority: 1000\\n' > /etc/apt/preferences.d/mozilla
            apt-get $APT_OPTS update -y || true
            apt-get $APT_OPTS install -y --no-install-recommends firefox || true
          fi
        fi
        if ! command -v firefox >/dev/null 2>&1 && ! command -v falkon >/dev/null 2>&1 && ! command -v epiphany-browser >/dev/null 2>&1; then
          set_status "installing_desktop" "Установка резервного браузера (Falkon)..."
          apt-get $APT_OPTS install -y --no-install-recommends falkon || apt-get $APT_OPTS install -y --no-install-recommends epiphany-browser || true
        fi

        BROWSER_BIN="firefox"
        if command -v firefox >/dev/null 2>&1; then
          BROWSER_BIN="firefox"
        elif command -v falkon >/dev/null 2>&1; then
          BROWSER_BIN="falkon"
        elif command -v epiphany-browser >/dev/null 2>&1; then
          BROWSER_BIN="epiphany-browser"
        fi

        # Автоматический вход пользователя openbot (без экрана ввода пароля)
        set_status "starting_desktop" "Настройка автовхода LightDM и сессии XFCE4..."
        id -u openbot >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo openbot
        groupadd -f autologin || true
        usermod -aG autologin,video,render,input openbot 2>/dev/null || true
        mkdir -p /etc/lightdm/lightdm.conf.d
        cat > /etc/lightdm/lightdm.conf.d/50-openbot-autologin.conf <<'EOF'
        [Seat:*]
        autologin-user=openbot
        autologin-user-timeout=0
        autologin-session=xfce
        user-session=xfce
        greeter-session=lightdm-gtk-greeter
        EOF

        cat > /home/openbot/.dmrc <<'EOF'
        [Desktop]
        Session=xfce
        EOF

        # Отключаем композитор и настраиваем браузер по умолчанию
        mkdir -p /home/openbot/.config/xfce4/xfconf/xfce-perchannel-xml /home/openbot/Desktop
        cat > /home/openbot/.config/xfce4/helpers.rc <<EOF
        WebBrowser=${BROWSER_BIN}
        TerminalEmulator=xfce4-terminal
        FileManager=thunar
        EOF

        cat > /home/openbot/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml <<'EOF'
        <?xml version="1.0" encoding="UTF-8"?>
        <channel name="xfwm4" version="1.0">
          <property name="general" type="empty">
            <property name="use_compositing" type="bool" value="false"/>
            <property name="theme" type="string" value="Default"/>
          </property>
        </channel>
        EOF

        # Ярлыки на рабочем столе: Browser, Terminal и OpenBot Workspace (/workspace)
        cat > /home/openbot/Desktop/Browser.desktop <<EOF
        [Desktop Entry]
        Type=Application
        Name=Browser (${BROWSER_BIN})
        Exec=${BROWSER_BIN}
        Icon=web-browser
        Terminal=false
        EOF

        cat > /home/openbot/Desktop/Terminal.desktop <<'EOF'
        [Desktop Entry]
        Type=Application
        Name=Terminal
        Exec=xfce4-terminal --working-directory=/workspace
        Icon=utilities-terminal
        Terminal=false
        EOF

        cat > /home/openbot/Desktop/Workspace.desktop <<'EOF'
        [Desktop Entry]
        Type=Application
        Name=OpenBot Workspace
        Exec=thunar /workspace
        Icon=folder
        Terminal=false
        EOF

        chmod +x /home/openbot/Desktop/*.desktop
        chown -R openbot:openbot /home/openbot/.config /home/openbot/Desktop /home/openbot/.dmrc
        if command -v gio >/dev/null 2>&1; then
          for f in /home/openbot/Desktop/*.desktop; do
            su - openbot -c "gio set '$f' metadata::trusted true" 2>/dev/null || true
          done
        fi

        systemctl enable spice-vdagent 2>/dev/null || true
        systemctl start spice-vdagent 2>/dev/null || true
        systemctl enable lightdm 2>/dev/null || true
        systemctl set-default graphical.target

        set_status "starting_desktop" "Запуск графического рабочего стола XFCE4..."
        if ! start_and_verify_gui; then
          set_status "starting_desktop" "Переключение драйвера дисплея на fbdev (/dev/fb0)..."
          write_xorg_fbdev
          start_and_verify_gui || true
        fi

        if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1 || pgrep -x xfdesktop >/dev/null 2>&1); then
          touch /var/lib/openbot-gui.done
          set_status "desktop_ready" "Рабочий стол XFCE4 и браузер (${BROWSER_BIN}) готовы!"
        else
          set_status "error" "Xorg/XFCE4 не запустились (см. /var/log/Xorg.0.log и /var/log/lightdm/lightdm.log)"
          tail -n 30 /var/log/Xorg.0.log 2>/dev/null || true
          tail -n 30 /var/log/lightdm/lightdm.log 2>/dev/null || true
          exit 1
        fi
        """
    }

    public func generateBootstrapScript(config: AgentVMPluginConfig) -> String {
        let caps = config.capabilities
        var aptPackages: [String] = [
            "bash", "zsh", "curl", "wget", "ca-certificates",
            "jq", "sqlite3", "tmux", "unzip", "build-essential", "openssh-server"
        ]
        if caps.installGitAndRipgrep {
            aptPackages.append(contentsOf: ["git", "ripgrep", "fd-find", "tree"])
        }
        if caps.installPythonAndUV {
            aptPackages.append(contentsOf: ["python3", "python3-pip", "python3-venv"])
        }
        if caps.installFFmpegAndMediaTools {
            aptPackages.append(contentsOf: ["ffmpeg", "imagemagick", "poppler-utils"])
        }

        var lines: [String] = [
            "#!/usr/bin/env bash",
            "set -euo pipefail",
            "",
            "# OpenBot Agent VM Bootstrap (автогенерируется из настроек AgentVMPluginConfig)",
            "export DEBIAN_FRONTEND=noninteractive",
            "APT_OPTS=\"-o Acquire::ForceIPv4=true -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold\"",
            "",
            "mkdir -p /workspace /vault /opt/openbot /var/lib",
            "mount -t virtiofs workspace /workspace 2>/dev/null || true"
        ]

        if caps.mountObsidianVaultReadOnly {
            lines.append("mount -t virtiofs -o ro vault /vault 2>/dev/null || true")
        }

        lines.append("")
        lines.append("GUI_STAMP=/var/lib/openbot-gui.done")
        lines.append("STAMP_FILE=/var/lib/openbot-bootstrap.done")
        lines.append("")

        if caps.enableInteractiveDesktopTakeover {
            lines.append("# 1. Гарантируем установку и запуск оконного рабочего стола (XFCE4 + LightDM autologin + Firefox)")
            lines.append("if [ ! -f \"$GUI_STAMP\" ]; then")
            lines.append("  bash /opt/openbot/openbot-gui-setup.sh")
            lines.append("else")
            lines.append("  systemctl set-default graphical.target 2>/dev/null || true")
            lines.append("  systemctl disable --now getty@tty1.service 2>/dev/null || true")
            lines.append("  if ! pgrep -x Xorg >/dev/null 2>&1; then")
            lines.append("    printf 'starting_desktop|Запуск LightDM и рабочего стола XFCE4...\\n' > /var/lib/openbot-boot-status")
            lines.append("    systemctl start lightdm || systemctl restart lightdm || true")
            lines.append("  fi")
            lines.append("fi")
            lines.append("")
        }

        lines.append("if [ -f \"$STAMP_FILE\" ]; then echo '[OpenBot VM] Bootstrap уже выполнен.'; exit 0; fi")
        lines.append("")

        lines.append("# 2. Устанавливаем базовые CLI-инструменты агента (в фоне после запуска GUI)")
        lines.append("apt-get $APT_OPTS update -y")
        lines.append("apt-get $APT_OPTS install -y --no-install-recommends \(aptPackages.joined(separator: " "))")

        if caps.installPythonAndUV {
            lines.append("")
            lines.append("# Установка uv для мгновенного запуска Python-инструментов агента")
            lines.append("if ! command -v uv >/dev/null 2>&1; then curl -LsSf https://astral.sh/uv/install.sh | sh || true; fi")
        }

        if caps.installNodeAndNPM {
            lines.append("")
            lines.append("# Установка Node.js LTS + npm")
            lines.append("if ! command -v node >/dev/null 2>&1; then (curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && apt-get $APT_OPTS install -y nodejs) || true; fi")
        }

        if caps.installBrowserAutomation {
            lines.append("")
            lines.append("# Установка Playwright + Chromium для веб-автоматизации агента")
            lines.append("python3 -m pip install --break-system-packages playwright && python3 -m playwright install chromium --with-deps || true")
        }

        lines.append("")
        lines.append("touch \"$STAMP_FILE\"")
        lines.append("echo '[OpenBot VM] Оснащение среды агента завершено.'")
        return lines.joined(separator: "\n") + "\n"
    }

    public func generateGuestAgentPythonScript() -> String {
        """
        #!/usr/bin/env python3
        \"\"\"OpenBot VM Guest Exec Agent (AF_VSOCK port \(Self.vsockAgentPort)) with GUI DISPLAY=:0 & live readiness status.\"\"\"
        import json
        import os
        import shutil
        import socket
        import subprocess
        import sys

        VSOCK_PORT = \(Self.vsockAgentPort)
        VMADDR_CID_ANY = 0xFFFFFFFF

        def is_process_running(name: str) -> bool:
            try:
                res = subprocess.run(["pgrep", "-x", name], capture_output=True, timeout=2)
                return res.returncode == 0
            except Exception:
                return False

        def detect_browser() -> str:
            for candidate in ("firefox", "chromium", "chromium-browser", "falkon", "epiphany-browser"):
                if shutil.which(candidate):
                    return candidate
            return ""

        def handle_status() -> bytes:
            gui_done = os.path.exists("/var/lib/openbot-gui.done")
            bootstrap_done = os.path.exists("/var/lib/openbot-bootstrap.done")
            stage = ""
            detail = ""
            status_file = "/var/lib/openbot-boot-status"
            if os.path.exists(status_file):
                try:
                    raw_status = open(status_file, "r", encoding="utf-8").read().strip()
                    if "|" in raw_status:
                        stage, detail = raw_status.split("|", 1)
                    else:
                        detail = raw_status
                except Exception:
                    pass

            bootstrap_active = False
            try:
                st = subprocess.run(
                    ["systemctl", "is-active", "openbot-vm-bootstrap.service"],
                    capture_output=True,
                    text=True,
                    timeout=2,
                )
                bootstrap_active = st.stdout.strip() in ("activating", "active") and not bootstrap_done
            except Exception:
                pass

            xorg_running = is_process_running("Xorg")
            desktop_running = (
                is_process_running("xfce4-session")
                or is_process_running("xfwm4")
                or is_process_running("xfdesktop")
            )
            browser = detect_browser()

            return json.dumps({
                "vsock_ready": True,
                "gui_installed": gui_done,
                "bootstrap_done": bootstrap_done,
                "bootstrap_active": bootstrap_active,
                "stage": stage,
                "detail": detail,
                "xorg_running": xorg_running,
                "desktop_running": desktop_running,
                "browser_name": browser,
            }).encode("utf-8") + b"\\n"

        def handle_request(raw: bytes) -> bytes:
            try:
                req = json.loads(raw.decode("utf-8"))
                if req.get("action") == "status":
                    return handle_status()
                cmd = req.get("command", "")
                cwd = req.get("cwd", "/workspace")
                timeout = int(req.get("timeout", 60))
                if not os.path.isdir(cwd):
                    cwd = "/"
                env = os.environ.copy()
                env.setdefault("DISPLAY", ":0")
                if os.path.exists("/home/openbot/.Xauthority"):
                    env.setdefault("XAUTHORITY", "/home/openbot/.Xauthority")
                proc = subprocess.run(
                    ["/bin/bash", "-lc", cmd],
                    cwd=cwd,
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=timeout,
                )
                return json.dumps({
                    "exit_code": proc.returncode,
                    "stdout": proc.stdout,
                    "stderr": proc.stderr,
                }).encode("utf-8") + b"\\n"
            except Exception as exc:
                return json.dumps({
                    "exit_code": -1,
                    "stdout": "",
                    "stderr": str(exc),
                }).encode("utf-8") + b"\\n"

        def main():
            srv = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.bind((VMADDR_CID_ANY, VSOCK_PORT))
            srv.listen(8)
            print(f"[openbot-vm-agent] listening on vsock:{VSOCK_PORT}", flush=True)
            while True:
                conn, _ = srv.accept()
                with conn:
                    data = b""
                    while not data.endswith(b"\\n"):
                        chunk = conn.recv(65536)
                        if not chunk:
                            break
                        data += chunk
                    if data:
                        conn.sendall(handle_request(data))

        if __name__ == "__main__":
            sys.exit(main())
        """
    }

    public func generateCloudInitUserData(config: AgentVMPluginConfig, hasVault: Bool) -> String {
        let agentB64 = Data(generateGuestAgentPythonScript().utf8).base64EncodedString()
        let guiSetupB64 = Data(generateDesktopSetupScript().utf8).base64EncodedString()
        let bootstrapB64 = Data(generateBootstrapScript(config: config).utf8).base64EncodedString()
        let serviceUnit = """
        [Unit]
        Description=OpenBot VM Guest Exec Agent (AF_VSOCK)
        After=network.target

        [Service]
        Type=simple
        ExecStart=/usr/bin/python3 /opt/openbot/openbot-vm-agent.py
        Restart=always
        RestartSec=2

        [Install]
        WantedBy=multi-user.target
        """
        let serviceB64 = Data(serviceUnit.utf8).base64EncodedString()

        let bootstrapServiceUnit = """
        [Unit]
        Description=OpenBot VM Desktop & Tools Bootstrap
        After=network-online.target openbot-vm-agent.service
        Wants=network-online.target

        [Service]
        Type=oneshot
        RemainAfterExit=yes
        ExecStart=/bin/bash /opt/openbot/openbot-vm-bootstrap.sh
        StandardOutput=journal+console
        StandardError=journal+console
        TimeoutStartSec=900

        [Install]
        WantedBy=multi-user.target
        """
        let bootstrapServiceB64 = Data(bootstrapServiceUnit.utf8).base64EncodedString()

        let netplanConfig = """
        network:
          version: 2
          renderer: networkd
          ethernets:
            openbot-any:
              match:
                name: "e*"
              dhcp4: true
              optional: true
        """
        let netplanB64 = Data(netplanConfig.utf8).base64EncodedString()

        let mountVaultLine = (hasVault && config.capabilities.mountObsidianVaultReadOnly)
            ? "  - grep -q 'vault /vault' /etc/fstab || echo 'vault /vault virtiofs ro,nofail 0 0' >> /etc/fstab\n  - mount -t virtiofs -o ro vault /vault || true\n"
            : ""

        return """
        #cloud-config
        hostname: \(config.vmName)
        manage_etc_hosts: true
        ssh_pwauth: true
        users:
          - name: openbot
            sudo: ALL=(ALL) NOPASSWD:ALL
            shell: /bin/bash
            groups: [sudo]
            lock_passwd: false
            plain_text_passwd: openbot
        write_files:
          - path: /etc/netplan/99-openbot-dhcp.yaml
            permissions: '0600'
            encoding: b64
            content: \(netplanB64)
          - path: /opt/openbot/openbot-vm-agent.py
            permissions: '0755'
            encoding: b64
            content: \(agentB64)
          - path: /opt/openbot/openbot-gui-setup.sh
            permissions: '0755'
            encoding: b64
            content: \(guiSetupB64)
          - path: /opt/openbot/openbot-vm-bootstrap.sh
            permissions: '0755'
            encoding: b64
            content: \(bootstrapB64)
          - path: /etc/systemd/system/openbot-vm-agent.service
            permissions: '0644'
            encoding: b64
            content: \(serviceB64)
          - path: /etc/systemd/system/openbot-vm-bootstrap.service
            permissions: '0644'
            encoding: b64
            content: \(bootstrapServiceB64)
        runcmd:
          - netplan apply || true
          - mkdir -p /workspace\(hasVault ? " /vault" : "") /opt/openbot /var/lib
          - grep -q 'workspace /workspace' /etc/fstab || echo 'workspace /workspace virtiofs rw,nofail 0 0' >> /etc/fstab
          - mount -t virtiofs workspace /workspace || true
        \(mountVaultLine)  - systemctl daemon-reload
          - systemctl enable --now openbot-vm-agent.service
          - systemctl enable openbot-vm-bootstrap.service
          - systemctl start --no-block openbot-vm-bootstrap.service
          - echo "[OpenBot VM] cloud-init finished, vsock agent active on port \(Self.vsockAgentPort), bootstrap service started"
        """
    }

    // MARK: - Apple Virtualization.framework Lifecycle (UEFI + Direct Kernel Fallback)

    #if canImport(Virtualization)
    /// Собирает и валидирует нативную конфигурацию `VZVirtualMachineConfiguration`.
    /// Приоритет — современный `VZEFIBootLoader` (Ubuntu 24.04 ARM64). Если на диске лежит кастомный `vmlinuz`, использует `VZLinuxBootLoader`.
    public func buildVZConfiguration(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil
    ) throws -> VZVirtualMachineConfiguration {
        let kernel = kernelURL(in: config)
        let initrd = initrdURL(in: config)
        let rootDisk = rootDiskURL(in: config)
        let useDirectKernel = FileManager.default.fileExists(atPath: kernel.path)
        let hasBootableDisk = isBootableDiskImage(at: rootDisk)

        guard FileManager.default.fileExists(atPath: rootDisk.path) else {
            throw AgentVMError.missingBootArtifacts("Не найден образ диска rootfs.img по пути \(rootDisk.path). Нажмите «Установить Ubuntu ARM64».")
        }
        guard hasBootableDisk || useDirectKernel else {
            throw AgentVMError.missingBootArtifacts("Диск rootfs.img пустой (без ОС). Нажмите «Установить Ubuntu ARM64», чтобы скачать и подготовить загрузочный Linux-образ.")
        }

        let vzConfig = VZVirtualMachineConfiguration()

        // CPU & RAM с безопасным ограничением по возможностям хоста
        let minCPU = VZVirtualMachineConfiguration.minimumAllowedCPUCount
        let maxCPU = VZVirtualMachineConfiguration.maximumAllowedCPUCount
        vzConfig.cpuCount = min(max(config.cpuCount, minCPU), maxCPU)

        let requestedRAM = UInt64(max(1, config.memoryGB)) * 1024 * 1024 * 1024
        let minRAM = VZVirtualMachineConfiguration.minimumAllowedMemorySize
        let maxRAM = VZVirtualMachineConfiguration.maximumAllowedMemorySize
        vzConfig.memorySize = min(max(requestedRAM, minRAM), maxRAM)

        // Boot Loader: современный UEFI (VZEFIBootLoader) или кастомное ядро (VZLinuxBootLoader)
        if useDirectKernel {
            let bootLoader = VZLinuxBootLoader(kernelURL: kernel)
            if FileManager.default.fileExists(atPath: initrd.path) {
                bootLoader.initialRamdiskURL = initrd
            }
            bootLoader.commandLine = "console=hvc0 root=/dev/vda rw"
            vzConfig.bootLoader = bootLoader
        } else {
            let efiURL = efiVariableStoreURL(in: config)
            let variableStore: VZEFIVariableStore
            if FileManager.default.fileExists(atPath: efiURL.path) {
                variableStore = VZEFIVariableStore(url: efiURL)
            } else {
                variableStore = try VZEFIVariableStore(creatingVariableStoreAt: efiURL, options: [.allowOverwrite])
            }
            let efiBootLoader = VZEFIBootLoader()
            efiBootLoader.variableStore = variableStore
            vzConfig.bootLoader = efiBootLoader
        }

        // Platform со стабильным Machine Identifier
        let platform = VZGenericPlatformConfiguration()
        let idURL = machineIdentifierURL(in: config)
        if let savedData = try? Data(contentsOf: idURL),
           let restoredID = VZGenericMachineIdentifier(dataRepresentation: savedData) {
            platform.machineIdentifier = restoredID
        } else {
            let newID = VZGenericMachineIdentifier()
            try? newID.dataRepresentation.write(to: idURL, options: .atomic)
            platform.machineIdentifier = newID
        }
        vzConfig.platform = platform

        // Диски: основной rootfs.img + read-only cloud-init NoCloud ISO (cidata.iso)
        let diskAttachment = try VZDiskImageStorageDeviceAttachment(url: rootDisk, readOnly: false)
        var storageDevices: [VZStorageDeviceConfiguration] = [
            VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)
        ]

        let isoURL = cloudInitISOURL(in: config)
        if FileManager.default.fileExists(atPath: isoURL.path) {
            let seedAttachment = try VZDiskImageStorageDeviceAttachment(url: isoURL, readOnly: true)
            storageDevices.append(VZVirtioBlockDeviceConfiguration(attachment: seedAttachment))
        }
        vzConfig.storageDevices = storageDevices

        // Сеть (NAT или полная изоляция) со стабильным MAC-адресом, чтобы netplan/DHCP в Ubuntu не терял enp0s1 между перезагрузками
        if config.networkMode == .nat {
            let networkDevice = VZVirtioNetworkDeviceConfiguration()
            let macURL = networkMACAddressURL(in: config)
            if let savedMAC = try? String(contentsOf: macURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               let parsedMAC = VZMACAddress(string: savedMAC) {
                networkDevice.macAddress = parsedMAC
            } else {
                let freshMAC = VZMACAddress.randomLocallyAdministered()
                try? freshMAC.string.write(to: macURL, atomically: true, encoding: .utf8)
                networkDevice.macAddress = freshMAC
            }
            networkDevice.attachment = VZNATNetworkDeviceAttachment()
            vzConfig.networkDevices = [networkDevice]
        }

        // Общие папки VirtioFS (/workspace + опционально read-only Obsidian Vault + Rosetta)
        var directoryDevices: [VZDirectorySharingDeviceConfiguration] = []
        let workspaceURL = URL(fileURLWithPath: config.sharedWorkspacePath, isDirectory: true)
        if FileManager.default.fileExists(atPath: workspaceURL.path) {
            let wsShare = VZSingleDirectoryShare(directory: VZSharedDirectory(url: workspaceURL, readOnly: false))
            let wsDevice = VZVirtioFileSystemDeviceConfiguration(tag: "workspace")
            wsDevice.share = wsShare
            directoryDevices.append(wsDevice)
        }

        if config.capabilities.mountObsidianVaultReadOnly,
           let vaultPath = obsidianVaultPath,
           FileManager.default.fileExists(atPath: vaultPath) {
            let vaultURL = URL(fileURLWithPath: vaultPath, isDirectory: true)
            let vaultShare = VZSingleDirectoryShare(directory: VZSharedDirectory(url: vaultURL, readOnly: true))
            let vaultDevice = VZVirtioFileSystemDeviceConfiguration(tag: "vault")
            vaultDevice.share = vaultShare
            directoryDevices.append(vaultDevice)
        }

        #if arch(arm64)
        if config.capabilities.enableRosettaX86Translation,
           VZLinuxRosettaDirectoryShare.availability == .installed,
           let rosettaShare = try? VZLinuxRosettaDirectoryShare() {
            let rosettaDevice = VZVirtioFileSystemDeviceConfiguration(tag: "rosetta")
            rosettaDevice.share = rosettaShare
            directoryDevices.append(rosettaDevice)
        }
        #endif
        vzConfig.directorySharingDevices = directoryDevices

        // Serial Console (живой вывод загрузки Linux и cloud-init)
        let readPipe = Pipe()
        let writePipe = Pipe()
        self.serialReadPipe = readPipe
        self.serialWritePipe = writePipe
        readPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            self?.appendSerialLog(chunk)
        }
        let serialPort = VZVirtioConsoleDeviceSerialPortConfiguration()
        serialPort.attachment = VZFileHandleSerialPortAttachment(
            fileHandleForReading: writePipe.fileHandleForReading,
            fileHandleForWriting: readPipe.fileHandleForWriting
        )
        vzConfig.serialPorts = [serialPort]

        // Virtio Socket (vsock) для быстрого RPC между OpenBot на macOS и агентом в Linux VM
        vzConfig.socketDevices = [VZVirtioSocketDeviceConfiguration()]

        // Графический дисплей + клавиатура + мышь + SPICE буфер обмена для Human Takeover
        if config.capabilities.enableInteractiveDesktopTakeover {
            let graphics = VZVirtioGraphicsDeviceConfiguration()
            graphics.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1440, heightInPixels: 900)]
            vzConfig.graphicsDevices = [graphics]
            vzConfig.keyboards = [VZUSBKeyboardConfiguration()]
            vzConfig.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]

            let spiceConsole = VZVirtioConsoleDeviceConfiguration()
            let spicePort = VZVirtioConsolePortConfiguration()
            spicePort.name = VZSpiceAgentPortAttachment.spiceAgentPortName
            let spiceAttachment = VZSpiceAgentPortAttachment()
            spiceAttachment.sharesClipboard = true
            spicePort.attachment = spiceAttachment
            spiceConsole.ports[0] = spicePort
            vzConfig.consoleDevices = [spiceConsole]
        }

        // Entropy + Memory Ballooning
        vzConfig.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        vzConfig.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]

        do {
            try vzConfig.validate()
        } catch {
            throw AgentVMError.configurationInvalid(error.localizedDescription)
        }
        return vzConfig
    }

    /// Запускает нативную Linux VM через Apple Virtualization.framework (строго на главной очереди для `VZVirtualMachineView`).
    @MainActor
    public func startVM(config: AgentVMPluginConfig, obsidianVaultPath: String? = nil) async throws {
        guard hasVirtualizationEntitlement() else {
            throw AgentVMError.missingEntitlement
        }
        if let existing = virtualMachine, existing.state == .running || existing.state == .starting {
            throw AgentVMError.alreadyRunning
        }

        let vzConfig = try buildVZConfiguration(config: config, obsidianVaultPath: obsidianVaultPath)
        // Инициализация на DispatchQueue.main обязательна для VZVirtualMachineView
        let vm = VZVirtualMachine(configuration: vzConfig)
        let delegate = VMDelegateBridge()
        delegate.onGuestStop = { [weak self] in
            self?.appendSerialLog("[OpenBot VM] Гостевая ОС завершила работу.\n")
            self?.cleanupAfterStop()
            self?.onVMStopped?(nil)
        }
        delegate.onStopWithError = { [weak self] error in
            self?.appendSerialLog("[OpenBot VM] VM остановлена с ошибкой: \(error.localizedDescription)\n")
            self?.cleanupAfterStop()
            self?.onVMStopped?(error.localizedDescription)
        }
        vm.delegate = delegate
        self.vmDelegate = delegate
        self.virtualMachine = vm

        let bootModeLabel = FileManager.default.fileExists(atPath: kernelURL(in: config).path) ? "Direct Kernel" : "UEFI"
        appendSerialLog("[OpenBot VM] Запуск \(config.vmName) (\(bootModeLabel), \(vzConfig.cpuCount) vCPU, \(config.memoryGB) ГБ RAM, сеть: \(config.networkMode.rawValue))...\n")

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                vm.start { result in
                    switch result {
                    case .success:
                        self.recordActivity()
                        continuation.resume()
                    case .failure(let error):
                        continuation.resume(throwing: AgentVMError.runtimeFailure(error.localizedDescription))
                    }
                }
            }
        } catch {
            cleanupAfterStop()
            throw error
        }
    }

    /// Ставит Linux VM на аппаратную паузу (0% CPU на хосте, все открытые окна и вкладки сохраняются в RAM).
    @MainActor
    public func pauseVM() async throws {
        guard let vm = virtualMachine, vm.state == .running else { return }
        guard vm.canPause else {
            throw AgentVMError.runtimeFailure("Текущее состояние VM не поддерживает аппаратную паузу.")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            vm.pause { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: AgentVMError.runtimeFailure(error.localizedDescription))
                }
            }
        }
        appendSerialLog("[OpenBot VM] Аппаратная пауза (0% CPU). Пробуждение произойдёт автоматически при задаче или открытии экрана.\n")
    }

    /// Мгновенно пробуждает Linux VM из аппаратной паузы (~50 мс).
    @MainActor
    public func resumeVM() async throws {
        guard let vm = virtualMachine, vm.state == .paused else { return }
        guard vm.canResume else {
            throw AgentVMError.runtimeFailure("Невозможно возобновить VM из текущего состояния.")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            vm.resume { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: AgentVMError.runtimeFailure(error.localizedDescription))
                }
            }
        }
        recordActivity()
        appendSerialLog("[OpenBot VM] Пробуждение из паузы выполнено.\n")
        onVMResumed?()
    }

    /// Останавливает запущенную или поставленную на паузу Linux VM.
    @MainActor
    public func stopVM() async throws {
        guard let vm = virtualMachine else { return }
        if vm.state == .paused {
            try? await resumeVM()
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if vm.canRequestStop {
                do {
                    try vm.requestStop()
                    // Если гость не успел выключиться за 3 сек — принудительно останавливаем
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                        if vm.state == .running || vm.state == .stopping {
                            vm.stop { _ in
                                continuation.resume()
                            }
                        } else {
                            continuation.resume()
                        }
                    }
                    return
                } catch {
                    // Переходим к принудительной остановке
                }
            }
            vm.stop { error in
                if let error {
                    continuation.resume(throwing: AgentVMError.runtimeFailure(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
        }
        cleanupAfterStop()
        appendSerialLog("[OpenBot VM] Виртуальная машина остановлена.\n")
    }

    /// Устанавливает легковесный оконный рабочий стол (XFCE4 + LightDM автологин + Firefox + GUI-инструменты)
    /// прямо внутрь уже запущенной VM по vsock (без переустановки образа Ubuntu).
    public func installDesktopInRunningVM(timeoutSeconds: Int = 420) async throws -> AgentVMCommandResult {
        recordActivity()
        let isPaused = await MainActor.run { self.virtualMachine?.state == .paused }
        if isPaused {
            try await resumeVM()
        }
        let isRunning = await MainActor.run { self.virtualMachine?.state == .running }
        guard isRunning else {
            throw AgentVMError.vmNotRunning
        }

        let desktopScript = generateDesktopSetupScript()
        let b64 = Data(desktopScript.utf8).base64EncodedString()
        let installCmd = """
        sudo mkdir -p /opt/openbot && echo '\(b64)' | base64 -d | sudo tee /opt/openbot/openbot-gui-setup.sh >/dev/null && sudo chmod +x /opt/openbot/openbot-gui-setup.sh && sudo bash /opt/openbot/openbot-gui-setup.sh
        """
        return try await sendVsockCommand(installCmd, timeout: timeoutSeconds)
    }

    /// Проверяет реальную готовность гостевой ОС и графического рабочего стола (XFCE4 + Xorg + браузер) по vsock.
    /// Не сбрасывает таймер простоя (чтобы не мешать умному автосну).
    public func probeGuestReadiness(expectGUI: Bool = true) async -> AgentVMGuestStatus {
        let vmState = await MainActor.run { self.virtualMachine?.state }
        switch vmState {
        case .none, .stopped, .stopping, .error:
            return .offline
        case .starting:
            return .bootingSystem(detail: "Запуск гипервизора Apple Virtualization и UEFI...")
        case .paused, .pausing, .saving, .restoring, .resuming:
            return .startingDesktop(detail: "Пробуждение виртуальной машины из паузы...")
        case .running:
            break
        @unknown default:
            return .bootingSystem(detail: "Инициализация виртуальной машины...")
        }

        do {
            let responseData = try await sendVsockRawPayload(["action": "status"])
            guard let json = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
                return .bootingSystem(detail: "Ожидание ответа гостевого vsock-агента...")
            }

            // Новый протокол статуса (openbot-vm-agent.py v2)
            if (json["vsock_ready"] as? Bool) == true {
                let xorgRunning = (json["xorg_running"] as? Bool) ?? false
                let desktopRunning = (json["desktop_running"] as? Bool) ?? false
                let guiInstalled = (json["gui_installed"] as? Bool) ?? false
                let bootstrapDone = (json["bootstrap_done"] as? Bool) ?? false
                let bootstrapActive = (json["bootstrap_active"] as? Bool) ?? false
                let stage = (json["stage"] as? String) ?? ""
                let detail = (json["detail"] as? String) ?? ""
                let browser = (json["browser_name"] as? String) ?? ""

                if xorgRunning && desktopRunning {
                    return .desktopReady(
                        browserName: browser.isEmpty ? nil : browser,
                        toolsInstalling: !bootstrapDone && bootstrapActive
                    )
                }
                if stage == "error" {
                    return .error(detail.isEmpty ? "Не удалось запустить Xorg/XFCE4." : detail)
                }
                if stage == "installing_desktop" || (bootstrapActive && !guiInstalled) {
                    return .installingDesktop(
                        detail: detail.isEmpty ? "Первичная установка XFCE4 и браузера Firefox..." : detail
                    )
                }
                if guiInstalled || stage == "starting_desktop" {
                    return .startingDesktop(
                        detail: detail.isEmpty ? "Запуск LightDM и рабочего стола XFCE4..." : detail
                    )
                }
                if !expectGUI {
                    return .cliOnly(detail: "Интерактивный рабочий стол отключён в настройках VM.")
                }
                return .cliOnly(detail: "Графический рабочий стол ещё не установлен в этом образе VM.")
            }

            // Фолбэк для старой версии openbot-vm-agent.py (без action=status)
            let fallbackCmd = "if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1); then echo READY; elif systemctl is-active --quiet openbot-vm-bootstrap.service; then echo BOOTSTRAPPING; else echo CLI; fi"
            let probe = try await sendVsockRawPayload(["command": fallbackCmd, "cwd": "/", "timeout": 5])
            if let pJson = try JSONSerialization.jsonObject(with: probe) as? [String: Any],
               let out = (pJson["stdout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if out.contains("READY") {
                    return .desktopReady(browserName: nil, toolsInstalling: false)
                }
                if out.contains("BOOTSTRAPPING") {
                    return .installingDesktop(detail: "Первичная настройка рабочего стола XFCE4 и браузера...")
                }
                return .cliOnly(detail: "VM запущена в консольном режиме. Установите GUI или переустановите VM.")
            }
            return .bootingSystem(detail: "Загрузка служб Linux...")
        } catch {
            return .bootingSystem(detail: "Загрузка ядра Linux, сети и vsock-агента...")
        }
    }

    private func sendVsockRawPayload(_ payload: [String: Any]) async throws -> Data {
        let requestData = try JSONSerialization.data(withJSONObject: payload) + Data("\n".utf8)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                guard let vm = self.virtualMachine,
                      vm.state == .running,
                      let socketDevice = vm.socketDevices.first as? VZVirtioSocketDevice else {
                    continuation.resume(throwing: AgentVMError.vmNotRunning)
                    return
                }
                socketDevice.connect(toPort: Self.vsockAgentPort) { result in
                    switch result {
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    case .success(let connection):
                        let boxed = SendableVsockConnection(connection)
                        DispatchQueue.global(qos: .userInitiated).async {
                            defer { boxed.connection.close() }
                            let handle = FileHandle(fileDescriptor: boxed.connection.fileDescriptor, closeOnDealloc: false)
                            handle.write(requestData)
                            let reply = handle.readDataToEndOfFile()
                            continuation.resume(returning: reply)
                        }
                    }
                }
            }
        }
    }

    private func sendVsockCommand(_ command: String, cwd: String = "/workspace", timeout: Int = 60) async throws -> AgentVMCommandResult {
        recordActivity()
        let responseData = try await sendVsockRawPayload(["command": command, "cwd": cwd, "timeout": timeout])

        if let json = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] {
            let code = Int32((json["exit_code"] as? Int) ?? 0)
            let stdout = (json["stdout"] as? String) ?? ""
            let stderr = (json["stderr"] as? String) ?? ""
            recordActivity()
            return AgentVMCommandResult(
                command: command,
                executed: true,
                exitCode: code,
                stdout: stdout,
                stderr: stderr,
                riskAssessment: nil
            )
        }
        throw AgentVMError.runtimeFailure("Некорректный JSON-ответ от vsock-агента внутри VM.")
    }

    private func cleanupAfterStop() {
        serialReadPipe?.fileHandleForReading.readabilityHandler = nil
        serialReadPipe = nil
        serialWritePipe = nil
        virtualMachine = nil
        vmDelegate = nil
    }
    #endif

    // MARK: - Command Execution Bridge (Risk Guard + Vsock)

    /// Проверяет команду через CommandRiskEvaluator (если включён) и выполняет её внутри Linux VM по vsock.
    public func executeCommandInVM(
        _ command: String,
        config: AgentVMPluginConfig,
        securityConfig: CoreSecurityConfig,
        riskEvaluator: CommandRiskEvaluator
    ) async -> AgentVMCommandResult {
        if currentControlMode().isHumanInControl {
            return AgentVMCommandResult(
                command: command,
                executed: false,
                exitCode: -2,
                stdout: "",
                stderr: "Управление Linux VM сейчас у пользователя (Human Takeover). Нажмите «Вернуть управление агенту», чтобы продолжить.",
                riskAssessment: nil
            )
        }

        var assessment: CommandRiskAssessment?
        if config.enforceRiskGuardInsideVM {
            let evaluated = riskEvaluator.evaluateHeuristically(command: command, securityConfig: securityConfig)
            assessment = evaluated
            if evaluated.level == .critical {
                return AgentVMCommandResult(
                    command: command,
                    executed: false,
                    exitCode: -1,
                    stdout: "",
                    stderr: "Команда заблокирована Command Risk Guard (\(evaluated.level.displayName)): \(evaluated.summary)",
                    riskAssessment: evaluated
                )
            }
        }

        #if canImport(Virtualization)
        // Если VM в умном автосне (paused) — мгновенно пробуждаем перед выполнением команды агента
        let wasPaused = await MainActor.run {
            self.virtualMachine?.state == .paused
        }
        if wasPaused {
            do {
                try await resumeVM()
            } catch {
                return AgentVMCommandResult(
                    command: command,
                    executed: false,
                    exitCode: -1,
                    stdout: "",
                    stderr: "Не удалось пробудить VM из паузы: \(error.localizedDescription)",
                    riskAssessment: assessment
                )
            }
        }

        let isVMRunning = await MainActor.run {
            self.virtualMachine?.state == .running
        }
        guard isVMRunning else {
            return AgentVMCommandResult(
                command: command,
                executed: false,
                exitCode: -1,
                stdout: "",
                stderr: AgentVMError.vmNotRunning.localizedDescription,
                riskAssessment: assessment
            )
        }

        do {
            let result = try await sendVsockCommand(command, cwd: "/workspace", timeout: 60)
            return AgentVMCommandResult(
                command: result.command,
                executed: result.executed,
                exitCode: result.exitCode,
                stdout: result.stdout,
                stderr: result.stderr,
                riskAssessment: assessment
            )
        } catch {
            return AgentVMCommandResult(
                command: command,
                executed: false,
                exitCode: -1,
                stdout: "",
                stderr: "Ошибка vsock-выполнения (если VM только запустилась, подождите 20–40 сек пока завершится cloud-init): \(error.localizedDescription)",
                riskAssessment: assessment
            )
        }
        #endif

        return AgentVMCommandResult(
            command: command,
            executed: false,
            exitCode: -1,
            stdout: "",
            stderr: AgentVMError.virtualizationUnavailable.localizedDescription,
            riskAssessment: assessment
        )
    }

    // MARK: - Serial Console Logs & Helpers

    public func readSerialLogs() -> String {
        logLock.lock()
        defer { logLock.unlock() }
        return serialLogBuffer
    }

    public func clearSerialLogs() {
        logLock.lock()
        defer { logLock.unlock() }
        serialLogBuffer = ""
    }

    private func appendSerialLog(_ text: String) {
        let snapshot: String
        logLock.lock()
        serialLogBuffer += text
        if serialLogBuffer.count > 32_000 {
            serialLogBuffer = String(serialLogBuffer.suffix(24_000))
        }
        snapshot = serialLogBuffer
        logLock.unlock()
        onSerialLogUpdate?(snapshot)
    }

    private func findQemuImgPath() -> String? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/qemu-img",
            "/usr/local/bin/qemu-img",
            "/usr/bin/qemu-img"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func runCommandStreaming(
        executable: String,
        arguments: [String],
        onOutput: (@Sendable (String) -> Void)?
    ) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments

                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()

                if let onOutput {
                    errPipe.fileHandleForReading.readabilityHandler = { handle in
                        let data = handle.availableData
                        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                        onOutput(text)
                    }
                }

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: proc.terminationStatus)
                } catch {
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func extractLastPercentage(from text: String) -> String? {
        let pattern = #"\b\d{1,3}(?:\.\d)?%"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let last = regex.matches(in: text, range: range).last,
              let swiftRange = Range(last.range, in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }
}
