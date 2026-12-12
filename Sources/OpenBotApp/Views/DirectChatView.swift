import AppKit
import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Direct In-App Chat View

struct DirectChatView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var draftText: String {
        get { state.drafts[chatKey] ?? "" }
        nonmutating set { state.drafts[chatKey] = newValue }
    }
    private var pendingAttachments: [DirectChatAttachment] {
        get { agent == nil ? state.mainAttachments : [] }
        nonmutating set { state.mainAttachments = newValue }
    }
    @State private var isDropTargeted: Bool = false
    @State private var showDisplaySettings: Bool = false
    @State private var showSubagentPane: Bool = false
    @State private var previewAttachment: DirectChatAttachment? = nil
    @State private var confirmNew = false
    @State private var nearBottom = true
    private var agent: ResidentAgent? { state.selectedResident }
    private var chatKey: String { agent?.chatID ?? AppState.directChatID }
    private var name: String { agent?.name ?? "OpenBot" }
    private var messages: [DirectChatMessage] {
        if let agent { return state.residentMessages[agent.id] ?? [] }
        return state.directChatMessages
    }
    private var run: SubagentRunRecord? { agent.flatMap { state.activeRun(for: $0) } }
    private var working: Bool { agent == nil ? state.isDirectChatResponding : run != nil }
    private var model: String {
        if agent == nil && state.chatGPT.enabled { return "ChatGPT" }
        if let agent, !agent.model.isEmpty { return agent.model }
        return state.config.ai.primaryModel
    }
    @FocusState private var isComposerFocused: Bool

    private var display: DirectChatDisplaySettings {
        state.config.directChatDisplay
    }

    private var slashCommandSuggestions: [SlashSuggestionItem] {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard agent == nil, trimmed.hasPrefix("/"), !trimmed.contains("\n"), !trimmed.contains(" ") else {
            return []
        }
        let needle = String(trimmed.dropFirst()).lowercased()
        var items: [SlashSuggestionItem] = ChatCommandRouter.builtInCommands.map { cmd in
            SlashSuggestionItem(
                id: "cmd-\(cmd.id)",
                insertText: "/\(cmd.id)",
                usage: cmd.usage,
                summary: cmd.summary,
                category: cmd.category
            )
        }
        if state.config.skillsPlugin.enabled {
            for skill in state.skills where skill.isEnabled {
                items.append(SlashSuggestionItem(
                    id: "skill-\(skill.id)",
                    insertText: "/\(skill.id)",
                    usage: "/\(skill.id) [prompt]",
                    summary: skill.description.isEmpty ? skill.name : skill.description,
                    category: "Skill"
                ))
            }
        }
        if needle.isEmpty {
            return Array(items.prefix(10))
        }
        return Array(items.filter {
            $0.insertText.lowercased().contains(needle)
            || $0.summary.lowercased().contains(needle)
            || $0.category.lowercased().contains(needle)
        }.prefix(10))
    }

    var body: some View {
        mainChatColumn
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(scheme == .dark ? Color(white: 0.105) : .white)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if let agent {
                        Button("Edit Agent", systemImage: "person.crop.circle.badge.pencil") { state.editingResident = agent }
                    }
                    Button { showDisplaySettings.toggle() } label: {
                        HoverIcon(glyph: .sliders, size: 19, active: showDisplaySettings)
                    }
                        .accessibilityLabel("Chat display")
                        .help("Chat display")
                        .popover(isPresented: $showDisplaySettings) { displaySettingsPopover }
                    Toggle("Subagent inspector", systemImage: "sidebar.right", isOn: $showSubagentPane)
                        .toggleStyle(.button)
                        .help("Subagent inspector")
                    Button("New Chat", systemImage: "square.and.pencil") { confirmNew = true }
                        .disabled(working || messages.isEmpty)
                }
            }
            .confirmationDialog("Clear this conversation and start a new chat?", isPresented: $confirmNew) {
                Button("Start New Chat", role: .destructive) {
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
                        .background(.regularMaterial, in: .rect(cornerRadius: 22))
                        .overlay { Label("Drop images to attach", systemImage: "photo.badge.plus").font(.title2) }
                        .padding(18).allowsHitTesting(false)
                }
            }
            .sheet(item: $previewAttachment) { DirectChatImageLightbox(attachment: $0) }
            .onAppear { if state.chatGPT.enabled { state.chatGPT.refresh() } }
            .onChange(of: chatKey, initial: true) {
                nearBottom = true
                isComposerFocused = true
                state.inspectedSubagentID = run?.id
            }
    }

    private var reasoningMenu: some View {
            Menu {
                Section("Reasoning Level") {
                    ForEach(ModelReasoningLevel.allCases) { level in
                        Button {
                            state.config.ai.reasoning.level = level
                            state.saveConfig()
                        } label: {
                            if state.config.ai.reasoning.level == level {
                                Label(level.displayName, systemImage: "checkmark")
                            } else {
                                Text(level.displayName)
                            }
                        }
                    }
                }

                Section("Auto Optimization Goal") {
                    ForEach(ReasoningOptimizationGoal.allCases) { goal in
                        Button {
                            state.config.ai.reasoning.optimizationGoal = goal
                            state.config.ai.reasoning.level = .auto
                            state.saveConfig()
                        } label: {
                            if state.config.ai.reasoning.level == .auto
                                && state.config.ai.reasoning.optimizationGoal == goal {
                                Label(goal.displayName, systemImage: "checkmark")
                            } else {
                                Text(goal.displayName)
                            }
                        }
                    }
                }

                if let last = state.lastReasoningResolution {
                    Section("Last Turn") {
                        Text(last.compactSummary)
                    }
                }
            } label: {
                Label(state.config.ai.reasoning.compactLabel, systemImage: "brain")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help(state.lastReasoningResolution?.reason ?? state.config.ai.reasoning.level.subtitle)
    }

    private var displaySettingsPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Chat display")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Reset") {
                    state.updateDirectChatDisplaySettings { $0 = DirectChatDisplaySettings() }
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(OBColor.accent)
            }

            let metrics = DirectChatSessionMetrics.compute(from: messages)
            Text("\(metrics.totalTokens.formatted()) tokens  ·  \(DirectChatSessionMetrics.formatUSD(metrics.costUSD))")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            VStack(spacing: 11) {
                displayToggle("Thinking", .brain, keyPath: \.showThinking)
                displayToggle("Expand automatically", .sparkles, keyPath: \.autoExpandThinking)
                    .disabled(!display.showThinking)
                    .opacity(display.showThinking ? 1 : 0.45)
                displayToggle("Commands and results", .terminal, keyPath: \.showToolCalls)
                displayToggle("Subagents", .stack, keyPath: \.showSubagentCards)
                Divider()
                displayToggle("Tokens and cost", .activity, keyPath: \.showTokenMetrics)
                displayToggle("Timestamps", .clock, keyPath: \.showTimestamps)
                displayToggle("Compact layout", .sliders, keyPath: \.compactMode)
            }
        }
        .padding(17)
        .frame(width: 292)
    }

    private func displayToggle(_ title: String, _ icon: HoverIcon.Glyph, keyPath: WritableKeyPath<DirectChatDisplaySettings, Bool>) -> some View {
        Toggle(isOn: Binding(
            get: { state.config.directChatDisplay[keyPath: keyPath] },
            set: { newValue in
                state.updateDirectChatDisplaySettings { $0[keyPath: keyPath] = newValue }
            }
        )) {
            HStack(spacing: 10) {
                HoverIcon(glyph: icon, size: 16).foregroundStyle(.secondary)
                Text(title).font(.body)
                Spacer(minLength: 6)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    // MARK: - Main Chat Column

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            if messages.isEmpty && !working {
                Spacer(minLength: 10)
                AgentFace(tint: agent?.tint ?? .pearl, size: 110, playful: true).id(chatKey)
                Text(agent == nil ? "What’s on your mind?" : "Ask \(name)")
                    .font(.system(size: 28, weight: .semibold)).tracking(-0.75)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let agent {
                    Text(agent.instructions.isEmpty ? agent.scope.title : agent.instructions)
                        .multilineTextAlignment(.center).lineLimit(2).foregroundStyle(.secondary)
                        .frame(maxWidth: 410).padding(.top, 8)
                }
                composerArea.padding(.top, 26)
                if slashCommandSuggestions.isEmpty && pendingAttachments.isEmpty {
                    ViewThatFits {
                        HStack(spacing: 18) { starters }
                        VStack(spacing: 8) { starters }
                    }.padding(.top, 16)
                }
                Spacer(minLength: 14)
                Spacer().frame(maxHeight: 55)
            } else {
                transcript.id(chatKey)
                composerArea.padding(.top, 10).padding(.bottom, 24)
            }
        }
    }

    @ViewBuilder private var starters: some View {
        if let agent {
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
            draftText = prompt
            isComposerFocused = true
        } label: {
            Label(text, systemImage: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 4)
        }.buttonStyle(.plain)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: display.compactMode ? 12 : 26) {
                    ForEach(messages) { message in
                        DirectChatMessageRow(
                            message: message, agent: agent, display: display,
                            subagentLookup: { id in state.subagentRuns.first { $0.id == id } },
                            onInspectSubagent: inspect, onPreviewAttachment: { previewAttachment = $0 }
                        )
                    }
                    if let run {
                        Button { inspect(run.id) } label: {
                            HStack {
                                AgentFace(tint: agent?.tint ?? .pearl, mood: .working, size: 40)
                                Text(run.events.last?.title ?? "Working…").foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption)
                                Spacer()
                            }
                        }.buttonStyle(.plain)
                    }
                    if agent == nil {
                        if let host = state.pendingDirectChatHostApproval {
                            pendingHostApprovalCard(command: host.command, assessment: host.assessment)
                        } else if let loop = state.pendingDirectChatLoopApproval {
                            pendingLoopApprovalCard(request: loop)
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: 720).padding(.horizontal, 28).padding(.top, 28)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY < 85
            } action: { _, value in nearBottom = value }
            .onChange(of: messages.last?.id) { _, _ in
                if nearBottom || messages.last?.role == .user { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: messages.last?.content.count) {
                if nearBottom { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: messages.last?.toolSteps.count) {
                if nearBottom { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !nearBottom {
                    Button { proxy.scrollTo("end", anchor: .bottom) } label: { Image(systemName: "arrow.down") }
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

    private func pendingHostApprovalCard(command: String, assessment: CommandRiskAssessment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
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

            HStack(spacing: 8) {
                Button {
                    state.resolvePendingDirectChatApproval(decision: "yes")
                } label: {
                    Text("Approve Once")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: OBRadius.control).fill(OBColor.positive))
                }
                .buttonStyle(.plain)

                if assessment.level != .critical {
                    Button {
                        state.resolvePendingDirectChatApproval(decision: "always")
                    } label: {
                        Text("Always Allow")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: OBRadius.control).fill(OBColor.surfaceSubtle(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: OBRadius.control).strokeBorder(OBColor.border(scheme), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    state.resolvePendingDirectChatApproval(decision: "no")
                } label: {
                    Text("Cancel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OBColor.critical)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: OBRadius.control).fill(OBColor.critical.opacity(0.10)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.warning.opacity(0.45), lineWidth: 1)
        )
    }

    private func pendingLoopApprovalCard(request: ProactiveLoopCreateRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OBColor.warning)
                Text("Proactive Loop Approval Required")
                    .font(.system(size: 12.5, weight: .semibold))
            }

            Text("\(request.name) · \(request.schedule.summary)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)

            HStack(spacing: 8) {
                Button("Approve Once") {
                    state.resolvePendingDirectChatApproval(decision: "yes")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Always Allow") {
                    state.resolvePendingDirectChatApproval(decision: "always")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Cancel") {
                    state.resolvePendingDirectChatApproval(decision: "no")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .fill(OBColor.surface(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.warning.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Composer Area

    private var composerArea: some View {
        VStack(spacing: 8) {
            // Slash command autocomplete popup
            let suggestions = slashCommandSuggestions
            if !suggestions.isEmpty {
                VStack(spacing: 2) {
                    ForEach(suggestions) { item in
                        Button {
                            draftText = item.insertText + " "
                            isComposerFocused = true
                        } label: {
                            HStack(spacing: 10) {
                                Text(item.usage)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(OBColor.accent)
                                    .lineLimit(1)

                                Text(item.summary)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Spacer(minLength: 4)

                                Text(item.category)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(OBColor.surfaceSubtle(scheme)))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                        .fill(OBColor.surface(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                        .strokeBorder(OBColor.borderStrong(scheme), lineWidth: 0.75)
                )
                .frame(maxWidth: 820)
            }

            // Pending image attachments preview strip
            if !pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pendingAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                if let nsImage = NSImage(contentsOfFile: att.filePath) {
                                    Image(nsImage: nsImage)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                                        )
                                } else {
                                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                        .fill(OBColor.surfaceSubtle(scheme))
                                        .frame(width: 56, height: 56)
                                        .overlay {
                                            Image(systemName: "photo")
                                                .foregroundStyle(.secondary)
                                        }
                                }

                                Button {
                                    pendingAttachments.removeAll { $0.id == att.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.white, Color.black.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                            }
                            .padding(.top, 5)
                            .padding(.trailing, 5)
                        }
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 12) {
                TextField("Message \(name)…", text: Binding(get: { draftText }, set: { draftText = $0 }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .lineLimit(2...7)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 6)
                    .onSubmit { if !NSEvent.modifierFlags.contains(.shift) { submitDraft() } }
                HStack(spacing: 12) {
                    if agent == nil {
                        Menu {
                            Button("Attach Images…", systemImage: "photo") { pickImageFiles() }
                            Button("Paste Image", systemImage: "doc.on.clipboard") { pasteImageFromClipboard() }
                            Button("Commands", systemImage: "slash.circle") { draftText = "/"; isComposerFocused = true }
                        } label: {
                            Image(systemName: "plus").font(.system(size: 16)).frame(width: 26, height: 26)
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    if let agent {
                        Button(shortModelName(model)) { state.editingResident = agent }
                            .buttonStyle(.plain).lineLimit(1).help(model)
                    } else {
                        Menu {
                            Button {
                                state.chatGPT.enabled = false
                            } label: {
                                Label(state.config.ai.primaryModel, systemImage: state.chatGPT.enabled ? "cpu" : "checkmark")
                            }
                            Button {
                                if state.chatGPT.account != nil { state.chatGPT.enabled = true }
                                else { state.selectedSection = .aiAndCalls }
                            } label: {
                                Label("ChatGPT", systemImage: state.chatGPT.enabled ? "checkmark" : "bubble.left")
                            }
                            if let window = state.chatGPT.account?.windows.first {
                                Text("Codex · \(window.usedPercent)% used")
                            }
                            Divider()
                            Button("Models & Usage…") { state.selectedSection = .aiAndCalls }
                        } label: {
                            Text(shortModelName(model)).lineLimit(1).truncationMode(.middle)
                        }.menuStyle(.borderlessButton).frame(maxWidth: 180).fixedSize(horizontal: false, vertical: true)
                            .disabled(working).help(model)
                    }
                    if agent == nil {
                        reasoningMenu
                        if let skill = state.directChatActiveSkillIDs.first {
                            Text("/\(skill)").lineLimit(1).foregroundStyle(OBColor.accent)
                        }
                    }
                    Spacer(minLength: 0)
                    if working {
                        Button {
                            if let run { state.cancelSubagent(id: run.id) }
                            else { state.stopDirectChatResponse() }
                        } label: {
                            Image(systemName: "stop.fill").frame(width: 31, height: 31)
                                .background(.quaternary, in: Circle())
                        }.buttonStyle(.plain).help("Stop")
                    }
                    let ready = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty
                    if !working || (agent == nil && ready) {
                        Button { submitDraft() } label: {
                            Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold))
                                .foregroundStyle(scheme == .dark ? .black : .white)
                                .frame(width: 31, height: 31)
                                .background(Color.primary.opacity(ready ? 1 : 0.25), in: Circle())
                        }
                        .buttonStyle(.plain).disabled(!ready)
                        .help(working ? "Queue follow-up" : "Send message")
                    }
                }
                .foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 13).padding(.top, 17).padding(.bottom, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(Color.accentColor.opacity(isComposerFocused ? 0.42 : 0), lineWidth: 1)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: isComposerFocused)
        }
        .frame(maxWidth: 720).padding(.horizontal, 24)
    }

    private func submitDraft() {
        let text = draftText
        if let agent {
            guard state.sendToResident(agent, text: text) else { return }
        } else {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty else { return }
            state.sendDirectChatMessage(text: text, attachments: pendingAttachments)
            pendingAttachments = []
        }
        draftText = ""
        isComposerFocused = true
    }

    private func pickImageFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = "Attach Photos"
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let att = state.prepareDirectChatImageAttachment(from: url) {
                    pendingAttachments.append(att)
                }
            }
        }
    }

    private func pasteImageFromClipboard() {
        let pb = NSPasteboard.general
        if let image = NSImage(pasteboard: pb),
           let att = state.prepareDirectChatImageAttachment(from: image) {
            pendingAttachments.append(att)
            return
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls where TelegramMediaKind.isImageFile(path: url.path) {
                if let att = state.prepareDirectChatImageAttachment(from: url) {
                    pendingAttachments.append(att)
                }
            }
        }
    }

    private func shortModelName(_ modelID: String) -> String {
        if let slash = modelID.lastIndex(of: "/") {
            return String(modelID[modelID.index(after: slash)...])
        }
        return modelID
    }
}

// MARK: - Slash Suggestion Item

private struct SlashSuggestionItem: Identifiable {
    let id: String
    let insertText: String
    let usage: String
    let summary: String
    let category: String
}

// MARK: - Message Row

private struct DirectChatMessageRow: View {
    let message: DirectChatMessage
    let agent: ResidentAgent?
    let display: DirectChatDisplaySettings
    let subagentLookup: (String) -> SubagentRunRecord?
    let onInspectSubagent: (String) -> Void
    let onPreviewAttachment: (DirectChatAttachment) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered: Bool = false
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
                    if !message.attachments.isEmpty {
                        LazyVGrid(columns: [.init(.adaptive(minimum: 96))]) {
                            ForEach(message.attachments) { att in
                                Button {
                                    onPreviewAttachment(att)
                                } label: {
                                    if let nsImg = NSImage(contentsOfFile: att.filePath) {
                                        Image(nsImage: nsImg)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 96, height: 96)
                                            .clipShape(RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                                    .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                                            )
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !message.content.isEmpty {
                        Text(message.content)
                            .font(.system(size: display.compactMode ? 13 : 15))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, display.compactMode ? 8 : 10)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .strokeBorder(Color.clear, lineWidth: 0.75)
                            )
                    }

                    if display.showTimestamps {
                        Text(Self.timeFormatter.string(from: message.timestamp))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

        case .assistant:
            VStack(alignment: .leading, spacing: display.compactMode ? 7 : 10) {
                // Assistant header row
                HStack(spacing: 7) {
                    AgentFace(tint: agent?.tint ?? .pearl, mood: message.isWorking ? .working : .idle,
                              size: 26, live: message.isWorking)
                    Text(agent?.name ?? "OpenBot")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    if message.isWorking {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.75)
                            Text(message.activePhaseLabel ?? "Working...")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(OBColor.accent)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(OBColor.accent.opacity(scheme == .dark ? 0.14 : 0.09))
                        )
                    }

                    Spacer()

                    if !message.content.isEmpty && (isHovered || copied) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.content, forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copied = false
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5))
                                Text(copied ? "Copied" : "Copy")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(copied ? OBColor.positive : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(OBColor.surfaceSubtle(scheme)))
                        }
                        .buttonStyle(.plain)
                    }
                }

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
                    VStack(spacing: 5) {
                        ForEach(message.toolSteps) { step in
                            ToolStepRowView(
                                step: step,
                                onInspectSubagent: onInspectSubagent
                            )
                        }
                    }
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
                        Image(systemName: "exclamationmark.triangle.fill")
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
                        .lineSpacing(4)
                        .font(.system(size: display.compactMode ? 13 : 15))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Footer metadata (tokens, cost, model, timestamp)
                if !message.isWorking && (display.showTokenMetrics || display.showTimestamps) {
                    HStack(spacing: 8) {
                        if display.showTokenMetrics, let usage = message.usage {
                            Text("\(DirectChatSessionMetrics.formatTokens(usage.promptTokens)) in · \(DirectChatSessionMetrics.formatTokens(usage.completionTokens)) out")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.tertiary)

                            if usage.cachedPromptTokens > 0 {
                                Text("(\(DirectChatSessionMetrics.formatTokens(usage.cachedPromptTokens)) cached)")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(OBColor.positive.opacity(0.85))
                            }

                            Text("·")
                                .foregroundStyle(.quaternary)

                            Text(message.modelID?.hasPrefix("ChatGPT") == true ? "ChatGPT" : "\(usage.isEstimated ? "~" : "")\(DirectChatSessionMetrics.formatUSD(usage.costUSD))")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        if display.showTimestamps {
                            if display.showTokenMetrics && message.usage != nil {
                                Text("·")
                                    .foregroundStyle(.quaternary)
                            }
                            Text(Self.timeFormatter.string(from: message.timestamp))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }

                        Spacer()
                    }
                    .padding(.top, 2)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
            }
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
                            Button("Copy", systemImage: "doc.on.doc") {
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
    @Environment(\.colorScheme) private var scheme

    init(block: DirectChatThinkingBlock, initiallyExpanded: Bool) {
        self.block = block
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "brain")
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

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .overlay(OBColor.divider(scheme))

                Text(block.text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
        )
    }
}

// MARK: - Tool Step Row

private struct ToolStepRowView: View {
    let step: DirectChatToolStep
    let onInspectSubagent: (String) -> Void

    @State private var isExpanded: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    statusGlyph

                    Text(step.toolName)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)

                    Text(compactPreview(step.inputSummary))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    if let subID = step.subagentID {
                        Button("Inspect") {
                            onInspectSubagent(subID)
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(OBColor.accent)
                        .buttonStyle(.plain)
                    }

                    if let dur = step.durationSeconds {
                        Text(String(format: "%.1fs", dur))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .overlay(OBColor.divider(scheme))

                VStack(alignment: .leading, spacing: 8) {
                    if !step.inputSummary.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("INPUT")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.tertiary)
                            Text(step.inputSummary)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(OBColor.consoleText)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(OBColor.consoleBackground)
                                )
                        }
                    }

                    if let output = step.outputSummary, !output.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("OUTPUT")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.tertiary)
                            Text(output)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(OBColor.consoleText)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(OBColor.consoleBackground)
                                )
                        }
                    }
                }
                .padding(10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var statusGlyph: some View {
        switch step.status {
        case .running:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(OBColor.positive)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(OBColor.critical)
        case .awaitingApproval:
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 11))
                .foregroundStyle(OBColor.warning)
        }
    }

    private func compactPreview(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
                    Image(systemName: "rectangle.split.2x1")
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
            // Inspector Header
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(OBColor.accent)
                Text("Subagent Inspector")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close subagent pane")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(OBColor.surface(scheme))

            Divider()
                .overlay(OBColor.divider(scheme))

            if subagents.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No subagents yet")
                    } icon: {
                        HoverIcon(glyph: .stack, size: 38).foregroundStyle(.secondary)
                    }
                } description: {
                    Text("When OpenBot delegates a task, its progress and results appear here.")
                }
                .padding(.horizontal, 12)
            } else {
                // Subagent tabs strip
                if subagents.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(subagents.prefix(12)) { sub in
                                let isSelected = sub.id == selectedRecord?.id
                                Button {
                                    selectedID = sub.id
                                } label: {
                                    HStack(spacing: 5) {
                                        OBStatusDot(
                                            color: colorForStatus(sub.status),
                                            isLive: sub.status == .running,
                                            size: 6
                                        )
                                        Text(sub.role)
                                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                            .fill(isSelected ? OBColor.surface(scheme) : OBColor.surfaceSubtle(scheme))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                            .strokeBorder(isSelected ? OBColor.accent.opacity(0.45) : OBColor.border(scheme), lineWidth: 0.75)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                    Divider()
                        .overlay(OBColor.divider(scheme))
                }

                if let rec = selectedRecord {
                    subagentDetailBody(rec)
                }
            }
        }
        .background(.regularMaterial)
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
                Image(systemName: iconForEvent(event))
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
