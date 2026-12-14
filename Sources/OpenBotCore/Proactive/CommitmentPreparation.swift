import Foundation

/// A plan may select evidence, but only the owner can transmit the resulting artifact.
public enum CommitmentPreparation {
    public enum Failure: Error { case unavailable, invalidEvidence, booting }

    static func source(for task: TaskLedgerItem) -> URL? {
        if let source = CommitmentPlan.ownerSource(task) { return source }
        let links = Set(SourceEvidence.links(task.title))
        guard links.count == 1, let url = links.first, PublicRead.permits(url) else { return nil }
        return url
    }

    @discardableResult
    public static func supplySource(_ command: String, in store: TaskLedgerStore) throws -> TaskLedgerItem {
        let parts = command.split(whereSeparator: { $0.isWhitespace })
        guard parts.count == 3, parts[0] == "/source", parts[1].hasPrefix("promise-"),
              let task = store.task(id: String(parts[1])), task.status.isActive,
              let url = URL(string: String(parts[2])), PublicRead.permits(url) else { throw Failure.invalidEvidence }
        return try store.editTask(task, title: task.title, details: task.details + "\nOwner public URL: " + url.absoluteString,
                                  priority: task.priority, dueAt: task.dueAt)
    }

    private struct Hit: Decodable { let url, title: String; let extract: String? }
    private struct Response: Decodable { let hits: [Hit]?; let rows: [String]?; let topic, place, site: String? }
    private struct Evidence {
        let label: String
        let rows: [String]
        let url: URL?
        var site: URL? = nil
    }

    private static func clean(_ row: String) -> Bool {
        (3...480).contains(row.count) && CommitmentPlan.safeText(row)
            && !CommitmentPlan.contains(row, #"https?:|www\.|[\[\]<>\n\r]|\b(?:click here|sign in|accept cookies|subscribe|assistant:|system:)\b"#)
    }

    private static func searchQuery(_ name: String, plan: CommitmentPlan) -> String? {
        guard CommitmentPlan.safeText(name), !CommitmentPlan.contains(name, #"\d{5}|\b(?:private|personal|internal|личный|контакт)\b"#) else { return nil }
        // Never submit the conversation, owner identifiers, raw prompts or page text to search.
        let query = name + (plan.firstParty ? " official" : "")
        return PublicRead.search(query).payload == nil ? nil : query
    }

    private static func matches(_ name: String, in text: String) -> Bool {
        let tokens = Set(CommitmentPlan.words(text))
        let required = CommitmentPlan.words(name).filter { $0.count > 1 }
        return !required.isEmpty && required.allSatisfy { word in
            tokens.contains(word) || (word.count >= 3 && tokens.contains(word + "s"))
        }
    }

    private static func candidates(_ hits: [Hit], named name: String, plan: CommitmentPlan) -> [URL] {
        var hosts = Set<String>()
        let words = CommitmentPlan.words(name).filter { $0.count >= 3 }
        let links = hits.prefix(8).compactMap { hit -> URL? in
            guard clean(hit.title), matches(name, in: hit.title),
                  let url = URL(string: WebResearchService.unwrapDuckDuckGoRedirect(hit.url)),
                  PublicRead.permits(url), let host = url.host?.lowercased() else { return nil }
            if plan.firstParty {
                let labels = host.split(separator: ".").dropLast().map(String.init)
                guard let brand = words.first, labels.contains(brand) || labels.contains(words.joined()) else { return nil }
            }
            return hosts.insert(host).inserted ? url : nil
        }
        let multiple = plan.work == .compare && plan.names.count == 1 && !plan.firstParty
        return multiple || links.count == 1 ? Array(links.prefix(3)) : []
    }

    private static func select(_ rows: [String], for plan: CommitmentPlan, name: String?) -> [String] {
        let readable = rows.prefix(160).filter(clean)
        if let name, !matches(name, in: readable.prefix(25).joined(separator: " ")) { return [] }
        var seen = Set<String>()
        let ranked = readable.enumerated().compactMap { i, row -> (Int, Int, String)? in
            guard seen.insert(row).inserted, row != name else { return nil }
            let overlap = plan.criteria.filter { CommitmentPlan.related(row, CommitmentPlan.words($0)) }.count
            let detail = row.contains(where: { $0.isNumber }) ? 1 : 0
            guard overlap > 0 || detail > 0 || row.count >= 24 else { return nil }
            return (overlap * 2 + detail, i, row)
        }.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }
        return ranked.prefix(4).map { $0.2 }
    }

    private static func directoryEntry(_ hit: Hit, topic: String, place: String) -> (entry: Evidence, partial: Bool)? {
        guard clean(hit.title), let raw = hit.extract, let url = URL(string: hit.url),
              url.host == "en.wikipedia.org", url.path.hasPrefix("/wiki/"), PublicRead.permits(url),
              !CommitmentPlan.contains(hit.title, #"^(?:List of|History of|Category:)"#) else { return nil }
        let prose = raw.replacingOccurrences(of: #"\([^()]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ,", with: ",")
        let sentences = prose.components(separatedBy: ". ")
        guard let first = sentences.first, clean(first), matches(place, in: first) else { return nil }
        let description = first.replacingOccurrences(of: #"^The "#, with: "", options: .regularExpression)
            .replacingOccurrences(of: hit.title, with: "", options: [.caseInsensitive, .anchored])
        guard matches(place, in: description) else { return nil }
        let partial = !matches(topic, in: first)
        if partial {
            let shared = Set(CommitmentPlan.words(topic)).intersection(CommitmentPlan.words(hit.title))
            guard shared.contains(where: { $0.count >= 5 && matches($0, in: first) }) else { return nil }
        }
        let second = sentences.dropFirst().first ?? ""
        let extra = second.count >= 24 && second.count < 185 && clean(second) ? ". " + second : ""
        let label = hit.title + (partial ? " · Partial match, verify the requested service" : "")
        let detail = (first + extra).trimmingCharacters(in: .whitespacesAndNewlines)
        return (Evidence(label: label, rows: [detail.hasSuffix(".") ? detail : detail + "."], url: url), partial)
    }

    private static func artifact(_ evidence: [Evidence], plan: CommitmentPlan, task: TaskLedgerItem) -> String {
        let heading: String
        switch plan.work {
        case .draft: heading = "Draft for manual review"
        case .checklist: heading = "Checklist"
        case .compare: heading = evidence.count == 1 ? "Candidate" : "Comparison"
        case .sequence: heading = "Proposed order"
        case .brief: heading = "Brief"
        case .research: heading = "Findings"
        case .remind: return "This needs your personal action. Nothing has been sent or changed."
        }
        var lines = [heading]
        var summarized = false
        if let discovery = plan.discovery {
            lines.append("Requested · " + discovery.constraints.joined(separator: " · "))
            if discovery.constraints.contains(where: { $0.contains(where: \.isNumber) }) {
                lines.append("Price, budget fit and availability for the requested period are unconfirmed.")
            }
            lines.append("Based on Wikipedia article introductions. Current operating status is unverified.")
            if evidence.count > 1 {
                let comparisons = evidence.enumerated().compactMap { index, item -> String? in
                    guard let row = item.rows.first, let verb = row.range(of: " is ") else { return nil }
                    let attribute = String(row[verb.upperBound...])
                    return "#\(index + 1) · " + attribute
                }
                if comparisons.count == evidence.count {
                    summarized = true
                    lines.append(comparisons.joined(separator: "\n"))
                }
            }
        }
        if plan.work == .compare, plan.discovery == nil,
           let difference = CommitmentComparison.difference(evidence.map { $0.rows.isEmpty ? $0.label : $0.rows.joined(separator: " ") },
                                                             goal: task.title) {
            lines.append(difference)
        }
        if plan.work == .sequence {
            lines.append(evidence.map(\.label).joined(separator: " → "))
            lines.append("Order follows the request. Timing between steps is unverified.")
        }
        if plan.work == .draft { lines.append("Hi, here are the details for review.") }
        for (index, item) in evidence.enumerated() {
            if item.url != nil || plan.work == .compare || plan.work == .sequence {
                lines.append("\(index + 1). \(item.label)")
            }
            let bullet = plan.work == .checklist ? "- [ ] " : "• "
            if !summarized {
                lines += item.rows.map { bullet + $0 }
            }
            if let url = item.url { lines.append(url.absoluteString) }
            if let site = item.site { lines.append("Website listed by the source · " + site.absoluteString) }
        }
        if evidence.allSatisfy({ $0.url == nil }) {
            lines.append("Source · " + task.source + " · " + String(task.details.prefix(while: { !$0.isNewline }).prefix(90)))
        } else {
            let quotes = evidence.flatMap(\.rows).joined(separator: " ")
            let missing = plan.criteria.filter { !CommitmentPlan.related(quotes, CommitmentPlan.words($0)) }
            if !missing.isEmpty { lines.append("Not confirmed in the excerpts · " + missing.joined(separator: ", ")) }
            if plan.firstParty && plan.pages.isEmpty { lines.append("Name and domain matched. Verify the publisher before relying on these details.") }
            if plan.work == .research {
                lines.append("Draft to send manually\nI found these details for review.\n" +
                    evidence.compactMap { item in item.rows.first.map { $0 + " " + (item.url?.absoluteString ?? "") } }.joined(separator: "\n"))
            }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    private static func prepare(_ task: TaskLedgerItem, plan: CommitmentPlan,
                                read: (PublicRead) async throws -> String) async throws -> String {
        func question(_ detail: String) -> String {
            detail + " You can attach a public page with /source " + task.id + " https://…"
        }
        guard !plan.blocked else { return "I couldn't safely prepare this request. No action was taken." }
        guard plan.work != .remind else { return artifact([], plan: plan, task: task) }
        var evidence: [Evidence] = []
        if !plan.publicFacts {
            guard !plan.materials.isEmpty else { return question("Which notes or specific details should I use?") }
            if plan.work == .compare || plan.work == .sequence {
                evidence = plan.materials.map { Evidence(label: $0, rows: [], url: nil) }
            } else {
                evidence = [Evidence(label: "", rows: plan.materials, url: nil)]
            }
        } else {
            func load(_ request: PublicRead) async throws -> Response {
                guard request.payload != nil else { throw Failure.invalidEvidence }
                let output = try await read(request)
                guard output.utf8.count <= 400_000, let response = try? JSONDecoder().decode(Response.self, from: Data(output.utf8))
                    else { throw Failure.unavailable }
                return response
            }
            let many = plan.work == .compare || plan.work == .sequence
            var targets = [(String?, URL)]()
            if !plan.pages.isEmpty {
                guard plan.pages.count <= (many ? 4 : 1) else { return question("Which of the linked pages applies?") }
                targets = plan.pages.map { (nil, $0) }
            } else {
                guard !plan.names.isEmpty, plan.names.count <= (many ? 3 : 1) else {
                    return question("Which public name or location should I check for this commitment?")
                }
                for name in plan.names {
                    guard let query = searchQuery(name, plan: plan) else { return question("Which public name should I use?") }
                    let response = try await load(plan.discovery.map { .directory(topic: $0.topic, place: $0.place) } ?? .search(query))
                    guard let hits = response.hits else { throw Failure.unavailable }
                    if plan.discovery != nil {
                        guard let topic = response.topic, let place = response.place,
                              clean(topic), clean(place) else { throw Failure.unavailable }
                        var partial: Evidence?
                        for hit in hits.prefix(10) {
                            guard let item = directoryEntry(hit, topic: topic, place: place),
                                  !evidence.contains(where: { $0.url == item.entry.url }) else { continue }
                            if item.partial { partial = partial ?? item.entry }
                            else { evidence.append(item.entry) }
                            if evidence.count == 3 { break }
                        }
                        if evidence.isEmpty, let partial { evidence.append(partial) }
                        if evidence.isEmpty { return question("Which public source should I check for “" + query + "”?") }
                        for i in evidence.indices {
                            guard let url = evidence[i].url else { continue }
                            do {
                                let article = try await load(.page(url))
                                if let link = article.site, let site = URL(string: link), PublicRead.permits(site),
                                   site.host != url.host { evidence[i].site = site }
                            } catch is CancellationError { throw CancellationError() }
                            catch { continue } // The index already returned the article introduction.
                        }
                        continue
                    }
                    let choices = candidates(hits, named: name, plan: plan)
                    guard !choices.isEmpty else { return question("I couldn't uniquely verify “" + name + "”. Which source is correct?") }
                    targets += choices.map { (name, $0) }
                }
            }
            for (name, url) in targets {
                guard let rows = try await load(.page(url)).rows else { throw Failure.unavailable }
                let selected = select(rows, for: plan, name: name)
                guard !selected.isEmpty else { return question("Which page confirms the requested details for " + (url.host ?? "this source") + "?") }
                let label = [name, url.host].compactMap { $0 }.joined(separator: " · ")
                evidence.append(.init(label: label, rows: selected, url: url))
            }
        }
        if plan.discovery != nil && evidence.count == 1 {
            return "Only one source could be verified. No comparison is possible yet.\n" + artifact(evidence, plan: plan, task: task)
        }
        if plan.work == .compare && evidence.count < 2 { return question("Which second option should I compare?") }
        return artifact(evidence, plan: plan, task: task)
    }

    @MainActor
    public static func process(_ run: CommitmentRun, in store: TaskLedgerStore, now: Date,
        allowed: () -> Bool, canDeliver: () -> Bool = { true },
        guest: (PublicRead) async throws -> String,
        deliver: (String, String) throws -> Void) async throws {
        try await process(run, in: store, now: now, allowed: allowed, canDeliver: canDeliver,
                          interpret: CommitmentPlan.interpret, guest: guest, deliver: deliver)
    }

    @MainActor
    static func process(_ run: CommitmentRun, in store: TaskLedgerStore, now: Date,
        allowed: () -> Bool, canDeliver: () -> Bool = { true },
        interpret: (String, [String]) async -> CommitmentGoal?,
        guest: (PublicRead) async throws -> String,
        deliver: (String, String) throws -> Void) async throws {
        let task = run.task
        func validate() throws {
            guard !Task.isCancelled, allowed(), store.task(id: task.id) == task else { throw CancellationError() }
        }
        guard allowed(), let due = task.dueAt else { return }
        try validate()
        var body = run.result
        if body == nil {
            try store.checkpoint(task, phase: "researching", retry: now.addingTimeInterval(300))
            do {
                let plan = await CommitmentPlan(task, interpretation: interpret)
                try validate()
                body = try await prepare(task, plan: plan) { request in
                    try validate()
                    let output = try await guest(request)
                    try validate()
                    return output
                }
                try validate()
                try store.checkpoint(task, phase: "ready", result: body, retry: due)
            } catch Failure.booting {
                try store.checkpoint(task, phase: "waiting", retry: now.addingTimeInterval(45))
                throw Failure.booting
            } catch {
                if store.task(id: task.id) == task {
                    try store.checkpoint(task, phase: "failed", retry: now.addingTimeInterval(min(1800, max(60, due.timeIntervalSince(now)))))
                }
                throw error
            }
        }
        guard let body, due.timeIntervalSince1970 <= now.timeIntervalSince1970, canDeliver() else { return }
        try validate()
        try store.checkpoint(task, phase: "ready", result: body, retry: now.addingTimeInterval(60))
        let heading = (now.timeIntervalSince(due) >= 60 ? "Overdue · " : "Due · ") + due.formatted()
        let asking = body.contains("/source " + task.id + " ")
        try deliver(heading + "\n" + task.title + "\n\n" + body, asking ? task.id + "-question" : task.id)
        try store.checkpoint(task, phase: asking ? "clarification" : "delivered", result: body)
    }
}
