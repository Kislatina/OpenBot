import Foundation

// MARK: - Models

public enum UserProfileSection: String, Codable, CaseIterable, Sendable, Identifiable {
    case communicationStyle = "communication_style"
    case workingRhythms = "working_rhythms"
    case prioritiesAndFocus = "priorities_and_focus"
    case proactivePreferences = "proactive_preferences"
    case behavioralPatterns = "behavioral_patterns"

    public var id: String { rawValue }

    public var heading: String {
        switch self {
        case .communicationStyle: "## Communication Style"
        case .workingRhythms: "## Working Rhythms & Active Hours"
        case .prioritiesAndFocus: "## Priorities & Active Focus"
        case .proactivePreferences: "## Proactive Boundaries & Preferences"
        case .behavioralPatterns: "## Observed Patterns"
        }
    }

    public static func from(raw: String) -> UserProfileSection {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        if let exact = UserProfileSection(rawValue: normalized) {
            return exact
        }
        if normalized.contains("comm") || normalized.contains("style") || normalized.contains("tone") {
            return .communicationStyle
        }
        if normalized.contains("rhythm") || normalized.contains("hour") || normalized.contains("schedule") || normalized.contains("time") {
            return .workingRhythms
        }
        if normalized.contains("priorit") || normalized.contains("focus") || normalized.contains("goal") || normalized.contains("project") {
            return .prioritiesAndFocus
        }
        if normalized.contains("proactiv") || normalized.contains("boundar") || normalized.contains("call") || normalized.contains("quiet") {
            return .proactivePreferences
        }
        return .behavioralPatterns
    }
}

public struct UserProfileObservation: Codable, Equatable, Sendable {
    public let section: UserProfileSection
    public let fact: String
    public let confidence: Double

    public init(section: UserProfileSection, fact: String, confidence: Double = 0.85) {
        self.section = section
        self.fact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        self.confidence = min(max(confidence, 0.0), 1.0)
    }
}

public struct UserProfileDocument: Equatable, Sendable {
    public let fileURL: URL
    public let markdown: String
    public let updatedAt: Date
    public let observationCount: Int

    public init(fileURL: URL, markdown: String, updatedAt: Date, observationCount: Int) {
        self.fileURL = fileURL
        self.markdown = markdown
        self.updatedAt = updatedAt
        self.observationCount = observationCount
    }

    /// Compact body suitable for injection into the frozen system prompt prefix (strips YAML frontmatter).
    public var promptBody: String {
        var text = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("---") {
            if let endRange = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
                text = String(text[endRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return String(text.prefix(4000))
    }
}

// MARK: - User Profile Store (`USER.md`)

/// Manages the dedicated `USER.md` owner profile inside the Obsidian Vault root,
/// separated from general factual knowledge notes (`MEMORY.md` / vault graph).
/// Supports manual editing and dialectical background updates (Honcho-style profiling).
public final class UserProfileStore: Sendable {
    public static let fileName = "USER.md"

    public init() {}

    public func profileURL(inVaultAt vaultPath: String) -> URL {
        let vaultURL = URL(fileURLWithPath: (vaultPath as NSString).expandingTildeInPath, isDirectory: true)
        return vaultURL.appendingPathComponent(Self.fileName)
    }

    /// Ensures `USER.md` exists in the vault root with structured sections.
    @discardableResult
    public func ensureProfileExists(inVaultAt vaultPath: String) throws -> URL {
        let vaultURL = URL(fileURLWithPath: (vaultPath as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let url = vaultURL.appendingPathComponent(Self.fileName)
        if !FileManager.default.fileExists(atPath: url.path) {
            let starter = """
            ---
            type: user-profile
            tags: [user, profile, rhythms, dialectical]
            updated_at: \(ISO8601DateFormatter().string(from: Date()))
            ---

            # Owner Profile (`USER.md`)

            Living dialectical model of the owner's communication preferences, working rhythms, priorities, and proactive boundaries. Kept separate from factual vault notes (`[[Memory Index]]`).

            ## Communication Style
            - Prefer concise, direct responses without unnecessary filler.
            - Match the language the owner writes in.

            ## Working Rhythms & Active Hours
            - Respect configured Quiet Hours before initiating proactive outreach or calls.

            ## Priorities & Active Focus
            - Track ongoing commitments in the Task Ledger and surface blockers proactively.

            ## Proactive Boundaries & Preferences
            - Send a text message first; escalate to a voice call only when urgent.

            ## Observed Patterns
            - (Auto-populated as OpenBot learns owner habits and preferences.)
            """
            try starter.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    public func loadProfile(inVaultAt vaultPath: String) throws -> UserProfileDocument {
        let url = try ensureProfileExists(inVaultAt: vaultPath)
        let markdown = try String(contentsOf: url, encoding: .utf8)
        let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        let bullets = markdown
            .components(separatedBy: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }
            .filter { !$0.contains("(Auto-populated as OpenBot learns") }
            .count
        return UserProfileDocument(
            fileURL: url,
            markdown: markdown,
            updatedAt: modDate,
            observationCount: bullets
        )
    }

    @discardableResult
    public func saveProfile(_ markdown: String, inVaultAt vaultPath: String) throws -> UserProfileDocument {
        let url = try ensureProfileExists(inVaultAt: vaultPath)
        let updated = stampUpdatedAt(in: markdown)
        try updated.write(to: url, atomically: true, encoding: .utf8)
        return try loadProfile(inVaultAt: vaultPath)
    }

    /// Merges new dialectical observations into their respective sections in `USER.md`,
    /// deduplicating against existing bullets and preserving all manual user edits.
    @discardableResult
    public func applyObservations(
        _ observations: [UserProfileObservation],
        minConfidence: Double = 0.65,
        inVaultAt vaultPath: String
    ) throws -> (document: UserProfileDocument, addedCount: Int) {
        let filtered = observations.filter { !$0.fact.isEmpty && $0.confidence >= minConfidence }
        let current = try loadProfile(inVaultAt: vaultPath)
        guard !filtered.isEmpty else {
            return (current, 0)
        }

        var content = current.markdown
        var addedCount = 0

        for obs in filtered {
            let normalizedFact = obs.fact
                .trimmingCharacters(in: CharacterSet(charactersIn: "-*• \t\n"))
            guard !normalizedFact.isEmpty else { continue }

            // Deduplicate case-insensitively against existing lines
            let needle = normalizedFact.lowercased()
            let existingLower = content.lowercased()
            if existingLower.contains(needle) {
                continue
            }

            let bulletLine = "- \(normalizedFact)"
            let heading = obs.section.heading

            if let headingRange = content.range(of: heading) {
                // Find the start of the next `## ` section (or end of file)
                let afterHeading = headingRange.upperBound
                let nextSectionRange = content.range(of: "\n## ", range: afterHeading..<content.endIndex)
                let insertIdx = nextSectionRange?.lowerBound ?? content.endIndex

                var sectionSlice = String(content[afterHeading..<insertIdx])
                // Remove placeholder line if present
                sectionSlice = sectionSlice.replacingOccurrences(
                    of: "- (Auto-populated as OpenBot learns owner habits and preferences.)\n",
                    with: ""
                ).replacingOccurrences(
                    of: "- (Auto-populated as OpenBot learns owner habits and preferences.)",
                    with: ""
                )
                let trimmedSlice = sectionSlice.trimmingCharacters(in: .newlines)
                let rebuiltSlice = trimmedSlice.isEmpty
                    ? "\n\(bulletLine)\n"
                    : "\n\(trimmedSlice)\n\(bulletLine)\n"
                content.replaceSubrange(afterHeading..<insertIdx, with: rebuiltSlice)
            } else {
                // Append missing section cleanly
                if !content.hasSuffix("\n") {
                    content.append("\n")
                }
                content.append("\n\(heading)\n\(bulletLine)\n")
            }
            addedCount += 1
        }

        if addedCount > 0 {
            let saved = try saveProfile(content, inVaultAt: vaultPath)
            return (saved, addedCount)
        }
        return (current, 0)
    }

    // MARK: - Dialectical Reflection Prompt & Parser

    /// Builds a compact background prompt for the low-cost `backgroundModel` to extract
    /// durable owner preferences, communication habits, and working rhythms from recent dialogue.
    public static func buildDialecticalPrompt(
        recentMessages: [ChatMessage],
        currentProfile: String
    ) -> [ChatMessage] {
        let transcript = recentMessages
            .suffix(12)
            .map { "\($0.role.uppercased()): \(String($0.content.prefix(500)))" }
            .joined(separator: "\n")

        let system = """
        You are OpenBot's dialectical user-modeling engine (USER.md updater).
        Analyze the recent owner conversation and compare it against the existing USER.md profile.
        Extract ONLY durable, non-obvious preferences, working rhythms, communication style cues, priorities, or proactive boundaries that are NOT already captured in USER.md.
        Do NOT extract one-off ephemeral facts, secrets, passwords, or transient task details.
        Return STRICT JSON only: an array of objects:
        [{"section": "communication_style|working_rhythms|priorities_and_focus|proactive_preferences|behavioral_patterns", "fact": "Concise one-line preference or rhythm", "confidence": 0.0-1.0}]
        If there is nothing genuinely new or durable to add, return `[]`.
        """

        let user = """
        CURRENT USER.MD:
        \(String(currentProfile.prefix(2500)))

        RECENT CONVERSATION:
        \(transcript)
        """

        return [
            ChatMessage(role: "system", content: system),
            ChatMessage(role: "user", content: user)
        ]
    }

    /// Parses either a JSON array of observations (from background reflection) or a single JSON object (from `[[USER_PROFILE_UPDATE]]`).
    public static func parseObservations(from rawOutput: String) -> [UserProfileObservation] {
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

        // Try parsing full JSON first, then extracting JSON array/object even if wrapped in prose
        if let data = cleaned.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) {
            let results = extractObservations(from: parsed)
            if !results.isEmpty {
                return results
            }
        }
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start <= end {
            let slice = String(cleaned[start...end])
            if let data = slice.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) {
                let results = extractObservations(from: parsed)
                if !results.isEmpty {
                    return results
                }
            }
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start <= end {
            let slice = String(cleaned[start...end])
            if let data = slice.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) {
                let results = extractObservations(from: parsed)
                if !results.isEmpty {
                    return results
                }
            }
        }

        // Plain-text fallback for manual [[USER_PROFILE_UPDATE]] shorthand
        if !cleaned.isEmpty && !cleaned.hasPrefix("[") && !cleaned.hasPrefix("{") {
            return [UserProfileObservation(section: .behavioralPatterns, fact: cleaned, confidence: 0.9)]
        }

        return []
    }

    private static func extractObservations(from jsonObject: Any) -> [UserProfileObservation] {
        if let arr = jsonObject as? [[String: Any]] {
            return arr.compactMap(parseSingleDict)
        }
        if let obj = jsonObject as? [String: Any] {
            for arrayKey in ["observations", "entries", "facts", "items"] {
                if let nested = obj[arrayKey] as? [[String: Any]] {
                    let parsed = nested.compactMap(parseSingleDict)
                    if !parsed.isEmpty {
                        return parsed
                    }
                }
                if let stringList = obj[arrayKey] as? [String] {
                    let sectionRaw = (obj["section"] as? String) ?? (obj["category"] as? String) ?? "behavioral_patterns"
                    let section = UserProfileSection.from(raw: sectionRaw)
                    let confidence = parseConfidence(from: obj)
                    let parsed = stringList
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .map { UserProfileObservation(section: section, fact: $0, confidence: confidence) }
                    if !parsed.isEmpty {
                        return parsed
                    }
                }
            }
            if let single = parseSingleDict(obj) {
                return [single]
            }
        }
        return []
    }

    private static func parseConfidence(from dict: [String: Any]) -> Double {
        if let d = dict["confidence"] as? Double {
            return d
        }
        if let i = dict["confidence"] as? Int {
            return Double(i)
        }
        return 0.85
    }

    private static func parseSingleDict(_ dict: [String: Any]) -> UserProfileObservation? {
        let fact = (
            (dict["fact"] as? String)
            ?? (dict["entry"] as? String)
            ?? (dict["observation"] as? String)
            ?? (dict["note"] as? String)
            ?? (dict["preference"] as? String)
            ?? (dict["content"] as? String)
            ?? (dict["text"] as? String)
            ?? (dict["value"] as? String)
            ?? ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fact.isEmpty else { return nil }
        let sectionRaw = (dict["section"] as? String) ?? (dict["category"] as? String) ?? "behavioral_patterns"
        return UserProfileObservation(
            section: UserProfileSection.from(raw: sectionRaw),
            fact: fact,
            confidence: parseConfidence(from: dict)
        )
    }

    private func stampUpdatedAt(in markdown: String) -> String {
        let iso = ISO8601DateFormatter().string(from: Date())
        if let regex = try? NSRegularExpression(pattern: #"(?m)^updated_at:.*$"#) {
            let range = NSRange(markdown.startIndex..., in: markdown)
            if regex.firstMatch(in: markdown, range: range) != nil {
                return regex.stringByReplacingMatches(
                    in: markdown,
                    range: range,
                    withTemplate: "updated_at: \(iso)"
                )
            }
        }
        return markdown
    }
}
