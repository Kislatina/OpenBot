import Foundation

/// A ledger task may have several reminders. A schedule can also stand on its own.
public struct ActivityItem: Identifiable, Sendable {
    public let task: TaskLedgerItem?
    public let schedules: [ProactiveLoop]
    public var id: String { task?.id ?? schedules[0].id }
    public var title: String { task?.title ?? schedules[0].name }
    public var isActive: Bool { task?.status.isActive == true || schedules.contains(where: \.enabled) }
    public var isPaused: Bool { schedules.contains { !$0.enabled && !$0.isFinished } }
    public var nextDate: Date? {
        ([task?.dueAt].compactMap { $0 } + schedules.filter(\.enabled).compactMap(\.nextRunAt)).min()
    }

    /// Includes every linked schedule's next run, even if the task is due on a different day.
    public func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        if let due = task?.dueAt, calendar.isDate(due, inSameDayAs: day) { return true }
        return schedules.contains { loop in
            guard loop.enabled, let next = loop.nextRunAt else { return false }
            return calendar.isDate(next, inSameDayAs: day)
        }
    }

    public func matches(_ search: String) -> Bool {
        let fields = [title, id, task?.details ?? ""] + schedules.flatMap { [$0.id, $0.name, $0.prompt] }
        return search.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(search) }
    }

    public static func merge(tasks: [TaskLedgerItem], loops: [ProactiveLoop]) -> [ActivityItem] {
        var byTask: [String: [ProactiveLoop]] = [:]
        var entries: [ActivityItem] = []
        for loop in loops {
            if let task = linkedTask(loop, tasks: tasks) {
                byTask[task.id, default: []].append(loop)
            } else {
                entries.append(ActivityItem(task: nil, schedules: [loop]))
            }
        }
        entries += tasks.map { ActivityItem(task: $0, schedules: byTask[$0.id] ?? []) }
        return entries.sorted {
            if $0.isActive != $1.isActive { return $0.isActive }
            return ($0.nextDate ?? .distantFuture) < ($1.nextDate ?? .distantFuture)
        }
    }

    public static func linkedTask(_ loop: ProactiveLoop, tasks: [TaskLedgerItem]) -> TaskLedgerItem? {
        let eligible = tasks.filter { $0.chatID == nil || $0.chatID == loop.ownerChatID }
        if let id = loop.ledgerTaskID { return eligible.first { $0.id == id } }
        if let linked = eligible.first(where: { $0.loopID == loop.id }) { return linked }
        guard case .oneShot(let fire) = loop.schedule else { return nil }
        let references = eligible.filter { loop.prompt.localizedCaseInsensitiveContains($0.id) }
        if !references.isEmpty { return references.count == 1 ? references[0] : nil }
        // Older one-off reminders lack a foreign key. Never merge on time alone.
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count >= 3 }.map(String.init))
        }
        let terms = words(loop.name + " " + loop.prompt)
        let matches = eligible.filter { task in
            guard let due = task.dueAt, abs(due.timeIntervalSince(fire)) < 60 else { return false }
            let shared = words(task.title).intersection(terms)
            return shared.count >= 2 && shared.contains { $0.count >= 5 }
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

public extension ProactiveLoop {
    var isFinished: Bool {
        guard !enabled else { return false }
        if case .oneShot = schedule { return runCount > 0 && nextRunAt == nil }
        return maxRuns.map { runCount >= $0 } ?? false
    }
}
