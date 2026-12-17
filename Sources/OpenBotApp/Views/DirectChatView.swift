import AppKit
import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Direct In-App Chat View

struct DirectChatView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @OBReducedMotion private var reduceMotion

    @Environment(\.appearanceCanvas) private var themeCanvas
    @AppStorage("transcriptWidth") private var width = TranscriptWidth.medium

    @State private var isDropTargeted: Bool = false
    @State private var showDisplaySettings: Bool = false
    @State private var showSubagentPane: Bool = false
    @State private var previewAttachment: DirectChatAttachment? = nil
    @State private var confirmNew = false
    @State private var greetingStarted = Date.now
    @State private var nearBottom = true
    private var agent: ResidentAgent? { state.selectedResident }
    private var chatKey: String { agent?.chatID ?? AppState.directChatID }
    private var name: String { agent?.name ?? "Chief" }
    private var messages: [DirectChatMessage] {
        if let agent { return state.residentMessages[agent.id] ?? [] }
        let history = state.directChatMessages
        if history.count == 1, history.first?.role == .system,
           history.first?.content.hasPrefix("Conversation history cleared and archived") == true { return [] }
        return history
    }
    private var showsWelcome: Bool {
        messages.isEmpty && !working &&
            (agent != nil || (state.pendingDirectChatHostApproval == nil && state.pendingDirectChatLoopApproval == nil))
    }
    private var run: SubagentRunRecord? { agent.flatMap { state.activeRun(for: $0) } }
    private var working: Bool { agent == nil ? state.isDirectChatResponding : run != nil }
    @OBOpaquePanels private var opaquePanels
    @FocusState private var focusedConversation: String?

    private var display: DirectChatDisplaySettings {
        state.config.directChatDisplay
    }

    var body: some View {
        mainChatColumn
            .toolbar { conversationTools }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(themeCanvas)
            .confirmationDialog("Clear this conversation and start a new chat?", isPresented: $confirmNew, titleVisibility: .visible) {
                Button("Start New Chat", role: .destructive) {
                    guard !working else { return }
                    if let agent { state.clearResidentChat(agent) }
                    else { state.startNewDirectChat() }
                }
            }
            .inspector(isPresented: $showSubagentPane) {
                SubagentSplitInspectorView(
                    subagents: state.subagentRuns,
                    selectedID: Binding(get: { state.inspectedSubagentID ?? state.subagentRuns.first?.id },
                                        set: { state.inspectedSubagentID = $0 }),
                    onCancel: { state.cancelSubagent(id: $0) },
                    onClose: { showSubagentPane = false }
                ).inspectorColumnWidth(min: 310, ideal: 360, max: 490)
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
                agent == nil && state.addDroppedImages(providers)
            }
            .overlay {
                if isDropTargeted && agent == nil {
                    RoundedRectangle(cornerRadius: 22).stroke(OBColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(opaquePanels ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.regularMaterial),
                                    in: .rect(cornerRadius: 22))
                        .overlay { Label("Drop images to attach", obIcon: "photo.badge.plus").font(.title2) }
                        .padding(18).allowsHitTesting(false)
                }
            }
            .sheet(item: $previewAttachment) { DirectChatImageLightbox(attachment: $0) }
            .onAppear { if state.chatGPT.enabled { state.chatGPT.refresh() } }
            .onDisappear {
                if let id = ReplySpeaker.shared.playing, !id.hasPrefix("sample:") { ReplySpeaker.shared.stop() }
            }
            .onChange(of: chatKey, initial: true) {
                ReplySpeaker.shared.stop()
                greetingStarted = .now
                nearBottom = true
                showDisplaySettings = false
                confirmNew = false
                state.inspectedSubagentID = run?.id
            }
    }

    // MARK: - Conversation toolbar

    @ToolbarContentBuilder private var conversationTools: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            OBActionMenu {
                if let agent {
                    Group {
                    OBMenuHeading(agent.name)
                        Button("Edit Agent…", systemImage: "pencil") { state.editingResident = agent }
                    }
                }
                Button("New Chat…", systemImage: "square.and.pencil") { confirmNew = true }
                    .disabled(working || messages.isEmpty)
                Divider()
                Button("Models & Calls…", systemImage: "cpu") { openModels() }
                Button("Usage…", systemImage: "chart.bar") {
                    state.navigate(to: .init(section: .usage))
                    openWindow(id: "preferences")
                }
            } label: {
                if let agent, let pending = state.recoverable[agent.id] {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Interrupted assignment").bold()
                        Text(pending.task).lineLimit(2)
                        Text("Retry starts over and may repeat earlier actions.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Dismiss") { state.resolveAssignment(agent, retry: false) }
                    Button("Retry") { state.resolveAssignment(agent, retry: true) }
                }.padding()
            }
            if showsWelcome {
                    Label("Conversation options", systemImage: "bubble.left.and.bubble.right")
                        .labelStyle(.iconOnly)
                        .frame(width: 36, height: 36)
                } else {
                    AgentFace(agent: agent, size: 24, handsSince: greetingStarted)
                        .frame(width: 40, height: 28)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("\(name) conversation options")
            .help("Conversation options")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !messages.isEmpty {
                ShareLink(item: SharedConversation(messages: messages, name: name), preview: SharePreview(name)) {
                    Label("Share Conversation", obIcon: "square.and.arrow.up")
                }
                    .disabled(!messages.contains(where: SharedConversation.canShare))
                    .help("Share conversation text")
            }
            Button("Chat Display", obIcon: "slider.horizontal.3") { showDisplaySettings.toggle() }
                .help("Chat display and usage")
                .obPopover(isPresented: $showDisplaySettings) { displaySettingsPopover }
            Toggle("Background Tasks", obIcon: "sidebar.right", isOn: $showSubagentPane)
                .toggleStyle(.button)
                .help("Show background tasks")
                .keyboardShortcut("i", modifiers: [.option, .command])
        }
    }

    private func openModels(_ pane: SettingsPane = .provider) {
        state.navigate(to: SettingsDestination(section: .aiAndCalls, pane: pane))
        openWindow(id: "preferences")
    }

    private var displaySettingsPopover: some View {
        let metrics = DirectChatSessionMetrics.compute(from: messages)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Chat display").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Reset") { state.updateDirectChatDisplaySettings { $0 = DirectChatDisplaySettings() } }
                    .controlSize(.small)
                    .help("Restore default display options")
            }
            Text("\(metrics.totalTokens.formatted()) tokens  ·  \(DirectChatSessionMetrics.formatUSD(metrics.costUSD))")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Divider()
            displayToggle("Thinking", "brain", keyPath: \.showThinking)
            displayToggle("Expand automatically", "arrow.up.left.and.arrow.down.right", keyPath: \.autoExpandThinking)
                .disabled(!display.showThinking)
            displayToggle("Commands and results", "terminal", keyPath: \.showToolCalls)
            displayToggle("Subagents", "person.2", keyPath: \.showSubagentCards)
            Divider()
            displayToggle("Tokens and cost in reply details", "chart.bar", keyPath: \.showTokenMetrics)
            displayToggle("Timestamps", "clock", keyPath: \.showTimestamps)
            displayToggle("Compact layout", "rectangle.compress.vertical", keyPath: \.compactMode)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(18)
        .frame(width: 304)
    }

    private func displayToggle(_ title: String, _ symbol: String, keyPath: WritableKeyPath<DirectChatDisplaySettings, Bool>) -> some View {
        Toggle(isOn: Binding(
            get: { state.config.directChatDisplay[keyPath: keyPath] },
            set: { value in state.updateDirectChatDisplaySettings { $0[keyPath: keyPath] = value } }
        )) {
            Label(title, obIcon: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Main chat

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            if showsWelcome {
                VStack(spacing: 12) {
                    AgentFace(agent: agent, size: 68, handsSince: greetingStarted)
                        .accessibilityHidden(true)
                        .onAppear { greetingStarted = .now }
                        .frame(width: 76, height: 76)
                    Text(agent?.name ?? "How can I help?").font(.system(size: 23, weight: .semibold))
                    if let agent {
                        Text(agent.instructions.isEmpty ? agent.scope.title : agent.instructions)
                            .multilineTextAlignment(.center).lineLimit(2).foregroundStyle(.secondary)
                            .frame(maxWidth: 410)
                    }
                    GlassEffectContainer(spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { starters }.fixedSize()
                            VStack(spacing: 10) { starters }
                        }
                    }.padding(.top, 8)
                    if agent == nil && !state.hasAIKey && state.config.ai.provider != .ollama && !state.chatGPT.enabled {
                        Button("Set Up a Model…", obIcon: "cpu") { openModels() }
                            .buttonStyle(.link)
                            .padding(.top, 8)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                transcript.id(chatKey)
            }
            ChatComposer(agent: agent, working: working, focus: $focusedConversation,
                         openModels: openModels, preview: { previewAttachment = $0 })
                .id(chatKey)
                .task(id: chatKey) {
                    // The previous text field relinquishes focus during the switch.
                    await Task.yield()
                    if !Task.isCancelled { focusedConversation = chatKey }
                }
                .frame(maxWidth: width.points)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
        }
    }

    @ViewBuilder private var starters: some View {
        if let agent {
            if agent.developmentMode != nil {
                starter("Start session", "terminal", "Run Codex in ~/Repo: ")
                starter("Sessions", "list.bullet", "dev status")
            }
            if agent.scope.usesWeb { starter("Find sources", "globe", "Find reliable sources about ") }
            if agent.scope.usesVM { starter("Check the VM", "terminal", "Check the Linux VM’s disk and memory usage.") }
            starter("Capabilities", "sparkle", "What can you help me with?")
        } else {
            starter("Research", "globe", "Research this topic and cite your sources: ")
            starter("Plan a task", "checklist", "Help me plan the steps for ")
            starter("Review code", "chevron.left.forwardslash.chevron.right", "Review this code:\n")
        }
    }

    private func starter(_ text: String, _ symbol: String, _ prompt: String) -> some View {
        Button {
            state.drafts[chatKey] = (state.drafts[chatKey] ?? "") + prompt
            focusedConversation = chatKey
        } label: {
            Label(text, obIcon: symbol).lineLimit(1)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .help("Insert this suggestion into your draft")
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                let history = messages
                LazyVStack(alignment: .leading, spacing: display.compactMode ? 8 : 15) {
                    ForEach(history.enumerated(), id: \.element.id) { index, message in
                        if display.showTimestamps && (index == 0 || message.timestamp.timeIntervalSince(history[index - 1].timestamp) >= 1800) {
                            Text(message.timestamp.formatted(.dateTime.locale(Locale(identifier: "en_US")).weekday(.wide).hour().minute()))
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                        DirectChatMessageRow(
                            message: message, agent: agent, display: display,
                            subagentLookup: { id in state.subagentRuns.first { $0.id == id } },
                            onInspectSubagent: inspect, onPreviewAttachment: { previewAttachment = $0 }
                        )
                    }
                    if let run {
                        Button { inspect(run.id) } label: {
                            HStack {
                                ChatCharacter(agent: agent, size: 28, active: true)
                                Text(run.events.last?.title ?? "Working…").foregroundStyle(.secondary)
                                OBImage(name: "chevron.right", size: 11).font(.caption)
                                Spacer()
                            }
                        }.buttonStyle(.plain)
                    }
                    if agent == nil {
                        if let host = state.pendingDirectChatHostApproval {
                            pendingHostApprovalCard(command: host.command, assessment: host.assessment).frame(maxWidth: 480)
                        } else if let loop = state.pendingDirectChatLoopApproval {
                            pendingLoopApprovalCard(request: loop).frame(maxWidth: 440)
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: width.points).padding(.horizontal, 20).padding(.top, 4)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            // Follow layout changes (streaming, tools, composer resizing) only while at the end.
            .defaultScrollAnchor(nearBottom ? .bottom : nil, for: .sizeChanges)
            .accessibilityLabel("Conversation with \(name)")
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY < 85
            } action: { _, value in nearBottom = value }
            .onChange(of: messages.last?.id) { _, _ in
                if nearBottom || messages.last?.role == .user { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !nearBottom {
                    Button("Latest Message", obIcon: "arrow.down") {
                        withAnimation(reduceMotion ? nil : OBMotion.panel) { proxy.scrollTo("end", anchor: .bottom) }
                    }.labelStyle(.iconOnly)
                        .buttonStyle(.glass).buttonBorderShape(.circle).help("Latest message").padding(6)
                }
            }
        }
    }

    private func inspect(_ id: String) {
        state.inspectedSubagentID = id
        showSubagentPane = true
    }

    // MARK: - Pending Approvals

    private func approvalButtons(allowAlways: Bool) -> some View {
        HStack(spacing: 8) {
            Button("Approve Once") { state.resolvePendingDirectChatApproval(decision: "yes") }
                .buttonStyle(.borderedProminent)
            if allowAlways {
                Button("Always Allow") { state.resolvePendingDirectChatApproval(decision: "always") }
                    .buttonStyle(.bordered)
            }
            Button("Cancel", role: .cancel) { state.resolvePendingDirectChatApproval(decision: "no") }
                .buttonStyle(.bordered)
        }
    }

    private func pendingHostApprovalCard(command: String, assessment: CommandRiskAssessment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                OBImage(name: "shield.lefthalf.filled", size: 13)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OBColor.warning)
                Text("Mac Command Approval Required")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(assessment.level.displayName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(OBColor.warning)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(OBColor.warning.opacity(0.14)))
            }

            Text(command)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(OBColor.consoleText)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .fill(OBColor.consoleBackground)
                )

            Text(assessment.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            approvalButtons(allowAlways: assessment.level != .critical)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }

    private func pendingLoopApprovalCard(request: ProactiveLoopCreateRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                OBImage(name: "clock.badge.exclamationmark", size: 13)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OBColor.warning)
                Text("Proactive Loop Approval Required")
                    .font(.system(size: 12.5, weight: .semibold))
            }

            Text("\(request.name) · \(request.schedule.summary)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)

            approvalButtons(allowAlways: true)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }

}

// MARK: - Message Row

/// Format the transcript only when a share destination requests its text.
private struct SharedConversation: Transferable {
    let messages: [DirectChatMessage]
    let name: String

    static func canShare(_ message: DirectChatMessage) -> Bool {
        message.role != .system && !message.isWorking && !message.content.isEmpty
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (chat: Self) in
            chat.messages.lazy.filter(canShare).map { message in
                (message.role == .user ? (message.assignmentID?.hasPrefix("chief-development-") == true ? "Chief" : "You") : chat.name) + ": " + message.content
            }.joined(separator: "\n\n")
        })
    }
}

private struct DirectChatMessageRow: View {
    let message: DirectChatMessage
    let agent: ResidentAgent?
    let display: DirectChatDisplaySettings
    let subagentLookup: (String) -> SubagentRunRecord?
    let onInspectSubagent: (String) -> Void
    let onPreviewAttachment: (DirectChatAttachment) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var copied: Bool = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    var body: some View {
        switch message.role {
        case .system:
            HStack {
                Spacer()
                Text(message.content)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(OBColor.surfaceSubtle(scheme))
                    )
                Spacer()
            }

        case .user:
            HStack {
                Spacer(minLength: 64)
                VStack(alignment: .trailing, spacing: 6) {
                    if message.assignmentID?.hasPrefix("chief-development-") == true {
                        Label("Chief", systemImage: "arrow.turn.down.right")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if !message.attachments.isEmpty {
                        LazyVGrid(columns: [.init(.adaptive(minimum: 96))]) {
                            ForEach(message.attachments) { attachment in
                                Button { onPreviewAttachment(attachment) } label: {
                                    ChatThumbnail(path: attachment.filePath, size: 96)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open \(URL(fileURLWithPath: attachment.filePath).lastPathComponent)")
                            }
                        }
                    }

                    if !message.content.isEmpty {
                        Text(message.content)
                            .font(.system(size: display.compactMode ? 13 : 14))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .padding(.horizontal, display.compactMode ? 12 : 15)
                            .padding(.vertical, display.compactMode ? 7 : 9)
                            .background(OBColor.accent.opacity(scheme == .dark ? 0.23 : 0.13), in: .rect(cornerRadius: 18))
                            .help(display.showTimestamps ? Self.timeFormatter.string(from: message.timestamp) : "")
                    }
                }
                .frame(maxWidth: 560, alignment: .trailing)
            }.frame(maxWidth: .infinity, alignment: .trailing)

        case .assistant:
            VStack(alignment: .leading, spacing: display.compactMode ? 6 : 9) {
                // Thinking / Reasoning blocks
                if display.showThinking && !message.thinkingBlocks.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(message.thinkingBlocks) { block in
                            ThinkingBlockDisclosureView(
                                block: block,
                                initiallyExpanded: display.autoExpandThinking
                            )
                        }
                    }
                }

                // Tool calls timeline
                if display.showToolCalls && !message.toolSteps.isEmpty {
                    CommandTimeline(steps: message.toolSteps, compact: display.compactMode,
                                    onInspectSubagent: onInspectSubagent)
                }

                // Spawned subagent live cards
                if agent == nil && display.showSubagentCards && !message.subagentIDs.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(message.subagentIDs, id: \.self) { subID in
                            if let record = subagentLookup(subID) {
                                InlineSubagentCardView(
                                    record: record,
                                    onInspect: { onInspectSubagent(subID) }
                                )
                            }
                        }
                    }
                }

                // Error banner
                if let errorMessage = message.errorMessage, !errorMessage.isEmpty {
                    HStack(spacing: 8) {
                        OBImage(name: "exclamationmark.triangle.fill", size: 12)
                            .font(.system(size: 12))
                            .foregroundStyle(OBColor.critical)
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(OBColor.critical)
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .fill(OBColor.critical.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.critical.opacity(0.28), lineWidth: 0.75)
                    )
                }

                // Assistant reply body
                if !message.content.isEmpty {
                    ChatReply(text: message.content)
                        .lineSpacing(3)
                        .font(.system(size: display.compactMode ? 13 : 14))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(.horizontal, display.compactMode ? 12 : 15)
                        .padding(.vertical, display.compactMode ? 8 : 11)
                        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.065),
                                    in: .rect(cornerRadius: 18, style: .continuous))
                        .frame(maxWidth: message.content.contains("\u{60}\u{60}\u{60}") ? .infinity : 560, alignment: .leading)
                        .contextMenu { replyActions }
                }
                if message.isWorking {
                    ChatProgress(agent: agent, phase: message.activePhaseLabel ?? "Thinking")
                }
                if !message.isWorking && (!message.content.isEmpty || hasMetrics) {
                    HStack(spacing: 14) {
                        if !message.content.isEmpty { replyActions }
                        OBActionMenu {
                            if !message.content.isEmpty { replyActions }
                            if let model = message.modelID, !model.isEmpty {
                                OBMenuHeading("Model")
                                Text(model).textSelection(.enabled)
                            }
                            if display.showTokenMetrics, let usage = message.usage {
                                OBMenuHeading("Tokens and cost")
                                Group {
                                    LabeledContent("Input", value: usage.promptTokens.formatted())
                                    LabeledContent("Cached", value: usage.cachedPromptTokens.formatted())
                                    LabeledContent("Output", value: usage.completionTokens.formatted())
                                    LabeledContent(usage.isEstimated ? "Estimated cost" : "Cost",
                                                   value: DirectChatSessionMetrics.formatUSD(usage.costUSD))
                                }.monospacedDigit()
                            }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 20, height: 20)
                        }
                        .accessibilityLabel("Reply details and actions")
                        .help("Reply details and actions")
                        if display.showTimestamps {
                            Text(Self.timeFormatter.string(from: message.timestamp)).font(.caption)
                        }
                    }
                    .foregroundStyle(.secondary)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .padding(.leading, 14)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasMetrics: Bool { display.showTokenMetrics && message.usage != nil }

    private var playing: Bool { ReplySpeaker.shared.playing == message.id }

    @ViewBuilder private var replyActions: some View {
        Button(playing ? "Stop reading" : "Read aloud", obIcon: playing ? "stop.fill" : "speaker.wave.2") {
            ReplySpeaker.shared.toggle(message.content, id: message.id)
        }.help(playing ? "Stop reading" : "Read aloud")
        Button(copied ? "Copied" : "Copy", obIcon: copied ? "checkmark" : "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.content, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        }.help("Copy reply")
    }
}

private struct ChatProgress: View {
    let agent: ResidentAgent?
    let phase: String
    @OBReducedMotion private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            let face = ChatCharacter(agent: agent, size: 29, active: true)
            if reduceMotion {
                face
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 24)) { time in
                    let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3)
                    let spread = min(1, max(0, 1.7 - abs(t - 1.5) * 2))
                    ZStack {
                        face.scaleEffect(1 - spread * 0.68).opacity(1 - spread)
                        ForEach(-1...1, id: \.self) { i in
                            Circle().fill(face.color).frame(width: 8, height: 8)
                                .scaleEffect(0.8 + 0.2 * sin(t * 9 + Double(i) * 2))
                                .offset(x: CGFloat(i) * 12 * spread).opacity(spread)
                        }
                    }.frame(width: 34, height: 32)
                }
            }
            Text(phase).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .lineLimit(1).contentTransition(.opacity)
        }
    }

}

private struct ChatReply: View {
    let text: String
    var body: some View {
        let blocks = text.components(separatedBy: String(repeating: "\u{60}", count: 3))
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { i in
                if i.isMultiple(of: 2) {
                    markdownText(blocks[i].trimmingCharacters(in: .newlines))
                } else {
                    let parts = blocks[i].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    let code = String(parts.last ?? "")
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(parts.count == 2 ? String(parts[0]) : "Code").font(.caption)
                            Spacer()
                            Button("Copy", obIcon: "doc.on.doc") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(code, forType: .string)
                            }.buttonStyle(.plain).font(.caption)
                        }.foregroundStyle(.secondary)
                        ScrollView(.horizontal) {
                            Text(verbatim: code).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                        }
                    }.padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 13))
                }
            }
        }
    }

    private func markdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

// MARK: - Collapsible Thinking / Reasoning Block

private struct ThinkingBlockDisclosureView: View {
    let block: DirectChatThinkingBlock
    @State private var isExpanded: Bool
    @OBReducedMotion private var reduceMotion

    init(block: DirectChatThinkingBlock, initiallyExpanded: Bool) {
        self.block = block
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    OBImage(name: "brain", size: 11).accessibilityHidden(true)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text("Thinking")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if let dur = block.durationSeconds {
                        Text(String(format: "%.1fs", dur))
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    Spacer()

                    OBImage(name: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {

                Text(block.text)
                    .font(.body)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 33).padding(.trailing, 14).padding(.bottom, 12)
            }
        }
        .background(.quaternary.opacity(isExpanded ? 0.38 : 0.16), in: .rect(cornerRadius: 13))
    }
}

// MARK: - Inline Subagent Launch Card

private struct InlineSubagentCardView: View {
    let record: SubagentRunRecord
    let onInspect: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var statusColor: Color {
        switch record.status {
        case .running: OBColor.accent
        case .completed: OBColor.positive
        case .failed: OBColor.critical
        case .cancelled: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            OBStatusDot(color: statusColor, isLive: record.status == .running, size: 7)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.role)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(record.id)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                Text(record.events.last?.title ?? record.task)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            Button {
                onInspect()
            } label: {
                HStack(spacing: 4) {
                    OBImage(name: "rectangle.split.2x1", size: 10.5)
                        .font(.system(size: 10.5))
                    Text("Inspect")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(OBColor.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                        .fill(OBColor.accent.opacity(scheme == .dark ? 0.16 : 0.10))
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(statusColor.opacity(0.32), lineWidth: 0.75)
        )
    }
}

// MARK: - Split-Screen Subagent Inspector Pane

private struct SubagentSplitInspectorView: View {
    let subagents: [SubagentRunRecord]
    @Binding var selectedID: String?
    @OBOpaquePanels private var opaquePanels
    let onCancel: (String) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var selectedRecord: SubagentRunRecord? {
        if let selectedID, let match = subagents.first(where: { $0.id == selectedID }) {
            return match
        }
        return subagents.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Background tasks", obIcon: "person.2").font(.headline)
                Spacer()
                Button("Close background tasks", obIcon: "xmark", action: onClose)
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            }
            .padding(14)
            Divider()
            if subagents.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No background tasks")
                    } icon: {
                        OBImage(name: "person.2").foregroundStyle(.secondary)
                    }
                } description: {
                    Text("When OpenBot delegates a task, its progress and results appear here.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if subagents.count > 1 {
                    OBDropdownPicker(label: "Background task", selection: $selectedID,
                        options: subagents.map {
                            OBDropdownOption(value: Optional($0.id), title: "\($0.role) · \($0.status.rawValue) · \($0.task.prefix(60))")
                        })
                    .padding(12)
                    Divider()
                }

                if let rec = selectedRecord {
                    subagentDetailBody(rec)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func subagentDetailBody(_ rec: SubagentRunRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Summary card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        OBStatusDot(color: colorForStatus(rec.status), isLive: rec.status == .running, size: 7)
                        Text(rec.role)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(rec.id)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        Spacer()
                        if rec.status == .running {
                            Button("Cancel") {
                                onCancel(rec.id)
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(OBColor.critical)
                            .buttonStyle(.plain)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(OBColor.critical.opacity(0.12)))
                        }
                    }

                    Text(rec.task)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        if let usage = rec.usage {
                            Text("\(DirectChatSessionMetrics.formatTokens(usage.totalTokens)) tok · \(DirectChatSessionMetrics.formatUSD(usage.costUSD))")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if !rec.boundSkillIDs.isEmpty {
                            Text("Skills: \(rec.boundSkillIDs.joined(separator: ", "))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                        .fill(OBColor.surface(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                )

                // Live activity stream
                VStack(alignment: .leading, spacing: 6) {
                    Text("LIVE ACTIVITY (\(rec.events.count))")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 2)

                    if rec.events.isEmpty {
                        HStack(spacing: 8) {
                            if rec.status == .running {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                                Text("Starting subagent...")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("No intermediate events recorded.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(10)
                    } else {
                        ForEach(rec.events) { event in
                            subagentEventRow(event)
                        }
                    }
                }

                // Final Result / Error
                if let result = rec.result, !result.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("RESULT")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(OBColor.positive)
                        Text(result)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .fill(OBColor.surface(scheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .strokeBorder(OBColor.positive.opacity(0.32), lineWidth: 0.75)
                            )
                    }
                }

                if let error = rec.error, !error.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ERROR")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(OBColor.critical)
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(OBColor.critical)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .fill(OBColor.critical.opacity(0.08))
                            )
                    }
                }
            }
            .padding(14)
        }
    }

    private func subagentEventRow(_ event: SubagentActivityEvent) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                OBImage(name: iconForEvent(event), size: 10.5)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(colorForEvent(event))
                Text(event.title)
                    .font(.system(size: 11.5, weight: .semibold, design: event.kind == .toolCall ? .monospaced : .default))
                    .foregroundStyle(.primary)
                Spacer()
            }
            if let detail = event.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(OBColor.surfaceSubtle(scheme))
                    )
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
        )
    }

    private func colorForStatus(_ status: SubagentStatus) -> Color {
        switch status {
        case .running: OBColor.accent
        case .completed: OBColor.positive
        case .failed: OBColor.critical
        case .cancelled: .secondary
        }
    }

    private func iconForEvent(_ event: SubagentActivityEvent) -> String {
        switch event.kind {
        case .status: "circle.dotted"
        case .thinking: "brain"
        case .toolCall: "wrench.and.screwdriver"
        case .toolResult: event.succeeded == false ? "xmark.circle" : "checkmark.circle"
        case .message: "text.bubble"
        }
    }

    private func colorForEvent(_ event: SubagentActivityEvent) -> Color {
        switch event.kind {
        case .status: .secondary
        case .thinking: OBColor.info
        case .toolCall: OBColor.accent
        case .toolResult: event.succeeded == false ? OBColor.critical : OBColor.positive
        case .message: .primary
        }
    }
}

// MARK: - Image Lightbox Sheet

private struct DirectChatImageLightbox: View {
    let attachment: DirectChatAttachment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(attachment.fileName)
                    .font(.system(size: 13, weight: .semibold))
                if let w = attachment.width, let h = attachment.height {
                    Text("\(w) × \(h)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            if let img = NSImage(contentsOfFile: attachment.filePath) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 760, maxHeight: 540)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            } else {
                Text("Image file not found on disk.")
                    .foregroundStyle(.secondary)
                    .padding(40)
            }
        }
    }
}

extension AppState {
    func addDroppedImages(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = item as? URL
                    }
                    guard let url, TelegramMediaKind.isImageFile(path: url.path) else { return }
                    Task { @MainActor in
                        if let att = self.prepareDirectChatImageAttachment(from: url) {
                            self.mainAttachments.append(att)
                        }
                    }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                accepted = true
                provider.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let img = obj as? NSImage else { return }
                    Task { @MainActor in
                        if let att = self.prepareDirectChatImageAttachment(from: img) {
                            self.mainAttachments.append(att)
                        }
                    }
                }
            }
        }
        return accepted
    }

}
