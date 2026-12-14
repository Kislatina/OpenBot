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
        case .running: "Running (Virtualization.framework)"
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

    /// True only when the guest agent inside Linux has responded over vsock.
    public var isAgentReady: Bool {
        switch self {
        case .installingDesktop, .startingDesktop, .desktopReady, .cliOnly:
            return true
        case .offline, .bootingSystem, .error:
            return false
        }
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

public enum AgentVMDiskHealth: Equatable, Sendable {
    case missing
    case validDirectKernel
    case validUEFI
    case missingKernelOrInitrd(String)
    case corrupted(String)

    public var isBootable: Bool {
        switch self {
        case .validDirectKernel, .validUEFI:
            return true
        default:
            return false
        }
    }
}

public struct AgentVMGuestProbeResult: Equatable, Sendable {
    public let status: AgentVMGuestStatus
    public let agentResponded: Bool
    public let vsockErrorCode: Int?

    public init(status: AgentVMGuestStatus, agentResponded: Bool, vsockErrorCode: Int? = nil) {
        self.status = status
        self.agentResponded = agentResponded
        self.vsockErrorCode = vsockErrorCode
    }
}

public struct AgentVMHostReadiness: Equatable, Sendable {
    public let virtualizationSupported: Bool
    public let architectureSupported: Bool
    public let entitlementPresent: Bool
    public let hostCPUCount: Int
    public let hostMemoryGB: Int
    public let rosettaAvailable: Bool
    public let qemuImgPath: String?
    public let availableDiskSpaceMB: Int?
    public let storagePrepared: Bool
    public let kernelPresent: Bool
    public let initrdPresent: Bool
    public let rootDiskPresent: Bool
    public let bootableOSImagePresent: Bool
    public let cloudInitISOPresent: Bool
    public let workspacePresent: Bool
    public let diskHealth: AgentVMDiskHealth

    public static let minimumProvisionDiskSpaceMB: Int = 4096
    public static let minimumBootDiskSpaceMB: Int = 256

    /// VM is ready to boot when the Mac supports Virtualization + entitlement + a validated disk/kernel set.
    public var readyToBoot: Bool {
        virtualizationSupported
            && architectureSupported
            && entitlementPresent
            && diskHealth.isBootable
    }

    /// True on a clean profile where no `rootfs.img` exists yet and host prerequisites are satisfied.
    public var needsInitialProvisioning: Bool {
        guard virtualizationSupported, architectureSupported, entitlementPresent else { return false }
        if case .missing = diskHealth {
            if let freeMB = availableDiskSpaceMB, freeMB < Self.minimumProvisionDiskSpaceMB {
                return false
            }
            return true
        }
        return false
    }

    /// True when a valid existing ext4 disk is present and only direct-kernel boot files (`vmlinuz`/`initrd.img`) are missing.
    public var canAutoRepairBootFiles: Bool {
        guard virtualizationSupported, architectureSupported, entitlementPresent else { return false }
        if case .missingKernelOrInitrd = diskHealth {
            if let freeMB = availableDiskSpaceMB, freeMB < Self.minimumBootDiskSpaceMB {
                return false
            }
            return true
        }
        return false
    }

    /// Concrete human-readable reason why the VM cannot start or auto-provision, or `nil` if start/provisioning can proceed.
    public var blockingReason: String? {
        if !architectureSupported {
            return "This Mac is not Apple Silicon (arm64). OpenBot's Linux VM requires an Apple Silicon Mac."
        }
        if !virtualizationSupported {
            return "Apple Virtualization.framework is unavailable on this Mac."
        }
        if !entitlementPresent {
            return "Missing `com.apple.security.virtualization` entitlement. Launch the signed `OpenBot.app` bundle rather than running an unsigned binary."
        }
        if hostMemoryGB < 4 {
            return "This Mac has only \(hostMemoryGB) GB of RAM; at least 4 GB of host memory is required to run the Linux VM."
        }
        switch diskHealth {
        case .corrupted(let reason):
            return reason
        case .missing:
            if let freeMB = availableDiskSpaceMB, freeMB < Self.minimumProvisionDiskSpaceMB {
                return "Not enough free disk space to prepare the Ubuntu Linux VM image (\(freeMB) MB available, at least \(Self.minimumProvisionDiskSpaceMB) MB required)."
            }
            return nil
        case .missingKernelOrInitrd:
            if let freeMB = availableDiskSpaceMB, freeMB < Self.minimumBootDiskSpaceMB {
                return "Not enough free disk space to download Linux VM boot files (\(freeMB) MB available, at least \(Self.minimumBootDiskSpaceMB) MB required)."
            }
            return nil
        case .validDirectKernel, .validUEFI:
            if let freeMB = availableDiskSpaceMB, freeMB < Self.minimumBootDiskSpaceMB {
                return "Not enough free disk space to boot the Linux VM (\(freeMB) MB available, at least \(Self.minimumBootDiskSpaceMB) MB required)."
            }
            return nil
        }
    }

    public init(
        virtualizationSupported: Bool,
        architectureSupported: Bool = true,
        entitlementPresent: Bool = true,
        hostCPUCount: Int,
        hostMemoryGB: Int,
        rosettaAvailable: Bool,
        qemuImgPath: String? = nil,
        availableDiskSpaceMB: Int? = nil,
        storagePrepared: Bool,
        kernelPresent: Bool,
        initrdPresent: Bool,
        rootDiskPresent: Bool,
        bootableOSImagePresent: Bool = false,
        cloudInitISOPresent: Bool = false,
        workspacePresent: Bool,
        diskHealth: AgentVMDiskHealth? = nil
    ) {
        self.virtualizationSupported = virtualizationSupported
        self.architectureSupported = architectureSupported
        self.entitlementPresent = entitlementPresent
        self.hostCPUCount = hostCPUCount
        self.hostMemoryGB = hostMemoryGB
        self.rosettaAvailable = rosettaAvailable
        self.qemuImgPath = qemuImgPath
        self.availableDiskSpaceMB = availableDiskSpaceMB
        self.storagePrepared = storagePrepared
        self.kernelPresent = kernelPresent
        self.initrdPresent = initrdPresent
        self.rootDiskPresent = rootDiskPresent
        self.bootableOSImagePresent = bootableOSImagePresent
        self.cloudInitISOPresent = cloudInitISOPresent
        self.workspacePresent = workspacePresent
        if let diskHealth {
            self.diskHealth = diskHealth
        } else if kernelPresent && rootDiskPresent {
            self.diskHealth = .validDirectKernel
        } else if bootableOSImagePresent {
            self.diskHealth = .validUEFI
        } else if rootDiskPresent {
            self.diskHealth = .corrupted("Existing VM disk image is not bootable.")
        } else {
            self.diskHealth = .missing
        }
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

public enum AgentVMError: Error, LocalizedError, Equatable, Sendable {
    case virtualizationUnavailable
    case incompatibleHost(String)
    case missingEntitlement
    case insufficientDiskSpace(requiredMB: Int, availableMB: Int, path: String)
    case corruptedImage(String)
    case missingBootArtifacts(String)
    case configurationInvalid(String)
    case vmNotRunning
    case alreadyRunning
    case imageDownloadFailed(String)
    case imageVerificationFailed(String)
    case guestAgentUnresponsive(String)
    case runtimeFailure(String)

    /// True when automatic retries cannot resolve the failure without user intervention.
    public var isPermanentForAutoRetry: Bool {
        switch self {
        case .virtualizationUnavailable,
             .incompatibleHost,
             .missingEntitlement,
             .insufficientDiskSpace,
             .corruptedImage,
             .imageVerificationFailed,
             .configurationInvalid:
            return true
        case .missingBootArtifacts,
             .vmNotRunning,
             .alreadyRunning,
             .imageDownloadFailed,
             .guestAgentUnresponsive,
             .runtimeFailure:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .virtualizationUnavailable:
            return "Apple Virtualization.framework is unavailable on this Mac."
        case .incompatibleHost(let reason):
            return reason
        case .missingEntitlement:
            return "Missing `com.apple.security.virtualization` entitlement. Launch the app via the signed `OpenBot.app` (`scripts/build-app.sh`) rather than an unsigned binary."
        case .insufficientDiskSpace(let requiredMB, let availableMB, let path):
            return "Insufficient free disk space at \(path): \(availableMB) MB available, at least \(requiredMB) MB required."
        case .corruptedImage(let reason):
            return reason
        case .missingBootArtifacts(let details):
            return "Missing Linux image files required to boot the VM: \(details)"
        case .configurationInvalid(let reason):
            return "Invalid VM configuration: \(reason)"
        case .vmNotRunning:
            return "Linux VM is not running. Start the VM first."
        case .alreadyRunning:
            return "Linux VM is already running."
        case .imageDownloadFailed(let reason):
            return "Failed to download or prepare the Linux VM image: \(reason)"
        case .imageVerificationFailed(let reason):
            return "Ubuntu image verification failed: \(reason)"
        case .guestAgentUnresponsive(let reason):
            return reason
        case .runtimeFailure(let msg):
            return "Virtual machine error: \(msg)"
        }
    }
}

#if canImport(Virtualization)
/// Confine connection timeout and late callbacks to the VM's main queue.
private final class VsockConnectGate: @unchecked Sendable {
    private var waiting = true
    func claim() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        defer { waiting = false }
        return waiting
    }
}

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

/// Isolated Linux VM plugin for the agent built on native Apple Virtualization.framework (Direct Kernel + UEFI fallback + Cloud-Init).
/// Automatically downloads the official Ubuntu 24.04 LTS ARM64 root filesystem tarball, kernel, and initrd
/// using only built-in macOS tools (no external `qemu-img` required), applies cloud-init (`cidata.iso`),
/// mounts VirtioFS `/workspace`, and launches `openbot-vm-agent.py` over `AF_VSOCK`.
public final class AgentVMPlugin: @unchecked Sendable {
    public static let vsockAgentPort: UInt32 = 5123
    public static let defaultUbuntuARM64ImageURL = "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-arm64.tar.gz"
    public static let defaultUbuntuARM64KernelURL = "https://cloud-images.ubuntu.com/noble/current/unpacked/noble-server-cloudimg-arm64-vmlinuz-generic"
    public static let defaultUbuntuARM64InitrdURL = "https://cloud-images.ubuntu.com/noble/current/unpacked/noble-server-cloudimg-arm64-initrd-generic"
    public static let minimumProvisionDiskSpaceBytes: UInt64 = UInt64(AgentVMHostReadiness.minimumProvisionDiskSpaceMB) * 1024 * 1024
    public static let minimumBootDiskSpaceBytes: UInt64 = UInt64(AgentVMHostReadiness.minimumBootDiskSpaceMB) * 1024 * 1024

    #if canImport(Virtualization)
    private var virtualMachine: VZVirtualMachine?
    private var vmDelegate: VMDelegateBridge?
    private var serialReadPipe: Pipe?
    private var serialWritePipe: Pipe?
    #endif

    private let logLock = NSLock()
    private var serialLogBuffer: String = ""
    private var serialLogFileURL: URL?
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
    /// with consistent non-truncated file size, rather than an empty or truncated file.
    public func isBootableDiskImage(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
              fileSize >= 1024 * 1024,
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 1024), header.count >= 604 else {
            return false
        }
        let gptMagic = Data("EFI PART".utf8)
        if header[512..<520] == gptMagic {
            let headerSize = readUInt32LE(header, offset: 524)
            let myLBA = readUInt64LE(header, offset: 536)
            let firstUsableLBA = readUInt64LE(header, offset: 552)
            let lastUsableLBA = readUInt64LE(header, offset: 560)
            let partEntriesLBA = readUInt64LE(header, offset: 584)
            let numPartEntries = readUInt32LE(header, offset: 592)
            let sizeOfPartEntry = readUInt32LE(header, offset: 596)
            guard headerSize >= 92, headerSize <= 512,
                  myLBA == 1,
                  firstUsableLBA > 1,
                  lastUsableLBA > firstUsableLBA,
                  numPartEntries > 0,
                  sizeOfPartEntry >= 128 else {
                return false
            }
            let minBytes = (lastUsableLBA + 1).multipliedReportingOverflow(by: 512)
            guard !minBytes.overflow, fileSize >= minBytes.partialValue else {
                return false
            }
            let entriesOffset = partEntriesLBA.multipliedReportingOverflow(by: 512)
            guard !entriesOffset.overflow,
                  (try? handle.seek(toOffset: entriesOffset.partialValue)) != nil,
                  let entriesData = try? handle.read(upToCount: Int(min(UInt32(16), numPartEntries) * sizeOfPartEntry)),
                  entriesData.count >= Int(sizeOfPartEntry) else {
                return false
            }
            let countToCheck = entriesData.count / Int(sizeOfPartEntry)
            let hasAnyPartition = (0..<countToCheck).contains { idx in
                let start = idx * Int(sizeOfPartEntry)
                return entriesData[start..<(start + 16)].contains(where: { $0 != 0 })
            }
            return hasAnyPartition
        }
        let hasMBRSignature = header[510] == 0x55 && header[511] == 0xAA
        if hasMBRSignature {
            // Require at least one non-empty MBR partition entry (offsets 446, 462, 478, 494)
            let hasPartition = (0..<4).contains { idx in
                let base = 446 + idx * 16
                let partType = header[base + 4]
                let sectors = readUInt32LE(header, offset: base + 12)
                return partType != 0 && sectors > 0
            }
            return hasPartition
        }
        return false
    }

    /// Checks whether `rootfs.img` starts with a valid, non-truncated ext4 superblock (`0xEF53` at offset 1080).
    public func isValidExt4Image(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
              fileSize >= 1024 * 1024,
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 2048), header.count >= 1120 else {
            return false
        }
        // ext4 superblock starts at offset 1024: s_blocks_count_lo at +4, s_log_block_size at +24, s_magic at +56
        let magic = UInt16(header[1080]) | (UInt16(header[1081]) << 8)
        guard magic == 0xEF53 else { return false }
        let logBlockSize = readUInt32LE(header, offset: 1048)
        guard logBlockSize <= 6 else { return false }
        let blocksLo = readUInt32LE(header, offset: 1028)
        guard blocksLo > 0 else { return false }
        let blockSize = UInt64(1024) << UInt64(logBlockSize)
        let minFSBytes = UInt64(blocksLo).multipliedReportingOverflow(by: blockSize)
        guard !minFSBytes.overflow, fileSize >= minFSBytes.partialValue else {
            return false
        }
        return true
    }

    /// Checks whether `vmlinuz` is a valid uncompressed ARM64 Linux kernel `Image` (magic `"ARMd"` at offset 56).
    public func isValidARM64Kernel(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
              fileSize >= 1024 * 1024,
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 64), header.count >= 60 else {
            return false
        }
        return header[56..<60] == Data("ARMd".utf8)
    }

    /// Returns available disk capacity (in bytes) on the volume containing `path` (or its nearest existing ancestor).
    public func availableDiskSpaceBytes(at url: URL) -> UInt64? {
        let fm = FileManager.default
        var probe = url
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
                return UInt64(important)
            }
            if let standard = values.volumeAvailableCapacity, standard >= 0 {
                return UInt64(standard)
            }
        }
        return nil
    }

    public func ensureSufficientDiskSpace(at url: URL, requiredBytes: UInt64) throws {
        guard let available = availableDiskSpaceBytes(at: url) else { return }
        if available < requiredBytes {
            let reqMB = Int((requiredBytes + (1024 * 1024 - 1)) / (1024 * 1024))
            let availMB = Int(available / (1024 * 1024))
            throw AgentVMError.insufficientDiskSpace(requiredMB: reqMB, availableMB: availMB, path: url.path)
        }
    }

    /// Evaluates disk and boot artifact integrity without mutating or deleting any user files.
    public func inspectDiskHealth(config: AgentVMPluginConfig) -> AgentVMDiskHealth {
        let fm = FileManager.default
        let diskURL = rootDiskURL(in: config)
        let kernel = kernelURL(in: config)
        let initrd = initrdURL(in: config)

        guard fm.fileExists(atPath: diskURL.path) else {
            return .missing
        }

        let attrs = try? fm.attributesOfItem(atPath: diskURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        if fileSize == 0 {
            return .corrupted("Existing Linux VM disk image at \(diskURL.path) is empty (0 bytes). OpenBot preserved your file untouched; inspect or reinstall manually in Linux VM settings.")
        }

        let hasGPTOrMBR = isBootableDiskImage(at: diskURL)
        let hasExt4 = isValidExt4Image(at: diskURL)

        guard hasGPTOrMBR || hasExt4 else {
            return .corrupted("Existing Linux VM disk image at \(diskURL.path) is corrupted or unbootable (no valid GPT/MBR partition table or ext4 filesystem). OpenBot preserved your disk untouched; inspect or reinstall manually in Linux VM settings.")
        }

        let kernelExists = fm.fileExists(atPath: kernel.path)
        if kernelExists {
            guard isValidARM64Kernel(at: kernel) else {
                return .corrupted("Linux VM kernel at \(kernel.path) is corrupted or not an uncompressed ARM64 Linux Image. OpenBot preserved your disk untouched; inspect or reinstall manually in Linux VM settings.")
            }
            if fm.fileExists(atPath: initrd.path) {
                let initrdSize = ((try? fm.attributesOfItem(atPath: initrd.path))?[.size] as? NSNumber)?.uint64Value ?? 0
                if initrdSize < 64 * 1024 {
                    return .corrupted("Linux VM initrd at \(initrd.path) is corrupted or truncated (\(initrdSize) bytes). OpenBot preserved your disk untouched; inspect or reinstall manually in Linux VM settings.")
                }
            }
            return .validDirectKernel
        }

        if hasGPTOrMBR {
            return .validUEFI
        }

        // Valid raw ext4 image without vmlinuz: boot files can be restored without touching rootfs.img.
        return .missingKernelOrInitrd("Linux kernel (vmlinuz) is missing for the raw ext4 disk at \(diskURL.path).")
    }

    public func inspectReadiness(config: AgentVMPluginConfig) -> AgentVMHostReadiness {
        let fm = FileManager.default
        let hostCPUs = ProcessInfo.processInfo.processorCount
        let hostRAMGB = max(1, Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)))

        var vzSupported = false
        var archSupported = false
        var rosettaReady = false
        #if arch(arm64)
        archSupported = true
        #endif
        #if canImport(Virtualization)
        vzSupported = true
        #if arch(arm64)
        let availability = VZLinuxRosettaDirectoryShare.availability
        rosettaReady = (availability == .installed)
        #endif
        #endif

        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        let diskURL = rootDiskURL(in: config)
        let rootExists = fm.fileExists(atPath: diskURL.path)
        let health = inspectDiskHealth(config: config)
        let bootableOS = rootExists && isBootableDiskImage(at: diskURL)
        let availMB = availableDiskSpaceBytes(at: storageDir).map { Int($0 / (1024 * 1024)) }

        return AgentVMHostReadiness(
            virtualizationSupported: vzSupported,
            architectureSupported: archSupported,
            entitlementPresent: hasVirtualizationEntitlement(),
            hostCPUCount: hostCPUs,
            hostMemoryGB: hostRAMGB,
            rosettaAvailable: rosettaReady,
            qemuImgPath: findQemuImgPath(),
            availableDiskSpaceMB: availMB,
            storagePrepared: fm.fileExists(atPath: bootstrapScriptURL(in: config).path),
            kernelPresent: isValidARM64Kernel(at: kernelURL(in: config)),
            initrdPresent: fm.fileExists(atPath: initrdURL(in: config).path),
            rootDiskPresent: rootExists,
            bootableOSImagePresent: bootableOS || health == .validDirectKernel,
            cloudInitISOPresent: fm.fileExists(atPath: cloudInitISOURL(in: config).path),
            workspacePresent: fm.fileExists(atPath: config.sharedWorkspacePath),
            diskHealth: health
        )
    }

    private func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private func readUInt64LE(_ data: Data, offset: Int) -> UInt64 {
        UInt64(readUInt32LE(data, offset: offset))
            | (UInt64(readUInt32LE(data, offset: offset + 4)) << 32)
    }

    // MARK: - Storage, Cloud-Init ISO & Official Ubuntu ARM64 Image Download

    /// Creates VM directories, shared workspace, provisioning scripts, and NoCloud ISO (`cidata.iso`) for cloud-init.
    /// When `createPlaceholderDisk` is `true` and `rootfs.img` does not exist yet, creates a sparse placeholder
    /// (never overwriting an existing disk). Runtime auto-boot passes `createPlaceholderDisk: false`.
    public func prepareStorageAndScripts(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil,
        createPlaceholderDisk: Bool = true
    ) throws -> AgentVMPreparedArtifacts {
        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        let workspaceDir = URL(fileURLWithPath: config.sharedWorkspacePath, isDirectory: true)

        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        // Create sparse raw disk image only if requested and it does not exist yet
        let diskURL = rootDiskURL(in: config)
        if createPlaceholderDisk && !fm.fileExists(atPath: diskURL.path) {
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
        let isoURL = try buildCloudInitSeedISO(config: config, userData: cloudInitContent)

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

    /// Downloads a small metadata file (`build-info.txt`, `SHA256SUMS`, `SHA256SUMS.gpg`) to a temporary path and returns its bytes.
    private func downloadSmallMetadataFile(
        from urlString: String,
        in storageDir: URL,
        tempName: String
    ) async throws -> Data {
        let fm = FileManager.default
        let tmp = storageDir.appendingPathComponent(".\(tempName)-\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tmp) }
        let exitCode = try await runCommandStreaming(
            executable: "/usr/bin/curl",
            arguments: ["-fsSL", "--retry", "2", "--connect-timeout", "15", "--max-time", "60", "-o", tmp.path, urlString],
            onOutput: nil
        )
        guard exitCode == 0 else {
            throw AgentVMError.imageDownloadFailed("Could not download \(urlString) (curl exit code \(exitCode)).")
        }
        return try Data(contentsOf: tmp)
    }

    /// Resolves `/current/` Ubuntu cloud-image URLs to a concrete immutable `/<serial>/` release via `unpacked/build-info.txt`
    /// so that rootfs, kernel, and initrd are guaranteed to come from the exact same release.
    private func resolvePinnedUbuntuRelease(
        imageURLString: String?,
        kernelURLString: String,
        initrdURLString: String,
        storageDir: URL,
        onProgress: (@Sendable (String) -> Void)?
    ) async throws -> (imageURL: URL?, kernelURL: URL, initrdURL: URL, serial: String?) {
        guard let rawKernelURL = URL(string: kernelURLString),
              let rawInitrdURL = URL(string: initrdURLString) else {
            throw AgentVMError.configurationInvalid("Invalid Linux kernel or initrd URL.")
        }
        let rawImageURL: URL?
        if let imageURLString {
            guard let parsed = URL(string: imageURLString) else {
                throw AgentVMError.configurationInvalid("Invalid Ubuntu image URL: \(imageURLString)")
            }
            rawImageURL = parsed
        } else {
            rawImageURL = nil
        }

        let bootDir = rawKernelURL.deletingLastPathComponent()
        let buildInfoURL = bootDir.appendingPathComponent("build-info.txt")
        let needsPinning = (imageURLString?.contains("/current/") == true)
            || kernelURLString.contains("/current/")
            || initrdURLString.contains("/current/")

        var resolvedSerial: String?
        if let buildInfoData = try? await downloadSmallMetadataFile(
            from: buildInfoURL.absoluteString,
            in: storageDir,
            tempName: "build-info"
        ), let buildInfoText = String(data: buildInfoData, encoding: .utf8) {
            resolvedSerial = UbuntuImageVerifier.parseBuildInfoSerial(buildInfoText)
        }

        if needsPinning {
            guard let serial = resolvedSerial else {
                throw AgentVMError.imageVerificationFailed(
                    "Could not resolve a pinned Ubuntu release serial from \(buildInfoURL.absoluteString); refusing to download unpinned /current/ files that could mix releases. Existing VM disk and task queue were preserved."
                )
            }
            onProgress?("Pinned Ubuntu 24.04 release \(serial)...")
            appendSerialLog("[OpenBot VM] Pinned Ubuntu release serial=\(serial)\n")
            let pinnedKernel = URL(string: UbuntuImageVerifier.pinCurrentReleaseURL(kernelURLString, serial: serial))!
            let pinnedInitrd = URL(string: UbuntuImageVerifier.pinCurrentReleaseURL(initrdURLString, serial: serial))!
            let pinnedImage = imageURLString.flatMap { URL(string: UbuntuImageVerifier.pinCurrentReleaseURL($0, serial: serial)) }

            // Re-verify build-info.txt at the pinned serial URL matches the exact same serial.
            let pinnedBuildInfoURL = pinnedKernel.deletingLastPathComponent().appendingPathComponent("build-info.txt")
            let pinnedInfoData = try await downloadSmallMetadataFile(
                from: pinnedBuildInfoURL.absoluteString,
                in: storageDir,
                tempName: "pinned-build-info"
            )
            let pinnedInfoSerial = String(data: pinnedInfoData, encoding: .utf8)
                .flatMap(UbuntuImageVerifier.parseBuildInfoSerial)
            guard pinnedInfoSerial == serial else {
                throw AgentVMError.imageVerificationFailed(
                    "Pinned Ubuntu release verification failed: expected serial \(serial), got \(pinnedInfoSerial ?? "none"). Existing VM disk and task queue were preserved."
                )
            }
            return (pinnedImage, pinnedKernel, pinnedInitrd, serial)
        }

        return (rawImageURL, rawKernelURL, rawInitrdURL, resolvedSerial)
    }

    /// Downloads `SHA256SUMS` and `SHA256SUMS.gpg` from `directoryURL`, verifies the OpenPGP signature
    /// against the pinned official Ubuntu signing key, and returns the parsed `[filename: sha256]` manifest.
    private func fetchAndVerifySignedManifest(
        in directoryURL: URL,
        storageDir: URL,
        verifier: UbuntuImageVerifier,
        label: String
    ) async throws -> [String: String] {
        let sumsURL = directoryURL.appendingPathComponent("SHA256SUMS")
        let sigURL = directoryURL.appendingPathComponent("SHA256SUMS.gpg")

        let sumsData: Data
        do {
            sumsData = try await downloadSmallMetadataFile(from: sumsURL.absoluteString, in: storageDir, tempName: "SHA256SUMS")
        } catch {
            throw AgentVMError.imageVerificationFailed(
                "Could not download official \(label) SHA256SUMS from \(sumsURL.absoluteString). Refusing to install unverified Ubuntu files. Existing VM disk and task queue were preserved."
            )
        }

        let sigData: Data
        do {
            sigData = try await downloadSmallMetadataFile(from: sigURL.absoluteString, in: storageDir, tempName: "SHA256SUMS.gpg")
        } catch {
            throw AgentVMError.imageVerificationFailed(
                "Could not download official \(label) PGP signature from \(sigURL.absoluteString). Refusing to install unverified Ubuntu files. Existing VM disk and task queue were preserved."
            )
        }

        let verifiedSig = try verifier.verifyDetachedSignature(
            data: sumsData,
            signature: sigData,
            contextLabel: label
        )
        appendSerialLog("[OpenBot VM] Verified PGP signature for \(label) SHA256SUMS (key=\(verifiedSig.issuerFingerprintHex ?? verifiedSig.issuerKeyIDHex ?? "trusted"), hash=\(verifiedSig.hashAlgorithmName)).\n")

        guard let sumsText = String(data: sumsData, encoding: .utf8) else {
            throw AgentVMError.imageVerificationFailed("Signed \(label) SHA256SUMS is not valid UTF-8.")
        }
        return try UbuntuImageVerifier.parseSHA256SUMS(sumsText)
    }

    /// Downloads and verifies kernel (`vmlinuz`) and `initrd.img` into staged temporary files (`vmlinuz.new`, `initrd.img.new`).
    /// Does not modify existing `vmlinuz` or `initrd.img` on disk; caller commits atomically after all artifacts succeed.
    private func stageVerifiedKernelAndInitrd(
        kernelURL: URL,
        initrdURL: URL,
        bootManifest: [String: String],
        storageDir: URL,
        needKernel: Bool,
        needInitrd: Bool,
        stagedKernelURL: URL,
        stagedInitrdURL: URL,
        onProgress: (@Sendable (String) -> Void)?
    ) async throws {
        let fm = FileManager.default
        let kernelName = kernelURL.lastPathComponent
        let initrdName = initrdURL.lastPathComponent

        // Fail fast if either required file is missing from the signed SHA256SUMS manifest.
        if needKernel && bootManifest[kernelName] == nil {
            throw AgentVMError.imageVerificationFailed(
                "Signed official SHA256SUMS does not list Linux kernel (\(kernelName)); refusing to install an unverified kernel. Existing VM disk and task queue were preserved."
            )
        }
        if needInitrd && bootManifest[initrdName] == nil {
            throw AgentVMError.imageVerificationFailed(
                "Signed official SHA256SUMS does not list Linux initrd (\(initrdName)); refusing to install an unverified initrd. Existing VM disk and task queue were preserved."
            )
        }

        if needKernel {
            let gzPart = storageDir.appendingPathComponent("vmlinuz.gz.part")
            defer { try? fm.removeItem(at: gzPart) }
            onProgress?("Downloading Ubuntu 24.04 ARM64 Linux kernel (~18 MB)...")
            appendSerialLog("[OpenBot VM] Downloading kernel \(kernelURL.absoluteString)...\n")
            let exitCode = try await runCommandStreaming(
                executable: "/usr/bin/curl",
                arguments: ["-fL", "--retry", "2", "--connect-timeout", "15", "--max-time", "180", "-o", gzPart.path, kernelURL.absoluteString]
            ) { chunk in
                if let pct = Self.extractLastPercentage(from: chunk) {
                    onProgress?("Downloading Linux kernel: \(pct)")
                }
            }
            guard exitCode == 0 else {
                throw AgentVMError.imageDownloadFailed("Could not download Linux kernel from \(kernelURL.absoluteString) (curl exit code \(exitCode)). Check network connectivity.")
            }

            onProgress?("Verifying Linux kernel SHA-256 signature...")
            try UbuntuImageVerifier.verifyFile(
                at: gzPart,
                expectedFilename: kernelName,
                signedManifest: bootManifest,
                artifactLabel: "Linux kernel"
            )

            // Decompress gzipped Ubuntu ARM64 vmlinuz to raw ARM64 Image if needed
            let head = (try? FileHandle(forReadingFrom: gzPart).read(upToCount: 2)) ?? Data()
            try? fm.removeItem(at: stagedKernelURL)
            if head.count >= 2 && head[0] == 0x1F && head[1] == 0x8B {
                onProgress?("Decompressing Linux kernel...")
                let gunzipExit = try await runDecompressToFile(sourceURL: gzPart, destinationURL: stagedKernelURL)
                guard gunzipExit == 0 else {
                    throw AgentVMError.imageDownloadFailed("Failed to decompress Linux kernel (gunzip exit code \(gunzipExit)).")
                }
            } else {
                try fm.moveItem(at: gzPart, to: stagedKernelURL)
            }

            guard isValidARM64Kernel(at: stagedKernelURL) else {
                throw AgentVMError.imageDownloadFailed("Downloaded Linux kernel is corrupted or not a valid ARM64 Linux Image.")
            }
        }

        if needInitrd {
            let initrdPart = storageDir.appendingPathComponent("initrd.img.part")
            defer { try? fm.removeItem(at: initrdPart) }
            onProgress?("Downloading Ubuntu 24.04 ARM64 initrd (~28 MB)...")
            appendSerialLog("[OpenBot VM] Downloading initrd \(initrdURL.absoluteString)...\n")
            let exitCode = try await runCommandStreaming(
                executable: "/usr/bin/curl",
                arguments: ["-fL", "--retry", "2", "--connect-timeout", "15", "--max-time", "180", "-o", initrdPart.path, initrdURL.absoluteString]
            ) { chunk in
                if let pct = Self.extractLastPercentage(from: chunk) {
                    onProgress?("Downloading Linux initrd: \(pct)")
                }
            }
            guard exitCode == 0 else {
                throw AgentVMError.imageDownloadFailed("Could not download Linux initrd from \(initrdURL.absoluteString) (curl exit code \(exitCode)). Check network connectivity.")
            }

            onProgress?("Verifying Linux initrd SHA-256 signature...")
            try UbuntuImageVerifier.verifyFile(
                at: initrdPart,
                expectedFilename: initrdName,
                signedManifest: bootManifest,
                artifactLabel: "Linux initrd"
            )

            let partSize = ((try? fm.attributesOfItem(atPath: initrdPart.path))?[.size] as? NSNumber)?.uint64Value ?? 0
            guard partSize >= 64 * 1024 else {
                throw AgentVMError.imageDownloadFailed("Downloaded Linux initrd is empty or truncated (\(partSize) bytes).")
            }
            try? fm.removeItem(at: stagedInitrdURL)
            try fm.moveItem(at: initrdPart, to: stagedInitrdURL)
        }
    }

    /// Downloads missing ARM64 kernel (`vmlinuz`) and `initrd.img` without ever modifying `rootfs.img`,
    /// verifying both against official PGP-signed `SHA256SUMS` from the same pinned release before installing.
    public func downloadMissingKernelAndInitrd(
        config: AgentVMPluginConfig,
        kernelURLString: String = AgentVMPlugin.defaultUbuntuARM64KernelURL,
        initrdURLString: String = AgentVMPlugin.defaultUbuntuARM64InitrdURL,
        verifier: UbuntuImageVerifier = UbuntuImageVerifier(),
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws {
        #if !arch(arm64)
        throw AgentVMError.incompatibleHost("This Mac is not Apple Silicon (arm64). OpenBot's Linux VM requires an Apple Silicon Mac.")
        #endif
        #if !canImport(Virtualization)
        throw AgentVMError.virtualizationUnavailable
        #endif

        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)
        try ensureSufficientDiskSpace(at: storageDir, requiredBytes: Self.minimumBootDiskSpaceBytes)

        let kernelDst = kernelURL(in: config)
        let initrdDst = initrdURL(in: config)
        let needKernel = !isValidARM64Kernel(at: kernelDst)
        let initrdSize = ((try? fm.attributesOfItem(atPath: initrdDst.path))?[.size] as? NSNumber)?.uint64Value ?? 0
        let needInitrd = initrdSize < 64 * 1024
        guard needKernel || needInitrd else { return }

        let pinned = try await resolvePinnedUbuntuRelease(
            imageURLString: nil,
            kernelURLString: kernelURLString,
            initrdURLString: initrdURLString,
            storageDir: storageDir,
            onProgress: onProgress
        )
        let bootDir = pinned.kernelURL.deletingLastPathComponent().standardized
        guard bootDir == pinned.initrdURL.deletingLastPathComponent().standardized else {
            throw AgentVMError.imageVerificationFailed(
                "Ubuntu kernel and initrd URLs do not belong to the same release directory. Existing VM disk and task queue were preserved."
            )
        }

        onProgress?("Verifying signed Ubuntu boot checksums...")
        let bootManifest = try await fetchAndVerifySignedManifest(
            in: bootDir,
            storageDir: storageDir,
            verifier: verifier,
            label: "Ubuntu boot artifacts"
        )

        let stagedKernel = storageDir.appendingPathComponent("vmlinuz.new")
        let stagedInitrd = storageDir.appendingPathComponent("initrd.img.new")
        defer {
            try? fm.removeItem(at: stagedKernel)
            try? fm.removeItem(at: stagedInitrd)
        }

        try await stageVerifiedKernelAndInitrd(
            kernelURL: pinned.kernelURL,
            initrdURL: pinned.initrdURL,
            bootManifest: bootManifest,
            storageDir: storageDir,
            needKernel: needKernel,
            needInitrd: needInitrd,
            stagedKernelURL: stagedKernel,
            stagedInitrdURL: stagedInitrd,
            onProgress: onProgress
        )

        if needKernel {
            try? fm.removeItem(at: kernelDst)
            try fm.moveItem(at: stagedKernel, to: kernelDst)
        }
        if needInitrd {
            try? fm.removeItem(at: initrdDst)
            try fm.moveItem(at: stagedInitrd, to: initrdDst)
        }
    }

    /// Downloads the official Ubuntu 24.04 LTS ARM64 raw ext4 tarball, kernel, and initrd from the exact same pinned release,
    /// verifies PGP-signed `SHA256SUMS` for all three artifacts before decompressing/extracting/installing,
    /// resizes `rootfs.img` to `config.diskSizeGB`, and builds `cidata.iso`.
    /// Never overwrites or deletes an existing `rootfs.img` unless `allowOverwriteExistingDisk` is explicitly `true`,
    /// and even then preserves the existing disk untouched if any download or signature/checksum verification fails.
    public func downloadAndProvisionLinuxImage(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil,
        imageURL: String = AgentVMPlugin.defaultUbuntuARM64ImageURL,
        kernelURLString: String = AgentVMPlugin.defaultUbuntuARM64KernelURL,
        initrdURLString: String = AgentVMPlugin.defaultUbuntuARM64InitrdURL,
        allowOverwriteExistingDisk: Bool = false,
        verifier: UbuntuImageVerifier = UbuntuImageVerifier(),
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> AgentVMPreparedArtifacts {
        #if !arch(arm64)
        throw AgentVMError.incompatibleHost("This Mac is not Apple Silicon (arm64). OpenBot's Linux VM requires an Apple Silicon Mac.")
        #endif
        #if !canImport(Virtualization)
        throw AgentVMError.virtualizationUnavailable
        #endif

        let fm = FileManager.default
        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        try fm.createDirectory(at: storageDir, withIntermediateDirectories: true)

        let rawDiskURL = rootDiskURL(in: config)
        if !allowOverwriteExistingDisk && fm.fileExists(atPath: rawDiskURL.path) {
            throw AgentVMError.corruptedImage("Refusing to replace existing VM disk image at \(rawDiskURL.path). OpenBot preserved your disk untouched; inspect or reinstall manually in Linux VM settings.")
        }

        try ensureSufficientDiskSpace(at: storageDir, requiredBytes: Self.minimumProvisionDiskSpaceBytes)

        // 1. Pin release serial and verify rootfs, kernel, and initrd all come from the exact same Ubuntu release
        onProgress?("Resolving official Ubuntu 24.04 LTS release...")
        let pinned = try await resolvePinnedUbuntuRelease(
            imageURLString: imageURL,
            kernelURLString: kernelURLString,
            initrdURLString: initrdURLString,
            storageDir: storageDir,
            onProgress: onProgress
        )
        guard let pinnedImageURL = pinned.imageURL else {
            throw AgentVMError.configurationInvalid("Invalid Ubuntu image URL: \(imageURL)")
        }
        try UbuntuImageVerifier.validateSameRelease(
            imageURL: pinnedImageURL,
            kernelURL: pinned.kernelURL,
            initrdURL: pinned.initrdURL,
            bootBuildInfoSerial: pinned.serial
        )

        // 2. Download and cryptographically verify official PGP-signed SHA256SUMS for rootfs AND kernel/initrd
        let rootfsDir = pinnedImageURL.deletingLastPathComponent().standardized
        let bootDir = pinned.kernelURL.deletingLastPathComponent().standardized

        onProgress?("Verifying official Ubuntu PGP signatures...")
        let rootfsManifest = try await fetchAndVerifySignedManifest(
            in: rootfsDir,
            storageDir: storageDir,
            verifier: verifier,
            label: "Ubuntu rootfs"
        )
        let bootManifest: [String: String]
        if bootDir == rootfsDir {
            bootManifest = rootfsManifest
        } else {
            bootManifest = try await fetchAndVerifySignedManifest(
                in: bootDir,
                storageDir: storageDir,
                verifier: verifier,
                label: "Ubuntu kernel/initrd"
            )
        }

        // Cross-check release serial between rootfs manifest and boot build-info.txt
        try UbuntuImageVerifier.validateSameRelease(
            imageURL: pinnedImageURL,
            kernelURL: pinned.kernelURL,
            initrdURL: pinned.initrdURL,
            rootfsManifest: rootfsManifest,
            bootBuildInfoSerial: pinned.serial
        )

        // Fail fast before downloading large files if any of the 3 artifacts is missing from signed SHA256SUMS
        let imageFilename = pinnedImageURL.lastPathComponent
        let kernelFilename = pinned.kernelURL.lastPathComponent
        let initrdFilename = pinned.initrdURL.lastPathComponent
        guard let expectedRootfsHash = rootfsManifest[imageFilename] else {
            throw AgentVMError.imageVerificationFailed(
                "Signed official SHA256SUMS does not list Ubuntu rootfs (\(imageFilename)); refusing to install an unverified image. Existing VM disk and task queue were preserved."
            )
        }
        guard bootManifest[kernelFilename] != nil else {
            throw AgentVMError.imageVerificationFailed(
                "Signed official SHA256SUMS does not list Linux kernel (\(kernelFilename)); refusing to install an unverified kernel. Existing VM disk and task queue were preserved."
            )
        }
        guard bootManifest[initrdFilename] != nil else {
            throw AgentVMError.imageVerificationFailed(
                "Signed official SHA256SUMS does not list Linux initrd (\(initrdFilename)); refusing to install an unverified initrd. Existing VM disk and task queue were preserved."
            )
        }

        // 3. Stage verified kernel + initrd first (small, fails fast if offline or corrupted) without overwriting existing files
        let stagedKernel = storageDir.appendingPathComponent("vmlinuz.new")
        let stagedInitrd = storageDir.appendingPathComponent("initrd.img.new")
        let tarPartURL = storageDir.appendingPathComponent("ubuntu-24.04-arm64-\(expectedRootfsHash.prefix(12)).tar.gz.part")
        let extractDir = storageDir.appendingPathComponent(".ubuntu-extract", isDirectory: true)
        let tempRawURL = storageDir.appendingPathComponent("rootfs.img.new")
        defer {
            try? fm.removeItem(at: stagedKernel)
            try? fm.removeItem(at: stagedInitrd)
            try? fm.removeItem(at: extractDir)
            try? fm.removeItem(at: tempRawURL)
        }

        try await stageVerifiedKernelAndInitrd(
            kernelURL: pinned.kernelURL,
            initrdURL: pinned.initrdURL,
            bootManifest: bootManifest,
            storageDir: storageDir,
            needKernel: true,
            needInitrd: true,
            stagedKernelURL: stagedKernel,
            stagedInitrdURL: stagedInitrd,
            onProgress: onProgress
        )

        // 4. Download official Ubuntu 24.04 LTS ARM64 rootfs tarball (~500 MB, with release-scoped resume support -C -)
        onProgress?("Downloading Ubuntu 24.04 LTS ARM64 (~500 MB)...")
        appendSerialLog("[OpenBot VM] Downloading \(pinnedImageURL.absoluteString)...\n")

        let downloadExit = try await runCommandStreaming(
            executable: "/usr/bin/curl",
            arguments: ["-fL", "--retry", "2", "-C", "-", "--connect-timeout", "15", "--max-time", "600", "-o", tarPartURL.path, pinnedImageURL.absoluteString]
        ) { chunk in
            if let pct = Self.extractLastPercentage(from: chunk) {
                onProgress?("Downloading Ubuntu 24.04 ARM64: \(pct)")
            }
        }
        guard downloadExit == 0 else {
            throw AgentVMError.imageDownloadFailed("Could not download Ubuntu image from \(pinnedImageURL.absoluteString) (curl exit code \(downloadExit)). Check your internet connection.")
        }

        // 5. Verify rootfs tarball SHA-256 against signed SHA256SUMS BEFORE extracting
        onProgress?("Verifying Ubuntu 24.04 ARM64 SHA-256 checksum...")
        do {
            try UbuntuImageVerifier.verifyFile(
                at: tarPartURL,
                expectedFilename: imageFilename,
                signedManifest: rootfsManifest,
                artifactLabel: "Ubuntu rootfs archive"
            )
        } catch {
            try? fm.removeItem(at: tarPartURL)
            throw error
        }
        appendSerialLog("[OpenBot VM] Verified SHA-256 for Ubuntu rootfs, kernel, and initrd\(pinned.serial.map { " (release \($0))" } ?? "").\n")

        // 6. Extract raw ext4 disk image using macOS built-in /usr/bin/tar (no qemu-img required)
        onProgress?("Extracting Ubuntu 24.04 ARM64 root disk...")
        appendSerialLog("[OpenBot VM] Extracting Ubuntu root filesystem...\n")
        try? fm.removeItem(at: extractDir)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let tarExit = try await runCommandStreaming(
            executable: "/usr/bin/tar",
            arguments: ["-xzf", tarPartURL.path, "-C", extractDir.path],
            onOutput: nil
        )
        guard tarExit == 0 else {
            try? fm.removeItem(at: tarPartURL)
            throw AgentVMError.imageDownloadFailed("Failed to extract Ubuntu image archive (tar exit code \(tarExit)). The downloaded archive may be corrupted.")
        }

        let extractedEntries = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)) ?? []
        guard let extractedImg = extractedEntries.first(where: { $0.pathExtension == "img" }) else {
            throw AgentVMError.imageDownloadFailed("Ubuntu archive did not contain a root disk `.img` file.")
        }

        try? fm.removeItem(at: tempRawURL)
        try fm.moveItem(at: extractedImg, to: tempRawURL)

        guard isValidExt4Image(at: tempRawURL) || isBootableDiskImage(at: tempRawURL) else {
            throw AgentVMError.imageDownloadFailed("Extracted Ubuntu disk image failed filesystem validation (neither valid ext4 nor GPT/MBR).")
        }

        // 7. Expand raw disk sparsely to target size (cloud-init resizefs expands ext4 on first boot)
        let targetGB = max(8, config.diskSizeGB)
        let targetBytes = UInt64(targetGB) * 1024 * 1024 * 1024
        let currentSize = ((try? fm.attributesOfItem(atPath: tempRawURL.path))?[.size] as? NSNumber)?.uint64Value ?? 0
        if targetBytes > currentSize {
            onProgress?("Resizing disk to \(targetGB) GB...")
            let handle = try FileHandle(forWritingTo: tempRawURL)
            defer { try? handle.close() }
            try handle.truncate(atOffset: targetBytes)
        }

        // 8. Re-check overwrite guard right before committing verified artifacts
        if !allowOverwriteExistingDisk && fm.fileExists(atPath: rawDiskURL.path) {
            throw AgentVMError.corruptedImage("Refusing to replace existing VM disk image at \(rawDiskURL.path).")
        }
        let kernelDst = kernelURL(in: config)
        let initrdDst = initrdURL(in: config)
        try? fm.removeItem(at: kernelDst)
        try fm.moveItem(at: stagedKernel, to: kernelDst)
        try? fm.removeItem(at: initrdDst)
        try fm.moveItem(at: stagedInitrd, to: initrdDst)
        if allowOverwriteExistingDisk {
            try? fm.removeItem(at: rawDiskURL)
            try? fm.removeItem(at: machineIdentifierURL(in: config))
            try? fm.removeItem(at: networkMACAddressURL(in: config))
        }
        try fm.moveItem(at: tempRawURL, to: rawDiskURL)
        try? fm.removeItem(at: tarPartURL)
        try? fm.removeItem(at: efiVariableStoreURL(in: config))

        // 9. Generate scripts and cloud-init NoCloud ISO (cidata.iso)
        onProgress?("Generating cloud-init (cidata.iso) and agent scripts...")
        let artifacts = try prepareStorageAndScripts(
            config: config,
            obsidianVaultPath: obsidianVaultPath,
            createPlaceholderDisk: false
        )
        appendSerialLog("[OpenBot VM] Ubuntu 24.04 LTS ARM64 image is ready to boot (\(targetGB) GB, Direct Kernel).\n")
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
        """ + "\n"
        // Applied by cloud-init-local BEFORE systemd-networkd starts.
        // Note: on Ubuntu 24.04 (systemd v255), marking the sole NIC `optional: true` causes
        // systemd-networkd-wait-online.service to wait indefinitely for any required link.
        // Using IPv4-only DHCP with MAC identifier and no IPv6 link-local lets wait-online settle in <1s under Apple VZ NAT.
        let networkConfig: String
        if config.networkMode == .nat {
            networkConfig = """
            version: 2
            ethernets:
              openbot-any:
                match:
                  name: "e*"
                dhcp4: true
                dhcp6: false
                dhcp-identifier: mac
                link-local: []
            """ + "\n"
        } else {
            networkConfig = """
            version: 2
            ethernets: {}
            """ + "\n"
        }
        let normalizedUserData = userData.hasSuffix("\n") ? userData : (userData + "\n")
        try metaData.write(to: seedDir.appendingPathComponent("meta-data"), atomically: true, encoding: .utf8)
        try normalizedUserData.write(to: seedDir.appendingPathComponent("user-data"), atomically: true, encoding: .utf8)
        try networkConfig.write(to: seedDir.appendingPathComponent("network-config"), atomically: true, encoding: .utf8)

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
        APT_OPTS="-o Acquire::ForceIPv4=true -o Acquire::http::Dl-Limit=1500 -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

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
            "APT_OPTS=\"-o Acquire::ForceIPv4=true -o Acquire::http::Dl-Limit=1500 -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold\"",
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
        let reader = Data(PublicRead.reader.utf8).base64EncodedString()
        return """
        #!/usr/bin/env python3
        \"\"\"OpenBot VM Guest Exec Agent (AF_VSOCK port \(Self.vsockAgentPort)) with GUI DISPLAY=:0 & live readiness status.\"\"\"
        import json
        import os
        import shutil
        import socket
        import subprocess
        import sys
        import time

        VSOCK_PORT = \(Self.vsockAgentPort)
        VMADDR_CID_ANY = 0xFFFFFFFF

        def sync_host_clock(host_time) -> None:
            try:
                if host_time is None:
                    return
                target = float(host_time)
                if target > 1_700_000_000 and abs(time.time() - target) > 10.0:
                    time.clock_settime(time.CLOCK_REALTIME, target)
            except Exception:
                pass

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

        def wait_for_default_route(timeout: float = 5.0) -> None:
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                try:
                    with open("/proc/net/route", "r", encoding="utf-8") as f:
                        for line in f.readlines()[1:]:
                            cols = line.split()
                            if len(cols) >= 4 and cols[1] == "00000000" and (int(cols[3], 16) & 2):
                                return
                except Exception:
                    return
                time.sleep(0.25)

        def handle_request(raw: bytes) -> bytes:
            try:
                req = json.loads(raw.decode("utf-8"))
                action = req.get("action")
                if action == "status":
                    sync_host_clock(req.get("host_time"))
                    return handle_status()
                if action == "public_read":
                    wait_for_default_route(5.0)
                    import base64
                    code = base64.b64decode("\(reader)").decode()
                    result = subprocess.run(
                        ["/usr/bin/python3", "-I", "-B", "-S", "-c", code],
                        input=raw, cwd="/", env={}, capture_output=True, timeout=20,
                        user="nobody", group="nogroup", extra_groups=[])
                    if result.returncode != 0 and not getattr(result, "stdout", None):
                        return b'{"error":"public read unavailable"}\\n'
                    return result.stdout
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
        After=local-fs.target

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
        Nice=15
        IOSchedulingClass=idle
        ExecStartPre=/bin/sleep 15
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
              dhcp6: false
              dhcp-identifier: mac
              link-local: []
        """ + "\n"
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
          - systemctl mask systemd-networkd-wait-online.service || true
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
    /// Uses `VZLinuxBootLoader` when a validated `vmlinuz` is present (standard Direct Kernel path),
    /// or `VZEFIBootLoader` when booting an existing valid UEFI GPT/MBR disk image.
    public func buildVZConfiguration(
        config: AgentVMPluginConfig,
        obsidianVaultPath: String? = nil,
        publicReadOnly: Bool = false
    ) throws -> VZVirtualMachineConfiguration {
        #if !arch(arm64)
        throw AgentVMError.incompatibleHost("This Mac is not Apple Silicon (arm64). OpenBot's Linux VM requires an Apple Silicon Mac.")
        #endif

        let storageDir = URL(fileURLWithPath: config.vmStoragePath, isDirectory: true)
        try ensureSufficientDiskSpace(at: storageDir, requiredBytes: Self.minimumBootDiskSpaceBytes)

        let kernel = kernelURL(in: config)
        let initrd = initrdURL(in: config)
        let rootDisk = rootDiskURL(in: config)
        let health = inspectDiskHealth(config: config)
        let hasPartitionTable = isBootableDiskImage(at: rootDisk)

        let useDirectKernel: Bool
        switch health {
        case .validDirectKernel:
            useDirectKernel = true
        case .validUEFI:
            useDirectKernel = false
        case .missing:
            throw AgentVMError.missingBootArtifacts("Disk image rootfs.img not found at \(rootDisk.path).")
        case .missingKernelOrInitrd(let detail):
            throw AgentVMError.missingBootArtifacts(detail)
        case .corrupted(let reason):
            throw AgentVMError.corruptedImage(reason)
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

        // Boot Loader: Direct Kernel (VZLinuxBootLoader) or UEFI (VZEFIBootLoader)
        if useDirectKernel {
            let bootLoader = VZLinuxBootLoader(kernelURL: kernel)
            if FileManager.default.fileExists(atPath: initrd.path) {
                bootLoader.initialRamdiskURL = initrd
            }
            // Partitioned GPT/MBR Ubuntu images use partition 1; raw ext4 images use the whole disk.
            let root = hasPartitionTable ? "/dev/vda1" : "/dev/vda"
            bootLoader.commandLine = "console=hvc0 root=\(root) rw"
            vzConfig.bootLoader = bootLoader
        } else {
            let efiURL = efiVariableStoreURL(in: config)
            let efiSize = ((try? FileManager.default.attributesOfItem(atPath: efiURL.path))?[.size] as? NSNumber)?.uint64Value ?? 0
            let variableStore: VZEFIVariableStore
            if FileManager.default.fileExists(atPath: efiURL.path), efiSize > 0 {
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
        guard !ProtectedHostShell.overlapsTelegram(workspaceURL, includingParents: true) else {
            throw AgentVMError.configurationInvalid("Choose a workspace outside Telegram storage.")
        }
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
            guard !ProtectedHostShell.overlapsTelegram(vaultURL, includingParents: true) else {
                throw AgentVMError.configurationInvalid("Choose a vault outside Telegram storage.")
            }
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
        vzConfig.directorySharingDevices = publicReadOnly ? [] : directoryDevices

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
            spiceAttachment.sharesClipboard = !publicReadOnly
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
    public func startVM(config: AgentVMPluginConfig, obsidianVaultPath: String? = nil, publicReadOnly: Bool = false) async throws {
        guard hasVirtualizationEntitlement() else {
            throw AgentVMError.missingEntitlement
        }
        if let existing = virtualMachine, existing.state == .running || existing.state == .starting {
            throw AgentVMError.alreadyRunning
        }

        let vzConfig = try buildVZConfiguration(config: config, obsidianVaultPath: obsidianVaultPath, publicReadOnly: publicReadOnly)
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
        setSerialLogFile(at: URL(fileURLWithPath: config.vmStoragePath, isDirectory: true).appendingPathComponent("serial.log"))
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

    /// Sends a synchronous ACPI shutdown request when the host app is terminating so ext4 can flush cleanly.
    @MainActor
    public func requestShutdownSyncIfRunning() {
        guard let vm = virtualMachine, vm.state == .running, vm.canRequestStop else { return }
        try? vm.requestStop()
    }

    /// Stops a running or paused Linux VM cleanly (up to 8s ACPI grace period, returning immediately on guest stop).
    @MainActor
    public func stopVM() async throws {
        guard let vm = virtualMachine else { return }
        if vm.state == .paused {
            try? await resumeVM()
        }
        if vm.canRequestStop {
            if (try? vm.requestStop()) != nil {
                let deadline = Date().addingTimeInterval(8.0)
                while Date() < deadline {
                    if vm.state != .running && vm.state != .stopping {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        if vm.state == .running || vm.state == .stopping {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                vm.stop { error in
                    if let error {
                        continuation.resume(throwing: AgentVMError.runtimeFailure(error.localizedDescription))
                    } else {
                        continuation.resume()
                    }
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
    /// Returns `true` only when the guest agent is verified responsive after any update.
    @discardableResult
    public func syncGuestScriptsInRunningVM() async -> Bool {
        let isRunning = await MainActor.run { self.virtualMachine?.state == .running }
        guard isRunning, !currentControlMode().isHumanInControl else { return false }
        let desktopB64 = Data(generateDesktopSetupScript().utf8).base64EncodedString()
        let agentB64 = Data(generateGuestAgentPythonScript().utf8).base64EncodedString()
        let cmd = """
        sudo mkdir -p /opt/openbot && \
        echo '\(desktopB64)' | base64 -d | sudo tee /opt/openbot/openbot-gui-setup.sh >/dev/null && \
        sudo chmod +x /opt/openbot/openbot-gui-setup.sh && \
        agent=/opt/openbot/openbot-vm-agent.py
        if ! echo '\(agentB64)' | base64 -d | cmp -s - "$agent"; then
          echo '\(agentB64)' | base64 -d | sudo tee "$agent.new" >/dev/null &&
          sudo chmod +x "$agent.new" && sudo mv "$agent.new" "$agent" &&
          sudo systemctl restart --no-block openbot-vm-agent.service &&
          echo OPENBOT_AGENT_RESTARTED
        else
          echo OPENBOT_AGENT_UNCHANGED
        fi
        if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1) && (command -v firefox >/dev/null 2>&1 || command -v falkon >/dev/null 2>&1); then
          sudo touch /var/lib/openbot-gui.done
          printf 'desktop_ready|Ubuntu Desktop (XFCE4) is ready!\\n' | sudo tee /var/lib/openbot-boot-status >/dev/null
        fi
        """
        guard let result = try? await sendVsockCommand(cmd, cwd: "/", timeout: 15),
              result.executed, result.exitCode == 0 else {
            return false
        }
        if result.stdout.contains("OPENBOT_AGENT_RESTARTED") {
            // Wait up to 12 seconds for the restarted guest agent to bind vsock and respond again.
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(1))
                let probe = await probeGuestAgent(expectGUI: false)
                if probe.agentResponded {
                    return true
                }
            }
            return false
        }
        return true
    }

    /// Probes the guest agent over vsock, syncing host wall-clock time if skewed, and returns both
    /// the guest status and an explicit boolean indicating whether the guest agent actually answered.
    /// Does not reset the idle timer (so it does not interfere with smart auto-sleep).
    public func probeGuestAgent(expectGUI: Bool = true) async -> AgentVMGuestProbeResult {
        let vmState = await MainActor.run { self.virtualMachine?.state }
        switch vmState {
        case .none, .stopped, .stopping, .error:
            return AgentVMGuestProbeResult(status: .offline, agentResponded: false)
        case .starting:
            return AgentVMGuestProbeResult(status: .bootingSystem(detail: "Starting Apple Virtualization hypervisor..."), agentResponded: false)
        case .paused, .pausing, .saving, .restoring, .resuming:
            return AgentVMGuestProbeResult(status: .bootingSystem(detail: "Waking virtual machine from pause..."), agentResponded: false)
        case .running:
            break
        @unknown default:
            return AgentVMGuestProbeResult(status: .bootingSystem(detail: "Initializing virtual machine..."), agentResponded: false)
        }

        do {
            let responseData = try await sendVsockRawPayload([
                "action": "status",
                "host_time": Int(Date().timeIntervalSince1970)
            ])
            guard let json = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
                return AgentVMGuestProbeResult(status: .bootingSystem(detail: "Waiting for guest vsock agent response..."), agentResponded: false)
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
                    return AgentVMGuestProbeResult(
                        status: .desktopReady(
                            browserName: browser.isEmpty ? nil : browser,
                            toolsInstalling: !bootstrapDone && bootstrapActive
                        ),
                        agentResponded: true
                    )
                }
                if !expectGUI {
                    let cliDetail = bootstrapActive
                        ? "Guest agent ready (finishing background setup)."
                        : "Guest agent ready (console mode)."
                    return AgentVMGuestProbeResult(status: .cliOnly(detail: cliDetail), agentResponded: true)
                }
                if stage == "error" {
                    return AgentVMGuestProbeResult(
                        status: .error(detail.isEmpty ? "Failed to start Xorg/XFCE4." : detail),
                        agentResponded: true
                    )
                }
                if (bootstrapActive && !guiInstalled) || (bootstrapActive && stage == "installing_desktop") {
                    return AgentVMGuestProbeResult(
                        status: .installingDesktop(
                            detail: detail.isEmpty ? "Installing XFCE4 desktop and Firefox browser..." : detail
                        ),
                        agentResponded: true
                    )
                }
                if guiInstalled || stage == "starting_desktop" {
                    return AgentVMGuestProbeResult(
                        status: .startingDesktop(
                            detail: detail.isEmpty ? "Starting LightDM and XFCE4 desktop..." : detail
                        ),
                        agentResponded: true
                    )
                }
                return AgentVMGuestProbeResult(
                    status: .cliOnly(detail: "Graphical desktop is not installed in this VM image yet."),
                    agentResponded: true
                )
            }

            // Fallback for older openbot-vm-agent.py (without action=status)
            let fallbackCmd = "if pgrep -x Xorg >/dev/null 2>&1 && (pgrep -x xfce4-session >/dev/null 2>&1 || pgrep -x xfwm4 >/dev/null 2>&1); then echo READY; elif systemctl is-active --quiet openbot-vm-bootstrap.service; then echo BOOTSTRAPPING; else echo CLI; fi"
            let probe = try await sendVsockRawPayload(["command": fallbackCmd, "cwd": "/", "timeout": 5])
            if let pJson = try JSONSerialization.jsonObject(with: probe) as? [String: Any],
               let out = (pJson["stdout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if out.contains("READY") {
                    return AgentVMGuestProbeResult(status: .desktopReady(browserName: nil, toolsInstalling: false), agentResponded: true)
                }
                if !expectGUI {
                    return AgentVMGuestProbeResult(status: .cliOnly(detail: "Guest agent ready (console mode)."), agentResponded: true)
                }
                if out.contains("BOOTSTRAPPING") {
                    return AgentVMGuestProbeResult(status: .installingDesktop(detail: "Setting up XFCE4 desktop and browser..."), agentResponded: true)
                }
                return AgentVMGuestProbeResult(status: .cliOnly(detail: "VM is running in console mode. Install GUI or reprovision the VM."), agentResponded: true)
            }
            return AgentVMGuestProbeResult(status: .bootingSystem(detail: "Starting Linux services..."), agentResponded: false)
        } catch {
            let code = (error as NSError).code
            return AgentVMGuestProbeResult(
                status: .bootingSystem(detail: "Waiting for Linux guest agent (\(code))."),
                agentResponded: false,
                vsockErrorCode: code
            )
        }
    }

    /// Probes real guest OS and graphical desktop readiness (XFCE4 + Xorg + browser) over vsock.
    /// Does not reset the idle timer (so it does not interfere with smart auto-sleep).
    public func probeGuestReadiness(expectGUI: Bool = true) async -> AgentVMGuestStatus {
        await probeGuestAgent(expectGUI: expectGUI).status
    }

    private func sendVsockRawPayload(_ payload: [String: Any]) async throws -> Data {
        let action = payload["action"] as? String
        let publicRead = (action == "public_read")
        let readTimeoutSeconds: Double
        if publicRead {
            readTimeoutSeconds = 25.0
        } else if action == "status" {
            readTimeoutSeconds = 5.0
        } else if let cmdTimeout = payload["timeout"] as? Int {
            readTimeoutSeconds = Double(max(10, min(cmdTimeout + 10, 600)))
        } else {
            readTimeoutSeconds = 30.0
        }
        let requestData = try JSONSerialization.data(withJSONObject: payload) + Data("\n".utf8)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                guard let vm = self.virtualMachine,
                      vm.state == .running,
                      let socketDevice = vm.socketDevices.first as? VZVirtioSocketDevice else {
                    continuation.resume(throwing: AgentVMError.vmNotRunning)
                    return
                }
                let gate = VsockConnectGate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    if gate.claim() { continuation.resume(throwing: AgentVMError.runtimeFailure("Guest connection timed out.")) }
                }
                socketDevice.connect(toPort: Self.vsockAgentPort) { result in
                    guard gate.claim() else {
                        if case .success(let connection) = result { connection.close() }
                        return
                    }
                    switch result {
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    case .success(let connection):
                        let boxed = SendableVsockConnection(connection)
                        DispatchQueue.global(qos: .userInitiated).async {
                            defer { boxed.connection.close() }
                            let handle = FileHandle(fileDescriptor: boxed.connection.fileDescriptor, closeOnDealloc: false)
                            do {
                                try handle.write(contentsOf: requestData)
                                // The guest sends one newline-delimited JSON frame. A virtio
                                // disconnect after the frame is not an end-of-file guarantee.
                                let deadline = Date().addingTimeInterval(readTimeoutSeconds)
                                var reply = Data()
                                while reply.last != 10 {
                                    let remainingMs = Int32(max(1, min(Int(deadline.timeIntervalSinceNow * 1000), 600_000)))
                                    if deadline.timeIntervalSinceNow <= 0 {
                                        throw publicRead
                                            ? CommitmentPreparation.Failure.unavailable
                                            : AgentVMError.guestAgentUnresponsive("Guest agent did not finish responding within \(Int(readTimeoutSeconds))s.")
                                    }
                                    var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
                                    let ready = poll(&descriptor, 1, remainingMs)
                                    guard ready > 0 else {
                                        throw publicRead
                                            ? CommitmentPreparation.Failure.unavailable
                                            : AgentVMError.guestAgentUnresponsive("Guest agent timed out after \(Int(readTimeoutSeconds))s.")
                                    }
                                    guard let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty else {
                                        throw AgentVMError.runtimeFailure("Incomplete guest response.")
                                    }
                                    reply.append(chunk)
                                    if publicRead && reply.count > 400_000 { throw CommitmentPreparation.Failure.invalidEvidence }
                                }
                                continuation.resume(returning: reply)
                            } catch { continuation.resume(throwing: error) }
                        }
                    }
                }
            }
        }
    }

    /// Never fall back to a general command or a host network request on an old/unavailable guest.
    public func readPublic(_ request: PublicRead, config: AgentVMPluginConfig) async throws -> String {
        guard config.enabled, config.networkMode == .nat, !currentControlMode().isHumanInControl,
              let payload = request.payload else { throw CommitmentPreparation.Failure.unavailable }
        recordActivity()
        let data = try await sendVsockRawPayload(payload)
        guard data.count <= 400_000, let text = String(data: data, encoding: .utf8) else {
            throw CommitmentPreparation.Failure.invalidEvidence
        }
        return text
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

    private func setSerialLogFile(at url: URL) {
        logLock.lock()
        serialLogFileURL = url
        logLock.unlock()
        try? Data().write(to: url, options: .atomic)
    }

    private func appendSerialLog(_ text: String) {
        let snapshot: String
        let fileURL: URL?
        logLock.lock()
        serialLogBuffer += text
        if serialLogBuffer.count > 32_000 {
            serialLogBuffer = String(serialLogBuffer.suffix(24_000))
        }
        snapshot = serialLogBuffer
        fileURL = serialLogFileURL
        logLock.unlock()
        if let fileURL, let data = text.data(using: .utf8) {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                if let size = try? handle.seekToEnd(), size < 262_144 {
                    try? handle.write(contentsOf: data)
                }
            }
        }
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

    /// Extracts a concise boot failure hint from serial console output when the guest agent fails to appear.
    public func diagnoseBootFailureFromSerialLogs() -> String? {
        let logs = readSerialLogs()
        let lines = logs
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[OpenBot VM]") }

        let patterns = [
            "Kernel panic",
            "Unable to mount root fs",
            "EXT4-fs error",
            "fsck failed",
            "emergency mode",
            "initramfs",
            "Failed to mount",
            "systemd-networkd-wait-online",
            "cloud-init.*FAILED"
        ]
        for pattern in patterns {
            if let match = lines.last(where: { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }) {
                return String(match.prefix(180))
            }
        }
        return nil
    }

    private func runDecompressToFile(sourceURL: URL, destinationURL: URL) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                try? fm.removeItem(at: destinationURL)
                fm.createFile(atPath: destinationURL.path, contents: nil)
                do {
                    let outHandle = try FileHandle(forWritingTo: destinationURL)
                    defer { try? outHandle.close() }
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
                    proc.arguments = ["-c", sourceURL.path]
                    proc.standardOutput = outHandle
                    proc.standardError = FileHandle.nullDevice
                    try proc.run()
                    proc.waitUntilExit()
                    continuation.resume(returning: proc.terminationStatus)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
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
                proc.standardOutput = FileHandle.nullDevice

                var errPipe: Pipe?
                if let onOutput {
                    let pipe = Pipe()
                    errPipe = pipe
                    proc.standardError = pipe
                    pipe.fileHandleForReading.readabilityHandler = { handle in
                        let data = handle.availableData
                        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                        onOutput(text)
                    }
                } else {
                    proc.standardError = FileHandle.nullDevice
                }

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    errPipe?.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: proc.terminationStatus)
                } catch {
                    errPipe?.fileHandleForReading.readabilityHandler = nil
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
