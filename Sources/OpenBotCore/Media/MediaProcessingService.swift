import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Media Processing & Visual Context Extraction

/// Native macOS media processor (ImageIO + AVFoundation) for preparing photos and video keyframes
/// for multimodal LLM vision and validating outgoing Telegram media files.
public enum MediaProcessingService {

    /// Sensitive path patterns that OpenBot must never exfiltrate via outgoing Telegram media.
    private static let blockedPathSubstrings: [String] = [
        "/.ssh/",
        "/.aws/",
        "/.gnupg/",
        "/library/keychains/",
        "/private/etc/shadow",
        "/etc/shadow",
        "/etc/sudoers"
    ]

    private static let blockedFileNames: Set<String> = [
        ".env",
        ".env.local",
        ".env.production",
        "id_rsa",
        "id_ed25519",
        "id_ecdsa",
        "id_dsa",
        "secrets.json",
        "credentials.json"
    ]

    private static let blockedExtensions: Set<String> = [
        "session",
        "session-journal",
        "keychain",
        "keychain-db",
        "p12",
        "pem"
    ]

    // MARK: - Outgoing File Validation

    /// Validates that a local file exists, is readable, is within size limits, and is not a sensitive secret.
    public static func validateOutgoingFile(
        path rawPath: String,
        maxUploadMB: Int = 500
    ) -> Result<URL, MediaExchangeError> {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.invalidPayload("File path is empty."))
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
        let lowerPath = url.path.lowercased()
        let lowerName = url.lastPathComponent.lowercased()
        let lowerExt = url.pathExtension.lowercased()

        if ProtectedHostShell.overlapsTelegram(url) || blockedPathSubstrings.contains(where: { lowerPath.contains($0) })
            || blockedFileNames.contains(lowerName)
            || blockedExtensions.contains(lowerExt) {
            return .failure(.blockedSensitivePath(url.path))
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return .failure(.fileNotFound(url.path))
        }
        if isDir.boolValue {
            return .failure(.directoryNotSupported(url.path))
        }

        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attrs[.size] as? NSNumber {
            let bytes = fileSize.int64Value
            let limitBytes = Int64(max(1, maxUploadMB)) * 1_048_576
            if bytes > limitBytes {
                return .failure(.fileTooLarge(
                    sizeMB: Double(bytes) / 1_048_576.0,
                    limitMB: maxUploadMB
                ))
            }
        }

        return .success(url)
    }

    // MARK: - Image Inspection & Encoding

    /// Reads basic pixel dimensions of an image without decoding full pixel buffers.
    public static func imageDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else {
            return nil
        }
        return (w, h)
    }

    /// Loads, EXIF-orients, downscales to `maxDimension`, and JPEG-encodes an image into a `ChatMediaAttachment`.
    public static func prepareImageAttachment(
        fromFileAt url: URL,
        maxDimension: Int = 1568,
        compressionQuality: Double = 0.82,
        label: String? = nil
    ) -> ChatMediaAttachment? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let clampedMax = max(256, min(maxDimension, 2048))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: clampedMax
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        guard let jpegData = encodeJPEG(cgImage: cgImage, quality: compressionQuality) else {
            return nil
        }
        return ChatMediaAttachment(
            mimeType: "image/jpeg",
            base64Data: jpegData.base64EncodedString(),
            label: label
        )
    }

    // MARK: - Video Keyframe Extraction

    public struct VideoExtractionResult: Sendable {
        public let attachments: [ChatMediaAttachment]
        public let durationSeconds: Double?
        public let width: Int?
        public let height: Int?
    }

    /// Extracts evenly-spaced JPEG keyframes from a video, video note, or animated clip using native AVFoundation.
    public static func extractVideoKeyframes(
        fromFileAt url: URL,
        maxFrames: Int = 4,
        maxDimension: Int = 1024,
        compressionQuality: Double = 0.78
    ) async -> VideoExtractionResult {
        let asset = AVURLAsset(url: url)
        var durationSec: Double?
        var width: Int?
        var height: Int?

        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite && seconds > 0 {
                durationSec = seconds
            }
        }
        if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
           let naturalSize = try? await videoTrack.load(.naturalSize),
           let transform = try? await videoTrack.load(.preferredTransform) {
            let transformed = naturalSize.applying(transform)
            let w = Int(abs(transformed.width).rounded())
            let h = Int(abs(transformed.height).rounded())
            if w > 0 && h > 0 {
                width = w
                height = h
            }
        }

        let targetCount: Int
        if let dur = durationSec {
            if dur < 1.5 {
                targetCount = 1
            } else if dur < 5.0 {
                targetCount = min(maxFrames, 2)
            } else {
                targetCount = max(1, min(maxFrames, 8))
            }
        } else {
            targetCount = 1
        }

        let timestamps: [CMTime]
        if let dur = durationSec, dur > 0.2 {
            if targetCount == 1 {
                timestamps = [CMTime(seconds: dur * 0.25, preferredTimescale: 600)]
            } else {
                // Sample between 8% and 92% to avoid blank fade-in/fade-out frames
                let startFrac = 0.08
                let endFrac = 0.92
                timestamps = (0..<targetCount).map { idx in
                    let frac = startFrac + (endFrac - startFrac) * (Double(idx) / Double(targetCount - 1))
                    return CMTime(seconds: dur * frac, preferredTimescale: 600)
                }
            }
        } else {
            timestamps = [CMTime.zero]
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let clampedMax = CGFloat(max(256, min(maxDimension, 1568)))
        generator.maximumSize = CGSize(width: clampedMax, height: clampedMax)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        var frames: [ChatMediaAttachment] = []
        for (idx, time) in timestamps.enumerated() {
            guard let (cgImage, actualTime) = try? await generator.image(at: time),
                  let jpegData = encodeJPEG(cgImage: cgImage, quality: compressionQuality) else {
                continue
            }
            let sec = max(0.0, CMTimeGetSeconds(actualTime))
            let label = String(
                format: "[Video frame %d/%d at %d:%02d]",
                idx + 1,
                timestamps.count,
                Int(sec) / 60,
                Int(sec) % 60
            )
            frames.append(ChatMediaAttachment(
                mimeType: "image/jpeg",
                base64Data: jpegData.base64EncodedString(),
                label: label
            ))
        }

        return VideoExtractionResult(
            attachments: frames,
            durationSeconds: durationSec,
            width: width,
            height: height
        )
    }

    // MARK: - Unified Visual Context Builder

    /// Prepares inline vision attachments for any supported image or video file.
    public static func prepareVisualContext(
        forFileAt url: URL,
        kind: TelegramMediaKind,
        mimeType: String? = nil,
        config: MediaExchangeConfig = MediaExchangeConfig()
    ) async -> (attachments: [ChatMediaAttachment], note: String) {
        let isImage = kind == .photo
            || kind == .sticker
            || (kind == .document && TelegramMediaKind.isImageFile(path: url.path, mimeType: mimeType))
        let isVideo = kind == .video
            || kind == .videoNote
            || kind == .animation
            || (kind == .document && TelegramMediaKind.isVideoFile(path: url.path, mimeType: mimeType))

        if isImage {
            if let att = prepareImageAttachment(
                fromFileAt: url,
                maxDimension: config.visionMaxImageDimension,
                compressionQuality: 0.82
            ) {
                return ([att], "Attached visual image for direct vision inspection.")
            }
            return ([], "Could not decode image pixels (format may be animated/vector sticker or unsupported).")
        }

        if isVideo {
            let frameDim = min(config.visionMaxImageDimension, 1024)
            let result = await extractVideoKeyframes(
                fromFileAt: url,
                maxFrames: config.maxVideoKeyframes,
                maxDimension: frameDim
            )
            if !result.attachments.isEmpty {
                let durStr = result.durationSeconds.map { String(format: " (%.1fs)", $0) } ?? ""
                return (
                    result.attachments,
                    "Extracted \(result.attachments.count) chronological keyframes from \(kind.displayName.lowercased())\(durStr) for visual inspection."
                )
            }
            return ([], "Could not extract video keyframes from \(url.lastPathComponent).")
        }

        return ([], "Non-visual \(kind.displayName.lowercased()) attachment; use file path or specialized tools (e.g. DOC_QUERY / MEDIA_QUERY) to inspect.")
    }

    // MARK: - Private Encoding Helper

    private static func encodeJPEG(cgImage: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.3, min(1.0, quality))
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return data as Data
    }
}
