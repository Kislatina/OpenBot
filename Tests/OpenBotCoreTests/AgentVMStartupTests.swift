import CryptoKit
import Foundation
import Security
import Testing
@testable import OpenBotCore

/// Helper that generates an ephemeral RSA-2048 keypair using Apple's Security.framework
/// and emits real RFC 4880 v4 OpenPGP public key packets and detached RSA-SHA512 signatures.
private struct TestOpenPGPSigner {
    let privateKey: SecKey
    let trustedPublicKey: UbuntuImageVerifier.TrustedOpenPGPPublicKey

    init() throws {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var cfError: Unmanaged<CFError>?
        guard let priv = SecKeyCreateRandomKey(attrs as CFDictionary, &cfError),
              let pub = SecKeyCopyPublicKey(priv),
              let pubDER = SecKeyCopyExternalRepresentation(pub, &cfError) as Data? else {
            throw NSError(domain: "TestOpenPGPSigner", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to generate RSA test key"])
        }
        let (modulus, exponent) = try Self.parsePKCS1RSAPublicKeyDER(pubDER)
        var pktBody = Data()
        pktBody.append(0x04) // v4
        pktBody.append(contentsOf: [0x67, 0x00, 0x00, 0x00]) // creation timestamp
        pktBody.append(0x01) // RSA
        pktBody.append(Self.encodeMPI(modulus))
        pktBody.append(Self.encodeMPI(exponent))

        self.privateKey = priv
        self.trustedPublicKey = try UbuntuImageVerifier.TrustedOpenPGPPublicKey(publicKeyPacketBody: pktBody)
    }

    func signDetached(_ data: Data) throws -> Data {
        // Hashed subpackets:
        // - subpacket 33 (issuer v4 fingerprint): len=22, type=33, ver=4, 20-byte fp
        // - subpacket 2 (creation time): len=5, type=2, 4-byte ts
        let fpBytes = Self.hexToBytes(trustedPublicKey.fingerprintHex)
        var hashedSub = Data()
        hashedSub.append(UInt8(1 + 1 + fpBytes.count))
        hashedSub.append(33)
        hashedSub.append(4)
        hashedSub.append(contentsOf: fpBytes)
        hashedSub.append(5)
        hashedSub.append(2)
        hashedSub.append(contentsOf: [0x67, 0x50, 0x00, 0x00])

        // RFC 4880 v4 signature header
        var header = Data([0x04, 0x00, 0x01, 10]) // v4, binary(0x00), RSA(1), SHA-512(10)
        header.append(UInt8((hashedSub.count >> 8) & 0xFF))
        header.append(UInt8(hashedSub.count & 0xFF))
        header.append(hashedSub)

        let headerLen = UInt32(header.count)
        var trailer = Data([0x04, 0xFF])
        trailer.append(UInt8((headerLen >> 24) & 0xFF))
        trailer.append(UInt8((headerLen >> 16) & 0xFF))
        trailer.append(UInt8((headerLen >> 8) & 0xFF))
        trailer.append(UInt8(headerLen & 0xFF))

        var hasher = SHA512()
        hasher.update(data: data)
        hasher.update(data: header)
        hasher.update(data: trailer)
        let digest = Data(hasher.finalize())

        var cfError: Unmanaged<CFError>?
        guard let rawSig = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureDigestPKCS1v15SHA512,
            digest as CFData,
            &cfError
        ) as Data? else {
            throw NSError(domain: "TestOpenPGPSigner", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to sign digest"])
        }

        // Assemble Tag 2 (Signature) packet body
        var body = header
        body.append(contentsOf: [0x00, 0x00]) // unhashed subpackets length = 0
        body.append(digest[0])
        body.append(digest[1])
        body.append(Self.encodeMPI(rawSig))

        // Old-format Tag 2 packet with 2-byte length (ctb = 0x89)
        var packet = Data([0x89])
        packet.append(UInt8((body.count >> 8) & 0xFF))
        packet.append(UInt8(body.count & 0xFF))
        packet.append(body)
        return packet
    }

    private static func encodeMPI(_ bytes: Data) -> Data {
        var trimmed = bytes
        while trimmed.count > 1 && trimmed.first == 0 {
            trimmed.removeFirst()
        }
        let firstByte = trimmed.first ?? 0
        var leadingBits = 0
        var b = firstByte
        while b > 0 {
            leadingBits += 1
            b >>= 1
        }
        let bitCount = (trimmed.count - 1) * 8 + leadingBits
        var out = Data()
        out.append(UInt8((bitCount >> 8) & 0xFF))
        out.append(UInt8(bitCount & 0xFF))
        out.append(trimmed)
        return out
    }

    private static func hexToBytes(_ hex: String) -> [UInt8] {
        let chars = Array(hex)
        var out: [UInt8] = []
        var i = 0
        while i + 1 < chars.count {
            if let byte = UInt8(String(chars[i...i + 1]), radix: 16) {
                out.append(byte)
            }
            i += 2
        }
        return out
    }

    private static func parsePKCS1RSAPublicKeyDER(_ der: Data) throws -> (Data, Data) {
        var idx = 0
        func readLen() -> Int {
            let first = der[idx]; idx += 1
            if first < 0x80 { return Int(first) }
            let count = Int(first & 0x7F)
            var len = 0
            for _ in 0..<count {
                len = (len << 8) | Int(der[idx])
                idx += 1
            }
            return len
        }
        guard der[idx] == 0x30 else { throw NSError(domain: "DER", code: 1) }
        idx += 1
        _ = readLen()
        guard der[idx] == 0x02 else { throw NSError(domain: "DER", code: 2) }
        idx += 1
        let modLen = readLen()
        var mod = Data(der[idx..<(idx + modLen)])
        idx += modLen
        while mod.count > 1 && mod.first == 0 { mod.removeFirst() }

        guard der[idx] == 0x02 else { throw NSError(domain: "DER", code: 3) }
        idx += 1
        let expLen = readLen()
        var exp = Data(der[idx..<(idx + expLen)])
        while exp.count > 1 && exp.first == 0 { exp.removeFirst() }
        return (mod, exp)
    }
}

@Suite("AgentVM Automatic Startup, Integrity & Failure Diagnostics Tests")
struct AgentVMStartupTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-vm-startup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Creates a minimal 2 MB synthetic ext4 image with a valid superblock (`0xEF53`) and block count.
    private func writeSyntheticExt4Image(at url: URL, sizeBytes: Int = 2 * 1024 * 1024) throws {
        var data = Data(count: sizeBytes)
        // Superblock at offset 1024:
        // s_blocks_count_lo (+4) = 512 blocks of 4096 bytes (= 2 MB)
        // s_log_block_size (+24) = 2 (1024 << 2 = 4096)
        // s_magic (+56) = 0xEF53
        let blocks: UInt32 = 512
        data[1028] = UInt8(blocks & 0xFF)
        data[1029] = UInt8((blocks >> 8) & 0xFF)
        data[1030] = UInt8((blocks >> 16) & 0xFF)
        data[1031] = UInt8((blocks >> 24) & 0xFF)
        data[1048] = 2
        data[1080] = 0x53
        data[1081] = 0xEF
        try data.write(to: url)
    }

    /// Creates a minimal 2 MB synthetic uncompressed ARM64 Linux kernel Image (`"ARMd"` at offset 56).
    private func writeSyntheticARM64Kernel(at url: URL) throws {
        var data = Data(count: 2 * 1024 * 1024)
        let magic = Data("ARMd".utf8)
        data.replaceSubrange(56..<60, with: magic)
        try data.write(to: url)
    }

    /// Creates a minimal 128 KB synthetic initrd.
    private func writeSyntheticInitrd(at url: URL) throws {
        try Data(repeating: 0x30, count: 128 * 1024).write(to: url)
    }

    @Test("Clean profile reports missing disk eligible for automatic provisioning without blocking reason")
    func testCleanProfileReadiness() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let plugin = AgentVMPlugin()
        let config = AgentVMPluginConfig(
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: root.appendingPathComponent("vm").path
        )

        #expect(plugin.inspectDiskHealth(config: config) == .missing)

        let readiness = AgentVMHostReadiness(
            virtualizationSupported: true,
            architectureSupported: true,
            entitlementPresent: true,
            hostCPUCount: 8,
            hostMemoryGB: 16,
            rosettaAvailable: true,
            qemuImgPath: nil, // No qemu-img installed on a clean Mac
            availableDiskSpaceMB: 20_000,
            storagePrepared: false,
            kernelPresent: false,
            initrdPresent: false,
            rootDiskPresent: false,
            bootableOSImagePresent: false,
            cloudInitISOPresent: false,
            workspacePresent: false,
            diskHealth: .missing
        )
        #expect(!readiness.readyToBoot)
        #expect(readiness.needsInitialProvisioning)
        #expect(readiness.blockingReason == nil)
    }

    @Test("Zero-dependency provisioning extracts Ubuntu tar.gz + gzipped kernel + initrd without qemu-img")
    func testZeroDependencyProvisioningFromLocalArchive() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let fixtures = root.appendingPathComponent("fixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)

        // Build synthetic Ubuntu-style tar.gz containing a raw ext4 .img, gzipped ARM64 kernel, and initrd
        let rawImg = fixtures.appendingPathComponent("noble-server-cloudimg-arm64.img")
        try writeSyntheticExt4Image(at: rawImg)
        let tarGz = fixtures.appendingPathComponent("noble-server-cloudimg-arm64.tar.gz")
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-czf", tarGz.path, "-C", fixtures.path, "noble-server-cloudimg-arm64.img"]
        try tarProc.run()
        tarProc.waitUntilExit()
        #expect(tarProc.terminationStatus == 0)

        let rawKernel = fixtures.appendingPathComponent("vmlinuz-raw")
        try writeSyntheticARM64Kernel(at: rawKernel)
        let gzKernel = fixtures.appendingPathComponent("vmlinuz-generic")
        let gzProc = Process()
        gzProc.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzProc.arguments = ["-c", rawKernel.path]
        FileManager.default.createFile(atPath: gzKernel.path, contents: nil)
        let gzOut = try FileHandle(forWritingTo: gzKernel)
        gzProc.standardOutput = gzOut
        try gzProc.run()
        gzProc.waitUntilExit()
        try? gzOut.close()
        #expect(gzProc.terminationStatus == 0)

        let initrd = fixtures.appendingPathComponent("initrd-generic")
        try writeSyntheticInitrd(at: initrd)

        let signer = try TestOpenPGPSigner()
        let tarHash = try UbuntuImageVerifier.sha256Hex(ofFileAt: tarGz)
        let kernelHash = try UbuntuImageVerifier.sha256Hex(ofFileAt: gzKernel)
        let initrdHash = try UbuntuImageVerifier.sha256Hex(ofFileAt: initrd)
        let sums = """
        \(tarHash) *noble-server-cloudimg-arm64.tar.gz
        \(kernelHash) *vmlinuz-generic
        \(initrdHash) *initrd-generic
        """
        let sumsData = Data(sums.utf8)
        try sumsData.write(to: fixtures.appendingPathComponent("SHA256SUMS"))
        try signer.signDetached(sumsData).write(to: fixtures.appendingPathComponent("SHA256SUMS.gpg"))

        let plugin = AgentVMPlugin()
        let config = AgentVMPluginConfig(
            diskSizeGB: 8,
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: root.appendingPathComponent("vm").path
        )

        let artifacts = try await plugin.downloadAndProvisionLinuxImage(
            config: config,
            imageURL: tarGz.absoluteString,
            kernelURLString: gzKernel.absoluteString,
            initrdURLString: initrd.absoluteString,
            allowOverwriteExistingDisk: false,
            verifier: UbuntuImageVerifier(trustedKey: signer.trustedPublicKey)
        )

        #expect(FileManager.default.fileExists(atPath: artifacts.rootDiskURL.path))
        #expect(FileManager.default.fileExists(atPath: plugin.kernelURL(in: config).path))
        #expect(FileManager.default.fileExists(atPath: plugin.initrdURL(in: config).path))
        let isoURL = try #require(artifacts.cloudInitISOURL)
        let isoData = try Data(contentsOf: isoURL)
        // Verify NoCloud network-config configures IPv4 DHCP without optional:true (avoids Ubuntu 24.04 wait-online stall)
        #expect(isoData.range(of: Data("dhcp6: false".utf8)) != nil)
        #expect(isoData.range(of: Data("link-local: []".utf8)) != nil)
        #expect(plugin.isValidExt4Image(at: artifacts.rootDiskURL))
        #expect(plugin.isValidARM64Kernel(at: plugin.kernelURL(in: config)))
        #expect(plugin.inspectDiskHealth(config: config) == .validDirectKernel)

        let attrs = try FileManager.default.attributesOfItem(atPath: artifacts.rootDiskURL.path)
        let diskBytes = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        #expect(diskBytes == UInt64(8) * 1024 * 1024 * 1024)
    }

    @Test("Corrupted existing user disk is detected and NEVER overwritten or deleted automatically")
    func testCorruptedExistingDiskPreserved() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let vmDir = root.appendingPathComponent("vm", isDirectory: true)
        try FileManager.default.createDirectory(at: vmDir, withIntermediateDirectories: true)
        let config = AgentVMPluginConfig(
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: vmDir.path
        )
        let plugin = AgentVMPlugin()
        let diskURL = plugin.rootDiskURL(in: config)
        let sentinelBytes = Data("CORRUPTED-USER-DISK-DO-NOT-DELETE".utf8)
        try sentinelBytes.write(to: diskURL)

        let health = plugin.inspectDiskHealth(config: config)
        if case .corrupted(let reason) = health {
            #expect(reason.contains("corrupted") || reason.contains("unbootable"))
            #expect(reason.contains("preserved"))
        } else {
            Issue.record("Expected .corrupted disk health, got \(health)")
        }

        // Automatic provisioning must refuse to overwrite an existing disk
        do {
            _ = try await plugin.downloadAndProvisionLinuxImage(
                config: config,
                imageURL: "file:///nonexistent.tar.gz",
                kernelURLString: "file:///nonexistent-vmlinuz",
                initrdURLString: "file:///nonexistent-initrd",
                allowOverwriteExistingDisk: false
            )
            Issue.record("Expected corruptedImage refusal when rootfs.img exists")
        } catch let error as AgentVMError {
            #expect(error.isPermanentForAutoRetry)
            if case .corruptedImage = error {} else {
                Issue.record("Expected .corruptedImage, got \(error)")
            }
        }

        // Existing user disk bytes must remain intact
        let afterBytes = try Data(contentsOf: diskURL)
        #expect(afterBytes == sentinelBytes)

        // buildVZConfiguration must fail closed with .corruptedImage
        #if canImport(Virtualization)
        do {
            _ = try plugin.buildVZConfiguration(config: config, publicReadOnly: true)
            Issue.record("Expected buildVZConfiguration to reject corrupted disk")
        } catch let error as AgentVMError {
            if case .corruptedImage = error {} else {
                Issue.record("Expected .corruptedImage from buildVZConfiguration, got \(error)")
            }
        }
        #endif
    }

    @Test("Truncated ext4 and truncated GPT images are rejected as corrupted")
    func testTruncatedImagesDetected() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let plugin = AgentVMPlugin()

        // Truncated ext4: superblock claims 512 * 4096 = 2 MB, file is only 1 MB
        let truncExt4 = root.appendingPathComponent("trunc-ext4.img")
        try writeSyntheticExt4Image(at: truncExt4, sizeBytes: 1024 * 1024)
        #expect(!plugin.isValidExt4Image(at: truncExt4))

        // Truncated GPT: header claims lastUsableLBA = 10000 (~5 MB), file is only 1 MB
        let truncGPT = root.appendingPathComponent("trunc-gpt.img")
        var gpt = Data(count: 1024 * 1024)
        gpt[510] = 0x55
        gpt[511] = 0xAA
        gpt.replaceSubrange(512..<520, with: Data("EFI PART".utf8))
        gpt[524] = 92 // headerSize
        gpt[536] = 1  // myLBA = 1
        gpt[552] = 34 // firstUsableLBA
        let lastLBA: UInt64 = 10_000
        for i in 0..<8 { gpt[560 + i] = UInt8((lastLBA >> (i * 8)) & 0xFF) }
        gpt[584] = 2   // partition entries LBA
        gpt[592] = 128 // num entries
        gpt[596] = 128 // entry size
        try gpt.write(to: truncGPT)
        #expect(!plugin.isBootableDiskImage(at: truncGPT))
    }

    @Test("Incompatible host, missing entitlement, and low disk space surface concrete blocking reasons")
    func testConcreteBlockingReasonsAndDiskSpaceCheck() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let plugin = AgentVMPlugin()

        let intelReadiness = AgentVMHostReadiness(
            virtualizationSupported: true,
            architectureSupported: false,
            entitlementPresent: true,
            hostCPUCount: 8,
            hostMemoryGB: 16,
            rosettaAvailable: false,
            availableDiskSpaceMB: 20_000,
            storagePrepared: false,
            kernelPresent: false,
            initrdPresent: false,
            rootDiskPresent: false,
            workspacePresent: false,
            diskHealth: .missing
        )
        #expect(intelReadiness.blockingReason?.contains("Apple Silicon") == true)
        #expect(!intelReadiness.needsInitialProvisioning)

        let noEntReadiness = AgentVMHostReadiness(
            virtualizationSupported: true,
            architectureSupported: true,
            entitlementPresent: false,
            hostCPUCount: 8,
            hostMemoryGB: 16,
            rosettaAvailable: true,
            availableDiskSpaceMB: 20_000,
            storagePrepared: false,
            kernelPresent: false,
            initrdPresent: false,
            rootDiskPresent: false,
            workspacePresent: false,
            diskHealth: .missing
        )
        #expect(noEntReadiness.blockingReason?.contains("com.apple.security.virtualization") == true)

        let lowDiskReadiness = AgentVMHostReadiness(
            virtualizationSupported: true,
            architectureSupported: true,
            entitlementPresent: true,
            hostCPUCount: 8,
            hostMemoryGB: 16,
            rosettaAvailable: true,
            availableDiskSpaceMB: 512,
            storagePrepared: false,
            kernelPresent: false,
            initrdPresent: false,
            rootDiskPresent: false,
            workspacePresent: false,
            diskHealth: .missing
        )
        #expect(lowDiskReadiness.blockingReason?.contains("disk space") == true)
        #expect(!lowDiskReadiness.needsInitialProvisioning)

        do {
            try plugin.ensureSufficientDiskSpace(at: root, requiredBytes: UInt64.max / 2)
            Issue.record("Expected insufficientDiskSpace error")
        } catch let error as AgentVMError {
            #expect(error.isPermanentForAutoRetry)
            if case .insufficientDiskSpace = error {} else {
                Issue.record("Expected .insufficientDiskSpace, got \(error)")
            }
        }
    }

    @Test("Unavailable image source or missing signed SHA256SUMS fails closed explicitly")
    func testUnavailableImageFailsExplicitly() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let plugin = AgentVMPlugin()
        let config = AgentVMPluginConfig(
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: root.appendingPathComponent("vm").path
        )

        do {
            _ = try await plugin.downloadAndProvisionLinuxImage(
                config: config,
                imageURL: "file:///nonexistent-openbot-image.tar.gz",
                kernelURLString: "file:///nonexistent-openbot-vmlinuz",
                initrdURLString: "file:///nonexistent-openbot-initrd"
            )
            Issue.record("Expected imageVerificationFailed when signed SHA256SUMS is unavailable")
        } catch let error as AgentVMError {
            #expect(error.isPermanentForAutoRetry)
            if case .imageVerificationFailed(let reason) = error {
                #expect(reason.contains("SHA256SUMS"))
            } else {
                Issue.record("Expected .imageVerificationFailed, got \(error)")
            }
        }
    }

    @Test("Guest readiness distinguishes waiting states from agent-responded states and guest agent script compiles")
    func testGuestAgentReadinessAndClockSyncScript() throws {
        #expect(!AgentVMGuestStatus.offline.isAgentReady)
        #expect(!AgentVMGuestStatus.bootingSystem(detail: "booting").isAgentReady)
        #expect(!AgentVMGuestStatus.error("failed").isAgentReady)
        #expect(AgentVMGuestStatus.cliOnly(detail: "ready").isAgentReady)
        #expect(AgentVMGuestStatus.installingDesktop(detail: "apt").isAgentReady)
        #expect(AgentVMGuestStatus.desktopReady(browserName: "firefox", toolsInstalling: false).isAgentReady)

        let plugin = AgentVMPlugin()
        let script = plugin.generateGuestAgentPythonScript()
        #expect(script.contains("sync_host_clock"))
        #expect(script.contains("host_time"))
        #expect(script.contains("CLOCK_REALTIME"))

        let tempScript = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-guest-agent-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: tempScript) }
        try script.write(to: tempScript, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-m", "py_compile", tempScript.path]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }

    @Test("Missing kernel on valid existing ext4 disk is repaired without modifying rootfs.img")
    func testMissingKernelAutoRepairPreservesExistingExt4Disk() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let vmDir = root.appendingPathComponent("vm", isDirectory: true)
        try FileManager.default.createDirectory(at: vmDir, withIntermediateDirectories: true)
        let config = AgentVMPluginConfig(
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: vmDir.path
        )
        let plugin = AgentVMPlugin()
        let diskURL = plugin.rootDiskURL(in: config)
        try writeSyntheticExt4Image(at: diskURL)
        let diskBefore = try Data(contentsOf: diskURL)

        let healthBefore = plugin.inspectDiskHealth(config: config)
        if case .missingKernelOrInitrd = healthBefore {} else {
            Issue.record("Expected .missingKernelOrInitrd, got \(healthBefore)")
        }

        let fixtures = root.appendingPathComponent("fixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
        let rawKernel = fixtures.appendingPathComponent("vmlinuz")
        let initrd = fixtures.appendingPathComponent("initrd.img")
        try writeSyntheticARM64Kernel(at: rawKernel)
        try writeSyntheticInitrd(at: initrd)

        let signer = try TestOpenPGPSigner()
        let sumsData = Data("""
        \(try UbuntuImageVerifier.sha256Hex(ofFileAt: rawKernel)) *vmlinuz
        \(try UbuntuImageVerifier.sha256Hex(ofFileAt: initrd)) *initrd.img
        """.utf8)
        try sumsData.write(to: fixtures.appendingPathComponent("SHA256SUMS"))
        try signer.signDetached(sumsData).write(to: fixtures.appendingPathComponent("SHA256SUMS.gpg"))

        try await plugin.downloadMissingKernelAndInitrd(
            config: config,
            kernelURLString: rawKernel.absoluteString,
            initrdURLString: initrd.absoluteString,
            verifier: UbuntuImageVerifier(trustedKey: signer.trustedPublicKey)
        )

        #expect(plugin.inspectDiskHealth(config: config) == .validDirectKernel)
        #expect(try Data(contentsOf: diskURL) == diskBefore)
    }

    @Test("Official pinned Ubuntu Cloud Image Builder PGP key loads with exact expected fingerprint")
    func testOfficialUbuntuSigningKeyPinned() throws {
        let key = UbuntuImageVerifier.TrustedOpenPGPPublicKey.officialUbuntuCloudKey
        #expect(key.fingerprintHex == UbuntuImageVerifier.officialUbuntuCloudSigningFingerprint)
        #expect(key.keyIDHex == "1A5D6C4C7DB87C81")
        #expect(key.modulusBytes.count == 512) // RSA-4096
        _ = try key.makeSecKey()
    }

    @Test("Ubuntu release verification succeeds when rootfs, kernel, and initrd match signed SHA256SUMS from the same release")
    func testUbuntuSignedReleaseVerificationSucceeds() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let releaseDir = root.appendingPathComponent("20261213", isDirectory: true)
        let unpackedDir = releaseDir.appendingPathComponent("unpacked", isDirectory: true)
        try FileManager.default.createDirectory(at: unpackedDir, withIntermediateDirectories: true)

        // Build Ubuntu-layout release files
        let rawImg = releaseDir.appendingPathComponent("noble-server-cloudimg-arm64.img")
        try writeSyntheticExt4Image(at: rawImg)
        let tarGz = releaseDir.appendingPathComponent("noble-server-cloudimg-arm64.tar.gz")
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-czf", tarGz.path, "-C", releaseDir.path, "noble-server-cloudimg-arm64.img"]
        try tarProc.run()
        tarProc.waitUntilExit()
        #expect(tarProc.terminationStatus == 0)

        let kernel = unpackedDir.appendingPathComponent("noble-server-cloudimg-arm64-vmlinuz-generic")
        let initrd = unpackedDir.appendingPathComponent("noble-server-cloudimg-arm64-initrd-generic")
        try writeSyntheticARM64Kernel(at: kernel)
        try writeSyntheticInitrd(at: initrd)
        try Data("serial=20261213\nsuite=noble\n".utf8).write(to: unpackedDir.appendingPathComponent("build-info.txt"))

        let signer = try TestOpenPGPSigner()
        let rootfsSums = Data("""
        \(try UbuntuImageVerifier.sha256Hex(ofFileAt: tarGz)) *noble-server-cloudimg-arm64.tar.gz
        0000000000000000000000000000000000000000000000000000000000000000 *noble-server-cloudimg-arm64.daily.20261017.20261213.image_changelog.json
        """.utf8)
        try rootfsSums.write(to: releaseDir.appendingPathComponent("SHA256SUMS"))
        try signer.signDetached(rootfsSums).write(to: releaseDir.appendingPathComponent("SHA256SUMS.gpg"))

        let bootSums = Data("""
        \(try UbuntuImageVerifier.sha256Hex(ofFileAt: kernel)) *noble-server-cloudimg-arm64-vmlinuz-generic
        \(try UbuntuImageVerifier.sha256Hex(ofFileAt: initrd)) *noble-server-cloudimg-arm64-initrd-generic
        """.utf8)
        try bootSums.write(to: unpackedDir.appendingPathComponent("SHA256SUMS"))
        try signer.signDetached(bootSums).write(to: unpackedDir.appendingPathComponent("SHA256SUMS.gpg"))

        let plugin = AgentVMPlugin()
        let config = AgentVMPluginConfig(
            diskSizeGB: 8,
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: root.appendingPathComponent("vm").path
        )

        let artifacts = try await plugin.downloadAndProvisionLinuxImage(
            config: config,
            imageURL: tarGz.absoluteString,
            kernelURLString: kernel.absoluteString,
            initrdURLString: initrd.absoluteString,
            allowOverwriteExistingDisk: false,
            verifier: UbuntuImageVerifier(trustedKey: signer.trustedPublicKey)
        )

        #expect(FileManager.default.fileExists(atPath: artifacts.rootDiskURL.path))
        #expect(plugin.inspectDiskHealth(config: config) == .validDirectKernel)
    }

    @Test("Checksum mismatch, invalid PGP signature, missing manifest entry, and release mismatch fail closed and preserve old disk and queue")
    func testUbuntuVerificationFailuresPreserveOldDiskAndQueue() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // Seed existing VM disk + boot files + a queued task in TaskLedgerStore
        let vmDir = root.appendingPathComponent("vm", isDirectory: true)
        try FileManager.default.createDirectory(at: vmDir, withIntermediateDirectories: true)
        let config = AgentVMPluginConfig(
            diskSizeGB: 8,
            sharedWorkspacePath: root.appendingPathComponent("workspace").path,
            vmStoragePath: vmDir.path
        )
        let plugin = AgentVMPlugin()
        let existingDisk = plugin.rootDiskURL(in: config)
        let existingKernel = plugin.kernelURL(in: config)
        let existingInitrd = plugin.initrdURL(in: config)
        try writeSyntheticExt4Image(at: existingDisk)
        try writeSyntheticARM64Kernel(at: existingKernel)
        try writeSyntheticInitrd(at: existingInitrd)
        let diskBefore = try Data(contentsOf: existingDisk)
        let kernelBefore = try Data(contentsOf: existingKernel)
        let initrdBefore = try Data(contentsOf: existingInitrd)

        let ledgerURL = root.appendingPathComponent("tasks.sqlite")
        let store = try TaskLedgerStore(databaseURL: ledgerURL)
        let queuedTask = try store.createTask(
            title: "Verify Ubuntu download failure preserves queue",
            details: "Queued commitment should remain intact",
            source: "test"
        )
        let queueBefore = store.listTasks(includeCompleted: true, limit: 20)

        // Prepare valid release fixture
        let releaseDir = root.appendingPathComponent("20261213", isDirectory: true)
        let unpackedDir = releaseDir.appendingPathComponent("unpacked", isDirectory: true)
        try FileManager.default.createDirectory(at: unpackedDir, withIntermediateDirectories: true)

        let rawImg = releaseDir.appendingPathComponent("noble-server-cloudimg-arm64.img")
        try writeSyntheticExt4Image(at: rawImg)
        let tarGz = releaseDir.appendingPathComponent("noble-server-cloudimg-arm64.tar.gz")
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-czf", tarGz.path, "-C", releaseDir.path, "noble-server-cloudimg-arm64.img"]
        try tarProc.run()
        tarProc.waitUntilExit()
        #expect(tarProc.terminationStatus == 0)

        let kernel = unpackedDir.appendingPathComponent("noble-server-cloudimg-arm64-vmlinuz-generic")
        let initrd = unpackedDir.appendingPathComponent("noble-server-cloudimg-arm64-initrd-generic")
        try writeSyntheticARM64Kernel(at: kernel)
        try writeSyntheticInitrd(at: initrd)
        try Data("serial=20261213\nsuite=noble\n".utf8).write(to: unpackedDir.appendingPathComponent("build-info.txt"))

        let signer = try TestOpenPGPSigner()
        let verifier = UbuntuImageVerifier(trustedKey: signer.trustedPublicKey)

        func writeSignedManifests(
            rootfsHash: String,
            kernelHash: String,
            initrdHash: String?,
            changelogSerial: String = "20261213",
            sigSigner: TestOpenPGPSigner = signer
        ) throws {
            let rootfsSums = Data("""
            \(rootfsHash) *noble-server-cloudimg-arm64.tar.gz
            0000000000000000000000000000000000000000000000000000000000000000 *noble-server-cloudimg-arm64.daily.20261017.\(changelogSerial).image_changelog.json
            """.utf8)
            try rootfsSums.write(to: releaseDir.appendingPathComponent("SHA256SUMS"))
            try sigSigner.signDetached(rootfsSums).write(to: releaseDir.appendingPathComponent("SHA256SUMS.gpg"))

            var bootLines = ["\(kernelHash) *noble-server-cloudimg-arm64-vmlinuz-generic"]
            if let initrdHash {
                bootLines.append("\(initrdHash) *noble-server-cloudimg-arm64-initrd-generic")
            }
            let bootSums = Data(bootLines.joined(separator: "\n").utf8)
            try bootSums.write(to: unpackedDir.appendingPathComponent("SHA256SUMS"))
            try sigSigner.signDetached(bootSums).write(to: unpackedDir.appendingPathComponent("SHA256SUMS.gpg"))
        }

        let validTarHash = try UbuntuImageVerifier.sha256Hex(ofFileAt: tarGz)
        let validKernelHash = try UbuntuImageVerifier.sha256Hex(ofFileAt: kernel)
        let validInitrdHash = try UbuntuImageVerifier.sha256Hex(ofFileAt: initrd)

        // Case A: SHA-256 mismatch on rootfs archive
        try writeSignedManifests(
            rootfsHash: String(repeating: "a", count: 64),
            kernelHash: validKernelHash,
            initrdHash: validInitrdHash
        )
        do {
            _ = try await plugin.downloadAndProvisionLinuxImage(
                config: config,
                imageURL: tarGz.absoluteString,
                kernelURLString: kernel.absoluteString,
                initrdURLString: initrd.absoluteString,
                allowOverwriteExistingDisk: true,
                verifier: verifier
            )
            Issue.record("Expected checksum mismatch failure for rootfs")
        } catch let error as AgentVMError {
            #expect(error.isPermanentForAutoRetry)
            if case .imageVerificationFailed(let reason) = error {
                #expect(reason.contains("SHA-256 checksum mismatch"))
                #expect(reason.contains("preserved"))
            } else {
                Issue.record("Expected .imageVerificationFailed, got \(error)")
            }
        }
        #expect(try Data(contentsOf: existingDisk) == diskBefore)
        #expect(try Data(contentsOf: existingKernel) == kernelBefore)
        #expect(try Data(contentsOf: existingInitrd) == initrdBefore)
        #expect(store.listTasks(includeCompleted: true, limit: 20) == queueBefore)
        #expect(store.task(id: queuedTask.id)?.status == .open)

        // Case B: Signature created by an untrusted key
        let untrustedSigner = try TestOpenPGPSigner()
        try writeSignedManifests(
            rootfsHash: validTarHash,
            kernelHash: validKernelHash,
            initrdHash: validInitrdHash,
            sigSigner: untrustedSigner
        )
        do {
            _ = try await plugin.downloadAndProvisionLinuxImage(
                config: config,
                imageURL: tarGz.absoluteString,
                kernelURLString: kernel.absoluteString,
                initrdURLString: initrd.absoluteString,
                allowOverwriteExistingDisk: true,
                verifier: verifier
            )
            Issue.record("Expected untrusted signature failure")
        } catch let error as AgentVMError {
            if case .imageVerificationFailed(let reason) = error {
                #expect(reason.contains("untrusted key"))
            } else {
                Issue.record("Expected .imageVerificationFailed, got \(error)")
            }
        }
        #expect(try Data(contentsOf: existingDisk) == diskBefore)
        #expect(store.listTasks(includeCompleted: true, limit: 20) == queueBefore)

        // Case C: Missing checksum entry for initrd (must NOT silently skip!)
        try writeSignedManifests(
            rootfsHash: validTarHash,
            kernelHash: validKernelHash,
            initrdHash: nil
        )
        do {
            _ = try await plugin.downloadAndProvisionLinuxImage(
                config: config,
                imageURL: tarGz.absoluteString,
                kernelURLString: kernel.absoluteString,
                initrdURLString: initrd.absoluteString,
                allowOverwriteExistingDisk: true,
                verifier: verifier
            )
            Issue.record("Expected failure when initrd is missing from signed SHA256SUMS")
        } catch let error as AgentVMError {
            if case .imageVerificationFailed(let reason) = error {
                #expect(reason.contains("initrd"))
            } else {
                Issue.record("Expected .imageVerificationFailed, got \(error)")
            }
        }
        #expect(try Data(contentsOf: existingDisk) == diskBefore)
        #expect(store.listTasks(includeCompleted: true, limit: 20) == queueBefore)

        // Case D: Cross-release serial mismatch between rootfs SHA256SUMS and boot build-info.txt
        try writeSignedManifests(
            rootfsHash: validTarHash,
            kernelHash: validKernelHash,
            initrdHash: validInitrdHash,
            changelogSerial: "20261210"
        )
        do {
            _ = try await plugin.downloadAndProvisionLinuxImage(
                config: config,
                imageURL: tarGz.absoluteString,
                kernelURLString: kernel.absoluteString,
                initrdURLString: initrd.absoluteString,
                allowOverwriteExistingDisk: true,
                verifier: verifier
            )
            Issue.record("Expected release mismatch failure")
        } catch let error as AgentVMError {
            if case .imageVerificationFailed(let reason) = error {
                #expect(reason.contains("release mismatch"))
            } else {
                Issue.record("Expected .imageVerificationFailed, got \(error)")
            }
        }
        #expect(try Data(contentsOf: existingDisk) == diskBefore)
        #expect(try Data(contentsOf: existingKernel) == kernelBefore)
        #expect(try Data(contentsOf: existingInitrd) == initrdBefore)
        #expect(store.listTasks(includeCompleted: true, limit: 20) == queueBefore)
    }
}
