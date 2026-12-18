import Foundation

// MARK: - Trajectory & Reflection Models

public struct SkillTrajectoryStep: Equatable, Sendable {
    public let toolName: String
    public let inputSummary: String
    public let outputSummary: String
    public let succeeded: Bool

    public init(
        toolName: String,
        inputSummary: String,
        outputSummary: String,
        succeeded: Bool
    ) {
        self.toolName = toolName
        self.inputSummary = String(inputSummary.prefix(240))
        self.outputSummary = String(outputSummary.prefix(320))
        self.succeeded = succeeded
    }
}

public struct TaskExecutionTrajectory: Equatable, Sendable {
    public let chatID: String
    public let userGoal: String
    public let steps: [SkillTrajectoryStep]
    public let finalReply: String
    public let usedSkillIDs: [String]
    public let durationSeconds: TimeInterval

    public init(
        chatID: String,
        userGoal: String,
        steps: [SkillTrajectoryStep],
        finalReply: String,
        usedSkillIDs: [String] = [],
        durationSeconds: TimeInterval = 0
    ) {
        self.chatID = chatID
        self.userGoal = String(userGoal.prefix(500))
        self.steps = steps
        self.finalReply = String(finalReply.prefix(600))
        self.usedSkillIDs = usedSkillIDs
        self.durationSeconds = durationSeconds
    }

    public var hadRecoveryFromError: Bool {
        let hadFailure = steps.contains { !$0.succeeded }
        let endedWell = steps.last?.succeeded ?? false
        return hadFailure && endedWell
    }
}

public enum SkillReflectionAction: String, Codable, Equatable, Sendable {
    case none
    case create
    case refine
}

public struct SkillReflectionDecision: Equatable, Sendable {
    public let action: SkillReflectionAction
    public let skillID: String?
    public let name: String?
    public let description: String?
    public let triggers: [String]
    public let tags: [String]
    public let instructions: String?
    public let lessonsLearned: [String]
    public let rationale: String

    public init(
        action: SkillReflectionAction,
        skillID: String? = nil,
        name: String? = nil,
        description: String? = nil,
        triggers: [String] = [],
        tags: [String] = [],
        instructions: String? = nil,
        lessonsLearned: [String] = [],
        rationale: String = ""
    ) {
        self.action = action
        self.skillID = skillID
        self.name = name
        self.description = description
        self.triggers = triggers
        self.tags = tags
        self.instructions = instructions
        self.lessonsLearned = lessonsLearned
        self.rationale = rationale
    }
}

public struct SkillReflectionRecord: Equatable, Sendable, Identifiable {
    public let id: String
    public let action: SkillReflectionAction
    public let skillID: String
    public let skillName: String
    public let newVersion: String
    public let rationale: String
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        action: SkillReflectionAction,
        skillID: String,
        skillName: String,
        newVersion: String,
        rationale: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.action = action
        self.skillID = skillID
        self.skillName = skillName
        self.newVersion = newVersion
        self.rationale = rationale
        self.createdAt = createdAt
    }
}

// MARK: - Closed Learning Loop Engine

/// Evaluates completed complex multi-step agent trajectories and automatically creates
/// or refines `SKILL.md` procedural skills (with version bumps and lessons learned).
public final class SkillReflectionEngine: Sendable {
    public let minimumStepsForReflection: Int

    public init(minimumStepsForReflection: Int = 2) {
        self.minimumStepsForReflection = max(1, minimumStepsForReflection)
    }

    /// Determines whether a completed task trajectory is complex enough to justify
    /// running background procedural reflection.
    public func shouldReflect(on trajectory: TaskExecutionTrajectory) -> Bool {
        guard !trajectory.userGoal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        // Trigger if the agent executed multiple tool steps, recovered from a failure,
        // or explicitly used an installed skill alongside tool execution.
        if trajectory.steps.count >= minimumStepsForReflection {
            return true
        }
        if trajectory.hadRecoveryFromError {
            return true
        }
        if !trajectory.usedSkillIDs.isEmpty && !trajectory.steps.isEmpty {
            return true
        }
        return false
    }

    /// Builds a structured prompt for `backgroundModel` to decide whether to create
    /// a new skill, refine an existing one, or skip (`action: "none"`).
    public func buildReflectionPrompt(
        trajectory: TaskExecutionTrajectory,
        existingSkills: [AgentSkill]
    ) -> [ChatMessage] {
        let skillCatalog = existingSkills.prefix(20).map { skill in
            "- id: \(skill.id) | v\(skill.version) | name: \(skill.name) | desc: \(skill.description)"
        }.joined(separator: "\n")

        let stepLog = trajectory.steps.enumerated().map { idx, step in
            let status = step.succeeded ? "OK" : "ERROR"
            return "\(idx + 1). [\(step.toolName) · \(status)] input: \(step.inputSummary) -> output: \(step.outputSummary)"
        }.joined(separator: "\n")

        let system = """
        You are OpenBot's procedural skill self-reflection engine (Closed Learning Loop).
        Given a completed multi-step task trajectory, decide whether OpenBot learned a reusable procedure or gotcha that should be saved as a new SKILL.md or merged into an existing skill.
        Rules:
        - Return `{"action": "none", "rationale": "..."}` for one-off queries or trivial tasks with no reusable workflow.
        - Return `action: "refine"` if an existing skill from the catalog was used or directly matches this workflow and can be improved with concrete lessons/pitfalls.
        - Return `action: "create"` ONLY if this is a genuinely reusable multi-step workflow not covered by any existing skill.
        - Keep instructions concise, actionable, and strictly in English. Never include secrets, tokens, or personal credentials.
        Return STRICT JSON only:
        {
          "action": "none" | "create" | "refine",
          "skill_id": "kebab-case-slug",
          "name": "Human Readable Name",
          "description": "One-sentence description",
          "triggers": ["keyword1", "keyword2"],
          "tags": ["tag1", "tag2"],
          "instructions": "Full markdown instructions (required for create; optional full replacement for refine)",
          "lessons_learned": ["Concrete pitfall or tip learned from this run"],
          "rationale": "Short explanation of why this skill was created/refined"
        }
        """

        let user = """
        EXISTING SKILLS:
        \(skillCatalog.isEmpty ? "(none)" : skillCatalog)

        USED SKILLS IN THIS RUN: \(trajectory.usedSkillIDs.isEmpty ? "none" : trajectory.usedSkillIDs.joined(separator: ", "))
        USER GOAL: \(trajectory.userGoal)
        EXECUTION TRAJECTORY (\(trajectory.steps.count) step(s)):
        \(stepLog)

        FINAL OUTCOME:
        \(trajectory.finalReply)
        """

        return [
            ChatMessage(role: "system", content: system),
            ChatMessage(role: "user", content: user)
        ]
    }

    /// Parses the LLM JSON reflection response into a typed `SkillReflectionDecision`.
    public func parseDecision(from rawOutput: String) -> SkillReflectionDecision {
        var cleaned = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return SkillReflectionDecision(action: .none, rationale: "Unparseable reflection output.")
        }

        let actionRaw = ((json["action"] as? String) ?? "none").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let action = SkillReflectionAction(rawValue: actionRaw) ?? .none
        let skillID = (json["skill_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (json["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let triggers = (json["triggers"] as? [String]) ?? []
        let tags = (json["tags"] as? [String]) ?? []
        let instructions = (json["instructions"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lessons = (json["lessons_learned"] as? [String])?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty } ?? []
        let rationale = ((json["rationale"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return SkillReflectionDecision(
            action: action,
            skillID: skillID?.isEmpty == false ? skillID : nil,
            name: name?.isEmpty == false ? name : nil,
            description: description?.isEmpty == false ? description : nil,
            triggers: triggers,
            tags: tags,
            instructions: instructions?.isEmpty == false ? instructions : nil,
            lessonsLearned: lessons,
            rationale: rationale
        )
    }

    /// Applies a parsed reflection decision using `SkillManager`:
    /// - `.create`: creates a new agent-generated `SKILL.md`
    /// - `.refine`: bumps patch version (`1.0.0` -> `1.0.1`) and appends non-duplicate `## Lessons Learned`
    public func applyDecision(
        _ decision: SkillReflectionDecision,
        existingSkills: [AgentSkill],
        skillManager: SkillManager,
        inDirectory skillsDirectory: String
    ) throws -> SkillReflectionRecord? {
        switch decision.action {
        case .none:
            return nil

        case .create:
            guard let name = decision.name, !name.isEmpty,
                  var instructions = decision.instructions, !instructions.isEmpty else {
                return nil
            }
            if !decision.lessonsLearned.isEmpty && !instructions.contains("## Lessons Learned") {
                let bullets = decision.lessonsLearned.map { "- \($0)" }.joined(separator: "\n")
                instructions += "\n\n## Lessons Learned\n\(bullets)"
            }
            let slug = decision.skillID.map(SkillManager.slugify) ?? SkillManager.slugify(name)
            guard !slug.isEmpty else { return nil }

            // Avoid clobbering an existing skill on accidental create — fall back to refine
            if existingSkills.contains(where: { $0.id.lowercased() == slug.lowercased() }) {
                let refineDecision = SkillReflectionDecision(
                    action: .refine,
                    skillID: slug,
                    name: decision.name,
                    description: decision.description,
                    triggers: decision.triggers,
                    tags: decision.tags,
                    instructions: nil,
                    lessonsLearned: decision.lessonsLearned,
                    rationale: decision.rationale
                )
                return try applyDecision(
                    refineDecision,
                    existingSkills: existingSkills,
                    skillManager: skillManager,
                    inDirectory: skillsDirectory
                )
            }

            let created = try skillManager.createSkill(
                slug: slug,
                name: name,
                description: decision.description ?? "Auto-learned workflow skill.",
                instructions: instructions,
                triggers: decision.triggers,
                tags: Array(Set(decision.tags + ["auto-learned"])),
                author: "OpenBot Reflection",
                source: .agentCreated,
                inDirectory: skillsDirectory
            )
            return SkillReflectionRecord(
                action: .create,
                skillID: created.id,
                skillName: created.name,
                newVersion: created.version,
                rationale: decision.rationale.isEmpty ? "Created reusable skill from complex trajectory." : decision.rationale
            )

        case .refine:
            guard let targetID = decision.skillID?.lowercased(),
                  var existing = existingSkills.first(where: { $0.id.lowercased() == targetID }) else {
                return nil
            }

            var updatedInstructions = existing.instructions
            var changed = false

            if !decision.lessonsLearned.isEmpty {
                let existingLower = updatedInstructions.lowercased()
                let freshLessons = decision.lessonsLearned.filter { !existingLower.contains($0.lowercased()) }
                if !freshLessons.isEmpty {
                    let dateTag = Self.shortDateString(Date())
                    let newBullets = freshLessons.map { "- [\(dateTag)] \($0)" }.joined(separator: "\n")
                    if let range = updatedInstructions.range(of: "## Lessons Learned") {
                        let insertPos = updatedInstructions.endIndex
                        _ = range
                        if !updatedInstructions.hasSuffix("\n") {
                            updatedInstructions.append("\n")
                        }
                        updatedInstructions.append("\(newBullets)\n")
                        _ = insertPos
                    } else {
                        if !updatedInstructions.hasSuffix("\n") {
                            updatedInstructions.append("\n")
                        }
                        updatedInstructions.append("\n## Lessons Learned\n\(newBullets)\n")
                    }
                    changed = true
                }
            } else if let replacement = decision.instructions, !replacement.isEmpty, replacement != existing.instructions {
                updatedInstructions = replacement
                changed = true
            }

            if !decision.triggers.isEmpty {
                let merged = Array(Set(existing.triggers + decision.triggers)).sorted()
                if merged != existing.triggers {
                    existing.triggers = merged
                    changed = true
                }
            }

            guard changed else { return nil }

            existing.instructions = updatedInstructions
            existing.version = Self.bumpPatchVersion(existing.version)
            let saved = try skillManager.updateSkill(existing)

            return SkillReflectionRecord(
                action: .refine,
                skillID: saved.id,
                skillName: saved.name,
                newVersion: saved.version,
                rationale: decision.rationale.isEmpty ? "Refined skill with lessons learned." : decision.rationale
            )
        }
    }

    // MARK: - Helpers

    public static func bumpPatchVersion(_ version: String) -> String {
        let parts = version
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV \t\n"))
            .split(separator: ".")
            .compactMap { Int($0) }
        if parts.count == 3 {
            return "\(parts[0]).\(parts[1]).\(parts[2] + 1)"
        }
        if parts.count == 2 {
            return "\(parts[0]).\(parts[1]).1"
        }
        if parts.count == 1 {
            return "\(parts[0]).0.1"
        }
        return "1.0.1"
    }

    private static func shortDateString(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    /// Converts a parsed `SkillReflectionDecision` into a quarantined candidate ready for independent Security audit
    /// and multi-input synthetic verification. Never persists raw private user inputs.
    public func proposeQuarantinedCandidate(
        from decision: SkillReflectionDecision,
        actor: String,
        targetScope: ResidentAgent.Scope,
        repeatedCount: Int
    ) -> QuarantinedSkillCandidate? {
        guard decision.action == .create || decision.action == .refine,
              let name = decision.name, !name.isEmpty,
              var instructions = decision.instructions, !instructions.isEmpty else {
            return nil
        }
        if !decision.lessonsLearned.isEmpty && !instructions.contains("## Lessons Learned") {
            let bullets = decision.lessonsLearned.map { "- \($0)" }.joined(separator: "\n")
            instructions += "\n\n## Lessons Learned\n\(bullets)"
        }
        let slug = decision.skillID.map(SkillManager.slugify) ?? SkillManager.slugify(name)
        guard !slug.isEmpty else { return nil }
        return QuarantinedSkillCandidate(
            slug: slug,
            name: name,
            description: decision.description ?? "Reusable workflow proposed from repeated successful runs.",
            instructions: instructions,
            triggers: decision.triggers,
            tags: Array(Set(decision.tags + ["auto-learned"])),
            requiredTools: [],
            version: "1.0.0",
            provenance: "Self-learned by \(actor) after \(repeatedCount) repeated successful runs",
            visibility: actor,
            targetScope: targetScope,
            status: .quarantined
        )
    }
}

// MARK: - Privacy-Free Repeated Pattern Observer (All Agents)

/// Tracks repeated successful structural workflows per actor (Chief, resident, or temporary)
/// without storing raw user prompts, answers, or private data.
public final class RepeatedPatternObserver: @unchecked Sendable {
    public struct Observation: Equatable, Sendable {
        public let actor: String
        public let signature: String
        public let count: Int
        public let readyToPropose: Bool
    }

    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    public let threshold: Int

    public init(threshold: Int = 2) {
        self.threshold = max(2, threshold)
    }

    /// Computes a privacy-free structural signature from tool names and high-level workflow shape.
    public static func structuralSignature(toolNames: [String], workflowKind: String) -> String {
        let normalizedTools = toolNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
        let normalizedKind = SkillManager.slugify(workflowKind)
        let toolsPart = normalizedTools.isEmpty ? "declarative" : normalizedTools.joined(separator: "->")
        return "\(normalizedKind.isEmpty ? "general" : normalizedKind)::\(toolsPart)"
    }

    /// Records a successful execution and returns whether the repeated-pattern threshold has been reached.
    @discardableResult
    public func recordSuccess(actor: String, toolNames: [String], workflowKind: String) -> Observation {
        let sig = Self.structuralSignature(toolNames: toolNames, workflowKind: workflowKind)
        let key = "\(actor)|\(sig)"
        lock.lock()
        defer { lock.unlock() }
        let next = counts[key, default: 0] + 1
        counts[key] = next
        return Observation(actor: actor, signature: sig, count: next, readyToPropose: next >= threshold)
    }

    public func count(actor: String, toolNames: [String], workflowKind: String) -> Int {
        let sig = Self.structuralSignature(toolNames: toolNames, workflowKind: workflowKind)
        let key = "\(actor)|\(sig)"
        lock.lock()
        defer { lock.unlock() }
        return counts[key, default: 0]
    }
}
