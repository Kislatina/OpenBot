import AppKit
import OpenBotCore
import SwiftUI

extension ResidentAgent.Tint {
    var color: Color {
        switch self {
        case .pearl: Color(red: 0.66, green: 0.81, blue: 1)
        case .seafoam: Color(red: 0.22, green: 0.87, blue: 0.71)
        case .lilac: Color(red: 0.68, green: 0.53, blue: 1)
        case .apricot: Color(red: 1, green: 0.66, blue: 0.26)
        case .rose: Color(red: 1, green: 0.41, blue: 0.55)
        case .sky: Color(red: 0.18, green: 0.69, blue: 1)
        }
    }
}

enum AgentMood: String {
    case idle = "Ready"
    case working = "Working"
    case waiting = "Needs approval"
    case success = "Finished"
    case error = "Needs attention"
    case receiving = "Receiving images"

    var symbol: String {
        switch self {
        case .idle: "circle.dotted"
        case .working: "waveform"
        case .waiting: "hand.raised.fill"
        case .success: "checkmark"
        case .error: "exclamationmark"
        case .receiving: "arrow.down"
        }
    }

    var light: Color {
        switch self {
        case .idle: .secondary
        case .working: .cyan
        case .waiting: .orange
        case .success: .mint
        case .error: .red
        case .receiving: .indigo
        }
    }
}

extension AppState {
    func mood(for agent: ResidentAgent?) -> AgentMood {
        if let agent {
            guard let run = subagentRuns.first(where: { $0.parentChatID == agent.chatID }),
                  run.status == .running || residentMessages[agent.id]?.last?.subagentIDs.contains(run.id) == true else { return .idle }
            switch run.status {
            case .running: return .working
            case .failed: return .error
            case .completed: return .success
            case .cancelled: return .idle
            }
        }
        if pendingDirectChatHostApproval != nil || pendingDirectChatLoopApproval != nil { return .waiting }
        if isDirectChatResponding { return .working }
        if directChatMessages.last?.errorMessage != nil { return .error }
        if directChatMessages.last?.role == .assistant, directChatMessages.last?.content != "Stopped." { return .success }
        return .idle
    }

    func phase(for agent: ResidentAgent?) -> String {
        if let agent, let run = activeRun(for: agent) {
            return run.events.last?.title ?? "Starting…"
        }
        if agent == nil, isDirectChatResponding, let phase = directChatMessages.last(where: \.isWorking)?.activePhaseLabel {
            return phase
        }
        return mood(for: agent).rawValue
    }
}

// Read only the cursor position relative to this view. No global input monitor is installed.
@MainActor private final class FaceAnchor {
    weak var view: NSView?

    private var position = CGPoint.zero
    private var previousTime = ProcessInfo.processInfo.systemUptime
    var gaze: CGPoint {
        guard let view, let window = view.window else { return .zero }
        let point = view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let range = max(60, view.bounds.width * 1.15)
        let now = ProcessInfo.processInfo.systemUptime
        let follow = 1 - exp(-13 * (now - previousTime))
        previousTime = now
        position.x += (tanh((point.x - view.bounds.midX) / range) - position.x) * follow
        position.y += (tanh((view.bounds.midY - point.y) / range) - position.y) * follow
        return position
    }
}

private struct CursorAnchor: NSViewRepresentable {
    let anchor: FaceAnchor
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

/// A floating porcelain shell with a small magnetic halo and two independently moving fins.
struct AgentFace: View {
    var tint: ResidentAgent.Tint = .pearl
    var mood: AgentMood = .idle
    var size: CGFloat = 88
    var live = true
    var playful = false
    var onPull: (() -> Void)?
    @GestureState private var pull = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var anchor = FaceAnchor()
    @State private var appeared = Date.now
    @State private var touched = Date.distantPast
    @State private var taps = 0

    var body: some View {
        let moving = live && !reduced
        TimelineView(.animation(minimumInterval: size > 40 ? 1/40 : 1/18, paused: !moving)) { clock in
            let now = clock.date
            let elapsed = moving ? now.timeIntervalSince(appeared) : 3
            let sinceTap = now.timeIntervalSince(touched)
            let pose = FacePose(age: elapsed, gaze: moving ? anchor.gaze : .zero,
                                mood: mood, taps: taps, sinceTap: moving ? sinceTap : 10,
                                tint: tint, small: size < 38)
            Canvas { context, bounds in
                context.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
                pose.draw(in: &context)
            }
        }
        .frame(width: size, height: size)
        .background { if moving { CursorAnchor(anchor: anchor).allowsHitTesting(false) } }
        .contentShape(Circle())
        .rotationEffect(.degrees(reduced ? 0 : min(24, max(-24, pull.width * 0.6))))
        .offset(x: reduced ? 0 : 14 * tanh(pull.width / 40),
                y: reduced ? 0 : 12 * tanh(pull.height / 40))
        .animation(reduced ? nil : .spring(duration: 0.35, bounce: 0.42), value: pull == .zero)
        .onTapGesture { react() }
        .simultaneousGesture(DragGesture(minimumDistance: 8)
            .updating($pull) { event, offset, _ in offset = event.translation }
            .onEnded { event in
                react()
                if event.translation.height > 32 { onPull?() }
            })
        .allowsHitTesting(playful)
        .accessibilityLabel("Agent, \(mood.rawValue)")
        .accessibilityHint(playful ? "Tap to play" : "")
        .onChange(of: mood) { appeared = .now }
    }

    private func react() {
        let now = Date.now
        taps = now.timeIntervalSince(touched) < 1.25 ? taps % 3 + 1 : 1
        touched = now
    }
}

private struct FacePose {
    let age: Double
    let gaze: CGPoint
    let mood: AgentMood
    let taps: Int
    let sinceTap: Double
    let tint: ResidentAgent.Tint
    let small: Bool

    func draw(in c: inout GraphicsContext) {
        let t = age + Double(ResidentAgent.Tint.allCases.firstIndex(of: tint) ?? 0) * 1.7
        let busy = mood == .working || mood == .receiving
        let dizzy = taps == 3 && sinceTap < 1.9
        let annoyed = taps == 2 && sinceTap < 1.15
        let pop = max(0, 1 - age / 1.5)
        let happy = mood == .success && age < 1.8
        let kick = exp(-5 * sinceTap) * sin(21 * sinceTap)
        let tremor = dizzy ? sin(sinceTap * 13) * 0.23 : 0
        let tilt = tremor + kick * 0.4 + gaze.x * 0.085 + sin(t * 2.2) * 0.034
        let hop = happy ? -abs(sin(age * 8)) * pop * 10 : sin(t * (busy ? 5 : 2.6)) * 2.2
        let shake = mood == .error ? sin(age * 31) * pop * 5 : 0
        let pulse = sin(t * 5) * 0.09
        let ink = Color(red: 0.035, green: 0.055, blue: 0.11)
        let accent = annoyed || dizzy ? Color.purple : (mood == .idle ? tint.color : mood.light)
        let base = tint.color
        let origin = CGPoint.zero
        c.translateBy(x: 50 + gaze.x * 2 + shake, y: 51 + hop + kick * 5)
        c.rotate(by: .radians(tilt))
        if small { c.scaleBy(x: 1.14, y: 1.14) }
        c.scaleBy(x: 1 + kick * 0.13, y: 1 - kick * 0.17)
        func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path {
            Path(ellipseIn: CGRect(x: x - w/2, y: y - h/2, width: w, height: h))
        }
        c.fill(oval(0, 0, 104, 104), with: .radialGradient(
            Gradient(colors: [accent.opacity(0.65 + pulse), accent.opacity(0)]),
            center: origin, startRadius: 16, endRadius: small ? 40 : 48))
        if !small && busy {
            for i in 0..<18 {
                let fraction = (t * 0.72 + Double(i) / 18).truncatingRemainder(dividingBy: 1)
                let y = mood == .receiving ? 80 * fraction - 40 : 40 - 80 * fraction
                let x = (i.isMultiple(of: 2) ? -1.0 : 1.0) * (40 + 4 * sin(t * 3 + Double(i)))
                c.fill(oval(x, y, 2, 4), with: .color(accent.opacity(0.9 * sin(.pi * fraction))))
            }
        }
        if !small {
            for sign in [-1.0, 1.0] {
                var fin = c
                let wave = sign > 0 && age < 1.5 ? pop * (19 + 10 * sin(age * 16)) : 0
                fin.translateBy(x: sign * (40 + 2 * cos(t * 3)), y: 13 + 3 * sin(t * 3 + sign) - wave)
                fin.rotate(by: .radians(sign * (0.52 + wave * 0.048)))
                fin.fill(oval(0, 0, 11, 19), with: .linearGradient(Gradient(colors: [.white, base]),
                    startPoint: CGPoint(x: -3, y: -8), endPoint: CGPoint(x: 4, y: 10)))
            }
        }
        // Asymmetric dome with a flatter lower rim.
        var shell = Path()
        shell.move(to: CGPoint(x: -35, y: 5))
        shell.addCurve(to: CGPoint(x: 0, y: -32), control1: CGPoint(x: -35, y: -17), control2: CGPoint(x: -21, y: -32))
        shell.addCurve(to: CGPoint(x: 35, y: 5), control1: CGPoint(x: 21, y: -32), control2: CGPoint(x: 35, y: -17))
        shell.addCurve(to: CGPoint(x: 0, y: 32), control1: CGPoint(x: 35, y: 27), control2: CGPoint(x: 21, y: 32))
        shell.addCurve(to: CGPoint(x: -35, y: 5), control1: CGPoint(x: -21, y: 32), control2: CGPoint(x: -35, y: 27))
        let sheen = tint == .pearl ? Color.white : base.opacity(0.88)
        c.fill(shell, with: .radialGradient(Gradient(colors: [.white, sheen, base, base.mix(with: ink, by: 0.47)]),
            center: CGPoint(x: -10, y: -23), startRadius: 0, endRadius: 61))
        c.stroke(shell, with: .color(.white.opacity(0.4)), lineWidth: 0.8)
        c.fill(oval(-13, -22, 12, 4), with: .color(.white.opacity(0.5)))
        if !small {
            var halo = c
            halo.translateBy(x: -3, y: -38 + sin(t * 3.2) * 1.5)
            halo.rotate(by: .radians(-0.15 - tilt * 0.45))
            halo.stroke(oval(0, 0, 25, 6), with: .color(accent), lineWidth: 2.7)
            let angle = t * (busy ? 6 : 1.8)
            halo.fill(oval(13 * cos(angle), 3 * sin(angle), 5, 5), with: .color(.white))
        }

        let blinkTime = t.truncatingRemainder(dividingBy: 4.65)
        let blink = min(1, abs(blinkTime - 2.1) * 10, abs(blinkTime - 2.42) * 15)
        let scan = busy ? 4 * sin(t * 4) : 0
        let dx = gaze.x * (busy ? 5 : 10) + scan
        let dy = gaze.y * 7 + (busy ? 5.0 : 2.0)
        for side in [-1.0, 1.0] {
            var eye = c
            eye.translateBy(x: dx + side * 11, y: dy)
            if dizzy || happy {
                if dizzy {
                    eye.rotate(by: .radians(sinceTap * 9))
                    eye.stroke(oval(0, 0, 11, 11), with: .color(ink), lineWidth: 2.4)
                    eye.fill(oval(2, 0, 4, 4), with: .color(ink))
                } else {
                    var path = Path()
                    path.move(to: CGPoint(x: -5, y: 1))
                    path.addQuadCurve(to: CGPoint(x: 5, y: 1), control: CGPoint(x: 0, y: -8))
                    eye.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            } else {
                let worried = mood == .error || mood == .waiting
                let height = max(2.2, (annoyed ? 5 : worried ? 10 : 16) * blink * (sinceTap < 0.15 ? 0.12 : 1))
                eye.rotate(by: .radians(side * (annoyed ? -0.34 : worried ? 0.36 : 0)))
                eye.fill(Path(roundedRect: CGRect(x: -4.7, y: -height / 2, width: 9.4, height: height),
                              cornerRadius: 4.7), with: .color(ink))
                if height > 10 { eye.fill(oval(-1, -3, 2.5, 3), with: .color(.white.opacity(0.84))) }
            }
            if !small { eye.fill(oval(9 * side, 8, 7, 3), with: .color(.pink.opacity(0.23))) }
        }
        if !small && (happy || dizzy || sinceTap < 0.6) {
            for i in 0..<8 {
                let d = Double(i)
                let a = d * .pi / 4 + t * 1.7
                let r = 39 + 5 * sin(t * 6 + d)
                c.fill(oval(r * cos(a), r * sin(a), 3, 3), with: .color(i.isMultiple(of: 2) ? accent : .orange))
            }
        }
    }
}
