import Foundation

public enum ServerMirrorSupport: String, Codable, Sendable {
    case full = "Full server support"
    case partial = "Partial / adapted"
    case localOnly = "Local only (macOS)"
}

public enum PluginStatus: String, Codable, Sendable {
    case active = "Active"
    case disabled = "Disabled"
    case planned = "Planned"
}

public struct OpenBotPluginDescriptor: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let summary: String
    public let iconName: String
    public let isCoreNonRemovable: Bool
    public let status: PluginStatus
    public let serverMirror: ServerMirrorSupport

    public init(
        id: String,
        name: String,
        summary: String,
        iconName: String,
        isCoreNonRemovable: Bool,
        status: PluginStatus,
        serverMirror: ServerMirrorSupport
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.iconName = iconName
        self.isCoreNonRemovable = isCoreNonRemovable
        self.status = status
        self.serverMirror = serverMirror
    }
}

public enum PluginRegistry {
    public static func catalog(for config: AppConfig) -> [OpenBotPluginDescriptor] {
        [
            OpenBotPluginDescriptor(
                id: "plugin.memory.obsidian",
                name: "Long-Term Memory (Obsidian Vault)",
                summary: "Local Markdown graph with [[wikilinks]], tags, and backlinks for building connected agent memory.",
                iconName: "brain.head.profile",
                isCoreNonRemovable: false,
                status: config.memoryVaultPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.telegram.primary",
                name: "Primary Telegram Context",
                summary: "Optional read-only access to your primary Telegram account with chat allowlists and blocklists.",
                iconName: "person.crop.circle.badge.checkmark",
                isCoreNonRemovable: false,
                status: config.primaryTelegramPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.sandbox.linux_vm",
                name: "Linux VM Sandbox (Agent VM)",
                summary: "Isolated Linux VM powered by Apple Virtualization.framework: VirtioFS /workspace, NAT networking, vsock agent, Python/uv, Node.js, Git, Playwright, and read-only Vault access.",
                iconName: "desktopcomputer.and.macbook",
                isCoreNonRemovable: false,
                status: config.agentVMPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.voice.local_stt",
                name: "Local Voice STT (Parakeet v3 / MLX)",
                summary: "100% local transcription of user voice messages (.ogg/.opus, .m4a, .wav) on Apple Silicon with automatic NVIDIA Parakeet TDT 0.6B v3 setup.",
                iconName: "waveform.badge.mic",
                isCoreNonRemovable: false,
                status: config.localVoiceSTTPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.skills.agent",
                name: "Skills System (SKILL.md)",
                summary: "Install, create, and run modular agent instructions from the catalog, via URL/Git, or directly from Telegram chat (`/skills`, `/use`, `/<skill-id>`).",
                iconName: "wand.and.stars",
                isCoreNonRemovable: false,
                status: config.skillsPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.connectors.personal",
                name: "Mail, Calendar & Notes",
                summary: "Connect Apple Mail, Apple Calendar (EventKit), Apple Notes, Gmail, and Google Calendar with read-only safety defaults and Keychain OAuth tokens.",
                iconName: "tray.full",
                isCoreNonRemovable: false,
                status: config.personalConnectorsPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.media.youtube",
                name: "YouTube Media Intelligence",
                summary: "Inspect YouTube videos, descriptions, chapters, comments, and channels; extract captions or transcribe exported audio via Local STT; save videos and audio on demand.",
                iconName: "play.rectangle.fill",
                isCoreNonRemovable: false,
                status: config.youtubePlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.media.tiktok",
                name: "TikTok Media Intelligence",
                summary: "Analyze TikTok videos, creator profiles, captions, and comments; export audio for local STT speech-to-text context; save videos when needed.",
                iconName: "music.note.tv",
                isCoreNonRemovable: false,
                status: config.tiktokPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.media.instagram",
                name: "Instagram Reels Intelligence",
                summary: "Understand Instagram Reels and posts: captions, creator profiles, comments, automatic local STT speech-to-text transcription, and media export.",
                iconName: "film.stack",
                isCoreNonRemovable: false,
                status: config.instagramPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.media.twitter",
                name: "X (Twitter) Post Intelligence",
                summary: "Read X / Twitter posts, articles, quoted tweets, media alt text, polls, and metrics; transcribe video tweets via Local STT and export video/audio.",
                iconName: "text.bubble.fill",
                isCoreNonRemovable: false,
                status: config.twitterPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.media.threads",
                name: "Threads Post Intelligence",
                summary: "Understand Meta Threads posts, thread replies, quoted posts, and attached media; transcribe video threads via Local STT.",
                iconName: "at.circle.fill",
                isCoreNonRemovable: false,
                status: config.threadsPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.documents.office",
                name: "PDF & Word Office Suite",
                summary: "Read, search, create, edit, merge, split, rotate, render, and convert PDF, Word (.docx/.doc/.rtf), and Office (.xlsx/.pptx) documents natively on macOS with an optional Python Office runtime.",
                iconName: "doc.richtext",
                isCoreNonRemovable: false,
                status: config.documentOfficePlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.server.companion",
                name: "24/7 Server Companion",
                summary: "Optional memory sync and handoff to a server-side agent while your Mac is powered off.",
                iconName: "cloud.fill",
                isCoreNonRemovable: false,
                status: .planned,
                serverMirror: .full
            )
        ]
    }
}
