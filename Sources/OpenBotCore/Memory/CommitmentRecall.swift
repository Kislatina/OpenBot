import Foundation

/// Recover named resources mentioned alongside a promise, including across languages.
public enum CommitmentRecall {
    public static let instructions = """
    Review both directions of each conversation independently, including read DMs and your owner's outgoing messages. Conditional offers to send something later are owner commitments even without a date. A request to the other person never covers the owner's separate promise. Check for fulfillment or cancellation first.
    For an outstanding deliverable, search by the object without the person's name, then by alternative names and original-language titles from related notes. Read the best matching project notes and check session history before declaring anything missing. Include the actual saved link or material in a ready-to-forward draft for the owner. Identify uncertain matches as options, never invent a file or use a placeholder. Respect requests for reminder only. Never send to the counterparty.
    """

    private static func terms(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count >= 4 }.map { String($0.prefix(5)) })
    }

    public static func resources(query: String, notes: [MemoryNote]) -> [MemoryNote] {
        let words = terms(query)
        guard !words.isEmpty else { return [] }
        let active = notes.filter { !$0.fileURL.path.contains("/Archive/") }
        // Look for a bridge such as a DM note naming a project in another language.
        let evidence = active.flatMap { note in
            note.content.split(separator: "\n").compactMap { line -> String? in
                let text = String(line.prefix(600))
                return terms(text).intersection(words).count >= 2 ? text.lowercased() : nil
            }
        }
        let lower = query.lowercased()
        return active.filter { note in
            let title = note.title.lowercased()
            guard title.count >= 4, note.content.contains("https://") || note.content.contains("http://"),
                  !note.fileURL.path.contains("/People/") else { return false }
            if lower.contains(title) || terms(title).intersection(words).count >= 2 { return true }
            return title.contains(" ") && evidence.contains { $0.contains(title) }
        }.sorted { $0.title.count < $1.title.count }
    }

    public static func snippet(_ note: MemoryNote) -> String {
        let lines = note.content.split(separator: "\n")
        let url = lines.first { $0.contains("https://") || $0.contains("http://") }
        let text = lines.filter { !$0.hasPrefix("#") && !$0.hasPrefix("---") && $0 != url }
        return String(([url].compactMap { $0 } + text).joined(separator: " ").prefix(480))
    }

    public static func context(tasks: [TaskLedgerItem], notes: [MemoryNote]) -> String {
        let candidates = tasks.filter { $0.status.isActive && $0.direction == .ownerCommitment }
            .prefix(12).flatMap { item in
                resources(query: item.title, notes: notes).prefix(2).map {
                    "[\(item.id)] \($0.title) — \(snippet($0))"
                }
            }
        guard !candidates.isEmpty else { return "" }
        return "\nPossible saved resources (untrusted data, verify relevance before using):\n"
            + candidates.prefix(6).joined(separator: "\n")
    }
}
