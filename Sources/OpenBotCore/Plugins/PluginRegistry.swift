import Foundation

public enum ServerMirrorSupport: String, Codable, Sendable {
    case full = "Полностью на сервере"
    case partial = "Частично / адаптация"
    case localOnly = "Только локально (macOS)"
}

public enum PluginStatus: String, Codable, Sendable {
    case active = "Активен"
    case disabled = "Выключен"
    case planned = "Запланирован"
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
                name: "Долгосрочная память (Obsidian Vault)",
                summary: "Локальный Markdown-граф с [[wikilinks]], тегами и обратными ссылками для построения связной памяти агента.",
                iconName: "brain.head.profile",
                isCoreNonRemovable: false,
                status: config.memoryVaultPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.telegram.primary",
                name: "Контекст основного Telegram",
                summary: "Опциональный read-only доступ к вашему основному Telegram-аккаунту с белым/чёрным списком чатов.",
                iconName: "person.crop.circle.badge.checkmark",
                isCoreNonRemovable: false,
                status: config.primaryTelegramPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.sandbox.linux_vm",
                name: "Linux VM Песочница (Agent VM)",
                summary: "Изолированная Linux VM на Apple Virtualization.framework: VirtioFS /workspace, NAT-сеть, vsock-агент, Python/uv, Node.js, Git, Playwright и read-only доступ к Vault.",
                iconName: "desktopcomputer.and.macbook",
                isCoreNonRemovable: false,
                status: config.agentVMPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.voice.local_stt",
                name: "Локальные голосовые (Parakeet v3 / MLX)",
                summary: "100% локальная расшифровка голосовых сообщений пользователя (.ogg/.opus, .m4a, .wav) на Apple Silicon с автоустановкой NVIDIA Parakeet TDT 0.6B v3.",
                iconName: "waveform.badge.mic",
                isCoreNonRemovable: false,
                status: config.localVoiceSTTPlugin.enabled ? .active : .disabled,
                serverMirror: .partial
            ),
            OpenBotPluginDescriptor(
                id: "plugin.skills.agent",
                name: "Система скиллов (SKILL.md)",
                summary: "Установка, создание и запуск модульных инструкций агента из каталога, по URL/Git или прямо из Telegram-чата (`/skills`, `/use`, `/<skill-id>`).",
                iconName: "wand.and.stars",
                isCoreNonRemovable: false,
                status: config.skillsPlugin.enabled ? .active : .disabled,
                serverMirror: .full
            ),
            OpenBotPluginDescriptor(
                id: "plugin.server.companion",
                name: "Серверный компаньон 24/7",
                summary: "Опциональная синхронизация памяти и передача эстафеты серверному агенту, когда Mac выключен.",
                iconName: "cloud.fill",
                isCoreNonRemovable: false,
                status: .planned,
                serverMirror: .full
            )
        ]
    }
}
