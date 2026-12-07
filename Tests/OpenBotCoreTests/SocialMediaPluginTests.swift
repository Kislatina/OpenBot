import Foundation
import Testing
@testable import OpenBotCore

@Suite("YouTube & TikTok Media Intelligence Plugin Tests")
struct SocialMediaPluginTests {

    @Test("Platform detection handles YouTube, TikTok, short links, and explicit prefixes")
    func testPlatformDetection() {
        #expect(SocialMediaPlatform.detect(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == .youtube)
        #expect(SocialMediaPlatform.detect(from: "https://youtu.be/dQw4w9WgXcQ") == .youtube)
        #expect(SocialMediaPlatform.detect(from: "yt:@mkbhd") == .youtube)
        #expect(SocialMediaPlatform.detect(from: "https://www.tiktok.com/@creator/video/7321456789012345678") == .tiktok)
        #expect(SocialMediaPlatform.detect(from: "https://vm.tiktok.com/ZM6abc123/") == .tiktok)
        #expect(SocialMediaPlatform.detect(from: "tt:@creator") == .tiktok)
        #expect(SocialMediaPlatform.detect(from: "https://example.com/video") == nil)
    }

    @Test("PluginRegistry registers YouTube and TikTok plugins and reflects enabled state")
    func testRegistryDescriptors() {
        var config = AppConfig()
        let disabledCatalog = PluginRegistry.catalog(for: config)
        let ytDisabled = disabledCatalog.first(where: { $0.id == "plugin.media.youtube" })
        let ttDisabled = disabledCatalog.first(where: { $0.id == "plugin.media.tiktok" })
        #expect(ytDisabled?.status == .disabled)
        #expect(ttDisabled?.status == .disabled)

        config.youtubePlugin.enabled = true
        config.tiktokPlugin.enabled = true
        let enabledCatalog = PluginRegistry.catalog(for: config)
        #expect(enabledCatalog.first(where: { $0.id == "plugin.media.youtube" })?.status == .active)
        #expect(enabledCatalog.first(where: { $0.id == "plugin.media.tiktok" })?.status == .active)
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
    }

    @Test("Channel resolver normalizes handles and URLs for YouTube and TikTok")
    func testChannelResolution() throws {
        let yt = try SocialMediaPlugin.resolveChannelURL(target: "yt:@mkbhd", platformHint: nil)
        #expect(yt.platform == .youtube)
        #expect(yt.url == "https://www.youtube.com/@mkbhd/videos")

        let tt = try SocialMediaPlugin.resolveChannelURL(target: "@creator", platformHint: .tiktok)
        #expect(tt.platform == .tiktok)
        #expect(tt.url == "https://www.tiktok.com/@creator")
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

    @Test("ChatCommandRouter parses /youtube, /yt, /tiktok, and /tt commands")
    func testChatCommands() {
        #expect(ChatCommandRouter.parse("/yt https://youtu.be/abc") == .youtube(.analyze(url: "https://youtu.be/abc")))
        #expect(ChatCommandRouter.parse("/youtube comments https://youtu.be/abc") == .youtube(.comments(url: "https://youtu.be/abc")))
        #expect(ChatCommandRouter.parse("/yt transcript https://youtu.be/abc") == .youtube(.transcript(url: "https://youtu.be/abc")))
        #expect(ChatCommandRouter.parse("/yt @mkbhd") == .youtube(.channel(target: "@mkbhd")))
        #expect(ChatCommandRouter.parse("/tt audio https://vm.tiktok.com/xyz") == .tiktok(.audio(url: "https://vm.tiktok.com/xyz")))
        #expect(ChatCommandRouter.parse("/tiktok save https://vm.tiktok.com/xyz") == .tiktok(.save(url: "https://vm.tiktok.com/xyz")))
        #expect(ChatCommandRouter.parse("/tt") == .tiktok(.help))
    }

    @Test("System prompt section only renders when YouTube or TikTok plugin is enabled")
    func testPromptSectionGating() {
        var yt = YouTubePluginConfig(enabled: false)
        let tt = TikTokPluginConfig(enabled: false)
        #expect(SocialMediaPlugin.buildPromptSection(youtubeConfig: yt, tiktokConfig: tt).isEmpty)

        yt.enabled = true
        let prompt = SocialMediaPlugin.buildPromptSection(youtubeConfig: yt, tiktokConfig: tt)
        #expect(prompt.contains("[[MEDIA_QUERY]]"))
        #expect(prompt.contains("YouTube"))
        #expect(!prompt.contains("TikTok"))
    }
}
