import JavaScriptCore
import SwiftUI

/// The bundled validator consumes JSON as data. Only the packaged library is evaluated.
struct AvatarGeometry {
    struct Eyes: Decodable {
        let x, y, spacing, scale: Double
    }
    struct Range: Decodable {
        let left, right, up, down: Double
    }
    private struct Result: Decodable {
        let polygons: [[[Double]]]
        let eyes: Eyes
        let range: Range
    }
    let outline: Path
    let eyes: Eyes
    let range: Range

    @MainActor private static let validator: JSValue? = {
        guard let url = Bundle.module.url(forResource: "AvatarGeometry", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext() else { return nil }
        context.evaluateScript(source)
        return context.objectForKeyedSubscript("avatarGeometry")
    }()
    @MainActor private static var cache: [String: Self] = [:]

    @MainActor static func load(_ json: String?) -> Self? {
        guard let json, !json.isEmpty, json.utf8.count <= 16384 else { return nil }
        if let hit = cache[json] { return hit }
        guard let value = validator?.call(withArguments: [json]), value.isString,
              let text = value.toString(),
              let result = try? JSONDecoder().decode(Result.self, from: Data(text.utf8)) else { return nil }
        var path = Path()
        for polygon in result.polygons {
            let points = polygon.compactMap { pair -> CGPoint? in
                guard pair.count == 2 else { return nil }
                return CGPoint(x: pair[0] - 50, y: pair[1] - 50)
            }
            path.addLines(points)
            path.closeSubpath()
        }
        guard !path.isEmpty else { return nil }
        let geometry = Self(outline: path, eyes: result.eyes, range: result.range)
        if cache.count >= 96 { cache.removeAll(keepingCapacity: true) }
        cache[json] = geometry
        return geometry
    }

    static let gallery: [String] = {
        guard let url = Bundle.module.url(forResource: "Avatars", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }()
}
