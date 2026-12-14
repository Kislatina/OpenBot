import CryptoKit
import Foundation
import Security

/// Native zero-dependency OpenPGP v4 RSA + SHA-256/384/512 and SHA256SUMS verifier
/// for official Ubuntu Cloud Images (`cloud-images.ubuntu.com`).
///
/// Verifies:
/// 1. Official Ubuntu Cloud Image Builder PGP detached signatures (`SHA256SUMS.gpg` -> `SHA256SUMS`)
///    using Apple's `Security.framework` (`SecKeyVerifySignature`) and `CryptoKit` (no external `gpg` binary required).
/// 2. Same-release consistency across rootfs, kernel, and initrd (pinning `/current/` to a concrete `serial`
///    from `unpacked/build-info.txt` and verifying directory + serial alignment).
/// 3. Streaming SHA-256 verification of every downloaded file against its signed `SHA256SUMS` entry
///    before decompression, extraction, or installation.
public struct UbuntuImageVerifier: Sendable {
    /// Fingerprint of the official Ubuntu "UEC Image Automatic Signing Key <cdimage@ubuntu.com>" (RSA-4096).
    public static let officialUbuntuCloudSigningFingerprint = "D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81"

    /// Raw RFC 4880 Tag 6 (v4 RSA-4096) public key packet body for `D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81`.
    private static let officialUbuntuCloudPublicKeyPacketBase64 = """
    BEqwKTUBEAC8V01JGfeYVVlwlcr0dmwF8n+We/lbxwArjR/gZlH7/MJEZnALQHUrDTpD3SkfbsjQ\
    geNt8eS3Jyzoc2r3t2nos4rXPH4kIzAvtqslz6Ns4ZYjoHVkVC2oV8vYbxER+3/lDjTWVII7omtD\
    VvqH33QlqYZ8+bQbs21lZb2ROJIQCiH0YzaqYR0I2SEykBL873V0ygdyW/mCMwniXTLUyGAUV4/2\
    8NOzw/6LGvJElJe4UqwQxl/aXtPIJjPka8LA8+nDi5/u6WEgDWgBhLEHvQG1BNdttm3WCjbu4zS3\
    mNfNBidTamZfOaMJUZVYxhOB5kNQqyR4eYqFK/U+305eLrZ05ocadsmcQWkHQVbgt+g4yyFNl56N\
    5AirkFjVtfArkUJfINGgJ7gkSeyqTJK24f33vsIpPwRQ5eFn7H4PwGc0Piym73YLJnlR94LNEG0c\
    eOJ7u1r+WuaesIj+lKIZsG/rRLf7besaMCCtPcimVgEAmBoIdpTpdP3aa54w/dvfSwW47mGY14G5\
    PBk/0MDy2Y5HOeXat3RXpGZZFh7zbwSQ93RhYH3bNPNd5lMu3ZRkYX19FWxoLCi5lx4K3flYhiol\
    Z5i4KxJCoGRobsKjm74Xv2QlvCXYyAk5BnAQCsu5hKZ1sOhQADCcKz1Zbg8JRc3vmelaJ/VFvHTz\
    s4hJTUvOowARAQAB
    """

    public struct TrustedOpenPGPPublicKey: Equatable, Sendable {
        public let publicKeyPacketBody: Data
        public let fingerprintHex: String
        public let keyIDHex: String
        public let modulusBytes: Data
        public let exponentBytes: Data

        public init(publicKeyPacketBody: Data, expectedFingerprintHex: String? = nil) throws {
            let parsed = try UbuntuImageVerifier.parseRSAPublicKeyPacketBody(publicKeyPacketBody)
            let computedFP = UbuntuImageVerifier.computeV4FingerprintHex(publicKeyPacketBody: publicKeyPacketBody)
            if let expected = expectedFingerprintHex?.uppercased(), computedFP != expected {
                throw AgentVMError.imageVerificationFailed(
                    "Trusted signing key fingerprint mismatch (expected \(expected), got \(computedFP))."
                )
            }
            self.publicKeyPacketBody = publicKeyPacketBody
            self.fingerprintHex = computedFP
            self.keyIDHex = String(computedFP.suffix(16))
            self.modulusBytes = parsed.modulus
            self.exponentBytes = parsed.exponent
        }

        public static var officialUbuntuCloudKey: TrustedOpenPGPPublicKey {
            guard let data = Data(base64Encoded: UbuntuImageVerifier.officialUbuntuCloudPublicKeyPacketBase64),
                  let key = try? TrustedOpenPGPPublicKey(
                      publicKeyPacketBody: data,
                      expectedFingerprintHex: UbuntuImageVerifier.officialUbuntuCloudSigningFingerprint
                  ) else {
                preconditionFailure("Embedded official Ubuntu Cloud Image Builder PGP public key is invalid.")
            }
            return key
        }

        internal func makeSecKey() throws -> SecKey {
            let der = UbuntuImageVerifier.encodeRSAPublicKeyPKCS1DER(modulus: modulusBytes, exponent: exponentBytes)
            let attrs: [String: Any] = [
                kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
                kSecAttrKeySizeInBits as String: modulusBytes.count * 8
            ]
            var error: Unmanaged<CFError>?
            guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error) else {
                let reason = error?.takeRetainedValue().localizedDescription ?? "unknown Security error"
                throw AgentVMError.imageVerificationFailed("Failed to load trusted RSA signing key: \(reason)")
            }
            return key
        }
    }

    public struct VerifiedSignatureInfo: Equatable, Sendable {
        public let issuerFingerprintHex: String?
        public let issuerKeyIDHex: String?
        public let createdAt: Date?
        public let hashAlgorithmName: String
    }

    public let trustedKey: TrustedOpenPGPPublicKey

    public init(trustedKey: TrustedOpenPGPPublicKey = .officialUbuntuCloudKey) {
        self.trustedKey = trustedKey
    }

    // MARK: - OpenPGP v4 Detached Signature Verification

    /// Verifies an OpenPGP v4 RSA detached signature (ASCII-armored or raw binary) over `data`.
    @discardableResult
    public func verifyDetachedSignature(
        data: Data,
        signature: Data,
        contextLabel: String = "SHA256SUMS"
    ) throws -> VerifiedSignatureInfo {
        let packetBytes = try decodeArmoredOrBinarySignature(signature, contextLabel: contextLabel)
        let sigPacket = try parseSignaturePacket(packetBytes, contextLabel: contextLabel)

        // Issuer binding check: must explicitly match the trusted signing key
        if let sigFP = sigPacket.issuerFingerprintHex {
            guard sigFP == trustedKey.fingerprintHex else {
                throw AgentVMError.imageVerificationFailed(
                    "\(contextLabel) signature was created by untrusted key \(sigFP) (expected official Ubuntu key \(trustedKey.fingerprintHex)). Existing VM disk and task queue were preserved."
                )
            }
        } else if let sigKeyID = sigPacket.issuerKeyIDHex {
            guard sigKeyID == trustedKey.keyIDHex else {
                throw AgentVMError.imageVerificationFailed(
                    "\(contextLabel) signature was created by untrusted key ID \(sigKeyID) (expected \(trustedKey.keyIDHex)). Existing VM disk and task queue were preserved."
                )
            }
        } else {
            throw AgentVMError.imageVerificationFailed(
                "\(contextLabel) PGP signature does not declare an issuer key ID or fingerprint. Existing VM disk and task queue were preserved."
            )
        }

        // Build RFC 4880 Section 5.2.4 v4 signature hash payload:
        // H(data || header || 0x04 || 0xFF || uint32BE(header.count))
        var header = Data()
        header.append(0x04) // version 4
        header.append(sigPacket.sigType)
        header.append(sigPacket.pubKeyAlgo)
        header.append(sigPacket.hashAlgo)
        let hashedCount = UInt16(sigPacket.hashedSubpackets.count)
        header.append(UInt8((hashedCount >> 8) & 0xFF))
        header.append(UInt8(hashedCount & 0xFF))
        header.append(sigPacket.hashedSubpackets)

        let headerLen = UInt32(header.count)
        var trailer = Data([0x04, 0xFF])
        trailer.append(UInt8((headerLen >> 24) & 0xFF))
        trailer.append(UInt8((headerLen >> 16) & 0xFF))
        trailer.append(UInt8((headerLen >> 8) & 0xFF))
        trailer.append(UInt8(headerLen & 0xFF))

        let digest: Data
        let secKeyAlgorithm: SecKeyAlgorithm
        let hashName: String
        switch sigPacket.hashAlgo {
        case 8: // SHA-256
            var hasher = SHA256()
            hasher.update(data: data)
            hasher.update(data: header)
            hasher.update(data: trailer)
            digest = Data(hasher.finalize())
            secKeyAlgorithm = .rsaSignatureDigestPKCS1v15SHA256
            hashName = "SHA-256"
        case 9: // SHA-384
            var hasher = SHA384()
            hasher.update(data: data)
            hasher.update(data: header)
            hasher.update(data: trailer)
            digest = Data(hasher.finalize())
            secKeyAlgorithm = .rsaSignatureDigestPKCS1v15SHA384
            hashName = "SHA-384"
        case 10: // SHA-512
            var hasher = SHA512()
            hasher.update(data: data)
            hasher.update(data: header)
            hasher.update(data: trailer)
            digest = Data(hasher.finalize())
            secKeyAlgorithm = .rsaSignatureDigestPKCS1v15SHA512
            hashName = "SHA-512"
        default:
            throw AgentVMError.imageVerificationFailed(
                "\(contextLabel) PGP signature uses unsupported or weak hash algorithm (\(sigPacket.hashAlgo)). Only SHA-256, SHA-384, and SHA-512 are accepted."
            )
        }

        guard digest.count >= 2, digest[0] == sigPacket.left16[0], digest[1] == sigPacket.left16[1] else {
            throw AgentVMError.imageVerificationFailed(
                "\(contextLabel) PGP signature verification failed (digest prefix mismatch — file may be modified or corrupted). Existing VM disk and task queue were preserved."
            )
        }

        let modulusLen = trustedKey.modulusBytes.count
        guard sigPacket.rsaSignatureMPI.count <= modulusLen else {
            throw AgentVMError.imageVerificationFailed(
                "\(contextLabel) PGP signature length (\(sigPacket.rsaSignatureMPI.count) bytes) exceeds trusted RSA key modulus (\(modulusLen) bytes)."
            )
        }
        var paddedSig = Data(repeating: 0, count: modulusLen - sigPacket.rsaSignatureMPI.count)
        paddedSig.append(sigPacket.rsaSignatureMPI)

        let secKey = try trustedKey.makeSecKey()
        var cfError: Unmanaged<CFError>?
        let valid = SecKeyVerifySignature(
            secKey,
            secKeyAlgorithm,
            digest as CFData,
            paddedSig as CFData,
            &cfError
        )
        guard valid else {
            let detail = cfError?.takeRetainedValue().localizedDescription ?? "cryptographic signature mismatch"
            throw AgentVMError.imageVerificationFailed(
                "\(contextLabel) PGP signature verification failed (\(detail)). Existing VM disk and task queue were preserved."
            )
        }

        return VerifiedSignatureInfo(
            issuerFingerprintHex: sigPacket.issuerFingerprintHex,
            issuerKeyIDHex: sigPacket.issuerKeyIDHex,
            createdAt: sigPacket.creationTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            hashAlgorithmName: hashName
        )
    }

    // MARK: - SHA256SUMS Parsing & Streaming Verification

    /// Parses a GNU `SHA256SUMS` manifest into `[filename: lowercaseHexSHA256]`.
    public static func parseSHA256SUMS(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            // Expected format: "<64-hex-chars> [* ]<filename>"
            guard line.count >= 66 else { continue }
            let hashPart = String(line.prefix(64)).lowercased()
            guard hashPart.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
                continue
            }
            let rest = line.dropFirst(64)
            guard rest.first == " " || rest.first == "\t" else { continue }
            var name = rest.drop(while: { $0 == " " || $0 == "\t" })
            if name.first == "*" {
                name = name.dropFirst()
            }
            var normalized = String(name)
            while normalized.hasPrefix("./") {
                normalized = String(normalized.dropFirst(2))
            }
            guard !normalized.isEmpty else { continue }
            if let existing = result[normalized], existing != hashPart {
                throw AgentVMError.imageVerificationFailed(
                    "Signed SHA256SUMS contains conflicting entries for \(normalized)."
                )
            }
            result[normalized] = hashPart
        }
        guard !result.isEmpty else {
            throw AgentVMError.imageVerificationFailed("Signed SHA256SUMS manifest is empty or unreadable.")
        }
        return result
    }

    /// Streams a file from disk in 1 MB chunks and computes its lowercase hex SHA-256 digest.
    public static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Verifies that `expectedFilename` is listed in `signedManifest` and that the file at `url` matches its SHA-256 digest.
    public static func verifyFile(
        at url: URL,
        expectedFilename: String,
        signedManifest: [String: String],
        artifactLabel: String
    ) throws {
        guard let expectedHash = signedManifest[expectedFilename] else {
            throw AgentVMError.imageVerificationFailed(
                "Signed official SHA256SUMS does not contain an entry for \(artifactLabel) (\(expectedFilename)); refusing to install an unverified file. Existing VM disk and task queue were preserved."
            )
        }
        let actualHash = try sha256Hex(ofFileAt: url)
        guard actualHash == expectedHash else {
            throw AgentVMError.imageVerificationFailed(
                "SHA-256 checksum mismatch for \(artifactLabel) (\(expectedFilename)): expected \(expectedHash.prefix(16))..., got \(actualHash.prefix(16)).... Existing VM disk and task queue were preserved."
            )
        }
    }

    // MARK: - Release Pinning & Same-Release Validation

    /// Parses `serial=<value>` from Ubuntu's `unpacked/build-info.txt`.
    public static func parseBuildInfoSerial(_ text: String) -> String? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("serial=") {
                let value = String(line.dropFirst("serial=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty,
                      !value.contains(".."),
                      value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else {
                    return nil
                }
                return value
            }
        }
        return nil
    }

    /// Pins a `/current/` Ubuntu cloud-images URL to a specific immutable release `/<serial>/`.
    public static func pinCurrentReleaseURL(_ urlString: String, serial: String) -> String {
        guard urlString.contains("/current/") else { return urlString }
        return urlString.replacingOccurrences(of: "/current/", with: "/\(serial)/")
    }

    /// Extracts a release serial (e.g. `20261213` or `20261213.1`) from a rootfs `SHA256SUMS` manifest
    /// if it contains Ubuntu's `.image_changelog.json` entries (e.g. `*.20261017.20261213.image_changelog.json`).
    public static func extractChangelogSerial(fromSHA256SUMS manifest: [String: String]) -> String? {
        for name in manifest.keys where name.hasSuffix(".image_changelog.json") {
            let stem = name.dropLast(".image_changelog.json".count)
            let parts = stem.split(separator: ".")
            if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) {
                return String(last)
            }
            // Handle serials with sub-revision like 20261213.1
            if parts.count >= 2 {
                let prev = parts[parts.count - 2]
                let last = parts[parts.count - 1]
                if prev.count == 8, prev.allSatisfy(\.isNumber), last.allSatisfy(\.isNumber) {
                    return "\(prev).\(last)"
                }
            }
        }
        return nil
    }

    /// Ensures rootfs, kernel, and initrd URLs belong to the exact same Ubuntu release directory and serial.
    public static func validateSameRelease(
        imageURL: URL,
        kernelURL: URL,
        initrdURL: URL,
        rootfsManifest: [String: String]? = nil,
        bootBuildInfoSerial: String? = nil
    ) throws {
        let rootfsDir = imageURL.deletingLastPathComponent().standardized
        let kernelDir = kernelURL.deletingLastPathComponent().standardized
        let initrdDir = initrdURL.deletingLastPathComponent().standardized

        guard kernelDir == initrdDir else {
            throw AgentVMError.imageVerificationFailed(
                "Ubuntu kernel and initrd URLs do not belong to the same release directory (\(kernelDir.absoluteString) vs \(initrdDir.absoluteString)). Existing VM disk and task queue were preserved."
            )
        }

        let sameDir = (rootfsDir == kernelDir)
        let unpackedChild = (kernelDir.lastPathComponent == "unpacked" && kernelDir.deletingLastPathComponent().standardized == rootfsDir)
        guard sameDir || unpackedChild else {
            throw AgentVMError.imageVerificationFailed(
                "Ubuntu rootfs, kernel, and initrd URLs do not belong to the same release (\(rootfsDir.absoluteString) vs \(kernelDir.absoluteString)). Existing VM disk and task queue were preserved."
            )
        }

        if let serial = bootBuildInfoSerial {
            let releaseComponent = rootfsDir.lastPathComponent
            if isLikelyReleaseSerial(releaseComponent) && releaseComponent != serial {
                throw AgentVMError.imageVerificationFailed(
                    "Ubuntu release mismatch: URL directory is \(releaseComponent), but build-info.txt reports serial \(serial). Existing VM disk and task queue were preserved."
                )
            }
            if let rootfsManifest,
               let changelogSerial = extractChangelogSerial(fromSHA256SUMS: rootfsManifest),
               changelogSerial != serial {
                throw AgentVMError.imageVerificationFailed(
                    "Ubuntu release mismatch: kernel/initrd build-info.txt reports serial \(serial), but rootfs SHA256SUMS belongs to release \(changelogSerial). Existing VM disk and task queue were preserved."
                )
            }
        }
    }

    private static func isLikelyReleaseSerial(_ component: String) -> Bool {
        let parts = component.split(separator: ".")
        guard let first = parts.first, first.count == 8, first.allSatisfy(\.isNumber) else {
            return false
        }
        return parts.dropFirst().allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    // MARK: - OpenPGP Packet & ASN.1 Internals

    private struct ParsedSignaturePacket {
        let sigType: UInt8
        let pubKeyAlgo: UInt8
        let hashAlgo: UInt8
        let hashedSubpackets: Data
        let issuerFingerprintHex: String?
        let issuerKeyIDHex: String?
        let creationTimestamp: UInt32?
        let left16: [UInt8]
        let rsaSignatureMPI: Data
    }

    private func decodeArmoredOrBinarySignature(_ data: Data, contextLabel: String) throws -> Data {
        if let text = String(data: data, encoding: .utf8),
           text.contains("-----BEGIN PGP SIGNATURE-----") {
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
            guard let beginIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "-----BEGIN PGP SIGNATURE-----" }),
                  let endIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "-----END PGP SIGNATURE-----" }),
                  endIdx > beginIdx else {
                throw AgentVMError.imageVerificationFailed("\(contextLabel) ASCII-armored PGP signature is malformed.")
            }
            var idx = beginIdx + 1
            // Skip armor headers up to the first blank line
            while idx < endIdx && !lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
                idx += 1
            }
            if idx < endIdx { idx += 1 }
            var b64 = ""
            var crcLine: String?
            while idx < endIdx {
                let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("=") {
                    crcLine = String(trimmed.dropFirst())
                    break
                }
                b64.append(trimmed)
                idx += 1
            }
            guard let decoded = Data(base64Encoded: b64), !decoded.isEmpty else {
                throw AgentVMError.imageVerificationFailed("\(contextLabel) ASCII-armored PGP signature has invalid Base64 payload.")
            }
            if let crcLine, let crcBytes = Data(base64Encoded: crcLine), crcBytes.count == 3 {
                let expectedCRC = (UInt32(crcBytes[0]) << 16) | (UInt32(crcBytes[1]) << 8) | UInt32(crcBytes[2])
                let actualCRC = Self.crc24(decoded)
                guard actualCRC == expectedCRC else {
                    throw AgentVMError.imageVerificationFailed("\(contextLabel) ASCII-armored PGP signature failed CRC-24 integrity check.")
                }
            }
            return decoded
        }
        guard !data.isEmpty else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature file is empty.")
        }
        return data
    }

    private func parseSignaturePacket(_ bytes: Data, contextLabel: String) throws -> ParsedSignaturePacket {
        var offset = 0
        guard bytes.count >= 3 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature packet is truncated.")
        }
        let ctb = bytes[offset]
        offset += 1
        guard (ctb & 0x80) != 0 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature has invalid packet tag byte.")
        }

        let tag: UInt8
        let bodyLen: Int
        if (ctb & 0x40) != 0 {
            // New packet format (RFC 4880 §4.2.2)
            tag = ctb & 0x3F
            guard offset < bytes.count else {
                throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature length is truncated.")
            }
            let l1 = bytes[offset]
            offset += 1
            if l1 < 192 {
                bodyLen = Int(l1)
            } else if l1 < 224 {
                guard offset < bytes.count else {
                    throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature length is truncated.")
                }
                let l2 = bytes[offset]
                offset += 1
                bodyLen = ((Int(l1) - 192) << 8) + Int(l2) + 192
            } else if l1 == 255 {
                guard offset + 4 <= bytes.count else {
                    throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature length is truncated.")
                }
                bodyLen = (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
                offset += 4
            } else {
                throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature uses unsupported partial body length.")
            }
        } else {
            // Old packet format (RFC 4880 §4.2.1)
            tag = (ctb >> 2) & 0x0F
            let lenType = ctb & 0x03
            switch lenType {
            case 0:
                guard offset < bytes.count else {
                    throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature length is truncated.")
                }
                bodyLen = Int(bytes[offset])
                offset += 1
            case 1:
                guard offset + 2 <= bytes.count else {
                    throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature length is truncated.")
                }
                bodyLen = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
                offset += 2
            case 2:
                guard offset + 4 <= bytes.count else {
                    throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature length is truncated.")
                }
                bodyLen = (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
                offset += 4
            default:
                bodyLen = bytes.count - offset
            }
        }

        guard tag == 2 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP file is not a signature packet (tag \(tag)).")
        }
        guard bodyLen > 0, offset + bodyLen <= bytes.count else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature packet body is truncated.")
        }

        let body = Data(bytes[offset..<(offset + bodyLen)])
        var pos = 0
        guard body.count >= 6 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature packet header is truncated.")
        }
        let version = body[pos]; pos += 1
        guard version == 4 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature version \(version) is unsupported (only v4 is accepted).")
        }
        let sigType = body[pos]; pos += 1
        guard sigType == 0x00 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature type 0x\(String(format: "%02x", sigType)) is unsupported (expected binary document signature 0x00).")
        }
        let pubKeyAlgo = body[pos]; pos += 1
        guard pubKeyAlgo == 1 || pubKeyAlgo == 3 else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature uses unsupported public key algorithm (\(pubKeyAlgo)); expected RSA.")
        }
        let hashAlgo = body[pos]; pos += 1

        let hashedLen = (Int(body[pos]) << 8) | Int(body[pos + 1])
        pos += 2
        guard pos + hashedLen <= body.count else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature hashed subpackets are truncated.")
        }
        let hashedSubpackets = Data(body[pos..<(pos + hashedLen)])
        pos += hashedLen

        guard pos + 2 <= body.count else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature unhashed subpackets length is truncated.")
        }
        let unhashedLen = (Int(body[pos]) << 8) | Int(body[pos + 1])
        pos += 2
        guard pos + unhashedLen <= body.count else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature unhashed subpackets are truncated.")
        }
        let unhashedSubpackets = Data(body[pos..<(pos + unhashedLen)])
        pos += unhashedLen

        guard pos + 4 <= body.count else {
            throw AgentVMError.imageVerificationFailed("\(contextLabel) PGP signature digest prefix or MPI is truncated.")
        }
        let left16 = [body[pos], body[pos + 1]]
        pos += 2

        let (mpiData, nextPos) = try Self.readMPI(from: body, offset: pos)
        pos = nextPos

        let hashedMeta = parseSubpackets(hashedSubpackets)
        let unhashedMeta = parseSubpackets(unhashedSubpackets)

        return ParsedSignaturePacket(
            sigType: sigType,
            pubKeyAlgo: pubKeyAlgo,
            hashAlgo: hashAlgo,
            hashedSubpackets: hashedSubpackets,
            issuerFingerprintHex: hashedMeta.issuerFingerprintHex ?? unhashedMeta.issuerFingerprintHex,
            issuerKeyIDHex: hashedMeta.issuerKeyIDHex ?? unhashedMeta.issuerKeyIDHex,
            creationTimestamp: hashedMeta.creationTimestamp,
            left16: left16,
            rsaSignatureMPI: mpiData
        )
    }

    private struct SubpacketMetadata {
        var issuerFingerprintHex: String?
        var issuerKeyIDHex: String?
        var creationTimestamp: UInt32?
    }

    private func parseSubpackets(_ data: Data) -> SubpacketMetadata {
        var meta = SubpacketMetadata()
        var pos = 0
        while pos < data.count {
            let l1 = data[pos]
            pos += 1
            let subLen: Int
            if l1 < 192 {
                subLen = Int(l1)
            } else if l1 < 255 {
                guard pos < data.count else { break }
                let l2 = data[pos]
                pos += 1
                subLen = ((Int(l1) - 192) << 8) + Int(l2) + 192
            } else {
                guard pos + 4 <= data.count else { break }
                subLen = (Int(data[pos]) << 24) | (Int(data[pos + 1]) << 16) | (Int(data[pos + 2]) << 8) | Int(data[pos + 3])
                pos += 4
            }
            guard subLen >= 1, pos + subLen <= data.count else { break }
            let subType = data[pos] & 0x7F
            let payload = data[(pos + 1)..<(pos + subLen)]
            pos += subLen

            switch subType {
            case 2 where payload.count == 4:
                let b = Array(payload)
                meta.creationTimestamp = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
            case 16 where payload.count == 8:
                meta.issuerKeyIDHex = payload.map { String(format: "%02X", $0) }.joined()
            case 33 where payload.count == 21 && payload.first == 4:
                meta.issuerFingerprintHex = payload.dropFirst().map { String(format: "%02X", $0) }.joined()
            default:
                break
            }
        }
        return meta
    }

    internal static func computeV4FingerprintHex(publicKeyPacketBody: Data) -> String {
        var hasher = Insecure.SHA1()
        var prefix = Data([0x99])
        let len = UInt16(publicKeyPacketBody.count)
        prefix.append(UInt8((len >> 8) & 0xFF))
        prefix.append(UInt8(len & 0xFF))
        hasher.update(data: prefix)
        hasher.update(data: publicKeyPacketBody)
        return hasher.finalize().map { String(format: "%02X", $0) }.joined()
    }

    internal static func parseRSAPublicKeyPacketBody(_ body: Data) throws -> (modulus: Data, exponent: Data) {
        guard body.count >= 6 else {
            throw AgentVMError.imageVerificationFailed("OpenPGP public key packet is truncated.")
        }
        guard body[0] == 4 else {
            throw AgentVMError.imageVerificationFailed("OpenPGP public key version \(body[0]) is unsupported (expected v4).")
        }
        let algo = body[5]
        guard algo == 1 || algo == 3 else {
            throw AgentVMError.imageVerificationFailed("OpenPGP public key algorithm \(algo) is unsupported (expected RSA).")
        }
        let (modulus, pos1) = try readMPI(from: body, offset: 6)
        let (exponent, _) = try readMPI(from: body, offset: pos1)
        return (modulus, exponent)
    }

    internal static func readMPI(from data: Data, offset: Int) throws -> (Data, Int) {
        guard offset + 2 <= data.count else {
            throw AgentVMError.imageVerificationFailed("OpenPGP MPI length header is truncated.")
        }
        let bitCount = (Int(data[offset]) << 8) | Int(data[offset + 1])
        let byteCount = (bitCount + 7) / 8
        let start = offset + 2
        guard byteCount > 0, start + byteCount <= data.count else {
            throw AgentVMError.imageVerificationFailed("OpenPGP MPI payload is truncated.")
        }
        return (Data(data[start..<(start + byteCount)]), start + byteCount)
    }

    /// Encodes RSA `(n, e)` into ASN.1 DER `RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }`.
    internal static func encodeRSAPublicKeyPKCS1DER(modulus: Data, exponent: Data) -> Data {
        let modTLV = derInteger(modulus)
        let expTLV = derInteger(exponent)
        var seqContent = Data()
        seqContent.append(modTLV)
        seqContent.append(expTLV)
        var out = Data([0x30])
        out.append(derLength(seqContent.count))
        out.append(seqContent)
        return out
    }

    private static func derInteger(_ unsignedBigEndian: Data) -> Data {
        var bytes = unsignedBigEndian
        while bytes.count > 1 && bytes.first == 0x00 {
            bytes.removeFirst()
        }
        if let first = bytes.first, (first & 0x80) != 0 {
            bytes.insert(0x00, at: 0)
        }
        var out = Data([0x02])
        out.append(derLength(bytes.count))
        out.append(bytes)
        return out
    }

    private static func derLength(_ len: Int) -> Data {
        if len < 0x80 {
            return Data([UInt8(len)])
        }
        var tmp = len
        var lenBytes: [UInt8] = []
        while tmp > 0 {
            lenBytes.insert(UInt8(tmp & 0xFF), at: 0)
            tmp >>= 8
        }
        var out = Data([0x80 | UInt8(lenBytes.count)])
        out.append(contentsOf: lenBytes)
        return out
    }

    private static func crc24(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xB704CE
        for byte in data {
            crc ^= UInt32(byte) << 16
            for _ in 0..<8 {
                crc <<= 1
                if (crc & 0x1000000) != 0 {
                    crc ^= 0x1864CFB
                }
            }
        }
        return crc & 0xFFFFFF
    }
}
