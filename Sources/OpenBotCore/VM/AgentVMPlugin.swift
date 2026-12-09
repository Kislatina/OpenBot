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
            "Agent running autonomously"
        case .humanTakeover(let reason, _):
            "You are in control (agent paused) · \(reason)"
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

    /// VM is running or hardware-paused (can be woken instantly).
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
        case .notProvisioned: "Not provisioned"
        case .downloadingImage(let progress): progress
        case .stopped: "Stopped"
        case .starting: "Starting Linux VM..."
        case .running: "Running (Virtualization.framework · UEFI)"
        case .paused: "Paused (0% CPU · auto-sleep)"
        case .stopping: "Stopping..."
        case .error(let msg): "Error: \(msg)"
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
            return "Linux VM is stopped"
        case .bootingSystem:
            return "System is still booting..."
        case .installingDesktop:
            return "Installing desktop environment and browser..."
        case .startingDesktop:
            return "Starting graphical desktop..."
        case .desktopReady(let browser, _):
            if let browser, !browser.isEmpty {
                return "Desktop ready (XFCE4 · \(browser.capitalized))"
            }
            return "Desktop ready (XFCE4)"
        case .cliOnly:
            return "VM is running in console mode (no GUI)"
        case .error:
            return "Failed to start graphical desktop"
        }
    }

    public var detail: String {
        switch self {
        case .offline:
            return "Start the virtual machine to open the screen."
        case .bootingSystem(let detail),
             .installingDesktop(let detail),
             .startingDesktop(let detail),
             .cliOnly(let detail),
             .error(let detail):
            return detail
        case .desktopReady(_, let toolsInstalling):
            return toolsInstalling
                ? "XFCE4 desktop and browser are ready. Additional CLI tools are finishing installation in the background."
                : "XFCE4 graphical desktop and browser are fully ready."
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

    /// VM is ready to boot when Virtualization + entitlement + (bootable UEFI disk OR custom vmlinuz + rootfs.img) are present.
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
            return "Apple Virtualization.framework is unavailable on this system."
        case .missingEntitlement:
            return "The process is missing the `com.apple.security.virtualization` entitlement. Launch the app via the built `OpenBot.app` (scripts/build-app.sh) rather than directly via `swift run`."
        case .missingBootArtifacts(let details):
            return "Missing Linux image files required to boot the VM: \(details)"
        case .configurationInvalid(let reason):
            return "Invalid VM configuration: \(reason)"
        case .vmNotRunning:
            return "Linux VM is not running. Start the VM first."
        case .alreadyRunning:
            return "Linux VM is already running."
        case .imageDownloadFailed(let reason):
            return "Failed to download or prepare the Linux image: \(reason)"
        case .runtimeFailure(let msg):
            return "Virtual machine error: \(msg)"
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

/// Isolated Linux VM plugin for the agent built on native Apple Virtualization.framework (UEFI + Cloud-Init).
/// Downloads the official Ubuntu 24.04 LTS ARM64 image via `VZEFIBootLoader`, automatically applies
/// cloud-init (`cidata.iso`), mounts VirtioFS `/workspace`, and launches `openbot-vm-agent.py` over `AF_VSOCK`.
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

    /// Callback for live serial console output (invoked on an arbitrary thread).
    public var onSerialLogUpdate: (@Sendable (String) -> Void)?
    /// Callback for asynchronous VM stop events (guestDidStop / didStopWithError).
    public var onVMStopped: (@Sendable (String?) -> Void)?
    /// Callback for power state changes (e.g. auto-wake from pause).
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
    public func takeOverControl(reason: String = "Manual login / setup") -> AgentVMControlMode {
        let next = AgentVMControlMode.humanTakeover(reason: reason, startedAt: Date())
        logLock.lock()
        controlMode = next
        logLock.unlock()
        appendSerialLog("[OpenBot VM] Human takeover enabled: \(reason). Agent paused.\n")
        return next
    }

    @discardableResult
    public func releaseControlBackToAgent() -> AgentVMControlMode {
        logLock.lock()
        controlMode = .agentAutonomous
        logLock.unlock()
        appendSerialLog("[OpenBot VM] Control returned to agent.\n")
        return .agentAutonomous
    }

    #if canImport(Virtualization)
    /// Native `VZVirtualMachine` instance (initialized on the main queue for compatibility with `VZVirtualMachineView`).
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

    /// Checks whether the current process has the `com.apple.security.virtualization` entitlement.
    public func hasVirtualizationEntitlement() -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        guard let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.virtualization" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }

    /// Checks whether `rootfs.img` contains a valid partition table (MBR `0x55AA` or GPT `EFI PART`)
    /// rather than an empty zero-filled file.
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

    /// Creates VM directories, shared workspace, provisioning scripts, and NoCloud ISO (`cidata.iso`) for cloud-init.
    /// If `rootfs.img` does not exist yet, creates a sparse placeholder (replaced by the real image when downloading Ubuntu).
    public func prepareStorageAndScripts(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil
    ) throws -> AgentVMPreparedArtifacts {
        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        let workspaceDir = URL(fileURLWithPath: config.sharedWorkspacePath, isDirectory: true)

        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        // Create sparse raw disk image only if it does not exist yet
        let diskURL = rootDiskURL(in: config)
        if !fm.fileExists(atPath: diskURL.path) {
            fm.createFile(atPath: diskURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: diskURL)
            defer { try? handle.close() }
            let targetBytes = UInt64(max(4, config.diskSizeGB)) * 1024 * 1024 * 1024
            try handle.truncate(atOffset: targetBytes)
        }

        // Generate the Linux provisioning script for the agent
        let bootstrapURL = bootstrapScriptURL(in: config)
        let bootstrapContent = generateBootstrapScript(config: config)
        try bootstrapContent.write(to: bootstrapURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bootstrapURL.path)

        // Generate the lightweight vsock exec daemon inside the VM
        let guestAgentURL = guestAgentScriptURL(in: config)
        let guestAgentContent = generateGuestAgentPythonScript()
        try guestAgentContent.write(to: guestAgentURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: guestAgentURL.path)

        // Generate full cloud-init user-data with embedded vsock agent and systemd unit
        let cloudInit = cloudInitURL(in: config)
        let cloudInitContent = generateCloudInitUserData(config: config, hasVault: obsidianVaultPath != nil)
        try cloudInitContent.write(to: cloudInit, atomically: true, encoding: .utf8)

        // Build NoCloud seed ISO (cidata.iso) using system hdiutil
        let isoURL = try? buildCloudInitSeedISO(config: config, userData: cloudInitContent)

        // Create README in the shared workspace
        let workspaceReadme = workspaceDir.appendingPathComponent("README_OPENBOT_VM.md")
        if !fm.fileExists(atPath: workspaceReadme.path) {
            let readmeText = """
            # OpenBot Agent Workspace

            This folder is shared into the agent's Linux VM at `/workspace` via Apple VirtioFS.
            All files the agent creates in `/workspace` are immediately available here on macOS.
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

    /// Downloads the official Ubuntu 24.04 LTS ARM64 Cloud Image, converts it to raw `rootfs.img`,
    /// resizes it to `config.diskSizeGB`, and builds `cidata.iso` for automatic first-boot provisioning.
    public func downloadAndProvisionLinuxImage(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil,
        imageURL: String = AgentVMPlugin.defaultUbuntuARM64ImageURL,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> AgentVMPreparedArtifacts {
        guard let qemuImg = findQemuImgPath() else {
            throw AgentVMError.imageDownloadFailed("`qemu-img` was not found to convert the Ubuntu cloud image to a raw disk. Install it with: `brew install qemu`.")
        }

        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)

        let qcowURL = storageDir.appendingPathComponent("ubuntu-24.04-arm64.qcow2")
        let partURL = storageDir.appendingPathComponent("ubuntu-24.04-arm64.qcow2.part")
        let rawDiskURL = rootDiskURL(in: config)
        let tempRawURL = storageDir.appendingPathComponent("rootfs.img.new")

        // 1. Download official Ubuntu ARM64 cloud image (with resume support -C -)
        onProgress?("Downloading Ubuntu 24.04 LTS ARM64 (~600 MB)...")
        appendSerialLog("[OpenBot VM] Downloading \(imageURL)...\n")

        let downloadExit = try await runCommandStreaming(
            executable: "/usr/bin/curl",
            arguments: ["-fL", "--retry", "3", "-C", "-", "--connect-timeout", "20", "-o", partURL.path, imageURL]
        ) { chunk in
            if let pct = Self.extractLastPercentage(from: chunk) {
                onProgress?("Downloading Ubuntu 24.04 ARM64: \(pct)")
            }
        }
        guard downloadExit == 0 else {
            throw AgentVMError.imageDownloadFailed("curl failed (exit code \(downloadExit)). Check your internet connection.")
        }

        try? fm.removeItem(at: qcowURL)
        try fm.moveItem(at: partURL, to: qcowURL)

        // 2. Convert qcow2 -> raw
        onProgress?("Converting image to raw disk (qemu-img)...")
        appendSerialLog("[OpenBot VM] Converting qcow2 -> raw...\n")
        try? fm.removeItem(at: tempRawURL)
        let convertExit = try await runCommandStreaming(
            executable: qemuImg,
            arguments: ["convert", "-f", "qcow2", "-O", "raw", qcowURL.path, tempRawURL.path],
            onOutput: nil
        )
        guard convertExit == 0 else {
            throw AgentVMError.imageDownloadFailed("qemu-img conversion failed (exit code \(convertExit)).")
        }

        // 3. Resize disk to target size (cloud-init automatically expands ext4 on first boot)
        let targetGB = max(8, config.diskSizeGB)
        onProgress?("Resizing disk to \(targetGB) GB...")
        let resizeExit = try await runCommandStreaming(
            executable: qemuImg,
            arguments: ["resize", "-f", "raw", tempRawURL.path, "\(targetGB)G"],
            onOutput: nil
        )
        guard resizeExit == 0 else {
            throw AgentVMError.imageDownloadFailed("Disk resize failed (exit code \(resizeExit)).")
        }

        // Replace old (empty) rootfs.img and reset EFI vars for a clean boot
        try? fm.removeItem(at: rawDiskURL)
        try fm.moveItem(at: tempRawURL, to: rawDiskURL)
        try? fm.removeItem(at: qcowURL)
        try? fm.removeItem(at: efiVariableStoreURL(in: config))

        // 4. Generate scripts and cloud-init NoCloud ISO (cidata.iso)
        onProgress?("Generating cloud-init (cidata.iso) and agent scripts...")
        let artifacts = try prepareStorageAndScripts(config: config, obsidianVaultPath: obsidianVaultPath)
        appendSerialLog("[OpenBot VM] Ubuntu 24.04 LTS ARM64 image is ready to boot (\(targetGB) GB).\n")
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
            throw AgentVMError.runtimeFailure("Failed to create cidata.iso: \(errText)")
        }
        return isoURL
    }

    /// Generates a fast, idempotent desktop environment installer (minimal XFCE4 + LightDM autologin + Firefox ARM64 .deb + SPICE clipboard).
    /// Automatically creates a 2 GB swapfile on low-RAM VMs, disables screen blanking/DPMS, configures Xorg for Apple Virtualization.framework
    /// (modesetting without glamor with fbdev fallback), and NEVER kills an already-running desktop session.
    public func generateDesktopSetupScript() -> String {
        """
        #!/usr/bin/env bash
        set -euo pipefail
        export DEBIAN_FRONTEND=noninteractive
        APT_OPTS="-o Acquire::ForceIPv4=true -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

        CURRENT_STEP="init"
        set_status() {
          CURRENT_STEP="$2"
          mkdir -p /var/lib
          printf '%s|%s\\n' "$1" "$2" > /var/lib/openbot-boot-status
          echo "[OpenBot GUI] $2"
        }
        trap 'set_status "error" "GUI setup failed during step: ${CURRENT_STEP}"' ERR

        detect_browser() {
          for candidate in firefox chromium chromium-browser falkon epiphany-browser; do
            if command -v "$candidate" >/dev/null 2>&1; then
              echo "$candidate"
              return 0
            fi
          done
          echo ""
        }

        is_gui_running() {
          pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1 || pgrep -x xfdesktop >/dev/null 2>&1)
        }

        # Ensure swapfile exists on low-RAM VMs (<= 3.5 GB) so Firefox never gets OOM-killed
        ensure_swap() {
          if [ ! -f /swapfile ] && ! swapon --show | grep -q '/swapfile'; then
            MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 4096)
            if [ "$MEM_MB" -lt 3500 ]; then
              fallocate -l 2G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
              chmod 600 /swapfile
              mkswap /swapfile >/dev/null 2>&1 || true
              swapon /swapfile 2>/dev/null || true
              grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
            fi
          fi
        }

        # Idempotent fast-path: if XFCE4 + Xorg + browser are already up, seal the stamp and NEVER restart LightDM!
        EXISTING_BROWSER="$(detect_browser)"
        if [ "${OPENBOT_FORCE_GUI_REINSTALL:-0}" != "1" ] && is_gui_running && [ -n "$EXISTING_BROWSER" ]; then
          ensure_swap
          touch /var/lib/openbot-gui.done
          set_status "desktop_ready" "Ubuntu Desktop (XFCE4 + ${EXISTING_BROWSER}) is ready!"
          exit 0
        fi

        ensure_network() {
          # Ensure DHCP on any virtio interface (even if the MAC address changed)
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

        write_xorg_noblank() {
          mkdir -p /etc/X11/xorg.conf.d
          cat > /etc/X11/xorg.conf.d/20-openbot-noblank.conf <<'EOF'
        Section "ServerFlags"
            Option "BlankTime" "0"
            Option "StandbyTime" "0"
            Option "SuspendTime" "0"
            Option "OffTime" "0"
        EndSection
        EOF
        }

        start_and_verify_gui() {
          systemctl disable --now getty@tty1.service 2>/dev/null || true
          if ! is_gui_running; then
            systemctl restart lightdm || systemctl start lightdm || true
          fi
          for _ in $(seq 1 25); do
            if is_gui_running; then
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

        ensure_swap
        set_status "installing_desktop" "Checking network and updating packages (APT)..."
        ensure_network
        wait_apt_lock
        dpkg --configure -a || true
        apt-get $APT_OPTS update -y

        set_status "installing_desktop" "Installing Ubuntu Desktop (XFCE4, LightDM, Xorg, SPICE)..."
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

        # Ensure LightDM is selected as the default display manager
        echo "/usr/sbin/lightdm" > /etc/X11/default-display-manager
        if [ -f /usr/lib/systemd/system/lightdm.service ]; then
          ln -sf /usr/lib/systemd/system/lightdm.service /etc/systemd/system/display-manager.service
        elif [ -f /lib/systemd/system/lightdm.service ]; then
          ln -sf /lib/systemd/system/lightdm.service /etc/systemd/system/display-manager.service
        fi

        # Configure Xorg for Apple Virtualization.framework (virtio-gpu/simpledrm without glamor, or fbdev) and disable screen blanking
        if [ -e /dev/dri/card0 ]; then
          write_xorg_modesetting
        else
          write_xorg_fbdev
        fi
        write_xorg_noblank

        # Native Firefox .deb from Mozilla's official APT repo (no snapd), with Falkon/Epiphany fallback
        set_status "installing_desktop" "Installing Firefox ARM64 browser..."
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
          set_status "installing_desktop" "Installing fallback browser (Falkon)..."
          apt-get $APT_OPTS install -y --no-install-recommends falkon || apt-get $APT_OPTS install -y --no-install-recommends epiphany-browser || true
        fi

        BROWSER_BIN="$(detect_browser)"
        if [ -z "$BROWSER_BIN" ]; then
          BROWSER_BIN="firefox"
        fi

        # Automatic login for user openbot (no password screen)
        set_status "starting_desktop" "Configuring LightDM autologin and XFCE4 session..."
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

        # Disable compositor, disable screen blanking, and configure default browser
        mkdir -p /home/openbot/.config/xfce4/xfconf/xfce-perchannel-xml /home/openbot/.config/autostart /home/openbot/Desktop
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

        cat > /home/openbot/.config/autostart/openbot-noblank.desktop <<'EOF'
        [Desktop Entry]
        Type=Application
        Name=Disable Screen Blanking
        Exec=sh -c "xset s off -dpms; xset s noblank"
        Hidden=false
        NoDisplay=true
        X-GNOME-Autostart-enabled=true
        EOF

        # Desktop shortcuts: Browser, Terminal, and OpenBot Workspace (/workspace)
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

        set_status "starting_desktop" "Starting Ubuntu Desktop (XFCE4)..."
        if ! start_and_verify_gui; then
          set_status "starting_desktop" "Switching display driver to fbdev (/dev/fb0)..."
          write_xorg_fbdev
          systemctl restart lightdm || true
          start_and_verify_gui || true
        fi

        if is_gui_running; then
          touch /var/lib/openbot-gui.done
          set_status "desktop_ready" "Ubuntu Desktop (XFCE4 + ${BROWSER_BIN}) is ready!"
        else
          set_status "error" "Xorg/XFCE4 failed to start (see /var/log/Xorg.0.log and /var/log/lightdm/lightdm.log)"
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
            "# OpenBot Agent VM Bootstrap (auto-generated from AgentVMPluginConfig)",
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
            lines.append("# 1. Ensure the graphical desktop environment is installed and running (XFCE4 + LightDM autologin + Firefox)")
            lines.append("if [ ! -f \"$GUI_STAMP\" ]; then")
            lines.append("  if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1) && (command -v firefox >/dev/null 2>&1 || command -v falkon >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1); then")
            lines.append("    touch \"$GUI_STAMP\"")
            lines.append("    printf 'desktop_ready|Ubuntu Desktop (XFCE4) is ready!\\n' > /var/lib/openbot-boot-status")
            lines.append("  else")
            lines.append("    bash /opt/openbot/openbot-gui-setup.sh")
            lines.append("  fi")
            lines.append("else")
            lines.append("  systemctl set-default graphical.target 2>/dev/null || true")
            lines.append("  systemctl disable --now getty@tty1.service 2>/dev/null || true")
            lines.append("  if ! pgrep -x Xorg >/dev/null 2>&1; then")
            lines.append("    printf 'starting_desktop|Starting LightDM and XFCE4 desktop...\\n' > /var/lib/openbot-boot-status")
            lines.append("    systemctl start lightdm || systemctl restart lightdm || true")
            lines.append("  fi")
            lines.append("fi")
            lines.append("")
        }

        lines.append("if [ -f \"$STAMP_FILE\" ]; then echo '[OpenBot VM] Bootstrap already completed.'; exit 0; fi")
        lines.append("")

        lines.append("# 2. Install base CLI agent tools (in background after GUI starts)")
        lines.append("apt-get $APT_OPTS update -y")
        lines.append("apt-get $APT_OPTS install -y --no-install-recommends \(aptPackages.joined(separator: " "))")

        if caps.installPythonAndUV {
            lines.append("")
            lines.append("# Install uv for fast Python tool execution")
            lines.append("if ! command -v uv >/dev/null 2>&1; then curl -LsSf https://astral.sh/uv/install.sh | sh || true; fi")
        }

        if caps.installNodeAndNPM {
            lines.append("")
            lines.append("# Install Node.js LTS + npm")
            lines.append("if ! command -v node >/dev/null 2>&1; then (curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && apt-get $APT_OPTS install -y nodejs) || true; fi")
        }

        if caps.installFFmpegAndMediaTools {
            lines.append("")
            lines.append("# Install yt-dlp for autonomous media downloads and subtitle extraction inside VM")
            lines.append("if ! command -v yt-dlp >/dev/null 2>&1; then python3 -m pip install --break-system-packages -U yt-dlp || true; fi")
        }

        if caps.installBrowserAutomation {
            lines.append("")
            lines.append("# Install Playwright + Chromium for web automation")
            lines.append("python3 -m pip install --break-system-packages playwright && python3 -m playwright install chromium --with-deps || true")
        }

        lines.append("")
        lines.append("touch \"$STAMP_FILE\"")
        lines.append("echo '[OpenBot VM] Agent environment provisioning completed.'")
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

            # Auto-heal missing gui stamp if desktop and browser are already running
            if xorg_running and desktop_running and browser and not gui_done:
                try:
                    open("/var/lib/openbot-gui.done", "a").close()
                    gui_done = True
                except Exception:
                    pass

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

        def handle_open_browser(url: str) -> bytes:
            browser = detect_browser()
            if not browser:
                return json.dumps({
                    "exit_code": 1,
                    "stdout": "",
                    "stderr": "No browser installed in VM yet. Wait for desktop setup to finish.",
                }).encode("utf-8") + b"\\n"
            args = [browser]
            if url:
                args.append(url)
            cmd_str = " ".join(subprocess.list2cmdline([a]) for a in args)
            launch = f"DISPLAY=:0 XAUTHORITY=/home/openbot/.Xauthority nohup {cmd_str} >/tmp/openbot-browser.log 2>&1 &"
            try:
                subprocess.Popen(
                    ["su", "-", "openbot", "-c", launch],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                return json.dumps({
                    "exit_code": 0,
                    "stdout": f"Launched {browser}" + (f" ({url})" if url else ""),
                    "stderr": "",
                }).encode("utf-8") + b"\\n"
            except Exception as exc:
                return json.dumps({
                    "exit_code": 1,
                    "stdout": "",
                    "stderr": str(exc),
                }).encode("utf-8") + b"\\n"

        def handle_request(raw: bytes) -> bytes:
            try:
                req = json.loads(raw.decode("utf-8"))
                action = req.get("action")
                if action == "status":
                    return handle_status()
                if action == "open_browser":
                    return handle_open_browser(str(req.get("url") or "").strip())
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
    /// Builds and validates a native `VZVirtualMachineConfiguration`.
    /// Prefers modern `VZEFIBootLoader` (Ubuntu 24.04 ARM64). If a custom `vmlinuz` is present on disk, uses `VZLinuxBootLoader`.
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
            throw AgentVMError.missingBootArtifacts("Disk image rootfs.img not found at \(rootDisk.path). Click \"Install Ubuntu ARM64\".")
        }
        guard hasBootableDisk || useDirectKernel else {
            throw AgentVMError.missingBootArtifacts("Disk rootfs.img is empty (no OS). Click \"Install Ubuntu ARM64\" to download and prepare a bootable Linux image.")
        }

        let vzConfig = VZVirtualMachineConfiguration()

        // CPU & RAM clamped safely to host limits
        let minCPU = VZVirtualMachineConfiguration.minimumAllowedCPUCount
        let maxCPU = VZVirtualMachineConfiguration.maximumAllowedCPUCount
        vzConfig.cpuCount = min(max(config.cpuCount, minCPU), maxCPU)

        let requestedRAM = UInt64(max(1, config.memoryGB)) * 1024 * 1024 * 1024
        let minRAM = VZVirtualMachineConfiguration.minimumAllowedMemorySize
        let maxRAM = VZVirtualMachineConfiguration.maximumAllowedMemorySize
        vzConfig.memorySize = min(max(requestedRAM, minRAM), maxRAM)

        // Boot Loader: modern UEFI (VZEFIBootLoader) or custom kernel (VZLinuxBootLoader)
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

        // Platform with a stable Machine Identifier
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

        // Disks: primary rootfs.img + read-only cloud-init NoCloud ISO (cidata.iso)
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

        // Network (NAT or full isolation) with a stable MAC address so Ubuntu netplan/DHCP keeps enp0s1 across reboots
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

        // VirtioFS shared folders (/workspace + optional read-only Obsidian Vault + Rosetta)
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

        // Serial Console (live Linux boot and cloud-init output)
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

        // Virtio Socket (vsock) for fast RPC between OpenBot on macOS and the agent inside the Linux VM
        vzConfig.socketDevices = [VZVirtioSocketDeviceConfiguration()]

        // Graphical display + keyboard + mouse + SPICE clipboard for Human Takeover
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

    /// Starts the native Linux VM via Apple Virtualization.framework (strictly on the main queue for `VZVirtualMachineView`).
    @MainActor
    public func startVM(config: AgentVMPluginConfig, obsidianVaultPath: String? = nil) async throws {
        guard hasVirtualizationEntitlement() else {
            throw AgentVMError.missingEntitlement
        }
        if let existing = virtualMachine, existing.state == .running || existing.state == .starting {
            throw AgentVMError.alreadyRunning
        }

        let vzConfig = try buildVZConfiguration(config: config, obsidianVaultPath: obsidianVaultPath)
        // Initialization on DispatchQueue.main is required for VZVirtualMachineView
        let vm = VZVirtualMachine(configuration: vzConfig)
        let delegate = VMDelegateBridge()
        delegate.onGuestStop = { [weak self] in
            self?.appendSerialLog("[OpenBot VM] Guest OS shut down.\n")
            self?.cleanupAfterStop()
            self?.onVMStopped?(nil)
        }
        delegate.onStopWithError = { [weak self] error in
            self?.appendSerialLog("[OpenBot VM] VM stopped with error: \(error.localizedDescription)\n")
            self?.cleanupAfterStop()
            self?.onVMStopped?(error.localizedDescription)
        }
        vm.delegate = delegate
        self.vmDelegate = delegate
        self.virtualMachine = vm

        let bootModeLabel = FileManager.default.fileExists(atPath: kernelURL(in: config).path) ? "Direct Kernel" : "UEFI"
        appendSerialLog("[OpenBot VM] Starting \(config.vmName) (\(bootModeLabel), \(vzConfig.cpuCount) vCPU, \(config.memoryGB) GB RAM, network: \(config.networkMode.rawValue))...\n")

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

    /// Pauses the Linux VM in hardware (0% host CPU; all open windows and tabs stay in RAM).
    @MainActor
    public func pauseVM() async throws {
        guard let vm = virtualMachine, vm.state == .running else { return }
        guard vm.canPause else {
            throw AgentVMError.runtimeFailure("Current VM state does not support hardware pause.")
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
        appendSerialLog("[OpenBot VM] Hardware paused (0% CPU). Will wake automatically on next task or screen open.\n")
    }

    /// Instantly resumes the Linux VM from hardware pause (~50 ms).
    @MainActor
    public func resumeVM() async throws {
        guard let vm = virtualMachine, vm.state == .paused else { return }
        guard vm.canResume else {
            throw AgentVMError.runtimeFailure("Cannot resume VM from its current state.")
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
        appendSerialLog("[OpenBot VM] Resumed from pause.\n")
        onVMResumed?()
    }

    /// Stops a running or paused Linux VM.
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
                    // If the guest does not shut down within 3 seconds, force-stop it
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
                    // Fall back to force-stop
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
        appendSerialLog("[OpenBot VM] Virtual machine stopped.\n")
    }

    /// Installs the lightweight desktop environment (XFCE4 + LightDM autologin + Firefox + GUI tools)
    /// directly inside an already running VM over vsock (without reinstalling the Ubuntu image).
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

    /// Launches the installed browser (Firefox / Chromium / Falkon) inside the running Ubuntu GUI desktop.
    public func openBrowserInVM(url: String? = nil) async throws -> AgentVMCommandResult {
        recordActivity()
        let isPaused = await MainActor.run { self.virtualMachine?.state == .paused }
        if isPaused {
            try await resumeVM()
        }
        let isRunning = await MainActor.run { self.virtualMachine?.state == .running }
        guard isRunning else {
            throw AgentVMError.vmNotRunning
        }

        let trimmedURL = url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let escapedURL = trimmedURL.replacingOccurrences(of: "'", with: "'\\''")
        let targetArg = escapedURL.isEmpty ? "" : " '\(escapedURL)'"
        let cmd = """
        BROWSER=$(command -v firefox || command -v chromium || command -v chromium-browser || command -v falkon || command -v epiphany-browser || true)
        if [ -z "$BROWSER" ]; then
          echo "No browser installed yet" >&2
          exit 1
        fi
        su - openbot -c "DISPLAY=:0 XAUTHORITY=/home/openbot/.Xauthority nohup $BROWSER\(targetArg) >/tmp/openbot-browser.log 2>&1 &"
        echo "Launched $BROWSER"
        """
        return try await sendVsockCommand(cmd, cwd: "/home/openbot", timeout: 15)
    }

    /// Restarts the graphical desktop manager (LightDM + XFCE4) inside a running VM without rebooting.
    public func restartDesktopInRunningVM() async throws -> AgentVMCommandResult {
        recordActivity()
        let isPaused = await MainActor.run { self.virtualMachine?.state == .paused }
        if isPaused {
            try await resumeVM()
        }
        let isRunning = await MainActor.run { self.virtualMachine?.state == .running }
        guard isRunning else {
            throw AgentVMError.vmNotRunning
        }
        let cmd = "sudo systemctl restart lightdm && sleep 2 && pgrep -x Xorg >/dev/null"
        return try await sendVsockCommand(cmd, cwd: "/", timeout: 30)
    }

    /// Syncs the latest idempotent desktop setup script & guest agent into an existing running VM
    /// so older provisioned disks stop re-running apt/lightdm on every boot.
    public func syncGuestScriptsInRunningVM() async {
        let isRunning = await MainActor.run { self.virtualMachine?.state == .running }
        guard isRunning else { return }
        let desktopB64 = Data(generateDesktopSetupScript().utf8).base64EncodedString()
        let agentB64 = Data(generateGuestAgentPythonScript().utf8).base64EncodedString()
        let cmd = """
        sudo mkdir -p /opt/openbot && \
        echo '\(desktopB64)' | base64 -d | sudo tee /opt/openbot/openbot-gui-setup.sh >/dev/null && \
        sudo chmod +x /opt/openbot/openbot-gui-setup.sh && \
        echo '\(agentB64)' | base64 -d | sudo tee /opt/openbot/openbot-vm-agent.py >/dev/null && \
        sudo chmod +x /opt/openbot/openbot-vm-agent.py && \
        if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1) && (command -v firefox >/dev/null 2>&1 || command -v falkon >/dev/null 2>&1); then
          sudo touch /var/lib/openbot-gui.done
          printf 'desktop_ready|Ubuntu Desktop (XFCE4) is ready!\\n' | sudo tee /var/lib/openbot-boot-status >/dev/null
        fi
        """
        _ = try? await sendVsockCommand(cmd, cwd: "/", timeout: 15)
    }

    /// Probes real guest OS and graphical desktop readiness (XFCE4 + Xorg + browser) over vsock.
    /// Does not reset the idle timer (so it does not interfere with smart auto-sleep).
    public func probeGuestReadiness(expectGUI: Bool = true) async -> AgentVMGuestStatus {
        let vmState = await MainActor.run { self.virtualMachine?.state }
        switch vmState {
        case .none, .stopped, .stopping, .error:
            return .offline
        case .starting:
            return .bootingSystem(detail: "Starting Apple Virtualization hypervisor and UEFI...")
        case .paused, .pausing, .saving, .restoring, .resuming:
            return .startingDesktop(detail: "Waking virtual machine from pause...")
        case .running:
            break
        @unknown default:
            return .bootingSystem(detail: "Initializing virtual machine...")
        }

        do {
            let responseData = try await sendVsockRawPayload(["action": "status"])
            guard let json = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
                return .bootingSystem(detail: "Waiting for guest vsock agent response...")
            }

            // New status protocol (openbot-vm-agent.py v2)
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
                    return .error(detail.isEmpty ? "Failed to start Xorg/XFCE4." : detail)
                }
                if (bootstrapActive && !guiInstalled) || (bootstrapActive && stage == "installing_desktop") {
                    return .installingDesktop(
                        detail: detail.isEmpty ? "Installing XFCE4 desktop and Firefox browser..." : detail
                    )
                }
                if guiInstalled || stage == "starting_desktop" {
                    return .startingDesktop(
                        detail: detail.isEmpty ? "Starting LightDM and XFCE4 desktop..." : detail
                    )
                }
                if !expectGUI {
                    return .cliOnly(detail: "Interactive desktop is disabled in VM settings.")
                }
                return .cliOnly(detail: "Graphical desktop is not installed in this VM image yet.")
            }

            // Fallback for older openbot-vm-agent.py (without action=status)
            let fallbackCmd = "if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1); then echo READY; elif systemctl is-active --quiet openbot-vm-bootstrap.service; then echo BOOTSTRAPPING; else echo CLI; fi"
            let probe = try await sendVsockRawPayload(["command": fallbackCmd, "cwd": "/", "timeout": 5])
            if let pJson = try JSONSerialization.jsonObject(with: probe) as? [String: Any],
               let out = (pJson["stdout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if out.contains("READY") {
                    return .desktopReady(browserName: nil, toolsInstalling: false)
                }
                if out.contains("BOOTSTRAPPING") {
                    return .installingDesktop(detail: "Setting up XFCE4 desktop and browser...")
                }
                return .cliOnly(detail: "VM is running in console mode. Install GUI or reprovision the VM.")
            }
            return .bootingSystem(detail: "Starting Linux services...")
        } catch {
            return .bootingSystem(detail: "Booting Linux kernel, network, and vsock agent...")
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
        throw AgentVMError.runtimeFailure("Invalid JSON response from the vsock agent inside the VM.")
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

    /// Evaluates the command with CommandRiskEvaluator (if enabled) and executes it inside the Linux VM over vsock.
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
                stderr: "Linux VM control is currently held by the user (Human Takeover). Click \"Return Control to Agent\" to continue.",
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
                    stderr: "Command blocked by Command Risk Guard (\(evaluated.level.displayName)): \(evaluated.summary)",
                    riskAssessment: evaluated
                )
            }
        }

        #if canImport(Virtualization)
        // If the VM is in smart auto-sleep (paused), wake it immediately before running the agent's command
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
                    stderr: "Failed to wake VM from pause: \(error.localizedDescription)",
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
            let result = try await sendVsockCommand(command, cwd: "/workspace", timeout: 120)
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
                stderr: "vsock execution error (if the VM just started, wait 20–40s for cloud-init to finish): \(error.localizedDescription)",
                riskAssessment: assessment
            )
        }
        #else
        return AgentVMCommandResult(
            command: command,
            executed: false,
            exitCode: -1,
            stdout: "",
            stderr: AgentVMError.virtualizationUnavailable.localizedDescription,
            riskAssessment: assessment
        )
        #endif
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
