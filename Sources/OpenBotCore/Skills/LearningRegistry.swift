import Foundation
import Observation

public struct LearnedRecipe: Codable, Identifiable, Sendable {
    public let id: UUID
    public let method: LineMethod
    public let declaration: String
    public let tools: [String]
    public let source: String
    public let revision: Int
    public internal(set) var verifiedMS: Double?
    public internal(set) var enabledFor: Set<String> = []
}

@MainActor @Observable public final class LearningRegistry {
    public static let chief = "Chief"
    public static let temporary = "Temporary"
    private struct Snapshot: Codable {
        var recipes: [LearnedRecipe] = []
        var decisions: [String] = []
        var successes: [String: Int] = [:]
    }
    private var data = Snapshot()
    private let file: URL
    public private(set) var failure: String?
    public var recipes: [LearnedRecipe] { data.recipes }
    public var decisions: [String] { data.decisions }

    private let pipeline: ExternalSkillPipeline
    private let observer: RepeatedPatternObserver

    public init(file: URL, pipeline: ExternalSkillPipeline? = nil, observer: RepeatedPatternObserver = .init()) {
        self.pipeline = pipeline ?? ExternalSkillPipeline(quarantineDirectory: file.deletingLastPathComponent().appendingPathComponent("skill-quarantine"))
        self.observer = observer
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            do { data = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: file)) }
            catch { failure = error.localizedDescription }
        }
    }

    private func change<T>(_ action: (inout Snapshot) throws -> (T, String)) throws -> T {
        if let failure { throw SubagentError.invalidRequest(failure) }
        var copy = data
        let result: Result<(T, String), Error> = Result { try action(&copy) }
        let note: String
        switch result {
        case .success(let pair): note = pair.1
        case .failure:
            copy = data
            note = "Blocked an invalid or unauthorized recipe request"
        }
        copy.decisions = ["\(Date().formatted()) · \(note)"] + copy.decisions.prefix(199)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(copy).write(to: file, options: .atomic)
        data = copy
        return try result.get().0
    }

    private func add(_ method: LineMethod, declaration: String? = nil, source: String, visibility: String = LearningRegistry.chief, to copy: inout Snapshot) throws -> LearnedRecipe {
        let item = LearnedRecipe(id: UUID(), method: method, declaration: declaration ?? method.rawValue, tools: [],
                                 source: source, revision: copy.recipes.filter { $0.method == method }.count + 1)
        try pipeline.quarantineRecipe(item, visibility: visibility)
        copy.recipes.insert(item, at: 0)
        return item
    }

    // Offline index of public list transformations. No shell, download, or remote prompt.
    public static let catalog: [LineMethod] = [.actions, .groceries, .sort, .unique, .reverse]

    // Metadata only. Public text is never interpolated into a prompt or evaluated.
    private static func provenance(_ method: LineMethod) -> String {
        switch method {
        case .actions:
            return "SkillMedev/skills · skills/meeting-notes-to-actions/SKILL.md · blob f12905df46cbe08522a17e5e70420737b8a181bf"
        case .groceries:
            return "Cutseven/community-agent-skills · skills/meal-planner-grocery/SKILL.md · blob 59f2c72ed4396d91085a2a6cfe6ffc29245ea290"
        default: return "https://jqlang.org/manual/v1.7/#" + method.rawValue
        }
    }

    @discardableResult public func discover(_ query: String, as identity: String) throws -> UUID {
        try change { copy in
            guard let method = LineMethod.match(query), Self.catalog.contains(method) else { throw RecipeSecurity.denied }
            let source = Self.provenance(method)
            if let existing = copy.recipes.first(where: { $0.source == source && $0.verifiedMS == nil }) {
                return (existing.id, "\(identity) found pending \(method.rawValue)")
            }
            let item = try add(method, source: source, visibility: identity, to: &copy)
            return (item.id, "\(identity) found \(method.rawValue) v\(item.revision) · untrusted")
        }
    }

    public func stage(_ raw: String, source: String? = nil) throws {
        try change { copy in
            if let source { _ = try Self.pinned(source) }
            let declaration = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \r\n\t"))
            guard let method = try RecipeSecurity.pipeline(declaration).last else { throw RecipeSecurity.denied }
            let item = try add(method, declaration: declaration, source: source ?? "Local declaration", to: &copy)
            return ((), "Imported \(method.rawValue) v\(item.revision) · untrusted")
        }
    }

    private func verifyCandidate(_ recipe: LearnedRecipe, status: QuarantinedCandidateStatus) throws -> Double {
        // Migrate saved declarations through the same gate on first review.
        if pipeline.candidate(id: recipe.id) == nil {
            try pipeline.quarantineRecipe(recipe, visibility: Self.chief)
        }
        return try pipeline.verifyRecipe(recipe, status: status)
    }

    public func verify(_ id: UUID) throws {
        try change { copy in
            guard let i = copy.recipes.firstIndex(where: { $0.id == id }) else { throw RecipeSecurity.denied }
            let recipe = copy.recipes[i]
            copy.recipes[i].verifiedMS = try verifyCandidate(recipe, status: recipe.enabledFor.isEmpty ? .awaitingOwnerApproval : .activated)
            return ((), "Verified \(recipe.declaration) v\(recipe.revision) · 3/3")
        }
    }

    public func set(_ id: UUID, for identity: String, enabled: Bool) throws {
        try change { copy in
            guard let i = copy.recipes.firstIndex(where: { $0.id == id }) else { throw RecipeSecurity.denied }
            let item = copy.recipes[i]
            if enabled {
                guard item.verifiedMS != nil else { throw RecipeSecurity.denied }
                _ = try verifyCandidate(item, status: .activated)
                for j in copy.recipes.indices where copy.recipes[j].method == item.method {
                    copy.recipes[j].enabledFor.remove(identity)
                }
                copy.recipes[i].enabledFor.insert(identity)
            } else {
                copy.recipes[i].enabledFor.remove(identity)
                if copy.recipes[i].enabledFor.isEmpty, pipeline.candidate(id: id) != nil {
                    try pipeline.disable(candidateID: id)
                }
                copy.successes[identity + "/disabled/" + item.method.rawValue] = 1
            }
            return ((), "\(identity) · \(enabled ? "Selected" : "Disabled") \(item.declaration) v\(item.revision)")
        }
    }

    private static func split(_ task: String) -> (LineMethod, [String])? {
        guard task.utf8.count <= 16000, let first = task.firstIndex(of: "\n"),
              let method = LineMethod.match(String(task[..<first])) else { return nil }
        let lines = task[task.index(after: first)...].split(separator: "\n").map(String.init)
        return lines.isEmpty ? nil : (method, lines)
    }

    /// Retain the successful operation and count only. Never persist examples or model prose.
    public func observe(task: String, result: String, as identity: String) throws {
        guard let (method, lines) = Self.split(task), lines.count >= 2, result != lines.joined(separator: "\n"),
              !recipes.contains(where: { $0.method == method && ($0.verifiedMS == nil || $0.enabledFor.contains(identity)) }) else { return }
        var alternatives = [[method]]
        if method == .checklist || method == .numbered {
            alternatives += [LineMethod.sort, .unique, .reverse, .deduplicate].map { [$0, method] }
        }
        let matches = alternatives.filter { sequence in
            sequence.reduce(lines) { $1.apply($0) }.joined(separator: "\n") == result
        }
        // Avoid learning a more complex transformation from ambiguous examples.
        guard let best = matches.first, matches.count == 1 || best.count == 1 else { return }
        let declaration = best.map(\.rawValue).joined(separator: "|")
        let key = identity + "/" + declaration
        guard data.successes[key, default: 0] < observer.threshold,
              data.successes[identity + "/disabled/" + method.rawValue] == nil else { return }
        try change { copy in
            let observation = observer.recordSuccess(actor: identity, toolNames: best.map(\.rawValue), workflowKind: "lines")
            copy.successes[key, default: 0] += 1
            guard copy.successes[key, default: 0] >= observer.threshold else { return ((), "\(key) · first exact match") }
            var item = try add(method, declaration: declaration, source: "Repeated exact matches · " + observation.actor, visibility: identity, to: &copy)
            item.verifiedMS = try verifyCandidate(item, status: .activated)
            item.enabledFor.insert(identity)
            copy.recipes[0] = item
            return ((), "\(key) · learned, verified 3/3 and enabled v\(item.revision)")
        }
    }

    public func answer(_ task: String, as identity: String) throws -> String? {
        if task.hasPrefix("/find-skill ") {
            let id = try discover(String(task.dropFirst(12)), as: identity)
            let candidate = recipes.first { $0.id == id }
            return "Candidate saved for review in Skills → Learning. Nothing installed. " + (candidate?.source ?? "")
        }
        guard let (method, lines) = Self.split(task),
              let recipe = recipes.first(where: { $0.method == method && $0.enabledFor.contains(identity) }) else { return nil }
        return try change { _ in
            (try RecipeSecurity.run(recipe, as: identity, lines: lines), "\(identity) ran \(method.rawValue) v\(recipe.revision) locally")
        }
    }
}

final class NoRecipeRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension LearningRegistry {
    /// Only owner-initiated imports may use the network. The commit SHA pins the public version.
    static func pinned(_ source: String) throws -> URL {
        guard let url = URL(string: source), PublicRead.permits(url),
              source.range(of: #"^https://raw\.githubusercontent\.com/[\w-]+/[\w.-]+/[a-f0-9]{40}/[\w./-]+\.recipe$"#,
                           options: .regularExpression) != nil else {
            throw SubagentError.invalidRequest("Use a raw.githubusercontent.com .recipe URL pinned to a full commit SHA.")
        }
        return url
    }

    public func fetchCandidate(_ source: String) async throws {
        let url = try Self.pinned(source)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: NoRecipeRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var body = Data()
        for try await byte in bytes {
            guard body.count < 128 else { throw RecipeSecurity.denied }
            body.append(byte)
        }
        try stage(String(decoding: body, as: UTF8.self), source: source)
    }
}
