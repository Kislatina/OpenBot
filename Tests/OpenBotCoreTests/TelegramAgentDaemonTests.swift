import Foundation
import Testing
@testable import OpenBotCore

@Suite("TelegramAgentDaemon Tests")
struct TelegramAgentDaemonTests {

    @Test("Forward attribution survives albums and reply context")
    func forwardedAlbum() {
        let batch = ["Alice", "Bob"].map { author in
            IncomingTelegramMessage(chatID: "1", senderID: 1, senderUsername: nil, senderName: nil,
                                    messageID: author, text: "yes", replyContextJSON: "original",
                                    forwardContextJSON: author)
        }
        let prompt = IncomingTelegramMessage.ownerPrompt("yes", batch: batch)
        #expect(batch.allSatisfy { $0.isForwarded })
        #expect(prompt.contains("Item 1: Alice"))
        #expect(prompt.contains("Item 2: Bob"))
        #expect(prompt.contains("original"))
        #expect(prompt.contains("Forwarded content:"))
    }

    @Test("Reply context anchors the owner prompt without changing command or approval text")
    func ownerReplyContext() {
        let context = #"{"message_id":77,"author":"assistant","text":"Deadline today","selected_quote":"today"}"#
        let message = IncomingTelegramMessage(
            chatID: "42", senderID: 42, senderUsername: nil, senderName: nil,
            messageID: "81", text: "Why?", replyContextJSON: context
        )
        let prompt = IncomingTelegramMessage.ownerPrompt(message.text, batch: [message, message])
        #expect(prompt.components(separatedBy: context).count == 2)
        #expect(prompt.hasSuffix("Why?"))
        #expect(message.text == "Why?")
        #expect(IncomingTelegramMessage.ownerPrompt("Hello", batch: []) == "Hello")
    }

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

    @Test("Avatar cleanup preserves the current photo and stops if identity changes")
    func profilePhotoCleanup() throws {
        let script = TelegramAgentDaemon().generateDaemonScript()
        let start = try #require(script.range(of: "async def prune_profile_photos("))
        let end = try #require(script.range(of: "def emit(", range: start.upperBound..<script.endIndex))
        let test = """
        import asyncio
        from types import SimpleNamespace as Record
        \(script[start.lowerBound..<end.lowerBound])
        def get_input_photo(photo):
            return photo

        DeletePhotosRequest = Record

        class Client:
            def __init__(self, currents):
                self.currents = iter(currents)
                self.deleted = []

            async def get_profile_photos(self, entity, limit):
                assert entity == "me" and limit is None
                return [Record(id=i) for i in range(1, 103)]

            async def get_me(self):
                return Record(photo=Record(photo_id=next(self.currents)))

            async def __call__(self, request):
                ids = [p.id for p in request.id]
                self.deleted.extend(ids)
                return ids

        async def test():
            for uploaded in (None, 1):
                client = Client([1, 1])
                await prune_profile_photos(client, uploaded)
                assert client.deleted == list(range(2, 103))
            for uploaded, currents, count in [(2, [1], 0), (1, [1, 102], 100)]:
                client = Client(currents)
                try:
                    await prune_profile_photos(client, uploaded)
                    raise AssertionError("Expected a verification failure")
                except RuntimeError:
                    assert len(client.deleted) == count

        asyncio.run(test())
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", test]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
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

    @Test("Daemon script uses 10ms ntgcalls framing, stateful DSP, low-latency WS, and passes Python DSP verification")
    func testDaemonScriptVoiceAudioPipeline() throws {
        let daemon = TelegramAgentDaemon()
        let script = daemon.generateDaemonScript()

        // Native 10ms ntgcalls AudioSink framing + low-latency WebSocket + handshake sync
        #expect(script.contains("FRAME_DURATION_MS = 10"))
        #expect(script.contains("INBOUND_BATCH_FRAMES = 4"))
        #expect(script.contains("compression=None"))
        #expect(script.contains("TCP_NODELAY"))
        #expect(script.contains("max_queue=64"))
        #expect(script.contains("class PCMResampler:"))
        #expect(script.contains("class OutboundAudioBuffer:"))
        #expect(script.contains("def apply_soft_limiter("))
        #expect(script.contains("def extract_negotiated_sample_rates("))
        #expect(script.contains("self.session_confirmed = asyncio.Event()"))
        #expect(script.contains("self.suppressed_response_ids"))
        #expect(script.contains("Call audio telemetry:"))

        // Extract DSP & framing definitions (from PREFIX to VOICE_TOOLS_SPEC) and execute real DSP verification in Python
        guard let startRange = script.range(of: "PREFIX = \"OPENBOT_AGENT_JSON:\""),
              let endRange = script.range(of: "VOICE_TOOLS_SPEC = [") else {
            Issue.record("Missing PREFIX or VOICE_TOOLS_SPEC marker in generated daemon script")
            return
        }
        let dspSlice = String(script[startRange.lowerBound..<endRange.lowerBound])

        let harness = """
        from __future__ import annotations
        import array
        from collections import deque
        import json
        import math
        import socket
        import warnings
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", DeprecationWarning)
                import audioop
            HAS_AUDIOOP = True
        except Exception:
            audioop = None
            HAS_AUDIOOP = False

        \(dspSlice)

        # Verify 10ms native ntgcalls framing constants
        assert FRAME_SAMPLES == 480, f"Expected 480 samples, got {FRAME_SAMPLES}"
        assert FRAME_BYTES == 960, f"Expected 960 bytes, got {FRAME_BYTES}"
        assert INBOUND_BATCH_BYTES == 3840, f"Expected 3840 bytes, got {INBOUND_BATCH_BYTES}"

        # 1. Soft limiter preserves normal speech and tames hot clipping peaks
        normal = array.array("h", [10000, -10000] * 240).tobytes()
        assert apply_soft_limiter(normal) == normal
        hot = array.array("h", [32767, -32768] * 240).tobytes()
        limited_bytes = apply_soft_limiter(hot)
        limited = array.array("h")
        limited.frombytes(limited_bytes)
        assert max(abs(s) for s in limited) <= SOFT_LIMIT_CEILING
        assert min(abs(s) for s in limited) >= SOFT_LIMIT_THRESHOLD

        # 2. PCMResampler preserves odd-byte alignment and converts 48k <-> 24k <-> 16k
        passthru = PCMResampler(48000, 48000)
        raw10 = array.array("h", [100, 200, 300, 400, 500]).tobytes()
        p1 = passthru.process(raw10[:5])
        p2 = passthru.process(raw10[5:])
        assert p1 + p2 == raw10

        down24 = PCMResampler(48000, 24000)
        sine48 = array.array("h", [int(12000 * math.sin(2 * math.pi * 440 * i / 48000.0)) for i in range(4800)]).tobytes()
        out24 = down24.process(sine48)
        assert abs(len(out24) - 4800) <= 8

        down16 = PCMResampler(48000, 16000)
        out16 = down16.process(sine48)
        assert abs(len(out16) - 3200) <= 8

        up48 = PCMResampler(24000, 48000)
        back48 = up48.process(out24)
        assert abs(len(back48) - len(sine48)) <= 16

        # 3. OutboundAudioBuffer prebuffer, smooth fade-in, adaptive underrun fade-out, and barge-in fade-out
        buf = OutboundAudioBuffer(initial_prebuffer_ms=140)
        tone_frame = array.array("h", [15000] * FRAME_SAMPLES).tobytes()
        # Push 10 frames (100ms < 140ms) -> should still output silence while prebuffering
        for _ in range(10):
            buf.push(tone_frame)
        assert buf.pop_frame() == SILENCE_FRAME
        # Push 4 more frames (total 140ms) -> starts playing with smooth fade-in from 0
        for _ in range(4):
            buf.push(tone_frame)
        first_audio = buf.pop_frame()
        assert len(first_audio) == FRAME_BYTES
        s_first = array.array("h")
        s_first.frombytes(first_audio)
        assert s_first[0] == 0
        assert s_first[-1] > 14000

        # Drain remaining 13 frames, then trigger mid-utterance underrun
        for _ in range(13):
            f = buf.pop_frame()
            assert len(f) == FRAME_BYTES
        underrun_frame = buf.pop_frame()
        assert len(underrun_frame) == FRAME_BYTES
        s_ur = array.array("h")
        s_ur.frombytes(underrun_frame)
        assert s_ur[0] > 10000 and s_ur[-1] == 0
        assert buf.underrun_count == 1
        assert buf.prebuffer_ms == 160

        # Recover with 80ms resume threshold, then barge-in interrupt -> smooth fade-out frame then silence
        for _ in range(8):
            buf.push(tone_frame)
        _ = buf.pop_frame()
        buf.interrupt()
        barge_fade = buf.pop_frame()
        s_bf = array.array("h")
        s_bf.frombytes(barge_fade)
        assert s_bf[0] > 10000 and s_bf[-1] == 0
        assert buf.pop_frame() == SILENCE_FRAME

        # 4. Negotiated sample rate extraction
        in_r, out_r = extract_negotiated_sample_rates(
            {"audio": {"input": {"format": {"rate": 24000}}, "output": {"format": {"rate": 48000}}}},
            48000,
            48000,
        )
        assert (in_r, out_r) == (24000, 48000)
        print("ALL_DSP_ASSERTIONS_PASSED")
        """

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-dsp-test-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: tempFile) }
        try harness.write(to: tempFile, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", tempFile.path]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        let stdoutStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderrStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Python DSP test failed: \(stderrStr)")
        #expect(stdoutStr.contains("ALL_DSP_ASSERTIONS_PASSED"))
    }

    @Test("TelegramEphemeralMessageDeleter deletes scheduled confirmation messages after delay")
    func ephemeralMessageDeleterDeletesAfterDelay() async throws {
        let transport = InMemoryTelegramTransport()
        let promptID = try await transport.sendMessage(chatID: "42", text: "🛡 Security Check (Mac)")
        let replyID = try await transport.sendMessage(chatID: "42", text: "yes")
        let ackID = try await transport.sendMessage(chatID: "42", text: "Confirmed — running on Mac...")
        let finalID = try await transport.sendMessage(chatID: "42", text: "Done, event added to Calendar.")

        let deleter = TelegramEphemeralMessageDeleter(transport: transport, defaultDelaySeconds: 0.05)
        let taskID = await deleter.scheduleDeletion(
            chatID: "42",
            messageIDs: [promptID, replyID, ackID, nil, "  ", promptID]
        )
        #expect(taskID != nil)

        // Immediately after scheduling, messages are still visible
        let visibleBefore = await transport.visibleMessages()
        #expect(visibleBefore.count == 4)

        // Poll instead of a fixed sleep: under full-suite parallel load the 50ms deletion
        // timer can fire well after a fixed 150ms window, which made this test flaky.
        var polls = 0
        while polls < 40 {
            if await deleter.pendingCount() == 0 { break }
            polls += 1
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        let visibleAfter = await transport.visibleMessages()
        #expect(visibleAfter.map(\.id) == [finalID])
        #expect(await deleter.pendingCount() == 0)
    }

    @Test("TelegramEphemeralMessageDeleter cancels pending deletions on cancelAll")
    func ephemeralMessageDeleterCancelsPendingDeletions() async throws {
        let transport = InMemoryTelegramTransport()
        let promptID = try await transport.sendMessage(chatID: "42", text: "🛡 Security Check (Mac)")

        let deleter = TelegramEphemeralMessageDeleter(transport: transport, defaultDelaySeconds: 0.2)
        let taskID = await deleter.scheduleDeletion(chatID: "42", messageIDs: [promptID])
        #expect(taskID != nil)
        #expect(await deleter.pendingCount() == 1)

        await deleter.cancelAll()
        #expect(await deleter.pendingCount() == 0)

        try await Task.sleep(nanoseconds: 250_000_000)
        let visible = await transport.visibleMessages()
        #expect(visible.map(\.id) == [promptID])
    }

    @Test("TelegramEphemeralMessageDeleter skips empty inputs and uses 5-10s default delay")
    func ephemeralMessageDeleterValidatesInputsAndDefaultDelay() async {
        let transport = InMemoryTelegramTransport()
        let deleter = TelegramEphemeralMessageDeleter(transport: transport)

        #expect(TelegramEphemeralMessageDeleter.defaultDelaySeconds >= 5.0)
        #expect(TelegramEphemeralMessageDeleter.defaultDelaySeconds <= 10.0)
        #expect(await deleter.scheduleDeletion(chatID: "  ", messageIDs: ["1"]) == nil)
        #expect(await deleter.scheduleDeletion(chatID: "42", messageIDs: [nil, "", "   "]) == nil)
        #expect(await deleter.pendingCount() == 0)
    }

    @Test("Daemon script persists per-chat processed cursors and prevents unread backlog replays")
    func testDaemonScriptProcessedCursorAndCatchupDeduplication() throws {
        let daemon = TelegramAgentDaemon()
        let script = daemon.generateDaemonScript()

        #expect(script.contains("class ProcessedCursorStore:"))
        #expect(script.contains("def select_catchup_messages("))
        #expect(script.contains(".processed_cursor.json"))
        #expect(script.contains("startup_chat_cursors = cursor_store.snapshot()"))

        guard let startRange = script.range(of: "class ProcessedCursorStore:"),
              let endRange = script.range(of: "VOICE_TOOLS_SPEC = [") else {
            Issue.record("Failed to locate ProcessedCursorStore/select_catchup_messages section in daemon script.")
            return
        }
        let cursorSection = String(script[startRange.lowerBound..<endRange.lowerBound])

        let testDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-cursor-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: testDir) }

        let testPy = """
        import json, os, tempfile
        from types import SimpleNamespace

        \(cursorSection)

        with tempfile.TemporaryDirectory() as td:
            cursor_file = os.path.join(td, "telethon.processed_cursor.json")
            store = ProcessedCursorStore(cursor_file)
            assert store.get(526866392) == 0
            assert not store.has_chat(526866392)

            # Monotonic advance + persistence across reloads
            assert store.advance(526866392, 1892) is True
            assert store.advance(526866392, 1887) is False
            assert store.advance(526866392, 1892) is False
            assert store.get(526866392) == 1892

            reloaded = ProcessedCursorStore(cursor_file)
            assert reloaded.has_chat(526866392)
            assert reloaded.get(526866392) == 1892
            snap = reloaded.snapshot()
            reloaded.advance(526866392, 1900)
            assert snap[526866392] == 1892

            def mk(mid, out=False, action=None):
                return SimpleNamespace(id=mid, out=out, action=action)

            # 1. Cold start (no persisted cursor): stale read_inbox_max_id=1884 with prior outgoing replies
            cold_msgs = [
                mk(1898, out=True),
                mk(1893, out=True),
                mk(1892, out=False),
                mk(1889, out=True),
                mk(1888, out=False),
                mk(1887, out=False),
                mk(1886, out=True),
                mk(1885, out=False),
            ]
            selected, baseline = select_catchup_messages(
                cold_msgs, read_inbox_max_id=1884, persisted_cursor=0, has_persisted_cursor=False
            )
            assert selected == [], f"Expected no cold-start replays, got {[m.id for m in selected]}"
            assert baseline == 1898

            # 2. Cold start with a genuinely new message arriving after the last outgoing reply
            cold_with_new = [mk(1899, out=False)] + cold_msgs
            selected, baseline = select_catchup_messages(
                cold_with_new, read_inbox_max_id=1884, persisted_cursor=0, has_persisted_cursor=False
            )
            assert [m.id for m in selected] == [1899]
            assert baseline == 1898

            # 3. Warm restart with persisted cursor=1898 and stale read_inbox_max_id=1884
            warm_msgs = [mk(1900, out=True), mk(1898, out=True), mk(1892, out=False)]
            selected, baseline = select_catchup_messages(
                warm_msgs, read_inbox_max_id=1884, persisted_cursor=1898, has_persisted_cursor=True
            )
            assert selected == []
            assert baseline == 1898

            # 4. Warm restart with new offline incoming message (even if an outgoing message also exists)
            warm_offline = [mk(1903, out=False, action="pin"), mk(1902, out=True), mk(1901, out=False)]
            selected, baseline = select_catchup_messages(
                warm_offline, read_inbox_max_id=1884, persisted_cursor=1898, has_persisted_cursor=True
            )
            assert [m.id for m in selected] == [1901]
            assert baseline == 1898

        print("CURSOR_TESTS_OK")
        """

        let testPyURL = testDir.appendingPathComponent("test_cursor.py")
        try testPy.write(to: testPyURL, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", testPyURL.path]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        let outText = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Cursor Python test failed: \(errText)\n\(outText)")
        #expect(outText.contains("CURSOR_TESTS_OK"))
    }
}
