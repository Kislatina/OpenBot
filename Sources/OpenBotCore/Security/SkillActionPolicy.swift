import Foundation

/// A capability is installed by local configuration. Text skills, model output and shell prefixes
/// cannot manufacture one. Every typed handler still validates its own parameters and source.
public enum SkillActionPolicy {
    public static func enabled(_ id: String, settings: SkillsPluginConfig) -> Bool {
        settings.enabled && !settings.disabledSkillIDs.contains { $0.caseInsensitiveCompare(id) == .orderedSame }
    }

    /// Keep CLI launches out of the generic shell, including legacy permanent rules for "codex".
    public static func reservedHostAction(_ command: String) -> Bool {
        let normalized = command.lowercased().filter { !"'\"\\".contains($0) }
        return normalized.range(of: #"(?<![a-z0-9_-])(codex|opencode|claude)(?![a-z0-9_-])"#, options: .regularExpression) != nil
            || (normalized.contains("osascript") && normalized.range(of: #"\b(music|com\.apple\.music)\b"#, options: .regularExpression) != nil)
    }

    /// The Decision verdict alone is not a shell allowlist. Accept only simple read-only forms.
    public static func automaticRead(_ command: String, assessment: CommandRiskAssessment, config: CoreSecurityConfig) -> Bool {
        guard config.autoApproveSafeReadOnly, assessment.verdict == .allow, !assessment.requiresConfirmation,
              assessment.level <= .low, assessment.category == .hostTerminalCommand, !reservedHostAction(command) else { return false }
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.range(of: #"^(?:pwd|whoami|uname(?: -[amrs]+)?|sw_vers|date|uptime|df -h|ls(?: -[lah]+)?|which [a-zA-Z0-9_-]+)$"#, options: .regularExpression) != nil
    }
}
