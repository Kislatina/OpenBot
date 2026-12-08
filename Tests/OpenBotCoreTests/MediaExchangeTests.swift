import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OpenBotCore

@Suite("Bidirectional Media Exchange, Vision & Library Tests")
struct MediaExchangeTests {

    private func makeTempDir(_ prefix: String = "openbot_media_test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeSyntheticPNG(at url: URL, width: Int, height: Int) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MediaExchangeError.processingFailed("Failed to create CGContext")
        }
        ctx.setFillColor(red: 0.15, green: 0.55, blue: 0.90, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw MediaExchangeError.processingFailed("Failed to create PNG destination")
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw MediaExchangeError.processingFailed("Failed to finalize PNG")
        }
    }

    @Test("MediaExchangeConfig clamps bounds and AppConfig decodes legacy JSON cleanly")
    func mediaConfigDefaultsAndBackwardsCompatibility() throws {
        let clamped = MediaExchangeConfig(
            maxIncomingDownloadMB: 99999,
            maxOutgoingUploadMB: 0,
            inboxRetentionDays: 500,
            visionMaxImageDimension: 128,
            maxVideoKeyframes: 99,
            albumCoalesceWindowMs: 50
        )
        #expect(clamped.maxIncomingDownloadMB == 2000)
        #expect(clamped.maxOutgoingUploadMB == 1)
        #expect(clamped.inboxRetentionDays == 90)
        #expect(clamped.visionMaxImageDimension == 512)
        #expect(clamped.maxVideoKeyframes == 8)
        #expect(clamped.albumCoalesceWindowMs == 200)

        // Legacy AppConfig JSON without `mediaExchange` key
        let legacyJSON = #"{"schemaVersion": 2}"#
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.mediaExchange.enabled == true)
        #expect(decoded.mediaExchange.inboxRetentionDays == 7)
    }

    @Test("OutgoingTelegramMediaRequest parses single files, albums, media IDs, and flags")
    func outgoingMediaRequestParsing() throws {
        let singleJSON = """
        {"file_path": "/tmp/shot.png", "caption": "Latest screenshot", "kind": "photo", "spoiler": true, "silent": true, "reply_to_message_id": 42}
        """
        let single = try OutgoingTelegramMediaRequest.parse(from: singleJSON).get()
        #expect(single.filePaths == ["/tmp/shot.png"])
        #expect(single.caption == "Latest screenshot")
        #expect(single.mode == .photo)
        #expect(single.spoiler == true)
        #expect(single.silent == true)
        #expect(single.replyToMessageID == "42")

        let albumJSON = """
        {"media_ids": ["med_11111111", "med_22222222"], "caption": "Hotel receipts", "force_document": true}
        """
        let album = try OutgoingTelegramMediaRequest.parse(from: albumJSON).get()
        #expect(album.mediaIDs == ["med_11111111", "med_22222222"])
        #expect(album.forceDocument == true)

        let emptyResult = OutgoingTelegramMediaRequest.parse(from: "{}")
        if case .failure = emptyResult {
            #expect(true)
        } else {
            Issue.record("Expected failure for empty tg_send_media JSON")
        }
    }

    @Test("MediaProcessingService validates outgoing files, blocks secrets, and resizes images for vision")
    func mediaProcessingSecurityAndVision() throws {
        let dir = try makeTempDir("openbot_proc")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Create a real 1200x800 PNG
        let imgURL = dir.appendingPathComponent("receipt.png")
        try writeSyntheticPNG(at: imgURL, width: 1200, height: 800)

        let valid = MediaProcessingService.validateOutgoingFile(path: imgURL.path, maxUploadMB: 50)
        #expect((try? valid.get().path) == imgURL.standardizedFileURL.resolvingSymlinksInPath().path)

        // Block sensitive files (.env, .session)
        let envURL = dir.appendingPathComponent(".env")
        try "SECRET_KEY=123".write(to: envURL, atomically: true, encoding: .utf8)
        if case .failure(.blockedSensitivePath) = MediaProcessingService.validateOutgoingFile(path: envURL.path) {
            #expect(true)
        } else {
            Issue.record("Expected .env to be blocked by outgoing media security policy")
        }

        let sessionURL = dir.appendingPathComponent("telethon.session")
        try Data([0x01, 0x02]).write(to: sessionURL)
        if case .failure(.blockedSensitivePath) = MediaProcessingService.validateOutgoingFile(path: sessionURL.path) {
            #expect(true)
        } else {
            Issue.record("Expected .session file to be blocked by outgoing media security policy")
        }

        // Reject directory
        if case .failure(.directoryNotSupported) = MediaProcessingService.validateOutgoingFile(path: dir.path) {
            #expect(true)
        } else {
            Issue.record("Expected directory to be rejected")
        }

        // Dimensions & vision resize
        let dims = MediaProcessingService.imageDimensions(at: imgURL)
        #expect(dims?.width == 1200)
        #expect(dims?.height == 800)

        let attachment = MediaProcessingService.prepareImageAttachment(
            fromFileAt: imgURL,
            maxDimension: 600,
            compressionQuality: 0.8,
            label: "Receipt photo"
        )
        #expect(attachment != nil)
        #expect(attachment?.mimeType == "image/jpeg")
        #expect(attachment?.dataURI.hasPrefix("data:image/jpeg;base64,") == true)
        #expect((attachment?.base64Data.count ?? 0) > 100)

        // ChatMessage.strippingAttachments keeps text but removes base64 payloads
        let msg = ChatMessage(role: "user", content: "Check this receipt", attachments: attachment.map { [$0] })
        #expect(msg.attachments?.count == 1)
        let stripped = msg.strippingAttachments()
        #expect(stripped.attachments == nil)
        #expect(stripped.content == "Check this receipt")
    }

    @Test("MediaLibraryStore separates ephemeral inbox from permanent saved library, prunes expired inbox, and links Obsidian Vault")
    func mediaLibraryLifecycleAndVaultLink() async throws {
        let root = try makeTempDir("openbot_lib")
        defer { try? FileManager.default.removeItem(at: root) }

        let inboxDir = root.appendingPathComponent("Inbox", isDirectory: true)
        let savedDir = root.appendingPathComponent("SavedLibrary", isDirectory: true)
        let vaultDir = root.appendingPathComponent("Vault", isDirectory: true)
        let indexURL = root.appendingPathComponent("index.json")
        try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)

        let cfg = MediaExchangeConfig(
            enabled: true,
            inboxDirectoryPath: inboxDir.path,
            savedLibraryDirectoryPath: savedDir.path,
            inboxRetentionDays: 7
        )
        let vaultCfg = MemoryVaultPluginConfig(enabled: true, vaultPath: vaultDir.path)
        let vaultPlugin = ObsidianVaultPlugin()
        let store = MediaLibraryStore(indexFileURL: indexURL)

        // 1. Register two incoming photos in ephemeral inbox
        let photo1 = inboxDir.appendingPathComponent("tg_photo_1.png")
        let photo2 = inboxDir.appendingPathComponent("tg_photo_2.png")
        try writeSyntheticPNG(at: photo1, width: 400, height: 300)
        try writeSyntheticPNG(at: photo2, width: 320, height: 240)

        let inbox1 = store.registerInboxItem(
            kind: .photo,
            filePath: photo1.path,
            width: 400,
            height: 300,
            caption: "Hotel invoice in Vienna"
        )
        let inbox2 = store.registerInboxItem(
            kind: .photo,
            filePath: photo2.path,
            width: 320,
            height: 240,
            caption: "Random meme for context"
        )
        #expect(inbox1.scope == .inbox)
        #expect(inbox1.id.hasPrefix("med_"))

        // 2. Promote inbox1 to permanent saved library with Vault link via agent tool query
        let saveJSON = """
        {
            "action": "save",
            "media_id": "\(inbox1.id)",
            "title": "Vienna Hotel Receipt",
            "category": "Receipts",
            "tags": ["hotel", "vienna", "travel"],
            "summary": "Hotel invoice totaling EUR 240 for Vienna trip",
            "link_to_vault": true
        }
        """
        let saveOut = await store.executeAgentQuery(
            saveJSON,
            config: cfg,
            vaultPlugin: vaultPlugin,
            vaultConfig: vaultCfg
        )
        #expect(saveOut.ok == true)
        #expect(saveOut.text.contains("Saved media permanently"))

        let savedItem = store.item(withID: inbox1.id)
        #expect(savedItem?.scope == .saved)
        #expect(savedItem?.filePath.hasPrefix(savedDir.path) == true)
        #expect(FileManager.default.fileExists(atPath: savedItem?.filePath ?? "") == true)
        #expect(FileManager.default.fileExists(atPath: photo1.path) == false) // moved out of inbox
        #expect(savedItem?.vaultNotePath != nil)
        #expect(FileManager.default.fileExists(atPath: savedItem?.vaultNotePath ?? "") == true)

        // 3. Prune expired inbox (simulate 10 days later) -> inbox2 removed, savedItem untouched!
        let futureDate = Date().addingTimeInterval(10 * 86_400)
        let pruned = store.pruneExpiredInbox(retentionDays: 7, inboxDirectoryPath: inboxDir.path, now: futureDate)
        #expect(pruned == 1)
        #expect(store.item(withID: inbox2.id) == nil)
        #expect(FileManager.default.fileExists(atPath: photo2.path) == false)
        #expect(store.item(withID: inbox1.id)?.scope == .saved)
        #expect(FileManager.default.fileExists(atPath: savedItem?.filePath ?? "") == true)

        // 4. Search & Inspect via agent tool query
        let searchOut = await store.executeAgentQuery(
            #"{"action": "search", "query": "vienna hotel"}"#,
            config: cfg
        )
        #expect(searchOut.ok == true)
        #expect(searchOut.text.contains(inbox1.id))

        let inspectOut = await store.executeAgentQuery(
            #"{"action": "inspect", "media_id": "\#(inbox1.id)"}"#,
            config: cfg
        )
        #expect(inspectOut.ok == true)
        #expect(inspectOut.visualAttachments.count == 1)

        // 5. Persistence across store reopen
        let reopened = MediaLibraryStore(indexFileURL: indexURL)
        #expect(reopened.item(withID: inbox1.id)?.title == "Vienna Hotel Receipt")
    }

    @Test("OpenBotToolRegistry registers tg_send_media and media_library, and TelegramAgentDaemon supports bidirectional media")
    func toolRegistryAndDaemonScriptMediaSupport() throws {
        let tools = OpenBotToolRegistry.buildTools(
            vmAvailable: false,
            allowOutgoingCall: true,
            skillsEnabled: true
        )
        let names = Set(tools.map(\.name))
        #expect(names.contains("tg_send_media"))
        #expect(names.contains("media_library"))

        let daemon = TelegramAgentDaemon()
        let script = daemon.generateDaemonScript()
        #expect(script.contains("if cmd == \"send_media\":"))
        #expect(script.contains("def detect_media_kind(m):"))
        #expect(script.contains("\"media_grouped_id\": media_grouped_id"))
        #expect(script.contains("max_incoming_media_bytes"))
        #expect(script.contains("SendMessageUploadPhotoAction"))
    }
}
