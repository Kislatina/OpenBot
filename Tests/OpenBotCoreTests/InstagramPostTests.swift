import Foundation
import Testing
@testable import OpenBotCore

struct InstagramPostTests {
    private let link = "https://www.instagram.com/p/DgZndGuEjrH/?img_index=3&avpt=example"

    @Test func selectedPhotoInMixedCarousel() throws {
        let html = """
        <script type="application/json">
        {"items":[{"code":"other","display_url":"unrelated"},
        {"code":"DgZndGuEjrH","user":{"username":"studio"},"caption":{"text":"Design notes"},
         "carousel_media":[
           {"image_versions2":{"candidates":[{"url":"https://a.cdninstagram.com/1.jpg"}]}},
           {"video_versions":[{"url":"https://a.cdninstagram.com/2.mp4"}]},
           {"accessibility_caption":"Blueprint","image_versions2":{"candidates":[{"url":"https://a.cdninstagram.com/3.jpg"}]}}
         ]}]}
        </script>
        """
        let post = try #require(SocialPostExtractors.parseInstagramPostHTML(html, fallbackURL: link))
        #expect(post.postKind == .post)
        #expect(post.channel?.handle == "@studio")
        #expect(post.description == "Design notes")
        #expect(post.mediaAttachments.map(\.kind) == ["photo", "video", "photo"])
        #expect(!post.url.contains("avpt"))
        #expect(SocialMediaPlugin.formatVideoContext(post).contains("Slide 3 (selected): Photo — Blueprint"))
        #expect(SocialMediaPlugin.instagramPhotos(post).map { $0.url.lastPathComponent } == ["3.jpg"])
    }

    @Test func sidecarWithoutSelection() throws {
        let html = """
        <script>{"shortcode_media":{"shortcode":"abc",
          "edge_media_to_caption":{"edges":[{"node":{"text":"Lake"}}]},
          "edge_sidecar_to_children":{"edges":[
             {"node":{"display_url":"https://a.fbcdn.net/1.jpg"}},
             {"node":{"display_url":"https://unrelated.example/2.jpg"}},
             {"node":{"display_url":"https://a.cdninstagram.com/3.jpg"}}]}}}</script>
        """
        let post = try #require(SocialPostExtractors.parseInstagramPostHTML(html, fallbackURL: "https://instagram.com/p/abc/"))
        #expect(post.description == "Lake")
        #expect(SocialMediaPlugin.instagramPhotos(post).map { $0.slide } == [1, 3])
    }

    @Test func coverDoesNotStandInForThirdSlide() throws {
        let html = """
        <meta property="og:image" content="https://a.cdninstagram.com/cover.jpg">
        <meta property="og:description" content="A &amp; B">
        """
        let preview = try #require(SocialPostExtractors.parseInstagramPostHTML(html, fallbackURL: link))
        #expect(preview.mediaAttachments.isEmpty)
        #expect(preview.warnings.first?.contains("slide 3") == true)
        let single = try #require(SocialPostExtractors.parseInstagramPostHTML(html, fallbackURL: "https://instagram.com/p/abc/"))
        #expect(single.description == "A & B")
        #expect(SocialMediaPlugin.instagramPhotos(single).count == 1)
        #expect(SocialPostExtractors.parseInstagramPostHTML("<meta property='og:title' content='Login'>", fallbackURL: link) == nil)
        #expect(SocialPostExtractors.instagramPostCode("https://www.instagram.com/reel/abc/") == nil)
    }
}
