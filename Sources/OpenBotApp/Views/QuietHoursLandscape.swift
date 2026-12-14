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
                .overlay(Capsule().strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            Text(String(format: "%02d:00", value)).font(.caption.weight(.medium).monospacedDigit())
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("quietDay"))
                .updating($drag) { event, state, _ in
                    state = DragBoundary(start: start, hour: hour(at: event.location.x, width: width))
                }
                .onEnded { event in
                    let selected = hour(at: event.location.x, width: width)
                    if hours.autoAdapt { hours.autoAdapt = false }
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
                            Rectangle().fill(.white.opacity(0.9)).frame(width: 2).shadow(color: .black.opacity(0.25), radius: 2)
                                .offset(x: proxy.size.width * CGFloat(i) / 24)
                        }
                    }
                    if hours.enabled && (hours.startHour != hours.endHour || drag != nil) {
                        boundary(start: true, width: proxy.size.width)
                        boundary(start: false, width: proxy.size.width)
                    }
                }
            }.coordinateSpace(name: "quietDay").frame(height: 154)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 1))
                .accessibilityHidden(true)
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
            let rect = CGRect(origin: .zero, size: size)
            let top = night ? Color(red: 0.04, green: 0.08, blue: 0.19) : Color(red: 0.99, green: 0.95, blue: 0.88)
            let bottom = night ? Color(red: 0.16, green: 0.25, blue: 0.43) : Color(red: 1.0, green: 0.98, blue: 0.94)
            context.fill(Path(rect), with: .linearGradient(Gradient(colors: [top, bottom]),
                                                            startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            if night {
                for i in 0..<70 {
                    let x = w * CGFloat((i * 43) % 101) / 101
                    let y = h * CGFloat((i * i * 19 + 7) % 59) / 105
                    let r: CGFloat = i % 7 == 0 ? 2.6 : (i % 3 == 0 ? 1.8 : 1.1)
                    let alpha = 0.35 + 0.5 * Double((i * 37) % 10) / 10
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(alpha)))
                    if i % 7 == 0 {
                        context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 3, height: r * 3)), with: .color(.white.opacity(0.08)))
                    }
                }
            }
            for fraction: CGFloat in night ? [0.5] : [0.13, 0.84] {
                let x = fraction * w, y = night ? h * 0.27 : h * 0.46
                let color = night ? Color(red: 1, green: 0.94, blue: 0.76) : Color(red: 0.97, green: 0.72, blue: 0.32)
                let glow = Path(ellipseIn: CGRect(x: x - 90, y: y - 90, width: 180, height: 180))
                context.fill(glow, with: .radialGradient(Gradient(colors: [color.opacity(night ? 0.28 : 0.45), color.opacity(0)]),
                                                         center: CGPoint(x: x, y: y), startRadius: 8, endRadius: 90))
                let r: CGFloat = night ? 22 : 21
                let body = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                if night {
                    // True crescent: clip out an offset circle instead of painting over the glow.
                    var layer = context
                    layer.clip(to: Path(ellipseIn: CGRect(x: x + 9 - r * 1.05, y: y - 7 - r * 1.05, width: r * 2.1, height: r * 2.1)),
                               style: FillStyle(eoFill: true), options: .inverse)
                    layer.fill(body, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.97, blue: 0.85), color]),
                                                           startPoint: CGPoint(x: x - r, y: y - r), endPoint: CGPoint(x: x + r, y: y + r)))
                } else {
                    context.fill(body, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.84, blue: 0.5), color]),
                                                             startPoint: CGPoint(x: x, y: y - r), endPoint: CGPoint(x: x, y: y + r)))
                }
            }
            let hill = night ? Color(red: 0.30, green: 0.45, blue: 0.70) : Color(red: 0.80, green: 0.64, blue: 0.50)
            for layer in 0..<3 {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h))
                for step in 0...120 {
                    let x = CGFloat(step) / 120
                    let y = 0.60 + CGFloat(layer) * 0.13 + 0.07 * sin(x * 11 + CGFloat(layer) * 2.1) + 0.02 * sin(x * 27 + CGFloat(layer))
                    path.addLine(to: CGPoint(x: x * w, y: h * y))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                let a = (night ? 0.30 : 0.16) + Double(layer) * (night ? 0.12 : 0.07)
                context.fill(path, with: .linearGradient(Gradient(colors: [hill.opacity(a), hill.opacity(a * 0.5)]),
                                                         startPoint: CGPoint(x: 0, y: h * 0.55), endPoint: CGPoint(x: 0, y: h)))
            }
        }
    }
}
