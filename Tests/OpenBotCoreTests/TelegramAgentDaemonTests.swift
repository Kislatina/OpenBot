import Foundation
import Testing
@testable import OpenBotCore

@Suite("TelegramAgentDaemon Tests")
struct TelegramAgentDaemonTests {

    @Test("Daemon script supports marking voice message contents as read and compiles in Python")
    func testDaemonScriptReadMessageContents() throws {
        let daemon = TelegramAgentDaemon()
        let script = daemon.generateDaemonScript()

        #expect(script.contains("from telethon.tl.functions.messages import ReadMessageContentsRequest"))
        #expect(script.contains("from telethon.tl.functions.channels import ReadMessageContentsRequest as ChannelReadMessageContentsRequest"))
        #expect(script.contains("if cmd == \"read_message_contents\":"))
        #expect(script.contains("ReadMessageContentsRequest(id=[msg_id])"))
        #expect(script.contains("ChannelReadMessageContentsRequest("))

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-daemon-test-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: tempFile) }
        try script.write(to: tempFile, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", "-m", "py_compile", tempFile.path]
        try proc.run()
        proc.waitUntilExit()

        #expect(proc.terminationStatus == 0)
    }

    @Test("Daemon script enforces fail-closed owner matching, call privacy, call blocking, avatar and birthday APIs")
    func testDaemonScriptHardeningAndIdentity() {
        let daemon = TelegramAgentDaemon()
        let script = daemon.generateDaemonScript()

        // Fail-closed numeric-only owner matching
        #expect(script.contains("def parse_numeric_owner_id(owner_filter: str)"))
        #expect(script.contains("Usernames can be released and re-registered by attackers"))
        // Verified MTProto call privacy, P2P block & raw call discard
        #expect(script.contains("call_privacy_synced = False"))
        #expect(script.contains("SetPrivacyRequest(key=InputPrivacyKeyPhoneCall()"))
        #expect(script.contains("SetPrivacyRequest(key=InputPrivacyKeyPhoneP2P()"))
        #expect(script.contains("p2p_rules = [InputPrivacyValueDisallowAll()]"))
        #expect(script.contains("DiscardCallRequest("))
        // Non-owner message gating
        #expect(script.contains("\"is_owner\": False"))
        #expect(script.contains("\"is_owner\": True"))
        // Profile identity (with path confinement) & blocking commands
        #expect(script.contains("if cmd == \"set_profile_photo\":"))
        #expect(script.contains("os.path.commonpath([real_image_path, d]) == d"))
        #expect(script.contains("UploadProfilePhotoRequest(file=uploaded)"))
        #expect(script.contains("if cmd == \"set_profile_birthday\":"))
        #expect(script.contains("UpdateBirthdayRequest(birthday=bday)"))
        #expect(script.contains("if cmd == \"block_user\":"))
        #expect(script.contains("BlockRequest(id=input_peer)"))
        // Live owner filter sync & startup unread backlog catch-up
        #expect(script.contains("if cmd == \"update_owner_filter\":"))
        #expect(script.contains("async def catch_up_unread_messages()"))
        #expect(script.contains("client.iter_dialogs("))
        #expect(script.contains("read_inbox_max_id"))
        #expect(script.contains("processed_message_keys"))
        #expect(script.contains("catchup_task = asyncio.create_task(catch_up_unread_messages())"))
    }
}
