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
