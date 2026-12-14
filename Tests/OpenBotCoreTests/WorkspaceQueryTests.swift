import Testing
@testable import OpenBotCore

@Test func workspaceFindMatchesLocalizedAndExactText() {
    #expect(WorkspaceQuery("  ЗАМЕТКА\n").matches("Моя заметка"))
    #expect(!WorkspaceQuery("ЗАМЕТКА", caseSensitive: true).matches("Моя заметка"))
    #expect(WorkspaceQuery("Note", caseSensitive: true).matches("OpenNote"))
    #expect(WorkspaceQuery("  ").matches("Everything"))
    let task = TaskLedgerItem(title: "Budget Review")
    let activity = ActivityItem(task: task, schedules: [])
    #expect(activity.matches("review"))
    #expect(!activity.matches("review", caseSensitive: true))
    #expect(activity.matches("Review", caseSensitive: true))
}

@Test func workspaceFindCyclesVisibleResults() {
    let query = WorkspaceQuery("abc")
    let ids = [8, 3, 5]
    #expect(query.adjacent(in: ids, current: nil, backwards: false) == 8)
    #expect(query.adjacent(in: ids, current: 8, backwards: true) == 5)
    #expect(query.adjacent(in: ids, current: 5, backwards: false) == 8)
    #expect(query.adjacent(in: ids, current: 9, backwards: true) == 5)
    #expect(query.adjacent(in: [], current: 1, backwards: false) == nil)
    #expect(WorkspaceQuery("").adjacent(in: ids, current: 8, backwards: true) == nil)
}
