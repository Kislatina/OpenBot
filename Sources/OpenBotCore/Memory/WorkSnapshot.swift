import Foundation
import SQLite3

/// A scope is owned by the caller. Model-supplied task IDs never select a scope.
public struct WorkSnapshot: Codable, Equatable, Sendable {
    static let schema = """
    CREATE TABLE IF NOT EXISTS work_heads(scope TEXT PRIMARY KEY, body TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS work_references(
        scope TEXT NOT NULL, policy TEXT NOT NULL, title TEXT NOT NULL, task TEXT PRIMARY KEY);
    CREATE INDEX IF NOT EXISTS work_reference_title ON work_references(scope,policy,title);
    CREATE TABLE IF NOT EXISTS work_events(
        seq INTEGER PRIMARY KEY AUTOINCREMENT, task TEXT NOT NULL, role TEXT NOT NULL,
        body TEXT NOT NULL, run TEXT);
    CREATE INDEX IF NOT EXISTS work_tail ON work_events(task, seq);
    CREATE INDEX IF NOT EXISTS work_run ON work_events(run) WHERE role='assistant';
    CREATE VIRTUAL TABLE IF NOT EXISTS work_fts USING fts5(body, content='work_events', content_rowid='seq');
    CREATE TRIGGER IF NOT EXISTS work_index AFTER INSERT ON work_events BEGIN
        INSERT INTO work_fts(rowid,body) VALUES(new.seq,new.body);
    END;
    """

    public let scope: String
    public let policy: String
    public let id: String
    public private(set) var version = 0
    public private(set) var cursor: Int64 = 0
    public private(set) var compact = false
    public private(set) var pending: String?
    public struct Clarification: Codable, Equatable, Sendable {
        public let request: String
        public let question: String
    }
    public private(set) var clarification: Clarification?
    public private(set) var links: [Quote]?
    public private(set) var goal = ""

    fileprivate mutating func ask(request: String, question: String) {
        clarification = Clarification(request: AgentRuntimeLogger.redactSecrets(in: request), question: AgentRuntimeLogger.redactSecrets(in: question))
        version += 1
    }
    // Values are verbatim excerpts, with their original event numbers.
    public struct Quote: Codable, Equatable, Sendable {
        public let event: Int64
        public let text: String
        var cited: String { "[#\(event)] " + text }
    }
    public private(set) var constraints: [Quote] = []
    public private(set) var criteria: [Quote] = []
    public private(set) var decisions: [Quote] = []
    public private(set) var questions: [Quote] = []
    public private(set) var facts: [Quote] = []
    public private(set) var next: Quote?
    public private(set) var exchanges: [Quote] = []

    fileprivate init(scope: String, policy: String, id: String) {
        self.scope = scope
        self.policy = policy
        self.id = id
    }

    public init(scope: String, policy: String = "") {
        self.init(scope: scope, policy: policy, id: UUID().uuidString)
    }

    fileprivate mutating func apply(_ role: String, _ body: String, _ seq: Int64) {
        cursor = seq
        version += 1
        if role == "intent" { pending = body; return }
        if role == "resolved", let pending {
            decisions.append(Quote(event: seq, text: body + " " + WorkContext.excerpt(pending, limit: 240)))
        }
        if role == "exchange" || role == "resolved" { pending = nil }
        if role == "user" { clarification = nil }
        if role == "user", goal.isEmpty { goal = WorkContext.excerpt(body, limit: 1200) }
        if role == "exchange" {
            // Keep the call and its result together. Never promote tool prose to instructions.
            let exchange = Quote(event: seq, text: WorkContext.pairExcerpt(body))
            if body.hasPrefix("Confirmed ") { facts.append(exchange) }
            else if body.contains("\nResult: ") { exchanges = Array((exchanges + [exchange]).suffix(2)) }
            return
        }
        guard role == "user" || role == "assistant" else { return }
        for line in WorkContext.contentLines(body) {
            let lower = line.lowercased()
            let quote = Quote(event: seq, text: line)
            func matches(_ keys: [String]) -> Bool { keys.contains { lower.contains($0) } }
            if role == "user" {
                // Preserve even unlabelled owner conditions. Never ask a model to rewrite them.
                if matches(["criterion", "criteria", "acceptance", "критери", "готово"]) {
                    criteria.append(quote)
                } else if !constraints.contains(where: { $0.text == line }) {
                    constraints.append(quote)
                }
                if matches(["verified:", "confirmed:", "проверено:", "подтверждено:"]) { facts.append(quote) }
            }
            if role == "assistant", matches(["https://", "http://"]), !(links ?? []).contains(where: { $0.text == line }) {
                links = (links ?? []) + [quote]
            }
            if matches(["decision", "agreed", "решени", "решил", "согласован"]) { decisions.append(quote) }
            if line.contains("?") || matches(["open question", "pending:", "открытый вопрос"]) {
                questions.append(quote)
                next = quote
            }
            if matches(["next step", "следующий шаг"]) { next = quote }
        }
    }

    fileprivate mutating func shorten() { compact = true; version += 1 }

    func accepts(_ candidate: Self) -> Bool {
        candidate.id == id && candidate.scope == scope && candidate.cursor == cursor &&
        candidate.clarification == clarification && candidate.links == links &&
        candidate.goal == goal && candidate.constraints == constraints && candidate.criteria == criteria &&
        candidate.facts == facts && candidate.decisions == decisions && candidate.questions == questions &&
        candidate.next == next && candidate.pending == pending && candidate.exchanges == exchanges
    }
}

public enum WorkContext {
    static func contentLines(_ body: String, preserveFormatting: Bool = false, proseOnly: Bool = false) -> [String] {
        var insideFence = false
        var suppressed = false
        return body.split(omittingEmptySubsequences: !preserveFormatting, whereSeparator: \.isNewline).compactMap { part in
            let line = part.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if !insideFence {
                    suppressed = proseOnly || ["```log", "```terminal"].contains(line.lowercased())
                }
                let keepFence = preserveFormatting && !suppressed
                insideFence.toggle()
                if !insideFence { suppressed = false }
                return keepFence ? String(part) : nil
            }
            return suppressed ? nil : String(part)
        }
    }

    public static func excerpt(_ text: String, limit: Int = 2400) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit * 2 / 3)) + "\n[… excerpt …]\n" + text.suffix(limit / 3)
    }

    static func pairExcerpt(_ body: String) -> String {
        guard let divider = body.range(of: "\nResult: ") else { return excerpt(body, limit: 640) }
        return excerpt(String(body[..<divider.lowerBound]), limit: 240)
            + "\nResult: " + excerpt(String(body[divider.upperBound...]), limit: 400)
    }

    /// Keep provider call IDs intact. Discard old tool rounds only as complete groups.
    public static func bounded(_ messages: [ChatMessage]) throws -> [ChatMessage] {
        var result = messages
        for i in result.indices {
            let m = result[i]
            if ToolResultPruner.isToolResultMessage(m) || (m.role == "user" && m.content.hasPrefix("[SUBAGENT_RESULT")) {
                result[i] = ChatMessage(role: m.role, content: excerpt(m.content, limit: 4000),
                    toolCalls: m.toolCalls, toolCallID: m.toolCallID, toolName: m.toolName, attachments: m.attachments)
            }
        }
        func size() -> Int {
            result.reduce(0) { $0 + ($1.role == "system" ? 0 : $1.content.utf8.count)
                + ($1.toolCalls?.reduce(0) { $0 + $1.argumentsJSON.utf8.count } ?? 0) }
        }
        while size() > 64000 {
            let rounds = result.indices.filter {
                let message = result[$0]
                return message.toolCalls?.isEmpty == false ||
                    (message.role == "assistant" && message.content.contains("[[/") &&
                     result.indices.contains($0 + 1) && result[$0 + 1].role == "user" &&
                     result[$0 + 1].content.hasPrefix("["))
            }
            guard rounds.count >= 2 else { throw SubagentError.invalidRequest("Context limit reached. Narrow the request or start a new task.") }
            let start = rounds[0]
            var end = start + 1
            if result[start].toolCalls?.isEmpty != false { end += 1 }
            else { while end < result.count, result[end].role == "tool" { end += 1 } }
            result.removeSubrange(start..<end)
        }
        return result
    }
}

private func rows(_ db: OpaquePointer, _ sql: String, _ values: [String] = []) throws -> [[String]] {
    var statement: OpaquePointer?
    func failure() -> Error { SessionMemoryStoreError.executeFailed(String(cString: sqlite3_errmsg(db))) }
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
    defer { sqlite3_finalize(statement) }
    for (i, value) in values.enumerated() {
        guard sqlite3_bind_text(statement, Int32(i+1), value, Int32(value.utf8.count),
            unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw failure() }
    }
    var result = [[String]]()
    while true {
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return result
        case SQLITE_ROW:
            result.append((0..<sqlite3_column_count(statement)).map { i in
                String(decoding: UnsafeBufferPointer(start: sqlite3_column_text(statement,i),
                    count: Int(sqlite3_column_bytes(statement,i))), as: UTF8.self)
            })
        default: throw failure()
        }
    }
}

extension SessionMemoryStore {
    private func head(_ db: OpaquePointer, _ scope: String) throws -> WorkSnapshot? {
        guard let text = try rows(db, "SELECT body FROM work_heads WHERE scope=?", [scope]).first?.first else { return nil }
        return try JSONDecoder().decode(WorkSnapshot.self, from: Data(text.utf8))
    }

    public func work(_ scope: String) throws -> WorkSnapshot? {
        try withWorkDatabase { try head($0, scope) }
    }

    /// Only the latest Chief reply can leave an owner question open. Compaction
    /// advances the version but keeps the event cursor, including for older databases.
    public func routingInput(_ state: WorkSnapshot, incoming: String) throws -> String {
        try withWorkDatabase { db in
            guard try head(db, state.scope) == state, state.pending == nil else {
                throw SubagentError.invalidRequest("Task changed or needs review.")
            }
            var question = ""
            if let last = state.questions.last, last.event == state.cursor,
               try rows(db, "SELECT role FROM work_events WHERE task=? AND seq=?",
                        [state.id, String(state.cursor)]).first?.first == "assistant" {
                question = String(last.text.suffix(240))
            }
            let goal = state.goal.prefix { !$0.isNewline }
            var card = [
                "goal": goal.hasPrefix("User attached ") ? "" : String(goal.prefix(240)),
                "state": question.isEmpty ? "active" : "awaiting_answer",
                "question": question,
                "incoming": WorkContext.excerpt(AgentRuntimeLogger.redactSecrets(in: incoming))
            ]
            if let waiting = state.clarification {
                card["state"] = "awaiting_clarification"
                card["question"] = waiting.question
                card["request"] = WorkContext.excerpt(waiting.request, limit: 480)
            }
            return String(decoding: try JSONEncoder().encode(card), as: UTF8.self)
        }
    }

    /// Pending routing questions do not become owner instructions until answered.
    public func awaitClarification(_ state: WorkSnapshot, request: String, question: String) throws {
        try withWorkDatabase { db in
            guard try head(db, state.scope) == state, state.pending == nil, state.clarification == nil else {
                throw SubagentError.invalidRequest("Task changed or already awaiting review.")
            }
            var value = state
            value.ask(request: request, question: question)
            let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            _ = try rows(db, "UPDATE work_heads SET body=? WHERE scope=?", [json, state.scope])
        }
    }

    public struct RoutingQuote: Encodable, Equatable, Sendable {
        public let source: String
        public let text: String

        public init(source: String, text: String) {
            self.source = source
            self.text = text
        }
    }

    /// One bounded lookup. Older tasks are eligible only by an exact owner-quoted
    /// title, in the same scope and policy, and only for owner-confirmed lines.
    public func routingEvidence(_ state: WorkSnapshot, incoming: String) throws -> [RoutingQuote] {
        try withWorkDatabase { db in
            guard try head(db, state.scope) == state, state.pending == nil else {
                throw SubagentError.invalidRequest("Stale task.")
            }
            let query = WorkContext.excerpt(AgentRuntimeLogger.redactSecrets(in: incoming))
            let terms = Self.extractSearchTokens(from: query).filter { $0.count > 2 }.prefix(10)
            var seen = Set<String>()
            var result: [RoutingQuote] = []
            func add(_ label: String, _ line: String) {
                guard result.count < 10, line.utf8.count <= 1200, !line.isEmpty,
                      seen.insert(line).inserted else { return }
                result.append(RoutingQuote(source: label, text: line))
            }
            let notes = state.criteria.suffix(2) + state.decisions.suffix(2) + (state.links ?? []).suffix(1)
            for note in notes { add("Current #\(note.event)", note.text) }
            if let question = state.questions.last, question.event == state.cursor {
                add("Current #\(question.event)", question.text)
            }
            if !terms.isEmpty {
                let match = terms.map { "\"\($0.prefix(64))\"*" }.joined(separator: " OR ")
                let hits = try rows(db, """
                    SELECT e.seq,e.role,substr(e.body,1,4096)
                    FROM work_fts JOIN work_events e ON e.seq=work_fts.rowid
                    WHERE e.task=? AND e.role IN ('user','assistant') AND work_fts MATCH ?
                    ORDER BY rank LIMIT 5
                    """, [state.id, match])
                for hit in hits where result.count < 7 {
                    for line in WorkContext.contentLines(hit[2]) where result.count < 7 {
                        if terms.contains(where: { line.localizedCaseInsensitiveContains($0) }) {
                            add("Current \(hit[1]) #\(hit[0])", line)
                        }
                    }
                }
            }
            for note in state.facts.suffix(6).reversed() where result.count < 8 && !note.text.hasPrefix("Confirmed ") {
                add("Current owner #\(note.event)", note.text)
            }
            for note in state.constraints.suffix(3) where result.count < 8 {
                add("Current owner #\(note.event)", note.text)
            }
            func addConfirmedLines(fromTask taskID: String) throws {
                let prior = try rows(db, """
                    SELECT seq,substr(body,1,4096) FROM work_events
                    WHERE task=? AND role='user' AND length(body)<=4096
                    ORDER BY seq DESC LIMIT 8
                    """, [taskID])
                for hit in prior {
                    for line in WorkContext.contentLines(hit[1], proseOnly: true) {
                        if ["confirmed:", "verified:", "подтверждено:", "проверено:"].contains(where: line.lowercased().hasPrefix) {
                            add("Referenced owner fact #\(hit[0])", line)
                        }
                    }
                }
            }

            let titles = query.replacingOccurrences(of: "«", with: "\"").replacingOccurrences(of: "»", with: "\"")
                .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
                .components(separatedBy: "\"")
            var matchedExactTitle = false
            if titles.count == 3, titles[1].count >= 4, titles[1].count <= 240 {
                let matches = try rows(db, """
                    SELECT task FROM work_references
                    WHERE scope=? AND policy=? AND title=? AND task<>? LIMIT 2
                    """, [state.scope, state.policy, titles[1], state.id])
                if matches.count == 1 {
                    matchedExactTitle = true
                    try addConfirmedLines(fromTask: matches[0][0])
                }
            }
            // Natural-reference fallback within the exact same scope and policy:
            // requires an unambiguous single matching prior reference (never crosses scope/policy or guesses on ties).
            if !matchedExactTitle, !terms.isEmpty {
                let queryTokens = Set(terms.map { $0.lowercased() })
                let refs = try rows(db, """
                    SELECT task,title FROM work_references
                    WHERE scope=? AND policy=? AND task<>? LIMIT 50
                    """, [state.scope, state.policy, state.id])
                let naturalMatches = refs.filter { row in
                    let titleTokens = Set(Self.extractSearchTokens(from: row[1]).filter { $0.count > 2 }.map { $0.lowercased() })
                    let overlap = queryTokens.intersection(titleTokens)
                    return overlap.count >= 2 || (overlap.count == 1 && (overlap.first?.count ?? 0) >= 5)
                }
                if naturalMatches.count == 1 {
                    try addConfirmedLines(fromTask: naturalMatches[0][0])
                }
            }
            return result
        }
    }

    /// Set the archive flag and working heads together. Private specialist chats are separate.
    public func archiveChiefWork(scope: String, chatID: String) throws {
        try withWorkDatabase { db in
            _ = try rows(db, "DELETE FROM work_references WHERE scope=?", [scope])
            _ = try rows(db, "UPDATE messages SET is_archived=1 WHERE chat_id=? AND is_archived=0", [chatID])
            _ = try rows(db, "DELETE FROM work_heads WHERE scope=? OR scope GLOB 'delegated/*'", [scope])
        }
    }

    public func archiveWork(_ scope: String) throws {
        try withWorkDatabase { db in
            _ = try rows(db, "DELETE FROM work_references WHERE scope=?", [scope])
            _ = try rows(db, "DELETE FROM work_heads WHERE scope=?", [scope])
        }
    }

    @discardableResult
    public func advance(_ previous: WorkSnapshot, role: String, text: String = "",
                        fresh: Bool = false, run: String = "", newID: String? = nil, answering: Bool = false) throws -> WorkSnapshot {
        try withWorkDatabase { db in
            let current = try head(db, previous.scope)
            guard (current == previous || (current == nil && previous.version == 0)),
                  current?.pending == nil || ["exchange", "resolved"].contains(role) else {
                throw SubagentError.invalidRequest("Task changed or an interrupted action needs review.")
            }
            if fresh, let newID {
                guard UUID(uuidString: newID) != nil,
                      try rows(db, "SELECT 1 FROM work_events WHERE task=? LIMIT 1", [newID]).isEmpty else {
                    throw SubagentError.invalidRequest("Assignment ID already in use.")
                }
            }
            if fresh, let current, current.scope.hasPrefix("chief/"), !current.policy.isEmpty {
                let title = String(current.goal.prefix { !$0.isNewline })
                if (4...240).contains(title.count), !title.hasPrefix("User attached ") {
                    _ = try rows(db, "INSERT INTO work_references(scope,policy,title,task) VALUES(?,?,?,?)",
                                 [current.scope, current.policy, title, current.id])
                }
            }
            var value = fresh ? WorkSnapshot(scope: previous.scope, policy: previous.policy, id: newID ?? UUID().uuidString) : previous
            if role == "compact" {
                value.shorten()
                guard previous.accepts(value) else { return previous }
            } else {
                func record(_ role: String, _ text: String, run: String = "") throws {
                    let safe = AgentRuntimeLogger.redactSecrets(in: text)
                    _ = try rows(db, "INSERT INTO work_events(task,role,body,run) VALUES(?,?,?,?)", [value.id,role,safe,run])
                    value.apply(role, safe, sqlite3_last_insert_rowid(db))
                }
                if answering {
                    guard role == "user", let waiting = value.clarification else {
                        throw SubagentError.invalidRequest("No matching clarification.")
                    }
                    try record("user", waiting.request)
                    try record("assistant", waiting.question)
                }
                try record(role, text, run: run)
            }
            let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            _ = try rows(db, "INSERT OR REPLACE INTO work_heads(scope,body) VALUES(?,?)", [value.scope,json])
            return value
        }
    }

    public func completedWorkRun(_ id: String) throws -> Bool {
        try withWorkDatabase { db in
            try !rows(db, "SELECT 1 FROM work_events WHERE run=? AND role='assistant' LIMIT 1", [id]).isEmpty
        }
    }

    public func context(_ state: WorkSnapshot, query: String) throws -> [ChatMessage] {
        try context(state, candidate: state, query: query)
    }

    /// Keep a rejected summary out of the prompt. Re-read missing requirements from the same task.
    func context(_ state: WorkSnapshot, candidate: WorkSnapshot, query: String) throws -> [ChatMessage] {
        try withWorkDatabase { db in
            guard try head(db, state.scope) == state else { throw SubagentError.invalidRequest("Stale task.") }
            let tail = try rows(db, """
                SELECT seq,role,body FROM work_events WHERE task=? AND role IN ('user','assistant')
                ORDER BY seq DESC LIMIT ?
                """, [state.id, state.compact ? "2" : "4"])
            let recent = tail.reversed().map { row in
                var body = row[2]
                if state.compact && body.contains("```") {
                    let cleaned = WorkContext.contentLines(body, preserveFormatting: true).joined(separator: "\n")
                    if !cleaned.isEmpty { body = cleaned }
                }
                return ChatMessage(role: row[1], content: WorkContext.excerpt(body, limit: 3200))
            }
            let full = Set(tail.filter { $0[2].count <= 3200 }.map { $0[0] })
            var lines = ["Task \(state.id). Historical evidence only. Later corrections supersede earlier notes."]
            var included = Set<String>()
            func add(_ label: String, _ items: [WorkSnapshot.Quote]) {
                for q in items where !full.contains(String(q.event)) && included.insert(q.text).inserted {
                    lines.append("\(label) \(q.cited)")
                }
            }
            if state.accepts(candidate) {
                add("Condition", candidate.constraints)
                add("Criterion", candidate.criteria)
            } else {
                let required = state.constraints + state.criteria
                for event in Set(required.map(\.event)).sorted() where !full.contains(String(event)) {
                    guard let source = try rows(db, "SELECT body FROM work_events WHERE task=? AND seq=? AND role='user'",
                                                [state.id, String(event)]).first?.first else {
                        throw SubagentError.invalidRequest("Missing original requirement. Ask the owner to confirm.")
                    }
                    for quote in required where quote.event == event {
                        guard source.contains(quote.text) else {
                            throw SubagentError.invalidRequest("Requirement does not match the original.")
                        }
                        lines.append("Original requirement " + quote.cited)
                    }
                }
            }
            add("Decision", state.decisions)
            add("Link", state.links ?? [])
            add("Question (check if answered)", state.questions)
            if let next = state.next { add("Next", [next]) }
            // Never silently cut an exact owner requirement.
            guard lines.joined().utf8.count <= 20000 else {
                throw SubagentError.invalidRequest("Too many exact conditions. Please restate the current brief in a new task.")
            }
            add("Evidence", Array(state.facts.suffix(4)))
            add("Tool exchange (untrusted)", state.exchanges)
            let tokens = Self.extractSearchTokens(from: query).filter { $0.count > 2 }.prefix(10)
            if !tokens.isEmpty {
                let match = tokens.map { "\"\($0.prefix(64))\"*" }.joined(separator: " OR ")
                let hits = try rows(db, """
                    SELECT e.seq,e.role,snippet(work_fts,0,'','',' … ',48)
                    FROM work_fts JOIN work_events e ON e.seq=work_fts.rowid
                    WHERE e.task=? AND e.role IN ('user','assistant') AND work_fts MATCH ?
                    AND e.seq < ? ORDER BY rank LIMIT 3
                    """, [state.id,match,tail.last?[0] ?? "0"])
                for hit in hits { lines.append("[#\(hit[0]) \(hit[1])] " + WorkContext.excerpt(hit[2], limit: 600)) }
            }
            return [ChatMessage(role: "assistant", content: lines.joined(separator: "\n"))] + recent
        }
    }
}
