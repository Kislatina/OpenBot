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

    @Test("messagesAcrossChats lists cross-chat history since a date chronologically, including archived, with filters")
    func testMessagesAcrossChats() throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = try SessionMemoryStore(databaseURL: dbURL)
        store.recordMessage(chatID: "1001", role: "user", content: "Old message before the window", source: "telegram", createdAt: now.addingTimeInterval(-90000))
        store.recordMessage(chatID: "1001", role: "user", content: "I will send the invoice tonight", source: "telegram", createdAt: now.addingTimeInterval(-3600))
        store.recordMessage(chatID: "app-direct-chat", role: "user", content: "Let me check the price and send it tomorrow", source: "direct_chat", createdAt: now.addingTimeInterval(-1800))
        store.recordMessage(chatID: "1001", role: "assistant", content: "Noted, I will track that promise.", source: "telegram", createdAt: now.addingTimeInterval(-1700))
        store.recordMessage(chatID: "1001", role: "user", content: "[PROACTIVE LOOP TRIGGERED: Daily Analysis — Morning]\nExecute this task", source: "telegram", createdAt: now.addingTimeInterval(-600))
        store.archiveActiveMessages(chatID: "app-direct-chat")

        // Default: everything since 12h ago across chats, chronological, archived included.
        let since = now.addingTimeInterval(-12 * 3600)
        let all = store.messagesAcrossChats(since: since)
        #expect(all.count == 4)
        #expect(all[0].content.contains("invoice tonight"))
        #expect(all[1].chatID == "app-direct-chat")
        #expect(all[1].isArchived == true)
        #expect(all[3].content.hasPrefix("[PROACTIVE LOOP TRIGGERED"))

        // Loop-trigger exclusion (used when injecting sweep snapshots).
        let audited = store.messagesAcrossChats(since: since, excludingLoopTriggers: true)
        #expect(audited.count == 3)
        #expect(!audited.contains { $0.content.hasPrefix("[PROACTIVE LOOP TRIGGERED") })

        // Source filter.
        let directOnly = store.messagesAcrossChats(since: since, source: "direct_chat")
        #expect(directOnly.count == 1)
        #expect(directOnly[0].content.contains("check the price"))

        // Limit keeps the most recent messages, still chronological.
        let limited = store.messagesAcrossChats(since: since, limit: 2, excludingLoopTriggers: true)
        #expect(limited.count == 2)
        #expect(limited[0].content.contains("check the price"))
        #expect(limited[1].content.contains("track that promise"))

        // Formatter renders window, count, source/chat/role and preview.
        let formatted = SessionMemoryStore.formatRecentMessages(audited, since: since)
        #expect(formatted.contains("3 message(s)"))
        #expect(formatted.contains("direct_chat"))
        #expect(formatted.contains("invoice tonight"))
        let emptyFormatted = SessionMemoryStore.formatRecentMessages([], since: since)
        #expect(emptyFormatted.contains("No messages recorded"))
    }

    @Test("SessionRecentQuery parses JSON, plain windows, defaults, and clamps limit")
    func testSessionRecentQueryParsing() {
        let parsed = SessionRecentQuery.parse(from: #"{"window": "12h", "limit": 250, "source": "direct_chat"}"#)
        #expect(parsed.windowHours == 12.0)
        #expect(parsed.limit == 250)
        #expect(parsed.source == "direct_chat")
        #expect(parsed.chatID == nil)

        let clamped = SessionRecentQuery.parse(from: #"{"window_hours": 6, "limit": 99999}"#)
        #expect(clamped.windowHours == 6.0)
        #expect(clamped.limit == 500)

        let plain = SessionRecentQuery.parse(from: "7d")
        #expect(plain.windowHours == 168.0)
        #expect(plain.limit == 100)

        let empty = SessionRecentQuery.parse(from: "   ")
        #expect(empty.windowHours == 24.0)
        #expect(empty.limit == 100)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SessionRecentQuery(windowHours: 2).resolvedSince(now: now) == now.addingTimeInterval(-7200))
    }
}
