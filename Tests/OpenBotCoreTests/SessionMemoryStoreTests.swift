import Foundation
import Testing
@testable import OpenBotCore

@Suite("SQLite FTS5 Session Memory Store Tests")
struct SessionMemoryStoreTests {

    private func makeTempDBURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-session-test-\(UUID().uuidString)")
            .appendingPathComponent("state.db")
    }

    @Test("SessionMemoryStore persists messages across reopens, archives active context, and searches archived sessions via FTS5")
    func testPersistenceArchiveAndFTS5Search() throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)

        do {
            let store = try SessionMemoryStore(databaseURL: dbURL)
            store.recordMessage(chatID: "1001", role: "user", content: "Let's deploy the Kubernetes staging cluster on Friday", source: "telegram", createdAt: now.addingTimeInterval(-7200))
            store.recordMessage(chatID: "1001", role: "assistant", content: "Got it, I prepared the Helm values for staging deployment.", source: "telegram", createdAt: now.addingTimeInterval(-7100))
            store.recordMessage(chatID: "1001", role: "user", content: "Also remember to check the Postgres backup script.", source: "telegram", createdAt: now.addingTimeInterval(-7000))
            store.recordMessage(chatID: "2002", role: "assistant", content: "Proactive alert: disk usage on build server reached 91%.", source: "proactive_loop", createdAt: now.addingTimeInterval(-600))
        }

        // Reopen database from disk to verify persistence
        let reopened = try SessionMemoryStore(databaseURL: dbURL)
        let recent = reopened.recentMessages(chatID: "1001", limit: 10)
        #expect(recent.count == 3)
        #expect(recent[0].content.contains("Kubernetes"))
        #expect(recent[2].content.contains("Postgres"))

        // Archive active context (simulating /clear or /new)
        reopened.archiveActiveMessages(chatID: "1001")
        #expect(reopened.recentMessages(chatID: "1001", limit: 10).isEmpty)

        // Archived messages remain searchable via FTS5 with surrounding context
        let hits = reopened.search(query: "Helm staging", contextWindow: 1, now: now)
        #expect(hits.count == 1)
        #expect(hits[0].message.role == "assistant")
        #expect(hits[0].message.isArchived == true)
        #expect(hits[0].surroundingContext.count == 2)
        #expect(hits[0].surroundingContext[0].content.contains("Kubernetes"))
        #expect(hits[0].surroundingContext[1].content.contains("Postgres"))

        // Filter by source and time window
        let recentOnly = reopened.search(query: "disk usage", source: "proactive_loop", windowHours: 1, now: now)
        #expect(recentOnly.count == 1)
        #expect(recentOnly[0].message.source == "proactive_loop")

        let outsideWindow = reopened.search(query: "Kubernetes", windowHours: 1, now: now)
        #expect(outsideWindow.isEmpty)

        // Sanitization handles punctuation / special FTS5 characters without error
        let specialChars = reopened.search(query: "disk-usage: 91% (alert)?!", now: now)
        #expect(specialChars.count == 1)

        // Stats reflect persisted data
        let stats = reopened.stats()
        #expect(stats.totalMessages == 4)
        #expect(stats.activeMessages == 1)
        #expect(stats.distinctChats == 2)
        #expect(stats.databaseSizeBytes > 0)
    }

    @Test("SessionMemoryStore records and retrieves proactive run history")
    func testProactiveRunsHistory() throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        let store = try SessionMemoryStore(databaseURL: dbURL)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        store.recordProactiveRun(
            loopID: "loop-abc",
            loopName: "Price Monitor",
            triggerType: "interval",
            status: "Skipped (no-agent pre-check empty)",
            preCheckOutput: nil,
            resultPreview: nil,
            startedAt: t0,
            finishedAt: t0.addingTimeInterval(1)
        )
        store.recordProactiveRun(
            loopID: "loop-abc",
            loopName: "Price Monitor",
            triggerType: "webhook",
            status: "Completed",
            preCheckOutput: "BTC dropped 5%",
            resultPreview: "Notified owner about BTC drop.",
            startedAt: t0.addingTimeInterval(60),
            finishedAt: t0.addingTimeInterval(65)
        )

        let runs = store.recentProactiveRuns(loopID: "loop-abc", limit: 10)
        #expect(runs.count == 2)
        #expect(runs[0].triggerType == "webhook")
        #expect(runs[0].preCheckOutput == "BTC dropped 5%")
        #expect(runs[1].status.contains("no-agent"))
        #expect(store.stats().totalProactiveRuns == 2)
    }

    @Test("SessionSearchQuery parses JSON, fenced JSON, time windows, and plain shorthand")
    func testSessionSearchQueryParsing() {
        let jsonRaw = """
        ```json
        {"query": "deploy rollback", "window": "7d", "source": "telegram", "limit": 5, "context_window": 2}
        ```
        """
        let parsed = SessionSearchQuery.parse(from: jsonRaw)
        #expect(parsed?.query == "deploy rollback")
        #expect(parsed?.windowHours == 168.0)
        #expect(parsed?.source == "telegram")
        #expect(parsed?.limit == 5)
        #expect(parsed?.contextWindow == 2)

        let hoursParsed = SessionSearchQuery.parse(from: #"{"q": "invoice", "since": "24h"}"#)
        #expect(hoursParsed?.query == "invoice")
        #expect(hoursParsed?.windowHours == 24.0)

        let plain = SessionSearchQuery.parse(from: "morning briefing notes")
        #expect(plain?.query == "morning briefing notes")
        #expect(plain?.windowHours == nil)
        #expect(plain?.limit == 8)
    }
}
