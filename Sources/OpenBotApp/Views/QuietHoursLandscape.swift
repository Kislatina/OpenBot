import OpenBotCore
import SwiftUI

struct QuietHoursLandscape: View {
    @Binding var hours: QuietHoursConfig
    @GestureState private var drag: DragBoundary?

    private struct DragBoundary {
        let start: Bool
        let hour: Int
    }

    private var preview: QuietHoursConfig {
        var value = hours
        if let drag {
            if drag.start { value.startHour = drag.hour }
            else { value.endHour = drag.hour }
        }
        return value
    }

    private func boundary(start: Bool, width: CGFloat) -> some View {
        let value = start ? preview.startHour : preview.endHour
        let offset = CGFloat((value + 8) % 24) / 24 * width
        let distance = abs((preview.startHour + 8) % 24 - (preview.endHour + 8) % 24)
        let stagger = CGFloat(distance) * width / 24 < 65
        return VStack(spacing: 4) {
            OBImage(name: "pause.fill", size: 11).font(.caption2)
                .foregroundStyle(.black.opacity(0.65))
                .frame(width: 19, height: 38)
                .background(.white, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            Text(String(format: "%02d:00", value)).font(.caption.weight(.medium).monospacedDigit())
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("quietDay"))
                .updating($drag) { event, state, _ in
                    state = DragBoundary(start: start, hour: hour(at: event.location.x, width: width))
                }
                .onEnded { event in
                    let selected = hour(at: event.location.x, width: width)
                    if start { hours.startHour = selected }
                    else { hours.endHour = selected }
                }
        )
        .position(x: min(width - 26, max(26, offset)), y: stagger ? (start ? 39 : 113) : 85)
    }

    private func hour(at x: CGFloat, width: CGFloat) -> Int {
        hour(min(23, max(0, Int((x * 24 / max(1, width)).rounded()))))
    }

    // The day starts at 16:00 so a typical overnight interval is continuous.
    private func hour(_ offset: Int) -> Int { (offset + 16) % 24 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                landscape(night: false)
                landscape(night: true)
                    .mask {
                        HStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { i in
                                Rectangle().opacity(preview.isQuiet(atHour: hour(i)) ? 1 : 0)
                            }
                        }
                    }
                GeometryReader { proxy in
                    ForEach(0..<24, id: \.self) { i in
                        if preview.isQuiet(atHour: hour(i)) != preview.isQuiet(atHour: hour(i) - 1) {
                            Rectangle().fill(.white.opacity(0.82)).frame(width: 2)
                                .offset(x: proxy.size.width * CGFloat(i) / 24)
                        }
                    }
                    if hours.enabled && (hours.startHour != hours.endHour || drag != nil) {
                        boundary(start: true, width: proxy.size.width)
                        boundary(start: false, width: proxy.size.width)
                    }
                }
            }.coordinateSpace(name: "quietDay").frame(height: 154).accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { i in
                    Rectangle().fill(.secondary.opacity(0.35)).frame(width: 1, height: i % 4 == 2 ? 8 : 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { index in
                    Text(String(format: "%02d:00", hour(2 + index * 4)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }.padding(.vertical, 6)
        }
    }

    private func landscape(night: Bool) -> some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky = night ? Color(red: 0.075, green: 0.14, blue: 0.25) : Color(red: 0.995, green: 0.972, blue: 0.93)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(sky))
            if night {
                for i in 0..<62 {
                    let x = w * CGFloat((i * 43) % 101) / 101
                    let y = h * CGFloat((i * i * 19 + 7) % 59) / 110
                    let r: CGFloat = i % 4 == 0 ? 2.4 : 1.4
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(0.76)))
                }
            }
            for fraction: CGFloat in night ? [0.5] : [0.13, 0.84] {
                let x = fraction * w, y = night ? h * 0.27 : h * 0.48
                let color = night ? Color(red: 1, green: 0.95, blue: 0.80) : Color(red: 0.96, green: 0.76, blue: 0.42)
                for radius: CGFloat in [54, 39, 21] {
                    context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)),
                                 with: .color(color.opacity(radius == 21 ? 1 : 0.09)))
                }
                if night {
                    context.fill(Path(ellipseIn: CGRect(x: x - 9, y: y - 28, width: 39, height: 39)), with: .color(sky))
                }
            }
            let hill = night ? Color(red: 0.26, green: 0.39, blue: 0.60) : Color(red: 0.79, green: 0.67, blue: 0.56)
            for layer in 0..<3 {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h))
                for step in 0...100 {
                    let x = CGFloat(step) / 100
                    let y = 0.59 + CGFloat(layer) * 0.135 + 0.075 * sin(x * 13 + CGFloat(layer) * 2)
                    path.addLine(to: CGPoint(x: x * w, y: h * y))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                context.fill(path, with: .color(hill.opacity(night ? 0.38 : 0.20)))
            }
        }
    }
}
