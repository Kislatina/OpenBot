import Foundation

extension SocialMediaPlugin {
    static func instagramPhotos(_ context: MediaVideoContext) -> [(slide: Int, url: URL)] {
        guard context.platform == .instagram, context.postKind == .post else { return [] }
        let selected = SocialPostExtractors.instagramSlide(context.url)
        return context.mediaAttachments.enumerated().compactMap { offset, item in
            guard selected == nil || selected == offset + 1, item.kind == "photo",
                  let raw = item.url, let url = URL(string: raw), url.scheme == "https",
                  let host = url.host?.lowercased(),
                  host.hasSuffix(".cdninstagram.com") || host.hasSuffix(".fbcdn.net") else { return nil }
            return (offset + 1, url)
        }
    }

    static func loadInstagramPhotos(_ context: MediaVideoContext, maxDimension: Int) async -> [ChatMediaAttachment] {
        let photos = instagramPhotos(context).prefix(8)
        return await withTaskGroup(of: (Int, ChatMediaAttachment?).self) { group in
            for (slide, url) in photos {
                group.addTask {
                    do {
                        let request = URLRequest(url: url, timeoutInterval: 12)
                        let (file, response) = try await URLSession.shared.download(for: request, delegate: InstagramPhotoDelegate())
                        defer { try? FileManager.default.removeItem(at: file) }
                        guard (response as? HTTPURLResponse)?.statusCode == 200,
                              response.mimeType?.hasPrefix("image/") == true,
                              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                              size <= 12 * 1024 * 1024 else { return (slide, nil) }
                        return (slide, MediaProcessingService.prepareImageAttachment(
                            fromFileAt: file, maxDimension: maxDimension, label: "Instagram slide \(slide)"
                        ))
                    } catch {
                        return (slide, nil)
                    }
                }
            }
            var results: [(Int, ChatMediaAttachment)] = []
            for await (slide, image) in group {
                if let image { results.append((slide, image)) }
            }
            return results.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }
}

private final class InstagramPhotoDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
