import JavaScriptCore
import Foundation
import Testing
@testable import OpenBotCore

struct AutonomousTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func durableReminder() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("loops.json")
        let scheduler = ProactiveLoopScheduler(storageURL: url)
        let now = Date(timeIntervalSince1970: 1800000000)
        let due = now.addingTimeInterval(-3600)
        let loop = try scheduler.createLoop(from: .init(name: "Admissions", prompt: "Check requirements",
            schedule: .oneShot(fireAt: due), actionMode: .simpleReminder), ownerChatID: "app-direct-chat")
        let quiet = QuietHoursConfig(enabled: false)
        let attempt = try #require(scheduler.claimDueLoops(localOnly: true, now: now, quietHours: quiet).first)
        #expect(attempt.deliveryText("result", now: now).contains("Admissions"))
        #expect(attempt.deliveryText("result", now: now).contains(due.formatted(date: .abbreviated, time: .shortened)))
        try scheduler.beginDelivery(id: loop.id, body: "result")
        scheduler.completeRun(id: loop.id, succeeded: false, status: "Send failed", finishedAt: now)
        let restart = ProactiveLoopScheduler(storageURL: url)
        #expect(restart.claimDueLoops(now: now, quietHours: quiet).isEmpty)
        let retry = try #require(restart.claimDueLoops(now: now.addingTimeInterval(301), quietHours: quiet).first)
        #expect(retry.pendingBody == "result")
        #expect(retry.attemptID == attempt.attemptID)
        restart.completeRun(id: loop.id, succeeded: true, status: "Delivered")
        #expect(ProactiveLoopScheduler(storageURL: url).loop(withID: loop.id)?.enabled == false)
    }
}

extension AutonomousTests {
    @Test func ownerCapture() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.db")
        let store = try TaskLedgerStore(databaseURL: url)
        let now = Date()
        for source in ["direct", "telegram-private", "gmail", "apple_mail"] {
            let event = OwnerEvent(source: source, thread: "brother", id: "1",
                text: "Завтра узнаю условия поступления", context: "University", date: now, outgoing: true)
            let item = try #require(try event.capture(in: store))
            #expect(try event.capture(in: store) == nil)
            let restart = try TaskLedgerStore(databaseURL: url)
            #expect(try restart.pendingCommitments(now: now).isEmpty)
            let due = try #require(item.dueAt)
            let runs = try restart.pendingCommitments(now: due)
            #expect(runs.count == 1)
            #expect(runs.first?.task.details.contains("University") == true)
            try restart.updateStatus(id: item.id, status: source == "direct" ? .done : .cancelled)
            #expect(try store.pendingCommitments(now: due).isEmpty)
            #expect(try event.capture(in: store) == nil)
        }
        #expect(try OwnerEvent(source: "telegram-group", thread: "1", id: "2",
            text: "I'll send it", date: now, outgoing: false).capture(in: store) == nil)
    }

    @Test func passiveTransport() throws {
        var config = PrimaryTelegramPluginConfig(readOnlyEnforced: false, excludedChatFilters: ["-1007"])
        config.excludeGroups = true
        config.excludeChannels = true
        #expect(config.readOnlyEnforced)
        #expect(config.effectiveExclusions == ["-1007", "type:group", "type:channel"])
        for action in ["send", "edit", "delete", "mark_read", "react", "join"] {
            #expect(PrimaryTelegramQuery.parse("{\"action\":\"\(action)\",\"chat\":\"1\"}") == nil)
        }
        let script = TelegramPrimaryContextClient.generateReaderScript()
        #expect(!script.contains("send_read_acknowledge"))
        let transport = try #require(script.range(of: "class PassiveClient"))
        let end = try #require(script.range(of: "try:\n    from telethon import events"))
        let filters = try #require(script.range(of: "def matches_filter_entry"))
        let filterEnd = try #require(script.range(of: "def dialog_read_inbox_max_id"))
        let code = """
        from __future__ import annotations
        import asyncio
        from types import SimpleNamespace
        calls = []
        class TelegramClient:
            async def _call(self, sender, request, *args, **kwargs):
                calls.append(type(request).__name__)
        \(script[transport.lowerBound..<end.lowerBound])
        SAVED_ALIASES = set()
        def entity_type_name(entity): return entity.kind
        \(script[filters.lowerBound..<filterEnd.lowerBound])
        async def test():
            client = PassiveClient()
            for name in ['ReadHistoryRequest','ReadMessageContentsRequest','SendMessageRequest',
                         'SendReactionRequest','EditMessageRequest','DeleteMessagesRequest','JoinChannelRequest',
                         'UpdateStatusRequest','UnknownRequest','GetHistoryRequest']:
                try: await client._call(None, type(name, (), {})())
                except PermissionError: pass
            assert calls == ['GetHistoryRequest']
            for kind in ['private','channel','group']:
                d = SimpleNamespace(entity=SimpleNamespace(kind=kind), name='School', id=-1007)
                assert not is_dialog_allowed(d, None, [], [], ['-1007'])
                assert not is_dialog_allowed(d, None, [], [], ['type:' + kind])
                assert not is_dialog_allowed(d, None, [], ['Other'], [])
                assert is_dialog_allowed(d, None, [], [], ['type:channel']) == (kind != 'channel')
        asyncio.run(test())
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", "-c", code]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}

extension AutonomousTests {
    @Test func universitySite() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let event = NormalizedTriggerEvent(source: .telegramNewMessage, channelID: "-7",
            channelTitle: "University", channelType: "group", sender: "Classmate", body: "сайт недоступен", messageID: 10)
        let personal = PrimaryTelegramMessageItem(messageID: 8, chatID: "9", sender: "Me",
            isOutgoing: true, date: "", text: "Website: https://portfolio.example")
        let school = PrimaryTelegramMessageItem(messageID: 9, chatID: "-7", sender: "Staff",
            isOutgoing: false, date: "", text: "Сайт университета https://uni.example/apply")
        #expect(SourceEvidence.reportedSite(event, context: [personal]) == nil)
        #expect(SourceEvidence.reportedSite(event, context: [personal, school])?.host == "uni.example")
        #expect(ProactiveCompanionEngine.automaticAlert("OWNER_ALERT\nYour portfolio is down.", allowed: true) == nil)
        let file = dir.appendingPathComponent("events")
        for count in [1, 0] {
            let bus = EventTriggerBus(storageURL: file)
            await bus.updateRules([.init(id: "a", name: "Site", keywords: ["сайт"])])
            let matches = await bus.ingest(event)
            #expect(matches.count == count)
        }
    }
}

extension AutonomousTests {
    @MainActor @Test func privateResearchAfterRestart() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.db")
        let event = OwnerEvent(source: "telegram-private", thread: "brother", id: "91",
            text: "Обещал брату узнать условия поступления завтра", context: "Условия поступления https://uni.example/apply",
            date: Date(), outgoing: true)
        let task = try #require(try event.capture(in: TaskLedgerStore(databaseURL: url)))
        let store = try TaskLedgerStore(databaseURL: url)
        let due = try #require(task.dueAt)
        let run = try #require(try store.pendingCommitments(now: due).first)
        var calls = 0
        do {
            try await CommitmentPreparation.process(run, in: store, now: due, allowed: { true }, interpret: { _, _ in nil },
                guest: { request in
                    calls += 1
                    #expect(request == .page(URL(string: "https://uni.example/apply")!))
                    return #"{"rows":["Applicants must submit transcripts by March 1."]}"#
                }, deliver: { _, _ in throw CocoaError(.fileWriteUnknown) })
            Issue.record("Delivery failure ignored")
        } catch is CocoaError {}
        let restart = try TaskLedgerStore(databaseURL: url)
        let later = due.addingTimeInterval(61)
        let retry = try #require(try restart.pendingCommitments(now: later).first)
        #expect(retry.phase == "ready")
        var output = ""
        try await CommitmentPreparation.process(retry, in: restart, now: later, allowed: { true }, interpret: { _, _ in nil },
            guest: { _ in calls += 1; return "" },
            deliver: { body, key in
                #expect(key == task.id)
                output = body
            })
        #expect(output.contains("March 1"))
        #expect(output.contains("https://uni.example/apply"))
        #expect(output.contains("manually"))
        #expect(calls == 1)
        #expect(try restart.pendingCommitments(now: later).isEmpty)
    }

    @MainActor @Test func failClosedAndCancelDuringResearch() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskLedgerStore(databaseURL: dir.appendingPathComponent("state.db"))
        let event = OwnerEvent(source: "direct", thread: "a", id: "b",
            text: "I'll check admission requirements https://uni.example/apply", date: Date(), outgoing: true)
        let task = try #require(try event.capture(in: store))
        let due = try #require(task.dueAt)
        let run = try #require(try store.pendingCommitments(now: due).first)
        do {
            try await CommitmentPreparation.process(run, in: store, now: due, allowed: { true }, interpret: { _, _ in nil },
                guest: { _ in throw CommitmentPreparation.Failure.unavailable },
                deliver: { _, _ in Issue.record("Unexpected delivery") })
            Issue.record("Missing VM accepted")
        } catch CommitmentPreparation.Failure.unavailable {}
        #expect(try store.pendingCommitments(now: due).isEmpty)
        let later = due.addingTimeInterval(1801)
        let retry = try #require(try store.pendingCommitments(now: later).first)
        #expect(retry.phase == "failed")
        do {
            try await CommitmentPreparation.process(retry, in: store, now: later, allowed: { true }, interpret: { _, _ in nil },
                guest: { _ in
                    try store.updateStatus(id: task.id, status: .cancelled)
                    return #"{"rows":["Applicants must submit transcripts by March 1."]}"#
                }, deliver: { _, _ in Issue.record("Cancelled result delivered") })
            Issue.record("Cancellation ignored")
        } catch is CancellationError {}
        #expect(try store.pendingCommitments(now: later).isEmpty)
    }
}

extension AutonomousTests {
    @Test func syntheticAdmissionsHTML() throws {
        let url = try #require(URL(string: "https://uni.example/apply"))
        let code = PublicRead.reader
        // Exercise the generated parser with all network primitives replaced before execution.
        let fixture = """
        import socket, ssl, http.client, email.message, sys, io
        sys.stdin = io.StringIO('{"url":"\(url.absoluteString)"}')
        socket.getaddrinfo = lambda *a, **k: [(0,0,0,'',('8.8.8.8',443))]
        socket.create_connection = lambda *a, **k: object()
        socket.socket = lambda *a, **k: (_ for _ in ()).throw(AssertionError('No network'))
        class Fake:
            def __init__(self, *a, **k):
                self.status = 200
                self.headers = email.message.Message()
                self.headers['Content-Type'] = 'text/html'
            def wrap_socket(self, *a, **k): return object()
            def request(self, method, path, **k):
                assert method == 'GET' and path == '/apply'
            def getresponse(self): return self
            def close(self): pass
            def read(self, n):
                return b'<script>deadline hidden content here</script><p>Applicants must submit transcripts by March 1.</p><a href="https://other.example/apply">External</a>'
        ssl.create_default_context = Fake
        http.client.HTTPSConnection = Fake
        """
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", "-c", fixture + "\n" + code]
        process.standardOutput = pipe
        try process.run()
        let raw = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let summary = raw
        #expect(summary.contains("transcripts by March 1"))
        #expect(!summary.contains("hidden content"))
        #expect(!summary.contains("other.example"))
    }

    @Test func noCrossSourceOrAmbiguousReplay() throws {
        let task = TaskLedgerItem(title: "Check admissions", details: "Event 123\nUniversity https://a.example and https://b.example")
        #expect(CommitmentPreparation.source(for: task) == nil)
        #expect(CommitmentPreparation.source(for: .init(title: "Check admissions https://127.0.0.1/")) == nil)
        #expect(CommitmentPreparation.source(for: .init(title: "Check admissions https://university.example/?token=private")) == nil)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("loops.json")
        let scheduler = ProactiveLoopScheduler(storageURL: url)
        let loop = try scheduler.createLoop(from: .init(name: "Event", prompt: "Look up",
            schedule: .oneShot(fireAt: .now), actionMode: .agentTurn), ownerChatID: "42")
        let quiet = QuietHoursConfig(enabled: false)
        #expect(scheduler.claimDueLoops(quietHours: quiet, verifiedOwnerID: 42).count == 1)
        let restart = ProactiveLoopScheduler(storageURL: url)
        #expect(restart.claimDueLoops(quietHours: quiet, verifiedOwnerID: 42).isEmpty)
        #expect(restart.loop(withID: loop.id)?.lastStatus?.contains("review") == true)
    }
}

extension AutonomousTests {
    @MainActor @Test func missingSourceRequiresOwnerClarification() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskLedgerStore(databaseURL: dir.appendingPathComponent("state.db"))
        let event = OwnerEvent(source: "direct", thread: "app-direct-chat", id: "1",
            text: "Узнаю условия поступления завтра", context: "Portfolio https://portfolio.example", date: Date(), outgoing: true)
        let task = try #require(try event.capture(in: store))
        let due = try #require(task.dueAt)
        let run = try #require(try store.pendingCommitments(now: due).first)
        var prompt = ""
        try await CommitmentPreparation.process(run, in: store, now: due, allowed: { true }, interpret: { _, _ in nil },
            guest: { _ in Issue.record("Guessed institution"); return "" },
            deliver: { text, _ in prompt = text })
        #expect(prompt.contains("/source " + task.id))
        #expect(try store.pendingCommitments(now: due).isEmpty)
        let updated = try CommitmentPreparation.supplySource("/source " + task.id + " https://uni.example/apply", in: store)
        #expect(CommitmentPreparation.source(for: updated)?.host == "uni.example")
        #expect(try store.pendingCommitments(now: due).count == 1)
    }

    @Test func sourceClosureAndIsolation() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskLedgerStore(databaseURL: dir.appendingPathComponent("state.db"))
        let now = Date()
        func capture(_ id: String, _ text: String, thread: String = "12") throws {
            try OwnerEvent(source: "telegram-private", thread: thread, id: id, text: text,
                           date: now, outgoing: true).capture(in: store)
        }
        try capture("40", "Узнаю завтра")
        try capture("41", "Отмена", thread: "13")
        #expect(store.listTasks().count == 1)
        try capture("42", "Отмена")
        try capture("40", "Узнаю завтра")
        #expect(store.listTasks().isEmpty)
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OpenBot")
        #expect(ProtectedHostShell.overlapsTelegram(root, includingParents: true))
        #expect(!ProtectedHostShell.overlapsTelegram(dir, includingParents: true))
    }
}

extension AutonomousTests {
    @Test func syntheticSentMail() throws {
        let js = try #require(JSContext())
        js.evaluateScript(#"""
        function Application() {
            const item = {
                id: () => 11, subject: () => "University",
                sender: () => "Owner", readStatus: () => true,
                dateSent: () => new Date("2026-03-04T10:00:00Z"),
                content: () => "I'll check admission requirements tomorrow\n> quoted text"
            };
            return { sentMailbox: { messages: () => [item] } };
        }
        """#)
        let script = AppleConnectorsService.buildFetchAppleMailScript(query: nil, limit: 5, sent: true)
        let output = js.evaluateScript(script)?.toString() ?? ""
        #expect(js.exception == nil)
        let messages = try AppleConnectorsService.parseAppleMailJSON(output)
        #expect(messages.first?.snippet == "I'll check admission requirements tomorrow")
        #expect(messages.first?.mailbox == "Sent")
        #expect(messages.first?.date != nil)
    }
}
