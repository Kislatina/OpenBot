import SwiftUI

/// The greeting uses the opening timestamp so an interrupted reveal never replays on a tab change.
struct NotchGreeting: View {
    let start: Date
    let mood: AgentMood
    @State private var finished: Date?
    private let duration = 1.65

    var body: some View {
        if finished != start && -start.timeIntervalSinceNow < duration {
            TimelineView(.animation) { clock in
                let time = max(0, clock.date.timeIntervalSince(start))
                Canvas { context, size in
                    draw(in: &context, size: size, time: time)
                }
                .opacity(ease((duration - time) / 0.18))
            }
            .clipShape(.rect(cornerRadius: 15))
            .contentShape(Rectangle())
            .onTapGesture { finished = start }
            .accessibilityHidden(true)
            .task(id: start) {
                try? await Task.sleep(for: .seconds(max(0, duration + start.timeIntervalSinceNow)))
                if !Task.isCancelled { finished = start }
            }
        }
    }

    private func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private func draw(in c: inout GraphicsContext, size: CGSize, time t: Double) {
        let entrance = ease(t / 0.42)
        let reach = ease((t - 0.42) / 0.23) * ease((1.32 - t) / 0.22)
        let settle = ease((t - 1.13) / 0.37)
        let wave = sin(20 * (t - 0.63)) * reach
        let center = size.width / 2
        // Match the focus card's leading padding and face diameter.
        let x = center + (17 + 63 / 2.0 - center) * settle - 28 * reach
        let y = size.height / 2 - 22 * (1 - entrance) + 6 * sin(t * 14) * (1 - settle)
        let point = CGPoint(x: x, y: y)
        let bounds = Path(CGRect(origin: .zero, size: size))
        c.fill(bounds, with: .color(Color(white: 0.092)))
        c.fill(bounds, with: .radialGradient(Gradient(colors: [
            Color(red: 1, green: 0.76, blue: 0.49).opacity(0.33 * (1 - settle)), .clear
        ]), center: point, startRadius: 5, endRadius: 108))
        if t < 0.84 { drawRings(in: c, center: point, time: t) }

        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(-0.2 * reach + 0.045 * wave))
        let scale = 0.33 + 0.3 * entrance
        c.scaleBy(x: scale, y: scale)
        if reach > 0 {
            for side in [-1.0, 1.0] {
                var hand = c
                hand.opacity = ease(reach * 2)
                let right = side > 0
                hand.translateBy(x: side * (34 + 38 * reach) + (right ? 6 * wave : 0),
                                 y: right ? 18 - 24 * reach + 15 * wave : 15 + 5 * wave)
                hand.rotate(by: .radians(right ? -0.5 + 0.45 * wave : 0))
                let palm = Path(ellipseIn: CGRect(x: -16, y: -14, width: 32, height: 28))
                hand.fill(palm, with: .linearGradient(Gradient(colors: [.white, Color(white: 0.72)]),
                    startPoint: CGPoint(x: 0, y: -14), endPoint: CGPoint(x: 0, y: 14)))
            }
        }
        c.translateBy(x: -50, y: -50)
        let gaze = CGPoint(x: -0.32 * reach, y: -cos(t * 10) * (1 - ease((t - 0.3) / 0.27)))
        FacePose(age: t, gaze: gaze, mood: mood, taps: 0, sinceTap: 10, tint: .pearl, small: false)
            .draw(in: &c)
    }

    private func drawRings(in context: GraphicsContext, center: CGPoint, time: Double) {
        var c = context
        c.translateBy(x: center.x, y: center.y)
        c.opacity = 0.72 * ease((0.84 - time) / 0.45)
        for ring in 0..<3 {
            let radius = 30 + 340 * time - Double(ring) * 55
            guard radius > 25 else { continue }
            var dots = Path()
            for index in 0..<640 {
                let angle = Double(index) * 2.39996 + Double(ring)
                let r = radius + 9 * sin(Double(index * index + ring) * 1.73)
                let y = r * sin(angle)
                guard abs(y) < 70 else { continue }
                let d = 0.55 + Double(index % 4) * 0.29
                dots.addEllipse(in: CGRect(x: r * cos(angle), y: y, width: d, height: d))
            }
            c.fill(dots, with: .color(.white))
        }
    }
}
