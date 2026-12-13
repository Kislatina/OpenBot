import OpenBotCore
import SwiftUI

// MARK: - Force-Directed Simulation (Collision-Aware, Airy Spacing)

/// Balanced force-directed layout with pairwise repulsion, link springs,
/// minimum-distance node separation, and gentle center gravity.
struct ForceGraphSimulation: Sendable {
    private(set) var positions: [String: CGPoint] = [:]

    private var velocities: [String: CGVector] = [:]
    private var nodeIDs: [String] = []
    private var links: [(String, String)] = []
    private var degrees: [String: Int] = [:]
    private(set) var alpha: Double = 1
    private(set) var ticksSinceReset: Int = 0
    var pinnedID: String?

    private let repulsion: Double = 2400
    private let linkDistance: Double = 175
    private let linkStrength: Double = 0.42
    private let gravity: Double = 0.022
    private let minSeparation: Double = 96
    private let velocityDecay: Double = 0.58
    private let alphaDecay: Double = 0.024
    private let alphaMin: Double = 0.002

    var isSettled: Bool { nodeIDs.isEmpty || alpha < alphaMin }

    mutating func sync(with graph: MemoryKnowledgeGraph) {
        let ids = graph.notes.map(\.id)
        let idSet = Set(ids)

        let validLinks = graph.edges
            .filter { idSet.contains($0.sourceID) && idSet.contains($0.targetID) && $0.sourceID != $0.targetID }
            .map { ($0.sourceID, $0.targetID) }

        var deg: [String: Int] = [:]
        for (s, t) in validLinks {
            deg[s, default: 0] += 1
            deg[t, default: 0] += 1
        }
        degrees = deg

        var next: [String: CGPoint] = [:]
        for (index, id) in ids.enumerated() {
            if let existing = positions[id] {
                next[id] = existing
            } else {
                // Golden-angle spiral with generous initial spacing.
                let angle = Double(index) * 2.399963
                let baseSpread: Double = (deg[id] ?? 0) == 0 ? 110.0 : 72.0
                let radius = baseSpread * sqrt(Double(index) + 1)
                next[id] = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            }
        }
        positions = next
        velocities = velocities.filter { idSet.contains($0.key) }
        nodeIDs = ids
        links = validLinks
        ticksSinceReset = 0
        alpha = 1
    }

    /// Integrate a snapshot away from the main actor. A drag invalidates the outstanding frame.
    @concurrent func advanced(by steps: Int) async -> Self {
        var result = self
        for _ in 0..<steps {
            guard !Task.isCancelled, !result.isSettled else { break }
            result.tick()
        }
        return result
    }

    mutating func reheat(_ value: Double) {
        alpha = max(alpha, value)
    }

    mutating func move(_ id: String, to point: CGPoint) {
        positions[id] = point
        velocities[id] = .zero
    }

    mutating func scramble() {
        var next: [String: CGPoint] = [:]
        for (index, id) in nodeIDs.enumerated() {
            let angle = Double(index) * 2.399963 + Double.random(in: -0.45...0.45)
            let radius = Double.random(in: 80...320)
            next[id] = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }
        positions = next
        velocities = [:]
        ticksSinceReset = 0
        alpha = 1
    }

    mutating func tick() {
        guard !isSettled, !nodeIDs.isEmpty else { return }
        let count = nodeIDs.count
        var xs = nodeIDs.map { Double(positions[$0]?.x ?? 0) }
        var ys = nodeIDs.map { Double(positions[$0]?.y ?? 0) }
        var vxs = nodeIDs.map { Double(velocities[$0]?.dx ?? 0) }
        var vys = nodeIDs.map { Double(velocities[$0]?.dy ?? 0) }
        var index: [String: Int] = [:]
        for (i, id) in nodeIDs.enumerated() { index[id] = i }

        // 1. Link springs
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

        // 2. Pairwise repulsion + minimum-distance collision push
        if count > 1 {
            for i in 0..<(count - 1) {
                if Task.isCancelled { return }
                for j in (i + 1)..<count {
                    var dx = xs[j] - xs[i]
                    var dy = ys[j] - ys[i]
                    if dx == 0 && dy == 0 {
                        dx = Double.random(in: -1...1)
                        dy = Double.random(in: -1...1)
                    }
                    let distSq = max(dx * dx + dy * dy, 64)
                    let dist = sqrt(distSq)

                    // Coulomb repulsion
                    let w = -repulsion * alpha / distSq
                    vxs[i] += dx * w
                    vys[i] += dy * w
                    vxs[j] -= dx * w
                    vys[j] -= dy * w

                    // Soft collision separation so nodes & labels breathe cleanly
                    if dist < minSeparation {
                        let push = (minSeparation - dist) / dist * 0.35 * alpha
                        let px = dx * push
                        let py = dy * push
                        vxs[i] -= px
                        vys[i] -= py
                        vxs[j] += px
                        vys[j] += py
                    }
                }
            }
        }

        // 3. Center gravity + integration
        for i in 0..<count {
            let deg = degrees[nodeIDs[i]] ?? 0
            let nodeGravity = deg == 0 ? gravity * 0.7 : gravity
            vxs[i] += -xs[i] * nodeGravity * alpha
            vys[i] += -ys[i] * nodeGravity * alpha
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

// MARK: - Knowledge Graph View

struct KnowledgeGraphCanvasView: View {
    let graph: MemoryKnowledgeGraph
    @Binding var selectedNoteID: String?
    var onOpenNote: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @OBReducedMotion private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var layoutRevision = 0
    @State private var derived = Derived()
    @State private var matches: Set<String>?

    @State private var sim = ForceGraphSimulation()
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var hoveredID: String?
    @State private var activeFolderFilter: String?
    @State private var searchQuery: String = ""
    @State private var dragMode: DragMode?
    @State private var canvasSize: CGSize = .zero
    @State private var userAdjustedViewport = false
    @State private var lastClickID: String?
    @State private var lastClickTime: Date = .distantPast

    private enum DragMode: Equatable {
        case pan(start: CGSize)
        case node(String)
    }

    // Refined editorial palette — crisp, balanced, zero harsh neon.
    private static let palette: [Color] = [
        Color(red: 0.22, green: 0.55, blue: 0.96), // cobalt
        Color(red: 0.16, green: 0.72, blue: 0.56), // jade
        Color(red: 0.90, green: 0.62, blue: 0.20), // amber
        Color(red: 0.88, green: 0.36, blue: 0.38), // coral
        Color(red: 0.24, green: 0.69, blue: 0.86), // sky
        Color(red: 0.55, green: 0.63, blue: 0.73), // slate
        Color(red: 0.26, green: 0.76, blue: 0.44), // emerald
    ]

    // MARK: Derived Graph Model

    private struct Derived {
        var notes: [String: MemoryNote] = [:]
        var degree: [String: Int] = [:]
        var incoming: [String: Int] = [:]
        var outgoing: [String: Int] = [:]
        var groupOf: [String: String] = [:]
        var groups: [String] = []
        var groupCounts: [String: Int] = [:]
        var adjacency: [String: Set<String>] = [:]
    }

    private func makeIndex() -> Derived {
        var d = Derived()
        for note in graph.notes {
            d.notes[note.id] = note
            let group = Self.groupName(for: note)
            d.groupOf[note.id] = group
            d.groupCounts[group, default: 0] += 1
        }
        d.groups = d.groupCounts.keys.sorted()
        for edge in graph.edges where d.notes[edge.sourceID] != nil && d.notes[edge.targetID] != nil && edge.sourceID != edge.targetID {
            d.degree[edge.sourceID, default: 0] += 1
            d.degree[edge.targetID, default: 0] += 1
            d.outgoing[edge.sourceID, default: 0] += 1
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
        let deg = d.degree[id] ?? 0
        return min(13.5, 5.5 + CGFloat(sqrt(Double(deg))) * 2.4)
    }

    private var isDark: Bool { colorScheme == .dark }

    private func matchingNodeIDs(in d: Derived) -> Set<String>? {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hasQuery = !q.isEmpty
        let hasFolder = activeFolderFilter != nil
        guard hasQuery || hasFolder else { return nil }

        var set: Set<String> = []
        for note in graph.notes {
            if let folder = activeFolderFilter, d.groupOf[note.id] != folder {
                continue
            }
            if hasQuery {
                let matchesTitle = note.title.lowercased().contains(q)
                let matchesTag = note.tags.contains(where: { $0.lowercased().contains(q) })
                let matchesFolder = (d.groupOf[note.id] ?? "").lowercased().contains(q)
                if !matchesTitle && !matchesTag && !matchesFolder {
                    continue
                }
            }
            set.insert(note.id)
        }
        return set
    }

    // MARK: Coordinate Transforms

    private func toScreen(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(
            x: size.width / 2 + offset.width + p.x * scale,
            y: size.height / 2 + offset.height + p.y * scale
        )
    }

    private func toWorld(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(
            x: (p.x - size.width / 2 - offset.width) / scale,
            y: (p.y - size.height / 2 - offset.height) / scale
        )
    }

    private func hitTest(_ point: CGPoint) -> String? {
        let d = derived
        var best: (String, CGFloat)?
        for (id, world) in sim.positions {
            let p = toScreen(world, canvasSize)
            let dist = hypot(p.x - point.x, p.y - point.y)
            let r = max(baseRadius(for: id, in: d) * scale, 7) + 8
            if dist <= r, dist < (best?.1 ?? .infinity) {
                best = (id, dist)
            }
        }
        return best?.0
    }

    // MARK: Body

    var body: some View {
        let d = derived
        let positions = sim.positions
        let filterSet = matches
        let focusID = hoveredID ?? (filterSet == nil ? selectedNoteID : nil)
        let focusSet: Set<String>? = {
            if let focusID {
                return (d.adjacency[focusID] ?? []).union([focusID])
            }
            return filterSet
        }()

        Canvas { ctx, size in
            drawBackground(&ctx, size: size)
            drawEdges(&ctx, size: size, d: d, positions: positions, focusID: focusID, focusSet: focusSet)
            drawNodes(&ctx, size: size, d: d, positions: positions, focusID: focusID, focusSet: focusSet)
            drawLabels(&ctx, size: size, d: d, positions: positions, focusID: focusID, focusSet: focusSet)
        }
        .accessibilityRepresentation {
            Picker("Selected note", selection: $selectedNoteID) {
                Text("No selection").tag(String?.none)
                ForEach(graph.notes) { note in
                    if matches?.contains(note.id) != false {
                        Text(note.title).tag(Optional(note.id))
                    }
                }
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
                    hoveredID = hit
                }
            case .ended:
                hoveredID = nil
            }
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { newSize in
            let wasEmpty = canvasSize == .zero
            canvasSize = newSize
            if wasEmpty && !userAdjustedViewport {
                fitToView(animated: false)
            }
        }
        .overlay(alignment: .leading) {
            VStack(alignment: .leading, spacing: 0) {
                sidebarOverlay(d)
                Spacer(minLength: 0)
                infoCardOverlay(d).layoutPriority(1)
            }
        }
        .overlay(alignment: .topTrailing) { controlsOverlay }
        .clipped()
        .onChange(of: graph, initial: true) {
            derived = makeIndex()
            matches = matchingNodeIDs(in: derived)
            sim.sync(with: graph)
            sim.pinnedID = nil
            layoutRevision &+= 1
            if !userAdjustedViewport { fitToView(animated: false) }
        }
        .onChange(of: searchQuery) { matches = matchingNodeIDs(in: derived) }
        .onChange(of: activeFolderFilter) { matches = matchingNodeIDs(in: derived) }
        .task(id: LayoutRequest(revision: layoutRevision, paused: reduceMotion || scenePhase != .active)) {
            guard !reduceMotion, scenePhase == .active else { return }
            await runSimulationLoop()
        }
    }

    // A settled graph has no timer. Indexing, dragging or rebuilding starts a new run.
    private struct LayoutRequest: Equatable {
        let revision: Int
        let paused: Bool
    }

    private func runSimulationLoop() async {
        let revision = layoutRevision
        while !Task.isCancelled, !sim.isSettled, sim.pinnedID == nil {
            let coldStart = sim.ticksSinceReset == 0
            let steps = coldStart && sim.positions.count <= 120 ? 36 : 2
            let frame = await sim.advanced(by: steps)
            guard !Task.isCancelled, revision == layoutRevision, sim.pinnedID == nil else { return }
            sim = frame
            if !userAdjustedViewport && (coldStart || frame.isSettled) {
                fitToView(animated: !coldStart)
            }
            if !frame.isSettled {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    // MARK: Drawing — Matte Architectural Canvas

    private func drawBackground(_ ctx: inout GraphicsContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        ctx.fill(Path(rect), with: .color(OBColor.canvas(colorScheme)))

        let spacing = 28 * scale
        guard spacing >= 12 else { return }
        let originX = (size.width / 2 + offset.width).truncatingRemainder(dividingBy: spacing)
        let originY = (size.height / 2 + offset.height).truncatingRemainder(dividingBy: spacing)
        let dot: CGFloat = max(1, 1.15 * min(scale, 1.25))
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
        ctx.fill(dots, with: .color(isDark ? .white.opacity(0.045) : .black.opacity(0.055)))
    }

    private func controlPoint(from p0: CGPoint, to p2: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (p0.x + p2.x) / 2, y: (p0.y + p2.y) / 2)
        let dx = p2.x - p0.x
        let dy = p2.y - p0.y
        let bend: CGFloat = 0.08
        return CGPoint(x: mid.x - dy * bend, y: mid.y + dx * bend)
    }

    // MARK: Drawing — Crisp Hairline Edges

    private func drawEdges(
        _ ctx: inout GraphicsContext,
        size: CGSize,
        d: Derived,
        positions: [String: CGPoint],
        focusID: String?,
        focusSet: Set<String>?
    ) {
        let restColor: Color = isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.14)
        let dimColor: Color = isDark ? Color.white.opacity(0.035) : Color.black.opacity(0.04)

        for edge in graph.edges where edge.sourceID != edge.targetID {
            guard let w0 = positions[edge.sourceID], let w2 = positions[edge.targetID] else { continue }
            let p0 = toScreen(w0, size)
            let p2 = toScreen(w2, size)
            let c = controlPoint(from: p0, to: p2)

            let isDirectlyFocused = focusID != nil && (edge.sourceID == focusID || edge.targetID == focusID)
            let isInFilter = focusID == nil && focusSet != nil && (focusSet!.contains(edge.sourceID) && focusSet!.contains(edge.targetID))
            let isDimmed = focusSet != nil && !isDirectlyFocused && !isInFilter

            var path = Path()
            path.move(to: p0)
            path.addQuadCurve(to: p2, control: c)

            if isDirectlyFocused, let fid = focusID {
                let accent = color(for: fid, in: d)
                ctx.stroke(
                    path,
                    with: .color(accent.opacity(0.82)),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                )

                // Precision directional chevron only on focused edges (keeps rest state super clean).
                let r2 = max(baseRadius(for: edge.targetID, in: d) * scale, 4)
                let dirX = p2.x - c.x
                let dirY = p2.y - c.y
                let len = max(hypot(dirX, dirY), 0.001)
                let ux = dirX / len
                let uy = dirY / len
                let tip = CGPoint(x: p2.x - ux * (r2 + 4.5), y: p2.y - uy * (r2 + 4.5))
                let arrow: CGFloat = 6.5 * min(max(scale, 0.75), 1.2)
                var head = Path()
                head.move(to: CGPoint(x: tip.x - ux * arrow - uy * arrow * 0.55, y: tip.y - uy * arrow + ux * arrow * 0.55))
                head.addLine(to: tip)
                head.addLine(to: CGPoint(x: tip.x - ux * arrow + uy * arrow * 0.55, y: tip.y - uy * arrow - ux * arrow * 0.55))
                ctx.stroke(
                    head,
                    with: .color(accent.opacity(0.95)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
            } else if isInFilter {
                let c0 = color(for: edge.sourceID, in: d)
                ctx.stroke(
                    path,
                    with: .color(c0.opacity(0.45)),
                    style: StrokeStyle(lineWidth: 1.15, lineCap: .round)
                )
            } else {
                ctx.stroke(
                    path,
                    with: .color(isDimmed ? dimColor : restColor),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                )
            }
        }
    }

    // MARK: Drawing — Clean Editorial Nodes (Zero Blurry Neon Spheres)

    private func drawNodes(
        _ ctx: inout GraphicsContext,
        size: CGSize,
        d: Derived,
        positions: [String: CGPoint],
        focusID: String?,
        focusSet: Set<String>?
    ) {
        let canvasBg = OBColor.canvas(colorScheme)

        // Draw focused & higher-degree nodes on top.
        let ordered = graph.notes.map(\.id).sorted { a, b in
            let fa = (focusSet?.contains(a) ?? false) ? 1 : 0
            let fb = (focusSet?.contains(b) ?? false) ? 1 : 0
            if fa != fb { return fa < fb }
            return (d.degree[a] ?? 0) < (d.degree[b] ?? 0)
        }

        for id in ordered {
            guard let world = positions[id] else { continue }
            let p = toScreen(world, size)
            let r = max(baseRadius(for: id, in: d) * scale, 4)
            let c = color(for: id, in: d)
            let isSelected = id == selectedNoteID
            let isHovered = id == hoveredID
            let isActive = isSelected || isHovered
            let isDimmed = focusSet.map { !$0.contains(id) } ?? false

            var layerCtx = ctx
            layerCtx.opacity = isDimmed ? 0.16 : 1.0

            // Subtle precision ambient ring on active node only.
            if isActive {
                let ambientR = r + 7
                layerCtx.fill(
                    Path(ellipseIn: CGRect(x: p.x - ambientR, y: p.y - ambientR, width: ambientR * 2, height: ambientR * 2)),
                    with: .color(c.opacity(isDark ? 0.18 : 0.14))
                )
            }

            // Knockout ring matching canvas so edges terminate cleanly around the node.
            let knockoutR = r + 2.0
            layerCtx.fill(
                Path(ellipseIn: CGRect(x: p.x - knockoutR, y: p.y - knockoutR, width: knockoutR * 2, height: knockoutR * 2)),
                with: .color(canvasBg)
            )

            // Crisp flat node body.
            let body = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            layerCtx.fill(body, with: .color(c))

            // Subtle inner highlight ring for hub notes (degree >= 3).
            if (d.degree[id] ?? 0) >= 3 && r >= 7 {
                let innerR = r * 0.36
                layerCtx.fill(
                    Path(ellipseIn: CGRect(x: p.x - innerR, y: p.y - innerR, width: innerR * 2, height: innerR * 2)),
                    with: .color(isDark ? Color.white.opacity(0.32) : Color.white.opacity(0.55))
                )
            }

            // Precision focus ring.
            if isActive {
                let ringR = r + 3.5
                layerCtx.stroke(
                    Path(ellipseIn: CGRect(x: p.x - ringR, y: p.y - ringR, width: ringR * 2, height: ringR * 2)),
                    with: .color(isSelected ? c : (isDark ? Color.white.opacity(0.75) : c.opacity(0.85))),
                    lineWidth: isSelected ? 1.75 : 1.25
                )
            } else {
                layerCtx.stroke(
                    body,
                    with: .color(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)),
                    lineWidth: 0.75
                )
            }
        }
    }

    // MARK: Drawing — Zero-Overlap Collision-Aware Label Engine

    private func truncatedTitle(_ raw: String, maxLength: Int) -> String {
        guard raw.count > maxLength else { return raw }
        return String(raw.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private func drawLabels(
        _ ctx: inout GraphicsContext,
        size: CGSize,
        d: Derived,
        positions: [String: CGPoint],
        focusID: String?,
        focusSet: Set<String>?
    ) {
        let canvasBg = OBColor.canvas(colorScheme)
        let primaryText: Color = isDark ? Color.white.opacity(0.92) : Color(red: 0.10, green: 0.11, blue: 0.14)
        let secondaryText: Color = isDark ? Color.white.opacity(0.72) : Color(red: 0.22, green: 0.24, blue: 0.28)
        let baseFontSize = 11.0 * min(max(scale, 0.88), 1.18)

        let currentHovered = hoveredID
        let currentSelected = selectedNoteID

        // Priority sort: hovered > selected > direct neighbor / filter match > highest degree.
        let prioritized = graph.notes.sorted { a, b in
            func priority(_ id: String) -> Int {
                if id == currentHovered { return 10_000 }
                if id == currentSelected { return 9_000 }
                if let focusSet, focusSet.contains(id) { return 5_000 + (d.degree[id] ?? 0) * 10 }
                return (d.degree[id] ?? 0) * 10
            }
            return priority(a.id) > priority(b.id)
        }

        // Track occupied screen rects to guarantee ZERO overlapping labels.
        var occupied: [CGRect] = []
        // Also reserve space for all node circles so labels never sit on top of another node.
        for note in graph.notes {
            guard let w = positions[note.id] else { continue }
            let p = toScreen(w, size)
            let r = max(baseRadius(for: note.id, in: d) * scale, 4) + 3
            occupied.append(CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }

        // Reserve top-left overlay area so labels don't collide awkwardly with the folder card.
        occupied.append(CGRect(x: 0, y: 0, width: 215, height: 64))

        for note in prioritized {
            guard let world = positions[note.id] else { continue }
            let isFocus = note.id == focusID
            let isSelected = note.id == selectedNoteID
            let isPrimary = isFocus || isSelected
            let inFocusSet = focusSet?.contains(note.id) ?? false
            let isDimmed = focusSet != nil && !inFocusSet

            // Hide low-priority labels when zoomed far out unless focused.
            if !isPrimary && !inFocusSet && scale < 0.58 { continue }
            // Hide dimmed labels when focusing a specific node to keep the view ultra-clean.
            if focusID != nil && isDimmed { continue }

            let p = toScreen(world, size)
            let r = max(baseRadius(for: note.id, in: d) * scale, 4)

            let displayTitle = isPrimary
                ? truncatedTitle(note.title, maxLength: 44)
                : truncatedTitle(note.title, maxLength: 24)

            let text = Text(displayTitle)
                .font(.system(size: isPrimary ? baseFontSize + 0.5 : baseFontSize, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(isPrimary ? primaryText : secondaryText)
            let resolved = ctx.resolve(text)
            let measured = resolved.measure(in: CGSize(width: 280, height: 32))

            let padH: CGFloat = isPrimary ? 8 : 5
            let padV: CGFloat = isPrimary ? 4 : 2
            let w = measured.width + padH * 2
            let h = measured.height + padV * 2

            // Candidate positions: below node -> above node -> right of node -> left of node.
            let candidates: [CGRect] = [
                CGRect(x: p.x - w / 2, y: p.y + r + 6, width: w, height: h),
                CGRect(x: p.x - w / 2, y: p.y - r - h - 6, width: w, height: h),
                CGRect(x: p.x + r + 8, y: p.y - h / 2, width: w, height: h),
                CGRect(x: p.x - r - w - 8, y: p.y - h / 2, width: w, height: h),
            ]

            var chosen: CGRect?
            if isPrimary {
                // Primary focused label always renders cleanly at the first non-colliding spot, or below.
                chosen = candidates.first(where: { cand in
                    let expanded = cand.insetBy(dx: -3, dy: -2)
                    return !occupied.contains(where: { $0.intersects(expanded) })
                }) ?? candidates[0]
            } else {
                chosen = candidates.first(where: { cand in
                    let expanded = cand.insetBy(dx: -5, dy: -4)
                    return !occupied.contains(where: { $0.intersects(expanded) })
                })
            }

            guard let box = chosen else { continue }
            occupied.append(box.insetBy(dx: -3, dy: -2))

            var labelCtx = ctx
            labelCtx.opacity = isDimmed ? 0.32 : 1.0

            if isPrimary {
                let pill = Path(roundedRect: box, cornerRadius: 6)
                labelCtx.fill(
                    pill,
                    with: .color(isDark ? Color(red: 0.12, green: 0.125, blue: 0.145).opacity(0.95) : Color.white.opacity(0.96))
                )
                labelCtx.stroke(
                    pill,
                    with: .color(color(for: note.id, in: d).opacity(0.65)),
                    lineWidth: 1
                )
            } else {
                // Subtle matte canvas backing so edges never cut through characters.
                let backing = Path(roundedRect: box, cornerRadius: 4)
                labelCtx.fill(backing, with: .color(canvasBg.opacity(0.78)))
            }

            labelCtx.draw(resolved, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        }
    }

    // MARK: Gestures (Pan, Node Drag, Single Click Select, Double Click Open, Pinch Zoom)

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragMode == nil {
                    if let id = hitTest(value.startLocation) {
                        dragMode = .node(id)
                        sim.pinnedID = id
                        layoutRevision &+= 1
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
                    sim.reheat(0.28)
                case .pan(let start):
                    guard moved else { return }
                    userAdjustedViewport = true
                    offset = CGSize(
                        width: start.width + value.translation.width,
                        height: start.height + value.translation.height
                    )
                case nil:
                    break
                }
            }
            .onEnded { value in
                let moved = hypot(value.translation.width, value.translation.height) > 3
                if !moved {
                    let hit = hitTest(value.startLocation)
                    let now = Date()
                    if let hit, hit == lastClickID, now.timeIntervalSince(lastClickTime) < 0.35 {
                        onOpenNote(hit)
                        lastClickID = nil
                    } else {
                        withAnimation(OBMotion.resolve(OBMotion.panel, reduceMotion: reduceMotion)) {
                            selectedNoteID = hit
                        }
                        lastClickID = hit
                        lastClickTime = now
                    }
                }
                if sim.pinnedID != nil {
                    sim.pinnedID = nil
                    layoutRevision &+= 1
                }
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
        let clamped = min(max(newValue, 0.30), 2.8)
        let ratio = clamped / scale
        offset = CGSize(width: offset.width * ratio, height: offset.height * ratio)
        scale = clamped
    }

    private func zoom(by factor: CGFloat) {
        userAdjustedViewport = true
        withAnimation(reduceMotion ? nil : OBMotion.panel) { setScale(scale * factor) }
        baseScale = scale
    }

    private func fitToView(animated: Bool) {
        guard canvasSize.width > 0, canvasSize.height > 0, !sim.positions.isEmpty else { return }
        let xs = sim.positions.values.map(\.x)
        let ys = sim.positions.values.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }

        // Account for left folder overlay so the graph centers in the open visual area.
        let leftInset: CGFloat = 216
        let rightInset: CGFloat = 64
        let verticalInset: CGFloat = 96
        let availW = max(canvasSize.width - leftInset - rightInset, 200)
        let availH = max(canvasSize.height - verticalInset * 2, 200)

        let width = max(maxX - minX, 1)
        let height = max(maxY - minY, 1)
        let fit = min(availW / width, availH / height)
        let newScale = min(max(fit, 0.42), 1.35)
        let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        let visualShiftX = (leftInset - rightInset) / 2

        let apply = {
            scale = newScale
            baseScale = newScale
            offset = CGSize(
                width: -center.x * newScale + visualShiftX,
                height: -center.y * newScale
            )
        }
        if animated && !reduceMotion {
            withAnimation(.smooth(duration: 0.5)) { apply() }
        } else {
            apply()
        }
    }

    // MARK: Controls and note preview

    private func sidebarOverlay(_ d: Derived) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            OBSearchField(placeholder: "Find a note…", text: $searchQuery)
                .onSubmit {
                    guard let matches else { return }
                    selectedNoteID = graph.notes.first { matches.contains($0.id) }?.id
                }
            if let matches {
                if matches.isEmpty {
                    Text("No matching notes").font(.callout).foregroundStyle(.secondary)
                } else {
                    Menu("Matches (\(matches.count))", systemImage: "list.bullet") {
                        ForEach(graph.notes.filter { matches.contains($0.id) }) { note in
                            Button(note.title) { selectedNoteID = note.id }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Folders")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.5)

                    Spacer()

                    if activeFolderFilter != nil {
                        Button("Clear") {
                            activeFolderFilter = nil
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(OBColor.accent)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 2)

                ViewThatFits(in: .vertical) {
                    folderRows(d).fixedSize(horizontal: false, vertical: true)
                    ScrollView { folderRows(d) }
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .frame(width: 192)
        .padding(12)
        .obFloatingSurface(radius: 18)
        .padding(16)
    }

    private func folderRows(_ d: Derived) -> some View {
        VStack(spacing: 4) {
            ForEach(d.groups, id: \.self) { group in
                let idx = d.groups.firstIndex(of: group) ?? 0
                let c = Self.palette[idx % Self.palette.count]
                let isSelected = activeFolderFilter == group

                Button {
                    withAnimation(OBMotion.resolve(OBMotion.hover, reduceMotion: reduceMotion)) {
                        activeFolderFilter = isSelected ? nil : group
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(c)
                            .frame(width: 7.5, height: 7.5)

                        Text(group)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 8)

                        Text("\(d.groupCounts[group] ?? 0)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                            .fill(
                                isSelected
                                    ? (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                                    : Color.clear
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var controlsOverlay: some View {
        HStack(spacing: 4) {
            controlButton("minus", help: "Zoom Out") { zoom(by: 1 / 1.25) }
                .disabled(scale <= 0.30)
            Text(Double(scale), format: .percent.precision(.fractionLength(0)))
                .font(.callout.monospacedDigit())
                .frame(minWidth: 42)
                .accessibilityLabel("Zoom")
                .accessibilityValue(Text(Double(scale), format: .percent.precision(.fractionLength(0))))
                .accessibilityAdjustableAction { direction in
                    zoom(by: direction == .increment ? 1.25 : 1 / 1.25)
                }
            controlButton("plus", help: "Zoom In") { zoom(by: 1.25) }
                .disabled(scale >= 2.8)
            Divider().frame(height: 16)
            controlButton("arrow.up.left.and.arrow.down.right", help: "Fit Graph to Window") {
                userAdjustedViewport = false
                fitToView(animated: true)
            }
            controlButton("arrow.clockwise", help: "Rebuild Layout") {
                userAdjustedViewport = false
                sim.scramble()
                layoutRevision &+= 1
                fitToView(animated: true)
            }
        }
        .padding(6)
        .obFloatingSurface(radius: 22)
        .padding(16)
    }

    private func controlButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(help, systemImage: icon, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.large)
            .frame(minWidth: 28, minHeight: 28)
            .help(help)
    }

    @ViewBuilder
    private func infoCardOverlay(_ d: Derived) -> some View {
        if let id = selectedNoteID, let note = d.notes[id] {
            let c = color(for: id, in: d)
            let outCount = d.outgoing[id] ?? 0
            let inCount = d.incoming[id] ?? 0

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 9) {
                    Circle()
                        .fill(c)
                        .frame(width: 9, height: 9)
                        .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)

                        Text(d.groupOf[id] ?? "Vault")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button {
                        withAnimation(OBMotion.resolve(OBMotion.panel, reduceMotion: reduceMotion)) {
                            selectedNoteID = nil
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close note preview")
                }

                let preview = Self.preview(of: note.content)
                if !preview.isEmpty {
                    Text(preview)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .lineLimit(3)
                }

                if !note.tags.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(note.tags.prefix(4), id: \.self) { tag in
                            OBTag(text: "#\(tag)", tint: c)
                        }
                    }
                }

                HStack(spacing: 14) {
                    HStack(spacing: 4) {
                        Image(systemName: "link").accessibilityHidden(true)
                        Text("\(outCount) out · \(inCount) in")
                    }
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)

                Button {
                    onOpenNote(id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text").accessibilityHidden(true)
                        Text("Open Note")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
            }
            .frame(width: 296)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .fill(OBColor.surface(colorScheme).opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .strokeBorder(OBColor.borderStrong(colorScheme), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(isDark ? 0.34 : 0.10), radius: 14, y: 5)
            .padding(16)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        } else {
            HStack(spacing: 12) {
                Text("Click to inspect")
                Text("·").foregroundStyle(.tertiary)
                Text("Double-click to open")
                Text("·").foregroundStyle(.tertiary)
                Text("Drag to pan")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(OBColor.surface(colorScheme).opacity(0.90))
            )
            .overlay(
                Capsule()
                    .strokeBorder(OBColor.border(colorScheme), lineWidth: 0.75)
            )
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
