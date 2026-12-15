import Foundation

/// A closed data language. No operation can request a tool or evaluate its input.
public enum LineMethod: String, Codable, CaseIterable, Sendable {
    case sort, unique, reverse, checklist, numbered, deduplicate, actions, groceries

    public var title: String {
        switch self {
        case .actions: "Extract action items"
        case .groceries: "Build a grocery list"
        case .sort: "Sort lines"
        case .unique: "Sort and remove duplicates"
        case .reverse: "Reverse lines"
        case .checklist: "Make a checklist"
        case .numbered: "Number lines"
        case .deduplicate: "Remove duplicates in order"
        }
    }

    public var example: String? {
        switch self {
        case .actions: "Use actions on the first line. Only Action:, TODO:, Задача: and unchecked boxes become tasks."
        case .groceries: "Use groceries on the first line. Enter one item per line. Mark stocked items with “Have:” or “Есть:”."
        default: nil
        }
    }

    var examples: [[String]] {
        switch self {
        case .actions: [["TODO: Lee · Fri", "Discussion"], ["Action: Call", "- [ ] Call", "- [x] Done"], ["Задача: Отчёт", "TODO:"]]
        case .groceries: [["Rice","Milk","Have: rice"], ["Хлеб","Есть: сыр","Сыр"], ["Tea","tea","Coffee"]]
        default: [["b","b","a"], ["1","2"], ["a","a"]]
        }
    }

    var expected: [[String]] {
        switch self {
        case .actions: [["- [ ] Lee · Fri"], ["- [ ] Call"], ["- [ ] Отчёт"]]
        case .groceries: [["- [ ] Milk"], ["- [ ] Хлеб"], ["- [ ] Tea", "- [ ] Coffee"]]
        case .sort: [["a","b","b"], ["1","2"], ["a","a"]]
        case .unique: [["a","b"], ["1","2"], ["a"]]
        case .reverse: [["a","b","b"], ["2","1"], ["a","a"]]
        case .checklist: [["- [ ] b","- [ ] b","- [ ] a"], ["- [ ] 1","- [ ] 2"], ["- [ ] a","- [ ] a"]]
        case .numbered: [["1. b","2. b","3. a"], ["1. 1","2. 2"], ["1. a","2. a"]]
        case .deduplicate: [["b","a"], ["1","2"], ["a"]]
        }
    }

    func apply(_ lines: [String]) -> [String] {
        switch self {
        case .actions, .groceries:
            var stock = Set<String>()
            var items: [String] = []
            let markers = self == .actions ? ["action:", "todo:", "задача:", "- [ ] "] : ["have:", "есть:"]
            for raw in lines {
                let line = raw.trimmingCharacters(in: .whitespaces)
                let lower = line.lowercased()
                if let marker = markers.first(where: { lower.hasPrefix($0) }) {
                    let value = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                    if self == .groceries { stock.insert(value.lowercased()) }
                    else if !value.isEmpty { items.append(value) }
                } else if self == .groceries && !line.isEmpty { items.append(line) }
            }
            return items.filter { stock.insert($0.lowercased()).inserted }.map { "- [ ] " + $0 }
        case .sort: return lines.sorted()
        case .unique: return Set(lines).sorted()
        case .reverse: return lines.reversed()
        case .checklist: return lines.map { "- [ ] " + $0 }
        case .numbered: return lines.enumerated().map { "\($0.offset + 1). \($0.element)" }
        case .deduplicate:
            var seen = Set<String>()
            return lines.filter { seen.insert($0).inserted }
        }
    }

    static func match(_ query: String) -> Self? {
        let q = query.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        if let method = allCases.first(where: { $0.rawValue == q || $0.title.lowercased() == q }) { return method }
        switch q {
        case "поручения", "задачи со встречи", "meeting notes", "action items", "meeting-notes-to-actions": return .actions
        case "список покупок", "покупки", "shopping list", "grocery list", "meal-planner-grocery": return .groceries
        case "отсортируй", "отсортируй список": return .sort
        case "убери дубликаты": return .deduplicate
        case "отсортируй без повторов": return .unique
        case "обратный порядок": return .reverse
        case "составь чек-лист": return .checklist
        case "пронумеруй": return .numbered
        default: return nil
        }
    }
}

public enum RecipeSecurity {
    public static let denied = SubagentError.invalidRequest("Only verified local line operations are permitted. Code, instructions and tools are blocked.")

    public static func parse(_ declaration: String) throws -> LineMethod {
        guard declaration.utf8.count < 128, let method = LineMethod(rawValue: declaration) else { throw denied }
        return method
    }

    /// Optional preparation followed by the named output method. No free-text operands.
    static func pipeline(_ declaration: String) throws -> [LineMethod] {
        guard declaration.utf8.count <= 64,
              declaration.utf8.allSatisfy({ (97...122).contains($0) || $0 == 124 }) else { throw denied }
        let operations = try declaration.components(separatedBy: "|").map(parse)
        guard operations.count == 1 || (operations.count == 2 &&
            [.sort, .unique, .reverse, .deduplicate].contains(operations[0]) &&
            [.checklist, .numbered].contains(operations[1])) else { throw denied }
        return operations
    }

    static func verify(_ recipe: LearnedRecipe) throws -> Double {
        let operations = try pipeline(recipe.declaration)
        guard recipe.tools.isEmpty, operations.last == recipe.method else { throw denied }
        let start = ProcessInfo.processInfo.systemUptime
        let examples = recipe.method.examples
        var expected = recipe.method.expected
        if operations.count == 2 {
            expected = operations[0].expected.map { values in
                zip(1..., values).map { index, value in
                    (recipe.method == .checklist ? "- [ ] " : String(index) + ". ") + value
                }
            }
        }
        let actual = examples.map { lines in operations.reduce(lines) { $1.apply($0) } }
        guard actual == expected else { throw denied }
        return (ProcessInfo.processInfo.systemUptime - start) * 1000
    }

    static func run(_ recipe: LearnedRecipe, as identity: String, lines: [String]) throws -> String {
        guard recipe.verifiedMS != nil, recipe.enabledFor.contains(identity) else { throw denied }
        _ = try verify(recipe)
        let output = try pipeline(recipe.declaration).reduce(lines) { $1.apply($0) }
        return output.isEmpty ? (recipe.method == .actions ? "No marked action items." : "No missing items.") : output.joined(separator: "\n")
    }
}
