import Foundation

/// Local Chief tool. No generic command, target, or script argument.
public enum AppleMusic: Equatable, Sendable {
    case status, pause, resume, next, previous
    case search(String), playTrack(String), playPlaylist(String)

    public static let skillID = "system-apple-music"

    private static let phrases: [(AppleMusic, [String])] = [
        (.pause, ["pause", "pause music", "пауза", "поставь на паузу", "поставь музыку на паузу"]),
        (.resume, ["resume", "resume music", "продолжи музыку", "продолжи воспроизведение"]),
        (.next, ["next track", "next song", "следующий трек", "следующая песня"]),
        (.previous, ["previous track", "previous song", "предыдущий трек", "предыдущая песня"]),
        (.status, ["status", "what's playing", "what’s playing", "what is playing", "now playing", "что играет", "что сейчас играет"])
    ]
    private static let prefixes = ["search library ", "find track ", "найди трек ", "найди в медиатеке ",
                                   "play track ", "включи трек ", "поставь трек ",
                                   "play playlist ", "включи плейлист ", "поставь плейлист "]

    static let triggers = ["apple music"] + phrases.flatMap { $0.1 } + prefixes.map { String($0.dropLast()) }

    public enum Selection: Equatable, Sendable {
        case call(AppleMusic)
        case unsupported
    }

    /// Match whole owner utterances only. Never scan messages, quotes or tool output for commands.
    public static func select(_ text: String) -> Selection? {
        guard let skill = SystemSkillsCatalog.skill(withID: skillID), skill.isEnabled,
              !text.contains(where: { $0.isNewline }) else { return nil }
        var body = text.trimmingCharacters(in: .whitespaces)
        let explicit = body.lowercased().hasPrefix("apple music ") || body.lowercased().hasPrefix("apple music:")
        if explicit {
            body = String(body.dropFirst("apple music".count)).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        }
        let lower = body.lowercased()
        let key = lower.trimmingCharacters(in: CharacterSet(charactersIn: "?.!"))
        if explicit && key == "продолжи" { return .call(.resume) }
        if (explicit || key != "status"), skill.triggers.contains(key),
           let match = phrases.first(where: { $0.1.contains(key) }) {
            return .call(match.0)
        }
        for prefix in prefixes where lower.hasPrefix(prefix) && skill.triggers.contains(String(prefix.dropLast())) {
            let name = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "«»\""))
            guard !name.isEmpty, name.utf8.count <= 512, !name.contains("\0") else { return .unsupported }
            if prefix.contains("playlist") || prefix.contains("плейлист") { return .call(.playPlaylist(name)) }
            if prefix.hasPrefix("find") || prefix.hasPrefix("search") || prefix.hasPrefix("найди") { return .call(.search(name)) }
            return .call(.playTrack(name))
        }
        return explicit ? .unsupported : nil
    }
}
