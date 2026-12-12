import SwiftUI

/// ItsHover geometry with native template tint and SwiftUI motion.
struct HoverIcon: View {
    enum Glyph: String, CaseIterable {
        case home, cpu, sparkles, terminal, clock, code
        case activity = "chart-line"
        case brain = "brain-circuit"
        case telegram = "brand-telegram"
        case plug = "plug-connected"
        case security = "shield-check"
        case sliders = "sliders-horizontal"
        case voice = "volume-2"
        case stack = "stack-3"
    }

    private static let images = Dictionary(uniqueKeysWithValues: Glyph.allCases.compactMap { glyph -> (Glyph, NSImage)? in
        guard let url = Bundle.module.url(forResource: "hover-" + glyph.rawValue, withExtension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        return (glyph, image)
    })

    let glyph: Glyph
    var size: CGFloat = 17
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let image = Self.images[glyph] {
                Image(nsImage: image).renderingMode(.template).resizable()
            } else {
                Image(systemName: "circle").resizable()
            }
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(active && !reduceMotion ? tilt : 0))
        .scaleEffect(active && !reduceMotion ? 1.12 : 1)
        .offset(y: active && !reduceMotion ? -1 : 0)
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.22), value: active)
        .accessibilityHidden(true)
    }

    private var tilt: Double {
        switch glyph {
        case .sparkles, .plug, .clock: 12
        case .telegram, .brain, .cpu: -8
        default: 0
        }
    }
}
