import Foundation

/// A ledger task may have several reminders. A schedule can also stand on its own.
public struct ActivityItem: Identifiable, Equatable, Sendable {
    public let task: TaskLedgerItem?
    public let schedules: [ProactiveLoop]
    public var id: String { task?.id ?? schedules[0].id }
    public var title: String { task?.title ?? schedules[0].name }
    public var isActive: Bool { task?.status.isActive == true || schedules.contains(where: \.enabled) }
    public var isPaused: Bool { schedules.contains { !$0.enabled && !$0.isFinished } }
    public var nextDate: Date? {
        schedules.reduce(task?.dueAt) { earliest, schedule in
            guard schedule.enabled, let next = schedule.nextRunAt else { return earliest }
            return min(earliest ?? next, next)
        }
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
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return true }
        let fields = [title, id, task?.details, task?.counterparty, task?.priority.displayName, task?.status.displayName]
        return fields.contains { $0?.localizedStandardContains(query) == true } || schedules.contains {
            $0.id.localizedStandardContains(query) || $0.name.localizedStandardContains(query)
                || $0.prompt.localizedStandardContains(query)
        }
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

public extension ProactiveRunRecord {
    enum Outcome: String, CaseIterable, Sendable {
        case completed = "Completed"
        case skipped = "Skipped"
        case failed = "Failed"
    }

    /// Skips can carry a diagnostic in the error field. Each run belongs to one filter.
    var outcome: Outcome {
        let label = status.lowercased()
        if label.contains("skip") { return .skipped }
        if error?.isEmpty == false || label.contains("block") || label.contains("fail") || label.contains("error") {
            return .failed
        }
        return .completed
    }

    func matches(_ search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return [loopName, loopID, triggerType, status, resultPreview, preCheckOutput, error]
            .contains { $0?.localizedStandardContains(query) == true }
    }
}
