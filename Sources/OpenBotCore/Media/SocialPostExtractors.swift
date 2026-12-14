import Foundation

/// Native HTTP + structured JSON/HTML extractors for X (Twitter), Threads, and Instagram photo/fallback posts.
///
/// Unlike `yt-dlp` (which only succeeds on video posts), these extractors understand text posts,
/// multi-post threads, quoted posts, X Articles, polls, image alt-text, and embedded video URLs.
public enum SocialPostExtractors {
    private static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let previewCrawlerUserAgent =
        "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"

    // MARK: - Twitter / X

    public struct TweetURLParts: Equatable, Sendable {
        public let username: String?
        public let tweetID: String

        public var canonicalURL: String {
            if let username, !username.isEmpty, username.lowercased() != "i" {
                return "https://x.com/\(username)/status/\(tweetID)"
            }
            return "https://x.com/i/status/\(tweetID)"
        }
    }

    /// Extracts username (when present) and numeric tweet ID from any X / Twitter / FxTwitter / VxTwitter URL.
    public static func extractTweetURLParts(from rawURL: String) -> TweetURLParts? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"),
              let host = url.host?.lowercased() else {
            return nil
        }

        let validHosts = ["x.com", "www.x.com", "mobile.x.com",
                          "twitter.com", "www.twitter.com", "mobile.twitter.com",
                          "fxtwitter.com", "www.fxtwitter.com",
                          "vxtwitter.com", "www.vxtwitter.com",
                          "fixupx.com", "www.fixupx.com"]
        guard validHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else {
            return nil
        }

        let comps = url.pathComponents.filter { $0 != "/" }
        // Patterns:
        // /<user>/status/<id>
        // /<user>/statuses/<id>
        // /i/web/status/<id>
        // /i/status/<id>
        for idx in comps.indices {
            let segment = comps[idx].lowercased()
            if (segment == "status" || segment == "statuses"), idx + 1 < comps.count {
                let idCandidate = comps[idx + 1].components(separatedBy: CharacterSet.decimalDigits.inverted).first ?? ""
                guard !idCandidate.isEmpty else { continue }
                let user: String?
                if idx >= 1 {
                    let prev = comps[idx - 1]
                    if prev.lowercased() == "web" || prev.lowercased() == "i" {
                        user = nil
                    } else {
                        user = prev.replacingOccurrences(of: "@", with: "")
                    }
                } else {
                    user = nil
                }
                return TweetURLParts(username: user, tweetID: idCandidate)
            }
        }
        return nil
    }

    /// Fetches a Twitter / X post using a 3-tier fallback chain:
    /// 1. FxTwitter JSON API (richest: text, X Articles, quoted tweets, media alt text, polls, metrics)
    /// 2. Official X Syndication embed JSON API
    /// 3. Official X oEmbed API
    public static func fetchTwitterPost(url rawURL: String) async throws -> MediaVideoContext {
        guard let parts = extractTweetURLParts(from: rawURL) else {
            throw SocialMediaPluginError.unsupportedURL(rawURL)
        }

        var errors: [String] = []

        // Tier 1: FxTwitter public JSON API
        let fxEndpoint: String
        if let username = parts.username {
            fxEndpoint = "https://api.fxtwitter.com/\(username)/status/\(parts.tweetID)"
        } else {
            fxEndpoint = "https://api.fxtwitter.com/status/\(parts.tweetID)"
        }
        if let fxURL = URL(string: fxEndpoint) {
            do {
                let data = try await httpGet(url: fxURL, accept: "application/json")
                return try parseFxTwitterJSON(data, fallbackURL: parts.canonicalURL)
            } catch {
                errors.append("FxTwitter API: \(error.localizedDescription)")
            }
        }

        // Tier 2: Official X Syndication API
        if let syndicationURL = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(parts.tweetID)&token=a") {
            do {
                let data = try await httpGet(url: syndicationURL, accept: "application/json")
                return try parseTwitterSyndicationJSON(data, fallbackURL: parts.canonicalURL)
            } catch {
                errors.append("Syndication API: \(error.localizedDescription)")
            }
        }

        // Tier 3: Official X oEmbed API
        let encoded = parts.canonicalURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? parts.canonicalURL
        if let oembedURL = URL(string: "https://publish.twitter.com/oembed?url=\(encoded)&omit_script=true") {
            do {
                let data = try await httpGet(url: oembedURL, accept: "application/json")
                return try parseTwitterOEmbedJSON(data, fallbackURL: parts.canonicalURL)
            } catch {
                errors.append("oEmbed API: \(error.localizedDescription)")
            }
        }

        throw SocialMediaPluginError.processFailed(
            exitCode: 1,
            output: "Unable to fetch X/Twitter post (\(errors.joined(separator: "; ")))."
        )
    }

    public static func parseFxTwitterJSON(_ data: Data, fallbackURL: String) throws -> MediaVideoContext {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tweet = root["tweet"] as? [String: Any] else {
            throw SocialMediaPluginError.invalidJSONOutput("Missing 'tweet' object in FxTwitter response.")
        }

        let id = stringValue(tweet["id"]) ?? UUID().uuidString
        let url = stringValue(tweet["url"]) ?? fallbackURL
        let rawText = stringValue(tweet["text"]) ?? ""
        let lang = stringValue(tweet["lang"])
        let createdDate = formatUnixOrISODate(
            timestamp: intValue(tweet["created_timestamp"]),
            isoOrRaw: stringValue(tweet["created_at"])
        )

        // Author
        var channel: MediaChannelInfo?
        if let author = tweet["author"] as? [String: Any] {
            let name = stringValue(author["name"]) ?? stringValue(author["screen_name"]) ?? "X User"
            let screenName = stringValue(author["screen_name"]).map { $0.hasPrefix("@") ? $0 : "@\($0)" }
            channel = MediaChannelInfo(
                platform: .twitter,
                id: stringValue(author["id"]),
                name: name,
                handle: screenName,
                url: stringValue(author["url"]) ?? screenName.map { "https://x.com/\($0.dropFirst())" },
                description: stringValue(author["description"]),
                followerCount: intValue(author["followers"])
            )
        }

        // X Article (long-form post)
        var postKind: MediaPostKind = .post
        var title: String
        var description = rawText
        if let article = tweet["article"] as? [String: Any] {
            postKind = .article
            let articleTitle = stringValue(article["title"]) ?? "X Article"
            title = articleTitle
            var articleParts: [String] = []
            if !rawText.isEmpty { articleParts.append(rawText) }
            if let content = article["content"] as? [String: Any],
               let blocks = content["blocks"] as? [[String: Any]] {
                let blockTexts = blocks.compactMap { stringValue($0["text"]) }
                if !blockTexts.isEmpty {
                    articleParts.append(blockTexts.joined(separator: "\n\n"))
                }
            } else if let preview = stringValue(article["preview_text"]) {
                articleParts.append(preview)
            }
            description = articleParts.joined(separator: "\n\n")
        } else {
            let authorLabel = channel?.handle ?? channel?.name ?? "X"
            title = makePostTitle(prefix: "Post by \(authorLabel)", body: rawText)
        }

        // Quoted tweet
        var quotedPost: QuotedMediaPost?
        if let quote = tweet["quote"] as? [String: Any],
           let qText = stringValue(quote["text"]) {
            let qAuthorObj = quote["author"] as? [String: Any]
            let qName = stringValue(qAuthorObj?["name"]) ?? stringValue(qAuthorObj?["screen_name"]) ?? "X User"
            let qHandle = stringValue(qAuthorObj?["screen_name"]).map { $0.hasPrefix("@") ? $0 : "@\($0)" }
            quotedPost = QuotedMediaPost(
                author: qName,
                authorHandle: qHandle,
                text: qText,
                url: stringValue(quote["url"])
            )
        }

        // Media attachments (photos, videos, polls)
        var attachments: [MediaAttachmentSummary] = []
        var firstVideoDuration: Double?
        if let media = tweet["media"] as? [String: Any] {
            if let photos = media["photos"] as? [[String: Any]] {
                for photo in photos {
                    attachments.append(MediaAttachmentSummary(
                        kind: "photo",
                        description: stringValue(photo["altText"]),
                        url: stringValue(photo["url"])
                    ))
                }
            }
            if let videos = media["videos"] as? [[String: Any]] {
                for video in videos {
                    let dur = doubleValue(video["duration"])
                    if firstVideoDuration == nil { firstVideoDuration = dur }
                    let kind = stringValue(video["type"]) == "gif" ? "gif" : "video"
                    attachments.append(MediaAttachmentSummary(
                        kind: kind,
                        description: stringValue(video["altText"]),
                        url: stringValue(video["url"]),
                        durationSeconds: dur
                    ))
                }
            }
        }

        if let poll = tweet["poll"] as? [String: Any],
           let choices = poll["choices"] as? [[String: Any]] {
            let renderedChoices = choices.compactMap { ch -> String? in
                guard let label = stringValue(ch["label"]) else { return nil }
                if let pct = doubleValue(ch["percentage"]) {
                    return "\(label) (\(Int(pct.rounded()))%)"
                }
                if let count = intValue(ch["count"]) {
                    return "\(label) (\(count))"
                }
                return label
            }
            if !renderedChoices.isEmpty {
                let totalVotes = intValue(poll["total_votes"]).map { " — \($0) votes" } ?? ""
                attachments.append(MediaAttachmentSummary(
                    kind: "poll",
                    description: renderedChoices.joined(separator: " | ") + totalVotes
                ))
            }
        }

        return MediaVideoContext(
            id: id,
            platform: .twitter,
            postKind: postKind,
            url: url,
            title: title,
            description: description,
            uploadDate: createdDate,
            durationSeconds: firstVideoDuration,
            viewCount: intValue(tweet["views"]),
            likeCount: intValue(tweet["likes"]),
            commentCount: intValue(tweet["replies"]),
            repostCount: intValue(tweet["retweets"]),
            bookmarkCount: intValue(tweet["bookmarks"]),
            language: lang,
            channel: channel,
            quotedPost: quotedPost,
            mediaAttachments: attachments
        )
    }

    public static func parseTwitterSyndicationJSON(_ data: Data, fallbackURL: String) throws -> MediaVideoContext {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SocialMediaPluginError.invalidJSONOutput("Syndication JSON is not an object.")
        }

        let text = stringValue(root["text"]) ?? ""
        guard !text.isEmpty || root["user"] != nil else {
            throw SocialMediaPluginError.invalidJSONOutput("Empty Twitter Syndication response.")
        }

        let id = stringValue(root["id_str"]) ?? UUID().uuidString
        let lang = stringValue(root["lang"])
        let createdDate = formatUnixOrISODate(timestamp: nil, isoOrRaw: stringValue(root["created_at"]))

        var channel: MediaChannelInfo?
        if let user = root["user"] as? [String: Any] {
            let name = stringValue(user["name"]) ?? stringValue(user["screen_name"]) ?? "X User"
            let screenName = stringValue(user["screen_name"]).map { $0.hasPrefix("@") ? $0 : "@\($0)" }
            channel = MediaChannelInfo(
                platform: .twitter,
                id: stringValue(user["id_str"]),
                name: name,
                handle: screenName,
                url: screenName.map { "https://x.com/\($0.dropFirst())" },
                isVerified: (user["is_blue_verified"] as? Bool) ?? (user["verified"] as? Bool)
            )
        }

        var quotedPost: QuotedMediaPost?
        if let quote = root["quoted_tweet"] as? [String: Any],
           let qText = stringValue(quote["text"]) {
            let qUser = quote["user"] as? [String: Any]
            let qName = stringValue(qUser?["name"]) ?? stringValue(qUser?["screen_name"]) ?? "X User"
            let qHandle = stringValue(qUser?["screen_name"]).map { $0.hasPrefix("@") ? $0 : "@\($0)" }
            quotedPost = QuotedMediaPost(author: qName, authorHandle: qHandle, text: qText)
        }

        var attachments: [MediaAttachmentSummary] = []
        if let mediaDetails = root["mediaDetails"] as? [[String: Any]] {
            for item in mediaDetails {
                let mType = stringValue(item["type"]) ?? "photo"
                let kind = mType == "video" ? "video" : (mType == "animated_gif" ? "gif" : "photo")
                var mediaURL = stringValue(item["media_url_https"])
                if let videoInfo = item["video_info"] as? [String: Any],
                   let variants = videoInfo["variants"] as? [[String: Any]] {
                    let bestMP4 = variants
                        .filter { stringValue($0["content_type"]) == "video/mp4" }
                        .max { (intValue($0["bitrate"]) ?? 0) < (intValue($1["bitrate"]) ?? 0) }
                    if let mp4URL = stringValue(bestMP4?["url"]) {
                        mediaURL = mp4URL
                    }
                }
                attachments.append(MediaAttachmentSummary(
                    kind: kind,
                    description: stringValue(item["ext_alt_text"]),
                    url: mediaURL
                ))
            }
        }

        let authorLabel = channel?.handle ?? channel?.name ?? "X"
        return MediaVideoContext(
            id: id,
            platform: .twitter,
            postKind: .post,
            url: fallbackURL,
            title: makePostTitle(prefix: "Post by \(authorLabel)", body: text),
            description: text,
            uploadDate: createdDate,
            likeCount: intValue(root["favorite_count"]),
            commentCount: intValue(root["conversation_count"]),
            language: lang,
            channel: channel,
            quotedPost: quotedPost,
            mediaAttachments: attachments
        )
    }

    public static func parseTwitterOEmbedJSON(_ data: Data, fallbackURL: String) throws -> MediaVideoContext {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SocialMediaPluginError.invalidJSONOutput("oEmbed JSON is not an object.")
        }

        let authorName = stringValue(root["author_name"]) ?? "X User"
        let authorURL = stringValue(root["author_url"])
        let html = stringValue(root["html"]) ?? ""
        let extractedText = extractTextFromOEmbedHTML(html)

        let handle = authorURL.flatMap { URL(string: $0)?.lastPathComponent }.map { $0.hasPrefix("@") ? $0 : "@\($0)" }
        let channel = MediaChannelInfo(
            platform: .twitter,
            name: authorName,
            handle: handle,
            url: authorURL
        )

        return MediaVideoContext(
            id: extractTweetURLParts(from: fallbackURL)?.tweetID ?? UUID().uuidString,
            platform: .twitter,
            postKind: .post,
            url: stringValue(root["url"]) ?? fallbackURL,
            title: makePostTitle(prefix: "Post by \(handle ?? authorName)", body: extractedText),
            description: extractedText,
            channel: channel
        )
    }

    // MARK: - Threads (Meta)

    /// Fetches a Threads post (`threads.com` / `threads.net`, including `/share/...` links),
    /// resolving redirects and extracting embedded Relay `thread_items` JSON (main post + replies +
    /// quoted post + media), with OpenGraph crawler and oEmbed fallbacks.
    public static func fetchThreadsPost(
        url rawURL: String,
        includeReplies: Bool = true,
        maxReplies: Int = 20
    ) async throws -> MediaVideoContext {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let targetURL = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)") else {
            throw SocialMediaPluginError.unsupportedURL(rawURL)
        }

        var errors: [String] = []
        var resolvedURL = targetURL

        // Tier 1: Fetch SSR HTML with browser UA (resolves /share/... redirects & gets Relay JSON when present)
        do {
            let (data, finalURL) = try await httpGetWithFinalURL(
                url: targetURL,
                accept: "text/html,application/xhtml+xml",
                userAgent: browserUserAgent
            )
            resolvedURL = finalURL
            if let html = String(data: data, encoding: .utf8),
               let parsed = parseThreadsHTML(
                   html,
                   fallbackURL: resolvedURL.absoluteString,
                   includeReplies: includeReplies,
                   maxReplies: maxReplies
               ) {
                return parsed
            }
            errors.append("No post metadata found in Threads HTML")
        } catch {
            errors.append("Threads HTML fetch: \(error.localizedDescription)")
        }

        // Tier 1b: OpenGraph preview crawler UA (Threads serves full SSR og:title / og:description to link preview crawlers)
        do {
            let (data, finalURL) = try await httpGetWithFinalURL(
                url: resolvedURL,
                accept: "text/html,application/xhtml+xml",
                userAgent: previewCrawlerUserAgent
            )
            resolvedURL = finalURL
            if let html = String(data: data, encoding: .utf8),
               let parsed = parseThreadsHTML(
                   html,
                   fallbackURL: resolvedURL.absoluteString,
                   includeReplies: includeReplies,
                   maxReplies: maxReplies
               ) {
                return parsed
            }
            errors.append("No OpenGraph metadata found via preview crawler")
        } catch {
            errors.append("Threads crawler fetch: \(error.localizedDescription)")
        }

        // Tier 2: Threads oEmbed fallback on the resolved canonical URL
        let encoded = resolvedURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? resolvedURL.absoluteString
        for oembedHost in ["https://www.threads.com", "https://www.threads.net"] {
            if let oembedURL = URL(string: "\(oembedHost)/oembed?url=\(encoded)") {
                do {
                    let data = try await httpGet(url: oembedURL, accept: "application/json")
                    return try parseThreadsOEmbedJSON(data, fallbackURL: resolvedURL.absoluteString)
                } catch {
                    errors.append("Threads oEmbed (\(oembedHost)): \(error.localizedDescription)")
                }
            }
        }

        throw SocialMediaPluginError.processFailed(
            exitCode: 1,
            output: "Unable to extract Threads post (\(errors.joined(separator: "; ")))."
        )
    }

    /// Parses Threads SSR HTML: prefers embedded `<script type="application/json">` Relay `thread_items`,
    /// falling back to OpenGraph `<meta>` tags.
    public static func parseThreadsHTML(
        _ html: String,
        fallbackURL: String,
        includeReplies: Bool = true,
        maxReplies: Int = 20
    ) -> MediaVideoContext? {
        // 1. Try embedded JSON scripts containing `thread_items`
        if let fromRelay = parseThreadsEmbeddedJSON(
            from: html,
            fallbackURL: fallbackURL,
            includeReplies: includeReplies,
            maxReplies: maxReplies
        ) {
            return fromRelay
        }

        // 2. Fallback to OpenGraph meta tags
        let og = extractOpenGraphMeta(from: html)
        let ogTitle = og["og:title"]
        let ogDesc = og["og:description"] ?? og["description"]
        let ogImage = og["og:image"]
        let ogVideo = og["og:video"] ?? og["og:video:secure_url"]

        guard let desc = ogDesc, !desc.isEmpty else { return nil }

        let handleFromURL = extractThreadsHandle(from: fallbackURL)
            ?? extractThreadsHandle(from: og["og:url"] ?? "")
            ?? extractHandleFromTitle(ogTitle)
        let authorName = ogTitle
            .map { $0.replacingOccurrences(of: #" on Threads$"#, with: "", options: .regularExpression) }
            ?? handleFromURL
            ?? "Threads User"

        let channel = MediaChannelInfo(
            platform: .threads,
            name: authorName,
            handle: handleFromURL,
            url: handleFromURL.map { "https://www.threads.com/\($0)" }
        )

        var attachments: [MediaAttachmentSummary] = []
        if let videoURL = ogVideo {
            attachments.append(MediaAttachmentSummary(kind: "video", url: videoURL))
        } else if let imageURL = ogImage {
            attachments.append(MediaAttachmentSummary(kind: "photo", url: imageURL))
        }

        return MediaVideoContext(
            id: extractThreadsPostCode(from: fallbackURL) ?? UUID().uuidString,
            platform: .threads,
            postKind: .post,
            url: og["og:url"] ?? fallbackURL,
            title: makePostTitle(prefix: "Threads post by \(handleFromURL ?? authorName)", body: desc),
            description: desc,
            channel: channel,
            mediaAttachments: attachments
        )
    }

    public static func parseThreadsOEmbedJSON(_ data: Data, fallbackURL: String) throws -> MediaVideoContext {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SocialMediaPluginError.invalidJSONOutput("Threads oEmbed JSON is not an object.")
        }
        let authorName = stringValue(root["author_name"]) ?? "Threads User"
        let authorURL = stringValue(root["author_url"])
        let titleRaw = stringValue(root["title"])
        let html = stringValue(root["html"]) ?? ""
        let text = titleRaw ?? extractTextFromOEmbedHTML(html)
        let handle = extractThreadsHandle(from: authorURL ?? fallbackURL)

        let channel = MediaChannelInfo(
            platform: .threads,
            name: authorName,
            handle: handle,
            url: authorURL
        )

        return MediaVideoContext(
            id: extractThreadsPostCode(from: fallbackURL) ?? UUID().uuidString,
            platform: .threads,
            postKind: .post,
            url: fallbackURL,
            title: makePostTitle(prefix: "Threads post by \(handle ?? authorName)", body: text),
            description: text,
            channel: channel
        )
    }

    private static func parseThreadsEmbeddedJSON(
        from html: String,
        fallbackURL: String,
        includeReplies: Bool,
        maxReplies: Int
    ) -> MediaVideoContext? {
        let pattern = #"<script[^>]*type=["']application/json["'][^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return nil
        }

        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        let targetCode = extractThreadsPostCode(from: fallbackURL)

        var allThreadItemGroups: [[[String: Any]]] = []

        for match in matches {
            guard match.numberOfRanges >= 2 else { continue }
            let scriptBody = nsHTML.substring(with: match.range(at: 1))
            guard scriptBody.contains("thread_items") else { continue }
            guard let jsonData = scriptBody.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) else {
                continue
            }
            collectThreadItemArrays(in: obj, into: &allThreadItemGroups)
        }

        guard !allThreadItemGroups.isEmpty else { return nil }

        // Find the primary post (matching the URL's post code if available, otherwise the first item)
        var mainPostDict: [String: Any]?
        var replyPostDicts: [[String: Any]] = []

        for group in allThreadItemGroups {
            for item in group {
                guard let post = item["post"] as? [String: Any] else { continue }
                let code = stringValue(post["code"])
                if mainPostDict == nil && (targetCode == nil || code == targetCode) {
                    mainPostDict = post
                } else {
                    replyPostDicts.append(post)
                }
            }
        }

        // If targetCode wasn't matched directly, use the very first post
        if mainPostDict == nil {
            for group in allThreadItemGroups {
                if let firstPost = group.first?["post"] as? [String: Any] {
                    mainPostDict = firstPost
                    replyPostDicts = Array(group.dropFirst().compactMap { $0["post"] as? [String: Any] })
                    break
                }
            }
        }

        guard let post = mainPostDict else { return nil }

        let id = stringValue(post["code"]) ?? stringValue(post["pk"]) ?? UUID().uuidString
        let captionDict = post["caption"] as? [String: Any]
        let text = stringValue(captionDict?["text"]) ?? ""
        let user = post["user"] as? [String: Any]
        let username = stringValue(user?["username"])
        let handle = username.map { $0.hasPrefix("@") ? $0 : "@\($0)" }
        let fullName = stringValue(user?["full_name"]) ?? handle ?? "Threads User"
        let isVerified = user?["is_verified"] as? Bool
        let createdDate = formatUnixOrISODate(timestamp: intValue(post["taken_at"]), isoOrRaw: nil)

        let textAppInfo = post["text_post_app_info"] as? [String: Any]
        let likeCount = intValue(post["like_count"])
        let replyCount = intValue(textAppInfo?["direct_reply_count"])
        let repostCount = intValue(textAppInfo?["repost_count"])

        // Quoted post
        var quotedPost: QuotedMediaPost?
        if let shareInfo = textAppInfo?["share_info"] as? [String: Any],
           let qPost = shareInfo["quoted_post"] as? [String: Any] {
            let qCaption = (qPost["caption"] as? [String: Any]).flatMap { stringValue($0["text"]) }
            if let qText = qCaption {
                let qUser = qPost["user"] as? [String: Any]
                let qHandle = stringValue(qUser?["username"]).map { "@\($0)" }
                let qName = stringValue(qUser?["full_name"]) ?? qHandle ?? "Threads User"
                quotedPost = QuotedMediaPost(author: qName, authorHandle: qHandle, text: qText)
            }
        }

        // Media attachments (videos, images, carousels)
        var attachments: [MediaAttachmentSummary] = []
        extractInstagramMedia(from: post, into: &attachments)
        if let carousel = post["carousel_media"] as? [[String: Any]] {
            for item in carousel {
                extractInstagramMedia(from: item, into: &attachments)
            }
        }

        // Thread replies
        var comments: [MediaComment] = []
        if includeReplies {
            var seenIDs: Set<String> = [id]
            for reply in replyPostDicts {
                let rid = stringValue(reply["code"]) ?? stringValue(reply["pk"]) ?? UUID().uuidString
                guard !seenIDs.contains(rid) else { continue }
                seenIDs.insert(rid)
                guard let rText = (reply["caption"] as? [String: Any]).flatMap({ stringValue($0["text"]) }),
                      !rText.isEmpty else { continue }
                let rUser = reply["user"] as? [String: Any]
                let rHandle = stringValue(rUser?["username"]).map { "@\($0)" }
                let rAuthor = stringValue(rUser?["full_name"]) ?? rHandle ?? "Threads User"
                comments.append(MediaComment(
                    id: rid,
                    author: rAuthor,
                    authorHandle: rHandle,
                    text: rText,
                    likeCount: intValue(reply["like_count"]),
                    timestamp: intValue(reply["taken_at"])
                ))
                if comments.count >= maxReplies { break }
            }
        }

        let channel = MediaChannelInfo(
            platform: .threads,
            id: stringValue(user?["pk"]),
            name: fullName,
            handle: handle,
            url: handle.map { "https://www.threads.net/\($0)" },
            isVerified: isVerified
        )

        let postKind: MediaPostKind = comments.isEmpty ? .post : .thread
        return MediaVideoContext(
            id: id,
            platform: .threads,
            postKind: postKind,
            url: fallbackURL,
            title: makePostTitle(prefix: "Threads by \(handle ?? fullName)", body: text),
            description: text,
            uploadDate: createdDate,
            likeCount: likeCount,
            commentCount: replyCount,
            repostCount: repostCount,
            channel: channel,
            quotedPost: quotedPost,
            mediaAttachments: attachments,
            comments: comments
        )
    }

    private static func extractInstagramMedia(from post: [String: Any], into attachments: inout [MediaAttachmentSummary]) {
        if let videos = post["video_versions"] as? [[String: Any]],
           let firstVideo = videos.first,
           let url = stringValue(firstVideo["url"]) {
            attachments.append(MediaAttachmentSummary(
                kind: "video",
                description: stringValue(post["accessibility_caption"]),
                url: url,
                durationSeconds: doubleValue(post["video_duration"])
            ))
            return
        }
        if let imgInfo = post["image_versions2"] as? [String: Any],
           let candidates = imgInfo["candidates"] as? [[String: Any]],
           let firstImg = candidates.first,
           let url = stringValue(firstImg["url"]) {
            attachments.append(MediaAttachmentSummary(
                kind: "photo",
                description: stringValue(post["accessibility_caption"]),
                url: url
            ))
        }
    }

    private static func collectThreadItemArrays(in node: Any, into groups: inout [[[String: Any]]]) {
        if let dict = node as? [String: Any] {
            if let items = dict["thread_items"] as? [[String: Any]], !items.isEmpty {
                groups.append(items)
            }
            for (_, value) in dict {
                collectThreadItemArrays(in: value, into: &groups)
            }
        } else if let array = node as? [Any] {
            for item in array {
                collectThreadItemArrays(in: item, into: &groups)
            }
        }
    }

    // MARK: - Instagram posts

    static func instagramPostCode(_ raw: String) -> String? {
        guard let url = URL(string: raw), let host = url.host?.lowercased(),
              ["instagram.com", "www.instagram.com", "m.instagram.com", "instagr.am", "www.instagr.am"].contains(host),
              url.pathComponents.dropLast().last == "p",
              let code = url.pathComponents.last,
              code.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
        return code
    }

    static func instagramSlide(_ raw: String) -> Int? {
        guard let value = URLComponents(string: raw)?
            .queryItems?.first(where: { $0.name == "img_index" })?.value,
              let index = Int(value), index > 0 else { return nil }
        return index
    }

    private static func instagramMedia(_ node: Any, code: String) -> [String: Any]? {
        if let object = node as? [String: Any] {
            if (object["code"] as? String ?? object["shortcode"] as? String) == code,
               ["carousel_media", "edge_sidecar_to_children", "image_versions2", "display_url", "video_versions", "video_url"]
                .contains(where: { object[$0] != nil }) {
                return object
            }
            for child in object.values {
                if let match = instagramMedia(child, code: code) { return match }
            }
        } else if let array = node as? [Any] {
            for child in array {
                if let match = instagramMedia(child, code: code) { return match }
            }
        }
        return nil
    }

    static func parseInstagramPostHTML(_ html: String, fallbackURL: String) -> MediaVideoContext? {
        guard let code = instagramPostCode(fallbackURL) else { return nil }
        let selected = instagramSlide(fallbackURL)
        let canonical = "https://www.instagram.com/p/\(code)/" + (selected.map { "?img_index=\($0)" } ?? "")
        for match in html.matches(of: /(?is)<script\b[^>]*>(.*?)<\/script>/) {
            let body = match.1
            guard body.contains(code),
                  let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)),
                  let post = instagramMedia(root, code: code) else { continue }
            typealias Object = [String: Any]
            func edges(_ key: String) -> [Object]? {
                (post[key] as? Object)?["edges"] as? [Object]
            }
            let items = post["carousel_media"] as? [Object]
                ?? edges("edge_sidecar_to_children")?.map { $0["node"] as? Object ?? [:] } ?? [post]
            guard !items.isEmpty else { continue }
            let attachments = items.map { item -> MediaAttachmentSummary in
                var media: [MediaAttachmentSummary] = []
                extractInstagramMedia(from: item, into: &media)
                if let attachment = media.first { return attachment }
                let video = stringValue(item["video_url"])
                let isVideo = video != nil || item["is_video"] as? Bool == true || intValue(item["media_type"]) == 2
                return MediaAttachmentSummary(
                    kind: isVideo ? "video" : "photo",
                    description: stringValue(item["accessibility_caption"]),
                    url: isVideo ? video : stringValue(item["display_url"]),
                    durationSeconds: doubleValue(item["video_duration"])
                )
            }
            let author = post["user"] as? Object ?? post["owner"] as? Object
            let handle = stringValue(author?["username"]).map { "@\($0)" }
            let name = stringValue(author?["full_name"]) ?? handle ?? "Instagram Creator"
            let captionNode = edges("edge_media_to_caption")?.first?["node"] as? Object
            let caption = stringValue((post["caption"] as? Object)?["text"])
                ?? stringValue(captionNode?["text"]) ?? stringValue(post["caption"])
                ?? extractOpenGraphMeta(from: html)["og:description"] ?? ""
            return MediaVideoContext(
                id: code, platform: .instagram, postKind: .post, url: canonical,
                title: makePostTitle(prefix: "Instagram by \(name)", body: caption),
                description: caption,
                uploadDate: formatUnixOrISODate(timestamp: intValue(post["taken_at"]), isoOrRaw: nil),
                likeCount: intValue(post["like_count"]), commentCount: intValue(post["comment_count"]),
                channel: MediaChannelInfo(platform: .instagram, name: name, handle: handle),
                mediaAttachments: attachments,
                warnings: selected.map { $0 > attachments.count ? ["Requested slide \($0) is unavailable."] : [] } ?? []
            )
        }
        return parseInstagramOpenGraphHTML(html, fallbackURL: canonical)
    }

    public static func fetchInstagramFallback(url rawURL: String) async throws -> MediaVideoContext {
        guard let targetURL = URL(string: rawURL.hasPrefix("http") ? rawURL : "https://\(rawURL)") else {
            throw SocialMediaPluginError.unsupportedURL(rawURL)
        }
        let userAgents = [browserUserAgent, previewCrawlerUserAgent]
        for ua in userAgents {
            if let (data, finalURL) = try? await httpGetWithFinalURL(
                url: targetURL,
                accept: "text/html,application/xhtml+xml",
                userAgent: ua
            ),
               let html = String(data: data, encoding: .utf8),
               let parsed = instagramPostCode(rawURL) != nil
                ? parseInstagramPostHTML(html, fallbackURL: rawURL)
                : parseInstagramOpenGraphHTML(html, fallbackURL: finalURL.absoluteString) {
                return parsed
            }
        }
        throw SocialMediaPluginError.processFailed(
            exitCode: 1,
            output: "Instagram did not expose this post publicly. Enable browser cookies in Settings → Social Media → Instagram or forward the media/screenshot."
        )
    }

    public static func parseInstagramOpenGraphHTML(_ html: String, fallbackURL: String) -> MediaVideoContext? {
        let og = extractOpenGraphMeta(from: html)
        let title = og["og:title"] ?? ""
        let desc = og["og:description"] ?? og["description"] ?? ""
        guard og["og:image"] != nil || og["og:video"] != nil || og["og:video:secure_url"] != nil
                || title.localizedCaseInsensitiveContains(" on Instagram") else { return nil }
        let slide = instagramSlide(fallbackURL)
        let previewOnly = (slide ?? 1) > 1

        let isReel = fallbackURL.lowercased().contains("/reel/") || fallbackURL.lowercased().contains("/reels/")
        var attachments: [MediaAttachmentSummary] = []
        if let videoURL = og["og:video"] ?? og["og:video:secure_url"] {
            attachments.append(MediaAttachmentSummary(kind: "video", url: videoURL))
        }
        if !previewOnly, let imageURL = og["og:image"] {
            attachments.append(MediaAttachmentSummary(kind: "photo", url: imageURL))
        }

        // Try to parse creator name from `Author (@handle) on Instagram: "..."`
        var authorName = "Instagram Creator"
        var authorHandle: String?
        if let range = title.range(of: #" on Instagram"#, options: .caseInsensitive) {
            let prefix = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty { authorName = prefix }
        }
        if let handleMatch = title.range(of: #"@([A-Za-z0-9._]+)"#, options: .regularExpression) {
            authorHandle = String(title[handleMatch])
        }

        let channel = MediaChannelInfo(
            platform: .instagram,
            name: authorName,
            handle: authorHandle,
            url: authorHandle.map { "https://www.instagram.com/\($0.dropFirst())/" }
        )

        let postID = instagramPostCode(fallbackURL) ?? URL(string: fallbackURL)?.pathComponents
            .filter { $0 != "/" && $0 != "reel" && $0 != "reels" && $0 != "p" }
            .first ?? UUID().uuidString

        return MediaVideoContext(
            id: postID,
            platform: .instagram,
            postKind: isReel ? .reel : .post,
            url: slide == nil ? (og["og:url"] ?? fallbackURL) : fallbackURL,
            title: title.isEmpty ? makePostTitle(prefix: "Instagram by \(authorHandle ?? authorName)", body: desc) : title,
            description: desc,
            channel: channel,
            mediaAttachments: attachments,
            warnings: previewOnly ? ["Requested slide \(slide ?? 1) is unavailable. Instagram only returned a preview."] : []
        )
    }

    // MARK: - Shared HTML / Meta / HTTP Helpers

    public static func extractOpenGraphMeta(from html: String) -> [String: String] {
        var result: [String: String] = [:]
        let tagPattern = #"<meta\s+[^>]+>"#
        guard let tagRegex = try? NSRegularExpression(pattern: tagPattern, options: .caseInsensitive) else {
            return result
        }
        let nsHTML = html as NSString
        let matches = tagRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for match in matches {
            let tag = nsHTML.substring(with: match.range)
            guard let key = extractHTMLAttribute("property", from: tag) ?? extractHTMLAttribute("name", from: tag),
                  let content = extractHTMLAttribute("content", from: tag),
                  !content.isEmpty else {
                continue
            }
            let lowerKey = key.lowercased()
            if result[lowerKey] == nil {
                result[lowerKey] = decodeHTMLEntities(content)
            }
        }
        return result
    }

    private static func extractHTMLAttribute(_ attr: String, from tag: String) -> String? {
        let pattern = #"(?:^|\s)"# + NSRegularExpression.escapedPattern(for: attr) + #"\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        let nsTag = tag as NSString
        guard let match = regex.firstMatch(in: tag, range: NSRange(location: 0, length: nsTag.length)) else {
            return nil
        }
        if match.range(at: 1).location != NSNotFound {
            return nsTag.substring(with: match.range(at: 1))
        }
        if match.range(at: 2).location != NSNotFound {
            return nsTag.substring(with: match.range(at: 2))
        }
        return nil
    }

    private static func extractTextFromOEmbedHTML(_ html: String) -> String {
        let withNewlines = html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"</p>"#, with: "\n", options: .regularExpression)
        let stripped = withNewlines.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeHTMLEntities(stripped)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    public static func decodeHTMLEntities(_ text: String) -> String {
        var s = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#x2F;", with: "/")

        // Decode numeric entities like &#128293; or &#x1F525;
        if let regex = try? NSRegularExpression(pattern: #"&#(?:x([0-9A-Fa-f]+)|([0-9]+));"#) {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let scalarVal: UInt32?
                if m.range(at: 1).location != NSNotFound {
                    scalarVal = UInt32(ns.substring(with: m.range(at: 1)), radix: 16)
                } else if m.range(at: 2).location != NSNotFound {
                    scalarVal = UInt32(ns.substring(with: m.range(at: 2)), radix: 10)
                } else {
                    scalarVal = nil
                }
                if let val = scalarVal, let scalar = UnicodeScalar(val),
                   let swiftRange = Range(m.range, in: s) {
                    s.replaceSubrange(swiftRange, with: String(scalar))
                }
            }
        }
        return s
    }

    private static func extractThreadsHandle(from urlString: String) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        for comp in url.pathComponents where comp.hasPrefix("@") {
            return comp
        }
        return nil
    }

    private static func extractThreadsPostCode(from urlString: String) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        let comps = url.pathComponents.filter { $0 != "/" }
        for idx in comps.indices {
            if (comps[idx] == "post" || comps[idx] == "t"), idx + 1 < comps.count {
                return comps[idx + 1]
            }
        }
        return nil
    }

    private static func makePostTitle(prefix: String, body: String) -> String {
        let singleLine = body
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return prefix }
        if singleLine.count <= 90 { return singleLine }
        return String(singleLine.prefix(87)) + "..."
    }

    private static func formatUnixOrISODate(timestamp: Int?, isoOrRaw: String?) -> String? {
        if let ts = timestamp, ts > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(ts))
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(secondsFromGMT: 0)
            fmt.dateFormat = "yyyy-MM-dd"
            return fmt.string(from: date)
        }
        if let raw = isoOrRaw, !raw.isEmpty {
            let iso = ISO8601DateFormatter()
            if let date = iso.date(from: raw) {
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.timeZone = TimeZone(secondsFromGMT: 0)
                fmt.dateFormat = "yyyy-MM-dd"
                return fmt.string(from: date)
            }
            return String(raw.prefix(16))
        }
        return nil
    }

    private static func extractHandleFromTitle(_ title: String?) -> String? {
        guard let title,
              let range = title.range(of: #"@([A-Za-z0-9._]+)"#, options: .regularExpression) else {
            return nil
        }
        return String(title[range])
    }

    private static func httpGet(url: URL, accept: String) async throws -> Data {
        try await httpGetWithFinalURL(url: url, accept: accept, userAgent: browserUserAgent).data
    }

    private static func httpGetWithFinalURL(
        url: URL,
        accept: String,
        userAgent: String
    ) async throws -> (data: Data, finalURL: URL) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SocialMediaPluginError.processFailed(
                exitCode: Int32(http.statusCode),
                output: "HTTP \(http.statusCode) from \(url.host ?? url.absoluteString)"
            )
        }
        return (data, response.url ?? url)
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }
}
