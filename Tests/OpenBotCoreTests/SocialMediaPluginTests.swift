import Foundation
import Testing
@testable import OpenBotCore

@Suite("Social Media Intelligence Plugin Tests (YouTube, TikTok, Reels, X, Threads)")
struct SocialMediaPluginTests {

    @Test("Platform detection handles YouTube, TikTok, Instagram Reels, X/Twitter, Threads, and prefixes")
    func testPlatformDetection() {
        #expect(SocialMediaPlatform.detect(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == .youtube)
        #expect(SocialMediaPlatform.detect(from: "https://youtu.be/dQw4w9WgXcQ") == .youtube)
        #expect(SocialMediaPlatform.detect(from: "yt:@mkbhd") == .youtube)
        #expect(SocialMediaPlatform.detect(from: "https://www.tiktok.com/@creator/video/7321456789012345678") == .tiktok)
        #expect(SocialMediaPlatform.detect(from: "https://vm.tiktok.com/ZM6abc123/") == .tiktok)
        #expect(SocialMediaPlatform.detect(from: "tt:@creator") == .tiktok)
        #expect(SocialMediaPlatform.detect(from: "https://www.instagram.com/reel/C8xYz123AbC/") == .instagram)
        #expect(SocialMediaPlatform.detect(from: "https://www.instagram.com/reels/C8xYz123AbC/") == .instagram)
        #expect(SocialMediaPlatform.detect(from: "https://instagr.am/p/C8xYz123AbC/") == .instagram)
        #expect(SocialMediaPlatform.detect(from: "ig:@designstudio") == .instagram)
        #expect(SocialMediaPlatform.detect(from: "reels:@creator") == .instagram)
        #expect(SocialMediaPlatform.detect(from: "https://x.com/karpathy/status/1865123456789012345") == .twitter)
        #expect(SocialMediaPlatform.detect(from: "https://twitter.com/openai/status/1865123456789012345") == .twitter)
        #expect(SocialMediaPlatform.detect(from: "https://fxtwitter.com/user/status/123456") == .twitter)
        #expect(SocialMediaPlatform.detect(from: "x:@karpathy") == .twitter)
        #expect(SocialMediaPlatform.detect(from: "https://www.threads.net/@zuck/post/C8AbCdEf123") == .threads)
        #expect(SocialMediaPlatform.detect(from: "https://www.threads.com/@mosseri/post/C9XyZ987") == .threads)
        #expect(SocialMediaPlatform.detect(from: "th:@zuck") == .threads)
        #expect(SocialMediaPlatform.detect(from: "https://example.com/video") == nil)
    }

    @Test("PluginRegistry registers all 5 social media plugins and reflects enabled state")
    func testRegistryDescriptors() {
        var config = AppConfig()
        let disabledCatalog = PluginRegistry.catalog(for: config)
        for id in ["plugin.media.youtube", "plugin.media.tiktok", "plugin.media.instagram", "plugin.media.twitter", "plugin.media.threads"] {
            #expect(disabledCatalog.first(where: { $0.id == id })?.status == .disabled)
        }

        config.youtubePlugin.enabled = true
        config.tiktokPlugin.enabled = true
        config.instagramPlugin.enabled = true
        config.twitterPlugin.enabled = true
        config.threadsPlugin.enabled = true
        let enabledCatalog = PluginRegistry.catalog(for: config)
        for id in ["plugin.media.youtube", "plugin.media.tiktok", "plugin.media.instagram", "plugin.media.twitter", "plugin.media.threads"] {
            #expect(enabledCatalog.first(where: { $0.id == id })?.status == .active)
        }
    }

    @Test("SocialMediaPlugin parses agent [[MEDIA_QUERY]] actions accurately")
    func testAgentQueryParser() throws {
        let a1 = try SocialMediaPlugin.parseAgentQuery("analyze | https://youtu.be/abc123 | 25")
        #expect(a1 == .analyze(url: "https://youtu.be/abc123", includeComments: true, maxComments: 25, transcribe: true))

        let a2 = try SocialMediaPlugin.parseAgentQuery("https://www.tiktok.com/@user/video/12345")
        #expect(a2 == .analyze(url: "https://www.tiktok.com/@user/video/12345", includeComments: true, maxComments: nil, transcribe: true))

        let a3 = try SocialMediaPlugin.parseAgentQuery("comments | https://youtu.be/abc123 | 15")
        #expect(a3 == .comments(url: "https://youtu.be/abc123", limit: 15))

        let a4 = try SocialMediaPlugin.parseAgentQuery("transcript | https://vm.tiktok.com/xyz | stt")
        #expect(a4 == .transcript(url: "https://vm.tiktok.com/xyz", forceSTT: true))

        let a5 = try SocialMediaPlugin.parseAgentQuery("channel | @mkbhd | youtube")
        #expect(a5 == .channel(target: "@mkbhd", platformHint: .youtube, limit: 10))

        let a6 = try SocialMediaPlugin.parseAgentQuery("export_audio | https://youtu.be/abc123 | mp3")
        #expect(a6 == .exportAudio(url: "https://youtu.be/abc123", format: .mp3))

        let a7 = try SocialMediaPlugin.parseAgentQuery("download_video | https://youtu.be/abc123 | 720p")
        #expect(a7 == .downloadVideo(url: "https://youtu.be/abc123", quality: .p720))

        let a8 = try SocialMediaPlugin.parseAgentQuery("download_audio | https://youtu.be/abc123 | wav")
        #expect(a8 == .exportAudio(url: "https://youtu.be/abc123", format: .wav))

        let a9 = try SocialMediaPlugin.parseAgentQuery("transcribe_file | ~/Downloads/clip.mp4")
        #expect(a9 == .transcribeFile(path: "~/Downloads/clip.mp4"))
    }

    @Test("SocialMediaPlugin parses native JSON tool-call payloads for all media_query actions")
    func testNativeJSONMediaQueryParser() throws {
        let j1 = try SocialMediaPlugin.parseAgentQuery(#"{"action":"download_video","url":"https://youtu.be/abc123","quality":"1080p"}"#)
        #expect(j1 == .downloadVideo(url: "https://youtu.be/abc123", quality: .p1080))

        let j2 = try SocialMediaPlugin.parseAgentQuery(#"{"action":"download_audio","url":"https://youtu.be/abc123","audio_format":"mp3"}"#)
        #expect(j2 == .exportAudio(url: "https://youtu.be/abc123", format: .mp3))

        let j3 = try SocialMediaPlugin.parseAgentQuery(#"{"action":"transcript","url":"https://vm.tiktok.com/xyz","force_stt":true}"#)
        #expect(j3 == .transcript(url: "https://vm.tiktok.com/xyz", forceSTT: true))

        let j4 = try SocialMediaPlugin.parseAgentQuery(#"{"action":"transcribe_file","file_path":"/tmp/sample.mp4"}"#)
        #expect(j4 == .transcribeFile(path: "/tmp/sample.mp4"))

        let j5 = try SocialMediaPlugin.parseAgentQuery(#"{"action":"analyze","url":"https://youtu.be/abc123","max_comments":15}"#)
        #expect(j5 == .analyze(url: "https://youtu.be/abc123", includeComments: true, maxComments: 15, transcribe: true))

        let j6 = try SocialMediaPlugin.parseAgentQuery(#"{"action":"channel","url":"@mkbhd","platform":"youtube","limit":5}"#)
        #expect(j6 == .channel(target: "@mkbhd", platformHint: .youtube, limit: 5))

        let tools = OpenBotToolRegistry.buildTools(vmAvailable: false, allowOutgoingCall: false, skillsEnabled: true)
        let mediaTool = tools.first(where: { $0.name == "media_query" })
        #expect(mediaTool != nil)
        let encoded = String(data: try JSONEncoder().encode(mediaTool!), encoding: .utf8) ?? ""
        #expect(encoded.contains("transcribe_file"))
        #expect(encoded.contains("download_video"))
        #expect(encoded.contains("download_audio"))
        #expect(encoded.contains("file_path"))
        #expect(encoded.contains("force_stt"))
    }

    @Test("Channel resolver normalizes handles and URLs across all 5 platforms")
    func testChannelResolution() throws {
        let yt = try SocialMediaPlugin.resolveChannelURL(target: "yt:@mkbhd", platformHint: nil)
        #expect(yt.platform == .youtube)
        #expect(yt.url == "https://www.youtube.com/@mkbhd/videos")

        let tt = try SocialMediaPlugin.resolveChannelURL(target: "@creator", platformHint: .tiktok)
        #expect(tt.platform == .tiktok)
        #expect(tt.url == "https://www.tiktok.com/@creator")

        let ig = try SocialMediaPlugin.resolveChannelURL(target: "ig:@designstudio", platformHint: nil)
        #expect(ig.platform == .instagram)
        #expect(ig.url == "https://www.instagram.com/designstudio/reels/")

        let tw = try SocialMediaPlugin.resolveChannelURL(target: "x:@karpathy", platformHint: nil)
        #expect(tw.platform == .twitter)
        #expect(tw.url == "https://x.com/karpathy")

        let th = try SocialMediaPlugin.resolveChannelURL(target: "@zuck", platformHint: .threads)
        #expect(th.platform == .threads)
        #expect(th.url == "https://www.threads.net/@zuck")
    }

    @Test("yt-dlp video JSON parser extracts metadata, chapters, channel, and sorted top comments")
    func testVideoJSONParser() throws {
        let sampleJSON = """
        {
          "id": "vid123",
          "webpage_url": "https://www.youtube.com/watch?v=vid123",
          "title": "Building Proactive Agents",
          "description": "Deep dive into autonomous agents and local STT.",
          "upload_date": "20261207",
          "duration": 612,
          "view_count": 48200,
          "like_count": 3100,
          "comment_count": 2,
          "language": "en",
          "tags": ["ai", "agents", "swift"],
          "channel": "OpenBot Labs",
          "uploader_id": "@openbotlabs",
          "channel_url": "https://www.youtube.com/@openbotlabs",
          "channel_follower_count": 125000,
          "channel_is_verified": true,
          "chapters": [
            {"title": "Intro", "start_time": 0, "end_time": 45},
            {"title": "Architecture", "start_time": 45, "end_time": 300}
          ],
          "comments": [
            {"id": "c1", "author": "Bob", "text": "Great breakdown!", "like_count": 12, "is_pinned": false},
            {"id": "c2", "author": "Alice", "text": "Pinned resource link", "like_count": 4, "is_pinned": true},
            {"id": "c3", "author": "Charlie", "text": "Top liked comment", "like_count": 99, "is_pinned": false}
          ]
        }
        """.data(using: .utf8)!

        let ctx = try SocialMediaPlugin.parseYtdlpVideoJSON(sampleJSON, platform: .youtube, maxComments: 10)
        #expect(ctx.id == "vid123")
        #expect(ctx.uploadDate == "2026-12-07")
        #expect(ctx.channel?.name == "OpenBot Labs")
        #expect(ctx.channel?.followerCount == 125000)
        #expect(ctx.chapters.count == 2)
        #expect(ctx.comments.count == 3)
        // Pinned comment first, then highest likes
        #expect(ctx.comments[0].author == "Alice")
        #expect(ctx.comments[1].author == "Charlie")
        #expect(ctx.comments[2].author == "Bob")

        let formatted = SocialMediaPlugin.formatVideoContext(ctx)
        #expect(formatted.contains("[YouTube] Building Proactive Agents"))
        #expect(formatted.contains("OpenBot Labs"))
        #expect(formatted.contains("Pinned resource link"))
    }

    @Test("yt-dlp channel JSON parser extracts profile and recent videos")
    func testChannelJSONParser() throws {
        let sampleJSON = """
        {
          "channel": "Creator Studio",
          "channel_id": "UC_123",
          "uploader_id": "@creatorstudio",
          "channel_url": "https://www.tiktok.com/@creatorstudio",
          "description": "Short-form AI tips",
          "channel_follower_count": 84000,
          "entries": [
            {"id": "t1", "title": "Clip One", "url": "https://www.tiktok.com/@creatorstudio/video/1", "duration": 42, "view_count": 12000}
          ]
        }
        """.data(using: .utf8)!

        let channel = try SocialMediaPlugin.parseYtdlpChannelJSON(
            sampleJSON,
            platform: .tiktok,
            fallbackURL: "https://www.tiktok.com/@creatorstudio"
        )
        #expect(channel.name == "Creator Studio")
        #expect(channel.handle == "@creatorstudio")
        #expect(channel.recentVideos.count == 1)
        #expect(channel.recentVideos[0].title == "Clip One")
    }

    @Test("WebVTT cleaner removes timestamps, tags, and duplicate rolling cues")
    func testWebVTTCleaning() {
        let rawVTT = """
        WEBVTT
        Kind: captions
        Language: en

        00:00:00.000 --> 00:00:02.000
        <00:00:00.200><c>Hello</c> world

        00:00:02.000 --> 00:00:04.000
        Hello world

        00:00:04.000 --> 00:00:06.000
        This is OpenBot &amp; friends.
        """
        let cleaned = SocialMediaPlugin.cleanWebVTT(rawVTT)
        #expect(cleaned == "Hello world This is OpenBot & friends.")
    }

    @Test("ChatCommandRouter parses YouTube, TikTok, Instagram Reels, X/Twitter, and Threads commands")
    func testChatCommands() {
        #expect(ChatCommandRouter.parse("/yt https://youtu.be/abc") == .youtube(.analyze(url: "https://youtu.be/abc")))
        #expect(ChatCommandRouter.parse("/youtube comments https://youtu.be/abc") == .youtube(.comments(url: "https://youtu.be/abc")))
        #expect(ChatCommandRouter.parse("/yt transcript https://youtu.be/abc") == .youtube(.transcript(url: "https://youtu.be/abc")))
        #expect(ChatCommandRouter.parse("/yt @mkbhd") == .youtube(.channel(target: "@mkbhd")))
        #expect(ChatCommandRouter.parse("/tt audio https://vm.tiktok.com/xyz") == .tiktok(.audio(url: "https://vm.tiktok.com/xyz")))
        #expect(ChatCommandRouter.parse("/tiktok save https://vm.tiktok.com/xyz") == .tiktok(.save(url: "https://vm.tiktok.com/xyz")))
        #expect(ChatCommandRouter.parse("/tt") == .tiktok(.help))
        #expect(ChatCommandRouter.parse("/ig https://www.instagram.com/reel/ABC/") == .instagram(.analyze(url: "https://www.instagram.com/reel/ABC/")))
        #expect(ChatCommandRouter.parse("/reels transcript https://www.instagram.com/reel/ABC/") == .instagram(.transcript(url: "https://www.instagram.com/reel/ABC/")))
        #expect(ChatCommandRouter.parse("/x https://x.com/user/status/123") == .twitter(.analyze(url: "https://x.com/user/status/123")))
        #expect(ChatCommandRouter.parse("/twitter save https://x.com/user/status/123") == .twitter(.save(url: "https://x.com/user/status/123")))
        #expect(ChatCommandRouter.parse("/th https://www.threads.net/@zuck/post/XYZ") == .threads(.analyze(url: "https://www.threads.net/@zuck/post/XYZ")))
        #expect(ChatCommandRouter.parse("/threads comments https://www.threads.net/@zuck/post/XYZ") == .threads(.comments(url: "https://www.threads.net/@zuck/post/XYZ")))
    }

    @Test("System prompt section only renders enabled social media platforms")
    func testPromptSectionGating() {
        var yt = YouTubePluginConfig(enabled: false)
        let tt = TikTokPluginConfig(enabled: false)
        var ig = InstagramPluginConfig(enabled: false)
        var tw = TwitterPluginConfig(enabled: false)
        var th = ThreadsPluginConfig(enabled: false)
        #expect(SocialMediaPlugin.buildPromptSection(
            youtubeConfig: yt,
            tiktokConfig: tt,
            instagramConfig: ig,
            twitterConfig: tw,
            threadsConfig: th
        ).isEmpty)

        yt.enabled = true
        ig.enabled = true
        tw.enabled = true
        th.enabled = true
        let prompt = SocialMediaPlugin.buildPromptSection(
            youtubeConfig: yt,
            tiktokConfig: tt,
            instagramConfig: ig,
            twitterConfig: tw,
            threadsConfig: th
        )
        #expect(prompt.contains("[[MEDIA_QUERY]]"))
        #expect(prompt.contains("YouTube"))
        #expect(prompt.contains("Instagram Reels"))
        #expect(prompt.contains("X (Twitter)"))
        #expect(prompt.contains("Threads"))
        #expect(!prompt.contains("TikTok"))
    }

    @Test("SocialPostExtractors parses X/Twitter URLs, FxTwitter JSON (quoted post, poll, media, metrics), Syndication, and oEmbed")
    func testTwitterExtractors() throws {
        let parts = SocialPostExtractors.extractTweetURLParts(from: "https://x.com/karpathy/status/1865123456789012345?s=20")
        #expect(parts?.username == "karpathy")
        #expect(parts?.tweetID == "1865123456789012345")
        #expect(parts?.canonicalURL == "https://x.com/karpathy/status/1865123456789012345")

        let fxJSON = """
        {
          "code": 200,
          "tweet": {
            "id": "1865123456789012345",
            "url": "https://x.com/karpathy/status/1865123456789012345",
            "text": "Local voice STT + fast social post understanding makes agents 10x more useful.",
            "created_timestamp": 1733616000,
            "lang": "en",
            "views": 142000,
            "likes": 4200,
            "retweets": 510,
            "replies": 135,
            "bookmarks": 890,
            "author": {
              "id": "33836629",
              "name": "Andrej Karpathy",
              "screen_name": "karpathy",
              "followers": 1200000,
              "url": "https://x.com/karpathy"
            },
            "quote": {
              "text": "Original benchmark thread on local inference.",
              "url": "https://x.com/openbot/status/111",
              "author": { "name": "OpenBot", "screen_name": "openbot" }
            },
            "media": {
              "photos": [
                { "url": "https://pbs.twimg.com/media/chart.jpg", "altText": "Latency comparison chart showing 90ms STT" }
              ],
              "videos": [
                { "url": "https://video.twimg.com/demo.mp4", "duration": 24.5, "type": "video" }
              ]
            },
            "poll": {
              "total_votes": 1200,
              "choices": [
                { "label": "Local STT", "percentage": 78.2 },
                { "label": "Cloud STT", "percentage": 21.8 }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let ctx = try SocialPostExtractors.parseFxTwitterJSON(fxJSON, fallbackURL: "https://x.com/karpathy/status/1865123456789012345")
        #expect(ctx.platform == .twitter)
        #expect(ctx.postKind == .post)
        #expect(ctx.channel?.name == "Andrej Karpathy")
        #expect(ctx.channel?.handle == "@karpathy")
        #expect(ctx.repostCount == 510)
        #expect(ctx.bookmarkCount == 890)
        #expect(ctx.quotedPost?.authorHandle == "@openbot")
        #expect(ctx.mediaAttachments.count == 3)
        #expect(ctx.mediaAttachments[0].description == "Latency comparison chart showing 90ms STT")
        #expect(ctx.mediaAttachments[2].kind == "poll")

        let formatted = SocialMediaPlugin.formatVideoContext(ctx)
        #expect(formatted.contains("[X (Twitter)]"))
        #expect(formatted.contains("Reposts: 510"))
        #expect(formatted.contains("Quoted Post (OpenBot (@openbot))"))
        #expect(formatted.contains("Latency comparison chart showing 90ms STT"))
        #expect(formatted.contains("Poll"))

        let oembedJSON = """
        {
          "author_name": "OpenBot",
          "author_url": "https://twitter.com/openbot",
          "html": "<blockquote><p>Hello &amp; welcome to OpenBot!</p></blockquote>"
        }
        """.data(using: .utf8)!
        let oembedCtx = try SocialPostExtractors.parseTwitterOEmbedJSON(oembedJSON, fallbackURL: "https://x.com/openbot/status/999")
        #expect(oembedCtx.description == "Hello & welcome to OpenBot!")
        #expect(oembedCtx.channel?.handle == "@openbot")
    }

    @Test("SocialPostExtractors parses Threads embedded Relay thread_items JSON and OpenGraph fallback")
    func testThreadsExtractors() {
        let relayHTML = """
        <!doctype html>
        <html>
        <head><title>Threads</title></head>
        <body>
        <script type="application/json" data-sjs>
        {
          "require": [[{
            "thread_items": [
              {
                "post": {
                  "code": "C8MainPost",
                  "taken_at": 1733616000,
                  "like_count": 320,
                  "caption": { "text": "Shipping native Threads understanding in OpenBot today!" },
                  "user": { "pk": "101", "username": "openbot", "full_name": "OpenBot Team", "is_verified": true },
                  "text_post_app_info": {
                    "direct_reply_count": 14,
                    "repost_count": 28,
                    "share_info": {
                      "quoted_post": {
                        "caption": { "text": "Can your assistant read Threads links?" },
                        "user": { "username": "alice", "full_name": "Alice" }
                      }
                    }
                  },
                  "video_versions": [{ "url": "https://scontent.cdninstagram.com/clip.mp4" }]
                }
              },
              {
                "post": {
                  "code": "C8Reply1",
                  "taken_at": 1733616120,
                  "like_count": 42,
                  "caption": { "text": "It even transcribes video posts locally with Parakeet STT." },
                  "user": { "pk": "101", "username": "openbot", "full_name": "OpenBot Team" }
                }
              }
            ]
          }]]
        }
        </script>
        </body>
        </html>
        """

        let ctx = SocialPostExtractors.parseThreadsHTML(
            relayHTML,
            fallbackURL: "https://www.threads.net/@openbot/post/C8MainPost",
            includeReplies: true,
            maxReplies: 10
        )
        #expect(ctx != nil)
        #expect(ctx?.platform == .threads)
        #expect(ctx?.postKind == .thread)
        #expect(ctx?.description == "Shipping native Threads understanding in OpenBot today!")
        #expect(ctx?.channel?.handle == "@openbot")
        #expect(ctx?.repostCount == 28)
        #expect(ctx?.quotedPost?.authorHandle == "@alice")
        #expect(ctx?.mediaAttachments.first?.kind == "video")
        #expect(ctx?.comments.count == 1)
        #expect(ctx?.comments.first?.text == "It even transcribes video posts locally with Parakeet STT.")

        let ogOnlyHTML = """
        <html><head>
        <meta property="og:title" content="Mark Zuckerberg on Threads" />
        <meta property="og:description" content="Testing new Threads features &amp; video." />
        <meta property="og:image" content="https://example.com/thumb.jpg" />
        </head></html>
        """
        let ogCtx = SocialPostExtractors.parseThreadsHTML(
            ogOnlyHTML,
            fallbackURL: "https://www.threads.net/@zuck/post/ABC123"
        )
        #expect(ogCtx?.description == "Testing new Threads features & video.")
        #expect(ogCtx?.channel?.handle == "@zuck")
        #expect(ogCtx?.mediaAttachments.first?.kind == "photo")

        let shareOgHTML = """
        <html><head>
        <meta property="og:title" content="Dmitry (@dmitry.content) on Threads" />
        <meta property="og:description" content="Threads is currently the easiest platform to get clients." />
        <meta property="og:url" content="https://www.threads.com/@dmitry.content/post/DTestShare1" />
        </head></html>
        """
        let shareCtx = SocialPostExtractors.parseThreadsHTML(
            shareOgHTML,
            fallbackURL: "https://www.threads.com/share/_g6GVH1EJ"
        )
        #expect(shareCtx?.channel?.handle == "@dmitry.content")
        #expect(shareCtx?.url == "https://www.threads.com/@dmitry.content/post/DTestShare1")
        #expect(shareCtx?.description.contains("easiest platform") == true)
    }

    @Test("SocialPostExtractors parses Instagram OpenGraph fallback for photo posts and Reels")
    func testInstagramOpenGraphFallback() {
        let igHTML = """
        <html><head>
        <meta property="og:title" content="Design Studio (@designstudio) on Instagram: &quot;Minimalist macOS UI breakdown&quot;" />
        <meta property="og:description" content="12K likes, 84 comments - designstudio: Minimalist macOS UI breakdown" />
        <meta property="og:image" content="https://scontent.cdninstagram.com/photo.jpg" />
        </head></html>
        """
        let ctx = SocialPostExtractors.parseInstagramOpenGraphHTML(
            igHTML,
            fallbackURL: "https://www.instagram.com/reel/C8xYz123AbC/"
        )
        #expect(ctx != nil)
        #expect(ctx?.platform == .instagram)
        #expect(ctx?.postKind == .reel)
        #expect(ctx?.channel?.handle == "@designstudio")
        #expect(ctx?.description.contains("Minimalist macOS UI breakdown") == true)
        #expect(ctx?.mediaAttachments.first?.kind == "photo")
    }
}
