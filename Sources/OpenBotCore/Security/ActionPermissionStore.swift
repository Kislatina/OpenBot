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
        let normPattern = Self.normalizePathPrefix(pattern).lowercased()
        guard !normPattern.isEmpty else { return false }
        let normPayload = Self.normalizePathPrefix(payload).lowercased()
        switch matchMode {
        case .actionKind:
            return actionKind.lowercased() == normPattern
        case .exact:
            return normPayload == normPattern
        case .prefix:
            return normPayload.hasPrefix(normPattern)
        }
    }

    /// Expands a leading `~` or `$HOME` (including quoted forms) and unescapes `\ ` spaces
    /// so patterns and commands using `~`, `$HOME`, quotes, or backslash-escaped paths match consistently.
    public static func normalizePathPrefix(_ raw: String) -> String {
        var normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\ ", with: " ")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let prefixes: [(String, String)] = [
            ("~/", home + "/"),
            ("\"~/", "\"" + home + "/"),
            ("'~/", "'" + home + "/"),
            ("$HOME/", home + "/"),
            ("\"$HOME/", "\"" + home + "/"),
            ("'$HOME/", "'" + home + "/"),
            ("${HOME}/", home + "/"),
            ("\"${HOME}/", "\"" + home + "/")
        ]
        for (prefix, replacement) in prefixes {
            if normalized.hasPrefix(prefix) {
                normalized = replacement + String(normalized.dropFirst(prefix.count))
                break
            }
        }
        return normalized
    }

    /// Strips a single harmless leading `cd <dir> && ` or `cd <dir>; ` when `<dir>` is a plain directory token
    /// (containing no shell metacharacters). The remainder is still checked for unsafe shell chaining.
    public static func strippingHarmlessLeadingCD(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^cd\s+(?:"[^";&|`$><\n\r]+"|'[^';&|`$><\n\r]+'|[^\s;&|`$><\n\r]+)\s*(?:&&|;)\s*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
              match.numberOfRanges > 1,
              let remainderRange = Range(match.range(at: 1), in: trimmed) else {
            return trimmed
        }
        return String(trimmed[remainderRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Detects shell chaining, command substitution, or dangerous shell pipes that must NEVER
    /// bypass security checks via a prefix approval rule.
    public static func containsUnsafeShellChaining(_ command: String) -> Bool {
        let lower = command
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "2>/dev/null", with: "")
            .replacingOccurrences(of: "2> /dev/null", with: "")
            .replacingOccurrences(of: "2>&1", with: "")

        let forbiddenTokens = [
            ";", "&&", "||", "`", "$(", "\n", "\r",
            "| sh", "| bash", "| zsh", "| /bin/sh", "| /bin/bash", "| /bin/zsh"
        ]
        return forbiddenTokens.contains { lower.contains($0) }
    }
}

/// A curated, security-approved bundle of concrete command/action rules that can be toggled as a unit.
public struct ApprovedActionPresetBundle: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let iconName: String
    public let rules: [PermanentApprovalRule]

    public init(
        id: String,
        name: String,
        description: String,
        iconName: String,
        rules: [PermanentApprovalRule]
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.iconName = iconName
        self.rules = rules
    }
}

public struct ActionPermissionState: Codable, Equatable, Sendable {
    public var preset: ActionPermissionPreset
    public var allowCronLoopCreation: Bool
    public var allowSkillCreation: Bool
    public var allowCompanionConfigChanges: Bool
    public var allowAIRoutingChangesWithoutApproval: Bool
    public var allowMediumRiskHostCommandsIfMatched: Bool
    public var enabledPresetBundleIDs: [String]
    public var permanentRules: [PermanentApprovalRule]

    public init(
        preset: ActionPermissionPreset = .balanced,
        allowCronLoopCreation: Bool = true,
        allowSkillCreation: Bool = true,
        allowCompanionConfigChanges: Bool = true,
        allowAIRoutingChangesWithoutApproval: Bool = false,
        allowMediumRiskHostCommandsIfMatched: Bool = true,
        enabledPresetBundleIDs: [String]? = nil,
        permanentRules: [PermanentApprovalRule] = []
    ) {
        self.preset = preset
        self.allowCronLoopCreation = allowCronLoopCreation
        self.allowSkillCreation = allowSkillCreation
        self.allowCompanionConfigChanges = allowCompanionConfigChanges
        self.allowAIRoutingChangesWithoutApproval = allowAIRoutingChangesWithoutApproval
        self.allowMediumRiskHostCommandsIfMatched = allowMediumRiskHostCommandsIfMatched
        self.enabledPresetBundleIDs = enabledPresetBundleIDs ?? ActionPermissionStore.defaultPresetBundleIDs(for: preset)
        self.permanentRules = permanentRules
    }

    private enum CodingKeys: String, CodingKey {
        case preset
        case allowCronLoopCreation
        case allowSkillCreation
        case allowCompanionConfigChanges
        case allowAIRoutingChangesWithoutApproval
        case allowMediumRiskHostCommandsIfMatched
        case enabledPresetBundleIDs
        case permanentRules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPreset = try c.decodeIfPresent(ActionPermissionPreset.self, forKey: .preset) ?? .balanced
        self.preset = decodedPreset
        self.allowCronLoopCreation = try c.decodeIfPresent(Bool.self, forKey: .allowCronLoopCreation) ?? true
        self.allowSkillCreation = try c.decodeIfPresent(Bool.self, forKey: .allowSkillCreation) ?? true
        self.allowCompanionConfigChanges = try c.decodeIfPresent(Bool.self, forKey: .allowCompanionConfigChanges) ?? true
        self.allowAIRoutingChangesWithoutApproval = try c.decodeIfPresent(Bool.self, forKey: .allowAIRoutingChangesWithoutApproval) ?? false
        self.allowMediumRiskHostCommandsIfMatched = try c.decodeIfPresent(Bool.self, forKey: .allowMediumRiskHostCommandsIfMatched) ?? true
        self.enabledPresetBundleIDs = try c.decodeIfPresent([String].self, forKey: .enabledPresetBundleIDs)
            ?? ActionPermissionStore.defaultPresetBundleIDs(for: decodedPreset)
        self.permanentRules = try c.decodeIfPresent([PermanentApprovalRule].self, forKey: .permanentRules) ?? []
    }
}

/// Manages Action Permission Presets and persistent "Approve Always" rules.
/// Stored in `~/Library/Application Support/OpenBot/action_permissions.json`.
public final class ActionPermissionStore: @unchecked Sendable {
    public let storageURL: URL
    private let lock = NSLock()
    private var state: ActionPermissionState

    /// Built-in, security-approved concrete action preset bundles.
    /// Prefix rules are strictly guarded against shell chaining (`;`, `&&`, `||`, `$(`, `` ` ``, `| sh`) and high/critical risk commands.
    public static let builtInPresetBundles: [ApprovedActionPresetBundle] = [
        ApprovedActionPresetBundle(
            id: "media_tools",
            name: "Video Download & Local Transcription",
            description: "Pre-approves yt-dlp, ffmpeg, ffprobe, and OpenBot's offline Parakeet/Whisper MLX transcription runner (single commands without shell chaining).",
            iconName: "play.rectangle.on.rectangle",
            rules: [
                PermanentApprovalRule(id: "preset-media-ytdlp", pattern: "yt-dlp ", label: "yt-dlp media download & metadata", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-brew-ytdlp", pattern: "/opt/homebrew/bin/yt-dlp ", label: "Homebrew yt-dlp media download & metadata", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-local-ytdlp", pattern: "/usr/local/bin/yt-dlp ", label: "Local yt-dlp media download & metadata", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-venv-ytdlp", pattern: "~/Library/Application Support/OpenBot/plugins/social-media/.venv/bin/yt-dlp ", label: "OpenBot isolated yt-dlp runtime", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-quoted-venv-ytdlp", pattern: "\"~/Library/Application Support/OpenBot/plugins/social-media/.venv/bin/yt-dlp\" ", label: "OpenBot isolated yt-dlp runtime (quoted)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-ffmpeg", pattern: "ffmpeg ", label: "ffmpeg audio extraction & media conversion", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-brew-ffmpeg", pattern: "/opt/homebrew/bin/ffmpeg ", label: "Homebrew ffmpeg media conversion", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-local-ffmpeg", pattern: "/usr/local/bin/ffmpeg ", label: "Local ffmpeg media conversion", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-ffprobe", pattern: "ffprobe ", label: "ffprobe media stream inspection", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-brew-ffprobe", pattern: "/opt/homebrew/bin/ffprobe ", label: "Homebrew ffprobe media inspection", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-local-stt", pattern: "~/Library/Application Support/OpenBot/plugins/local-stt/.venv/bin/python3 ", label: "OpenBot offline Local STT runner", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-quoted-local-stt", pattern: "\"~/Library/Application Support/OpenBot/plugins/local-stt/.venv/bin/python3\" ", label: "OpenBot offline Local STT runner (quoted)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-local-stt-py", pattern: "~/Library/Application Support/OpenBot/plugins/local-stt/.venv/bin/python ", label: "OpenBot offline Local STT runner (python)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-quoted-local-stt-py", pattern: "\"~/Library/Application Support/OpenBot/plugins/local-stt/.venv/bin/python\" ", label: "OpenBot offline Local STT runner (quoted python)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-parakeet-mlx", pattern: "~/Library/Application Support/OpenBot/plugins/local-stt/.venv/bin/parakeet-mlx ", label: "OpenBot Parakeet MLX CLI", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-media-quoted-parakeet-mlx", pattern: "\"~/Library/Application Support/OpenBot/plugins/local-stt/.venv/bin/parakeet-mlx\" ", label: "OpenBot Parakeet MLX CLI (quoted)", matchMode: .prefix, allowsRiskOverride: true)
            ]
        ),
        ApprovedActionPresetBundle(
            id: "document_office_tools",
            name: "PDF & Word Document Tools",
            description: "Pre-approves macOS textutil, PDF/Office CLI utilities (pdftotext, pdfinfo, pdfimages, qpdf, pandoc, soffice), and OpenBot's isolated Document & Office Python runtime (single commands without shell chaining).",
            iconName: "doc.richtext",
            rules: [
                PermanentApprovalRule(id: "preset-doc-textutil", pattern: "textutil ", label: "macOS textutil (DOCX/DOC/RTF/HTML/TXT conversion & info)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-pdftotext", pattern: "pdftotext ", label: "Poppler pdftotext (PDF text extraction)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-pdfinfo", pattern: "pdfinfo ", label: "Poppler pdfinfo (PDF metadata inspection)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-doc-pdfimages", pattern: "pdfimages ", label: "Poppler pdfimages (PDF image extraction)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-qpdf", pattern: "qpdf ", label: "qpdf (PDF merge, split & page manipulation)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-pandoc", pattern: "pandoc ", label: "pandoc (Markdown/Word/PDF document conversion)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-soffice", pattern: "soffice ", label: "LibreOffice headless document conversion (soffice)", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-libreoffice", pattern: "libreoffice ", label: "LibreOffice headless document conversion", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-venv-python", pattern: "~/Library/Application Support/OpenBot/plugins/document-office/.venv/bin/python3 ", label: "OpenBot isolated Document & Office Python runtime", matchMode: .prefix, allowsRiskOverride: true),
                PermanentApprovalRule(id: "preset-doc-quoted-venv-python", pattern: "\"~/Library/Application Support/OpenBot/plugins/document-office/.venv/bin/python3\" ", label: "OpenBot isolated Document & Office Python runtime (quoted)", matchMode: .prefix, allowsRiskOverride: true)
            ]
        ),
        ApprovedActionPresetBundle(
            id: "readonly_diagnostics",
            name: "Read-Only System & File Inspection",
            description: "Pre-approves safe read-only macOS inspection utilities (which, file, du, df, stat, mdfind, wc).",
            iconName: "magnifyingglass.circle",
            rules: [
                PermanentApprovalRule(id: "preset-ro-which", pattern: "which ", label: "Locate CLI binary (which)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-file", pattern: "file ", label: "Inspect file type (file)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-du", pattern: "du ", label: "Check folder size (du)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-df", pattern: "df ", label: "Check disk space (df)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-stat", pattern: "stat ", label: "Inspect file metadata (stat)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-mdfind", pattern: "mdfind ", label: "Spotlight search (mdfind)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-wc", pattern: "wc ", label: "Count lines/words (wc)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-ls", pattern: "ls ", label: "List directory contents (ls)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-grep", pattern: "grep ", label: "Search text with grep", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-rg", pattern: "rg ", label: "Search text with ripgrep", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-cat", pattern: "cat ", label: "Read file contents (cat)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-head", pattern: "head ", label: "Read file start (head)", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-ro-tail", pattern: "tail ", label: "Read file end (tail)", matchMode: .prefix, allowsRiskOverride: false)
            ]
        ),
        ApprovedActionPresetBundle(
            id: "git_readonly",
            name: "Git Read-Only Inspection",
            description: "Pre-approves read-only git commands (status, log, diff, branch, show) without allowing push/reset.",
            iconName: "arrow.triangle.branch",
            rules: [
                PermanentApprovalRule(id: "preset-git-status", pattern: "git status", label: "Git status", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-git-log", pattern: "git log", label: "Git log", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-git-diff", pattern: "git diff", label: "Git diff", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-git-branch", pattern: "git branch", label: "Git branch", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-git-show", pattern: "git show", label: "Git show", matchMode: .prefix, allowsRiskOverride: false)
            ]
        ),
        ApprovedActionPresetBundle(
            id: "homebrew_inspect",
            name: "Homebrew Read-Only Inspection",
            description: "Pre-approves read-only Homebrew queries (brew list, brew info, brew --version).",
            iconName: "shippingbox",
            rules: [
                PermanentApprovalRule(id: "preset-brew-list", pattern: "brew list", label: "Homebrew installed packages", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-brew-info", pattern: "brew info ", label: "Homebrew package info", matchMode: .prefix, allowsRiskOverride: false),
                PermanentApprovalRule(id: "preset-brew-version", pattern: "brew --version", label: "Homebrew version", matchMode: .exact, allowsRiskOverride: false)
            ]
        )
    ]

    public static func defaultPresetBundleIDs(for preset: ActionPermissionPreset) -> [String] {
        switch preset {
        case .strict:
            return []
        case .balanced:
            return ["media_tools", "document_office_tools", "readonly_diagnostics", "git_readonly"]
        case .autonomousManager:
            return ["media_tools", "document_office_tools", "readonly_diagnostics", "git_readonly", "homebrew_inspect"]
        case .custom:
            return ["media_tools", "document_office_tools", "readonly_diagnostics", "git_readonly"]
        }
    }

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
            state.enabledPresetBundleIDs = Self.defaultPresetBundleIDs(for: .strict)
        case .balanced:
            state.allowCronLoopCreation = true
            state.allowSkillCreation = true
            state.allowCompanionConfigChanges = true
            state.allowAIRoutingChangesWithoutApproval = false
            state.allowMediumRiskHostCommandsIfMatched = true
            state.enabledPresetBundleIDs = Self.defaultPresetBundleIDs(for: .balanced)
        case .autonomousManager:
            state.allowCronLoopCreation = true
            state.allowSkillCreation = true
            state.allowCompanionConfigChanges = true
            state.allowAIRoutingChangesWithoutApproval = true
            state.allowMediumRiskHostCommandsIfMatched = true
            state.enabledPresetBundleIDs = Self.defaultPresetBundleIDs(for: .autonomousManager)
        case .custom:
            break
        }
        persistLocked()
    }

    public func setPresetBundle(_ bundleID: String, enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        var ids = state.enabledPresetBundleIDs
        if enabled {
            if !ids.contains(bundleID) {
                ids.append(bundleID)
            }
        } else {
            ids.removeAll { $0 == bundleID }
        }
        state.enabledPresetBundleIDs = ids
        state.preset = .custom
        persistLocked()
    }

    public func isPresetBundleEnabled(_ bundleID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.enabledPresetBundleIDs.contains(bundleID)
    }

    public func activeApprovedRulesSummary() -> String {
        lock.lock()
        let current = state
        lock.unlock()

        let activeBundles = Self.builtInPresetBundles.filter { current.enabledPresetBundleIDs.contains($0.id) }
        var lines: [String] = []
        if !activeBundles.isEmpty {
            lines.append("Pre-approved security action bundles (no confirmation needed when run as a single command without shell chaining):")
            for bundle in activeBundles {
                let samplePrefixes = bundle.rules.prefix(5).map { $0.pattern.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
                lines.append("- \(bundle.name) [\(bundle.id)]: \(samplePrefixes)")
            }
        }
        if !current.permanentRules.isEmpty {
            let customLabels = current.permanentRules.prefix(8).map { "`\($0.pattern)`" }.joined(separator: ", ")
            lines.append("Custom permanent rules: \(customLabels)")
        }
        return lines.joined(separator: "\n")
    }

    public func updateState(_ mutate: (inout ActionPermissionState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        mutate(&state)
        persistLocked()
    }

    /// Checks whether creating a proactive loop is permanently approved.
    /// Standard loops follow `allowCronLoopCreation` / `loop_create` rules;
    /// loops with `allowCallEscalation` require an explicit permanent rule saved by the owner ("always").
    public func isLoopCreateAutoApproved(name: String, allowCallEscalation: Bool) -> Bool {
        if !allowCallEscalation {
            return isPermanentlyApproved(actionKind: "loop_create", payload: name)
        }
        lock.lock()
        defer { lock.unlock() }
        return state.permanentRules.contains { rule in
            rule.matchMode == .actionKind
                && rule.allowsRiskOverride
                && (rule.pattern == "loop_create" || rule.pattern == "loop_create_call")
        }
    }

    /// Checks whether a given action or host command is permanently approved by preset, enabled preset bundle, or an "Approve Always" rule.
    /// NEVER approves `.critical` risk commands, and NEVER auto-approves prefix rules when shell chaining or `.high` risk is detected.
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

        let effectivePayload = normKind == "host_exec"
            ? PermanentApprovalRule.strippingHarmlessLeadingCD(payload)
            : payload
        let hasChaining = normKind == "host_exec" && PermanentApprovalRule.containsUnsafeShellChaining(effectivePayload)

        // 1. Check built-in security-approved action preset bundles
        if !state.enabledPresetBundleIDs.isEmpty {
            let enabledSet = Set(state.enabledPresetBundleIDs)
            for bundle in Self.builtInPresetBundles where enabledSet.contains(bundle.id) {
                for rule in bundle.rules {
                    if rule.matchMode == .prefix && (hasChaining || riskLevel >= .high) {
                        continue
                    }
                    if rule.matches(actionKind: normKind, payload: effectivePayload) {
                        if riskLevel >= .medium && !(rule.allowsRiskOverride && state.allowMediumRiskHostCommandsIfMatched) {
                            continue
                        }
                        return true
                    }
                }
            }
        }

        // 2. Check owner's custom permanent "Approve Always" rules
        for rule in state.permanentRules {
            if rule.matchMode == .prefix && (hasChaining || riskLevel >= .high) {
                continue
            }
            if rule.matches(actionKind: normKind, payload: effectivePayload) || rule.matches(actionKind: normKind, payload: payload) {
                if riskLevel >= .medium && !rule.allowsRiskOverride {
                    continue
                }
                return true
            }
        }
        return false
    }

    /// Computes a smart permanent rule when the owner replies `"always"` to a `host_exec` prompt.
    /// For single clean commands (no unsafe shell chaining) at `.safe`/`.low`/`.medium` risk,
    /// saves a reusable `.prefix` rule for the executable (e.g. `yt-dlp `) rather than an `.exact` rule
    /// pinned to a one-off URL or filename. Falls back to `.exact` for chained or high-risk commands.
    public static func suggestedPermanentRule(
        forHostCommand command: String,
        riskLevel: CommandRiskLevel
    ) -> (pattern: String, label: String, matchMode: ApprovalRuleMatchMode) {
        let stripped = PermanentApprovalRule.strippingHarmlessLeadingCD(command)
        let hasChaining = PermanentApprovalRule.containsUnsafeShellChaining(stripped)
        if !hasChaining && riskLevel < .high {
            let normalized = PermanentApprovalRule.normalizePathPrefix(stripped)
            if let executableToken = extractLeadingExecutableToken(from: normalized), !executableToken.isEmpty {
                let binaryName = (executableToken.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) as NSString).lastPathComponent
                let disallowedGenericShells: Set<String> = ["sh", "bash", "zsh", "sudo", "rm", "osascript", "python", "python3", "node"]
                if !disallowedGenericShells.contains(binaryName.lowercased()) {
                    let prefixPattern = executableToken + " "
                    return (prefixPattern, "Mac tool: \(binaryName)", .prefix)
                }
            }
        }
        return (command, "Mac command: \(String(command.prefix(48)))", .exact)
    }

    private static func extractLeadingExecutableToken(from command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("\"") {
            let afterFirst = trimmed.dropFirst()
            if let endQuote = afterFirst.firstIndex(of: "\"") {
                return String(trimmed[...endQuote])
            }
            return nil
        }
        if trimmed.hasPrefix("'") {
            let afterFirst = trimmed.dropFirst()
            if let endQuote = afterFirst.firstIndex(of: "'") {
                return String(trimmed[...endQuote])
            }
            return nil
        }
        // Handle unquoted path that may contain spaces (e.g. /Users/.../Application Support/OpenBot/.../yt-dlp ...)
        // by stopping at the first whitespace after the executable name when not inside "Application Support".
        let tokens = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = tokens.first else { return nil }
        let firstStr = String(first)
        if firstStr.contains("/Application") && trimmed.contains("Application Support/") {
            // Match up to the first space after the final path segment (e.g. `.../bin/yt-dlp `)
            if let regex = try? NSRegularExpression(pattern: #"^([^\s]+(?:/[^\s]+)*Application Support/[^\s]+)"#),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
               let range = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[range])
            }
        }
        return firstStr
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
