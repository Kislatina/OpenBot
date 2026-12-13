import AppKit
import OpenBotCore
import SwiftUI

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

/// Every surface uses the same silhouette, expression and eye placement.
struct AgentFace: View {
    var agent: ResidentAgent?
    @AppStorage("chiefAvatar") private var chiefAvatar = ""
    @AppStorage("chiefTint") private var chiefTint = ResidentAgent.Tint.pearl
    var mood: AgentMood = .idle
    var size: CGFloat = 88
    var live = true
    var monochrome = false
    var playful = false
    var handsSince: Date?
    var onPull: (() -> Void)?
    @GestureState private var pull = CGSize.zero
    @OBReducedMotion private var reduced
    @State private var anchor = FaceAnchor()
    @State private var appeared = Date.now
    @State private var touched = Date.distantPast
    @State private var taps = 0

    var body: some View {
        let moving = live && !reduced
        let tint = agent?.tint ?? chiefTint
        let shape = AvatarGeometry.load(agent == nil ? chiefAvatar : agent?.avatarJSON)
        TimelineView(.animation(minimumInterval: size > 40 ? 1/48 : 1/24, paused: !moving)) { clock in
            let now = clock.date
            let elapsed = moving ? max(0, now.timeIntervalSince(appeared)) : 3
            let sinceTap = max(0, now.timeIntervalSince(touched))
            let pose = FacePose(age: elapsed, gaze: moving ? anchor.gaze : .zero,
                                mood: mood, taps: taps, sinceTap: moving ? sinceTap : 10,
                                tint: tint, shape: shape, small: size < 18)
            let hands = moving ? handsSince.flatMap { FacePose.Hands(elapsed: now.timeIntervalSince($0)) } : nil
            Canvas { context, bounds in
                context.translateBy(x: (bounds.width - size) / 2, y: 0)
                context.scaleBy(x: size / 100, y: size / 100)
                pose.draw(in: &context, hands: hands, monochrome: monochrome)
            }
            .padding(.horizontal, hands == nil ? 0 : -size * 0.32)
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
    let shape: AvatarGeometry?
    let small: Bool

    struct Hands {
        let elapsed: TimeInterval

        init?(elapsed: TimeInterval) {
            guard (0..<1.36).contains(elapsed) else { return nil }
            self.elapsed = elapsed
        }

        func draw(in context: inout GraphicsContext, shading: GraphicsContext.Shading) {
            func ease(_ value: Double) -> Double {
                let t = min(1, max(0, value))
                return t * t * (3 - 2 * t)
            }
            let reveal = ease(elapsed / 0.18) * ease((1.36 - elapsed) / 0.24)
            let lift = ease((elapsed - 0.18) / 0.24) * ease((1.12 - elapsed) / 0.24)
            let wave = sin((elapsed - 0.42) * 20) * lift
            let reach = 30 + 24 * reveal
            let radius = 13 * reveal
            let centers = [
                CGPoint(x: -reach, y: 32),
                CGPoint(x: reach + 10 * lift + 3 * wave, y: 32 - 46 * lift + 10 * wave)
            ]
            for center in centers {
                let palm = CGRect(x: center.x - radius, y: center.y - radius,
                                  width: 2 * radius, height: 2 * radius)
                context.fill(Path(ellipseIn: palm), with: shading)
            }
        }
    }

    func draw(in c: inout GraphicsContext, hands: Hands? = nil, monochrome: Bool = false) {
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

        let disk = shape?.outline ?? Path(ellipseIn: CGRect(x: -47, y: -47, width: 94, height: 94))
        let base = monochrome ? Color(white: 0.58) : tint.chatColor
        let bottom: Color
        switch mood {
        case .working, .receiving: bottom = base.mix(with: .init(red: 0.28, green: 0.68, blue: 0.94), by: 0.78)
        case .error: bottom = base.mix(with: .red, by: 0.4)
        case .waiting: bottom = base.mix(with: .orange, by: 0.55)
        default: bottom = base.mix(with: .black, by: tint == .pearl ? 0.15 : 0.06)
        }
        let shading = GraphicsContext.Shading.linearGradient(Gradient(colors: [base, base, bottom]),
            startPoint: CGPoint(x: 15, y: -47), endPoint: CGPoint(x: -10, y: 47))
        hands?.draw(in: &c, shading: shading)
        c.fill(disk, with: shading)

        // Move the pair together, narrowing the far eye as it rounds the edge.
        let phase = age + Double(ResidentAgent.Tint.allCases.firstIndex(of: tint) ?? 0) * 0.73
        let blinkTime = phase.truncatingRemainder(dividingBy: 5.2)
        let blink = min(1, abs(blinkTime - 1.83) * 11, abs(blinkTime - 4.93) * 13)
        let scan = working ? 6 * tanh(2 * sin(age * 3.2)) : 0
        if let shape {
            let eyes = shape.eyes
            let dx = max(-1, min(1, gaze.x + scan / 8))
            let dy = gaze.y
            let scale = eyes.scale
            let x = eyes.x - 50 + dx * (dx < 0 ? shape.range.left : shape.range.right) * 1.5 * scale
            let y = eyes.y - 50 + dy * (dy < 0 ? shape.range.up : shape.range.down) * 1.1 * scale
            let height = max(2, (startled || annoyed ? 5 : 13) * scale * blink)
            for side in [-1.0, 1.0] {
                let rect = CGRect(x: x + side * eyes.spacing / 2 - 2.5 * scale, y: y - height / 2,
                                  width: 5 * scale, height: height)
                c.fill(Path(roundedRect: rect, cornerRadius: 2.5 * scale), with: .color(.black))
            }
            return
        }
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

/// Static exports use the same pose as the sidebar, without timers or cursor sampling.
struct ChiefPortrait: Equatable {
    let avatar: String
    let tint: ResidentAgent.Tint

    static var saved: Self {
        let defaults = UserDefaults.standard
        return Self(avatar: defaults.string(forKey: "chiefAvatar") ?? "",
                    tint: defaults.string(forKey: "chiefTint").flatMap(ResidentAgent.Tint.init(rawValue:)) ?? .pearl)
    }

    @MainActor func render(telegram: Bool) -> NSImage? {
        let pose = FacePose(age: 3, gaze: .zero, mood: .idle, taps: 0, sinceTap: 10, tint: tint,
                            shape: AvatarGeometry.load(avatar), small: false)
        let drawing = Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
            pose.draw(in: &context)
        }
        .frame(width: 920, height: 920)
        .frame(width: 1024, height: 1024)
        .background(telegram ? Color(white: 0.13) : Color.clear)
        let renderer = ImageRenderer(content: drawing)
        renderer.scale = 1
        return renderer.nsImage
    }
}
