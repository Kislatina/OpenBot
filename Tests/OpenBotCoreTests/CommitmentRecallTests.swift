import Foundation
import Testing
@testable import OpenBotCore

@Test("A promise can lead through a person card to a saved project in another language")
func recallPromisedResource() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try "Обещал прислать пресет стекла после обсуждения Liquid Glass".write(
        to: root.appendingPathComponent("Friend.md"), atomically: true, encoding: .utf8)
    try (String(repeating: "metadata ", count: 80) + "\nhttps://example.org/glass").write(
        to: root.appendingPathComponent("Liquid Glass.md"), atomically: true, encoding: .utf8)
    let task = TaskLedgerItem(title: "Отправить пресет жидкого стекла")
    let vault = ObsidianVaultPlugin()
    let results = try vault.searchNotes(query: task.title, limit: 1, inVaultAt: root.path)
    #expect(results.first?.title == "Liquid Glass")
    let notes = try vault.loadGraph(at: root.path).notes
    #expect(CommitmentRecall.context(tasks: [task], notes: notes).contains("https://example.org/glass"))
    var other = task
    other.direction = .waitingOnOther
    #expect(CommitmentRecall.context(tasks: [other], notes: notes).isEmpty)
    other = task
    other.status = .cancelled
    #expect(CommitmentRecall.context(tasks: [other], notes: notes).isEmpty)
}

@Test("An outgoing conditional promise survives a later unrelated message between polls")
func outgoingPromise() {
    func message(_ id: Int, _ outgoing: Bool, _ text: String) -> PrimaryTelegramMessageItem {
        PrimaryTelegramMessageItem(messageID: id, sender: "Sender", isOutgoing: outgoing, date: "", text: text)
    }
    let messages = [message(4, true, "OK"), message(3, false, "Скину ответ"),
                    message(2, true, "Если вспомню, чуть позже скину тебе"), message(1, true, "Скину старое")]
    let cue = PrimaryTelegramDMChangeDetector.outgoingPromises(messages: messages, after: 1, through: 4)
    #expect(cue?.contains("#2") == true)
    #expect(cue?.contains("#1") == false)
    #expect(cue?.contains("#3") == false)
    #expect(PrimaryTelegramDMChangeDetector.outgoingPromises(messages: messages, after: 4, through: 4) == nil)
}
