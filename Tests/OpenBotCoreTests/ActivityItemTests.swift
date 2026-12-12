import Foundation
import Testing
@testable import OpenBotCore

@Test("Activity joins legacy reminders by owner, unique subject and time")
func activityMatches() {
    let date = Date()
    let task = TaskLedgerItem(title: "Написать тренеру и договориться о зале", chatID: "42", dueAt: date)
    var loop = ProactiveLoop(name: "Напомнить: написать тренеру про зал", prompt: "Написать тренеру",
                             schedule: .oneShot(fireAt: date), ownerChatID: "42")
    let items = ActivityItem.merge(tasks: [task], loops: [loop])
    #expect(items.count == 1)
    #expect(items.first?.matches(loop.id.uppercased()) == true)
    #expect(items.first?.schedules.first?.id == loop.id)
    let second = TaskLedgerItem(title: task.title, dueAt: date)
    #expect(ActivityItem.linkedTask(loop, tasks: [task, second]) == nil)
    loop.ownerChatID = "23"
    #expect(ActivityItem.linkedTask(loop, tasks: [task]) == nil)
    loop.ownerChatID = "42"
    loop.schedule = .oneShot(fireAt: date.addingTimeInterval(600))
    #expect(ActivityItem.linkedTask(loop, tasks: [task]) == nil)
    loop.prompt = "Reminder for " + task.id
    #expect(ActivityItem.linkedTask(loop, tasks: [task])?.id == task.id)
    loop.enabled = false
    #expect(ActivityItem.merge(tasks: [], loops: [loop]).first?.isPaused == true)
    loop.runCount = 1
    #expect(loop.isFinished)
}

@Test("Moving a reminder preserves its task link across restarts")
func persistentActivitySchedule() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("loops.json")
    let scheduler = ProactiveLoopScheduler(storageURL: file)
    let due = Date().addingTimeInterval(3600)
    let task = TaskLedgerItem(title: "Review proposal", dueAt: due)
    let reminder = try scheduler.createLoop(from: .init(name: task.title, prompt: task.title,
        schedule: .oneShot(fireAt: due), actionMode: .simpleReminder), ownerChatID: "42")
    try scheduler.updateLoop(id: reminder.id, schedule: .oneShot(fireAt: due.addingTimeInterval(-900)),
                             ledgerTaskID: task.id)
    let rows = ActivityItem.merge(tasks: [task], loops: ProactiveLoopScheduler(storageURL: file).allLoops())
    #expect(rows.count == 1)
    #expect(rows.first?.schedules.first?.ledgerTaskID == task.id)
}
