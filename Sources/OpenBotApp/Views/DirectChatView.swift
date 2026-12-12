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
        get { state.drafts[AppState.directChatID] ?? "" }
        nonmutating set { state.drafts[AppState.directChatID] = newValue }
    }
    private var pendingAttachments: [DirectChatAttachment] {
        get { state.mainAttachments }
        nonmutating set { state.mainAttachments = newValue }
    }
    @State private var isDropTargeted: Bool = false
    @State private var showDisplaySettings: Bool = false
    @State private var showSubagentPane: Bool = false
    @State private var previewAttachment: DirectChatAttachment? = nil
    @State private var selectedCommandIndex: Int = 0
    @FocusState private var isComposerFocused: Bool

    private var display: DirectChatDisplaySettings {
        state.config.directChatDisplay
    }

    private var runningSubagentsCount: Int {
        state.subagentRuns.filter { $0.status == .running }.count
    }

    private var inspectedSubagent: SubagentRunRecord? {
        if let id = state.inspectedSubagentID,
           let match = state.subagentRuns.first(where: { $0.id == id }) {
            return match
        }
        return state.subagentRuns.first
    }

    private var slashCommandSuggestions: [SlashSuggestionItem] {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains("\n"), !trimmed.contains(" ") else {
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
        VStack(spacing: 0) {
            chatHeaderBar

            Divider()
                .overlay(OBColor.divider(scheme))

            if showSubagentPane {
                HSplitView {
                    mainChatColumn
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                    SubagentSplitInspectorView(
                        subagents: state.subagentRuns,
                        selectedID: Binding(
                            get: { state.inspectedSubagentID ?? state.subagentRuns.first?.id },
                            set: { state.inspectedSubagentID = $0 }
                        ),
                        onCancel: { id in state.cancelSubagent(id: id) },
                        onClose: {
                            withAnimation(OBMotion.resolve(OBMotion.panel, reduceMotion: reduceMotion)) {
                                showSubagentPane = false
                            }
                        }
                    )
                    .frame(minWidth: 340, idealWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                mainChatColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(OBColor.canvas(scheme))
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            state.addDroppedImages(providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: OBRadius.hero, style: .continuous)
                    .strokeBorder(OBColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.hero, style: .continuous)
                            .fill(OBColor.accent.opacity(0.08))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 28, weight: .medium))
                                .foregroundStyle(OBColor.accent)
                            Text("Drop images to attach to chat")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(14)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $previewAttachment) { attachment in
            DirectChatImageLightbox(attachment: attachment)
        }
    }

    // MARK: - Header Bar

    private var chatHeaderBar: some View {
        let metrics = state.directChatSessionMetrics

        return HStack(spacing: 10) {
            // Active model pill
            HStack(spacing: 7) {
                OBStatusDot(
                    color: state.isDirectChatResponding ? OBColor.accent : OBColor.positive,
                    isLive: state.isDirectChatResponding,
                    size: 7
                )
                Text(shortModelName(state.config.ai.primaryModel))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text("·")
                    .foregroundStyle(.tertiary)

                Text("Independent Context")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(OBColor.surface(scheme))
            )
            .overlay(
                Capsule()
                    .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
            )
            .help(
                state.config.ai.effectiveFallbackModel().map {
                    "Primary: \(state.config.ai.primaryModel) · Fallback: \($0)"
                } ?? "Primary: \(state.config.ai.primaryModel)"
            )

            // Quick Reasoning Level & Auto Goal selector pill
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
                HStack(spacing: 5) {
                    Image(systemName: "brain")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(state.config.ai.reasoning.level == .none ? Color.secondary : OBColor.accent)
                    Text(state.config.ai.reasoning.compactLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(OBColor.surfaceSubtle(scheme))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(state.lastReasoningResolution?.reason ?? state.config.ai.reasoning.level.subtitle)

            // Active skills pills
            if !state.directChatActiveSkillIDs.isEmpty {
                HStack(spacing: 4) {
                    ForEach(state.directChatActiveSkillIDs.prefix(3), id: \.self) { skillID in
                        Text("/\(skillID)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(OBColor.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(OBColor.accent.opacity(scheme == .dark ? 0.16 : 0.10))
                            )
                    }
                }
            }

            Spacer(minLength: 8)

            // Live session token & cost summary
            if display.showTokenMetrics && metrics.totalTokens > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text("\(DirectChatSessionMetrics.formatTokens(metrics.totalTokens)) tok")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text("\(metrics.hasEstimatedCost ? "~" : "")\(DirectChatSessionMetrics.formatUSD(metrics.costUSD))")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(OBColor.surfaceSubtle(scheme))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                )
                .help("Session usage: \(metrics.promptTokens) prompt · \(metrics.completionTokens) completion · \(metrics.cachedPromptTokens) cached")
            }

            // Split-Screen Subagent Inspector Toggle
            Button {
                withAnimation(OBMotion.resolve(OBMotion.panel, reduceMotion: reduceMotion)) {
                    showSubagentPane.toggle()
                    if showSubagentPane, state.inspectedSubagentID == nil {
                        state.inspectedSubagentID = state.subagentRuns.first?.id
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Subagents")
                        .font(.system(size: 11.5, weight: .medium))
                    if runningSubagentsCount > 0 {
                        Text("\(runningSubagentsCount)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(OBColor.accent))
                    } else if !state.subagentRuns.isEmpty {
                        Text("\(state.subagentRuns.count)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(showSubagentPane ? OBColor.accent : .primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .fill(showSubagentPane ? OBColor.accent.opacity(scheme == .dark ? 0.16 : 0.10) : OBColor.surface(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .strokeBorder(showSubagentPane ? OBColor.accent.opacity(0.4) : OBColor.border(scheme), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Toggle split-screen subagent inspector")

            // Display Settings Popover
            Button {
                showDisplaySettings.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .fill(OBColor.surface(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .help("Customize chat display elements")
            .popover(isPresented: $showDisplaySettings, arrowEdge: .bottom) {
                displaySettingsPopover
            }

            // New Chat button
            Button {
                state.startNewDirectChat()
                pendingAttachments = []
                draftText = ""
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("New")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .fill(OBColor.surface(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Start a new conversation (/new)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(OBColor.canvas(scheme))
    }

    private var displaySettingsPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Display Elements")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Reset") {
                    state.updateDirectChatDisplaySettings { $0 = DirectChatDisplaySettings() }
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(OBColor.accent)
            }

            Divider()

            VStack(alignment: .leading, spacing: 9) {
                displayToggle("Thinking & Reasoning", keyPath: \.showThinking)
                displayToggle("Auto-expand Thinking", keyPath: \.autoExpandThinking)
                    .disabled(!display.showThinking)
                    .opacity(display.showThinking ? 1 : 0.45)
                displayToggle("Tool Calls & Outputs", keyPath: \.showToolCalls)
                displayToggle("Subagent Cards", keyPath: \.showSubagentCards)
                displayToggle("Tokens & Cost (USD)", keyPath: \.showTokenMetrics)
                displayToggle("Timestamps", keyPath: \.showTimestamps)
                displayToggle("Compact Layout", keyPath: \.compactMode)
            }
        }
        .padding(14)
        .frame(width: 248)
    }

    private func displayToggle(_ title: String, keyPath: WritableKeyPath<DirectChatDisplaySettings, Bool>) -> some View {
        Toggle(isOn: Binding(
            get: { state.config.directChatDisplay[keyPath: keyPath] },
            set: { newValue in
                state.updateDirectChatDisplaySettings { $0[keyPath: keyPath] = newValue }
            }
        )) {
            Text(title)
                .font(.system(size: 12.5))
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    // MARK: - Main Chat Column

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: display.compactMode ? 10 : 16) {
                        if state.directChatMessages.isEmpty {
                            emptyStateView
                                .padding(.top, 56)
                        } else {
                            ForEach(state.directChatMessages) { message in
                                DirectChatMessageRow(
                                    message: message,
                                    display: display,
                                    subagentLookup: { id in
                                        state.subagentRuns.first(where: { $0.id == id })
                                    },
                                    onInspectSubagent: { id in
                                        state.inspectedSubagentID = id
                                        withAnimation(OBMotion.resolve(OBMotion.panel, reduceMotion: reduceMotion)) {
                                            showSubagentPane = true
                                        }
                                    },
                                    onPreviewAttachment: { att in
                                        previewAttachment = att
                                    }
                                )
                                .id(message.id)
                            }
                        }

                        // Inline approval card if a Mac command or proactive loop awaits confirmation
                        if let pendingHost = state.pendingDirectChatHostApproval {
                            pendingHostApprovalCard(command: pendingHost.command, assessment: pendingHost.assessment)
                                .id("pending-host-approval")
                        } else if let pendingLoop = state.pendingDirectChatLoopApproval {
                            pendingLoopApprovalCard(request: pendingLoop)
                                .id("pending-loop-approval")
                        }

                        Color.clear
                            .frame(height: 8)
                            .id("chat-bottom-anchor")
                    }
                    .frame(maxWidth: 820)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: state.directChatMessages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: state.directChatMessages.last?.toolSteps.count ?? 0) { _, _ in
                    proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                }
                .onChange(of: state.directChatMessages.last?.content.count ?? 0) { _, _ in
                    proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                }
            }

            Divider()
                .overlay(OBColor.divider(scheme))

            composerArea
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(OBColor.accent.opacity(scheme == .dark ? 0.14 : 0.10))
                    .frame(width: 56, height: 56)
                Circle()
                    .strokeBorder(OBColor.accent.opacity(0.28), lineWidth: 1)
                    .frame(width: 56, height: 56)
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(OBColor.accent)
            }

            VStack(spacing: 6) {
                Text("Chat with OpenBot")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("Same agent, memory, skills, tools, and subagents as Telegram — with an independent conversation context.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            HStack(spacing: 8) {
                quickStarterChip("Check my status", prompt: "/status")
                quickStarterChip("List skills", prompt: "/skills")
                quickStarterChip("Show commands", prompt: "/help")
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 24)
    }

    private func quickStarterChip(_ title: String, prompt: String) -> some View {
        Button {
            state.sendDirectChatMessage(text: prompt)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .fill(OBColor.surface(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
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

            // Input box
            HStack(alignment: .bottom, spacing: 8) {
                // Attach photo button
                Button {
                    pickImageFiles()
                } label: {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                }
                .buttonStyle(.plain)
                .help("Attach photos (or drag & drop / paste image)")

                // Paste image from clipboard button (shown when clipboard contains an image)
                Button {
                    pasteImageFromClipboard()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                }
                .buttonStyle(.plain)
                .help("Paste image from clipboard")

                // Text field
                TextField("Message OpenBot or type / for commands...", text: Binding(get: { draftText }, set: { draftText = $0 }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .lineLimit(1...6)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .onSubmit {
                        if !NSEvent.modifierFlags.contains(.shift) {
                            submitDraft()
                        }
                    }

                // Send / Queue / Stop button
                let canSend = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty
                if state.isDirectChatResponding {
                    if canSend {
                        Button {
                            submitDraft()
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                        .fill(OBColor.accent)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Queue follow-up for the current turn (Return)")
                    }
                    Button {
                        state.stopDirectChatResponse()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                    .fill(OBColor.critical)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Stop generating")
                } else {
                    Button {
                        submitDraft()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(canSend ? .white : .secondary)
                            .frame(width: 32, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                    .fill(canSend ? OBColor.accent : OBColor.surfaceSubtle(scheme))
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send message (Return)")
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .fill(OBColor.surface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .strokeBorder(isComposerFocused ? OBColor.accent.opacity(0.55) : OBColor.border(scheme), lineWidth: 1)
            )
            .frame(maxWidth: 820)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(OBColor.canvas(scheme))
    }

    // MARK: - Actions & Attachments

    private func submitDraft() {
        let text = draftText
        let attachments = pendingAttachments
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else {
            return
        }
        draftText = ""
        pendingAttachments = []
        state.sendDirectChatMessage(text: text, attachments: attachments)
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
                        HStack(spacing: 6) {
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
                            .font(.system(size: display.compactMode ? 12.5 : 13.5))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, display.compactMode ? 8 : 10)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .fill(OBColor.accent.opacity(scheme == .dark ? 0.18 : 0.11))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                    .strokeBorder(OBColor.accent.opacity(0.24), lineWidth: 0.75)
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
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(OBColor.accent.opacity(scheme == .dark ? 0.18 : 0.12))
                            .frame(width: 22, height: 22)
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(OBColor.accent)
                    }

                    Text("OpenBot")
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
                if display.showSubagentCards && !message.subagentIDs.isEmpty {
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
                    markdownText(message.content)
                        .font(.system(size: display.compactMode ? 12.5 : 13.5))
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

                            Text("\(usage.isEstimated ? "~" : "")\(DirectChatSessionMetrics.formatUSD(usage.costUSD))")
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
            .padding(display.compactMode ? 11 : 14)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .fill(OBColor.surface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
            )
            .onHover { hovering in
                isHovered = hovering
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
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "square.stack.3d.up.slash")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text("No subagents launched yet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("When OpenBot delegates background work, you can inspect its live thinking, tool calls, and output right here.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 260)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .background(OBColor.canvas(scheme))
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
