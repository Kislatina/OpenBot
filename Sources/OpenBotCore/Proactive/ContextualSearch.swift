import Foundation

/// Extract a narrow public query separately from local constraints. Only use the
/// contiguous conversation immediately before a request to find alternatives.
struct ContextualSearch {
    let topic, place: String
    var query: String { topic + " " + place }
    let constraints: [String]

    init?(title: String, context: [String]) {
        let lower = title.lowercased()
        guard let verb = lower.range(of: #"\b(?:найду|подберу|поищу|find|look for)\b"#, options: .regularExpression),
              !CommitmentPlan.contains(title, #"https?:|@|[«“"]|\d|официальн|official|\b(?:my|our|наш|мой|твой|your)\b"#),
              CommitmentPlan.entities(title).isEmpty else { return nil }
        let topic = CommitmentPlan.topic(String(lower[verb.upperBound...]))
        guard (1...4).contains(topic.count) else { return nil }
        var places = Set<String>()
        var details = [String]()
        for line in context.suffix(5).reversed() {
            guard line.count < 180, !CommitmentPlan.contains(line, #"@|https?:|\d{6}|[<>\[\]]"#) else { break }
            let place = line.firstMatch(of: #/(?:^|\s)(?i:город|city|location|место|в|in)\s*[:–-]?\s+([\p{Lu}][\p{L}-]{2,}(?: [\p{Lu}][\p{L}-]+){0,2})(?=$|[, .;!?])/#)
            let limit = CommitmentPlan.contains(line, #"\b(?:budget|dates?|up to|бюджет|даты|до)\b.*\d|\d\s*(?:[-–./]\s*\d|€|EUR|GBP|USD|₽)"#)
            if let place { places.insert(String(place.1)) }
            else if limit, let start = line.firstMatch(of: #/^([\p{Lu}][\p{L}-]{2,}),/#) { places.insert(String(start.1)) }
            else if !limit { break }
            details.append(line)
        }
        guard places.count == 1, let location = places.first else { return nil }
        self.topic = topic.joined(separator: " ")
        place = location
        constraints = details.reversed()
    }
}
