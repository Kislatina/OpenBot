import AppKit
import OpenBotCore
import SwiftUI

extension ResidentAgent.Tint {
    var color: Color {
        switch self {
        case .pearl: Color(red: 0.66, green: 0.81, blue: 1)
        case .seafoam: Color(red: 0.30, green: 0.78, blue: 0.69)
        case .lilac: Color(red: 0.59, green: 0.42, blue: 0.97)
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
        let range = max(100, view.bounds.width * 1.55)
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

/// A matte disk. Expression comes from eye shape, gaze and head movement.
struct AgentFace: View {
    var tint: ResidentAgent.Tint = .pearl
    var mood: AgentMood = .idle
    var size: CGFloat = 88
    var live = true
    var playful = false
    var greetingStart: Date?
    var onPull: (() -> Void)?
    @GestureState private var pull = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var anchor = FaceAnchor()
    @State private var appeared = Date.now
    @State private var touched = Date.distantPast
    @State private var taps = 0

    var body: some View {
        let moving = live && !reduced
        let margin = greetingStart == nil ? 0 : size * 0.3
        TimelineView(.animation(minimumInterval: greetingStart == nil ? (size > 40 ? 1/48 : 1/24) : nil, paused: !moving)) { clock in
            let now = clock.date
            let elapsed = moving ? max(0, now.timeIntervalSince(appeared)) : 3
            let sinceTap = max(0, now.timeIntervalSince(touched))
            let pose = FacePose(age: elapsed, gaze: moving ? anchor.gaze : .zero,
                                mood: mood, taps: taps, sinceTap: moving ? sinceTap : 10,
                                tint: tint, small: size < 18)
            let greeting = moving ? greetingStart.map { now.timeIntervalSince($0) } : nil
            Canvas { context, _ in
                context.translateBy(x: margin, y: margin)
                context.scaleBy(x: size / 100, y: size / 100)
                pose.draw(in: &context, greeting: greeting)
            }
            .padding(-margin)
        }
        .frame(width: size, height: size)
        .background { if moving { CursorAnchor(anchor: anchor).allowsHitTesting(false) } }
        .contentShape(Circle())
        .rotationEffect(.degrees(reduced ? 0 : min(24, max(-24, pull.width * 0.6))))
        .offset(x: reduced ? 0 : 9 * tanh(pull.width / 40),
                y: reduced ? 0 : 8 * tanh(pull.height / 40))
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

    private func drawHands(in context: GraphicsContext, time: Double, base: Color, bottom: Color) {
        guard time > 0.12, time < 1.65 else { return }
        func ease(_ value: Double) -> Double {
            let t = min(1, max(0, value))
            return t * t * (3 - 2 * t)
        }
        let reach = ease((time - 0.12) / 0.27) * ease((1.65 - time) / 0.3)
        let lift = ease((time - 0.2) / 0.32) * ease((1.47 - time) / 0.3)
        let wave = sin(16 * (time - 0.5)) * lift
        for side in [-1.0, 1.0] {
            var hand = context
            let raised = side > 0 ? lift : 0
            let wrist = CGPoint(x: side * (32 + 21 * reach), y: 22 - 28 * raised)
            var arm = Path()
            arm.move(to: CGPoint(x: side * 33, y: 12))
            arm.addQuadCurve(to: wrist, control: CGPoint(x: side * (42 + 12 * reach), y: 28 - 13 * raised))
            hand.stroke(arm, with: .color(bottom), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            hand.translateBy(x: wrist.x, y: wrist.y)
            hand.rotate(by: .radians(side * 0.45 + raised * (0.53 * wave - 0.35)))
            var mitten = Path(roundedRect: CGRect(x: -8, y: -19, width: 16, height: 23), cornerRadius: 8)
            mitten.addEllipse(in: CGRect(x: -7 * side - 4, y: -10, width: 8, height: 10))
            hand.fill(mitten, with: .linearGradient(Gradient(colors: [base, bottom]),
                startPoint: CGPoint(x: 0, y: -19), endPoint: CGPoint(x: 0, y: 4)))
        }
    }

    func draw(in c: inout GraphicsContext, greeting: Double?) {
        let working = mood == .working || mood == .receiving
        let startled = sinceTap < 0.14
        let annoyed = taps == 2 && sinceTap < 1.05
        let dizzy = taps == 3 && sinceTap < 1.55
        let energy = max(0, 1 - age / 0.9)
        let recoil = exp(-8 * sinceTap) * sin(21 * sinceTap)
        let wobble = dizzy ? sin(13 * sinceTap) * (1 - sinceTap / 1.55) : 0
        let nod = mood == .success ? -sin(age * 8) * energy * 5 : 0
        let shake = mood == .error ? sin(age * 26) * energy * 4 : 0
        c.translateBy(x: 50 + shake, y: 50 + nod + 3 * recoil)

        let disk = Path(ellipseIn: CGRect(x: -47, y: -47, width: 94, height: 94))
        let base = tint == .pearl ? Color(white: 0.91) : tint.color
        let bottom: Color
        switch mood {
        case .working, .receiving: bottom = base.mix(with: .init(red: 0.28, green: 0.68, blue: 0.94), by: 0.78)
        case .error: bottom = base.mix(with: .red, by: 0.4)
        case .waiting: bottom = base.mix(with: .orange, by: 0.55)
        default: bottom = base.mix(with: .black, by: tint == .pearl ? 0.15 : 0.06)
        }
        if let greeting { drawHands(in: c, time: greeting, base: base, bottom: bottom) }
        c.fill(disk, with: .linearGradient(Gradient(colors: [base, base, bottom]),
            startPoint: CGPoint(x: 15, y: -47), endPoint: CGPoint(x: -10, y: 47)))

        // Move the pair together, narrowing the far eye as it rounds the edge.
        let phase = age + Double(ResidentAgent.Tint.allCases.firstIndex(of: tint) ?? 0) * 0.73
        let blinkTime = phase.truncatingRemainder(dividingBy: 5.2)
        let blink = min(1, abs(blinkTime - 1.83) * 11, abs(blinkTime - 4.93) * 13)
        let scan = working ? 6 * tanh(2 * sin(age * 3.2)) : 0
        let lookX = gaze.x * (working ? 12 : 20) + scan
        let lookY = gaze.y * (working ? 9 : 15) + (working ? 6 : 1)
        let worried = mood == .error || mood == .waiting
        let squint = mood == .success && age < 0.38
        let eyeHeight: CGFloat = startled || squint ? 4 : annoyed ? 11 : worried ? 13 : 25
        let height = max(4, eyeHeight * blink)
        c.rotate(by: .radians(gaze.x * 0.09 + 0.3 * recoil + 0.32 * wobble))
        for side in [-1.0, 1.0] {
            var eye = c
            let separation = 13 - abs(lookX) * 0.1
            let width = (small ? 16.0 : 13.0) - max(0, side * lookX) * 0.19
            eye.translateBy(x: lookX + side * separation, y: lookY + wobble * side * 4)
            eye.rotate(by: .radians(side * (annoyed ? -0.29 : worried ? 0.25 : 0)))
            let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
            eye.fill(Path(roundedRect: rect, cornerRadius: min(height, width) * 0.44), with: .color(.black))
        }
    }
}
