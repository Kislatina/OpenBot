import Foundation

/// A saved specialist has a stable chat identity independent of individual runner jobs.
public struct ResidentAgent: Codable, Equatable, Identifiable, Sendable {
    public enum Tint: String, CaseIterable, Codable, Sendable {
        case pearl, seafoam, lilac, apricot, rose, sky
    }

    public enum Scope: String, CaseIterable, Codable, Sendable {
        case conversation, research, linux, researchAndLinux

        public var title: String {
            switch self {
            case .conversation: "Chat only"
            case .research: "Web research"
            case .linux: "Linux VM"
            case .researchAndLinux: "Web and Linux VM"
            }
        }

        public var usesVM: Bool { self == .linux || self == .researchAndLinux }
        public var usesWeb: Bool { self == .research || self == .researchAndLinux }

        public func allows(_ tag: String, vmAvailable: Bool) -> Bool {
            switch tag.uppercased() {
            case "WEB_SEARCH", "WEB_FETCH": usesWeb
            case "VM_EXEC": usesVM && vmAvailable
            default: false
            }
        }

        public func toolInstructions(vmAvailable: Bool) -> String {
            var tools: [String] = []
            if usesWeb {
                tools.append("""
                Search the web with [[WEB_SEARCH]]{"query":"terms","limit":6}[[/WEB_SEARCH]].
                Read a page with [[WEB_FETCH]]{"url":"https://example.com"}[[/WEB_FETCH]].
                """)
            }
            if usesVM && vmAvailable {
                tools.append("Run a command inside the Linux guest with [[VM_EXEC]]command[[/VM_EXEC]].")
            }
            return tools.joined(separator: "\n")
        }
    }

    public let id: UUID
    public var name: String
    public var instructions: String
    public var scope: Scope
    public var tint: Tint
    public var avatarJSON: String?
    public var model: String
    public var skillIDs: [String]
    public var rememberHistory: Bool?
    public var acceptsConsultations: Bool?
    public var chatID: String { "resident-\(id.uuidString)" }

    public init(id: UUID = UUID(), name: String = "", instructions: String = "",
                scope: Scope = .conversation, tint: Tint = .sky, model: String = "", skillIDs: [String] = []) {
        self.id = id
        self.name = name
        self.instructions = instructions
        self.scope = scope
        self.tint = tint
        self.model = model
        self.skillIDs = skillIDs
    }

    public static var presets: [Self] { [
        ResidentAgent(name: "Scout", instructions: "Research the question using primary sources. Include links, dates and any uncertainty.",
                      scope: .research, tint: .seafoam, skillIDs: ["research-analyst"]),
        ResidentAgent(name: "Orbit", instructions: "Work in the Linux guest. Explain changes, check the results and ask before destructive operations.",
                      scope: .linux, tint: .lilac, skillIDs: ["linux-vm-execution"])
    ] }

    public static var templates: [Self] {
        presets + [
            ResidentAgent(name: "Verifier", instructions: "Check each claim against primary sources. Cite links and dates, flag contradictions, missing evidence and uncertainty. Separate fact from inference.",
                          scope: .research, tint: .sky, skillIDs: ["evidence-verification"]),
            ResidentAgent(name: "Keeper", instructions: "Extract commitments, owners, deadlines and time zones from the supplied material. Flag missing dates, conflicts and dependencies. Propose the next follow-up without scheduling or contacting anyone.",
                          tint: .apricot, skillIDs: ["commitment-extraction"])
        ]
    }

    public func validated(among others: [Self]) throws -> Self {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(copy.name.count), !copy.name.contains(where: \.isNewline),
              copy.name.lowercased() != "openbot", copy.name.lowercased() != "chief", copy.name.lowercased() != "background worker",
              !others.contains(where: { $0.id != id && $0.name.lowercased() == copy.name.lowercased() }) else {
            throw SubagentError.invalidRequest("Choose a unique agent name with 1–40 characters.")
        }
        return copy
    }

    public func prompt(vmAvailable: Bool) -> String {
        var parts = ["You are \(name), a persistent OpenBot specialist. Answer the user directly in their language.", instructions]
        if scope.usesVM && !vmAvailable {
            parts.append("The Linux guest is unavailable. Ask the user to start it in Linux VM before running commands.")
        }
        if scope.toolInstructions(vmAvailable: vmAvailable).isEmpty {
            parts.append("No tools are available. Never claim to have performed an action.")
        }
        return parts.joined(separator: "\n")
    }

    public func request(task: String, context: String? = nil) -> SubagentTaskRequest {
        SubagentTaskRequest(role: name, task: task, skills: skillIDs, context: context, model: model)
    }

    public static func context(from messages: [DirectChatMessage]) -> [ChatMessage] {
        let checkpoint = messages.lastIndex { $0.compactedContext != nil }
        let prefix = checkpoint.flatMap { messages[$0].compactedContext } ?? []
        let recent = messages.dropFirst(checkpoint.map { $0 + 1 } ?? 0).compactMap { message -> ChatMessage? in
            guard message.assignmentID == nil, message.content != "Stopped." else { return nil }
            guard !message.isWorking, message.errorMessage == nil, message.role != .system, !message.content.isEmpty else { return nil }
            return ChatMessage(role: message.role.rawValue, content: String(message.content.prefix(2000)))
        }
        return Array((prefix + recent).suffix(16))
    }
}

public struct ResidentAgentStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    private var roster: URL { directory.appendingPathComponent("agents.json") }

    private struct Roster: Codable {
        let profiles: [ResidentAgent]
    }

    // Keep retired role records on disk without turning them into ordinary specialists.
    private func retiredProfiles(in data: Data) throws -> [[String: Any]] {
        let json = try JSONSerialization.jsonObject(with: data)
        let rows = (json as? [String: Any])?["profiles"] ?? json
        return (rows as? [[String: Any]] ?? []).filter { $0["developmentMode"] is String }
    }

    public func load() throws -> [ResidentAgent] {
        guard FileManager.default.fileExists(atPath: roster.path) else { return [] }
        let data = try Data(contentsOf: roster)
        let decoder = JSONDecoder()
        let agents: [ResidentAgent]
        let legacy = try? decoder.decode([ResidentAgent].self, from: data)
        if let legacy {
            // Previous releases seeded random IDs. Match every other field and retain transcript files.
            agents = legacy.filter { profile in
                !ResidentAgent.presets.contains {
                    profile == ResidentAgent(id: profile.id, name: $0.name, instructions: $0.instructions,
                                             scope: $0.scope, tint: $0.tint, skillIDs: $0.skillIDs)
                    || profile == ResidentAgent(id: profile.id, name: $0.name, instructions: $0.instructions,
                                                scope: $0.scope, tint: $0.tint, skillIDs: [])
                }
            }
        } else {
            agents = try decoder.decode(Roster.self, from: data).profiles
        }
        guard Set(agents.map(\.id)).count == agents.count else {
            throw SubagentError.invalidRequest("Duplicate agent IDs in agents.json.")
        }
        let retired = Set(try retiredProfiles(in: data).compactMap { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) })
        let active = agents.filter { !retired.contains($0.id) }
        let validated = try active.map { try $0.validated(among: active) }
        if legacy != nil { try save(validated) }
        return validated
    }

    public func save(_ agents: [ResidentAgent]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var data = try JSONEncoder().encode(Roster(profiles: agents))
        if FileManager.default.fileExists(atPath: roster.path) {
            let retired = try retiredProfiles(in: Data(contentsOf: roster))
            if !retired.isEmpty {
                let active = try JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]]
                guard let rows = active?["profiles"] else { throw CocoaError(.fileWriteUnknown) }
                data = try JSONSerialization.data(withJSONObject: ["profiles": rows + retired])
            }
        }
        try data.write(to: roster, options: .atomic)
    }

    public func transcript(for id: UUID) -> DirectChatSessionStore {
        DirectChatSessionStore(fileURL: directory.appendingPathComponent("\(id.uuidString).json"))
    }
}
