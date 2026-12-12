import AppKit
import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // The menu bar is the intended destination, outside the standard window work area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor @Observable
final class NotchController {
    static let shared = NotchController()
    private(set) var geometry = NotchGeometry(screen: .zero, left: nil, right: nil, safeTop: 0, menuHeight: 24)
    private(set) var expanded = false
    var composing = false
    var dragging = false
    private var panel: NSPanel?
    private(set) var openedAt = Date.distantPast
    private(set) var dashboardMounted = false
    private var monitor: Task<Void, Never>?
    private var showWindow: (() -> Void)?

    func install(state: AppState, showWindow: @escaping () -> Void) {
        self.showWindow = showWindow
        if panel == nil {
            let window = CompanionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.isFloatingPanel = true
            window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: NotchView(controller: self).environment(state))
            host.sizingOptions = []
            host.safeAreaRegions = []
            window.contentView = host
            panel = window
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                    object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.place() }
            }
        }
        place()
        panel?.orderFrontRegardless()
    }

    private func place() {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? screens.first else { return }
        let layout = NotchGeometry(
            screen: screen.frame, left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea,
            safeTop: screen.safeAreaInsets.top, menuHeight: NSStatusBar.system.thickness
        )
        if geometry != layout { geometry = layout }
        panel?.setFrame(layout.frame(expanded: dashboardMounted), display: true)
    }

    func hide() {
        collapse()
        panel?.orderOut(nil)
        finishCollapse()
    }

    func openApp() {
        collapse()
        NSApp.activate()
        showWindow?()
    }

    func expand() {
        guard !expanded, panel?.isVisible == true else { return }
        // Give SwiftUI room to animate without moving the top edge of the notch.
        if !dashboardMounted {
            dashboardMounted = true
            place()
            panel?.contentView?.layoutSubtreeIfNeeded()
        }
        openedAt = .now
        expanded = true
        monitor = Task { [weak self] in
            var outside = 0
            while let self, self.expanded, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, let panel = self.panel else { return }
                let over = panel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
                outside = over || self.dragging || (self.composing && panel.isKeyWindow) ? 0 : outside + 1
                if outside >= 4 { self.collapse() }
            }
        }
    }

    func focus() {
        composing = true
        panel?.makeKey()
    }

    func collapse() {
        monitor?.cancel()
        composing = false
        dragging = false
        panel?.resignKey()
        expanded = false
    }

    func finishCollapse() {
        guard !expanded, dashboardMounted else { return }
        dashboardMounted = false
        place()
    }
}

private struct NotchView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Bindable var controller: NotchController
    @State private var revealed = false
    @State private var focusID: UUID?
    @FocusState private var typing: Bool
    @State private var justFinished = false
    @State private var hoverTask: Task<Void, Never>?
    private var layout: NotchGeometry { controller.geometry }
    private var others: [ResidentAgent?] {
        let profiles: [ResidentAgent?] = [nil] + state.residents.map(Optional.some)
        return profiles.filter { $0?.id != focusID }
    }

    private var activeRun: SubagentRunRecord? { agent.flatMap { state.activeRun(for: $0) } }
    private var busy: Bool { agent == nil ? state.isDirectChatResponding : activeRun != nil }

    private var agent: ResidentAgent? { state.residents.first { $0.id == focusID } }
    private var name: String { agent?.name ?? "OpenBot" }
    private var activity: AgentMood { state.mood(for: agent) }
    private var mood: AgentMood {
        if controller.dragging { return .receiving }
        return activity == .success && !justFinished ? .idle : activity
    }
    private var tint: ResidentAgent.Tint { agent?.tint ?? .pearl }
    private var chatKey: String { agent?.chatID ?? AppState.directChatID }

    var body: some View {
        let open = controller.expanded
        let size = layout.frame(expanded: revealed).size
        let radius: CGFloat = revealed ? 22 : 11
        return Color.black
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .top) {
            if controller.dashboardMounted {
                dashboard
                    .frame(height: layout.frame(expanded: true).height)
                    .scaleEffect(revealed || reduced ? 1 : 0.58, anchor: .top)
                    .offset(y: revealed || reduced ? 0 : -14)
                    .opacity(revealed ? 1 : 0)
                    .allowsHitTesting(open)
                    .accessibilityHidden(!open)
                    .transition(.identity)
            }
        }
        .overlay(alignment: .top) {
            compact
                .opacity(revealed ? 0 : 1)
                .allowsHitTesting(!open)
                .accessibilityHidden(open)
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .onHover { inside in
            hoverTask?.cancel()
            guard inside, !controller.expanded else { return }
            hoverTask = Task {
                try? await Task.sleep(for: .milliseconds(160))
                if !Task.isCancelled { controller.expand() }
            }
        }
        .onDisappear { hoverTask?.cancel() }
        .onChange(of: activity) { previous, current in
            justFinished = previous == .working && current == .success
        }
        .task(id: justFinished) {
            guard justFinished else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { justFinished = false }
        }
        .onChange(of: focusID) { justFinished = false }
        .onChange(of: controller.expanded) { _, value in
            if !value { typing = false }
            let opening = controller.openedAt
            let motion = Animation.timingCurve(0.24, 0.72, 0.22, 1, duration: value ? 0.46 : 0.3)
            withAnimation(reduced ? nil : motion, completionCriteria: .removed) {
                revealed = value
            } completion: {
                if !value, controller.openedAt == opening { controller.finishCollapse() }
            }
        }
        .onChange(of: state.selectedResidentID, initial: true) { focusID = state.selectedResidentID }
        .onChange(of: state.residents) { if agent == nil { focusID = nil } }
        .onExitCommand { controller.collapse() }
        .onDrop(of: [.image, .fileURL], isTargeted: $controller.dragging) { providers in
            focusID = nil
            controller.expand()
            compose()
            return state.addDroppedImages(providers)
        }
        .onChange(of: controller.dragging) { if controller.dragging { controller.expand() } }
    }

    private var compact: some View {
        let diameter = min(24, layout.height - 6)
        return HStack(spacing: 0) {
            AgentFace(tint: tint, mood: mood, size: diameter, live: !revealed)
                .overlay(alignment: .topLeading) {
                    if mood != .idle { statusMark(size: diameter * 0.32) }
                }
                .frame(width: layout.wing)
            Color.clear.frame(width: layout.gap)
            miniatures.frame(width: layout.wing)
        }
        .frame(width: layout.frame(expanded: false).width, height: layout.height)
        .contentShape(Rectangle())
        .onTapGesture { controller.expand() }
        .accessibilityLabel("Show agents")
    }

    private var miniatures: some View {
        let visible = Array(others.prefix(4))
        let diameter = visible.count <= 2 ? min(14, layout.height * 0.51) : (layout.height - 7) / 2
        return VStack(spacing: 1) {
            ForEach(0..<((visible.count + 1) / 2), id: \.self) { row in
                HStack(spacing: 1) {
                    ForEach((row * 2)..<min(row * 2 + 2, visible.count), id: \.self) { index in
                        let item = visible[index]
                        AgentFace(tint: item?.tint ?? .pearl, mood: state.mood(for: item),
                                  size: diameter, live: state.mood(for: item) == .working)
                    }
                }
            }
        }
    }

    private func statusMark(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(mood.light)
            Image(systemName: mood == .working ? "ellipsis" : mood.symbol)
                .font(.system(size: size * 0.65, weight: .heavy))
                .foregroundStyle(.black)
        }
        .frame(width: size, height: size)
    }

    private var previousStep: String? {
        guard busy else { return nil }
        if let run = activeRun {
            return run.events.dropLast().last(where: { $0.kind == .toolResult })?.title
        }
        return state.directChatMessages.last(where: \.isWorking)?.toolSteps.last(where: { $0.finishedAt != nil })?.toolName
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            controls.frame(height: layout.height)
            Group {
                if controller.dragging {
                    Label("Drop images into the OpenBot draft", systemImage: "photo.badge.plus")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(tile, in: .rect(cornerRadius: 15))
                } else if controller.composing {
                    composer
                } else {
                    HStack(spacing: 7) {
                        focusCard
                        if !others.isEmpty { roster }
                    }
                    .overlay {
                        if agent == nil && !reduced {
                            NotchGreeting(start: controller.openedAt, mood: mood)
                        }
                    }
                }
            }
            .frame(height: 95)
            .padding(.bottom, 9)
        }
        .padding(.horizontal, 9)
        .buttonStyle(.plain)
        .frame(width: layout.frame(expanded: true).width)
        .animation(reduced ? nil : .easeInOut(duration: 0.17), value: controller.composing)
    }

    private var controls: some View {
        HStack(spacing: 5) {
            Button {
                typing = false
                controller.composing = false
            } label: { tab("house.fill", selected: !controller.composing) }
            .help("Agent activity")
            Button { compose() } label: { tab("bubble.left.fill", selected: controller.composing) }
                .help("Message \(name)")
            Button {
                state.editingResident = ResidentAgent()
                controller.openApp()
            } label: { tab("plus.circle.fill") }.help("New specialist")
            Spacer(minLength: layout.gap)
            if busy {
                Button { stop() } label: { tab("stop.circle.fill") }.help("Stop current task")
            }
            Button { openChat() } label: { tab("arrow.up.right.square") }.help("Open chat")
            Button { controller.collapse() } label: { tab("chevron.up") }.help("Collapse")
        }
        .padding(.horizontal, 3)
    }

    private func tab(_ symbol: String, selected: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(selected ? 1 : 0.58))
            .frame(width: 26, height: 19)
            .background(.white.opacity(selected ? 0.12 : 0), in: Capsule())
            .contentShape(Rectangle())
    }

    private let tile = Color(white: 0.092)

    private var focusCard: some View {
        HStack(spacing: agent == nil ? 23 : 15) {
            AgentFace(tint: tint, mood: mood, size: 63, playful: true, showsHands: agent == nil, onPull: compose)
                .id(focusID)
                .overlay(alignment: .topLeading) {
                    if mood != .idle { statusMark(size: 16).allowsHitTesting(false) }
                }
                .help("Tap, swipe or pull down to write")
            Button { openChat() } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(name).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    Text(state.phase(for: agent))
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(2)
                        .contentTransition(.opacity)
                    if let previous = previousStep {
                        Text(previous).foregroundStyle(.white.opacity(0.4))
                            .font(.system(size: 11)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.help("Open chat with \(name)")
        }
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tile, in: .rect(cornerRadius: 15))
    }

    private var roster: some View {
        let items = others
        let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: min(2, items.count))
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 7) {
                ForEach(items.indices, id: \.self) { index in
                    chip(items[index])
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .padding(.horizontal, 12).padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tile, in: .rect(cornerRadius: 15))
    }

    private func chip(_ item: ResidentAgent?) -> some View {
        let color = (item?.tint ?? .pearl).color
        let phase = state.phase(for: item)
        let title = item?.name ?? "OpenBot"
        let status = state.mood(for: item)
        return Button {
            focusID = item?.id
        } label: {
            HStack(spacing: 5) {
                AgentFace(tint: item?.tint ?? .pearl, mood: status, size: 19, live: status == .working)
                Text(status == .working ? phase : title)
                    .font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 31)
            .background(Color.black.mix(with: color, by: 0.1), in: .rect(cornerRadius: 15.5, style: .circular))
            .overlay(RoundedRectangle(cornerRadius: 15.5, style: .circular).strokeBorder(color.opacity(0.32), lineWidth: 0.8))
        }.help("\(title) · \(phase)")
    }

    private var composer: some View {
        let key = chatKey
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Message \(name)…", text: Binding(
                get: { state.drafts[key] ?? "" }, set: { state.drafts[key] = $0 }), axis: .vertical)
                .lineLimit(1...2)
                .textFieldStyle(.plain).focused($typing)
                .onAppear { typing = true }
                .onSubmit { send() }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                AgentFace(tint: tint, mood: mood, size: 18, live: false)
                Text(name).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                if agent == nil && !state.mainAttachments.isEmpty {
                    Button { openChat() } label: {
                        Label("\(state.mainAttachments.count)", systemImage: "photo")
                    }
                }
                Spacer()
                if !busy || agent == nil {
                    Button { send() } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }.help("Send message")
                }
            }
        }
        .padding(.vertical, 11).padding(.horizontal, 14)
        .background(tile, in: .rect(cornerRadius: 15))
    }

    private func stop() {
        if let run = activeRun { state.cancelSubagent(id: run.id) }
        else { state.stopDirectChatResponse() }
    }

    private func openChat() {
        state.openChat(agent)
        controller.openApp()
    }

    private func compose() {
        controller.focus()
        typing = true
    }

    private func send() {
        let text = state.drafts[chatKey] ?? ""
        if let agent {
            guard !busy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            guard state.sendToResident(agent, text: text) else { openChat(); return }
        } else {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.mainAttachments.isEmpty else { return }
            state.sendDirectChatMessage(text: text, attachments: state.mainAttachments)
            state.mainAttachments = []
        }
        state.drafts[chatKey] = ""
        controller.collapse()
    }
}
