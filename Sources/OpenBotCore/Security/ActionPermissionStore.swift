import Foundation

// MARK: - Action Permission Presets & "Approve Always" Rules

public enum ActionPermissionPreset: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case strict = "strict"
    case balanced = "balanced"
    case autonomousManager = "autonomous_manager"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .strict: "Strict (Ask Every Time)"
        case .balanced: "Balanced Manager (Recommended)"
        case .autonomousManager: "Autonomous Chief of Staff"
        case .custom: "Custom Rules"
        }
    }

    public var description: String {
        switch self {
        case .strict:
            return "Requests owner confirmation for cron loops, config proposals, and all non-safe host commands."
        case .balanced:
            return "Auto-approves cron loops, skill updates, and safe read-only host commands; asks for risky shell commands and AI routing changes."
        case .autonomousManager:
            return "Auto-approves cron loops, skills, Companion tuning, and low-risk host commands; still blocks critical commands and asks for high-risk or credential actions."
        case .custom:
            return "Uses your custom per-action toggles and permanent 'Approve Always' rules."
        }
    }
}

public enum ApprovalRuleMatchMode: String, Codable, Equatable, Sendable {
    case exact
    case prefix
    case actionKind = "action_kind"
}

public struct PermanentApprovalRule: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    /// Normalized key or command pattern (e.g. "loop_create", "config_propose", "git status", "brew ")
    public let pattern: String
    public let label: String
    public let matchMode: ApprovalRuleMatchMode
    /// Allows overriding medium/high risk triggers when explicitly permanently approved by the owner.
    /// Critical filesystem-destroying commands (`rm -rf /`, `mkfs`, fork bombs) are NEVER overridden.
    public let allowsRiskOverride: Bool
    public let createdAt: Date

    public init(
        id: String = "perm-\(UUID().uuidString.prefix(8).lowercased())",
        pattern: String,
        label: String,
        matchMode: ApprovalRuleMatchMode = .exact,
        allowsRiskOverride: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.matchMode = matchMode
        self.allowsRiskOverride = allowsRiskOverride
        self.createdAt = createdAt
    }

    public func matches(actionKind: String, payload: String) -> Bool {
        let normPattern = pattern.lowercased()
        guard !normPattern.isEmpty else { return false }
        switch matchMode {
        case .actionKind:
            return actionKind.lowercased() == normPattern
        case .exact:
            return payload.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normPattern
        case .prefix:
            return payload.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(normPattern)
        }
    }
}

public struct ActionPermissionState: Codable, Equatable, Sendable {
    public var preset: ActionPermissionPreset
    public var allowCronLoopCreation: Bool
    public var allowSkillCreation: Bool
    public var allowCompanionConfigChanges: Bool
    public var allowAIRoutingChangesWithoutApproval: Bool
    public var allowMediumRiskHostCommandsIfMatched: Bool
    public var permanentRules: [PermanentApprovalRule]

    public init(
        preset: ActionPermissionPreset = .balanced,
        allowCronLoopCreation: Bool = true,
        allowSkillCreation: Bool = true,
        allowCompanionConfigChanges: Bool = true,
        allowAIRoutingChangesWithoutApproval: Bool = false,
        allowMediumRiskHostCommandsIfMatched: Bool = true,
        permanentRules: [PermanentApprovalRule] = []
    ) {
        self.preset = preset
        self.allowCronLoopCreation = allowCronLoopCreation
        self.allowSkillCreation = allowSkillCreation
        self.allowCompanionConfigChanges = allowCompanionConfigChanges
        self.allowAIRoutingChangesWithoutApproval = allowAIRoutingChangesWithoutApproval
        self.allowMediumRiskHostCommandsIfMatched = allowMediumRiskHostCommandsIfMatched
        self.permanentRules = permanentRules
    }
}

/// Manages Action Permission Presets and persistent "Approve Always" rules.
/// Stored in `~/Library/Application Support/OpenBot/action_permissions.json`.
public final class ActionPermissionStore: @unchecked Sendable {
    public let storageURL: URL
    private let lock = NSLock()
    private var state: ActionPermissionState

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("action_permissions.json")
        }
        self.state = Self.loadFromDisk(url: self.storageURL)
    }

    public func currentState() -> ActionPermissionState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func applyPreset(_ preset: ActionPermissionPreset) {
        lock.lock()
        defer { lock.unlock() }
        state.preset = preset
        switch preset {
        case .strict:
            state.allowCronLoopCreation = false
            state.allowSkillCreation = false
            state.allowCompanionConfigChanges = false
            state.allowAIRoutingChangesWithoutApproval = false
            state.allowMediumRiskHostCommandsIfMatched = false
        case .balanced:
            state.allowCronLoopCreation = true
            state.allowSkillCreation = true
            state.allowCompanionConfigChanges = true
            state.allowAIRoutingChangesWithoutApproval = false
            state.allowMediumRiskHostCommandsIfMatched = true
        case .autonomousManager:
            state.allowCronLoopCreation = true
            state.allowSkillCreation = true
            state.allowCompanionConfigChanges = true
            state.allowAIRoutingChangesWithoutApproval = true
            state.allowMediumRiskHostCommandsIfMatched = true
        case .custom:
            break
        }
        persistLocked()
    }

    public func updateState(_ mutate: (inout ActionPermissionState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        mutate(&state)
        persistLocked()
    }

    /// Checks whether a given action or host command is permanently approved by preset or an "Approve Always" rule.
    /// NEVER approves `.critical` risk commands.
    public func isPermanentlyApproved(
        actionKind: String,
        payload: String,
        riskLevel: CommandRiskLevel = .low
    ) -> Bool {
        if riskLevel == .critical { return false }

        lock.lock()
        defer { lock.unlock() }

        let normKind = actionKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normKind {
        case "loop_create", "loop_update", "loop_delete":
            if state.allowCronLoopCreation { return true }
        case "skill_create":
            if state.allowSkillCreation { return true }
        case "companion_config":
            if state.allowCompanionConfigChanges { return true }
        case "ai_routing_config":
            if state.allowAIRoutingChangesWithoutApproval { return true }
        default:
            break
        }

        for rule in state.permanentRules {
            if rule.matches(actionKind: normKind, payload: payload) {
                if riskLevel >= .medium && !rule.allowsRiskOverride {
                    continue
                }
                return true
            }
        }
        return false
    }

    @discardableResult
    public func approveAlways(
        pattern: String,
        label: String,
        matchMode: ApprovalRuleMatchMode = .exact,
        allowsRiskOverride: Bool = true
    ) -> PermanentApprovalRule {
        lock.lock()
        defer { lock.unlock() }

        let cleanedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = state.permanentRules.first(where: {
            $0.matchMode == matchMode && $0.pattern.caseInsensitiveCompare(cleanedPattern) == .orderedSame
        }) {
            return existing
        }

        let rule = PermanentApprovalRule(
            pattern: cleanedPattern,
            label: label,
            matchMode: matchMode,
            allowsRiskOverride: allowsRiskOverride
        )
        state.permanentRules.append(rule)
        persistLocked()
        return rule
    }

    public func revokeRule(id: String) {
        lock.lock()
        defer { lock.unlock() }
        state.permanentRules.removeAll { $0.id == id }
        persistLocked()
    }

    /// Parses owner approval replies in Telegram ("yes", "always", "no").
    public enum OwnerApprovalDecision: Equatable, Sendable {
        case approveOnce
        case approveAlways
        case deny
        case unrecognized
    }

    public static func parseOwnerReply(_ text: String) -> OwnerApprovalDecision {
        let norm = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let alwaysTokens: Set<String> = [
            "always", "approve always", "yes always", "forever", "allow always",
            "всегда", "навсегда", "да всегда", "разрешить всегда", "завжди", "назавжди"
        ]
        if alwaysTokens.contains(norm) { return .approveAlways }

        let onceTokens: Set<String> = [
            "yes", "y", "ok", "approve", "run", "allow",
            "да", "д", "ок", "разрешить", "запусти", "так"
        ]
        if onceTokens.contains(norm) { return .approveOnce }

        let denyTokens: Set<String> = [
            "no", "n", "cancel", "deny", "stop", "reject",
            "нет", "н", "отмена", "запретить", "стоп", "ні"
        ]
        if denyTokens.contains(norm) { return .deny }

        return .unrecognized
    }

    private static func loadFromDisk(url: URL) -> ActionPermissionState {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return ActionPermissionState()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ActionPermissionState.self, from: data)) ?? ActionPermissionState()
    }

    private func persistLocked() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            // Non-fatal
        }
    }
}
