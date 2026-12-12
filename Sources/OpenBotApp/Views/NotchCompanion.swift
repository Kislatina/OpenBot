import AppKit
import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor @Observable
final class NotchController {
    static let shared = NotchController()
    static let small = CGSize(width: 204, height: 32)
    static let large = CGSize(width: 526, height: 187)
    private(set) var expanded = false
    var composing = false
    var dragging = false
    private var panel: NSPanel?
    private var resizeTask: Task<Void, Never>?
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
            window.level = .statusBar
            window.isFloatingPanel = true
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: NotchView(controller: self).environment(state))
            host.sizingOptions = []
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
        let top = screen.safeAreaInsets.top > 0
            ? screen.frame.maxY - screen.safeAreaInsets.top : screen.visibleFrame.maxY
        let size = expanded ? Self.large : Self.small
        panel?.setFrame(CGRect(x: screen.frame.midX - size.width / 2, y: top - size.height,
                               width: size.width, height: size.height), display: true)
    }

    func hide() {
        collapse()
        panel?.orderOut(nil)
    }

    func openApp() {
        collapse()
        NSApp.activate()
        showWindow?()
    }

    func expand() {
        guard !expanded else { return }
        resizeTask?.cancel()
        expanded = true
        place()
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
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(290))
            guard !Task.isCancelled else { return }
            self?.place()
        }
    }
}

private struct NotchView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Bindable var controller: NotchController
    @State private var focusID: UUID?
    @FocusState private var typing: Bool
    private var activeRun: SubagentRunRecord? { agent.flatMap { state.activeRun(for: $0) } }
    private var busy: Bool { agent == nil ? state.isDirectChatResponding : activeRun != nil }

    private var agent: ResidentAgent? { state.residents.first { $0.id == focusID } }
    private var name: String { agent?.name ?? "OpenBot" }
    private var mood: AgentMood { controller.dragging ? .receiving : state.mood(for: agent) }
    private var tint: ResidentAgent.Tint { agent?.tint ?? .pearl }
    private var chatKey: String { agent?.chatID ?? AppState.directChatID }

    var body: some View {
        let open = controller.expanded
        let size = open ? NotchController.large : NotchController.small
        ZStack {
            Color.black
            if open {
                dashboard.transition(.opacity.combined(with: .scale(scale: reduced ? 1 : 0.8, anchor: .top)))
            } else {
                compact.transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: open ? 26 : 15, bottomTrailingRadius: open ? 26 : 15))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduced ? .easeOut(duration: 0.12) : .spring(duration: 0.33, bounce: 0.14), value: open)
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .onHover { if $0 { controller.expand() } }
        .onChange(of: controller.expanded) { _, value in
            if !value { typing = false }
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
        HStack(spacing: 5) {
            AgentFace(tint: tint, mood: mood, size: 31)
            Image(systemName: mood.symbol).font(.system(size: 10, weight: .bold))
                .symbolEffect(.variableColor.iterative, isActive: mood == .working && !reduced)
                .foregroundStyle(mood == .idle ? .gray : mood.light)
            Spacer()
            if state.residents.count > 4 {
                Text("+\(state.residents.count - 4)").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: -3) {
                if agent != nil { AgentFace(mood: state.mood(for: nil), size: 20, live: state.isDirectChatResponding) }
                ForEach(state.residents.filter { $0.id != focusID }.prefix(4)) { item in
                    AgentFace(tint: item.tint, mood: state.mood(for: item), size: 20, live: false)
                        .overlay(alignment: .topTrailing) {
                            if state.activeRun(for: item) != nil { Circle().fill(.cyan).frame(width: 5, height: 5) }
                        }
                }
            }
        }
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture { controller.expand() }
    }

    private var previousStep: String? {
        guard busy else { return nil }
        if let run = activeRun {
            return run.events.dropLast().last(where: { $0.kind == .toolResult })?.title
        }
        return state.directChatMessages.last(where: \.isWorking)?.toolSteps.last(where: { $0.finishedAt != nil })?.toolName
    }

    private var dashboard: some View {
        VStack(spacing: 9) {
            HStack(spacing: 14) {
                Button { openChat() } label: { Label("Open chat", systemImage: "arrow.up.forward.app") }
                Button { compose() } label: { Label("Message", systemImage: "bubble.left") }
                Spacer()
                Button {
                    state.editingResident = ResidentAgent()
                    controller.openApp()
                } label: { Image(systemName: "plus") }.help("New specialist")
                Button { controller.collapse() } label: { Image(systemName: "chevron.up") }.help("Collapse")
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9)
            .foregroundStyle(.white.opacity(0.8))
            HStack(spacing: 9) {
                HStack(spacing: 5) {
                    AgentFace(tint: tint, mood: mood, size: 97, playful: true, onPull: compose)
                        .id(focusID)
                        .transition(.scale(scale: reduced ? 1 : 0.65).combined(with: .opacity))
                        .help("Tap, swipe or pull down to write")
                    VStack(alignment: .leading, spacing: 6) {
                        Button { openChat() } label: {
                            HStack {
                                Text(name).font(.headline).lineLimit(1)
                                Image(systemName: "arrow.up.right").font(.caption2)
                            }
                        }
                        if let previous = previousStep {
                            Text(previous).foregroundStyle(.white.opacity(0.5))
                                .font(.system(size: 10.5)).lineLimit(1)
                        }
                        Label(controller.dragging ? mood.rawValue : state.phase(for: agent), systemImage: mood.symbol)
                            .foregroundStyle(mood == .idle ? tint.color : mood.light)
                            .font(.system(size: 12)).lineLimit(2)
                            .contentTransition(.opacity)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.trailing, 7)
                .frame(width: 236, height: 92)
                .animation(reduced ? nil : .spring(duration: 0.35, bounce: 0.2), value: focusID)
                .background(.white.opacity(0.085), in: .rect(cornerRadius: 18))
                ScrollView {
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 6) {
                        chip(nil)
                        ForEach(state.residents) { chip($0) }
                    }
                }
                .frame(height: 86)
            }
            if controller.dragging {
                Label("Drop images into the OpenBot draft", systemImage: "photo.badge.plus")
                    .frame(height: 34).foregroundStyle(.mint)
            } else {
                composer
            }
        }
        .padding(.horizontal, 13)
        .buttonStyle(.plain)
        .frame(width: NotchController.large.width)
    }

    private func chip(_ item: ResidentAgent?) -> some View {
        let color = (item?.tint ?? .pearl).color
        let active = agent?.id == item?.id
        return Button {
            focusID = item?.id
            if controller.composing { typing = true }
        } label: {
            HStack(spacing: 5) {
                AgentFace(tint: item?.tint ?? .pearl, mood: state.mood(for: item), size: 25, live: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item?.name ?? "OpenBot").font(.system(size: 11.5, weight: .semibold))
                    Text(state.phase(for: item)).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                }.lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).frame(height: 39)
            .background(color.opacity(active ? 0.21 : 0.09), in: .rect(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(color.opacity(active ? 0.65 : 0.12)))
        }
    }

    private var composer: some View {
        let key = chatKey
        return HStack(spacing: 9) {
            if agent == nil && !state.mainAttachments.isEmpty {
                Button { openChat() } label: {
                    Label("\(state.mainAttachments.count)", systemImage: "photo")
                }
            }
            TextField("Message \(name)…", text: Binding(
                get: { state.drafts[key] ?? "" }, set: { state.drafts[key] = $0 }))
                .textFieldStyle(.plain).focused($typing)
                .onChange(of: typing) { controller.composing = typing }
                .onSubmit { send() }
            if busy {
                Button {
                    if let run = activeRun { state.cancelSubagent(id: run.id) }
                    else { state.stopDirectChatResponse() }
                } label: {
                    Image(systemName: "stop.circle.fill").font(.title2)
                }.help("Stop current task")
            }
            if !busy || (agent == nil && state.drafts[key]?.isEmpty == false) {
                Button { send() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }.help("Send message")
            }
        }
        .padding(.leading, 14).padding(.trailing, 7).frame(height: 34)
        .background(.white.opacity(0.11), in: Capsule())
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
