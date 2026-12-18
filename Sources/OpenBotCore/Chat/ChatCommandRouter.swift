import Foundation

// MARK: - Command Descriptor (for /help & macOS UI)

public struct ChatCommandDescriptor: Equatable, Sendable, Identifiable {
    public let id: String
    public let usage: String
    public let aliases: [String]
    public let summary: String
    public let category: String

    public init(
        id: String,
        usage: String,
        aliases: [String] = [],
        summary: String,
        category: String
    ) {
        self.id = id
        self.usage = usage
        self.aliases = aliases
        self.summary = summary
        self.category = category
    }
}

// MARK: - Subcommands

public enum SkillsSubcommand: Equatable, Sendable {
    case list
    case catalog
    case install(target: String)
    case enable(id: String)
    case disable(id: String)
    case info(id: String)
    case create(rawSpec: String)
    case delete(id: String)
}

public enum VMSubcommand: String, Equatable, Sendable {
    case status
    case start
    case pause
    case resume
    case stop
}

public enum UsersSubcommand: Equatable, Sendable {
    case list
    case info(identifier: String)
    case approve(identifier: String, tier: GuestTrustTier, replyMode: GuestReplyMode)
    case deny(identifier: String)
    case revoke(identifier: String)
    case block(identifier: String)
    case unblock(identifier: String)
    case tier(identifier: String, tier: GuestTrustTier)
    case mode(identifier: String, replyMode: GuestReplyMode)
    case limit(identifier: String, dailyBudgetUSD: Double, dailyMaxMessages: Int?)
    case note(identifier: String, note: String)
    case send(identifier: String, text: String)
    case reset(identifier: String)
}

public enum LoopsSubcommand: Equatable, Sendable {
    case list
    case pause(id: String)
    case resume(id: String)
    case delete(id: String)
    case run(id: String)
    case pauseAll
    case clear
}

public enum WebWatchSubcommand: Equatable, Sendable {
    case list
    case add(url: String, keyword: String?)
    case check(id: String)
    case pause(id: String)
    case resume(id: String)
    case delete(id: String)
}

public enum SubagentsSubcommand: Equatable, Sendable {
    case list
    case cancel(id: String)
    case cancelAll
}

public enum TasksSubcommand: Equatable, Sendable {
    case list(includeCompleted: Bool)
    case add(title: String)
    case done(id: String)
    case cancel(id: String)
    case delete(id: String)
}

public enum ProfileSubcommand: Equatable, Sendable {
    case show
    case refresh
}

public enum SocialMediaSubcommand: Equatable, Sendable {
    case help
    case analyze(url: String)
    case comments(url: String)
    case transcript(url: String)
    case channel(target: String)
    case audio(url: String)
    case save(url: String)
}

public enum VoiceSubcommand: Equatable, Sendable {
    case status
    case help
    case setSTT(LocalSTTEngine)
    case setCallMode(VoiceCallMode)
    case setTTS(VoiceTTSProvider, voice: String?)
    case setFallback(Bool)
}

public enum ReasoningSubcommand: Equatable, Sendable {
    case status
    case setLevel(ModelReasoningLevel)
    case setGoal(ReasoningOptimizationGoal)
    case setAllowNoReasoning(Bool)
    case help
}

// MARK: - Parsed Chat Command

public enum ChatCommand: Equatable, Sendable {
    case help
    case newSession
    case clearHistory
    case compact
    case cancel
    case status
    case model(newModel: String?)
    case reasoning(ReasoningSubcommand)
    case skills(SkillsSubcommand)
    case useSkill(id: String, prompt: String?)
    case unuseSkill(id: String?)
    case invokeSkill(id: String, prompt: String?)
    case memory(query: String?)
    case remember(text: String)
    case sessionSearch(query: String?)
    case mail(query: String?)
    case calendar(days: Int?)
    case notes(query: String?)
    case youtube(SocialMediaSubcommand)
    case tiktok(SocialMediaSubcommand)
    case instagram(SocialMediaSubcommand)
    case twitter(SocialMediaSubcommand)
    case threads(SocialMediaSubcommand)
    case vm(VMSubcommand)
    case call(purpose: String?)
    case voice(VoiceSubcommand)
    case users(UsersSubcommand)
    case loops(LoopsSubcommand)
    case webWatch(WebWatchSubcommand)
    case subagents(SubagentsSubcommand)
    case tasks(TasksSubcommand)
    case profile(ProfileSubcommand)
    case btw(question: String)
    case usage
    case unknown(command: String)
}

// MARK: - Chat Command Router

public enum ChatCommandRouter {
    public static let builtInCommands: [ChatCommandDescriptor] = [
        // Conversation & context
        ChatCommandDescriptor(
            id: "new",
            usage: "/new",
            aliases: [],
            summary: "Start a new conversation: clear history, active skills, and pending approvals",
            category: "Conversation"
        ),
        ChatCommandDescriptor(
            id: "clear",
            usage: "/clear",
            aliases: ["/reset"],
            summary: "Clear message history for the current chat",
            category: "Conversation"
        ),
        ChatCommandDescriptor(
            id: "compact",
            usage: "/compact",
            aliases: [],
            summary: "Compress long chat context into a concise summary without losing key details",
            category: "Conversation"
        ),
        ChatCommandDescriptor(
            id: "cancel",
            usage: "/cancel",
            aliases: [],
            summary: "Cancel a pending Mac command approval",
            category: "Conversation"
        ),
        ChatCommandDescriptor(
            id: "btw",
            usage: "/btw <question>",
            aliases: [],
            summary: "Ask a quick one-off side question without interrupting the active conversation or running tasks (saved separately)",
            category: "Conversation"
        ),

        // Skills
        ChatCommandDescriptor(
            id: "skills",
            usage: "/skills [catalog|install|new|info|enable|disable|delete]",
            aliases: [],
            summary: "Manage skills: list, browse catalog, install from URL/preset, create, and delete",
            category: "Skills"
        ),
        ChatCommandDescriptor(
            id: "use",
            usage: "/use <skill-id> [prompt]",
            aliases: ["/skill"],
            summary: "Activate a skill in this chat (or run a prompt with it right away). `/use off` clears active skills",
            category: "Skills"
        ),
        ChatCommandDescriptor(
            id: "unuse",
            usage: "/unuse [skill-id]",
            aliases: [],
            summary: "Deactivate a specific skill or all active skills in this chat",
            category: "Skills"
        ),

        // Memory & system
        ChatCommandDescriptor(
            id: "memory",
            usage: "/memory [query]",
            aliases: ["/mem"],
            summary: "Show Obsidian Vault statistics or search notes",
            category: "Memory"
        ),
        ChatCommandDescriptor(
            id: "remember",
            usage: "/remember <note text>",
            aliases: [],
            summary: "Quickly save a fact or idea to the Obsidian Vault",
            category: "Memory"
        ),
        ChatCommandDescriptor(
            id: "history",
            usage: "/history <query>",
            aliases: ["/search"],
            summary: "Full-text search across past chat sessions and proactive runs (SQLite FTS5)",
            category: "Memory"
        ),
        ChatCommandDescriptor(
            id: "profile",
            usage: "/profile [show|refresh]",
            aliases: ["/user"],
            summary: "View or refresh the owner's dialectical USER.md profile and working rhythms",
            category: "Memory"
        ),
        ChatCommandDescriptor(
            id: "tasks",
            usage: "/tasks [list|all|add <title>|done <id>|cancel <id>]",
            aliases: ["/task", "/todo", "/ledger"],
            summary: "Manage active tasks, promises, and follow-ups in the SQLite Task Ledger",
            category: "Memory"
        ),

        // Personal Connectors
        ChatCommandDescriptor(
            id: "mail",
            usage: "/mail [query]",
            aliases: ["/email", "/inbox"],
            summary: "List or search recent emails across connected Apple Mail and Gmail",
            category: "Connectors"
        ),
        ChatCommandDescriptor(
            id: "calendar",
            usage: "/calendar [days]",
            aliases: ["/cal", "/events"],
            summary: "Show upcoming events across Apple Calendar and Google Calendar",
            category: "Connectors"
        ),
        ChatCommandDescriptor(
            id: "notes",
            usage: "/notes [query]",
            aliases: [],
            summary: "List or search Apple Notes",
            category: "Connectors"
        ),

        // Media Intelligence (YouTube, TikTok, Instagram Reels, X / Twitter, Threads)
        ChatCommandDescriptor(
            id: "youtube",
            usage: "/youtube [comments|transcript|channel|audio|save] <url or @handle>",
            aliases: ["/yt"],
            summary: "Analyze YouTube video context, comments, captions/STT transcript, channel, or export audio/video",
            category: "Media"
        ),
        ChatCommandDescriptor(
            id: "tiktok",
            usage: "/tiktok [comments|transcript|channel|audio|save] <url or @handle>",
            aliases: ["/tt"],
            summary: "Analyze TikTok video context, comments, local STT speech transcript, creator profile, or save media",
            category: "Media"
        ),
        ChatCommandDescriptor(
            id: "instagram",
            usage: "/instagram [comments|transcript|channel|audio|save] <url or @handle>",
            aliases: ["/ig", "/reels", "/reel"],
            summary: "Analyze Instagram Reels and posts: caption, creator, comments, local STT transcript, or save media",
            category: "Media"
        ),
        ChatCommandDescriptor(
            id: "twitter",
            usage: "/twitter [comments|transcript|channel|audio|save] <url or @handle>",
            aliases: ["/x", "/tweet"],
            summary: "Read X (Twitter) posts, articles, quoted tweets, polls, media alt text, and video STT transcripts",
            category: "Media"
        ),
        ChatCommandDescriptor(
            id: "threads",
            usage: "/threads [comments|transcript|channel|audio|save] <url or @handle>",
            aliases: ["/th"],
            summary: "Read Meta Threads posts, thread replies, quoted posts, attachments, and video STT transcripts",
            category: "Media"
        ),
        ChatCommandDescriptor(
            id: "status",
            usage: "/status",
            aliases: [],
            summary: "OpenBot status summary: AI model, VM, STT, memory, skills, and context",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "usage",
            usage: "/usage",
            aliases: ["/cache"],
            summary: "Show Prompt Cache hit rate, TTL, cached tokens, and tool-result pruning savings",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "model",
            usage: "/model [provider/model-id | fallback <model-id|off>]",
            aliases: [],
            summary: "Show current models, switch the primary model, or configure the fallback backup model",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "reasoning",
            usage: "/reasoning [auto|off|minimal|low|medium|high|max | goal <cheapest|balanced|best>]",
            aliases: ["/think", "/effort"],
            summary: "Inspect or set model reasoning level and Decision Model Auto optimization goal",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "vm",
            usage: "/vm [status|start|pause|resume|stop]",
            aliases: [],
            summary: "Check status and control the local Linux VM from chat",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "call",
            usage: "/call [call purpose]",
            aliases: [],
            summary: "Call the owner via Telegram voice (Realtime or STT → AI → TTS pipeline)",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "voice",
            usage: "/voice [status|stt <tinyasr|parakeet|whisper>|call <realtime|pipeline>|tts <macos|fish|openai|mlx> [voice]|fallback <on|off>]",
            aliases: ["/stt", "/callmode"],
            summary: "Inspect or switch local STT engine, Parakeet fallback, voice call mode, and TTS backend",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "loops",
            usage: "/loops [list|pause|resume|delete|run|clear]",
            aliases: ["/loop", "/schedule"],
            summary: "List and manage proactive background loops, timers, webhooks, and scheduled tasks",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "watch",
            usage: "/watch [list|add <url> [keyword]|check <id>|pause <id>|resume <id>|delete <id>]",
            aliases: ["/monitor", "/webwatch"],
            summary: "Watch websites for keyword appearance/disappearance, content changes, regex/price alerts, or HTTP status shifts",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "agents",
            usage: "/agents [list|cancel <id>|cancelall]",
            aliases: ["/subagents", "/workers"],
            summary: "Inspect or cancel isolated background subagents",
            category: "System"
        ),
        ChatCommandDescriptor(
            id: "users",
            usage: "/users [approve|revoke|deny|block|tier|limit|note|reset]",
            aliases: ["/guests"],
            summary: "Manage external Telegram users, trust tiers, spending limits, and instant access revocation",
            category: "Security"
        ),
        ChatCommandDescriptor(
            id: "help",
            usage: "/help",
            aliases: ["/start", "/commands"],
            summary: "Show all available commands and installed skills",
            category: "System"
        )
    ]

    private static let reservedNames = Set(builtInCommands.flatMap { command in
        [command.id] + command.aliases.map { String($0.dropFirst()) }
    })

    /// Keep completion and the command browser in sync with the parser's built-in precedence.
    public static func commands(matching query: String, skills: [AgentSkill], specialist: Bool = false, desktop: Bool = false, discovery: Bool = false) -> [ChatCommandDescriptor] {
        var catalog = builtInCommands
        if desktop || specialist {
            catalog.removeAll { $0.id == "cancel" }
            catalog.append(.init(id: "cancel", usage: "/cancel", aliases: ["/stop"],
                summary: specialist ? "Stop this specialist’s work" : "Stop Chief or cancel a pending Mac approval", category: "Conversation"))
            if discovery {
                catalog.append(.init(id: "find-skill", usage: "/find-skill <method>", summary: "Find a method for review", category: "Skills"))
            }
        }
        if specialist {
            catalog = catalog.filter { ["clear", "cancel", "help", "find-skill"].contains($0.id) }
            catalog.append(.init(id: "status", usage: "/status", summary: "Show scope, task and history settings", category: "System"))
            catalog.append(.init(id: "usage", usage: "/usage", aliases: ["/cache"], summary: "Show measured tokens in this chat", category: "System"))
            catalog.append(.init(id: "compact", usage: "/compact", summary: "Shorten direct context and keep visible messages", category: "Conversation"))
            catalog.append(.init(id: "new", usage: "/new", summary: "Archive this chat and start again with the same profile", category: "Conversation"))
            catalog.append(.init(id: "model", usage: "/model", summary: "Show this specialist’s model", category: "System"))
            catalog.append(.init(id: "skills", usage: "/skills", summary: "List enabled skills bound to this specialist", category: "Skills"))
        }
        if desktop && !specialist {
            catalog.append(.init(id: "keep", usage: "/keep <message>", summary: "Continue the active Chief task explicitly", category: "Conversation"))
            catalog.append(.init(id: "source", usage: "/source <task-id> <url>", summary: "Attach a public page to a commitment", category: "Memory"))
        }
        var names = reservedNames.union(catalog.map(\.id))
        if desktop || specialist { names.formUnion(["stop", "find-skill"]) }
        for skill in skills where skill.isEnabled && names.insert(skill.id.lowercased()).inserted {
            catalog.append(ChatCommandDescriptor(
                id: skill.id, usage: "/\(skill.id) [prompt]",
                summary: skill.description.isEmpty ? skill.name : "\(skill.name) — \(skill.description)",
                category: "Active Skills"
            ))
        }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let slash = query.hasPrefix("/")
        let term = (slash ? String(query.dropFirst()) : query).lowercased()
        guard !term.isEmpty else { return catalog }
        let token = "/" + term
        var exact: [ChatCommandDescriptor] = []
        var prefixes: [ChatCommandDescriptor] = []
        var related: [ChatCommandDescriptor] = []
        for command in catalog {
            let name = command.id.lowercased()
            if name == term || command.aliases.contains(token) {
                exact.append(command)
            } else if name.hasPrefix(term) || command.aliases.contains(where: { $0.hasPrefix(token) }) {
                prefixes.append(command)
            } else if !slash || term.count >= 3 {
                if command.usage.localizedStandardContains(term) || command.summary.localizedStandardContains(term)
                    || command.category.localizedStandardContains(term) || command.aliases.contains(where: { $0.contains(term) }) {
                    related.append(command)
                }
            }
        }
        // A slash followed by a matching name is a completion, not a full-text search.
        if slash && (!exact.isEmpty || !prefixes.isEmpty) { return exact + prefixes }
        return exact + prefixes + related
    }

    public static func parseDesktop(_ raw: String, skills: [AgentSkill]) -> ChatCommand? {
        let token = raw.split(whereSeparator: \.isWhitespace).first?.lowercased()
        if token == "/stop" { return .cancel }
        return parse(raw, availableSkills: skills)
    }

    /// Parses an incoming message. Returns `nil` if the message is not a slash command.
    public static func parse(_ rawText: String, availableSkills: [AgentSkill] = []) -> ChatCommand? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), trimmed.count > 1 else {
            return nil
        }

        // Extract the first token (command name) and the remaining string (arguments)
        let firstSpace = trimmed.firstIndex(where: { $0.isWhitespace })
        let rawCommandToken = firstSpace.map { String(trimmed[..<$0]) } ?? trimmed
        let rawArgument = firstSpace.map { String(trimmed[$0...]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""

        // Strip leading "/" and optional "@botname" suffix
        let withoutSlash = String(rawCommandToken.dropFirst())
        let commandName = withoutSlash.split(separator: "@", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        guard !commandName.isEmpty else { return nil }

        switch commandName {
        case "help", "start", "commands":
            return .help

        case "new":
            return .newSession

        case "clear", "reset":
            return .clearHistory

        case "compact":
            return .compact

        case "cancel":
            return .cancel

        case "status":
            return .status

        case "model":
            return .model(newModel: rawArgument.isEmpty ? nil : rawArgument)

        case "reasoning", "think", "effort":
            return .reasoning(parseReasoningSubcommand(rawArgument))

        case "memory", "mem":
            return .memory(query: rawArgument.isEmpty ? nil : rawArgument)

        case "remember":
            return .remember(text: rawArgument)

        case "history", "search":
            return .sessionSearch(query: rawArgument.isEmpty ? nil : rawArgument)

        case "mail", "email", "inbox":
            return .mail(query: rawArgument.isEmpty ? nil : rawArgument)

        case "calendar", "cal", "events":
            return .calendar(days: Int(rawArgument))

        case "notes":
            return .notes(query: rawArgument.isEmpty ? nil : rawArgument)

        case "youtube", "yt":
            return .youtube(parseSocialMediaSubcommand(rawArgument))

        case "tiktok", "tt":
            return .tiktok(parseSocialMediaSubcommand(rawArgument))

        case "instagram", "ig", "reels", "reel":
            return .instagram(parseSocialMediaSubcommand(rawArgument))

        case "twitter", "x", "tweet":
            return .twitter(parseSocialMediaSubcommand(rawArgument))

        case "threads", "th":
            return .threads(parseSocialMediaSubcommand(rawArgument))

        case "call":
            return .call(purpose: rawArgument.isEmpty ? nil : rawArgument)

        case "voice":
            return .voice(parseVoiceSubcommand(rawArgument))

        case "stt":
            if rawArgument.isEmpty {
                return .voice(.status)
            }
            return .voice(parseVoiceSubcommand("stt \(rawArgument)"))

        case "callmode":
            if rawArgument.isEmpty {
                return .voice(.status)
            }
            return .voice(parseVoiceSubcommand("call \(rawArgument)"))

        case "users", "guests":
            return .users(parseUsersSubcommand(rawArgument))

        case "loops", "loop", "schedule":
            return .loops(parseLoopsSubcommand(rawArgument))

        case "watch", "monitor", "webwatch":
            return .webWatch(parseWebWatchSubcommand(rawArgument))

        case "agents", "subagents", "workers":
            return .subagents(parseSubagentsSubcommand(rawArgument))

        case "tasks", "task", "todo", "ledger":
            return .tasks(parseTasksSubcommand(rawArgument))

        case "profile", "user":
            let sub = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if sub == "refresh" || sub == "update" || sub == "sync" {
                return .profile(.refresh)
            }
            return .profile(.show)

        case "usage", "cache":
            return .usage

        case "btw":
            return .btw(question: rawArgument.trimmingCharacters(in: .whitespacesAndNewlines))

        case "vm":
            let sub = rawArgument.split(separator: " ", maxSplits: 1).first.map { String($0).lowercased() } ?? "status"
            switch sub {
            case "start", "up", "run": return .vm(.start)
            case "pause", "sleep": return .vm(.pause)
            case "resume", "wake": return .vm(.resume)
            case "stop", "down": return .vm(.stop)
            default: return .vm(.status)
            }

        case "unuse":
            let target = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
            return .unuseSkill(id: target.isEmpty ? nil : target.lowercased())

        case "use", "skill":
            if rawArgument.isEmpty {
                return .skills(.list)
            }
            let parts = splitFirstToken(rawArgument)
            let target = parts.first.lowercased()
            if target == "off" || target == "none" || target == "clear" {
                return .unuseSkill(id: nil)
            }
            return .useSkill(id: target, prompt: parts.rest.isEmpty ? nil : parts.rest)

        case "skills":
            return .skills(parseSkillsSubcommand(rawArgument))

        default:
            // Check whether the command directly invokes an installed skill `/<skill-id>`
            if let matched = availableSkills.first(where: { $0.isEnabled && $0.id.lowercased() == commandName }) {
                return .invokeSkill(id: matched.id, prompt: rawArgument.isEmpty ? nil : rawArgument)
            }
            return .unknown(command: "/\(commandName)")
        }
    }

    private static func parseVoiceSubcommand(_ rawArgument: String) -> VoiceSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .status }

        let (subRaw, rest) = splitFirstToken(trimmed)
        let sub = subRaw.lowercased()
        switch sub {
        case "status", "info", "show":
            return .status
        case "help", "?":
            return .help
        case "stt", "asr":
            let target = rest.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch target {
            case "tinyasr", "tiny", "default":
                return .setSTT(.tinyASR)
            case "parakeet", "parakeet_mlx", "parakeet-mlx":
                return .setSTT(.parakeetMLX)
            case "whisper", "whisper_mlx", "whisper-mlx":
                return .setSTT(.whisperMLX)
            case "", "status":
                return .status
            default:
                return .help
            }
        case "call", "mode", "callmode":
            let target = rest.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch target {
            case "realtime", "realtime_native", "native", "ws", "live":
                return .setCallMode(.realtimeNative)
            case "pipeline", "stt_model_tts", "stt-model-tts", "stt-tts", "stt", "tts":
                return .setCallMode(.sttModelTTS)
            case "", "status":
                return .status
            default:
                return .help
            }
        case "tts":
            let (providerRaw, voiceRest) = splitFirstToken(rest)
            let voiceArg = voiceRest.trimmingCharacters(in: .whitespacesAndNewlines)
            let voice = voiceArg.isEmpty ? nil : voiceArg
            switch providerRaw.lowercased() {
            case "macos", "say", "macos_say", "system":
                return .setTTS(.macOSSay, voice: voice)
            case "fish", "fish.audio", "fish_audio", "fishaudio":
                return .setTTS(.fishAudio, voice: voice)
            case "openai", "openai_tts", "api":
                return .setTTS(.openAICompatible, voice: voice)
            case "mlx", "local", "kokoro", "local_mlx_tts":
                return .setTTS(.localMLXTTS, voice: voice)
            case "", "status":
                return .status
            default:
                return .help
            }
        case "fallback":
            let flag = rest.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["on", "true", "enable", "enabled", "1", "yes"].contains(flag) {
                return .setFallback(true)
            }
            if ["off", "false", "disable", "disabled", "0", "no"].contains(flag) {
                return .setFallback(false)
            }
            return .help
        // Direct shortcuts: `/voice tinyasr`, `/voice parakeet`, `/voice pipeline`, `/voice realtime`
        case "tinyasr", "tiny":
            return .setSTT(.tinyASR)
        case "parakeet", "parakeet_mlx":
            return .setSTT(.parakeetMLX)
        case "whisper", "whisper_mlx":
            return .setSTT(.whisperMLX)
        case "realtime", "realtime_native", "native":
            return .setCallMode(.realtimeNative)
        case "pipeline", "stt_model_tts", "stt-tts":
            return .setCallMode(.sttModelTTS)
        default:
            return .help
        }
    }

    private static func parseSkillsSubcommand(_ rawArgument: String) -> SkillsSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list }

        let (sub, rest) = splitFirstToken(trimmed)
        switch sub.lowercased() {
        case "list", "ls":
            return .list
        case "catalog", "store", "presets", "browse":
            return .catalog
        case "install", "add", "get":
            return .install(target: rest)
        case "enable", "on":
            return .enable(id: rest.lowercased())
        case "disable", "off":
            return .disable(id: rest.lowercased())
        case "info", "show", "view":
            return .info(id: rest.lowercased())
        case "new", "create":
            return .create(rawSpec: rest)
        case "delete", "remove", "rm", "uninstall":
            return .delete(id: rest.lowercased())
        default:
            // If the user wrote `/skills daily-briefing`, show info for that skill
            return .info(id: sub.lowercased())
        }
    }

    private static func parseUsersSubcommand(_ rawArgument: String) -> UsersSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list }

        let (sub, rest) = splitFirstToken(trimmed)
        let (target, afterTarget) = splitFirstToken(rest)
        switch sub.lowercased() {
        case "list", "ls":
            return .list
        case "info", "show":
            return target.isEmpty ? .list : .info(identifier: target)
        case "approve", "allow":
            guard !target.isEmpty else { return .list }
            let tokens = afterTarget.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() }
            var tier: GuestTrustTier = .basic
            var mode: GuestReplyMode = .assistant
            for token in tokens {
                if token == "trusted" || token == "close" || token == "partner" {
                    tier = .trusted
                } else if token == "basic" {
                    tier = .basic
                } else if token == "owner" || token == "on_behalf" || token == "on_behalf_of_owner" || token == "behalf" {
                    mode = .onBehalfOfOwner
                } else if token == "assistant" {
                    mode = .assistant
                }
            }
            return .approve(identifier: target, tier: tier, replyMode: mode)
        case "deny", "reject":
            return target.isEmpty ? .list : .deny(identifier: target)
        case "revoke", "remove", "kick":
            return target.isEmpty ? .list : .revoke(identifier: target)
        case "block", "ban":
            return target.isEmpty ? .list : .block(identifier: target)
        case "unblock", "unban":
            return target.isEmpty ? .list : .unblock(identifier: target)
        case "tier":
            guard !target.isEmpty else { return .list }
            let tierTok = afterTarget.lowercased()
            let tier: GuestTrustTier = (tierTok == "trusted" || tierTok == "close" || tierTok == "partner") ? .trusted : .basic
            return .tier(identifier: target, tier: tier)
        case "mode":
            guard !target.isEmpty else { return .list }
            let modeTok = afterTarget.lowercased()
            let mode: GuestReplyMode = (modeTok == "owner" || modeTok == "on_behalf" || modeTok == "on_behalf_of_owner" || modeTok == "behalf") ? .onBehalfOfOwner : .assistant
            return .mode(identifier: target, replyMode: mode)
        case "limit", "budget":
            guard !target.isEmpty else { return .list }
            let parts = afterTarget.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let usdRaw = (parts.first ?? "").replacingOccurrences(of: "$", with: "")
            let usd = Double(usdRaw) ?? 0.10
            let msgs = parts.count > 1 ? Int(parts[1]) : nil
            return .limit(identifier: target, dailyBudgetUSD: max(0.0, usd), dailyMaxMessages: msgs)
        case "note", "persona":
            return target.isEmpty ? .list : .note(identifier: target, note: afterTarget)
        case "send", "msg", "message":
            return (target.isEmpty || afterTarget.isEmpty) ? .list : .send(identifier: target, text: afterTarget)
        case "reset":
            return target.isEmpty ? .list : .reset(identifier: target)
        default:
            return .info(identifier: sub)
        }
    }

    private static func parseLoopsSubcommand(_ rawArgument: String) -> LoopsSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list }
        let (sub, rest) = splitFirstToken(trimmed)
        switch sub.lowercased() {
        case "list", "ls":
            return .list
        case "pause", "disable", "stop":
            return rest.isEmpty ? .list : .pause(id: rest)
        case "resume", "enable", "start":
            return rest.isEmpty ? .list : .resume(id: rest)
        case "delete", "rm", "remove":
            return rest.isEmpty ? .list : .delete(id: rest)
        case "run", "trigger", "now":
            return rest.isEmpty ? .list : .run(id: rest)
        case "stopall", "pauseall", "kill", "disableall":
            return .pauseAll
        case "clear", "prune":
            return .clear
        default:
            return .list
        }
    }

    private static func parseWebWatchSubcommand(_ rawArgument: String) -> WebWatchSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list }
        let (sub, rest) = splitFirstToken(trimmed)
        switch sub.lowercased() {
        case "list", "ls", "status":
            return .list
        case "add", "create", "new", "watch":
            let (url, keyword) = splitFirstToken(rest)
            guard !url.isEmpty else { return .list }
            return .add(url: url, keyword: keyword.isEmpty ? nil : keyword)
        case "check", "run", "now", "test":
            return rest.isEmpty ? .list : .check(id: rest)
        case "pause", "disable", "stop":
            return rest.isEmpty ? .list : .pause(id: rest)
        case "resume", "enable", "start":
            return rest.isEmpty ? .list : .resume(id: rest)
        case "delete", "rm", "remove":
            return rest.isEmpty ? .list : .delete(id: rest)
        default:
            // Shorthand: `/watch https://example.com [keyword]`
            if sub.lowercased().hasPrefix("http://") || sub.lowercased().hasPrefix("https://") || sub.contains(".") {
                return .add(url: sub, keyword: rest.isEmpty ? nil : rest)
            }
            return .list
        }
    }

    private static func parseSubagentsSubcommand(_ rawArgument: String) -> SubagentsSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list }
        let (sub, rest) = splitFirstToken(trimmed)
        switch sub.lowercased() {
        case "list", "ls", "status":
            return .list
        case "cancel", "stop", "kill":
            return rest.isEmpty ? .list : .cancel(id: rest)
        case "cancelall", "stopall", "killall":
            return .cancelAll
        default:
            return .list
        }
    }

    private static func parseTasksSubcommand(_ rawArgument: String) -> TasksSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .list(includeCompleted: false) }
        let (sub, rest) = splitFirstToken(trimmed)
        switch sub.lowercased() {
        case "list", "ls", "open", "active":
            return .list(includeCompleted: false)
        case "all", "history":
            return .list(includeCompleted: true)
        case "add", "new", "create":
            return rest.isEmpty ? .list(includeCompleted: false) : .add(title: rest)
        case "done", "complete", "finish":
            return rest.isEmpty ? .list(includeCompleted: false) : .done(id: rest)
        case "cancel":
            return rest.isEmpty ? .list(includeCompleted: false) : .cancel(id: rest)
        case "delete", "rm", "remove":
            return rest.isEmpty ? .list(includeCompleted: false) : .delete(id: rest)
        default:
            // Shorthand: `/tasks Follow up with Alice` creates a task directly
            return .add(title: trimmed)
        }
    }

    private static func splitFirstToken(_ text: String) -> (first: String, rest: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let spaceIdx = trimmed.firstIndex(where: { $0.isWhitespace }) else {
            return (trimmed, "")
        }
        let first = String(trimmed[..<spaceIdx])
        let rest = String(trimmed[spaceIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (first, rest)
    }

    // MARK: - Formatting Helpers

    public static func renderHelpText(availableSkills: [AgentSkill], activeSkillIDs: [String]) -> String {
        var lines: [String] = [
            "OpenBot Commands:",
            "",
            "Conversation:",
            "• /new — start a new conversation (reset context and active skills)",
            "• /clear — clear message history",
            "• /compact — compress chat history into a concise summary",
            "• /cancel — cancel a pending Mac command",
            "",
            "Skills:",
            "• /skills — list installed skills",
            "• /skills catalog — browse the built-in skill catalog",
            "• /skills install <preset or URL/Git> — install a skill",
            "• /skills new <id> | <name> | <description> — create a skill",
            "• /skills enable|disable|info|delete <id> — manage a skill",
            "• /use <id> [prompt] — activate a skill in chat (`/use off` to clear)",
            "",
            "Memory & System:",
            "• /memory [query] — overview or search in Obsidian Vault",
            "• /remember <text> — quickly save a note to memory",
            "• /profile [show|refresh] — view or refresh your dialectical USER.md profile",
            "• /tasks [list|all|add <title>|done <id>|cancel <id>] — manage active tasks & promises in Task Ledger",
            "• /history <query> — full-text search across past sessions (SQLite FTS5, alias `/search`)",
            "• /mail [query] — recent or searched emails (Apple Mail + Gmail)",
            "• /calendar [days] — upcoming events (Apple Calendar + Google Calendar)",
            "• /notes [query] — list or search Apple Notes",
            "• /youtube [comments|transcript|channel|audio|save] <url|@handle> — YouTube analysis & export (`/yt`)",
            "• /tiktok [comments|transcript|channel|audio|save] <url|@handle> — TikTok analysis, STT & export (`/tt`)",
            "• /instagram [comments|transcript|channel|audio|save] <url|@handle> — Instagram Reels & posts analysis (`/ig`, `/reels`)",
            "• /twitter [comments|transcript|channel|audio|save] <url|@handle> — X (Twitter) post, article & video analysis (`/x`)",
            "• /threads [comments|transcript|channel|audio|save] <url|@handle> — Threads post & replies analysis (`/th`)",
            "• /status — OpenBot status (AI, VM, STT, memory, skills)",
            "• /usage — Prompt Cache hit rate, TTL, cached tokens, and tool-result pruning stats",
            "• /model [id] — show or switch the AI model",
            "• /vm [status|start|pause|resume|stop] — control the Linux VM",
            "• /call [purpose] — call you via Telegram voice",
            "• /loops [list|pause|resume|delete|run|clear] — manage proactive loops, timers & webhooks",
            "• /agents [list|cancel <id>|cancelall] — manage background subagents",
            "• /users [approve|revoke|deny|block|tier|limit|note|reset] — manage external users & access"
        ]

        let enabledSkills = availableSkills.filter(\.isEnabled)
        if !enabledSkills.isEmpty {
            lines.append("")
            lines.append("Quick-invoke installed skills:")
            for skill in enabledSkills.prefix(10) {
                let mark = activeSkillIDs.contains(skill.id) || skill.alwaysActive ? " [active]" : ""
                lines.append("• /\(skill.id)\(mark) — \(skill.name)")
            }
        }

        return lines.joined(separator: "\n")
    }

    private static func parseSocialMediaSubcommand(_ rawArgument: String) -> SocialMediaSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .help }

        let (first, rest) = splitFirstToken(trimmed)
        let sub = first.lowercased()
        let target = rest.trimmingCharacters(in: .whitespacesAndNewlines)

        switch sub {
        case "help", "h", "?":
            return .help
        case "comments", "comment":
            return target.isEmpty ? .help : .comments(url: target)
        case "transcript", "transcribe", "stt", "captions":
            return target.isEmpty ? .help : .transcript(url: target)
        case "channel", "profile", "creator":
            return target.isEmpty ? .help : .channel(target: target)
        case "audio", "export_audio", "mp3", "m4a":
            return target.isEmpty ? .help : .audio(url: target)
        case "save", "download", "video", "dl":
            return target.isEmpty ? .help : .save(url: target)
        case "analyze", "info", "full":
            return target.isEmpty ? .help : .analyze(url: target)
        default:
            // Direct URL or @handle shorthand: `/yt https://...` or `/tt @creator`
            if trimmed.hasPrefix("@") {
                return .channel(target: trimmed)
            }
            return .analyze(url: trimmed)
        }
    }

    private static func parseReasoningSubcommand(_ rawArgument: String) -> ReasoningSubcommand {
        let trimmed = rawArgument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .status }

        let (first, rest) = splitFirstToken(trimmed)
        let sub = first.lowercased()
        let arg = rest.trimmingCharacters(in: .whitespacesAndNewlines)

        switch sub {
        case "status", "show", "info":
            return .status
        case "help", "h", "?":
            return .help
        case "goal", "mode", "optimize", "target":
            if let goal = ReasoningOptimizationGoal.parse(arg) {
                return .setGoal(goal)
            }
            return .help
        case "allow_off", "allowoff", "no_reasoning", "noreasoning":
            let lowerArg = arg.lowercased()
            if ["on", "true", "yes", "1", "enable", "enabled"].contains(lowerArg) {
                return .setAllowNoReasoning(true)
            } else if ["off", "false", "no", "0", "disable", "disabled"].contains(lowerArg) {
                return .setAllowNoReasoning(false)
            }
            return .help
        default:
            if let level = ModelReasoningLevel.parse(trimmed) {
                return .setLevel(level)
            }
            if let goal = ReasoningOptimizationGoal.parse(trimmed) {
                return .setGoal(goal)
            }
            return .help
        }
    }
}
