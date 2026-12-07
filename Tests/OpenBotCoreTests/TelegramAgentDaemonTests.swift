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
}
