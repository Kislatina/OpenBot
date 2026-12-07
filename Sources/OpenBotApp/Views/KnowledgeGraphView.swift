import OpenBotCore
import SwiftUI

// MARK: - Force-directed simulation

/// Небольшая d3-подобная физика: отталкивание узлов, пружины по связям и мягкая гравитация к центру.
@MainActor
@Observable
final class ForceGraphSimulation {
    private(set) var positions: [String: CGPoint] = [:]

    @ObservationIgnored private var velocities: [String: CGVector] = [:]
    @ObservationIgnored private var nodeIDs: [String] = []
    @ObservationIgnored private var links: [(String, String)] = []
    @ObservationIgnored private(set) var alpha: Double = 1
    @ObservationIgnored private(set) var ticksSinceReset: Int = 0
    @ObservationIgnored var pinnedID: String?

    private let repulsion: Double = 520
    private let linkDistance: Double = 125
    private let linkStrength: Double = 0.5
    private let gravity: Double = 0.06
    private let velocityDecay: Double = 0.6
    private let alphaDecay: Double = 0.0228
    private let alphaMin: Double = 0.002

    var isSettled: Bool { alpha < alphaMin }

    func sync(with graph: MemoryKnowledgeGraph) {
        let ids = graph.notes.map(\.id)
        let idSet = Set(ids)
        let isFirstLayout = positions.isEmpty

        var next: [String: CGPoint] = [:]
        for (index, id) in ids.enumerated() {
            if let existing = positions[id] {
                next[id] = existing
            } else {
                // Спираль по золотому углу — ровный стартовый разброс без хаоса.
                let angle = Double(index) * 2.399963
                let radius = 36.0 * sqrt(Double(index) + 1)
                next[id] = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            }
        }
        positions = next
        velocities = velocities.filter { idSet.contains($0.key) }
        nodeIDs = ids
        links = graph.edges
            .filter { idSet.contains($0.sourceID) && idSet.contains($0.targetID) && $0.sourceID != $0.targetID }
            .map { ($0.sourceID, $0.targetID) }
        ticksSinceReset = 0
        alpha = 1

        // При первом показе прогреваем раскладку заранее, чтобы граф не «взрывался» на глазах.
        if isFirstLayout && ids.count <= 400 {
            for _ in 0..<140 { tick() }
        }
    }

    func reheat(_ value: Double) {
        alpha = max(alpha, value)
    }

    func move(_ id: String, to point: CGPoint) {
        positions[id] = point
        velocities[id] = .zero
    }

    func scramble() {
        var next: [String: CGPoint] = [:]
        for id in nodeIDs {
            let angle = Double.random(in: 0..<(2 * .pi))
            let radius = Double.random(in: 40...260)
            next[id] = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }
        positions = next
        velocities = [:]
        ticksSinceReset = 0
        alpha = 1
    }

    func tick() {
        guard !isSettled, !nodeIDs.isEmpty else { return }
        let count = nodeIDs.count
        var xs = nodeIDs.map { Double(positions[$0]?.x ?? 0) }
        var ys = nodeIDs.map { Double(positions[$0]?.y ?? 0) }
        var vxs = nodeIDs.map { Double(velocities[$0]?.dx ?? 0) }
        var vys = nodeIDs.map { Double(velocities[$0]?.dy ?? 0) }
        var index: [String: Int] = [:]
        for (i, id) in nodeIDs.enumerated() { index[id] = i }

        // Пружины по связям.
        for (source, target) in links {
            guard let s = index[source], let t = index[target] else { continue }
            var dx = (xs[t] + vxs[t]) - (xs[s] + vxs[s])
            var dy = (ys[t] + vys[t]) - (ys[s] + vys[s])
            if dx == 0 && dy == 0 { dx = 0.01; dy = 0.01 }
            let length = sqrt(dx * dx + dy * dy)
            let k = (length - linkDistance) / length * alpha * linkStrength
            dx *= k
            dy *= k
            vxs[t] -= dx * 0.5
            vys[t] -= dy * 0.5
            vxs[s] += dx * 0.5
            vys[s] += dy * 0.5
        }

        // Отталкивание всех узлов друг от друга.
        if count > 1 {
            for i in 0..<(count - 1) {
                for j in (i + 1)..<count {
                    var dx = xs[j] - xs[i]
                    var dy = ys[j] - ys[i]
                    if dx == 0 && dy == 0 {
                        dx = Double.random(in: -1...1)
                        dy = Double.random(in: -1...1)
                    }
                    let l2 = max(dx * dx + dy * dy, 36)
                    let w = -repulsion * alpha / l2
                    vxs[i] += dx * w
                    vys[i] += dy * w
                    vxs[j] -= dx * w
                    vys[j] -= dy * w
                }
            }
        }

        // Гравитация к центру + интегрирование.
        for i in 0..<count {
            vxs[i] += -xs[i] * gravity * alpha
            vys[i] += -ys[i] * gravity * alpha
            vxs[i] *= velocityDecay
            vys[i] *= velocityDecay
            if nodeIDs[i] == pinnedID {
                vxs[i] = 0
                vys[i] = 0
            } else {
                xs[i] += vxs[i]
                ys[i] += vys[i]
            }
        }

        var nextPositions: [String: CGPoint] = [:]
        var nextVelocities: [String: CGVector] = [:]
        for (i, id) in nodeIDs.enumerated() {
            nextPositions[id] = CGPoint(x: xs[i], y: ys[i])
            nextVelocities[id] = CGVector(dx: vxs[i], dy: vys[i])
        }
        positions = nextPositions
        velocities = nextVelocities
        alpha *= (1 - alphaDecay)
        ticksSinceReset += 1
    }
}

// MARK: - Graph view

struct KnowledgeGraphCanvasView: View {
    let graph: MemoryKnowledgeGraph
    @Binding var selectedNoteID: String?
    var onOpenNote: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var sim = ForceGraphSimulation()
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var hoveredID: String?
    @State private var dragMode: DragMode?
    @State private var canvasSize: CGSize = .zero
    @State private var userAdjustedViewport = false

    private enum DragMode: Equatable {
        case pan(start: CGSize)
        case node(String)
    }

    private static let palette: [Color] = [
        Color(red: 0.46, green: 0.58, blue: 1.00), // индиго
        Color(red: 0.72, green: 0.48, blue: 1.00), // фиолетовый
        Color(red: 0.24, green: 0.84, blue: 0.78), // бирюзовый
        Color(red: 1.00, green: 0.45, blue: 0.62), // розовый
        Color(red: 1.00, green: 0.73, blue: 0.32), // янтарный
        Color(red: 0.46, green: 0.86, blue: 0.50), // зелёный
        Color(red: 0.38, green: 0.78, blue: 1.00), // голубой
    ]

    // MARK: Derived data

    private struct Derived {
        var notes: [String: MemoryNote] = [:]
        var degree: [String: Int] = [:]
        var incoming: [String: Int] = [:]
        var groupOf: [String: String] = [:]
        var groups: [String] = []
        var groupCounts: [String: Int] = [:]
        var adjacency: [String: Set<String>] = [:]
    }

    private var derived: Derived {
        var d = Derived()
        for note in graph.notes {
            d.notes[note.id] = note
            let group = Self.groupName(for: note)
            d.groupOf[note.id] = group
            d.groupCounts[group, default: 0] += 1
        }
        d.groups = d.groupCounts.keys.sorted()
        for edge in graph.edges where d.notes[edge.sourceID] != nil && d.notes[edge.targetID] != nil {
            d.degree[edge.sourceID, default: 0] += 1
            d.degree[edge.targetID, default: 0] += 1
            d.incoming[edge.targetID, default: 0] += 1
            d.adjacency[edge.sourceID, default: []].insert(edge.targetID)
            d.adjacency[edge.targetID, default: []].insert(edge.sourceID)
        }
        return d
    }

    private static func groupName(for note: MemoryNote) -> String {
        let parts = note.id.split(separator: "/")
        if parts.count > 1 { return parts.dropLast().joined(separator: "/") }
        let folder = note.fileURL.deletingLastPathComponent().lastPathComponent
        return folder.isEmpty ? "Vault" : folder
    }

    private func color(for id: String, in d: Derived) -> Color {
        guard let group = d.groupOf[id], let idx = d.groups.firstIndex(of: group) else { return Self.palette[0] }
        return Self.palette[idx % Self.palette.count]
    }

    private func baseRadius(for id: String, in d: Derived) -> CGFloat {
        7 + CGFloat(sqrt(Double(d.degree[id] ?? 0))) * 3.4
    }

    private var isDark: Bool { colorScheme == .dark }

    // MARK: Coordinates

    private func toScreen(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + offset.width + p.x * scale,
                y: size.height / 2 + offset.height + p.y * scale)
    }

    private func toWorld(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: (p.x - size.width / 2 - offset.width) / scale,
                y: (p.y - size.height / 2 - offset.height) / scale)
    }

    private func hitTest(_ point: CGPoint) -> String? {
        let d = derived
        var best: (String, CGFloat)?
        for (id, world) in sim.positions {
            let p = toScreen(world, canvasSize)
            let dist = hypot(p.x - point.x, p.y - point.y)
            let r = max(baseRadius(for: id, in: d) * scale, 6) + 6
            if dist <= r, dist < (best?.1 ?? .infinity) { best = (id, dist) }
        }
        return best?.0
    }

    // MARK: Body

    var body: some View {
        let d = derived
        let positions = sim.positions
        let focusID = hoveredID ?? selectedNoteID
        let focusSet: Set<String>? = focusID.map { (d.adjacency[$0] ?? []).union([$0]) }

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: focusID == nil)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                drawBackground(&ctx, size: size)
                drawEdges(&ctx, size: size, d: d, positions: positions, focusID: focusID, time: time)
                drawNodes(&ctx, size: size, d: d, positions: positions, focusID: focusID, focusSet: focusSet, time: time)
                drawLabels(&ctx, size: size, d: d, positions: positions, focusID: focusID, focusSet: focusSet)
            }
        }
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .simultaneousGesture(magnifyGesture)
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                guard dragMode == nil else { return }
                let hit = hitTest(point)
                if hit != hoveredID {
                    withAnimation(.easeOut(duration: 0.15)) { hoveredID = hit }
                }
            case .ended:
                hoveredID = nil
            }
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { newSize in
            let wasEmpty = canvasSize == .zero
            canvasSize = newSize
            if wasEmpty && !userAdjustedViewport { fitToView(animated: false) }
        }
        .overlay(alignment: .topLeading) { legend(d) }
        .overlay(alignment: .topTrailing) { controls }
        .overlay(alignment: .bottomLeading) { infoCard(d) }
        .clipped()
        .onAppear {
            sim.sync(with: graph)
            fitToView(animated: false)
        }
        .onChange(of: graph) {
            sim.sync(with: graph)
        }
        .task { await runSimulationLoop() }
    }

    private func runSimulationLoop() async {
        while !Task.isCancelled {
            if sim.isSettled {
                try? await Task.sleep(for: .milliseconds(150))
                continue
            }
            sim.tick()
            if sim.ticksSinceReset == 90 && !userAdjustedViewport {
                fitToView(animated: true)
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    // MARK: Drawing

    private func drawBackground(_ ctx: inout GraphicsContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        let base = isDark ? Color(red: 0.067, green: 0.071, blue: 0.086) : Color(red: 0.965, green: 0.967, blue: 0.976)
        ctx.fill(Path(rect), with: .color(base))

        // Мягкое свечение в центре.
        let center = CGPoint(x: size.width / 2 + offset.width, y: size.height / 2 + offset.height)
        let glow = isDark ? Color(red: 0.36, green: 0.42, blue: 1.0).opacity(0.10) : Color(red: 0.36, green: 0.42, blue: 1.0).opacity(0.06)
        ctx.fill(Path(rect), with: .radialGradient(
            Gradient(colors: [glow, .clear]),
            center: center, startRadius: 0, endRadius: max(size.width, size.height) * 0.6
        ))

        // Точечная сетка, движется вместе с полотном.
        let spacing = 28 * scale
        guard spacing >= 10 else { return }
        let originX = (size.width / 2 + offset.width).truncatingRemainder(dividingBy: spacing)
        let originY = (size.height / 2 + offset.height).truncatingRemainder(dividingBy: spacing)
        let dot: CGFloat = max(1, 1.3 * min(scale, 1.4))
        var dots = Path()
        var x = originX - spacing
        while x < size.width + spacing {
            var y = originY - spacing
            while y < size.height + spacing {
                dots.addEllipse(in: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
                y += spacing
            }
            x += spacing
        }
        ctx.fill(dots, with: .color(isDark ? .white.opacity(0.06) : .black.opacity(0.07)))
    }

    private func controlPoint(from p0: CGPoint, to p2: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (p0.x + p2.x) / 2, y: (p0.y + p2.y) / 2)
        let dx = p2.x - p0.x, dy = p2.y - p0.y
        let bend: CGFloat = 0.12
        return CGPoint(x: mid.x - dy * bend, y: mid.y + dx * bend)
    }

    private func bezier(_ p0: CGPoint, _ c: CGPoint, _ p2: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * p0.x + 2 * u * t * c.x + t * t * p2.x,
                       y: u * u * p0.y + 2 * u * t * c.y + t * t * p2.y)
    }

    private func drawEdges(
        _ ctx: inout GraphicsContext, size: CGSize, d: Derived,
        positions: [String: CGPoint], focusID: String?, time: TimeInterval
    ) {
        for edge in graph.edges where edge.sourceID != edge.targetID {
            guard let w0 = positions[edge.sourceID], let w2 = positions[edge.targetID] else { continue }
            let p0 = toScreen(w0, size)
            let p2 = toScreen(w2, size)
            let c = controlPoint(from: p0, to: p2)
            let isActive = focusID != nil && (edge.sourceID == focusID || edge.targetID == focusID)
            let isDimmed = focusID != nil && !isActive
            let c0 = color(for: edge.sourceID, in: d)
            let c1 = color(for: edge.targetID, in: d)

            var path = Path()
            path.move(to: p0)
            path.addQuadCurve(to: p2, control: c)

            let opacity: Double = isActive ? 0.95 : (isDimmed ? 0.07 : (isDark ? 0.32 : 0.42))
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [c0.opacity(opacity), c1.opacity(opacity)]),
                startPoint: p0, endPoint: p2
            )

            if isActive {
                ctx.drawLayer { layer in
                    layer.addFilter(.blur(radius: 5))
                    layer.stroke(path, with: shading, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
            ctx.stroke(path, with: shading, style: StrokeStyle(lineWidth: isActive ? 1.8 : 1.1, lineCap: .round))

            // Стрелка направления связи.
            let r2 = baseRadius(for: edge.targetID, in: d) * scale
            let dirX = p2.x - c.x, dirY = p2.y - c.y
            let len = max(hypot(dirX, dirY), 0.001)
            let ux = dirX / len, uy = dirY / len
            let tip = CGPoint(x: p2.x - ux * (r2 + 3), y: p2.y - uy * (r2 + 3))
            let arrow: CGFloat = (isActive ? 8 : 6) * min(max(scale, 0.7), 1.3)
            var head = Path()
            head.move(to: tip)
            head.addLine(to: CGPoint(x: tip.x - ux * arrow - uy * arrow * 0.5, y: tip.y - uy * arrow + ux * arrow * 0.5))
            head.addLine(to: CGPoint(x: tip.x - ux * arrow + uy * arrow * 0.5, y: tip.y - uy * arrow - ux * arrow * 0.5))
            head.closeSubpath()
            ctx.fill(head, with: .color(c1.opacity(opacity)))

            // Бегущий импульс по активным связям.
            if isActive {
                let phase = Double(abs(edge.id.hashValue % 1000)) / 1000
                let t = CGFloat((time * 0.55 + phase).truncatingRemainder(dividingBy: 1))
                let pulse = bezier(p0, c, p2, t)
                let pr: CGFloat = 2.6
                ctx.drawLayer { layer in
                    layer.addFilter(.blur(radius: 3))
                    layer.fill(Path(ellipseIn: CGRect(x: pulse.x - pr * 2, y: pulse.y - pr * 2, width: pr * 4, height: pr * 4)),
                               with: .color(c1.opacity(0.8)))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: pulse.x - pr, y: pulse.y - pr, width: pr * 2, height: pr * 2)),
                         with: .color(.white.opacity(0.95)))
            }
        }
    }

    private func drawNodes(
        _ ctx: inout GraphicsContext, size: CGSize, d: Derived,
        positions: [String: CGPoint], focusID: String?, focusSet: Set<String>?, time: TimeInterval
    ) {
        // Сфокусированные узлы рисуем поверх остальных.
        let ordered = graph.notes.map(\.id).sorted { a, b in
            let fa = focusSet?.contains(a) ?? false
            let fb = focusSet?.contains(b) ?? false
            return !fa && fb
        }

        for id in ordered {
            guard let world = positions[id] else { continue }
            let p = toScreen(world, size)
            let r = max(baseRadius(for: id, in: d) * scale, 3)
            let c = color(for: id, in: d)
            let isSelected = id == selectedNoteID
            let isHovered = id == hoveredID
            let isDimmed = focusSet.map { !$0.contains(id) } ?? false
            let nodeOpacity: Double = isDimmed ? 0.22 : 1

            var layerCtx = ctx
            layerCtx.opacity = nodeOpacity

            // Ореол.
            let haloScale: CGFloat = (isSelected || isHovered) ? 2.1 : 1.55
            let haloOpacity: Double = (isSelected || isHovered) ? 0.75 : (isDark ? 0.32 : 0.22)
            layerCtx.drawLayer { layer in
                layer.addFilter(.blur(radius: r * 0.9))
                let hr = r * haloScale
                layer.fill(Path(ellipseIn: CGRect(x: p.x - hr, y: p.y - hr, width: hr * 2, height: hr * 2)),
                           with: .color(c.opacity(haloOpacity)))
            }

            // Пульсирующее кольцо у выбранного узла.
            if isSelected {
                let wave = CGFloat((time * 0.8).truncatingRemainder(dividingBy: 1))
                let wr = r + 4 + wave * r * 1.4
                layerCtx.stroke(Path(ellipseIn: CGRect(x: p.x - wr, y: p.y - wr, width: wr * 2, height: wr * 2)),
                                with: .color(c.opacity(0.55 * (1 - Double(wave)))), lineWidth: 1.5)
            }

            // Сам узел — объёмный градиент.
            let body = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            layerCtx.fill(body, with: .radialGradient(
                Gradient(colors: [c.mix(with: .white, by: 0.55), c, c.mix(with: .black, by: 0.25)]),
                center: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.4),
                startRadius: 0, endRadius: r * 1.5
            ))
            layerCtx.stroke(body, with: .color(.white.opacity(isSelected ? 0.95 : (isDark ? 0.18 : 0.6))),
                            lineWidth: isSelected ? 2 : 1)

            if isSelected {
                let ring = r + 4
                layerCtx.stroke(Path(ellipseIn: CGRect(x: p.x - ring, y: p.y - ring, width: ring * 2, height: ring * 2)),
                                with: .color(c.opacity(0.9)), lineWidth: 1.5)
            }
        }
    }

    private func drawLabels(
        _ ctx: inout GraphicsContext, size: CGSize, d: Derived,
        positions: [String: CGPoint], focusID: String?, focusSet: Set<String>?
    ) {
        let textColor: Color = isDark ? .white : Color(red: 0.1, green: 0.1, blue: 0.12)
        let pill: Color = isDark ? Color(red: 0.11, green: 0.115, blue: 0.135).opacity(0.88) : .white.opacity(0.92)
        let fontSize = 11.5 * min(max(scale, 0.85), 1.25)

        for note in graph.notes {
            guard let world = positions[note.id] else { continue }
            let inFocus = focusSet?.contains(note.id) ?? false
            let isDimmed = focusSet != nil && !inFocus
            guard scale >= 0.55 || inFocus else { continue }

            let isSelected = note.id == selectedNoteID
            let isFocus = note.id == focusID
            let p = toScreen(world, size)
            let r = max(baseRadius(for: note.id, in: d) * scale, 3)

            let text = Text(note.title)
                .font(.system(size: fontSize, weight: (isSelected || isFocus) ? .semibold : .medium, design: .rounded))
                .foregroundStyle(textColor.opacity(isDimmed ? 0.3 : (inFocus || focusSet == nil ? 0.95 : 0.7)))
            let resolved = ctx.resolve(text)
            let measured = resolved.measure(in: CGSize(width: 240, height: 40))
            let box = CGRect(
                x: p.x - measured.width / 2 - 8,
                y: p.y + r + 7,
                width: measured.width + 16,
                height: measured.height + 6
            )
            let shape = Path(roundedRect: box, cornerRadius: box.height / 2)

            var labelCtx = ctx
            labelCtx.opacity = isDimmed ? 0.45 : 1
            labelCtx.fill(shape, with: .color(pill))
            labelCtx.stroke(shape, with: .color(isFocus ? color(for: note.id, in: d).opacity(0.7)
                                                         : (isDark ? .white.opacity(0.08) : .black.opacity(0.08))),
                            lineWidth: isFocus ? 1 : 0.5)
            labelCtx.draw(resolved, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        }
    }

    // MARK: Gestures

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragMode == nil {
                    if let id = hitTest(value.startLocation) {
                        dragMode = .node(id)
                        sim.pinnedID = id
                    } else {
                        dragMode = .pan(start: offset)
                    }
                }
                let moved = hypot(value.translation.width, value.translation.height) > 3
                switch dragMode {
                case .node(let id):
                    guard moved else { return }
                    hoveredID = id
                    sim.move(id, to: toWorld(value.location, canvasSize))
                    sim.reheat(0.3)
                case .pan(let start):
                    guard moved else { return }
                    userAdjustedViewport = true
                    offset = CGSize(width: start.width + value.translation.width,
                                    height: start.height + value.translation.height)
                case nil:
                    break
                }
            }
            .onEnded { value in
                let moved = hypot(value.translation.width, value.translation.height) > 3
                if !moved {
                    withAnimation(.easeOut(duration: 0.2)) {
                        selectedNoteID = hitTest(value.startLocation)
                    }
                }
                sim.pinnedID = nil
                dragMode = nil
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                userAdjustedViewport = true
                setScale(baseScale * value.magnification)
            }
            .onEnded { _ in baseScale = scale }
    }

    private func setScale(_ newValue: CGFloat) {
        let clamped = min(max(newValue, 0.25), 3)
        let ratio = clamped / scale
        offset = CGSize(width: offset.width * ratio, height: offset.height * ratio)
        scale = clamped
    }

    private func zoom(by factor: CGFloat) {
        userAdjustedViewport = true
        withAnimation(.smooth(duration: 0.25)) { setScale(scale * factor) }
        baseScale = scale
    }

    private func fitToView(animated: Bool) {
        guard canvasSize.width > 0, canvasSize.height > 0, !sim.positions.isEmpty else { return }
        let xs = sim.positions.values.map(\.x)
        let ys = sim.positions.values.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
        let padding: CGFloat = 140
        let width = max(maxX - minX, 1)
        let height = max(maxY - minY, 1)
        let fit = min((canvasSize.width - padding * 2) / width, (canvasSize.height - padding * 2) / height)
        let newScale = min(max(fit, 0.35), 1.6)
        let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        let apply = {
            scale = newScale
            baseScale = newScale
            offset = CGSize(width: -center.x * newScale, height: -center.y * newScale)
        }
        if animated {
            withAnimation(.smooth(duration: 0.6)) { apply() }
        } else {
            apply()
        }
    }

    // MARK: Overlays

    private func legend(_ d: Derived) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Папки")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            ForEach(d.groups, id: \.self) { group in
                let idx = d.groups.firstIndex(of: group) ?? 0
                let c = Self.palette[idx % Self.palette.count]
                HStack(spacing: 8) {
                    Circle()
                        .fill(c.gradient)
                        .frame(width: 9, height: 9)
                        .shadow(color: c.opacity(0.7), radius: 4)
                    Text(group)
                        .font(.caption)
                    Spacer(minLength: 12)
                    Text("\(d.groupCounts[group] ?? 0)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 170)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(16)
    }

    private var controls: some View {
        HStack(spacing: 2) {
            controlButton("minus", help: "Отдалить") { zoom(by: 1 / 1.25) }
            Text("\(Int((scale * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 44)
            controlButton("plus", help: "Приблизить") { zoom(by: 1.25) }
            Divider().frame(height: 16).padding(.horizontal, 4)
            controlButton("scope", help: "Вписать граф в окно") {
                userAdjustedViewport = false
                fitToView(animated: true)
            }
            controlButton("wand.and.rays", help: "Перестроить раскладку") {
                userAdjustedViewport = false
                sim.scramble()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
        .padding(16)
    }

    private func controlButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private func infoCard(_ d: Derived) -> some View {
        if let id = selectedNoteID, let note = d.notes[id] {
            let c = color(for: id, in: d)
            let outgoing = d.adjacency[id]?.count ?? 0
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(c.gradient)
                        .frame(width: 10, height: 10)
                        .shadow(color: c.opacity(0.8), radius: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title)
                            .font(.headline)
                            .lineLimit(2)
                        Text(d.groupOf[id] ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { selectedNoteID = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                let preview = Self.preview(of: note.content)
                if !preview.isEmpty {
                    Text(preview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }

                if !note.tags.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(note.tags.prefix(4), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(c.opacity(0.18), in: Capsule())
                                .foregroundStyle(c)
                        }
                    }
                }

                HStack {
                    Label("\(outgoing) связей", systemImage: "point.3.connected.trianglepath.dotted")
                    Label("\(d.incoming[id] ?? 0) входящих", systemImage: "arrow.down.left")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Button {
                    onOpenNote(id)
                } label: {
                    Label("Открыть заметку", systemImage: "doc.text")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
            .frame(width: 300)
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            HStack(spacing: 14) {
                Label("Клик — выбрать", systemImage: "cursorarrow.click")
                Label("Перетаскивание — двигать", systemImage: "hand.draw")
                Label("Щипок — масштаб", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .padding(16)
            .transition(.opacity)
        }
    }

    private static func preview(of content: String) -> String {
        var lines = content.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines = Array(lines[(end + 1)...])
        }
        let body = lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .joined(separator: " ")
        return String(body.prefix(180))
    }
}
