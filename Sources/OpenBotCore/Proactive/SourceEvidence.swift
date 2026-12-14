import Foundation

public enum SourceEvidence {
    public static func links(_ text: String) -> [URL] {
        let matches = text.matches(of: #/https:\/\/[^\s<>"'\]\)]+/#)
        return matches.compactMap {
            let raw = String($0.output).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;"))
            guard let url = URL(string: raw), url.host != nil, url.user == nil, url.password == nil else { return nil }
            return url
        }
    }

    public static func outage(_ body: String) -> Bool {
        let lower = body.lowercased()
        return ["недоступ", "не открыва", "не работа", "упал", "лежит", " is down", " went down", "site down", "offline",
                "unreachable", "outage", "unavailable", "не працює", "недоступний"].contains(where: lower.contains)
            && (["сайт", "портфолио", "портал", "site", "portfolio", "portal", "domain", "web page"]
                .contains(where: lower.contains) || lower.contains("http") || lower.range(of: #"[a-z0-9-]+\.[a-z]{2,}\b"#, options: .regularExpression) != nil)
    }

    /// Only a URL in the report or an explicit same-thread site binding is evidence.
    public static func reportedSite(_ event: NormalizedTriggerEvent, context: [PrimaryTelegramMessageItem]) -> URL? {
        guard event.source == .telegramNewMessage, outage(event.body) else { return nil }
        var urls = Set(links(event.body))
        if urls.isEmpty, let id = event.messageID {
            for message in context where message.chatID == event.channelID && message.messageID < id {
                let text = message.text.lowercased()
                if ["сайт университета", "university website", "сайт:", "website:", "official site"].contains(where: text.contains) {
                    urls.formUnion(links(message.text))
                }
            }
        }
        return urls.count == 1 ? urls.first : nil
    }
}
