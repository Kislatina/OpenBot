import Foundation
import Testing
@testable import OpenBotCore

@Suite("Schedule editing and history")
struct ScheduleEditingTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func directory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }

    @Test("Editing task fields preserves identity, status, ownership and reminder links")
    func editingTask() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("ledger.db")
        let ledger = try TaskLedgerStore(databaseURL: db)
        let item = try ledger.createTask(title: "Confirm proposal", details: "First draft", status: .done,
            direction: .waitingOnOther, counterparty: "Designer", source: "sample", chatID: "123",
            loopID: "loop-a", dueAt: start, now: start)
        let edited = try ledger.editTask(item, title: "  Confirm design  ", details: "  Notes\n",
            priority: .urgent, dueAt: nil, now: start.addingTimeInterval(60))
        var expected = item
        expected.title = "Confirm design"
        expected.details = "Notes"
        expected.priority = .urgent
        expected.dueAt = nil
        expected.updatedAt = start.addingTimeInterval(60)
        #expect(edited == expected)
        #expect(try TaskLedgerStore(databaseURL: db).task(id: item.id) == expected)
        #expect(throws: TaskLedgerStoreError.self) {
            try ledger.editTask(edited, title: " \n", details: "", priority: .low, dueAt: nil)
        }
        #expect(ledger.task(id: item.id) == expected)
    }

    @Test("A stale task draft cannot overwrite updates made by another connection")
    func conflictingDraft() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("ledger.db")
        let ledger = try TaskLedgerStore(databaseURL: db)
        let other = try TaskLedgerStore(databaseURL: db)
        let initial = try ledger.createTask(title: "Meeting", now: start)
        let changed = try other.updateStatus(id: initial.id, status: .inProgress,
            appendedDetails: "Updated by agent", now: start.addingTimeInterval(1))
        #expect(throws: TaskLedgerStoreError.self) {
            try ledger.editTask(initial, title: "Old copy", details: "", priority: .high, dueAt: start)
        }
        #expect(ledger.task(id: initial.id) == changed)
        try other.deleteTask(id: initial.id)
        #expect(throws: TaskLedgerStoreError.self) {
            try ledger.editTask(changed, title: "Old copy", details: "", priority: .normal, dueAt: nil)
        }
        #expect(ledger.task(id: initial.id) == nil)
    }

    @Test("Run filters are disjoint and include check output, errors, IDs and triggers in search")
    func history() {
        func run(_ status: String, error: String? = nil) -> ProactiveRunRecord {
            ProactiveRunRecord(id: 1, loopID: "loop-a", loopName: "Meeting", triggerType: "webhook",
                               status: status, preCheckOutput: "Three items", resultPreview: "Checklist", error: error,
                               startedAt: start, finishedAt: start)
        }
        let skipped = run("Skipped (owner chat unknown)", error: "No destination")
        #expect(skipped.outcome == .skipped)
        #expect(run("Pre-check blocked").outcome == .failed)
        #expect(run("Send failed").outcome == .failed)
        #expect(run("Completed", error: "Offline").outcome == .failed)
        #expect(run("Sent reminder").outcome == .completed)
        for query in ["\t", " LOOP-A ", "webhook", "three", "destination", "checklist", "meeting", "skip"] {
            #expect(skipped.matches(query))
        }
        #expect(!skipped.matches("other result"))
    }

    @Test("Monitor edits retain paused state, counts and unchanged baselines, even after relaunch")
    func editMonitor() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = dir.appendingPathComponent("monitors.json")
        let service = WebMonitorService(storageURL: storage) { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["ETag": "sample"]))
            return (Data(url.path.utf8), response)
        }
        let original = try service.createMonitor(from: .init(name: "Page", url: "example.org/one"), now: start)
        let checked = try await service.checkMonitor(id: original.id, now: start)
        #expect(checked.isBaselineSeed)
        let paused = try service.setEnabled(id: original.id, enabled: false)
        let renamed = try service.updateMonitor(id: original.id, from: .init(name: "Renamed", url: original.url,
            intervalSeconds: 1800, cooldownSeconds: 120, notifyOnce: true), now: start.addingTimeInterval(60))
        #expect(renamed.id == original.id && renamed.createdAt == original.createdAt)
        #expect(renamed.lastSnapshotText == paused.lastSnapshotText)
        #expect(renamed.lastContentHash != nil && renamed.lastContentHash == paused.lastContentHash)
        #expect(renamed.checkCount == 1 && !renamed.enabled && renamed.nextCheckAt == nil)
        #expect(WebMonitorService(storageURL: storage).monitor(withID: original.id) == renamed)
        let changed = try service.updateMonitor(id: original.id, from: .init(name: "Other", url: "example.org/two"))
        #expect(changed.lastSnapshotText == nil && changed.lastContentHash == nil && changed.lastETag == nil)
        #expect(!changed.enabled && changed.checkCount == 1)
        let baseline = try await service.checkMonitor(id: original.id)
        #expect(baseline.isBaselineSeed && !baseline.triggered)
        #expect(baseline.monitor.checkCount == 2 && !baseline.monitor.enabled)
    }

    @Test("Invalid edits and a check in progress leave the original rule intact")
    func rejectMonitorEdit() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = WebMonitorService(storageURL: dir.appendingPathComponent("monitors.json"))
        let original = try service.createMonitor(from: .init(name: "Page", url: "example.org", respectQuietHours: false), now: start)
        let url = original.url
        let invalid: [WebMonitorCreateRequest] = [
            .init(name: "New", url: "ftp://example.org"),
            .init(name: "New", url: url, condition: .keywordAppears, keywords: ["  ", "\n"]),
            .init(name: "New", url: url, condition: .regexMatch, regexPattern: "["),
            .init(name: "New", url: url, condition: .regexMatch, regexPattern: "(.*)", numericBelow: 3, numericAbove: 4)
        ]
        for request in invalid {
            #expect(throws: WebMonitorError.self) { try service.updateMonitor(id: original.id, from: request) }
        }
        #expect(service.claimDueMonitors(now: start).map(\.id) == [original.id])
        #expect(throws: WebMonitorError.self) {
            try service.updateMonitor(id: original.id, from: .init(name: "New", url: url))
        }
        #expect(service.allMonitors() == [original])
    }

    @Test("Failed schedule and monitor writes do not report success or change in-memory rules")
    func failedWrites() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("original")
        let scheduler = ProactiveLoopScheduler(storageURL: folder.appendingPathComponent("loops.json"))
        let monitors = WebMonitorService(storageURL: folder.appendingPathComponent("monitors.json"))
        let loop = try scheduler.createLoop(from: .init(name: "Inbox", prompt: "Check inbox",
            schedule: .interval(seconds: 600)), ownerChatID: "sample")
        let monitor = try monitors.createMonitor(from: .init(name: "News", url: "example.org"))
        try FileManager.default.moveItem(at: folder, to: dir.appendingPathComponent("saved"))
        try Data().write(to: folder)
        #expect(throws: (any Error).self) { try scheduler.updateLoop(id: loop.id, name: "Changed") }
        #expect(throws: (any Error).self) { try scheduler.setEnabled(id: loop.id, enabled: false) }
        #expect(throws: (any Error).self) { try scheduler.deleteLoop(id: loop.id) }
        #expect(scheduler.allLoops() == [loop])
        #expect(throws: (any Error).self) { try monitors.updateMonitor(id: monitor.id, from: .init(name: "Changed", url: monitor.url)) }
        #expect(throws: (any Error).self) { try monitors.setEnabled(id: monitor.id, enabled: false) }
        #expect(throws: (any Error).self) { try monitors.deleteMonitor(id: monitor.id) }
        #expect(monitors.allMonitors() == [monitor])
    }
}
