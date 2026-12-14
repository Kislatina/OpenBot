import Foundation
import CryptoKit

public struct OwnerEvent: Sendable {
    public let source, thread, id, text, context: String
    public let date: Date
    public let outgoing: Bool

    public init(source: String, thread: String, id: String, text: String, context: String = "",
                date: Date, outgoing: Bool) {
        self.source = source
        self.thread = thread
        self.id = id
        self.text = text
        self.context = context
        self.date = date
        self.outgoing = outgoing
    }

    public static func direct(_ message: DirectChatMessage, in history: [DirectChatMessage]) -> OwnerEvent? {
        guard message.role == .user, let index = history.lastIndex(where: { $0.id == message.id }) else { return nil }
        let prior = history.prefix(index).filter { $0.role == .user }.suffix(6)
        return OwnerEvent(source: "direct", thread: "app-direct-chat", id: message.id,
            text: message.content, context: prior.map(\.content).joined(separator: "\n"),
            date: message.timestamp, outgoing: true)
    }

    @discardableResult
    public func capture(in store: TaskLedgerStore, calendar: Calendar = .current) throws -> TaskLedgerItem? {
        guard outgoing, !thread.isEmpty, !id.isEmpty else { return nil }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digest = SHA256.hash(data: try JSONEncoder().encode([source, thread, id]))
        let key = "promise-" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        guard try !store.sawCommitment(key) else { return nil }
        let closed = ["готово", "уже отправил", "сделал", "узнал", "done", "sent it"]
        let cancelled = ["отмена", "отменяю", "не надо", "cancel", "never mind"]
        let action = body.trimmingCharacters(in: .punctuationCharacters)
        if closed.contains(action) || cancelled.contains(action) {
            let matches = store.listTasks(limit: 5000).filter {
                guard $0.id.hasPrefix("promise-"), $0.source == source, $0.chatID == thread else { return false }
                if $0.createdAt.timeIntervalSince1970 != date.timeIntervalSince1970 { return $0.createdAt < date }
                guard source.hasPrefix("telegram-"), let current = Int(id),
                      let prior = $0.details.split(separator: "\n").first.flatMap({ Int($0.dropFirst(6)) }) else { return false }
                return current > prior
            }
            guard matches.count == 1 else { return nil }
            return try store.updateStatus(id: matches[0].id, status: closed.contains(action) ? .done : .cancelled, now: date)
        }
        guard !body.hasSuffix("?"),
              body.range(of: #"^(?:я |да, |ок, |завтра |сегодня |брат, |я тебе |я брату )*(?:сравню|поищу|составлю|напишу|найду|подготовлю|выясню|сверю|изучу|подберу|соберу|спланирую|разберусь|узнаю|уточню|обещаю|обещал|обещала|пришлю|отправлю|скину|проверю|сделаю|надішлю|дізнаюся|i['’]ll|i will|i promised)\b"#, options: .regularExpression) != nil,
              !body.contains("не буду") else { return nil }
        let tomorrow = ["завтра", "tomorrow"].contains(where: body.contains)
        let day = calendar.date(byAdding: .day, value: tomorrow ? 1 : 0, to: date) ?? date
        let clock = body.range(of: #"\b(?:[01]?\d|2[0-3]):[0-5]\d\b"#, options: .regularExpression)
            .map { body[$0].split(separator: ":").compactMap { Int($0) } }
        let due = tomorrow || clock != nil
            ? calendar.date(bySettingHour: clock?.first ?? 9, minute: clock?.last ?? 0, second: 0, of: day) ?? day
            : date.addingTimeInterval(3600)
        return try store.createTask(eventID: key, title: String(text.prefix(240)),
            details: "Event " + id + "\n" + String(context.suffix(1800)).split(separator: "\n").map { "> " + $0 }.joined(separator: "\n"), source: source,
            chatID: thread, dueAt: due, now: date)
    }
}
