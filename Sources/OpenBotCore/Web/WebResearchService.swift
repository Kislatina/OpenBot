import Foundation

public struct WebSearchHit: Equatable, Sendable {
    public let title: String
    public let url: String
    public let snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

/// Native, zero-API-key web search and clean page-text fetcher for autonomous preparation & research.
/// Blocks private/loopback hosts to prevent SSRF.
public final class WebResearchService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Search (`[[WEB_SEARCH]]`)

    public func search(query: String, limit: Int = 6) async -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "[WEB_SEARCH_ERROR] Query cannot be empty."
        }
        let cappedLimit = max(1, min(limit, 10))

        var components = URLComponents(string: "https://html.duckduckgo.com/html/")!
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else {
            return "[WEB_SEARCH_ERROR] Could not build search URL."
        }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "[WEB_SEARCH_ERROR] Search provider returned HTTP \(http.statusCode)."
            }
            let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let hits = Self.parseDuckDuckGoHTML(html, limit: cappedLimit)
            guard !hits.isEmpty else {
                return "[WEB_SEARCH_RESULTS query=\"\(trimmed)\" count=0]\nNo search results found."
            }
            let formatted = hits.enumerated().map { idx, hit in
                let snippetLine = hit.snippet.isEmpty ? "" : "\n  \(hit.snippet)"
                return "\(idx + 1). **\(hit.title)**\n  URL: \(hit.url)\(snippetLine)"
            }.joined(separator: "\n")
            return "[WEB_SEARCH_RESULTS query=\"\(trimmed)\" count=\(hits.count)]\n\(formatted)"
        } catch {
            return "[WEB_SEARCH_ERROR] \(error.localizedDescription)"
        }
    }

    // MARK: - Fetch Page (`[[WEB_FETCH]]`)

    public func fetchPage(urlString: String, maxCharacters: Int = 5000) async -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host?.lowercased(),
              !Self.isBlockedPrivateHost(host) else {
            return "[WEB_FETCH_ERROR] Only public http/https URLs are allowed."
        }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "[WEB_FETCH_ERROR] HTTP \(http.statusCode) for \(trimmed)."
            }
            let raw = String(data: data.prefix(400_000), encoding: .utf8) ?? String(decoding: data.prefix(400_000), as: UTF8.self)
            let plainText = Self.extractReadableText(fromHTML: raw)
            let clipped = String(plainText.prefix(max(500, min(maxCharacters, 12000))))
            return "[WEB_FETCH_RESULT url=\"\(trimmed)\"]\n\(clipped)"
        } catch {
            return "[WEB_FETCH_ERROR] \(error.localizedDescription)"
        }
    }

    // MARK: - Parsers & Guards

    public static func isBlockedPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h == "127.0.0.1" || h == "::1" || h == "0.0.0.0" || h.hasSuffix(".local") {
            return true
        }
        if h.hasPrefix("10.") || h.hasPrefix("192.168.") || h.hasPrefix("169.254.") {
            return true
        }
        if h.hasPrefix("172.") {
            let parts = h.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }

    public static func parseDuckDuckGoHTML(_ html: String, limit: Int = 6) -> [WebSearchHit] {
        guard let linkRegex = try? NSRegularExpression(
            pattern: #"<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let snippetRegex = try? NSRegularExpression(
            pattern: #"<(?:a|div|span)[^>]*class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)</(?:a|div|span)>"#,
            options: [.caseInsensitive]
        )

        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let linkMatches = linkRegex.matches(in: html, range: fullRange)
        let snippetMatches = snippetRegex?.matches(in: html, range: fullRange) ?? []

        var hits: [WebSearchHit] = []
        for (index, match) in linkMatches.enumerated() {
            if hits.count >= limit { break }
            guard match.numberOfRanges >= 3 else { continue }
            let rawHref = decodeHTMLEntities(ns.substring(with: match.range(at: 1)))
            let rawTitle = extractReadableText(fromHTML: ns.substring(with: match.range(at: 2)))
            let resolvedURL = unwrapDuckDuckGoRedirect(rawHref)
            guard !rawTitle.isEmpty, !resolvedURL.isEmpty else { continue }

            let snippet: String
            if index < snippetMatches.count, snippetMatches[index].numberOfRanges >= 2 {
                snippet = extractReadableText(fromHTML: ns.substring(with: snippetMatches[index].range(at: 1)))
            } else {
                snippet = ""
            }
            hits.append(WebSearchHit(title: rawTitle, url: resolvedURL, snippet: String(snippet.prefix(260))))
        }
        return hits
    }

    public static func unwrapDuckDuckGoRedirect(_ href: String) -> String {
        let normalized = href.hasPrefix("//") ? "https:" + href : href
        if let components = URLComponents(string: normalized),
           let uddg = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
           !uddg.isEmpty {
            return uddg
        }
        return normalized
    }

    public static func extractReadableText(fromHTML html: String) -> String {
        var text = html
        let stripBlockPatterns = [
            #"<script\b[^>]*>[\s\S]*?</script>"#,
            #"<style\b[^>]*>[\s\S]*?</style>"#,
            #"<noscript\b[^>]*>[\s\S]*?</noscript>"#
        ]
        for pattern in stripBlockPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            }
        }
        if let tagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#) {
            text = tagRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        text = decodeHTMLEntities(text)
        if let wsRegex = try? NSRegularExpression(pattern: #"\s+"#) {
            text = wsRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func decodeHTMLEntities(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
