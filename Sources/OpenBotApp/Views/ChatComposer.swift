import AppKit
import ImageIO
import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

/// Draft changes only invalidate this subtree. The transcript and toolbar stay independent of typing.
struct ChatComposer: View {
    @Environment(AppState.self) private var state
    @OBReducedMotion private var reduced
    let agent: ResidentAgent?
    let working: Bool
    let focus: FocusState<String?>.Binding
    let openModels: (SettingsPane) -> Void
    let preview: (DirectChatAttachment) -> Void
    @State private var dictation = ChatDictation()
    @State private var highlighted = 0
    @State private var dismissedQuery: String?

    private var name: String { agent?.name ?? "Chief" }
    private var chatKey: String { agent?.chatID ?? AppState.directChatID }
    private var run: SubagentRunRecord? { agent.flatMap { state.activeRun(for: $0) } }
    private var isComposerFocused: Bool {
        get { focus.wrappedValue == chatKey }
        nonmutating set { focus.wrappedValue = newValue ? chatKey : nil }
    }
    private var draftText: String {
        get { state.drafts[chatKey] ?? "" }
        nonmutating set { state.drafts[chatKey] = newValue }
    }
    private var pendingAttachments: [DirectChatAttachment] {
        get { agent == nil ? state.mainAttachments : [] }
        nonmutating set { state.mainAttachments = newValue }
    }
    private var model: String {
        if let agent, !agent.model.isEmpty { return agent.model }
        if agent == nil && state.chatGPT.enabled { return "ChatGPT" }
        return state.config.ai.primaryModel
    }
    private var ready: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty
    }

    var body: some View {
        let suggestions = dictation.active || dismissedQuery == draftText ? [] : slashCommandSuggestions
        VStack(spacing: 10) {
            if !suggestions.isEmpty {
                suggestionList(suggestions)
                    .transition(.opacity)
            }
            VStack(alignment: .leading, spacing: 9) {
                if !pendingAttachments.isEmpty {
                    attachments
                }
                if dictation.active {
                    recording
                } else {
                    HStack(spacing: 9) {
                        if let agent {
                            if agent.id != ResidentAgent.developer.id {
                                Button("Edit Agent", obIcon: "pencil") { state.editingResident = agent }
                                    .labelStyle(.iconOnly)
                                    .help("Edit \(agent.name)")
                            }
                        } else {
                            attachmentMenu
                        }
                        messageField(suggestions: suggestions)
                        if draftText.isEmpty {
                            if agent == nil {
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 12) {
                                        modelMenu
                                        reasoningMenu
                                    }.fixedSize()
                                    OBActionMenu("Model & Reasoning", obIcon: "cpu") {
                                        modelActions
                                        reasoningActions
                                    }
                                    .labelStyle(.iconOnly)
                                    .fixedSize()
                                    .help("Model and reasoning")
                                }
                            } else {
                                Text(shortModelName(model)).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: 150, alignment: .trailing).foregroundStyle(.secondary).help(model)
                            }
                        }
                        sendControls
                    }
                    .buttonStyle(.borderless)
                    .tint(OBColor.control)
                    .font(.system(size: 12, weight: .medium))
                    .frame(minHeight: 32)
                }
                if let error = dictation.error {
                    HStack {
                        Text(error).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        Spacer()
                        Button("Dismiss", systemImage: "xmark") { dictation.error = nil }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }.padding(.horizontal, 8).padding(.bottom, 5)
                }
                if agent == nil, let skill = state.directChatActiveSkillIDs.first {
                    Text("/\(skill)").font(.caption.monospaced()).lineLimit(1).foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .obFloatingSurface(radius: 24)
            .animation(reduced ? nil : OBMotion.panel, value: pendingAttachments.count)
        }
        .onDisappear { dictation.cancel() }
        .onChange(of: draftText) {
            highlighted = 0
            dismissedQuery = nil
        }
        .animation(reduced ? nil : OBMotion.panel, value: suggestions.isEmpty)
    }

    private func messageField(suggestions: [ChatCommandDescriptor]) -> some View {
        TextField("Message \(name)", text: Binding(get: { draftText }, set: { draftText = $0 }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .lineLimit(1...7)
            .focused(focus, equals: chatKey)
            .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
            .accessibilityHint("Return to send. Shift-Return for a new line. Type a slash for commands.")
            .onKeyPress(.return, phases: [.down, .repeat]) { press in
                guard press.modifiers.contains(.shift) else { return .ignored }
                insertLineBreak()
                return .handled
            }
            .onSubmit {
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { insertLineBreak() }
                else { submitDraft() }
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .tab, .escape]) { key in
                guard !suggestions.isEmpty, key.modifiers.isDisjoint(with: [.command, .shift, .option, .control]) else { return .ignored }
                switch key.key {
                case .upArrow: highlighted = (highlighted - 1 + suggestions.count) % suggestions.count
                case .downArrow: highlighted = (highlighted + 1) % suggestions.count
                case .tab: select(suggestions[min(highlighted, suggestions.count - 1)])
                case .escape: dismissedQuery = draftText
                default: return .ignored
                }
                return .handled
            }
    }

    private func pickerLabel(_ title: String) -> some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
    }

    private var attachmentMenu: some View {
        OBActionMenu {
            Group {
                OBMenuHeading("Images")
                Button("Attach Images…", obIcon: "photo.on.rectangle") { pickImageFiles() }
                Button("Paste Image", obIcon: "doc.on.clipboard") { pasteImageFromClipboard() }
            }
            Group {
                OBMenuHeading("Tools")
                Button("Browse Commands", obIcon: "slash.circle") {
                    if draftText.isEmpty { draftText = "/" }
                    dismissedQuery = nil
                    isComposerFocused = true
                }
                .disabled(!draftText.isEmpty && slashCommandSuggestions.isEmpty)
            }
        } label: {
            Label("Attachments and commands", obIcon: "plus")
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .frame(width: 26, height: 26)
        }
        .fixedSize()
        .help("Attach images or browse commands")
    }

    @ViewBuilder private var modelActions: some View {
        Group {
            OBMenuHeading("Main chat")
            OBMenuChoice(title: state.config.ai.primaryModel.isEmpty ? "Primary provider" : state.config.ai.primaryModel,
                         checked: !state.chatGPT.enabled) { state.chatGPT.enabled = false }
                .disabled(working)
            OBMenuChoice(title: state.chatGPT.account == nil && !state.chatGPT.enabled ? "Connect ChatGPT…" : "ChatGPT",
                         checked: state.chatGPT.enabled) {
                if state.chatGPT.account == nil { openModels(.chatGPT) }
                else { state.chatGPT.enabled = true }
            }
            .disabled(working)
            if let window = state.chatGPT.account?.windows.first {
                Text("Codex · \(window.usedPercent)% used")
            }
        }
        Divider()
        Button("Models & Calls…", obIcon: "gearshape") { openModels(.provider) }
    }

    private var modelMenu: some View {
        OBActionMenu { modelActions } label: {
            pickerLabel(model.isEmpty ? "Choose Model" : shortModelName(model)).frame(maxWidth: 180)
        }
        .accessibilityLabel("Chat model")
        .accessibilityValue(model)
        .help(model.isEmpty ? "Choose a model" : model)
    }

    @ViewBuilder private var reasoningActions: some View {
        Group {
            OBMenuHeading("Reasoning effort")
            ForEach(ModelReasoningLevel.allCases) { level in
                OBMenuChoice(title: level.displayName, checked: state.config.ai.reasoning.level == level) {
                    state.config.ai.reasoning.level = level
                    state.savePreference(\.ai.reasoning)
                }
            }
        }
        Group {
            OBMenuHeading("Switch to automatic")
            ForEach(ReasoningOptimizationGoal.allCases) { goal in
                Button {
                    state.config.ai.reasoning.optimizationGoal = goal
                    state.config.ai.reasoning.level = .auto
                    state.savePreference(\.ai.reasoning)
                } label: {
                    if state.config.ai.reasoning.level == .auto && state.config.ai.reasoning.optimizationGoal == goal {
                        Label(goal.displayName, obIcon: "checkmark")
                    } else {
                        Text(goal.displayName)
                    }
                }
            }
        }
        if let last = state.lastReasoningResolution {
            OBMenuHeading("Last turn")
            Text(last.compactSummary)
        }
        Divider()
        Button("Decision Settings…", obIcon: "gearshape") { openModels(.decisions) }
    }

    private var reasoningMenu: some View {
        OBActionMenu { reasoningActions } label: {
            pickerLabel(state.config.ai.reasoning.compactLabel)
        }
        .accessibilityLabel("Reasoning effort")
        .accessibilityValue(state.config.ai.reasoning.compactLabel)
        .help(state.lastReasoningResolution?.reason ?? state.config.ai.reasoning.level.subtitle)
    }

    private var dictationPrefix: String {
        draftText.last?.isWhitespace == false ? draftText + " " : draftText
    }

    private var recording: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.vertical) {
                Text("\(dictationPrefix)\(dictation.confirmed)\(Text(dictation.pending).foregroundStyle(.tint))")
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 140)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            HStack(spacing: 12) {
                Button("Cancel dictation", systemImage: "xmark") {
                    dictation.cancel()
                    isComposerFocused = true
                }.keyboardShortcut(.cancelAction).help("Discard dictation")
                if dictation.phase == .listening {
                    DictationWaveform(levels: dictation.levels)
                } else {
                    ProgressView().controlSize(.small)
                    Text(dictation.phase == .preparing ? "Starting microphone…" : "Finishing dictation…")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Button("Stop dictation", systemImage: "stop.fill") { dictation.finish(send: false) }
                    .disabled(dictation.phase != .listening)
                    .help("Stop and keep text")
                Button("Finish and send", systemImage: "arrow.up") { dictation.finish(send: true) }
                    .disabled(dictation.phase != .listening)
                    .buttonStyle(.borderedProminent)
                    .help("Finish dictation and send")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .labelStyle(.iconOnly)
            .frame(height: 32)
        }.padding(.top, 8)
    }

    private var sendControls: some View {
        HStack(spacing: 8) {
            if working {
                Button("Stop", obIcon: "stop.fill") {
                    if let run { state.cancelSubagent(id: run.id) }
                    else if agent == nil { state.stopDirectChatResponse() }
                }
                .buttonStyle(.bordered)
                .help("Stop response")
            }
            if !working {
                Button("Dictate", systemImage: "mic") {
                    dictation.start(config: state.config.localVoiceSTTPlugin) { text, send in
                        if !text.isEmpty { draftText = dictationPrefix + text }
                        if send { submitDraft() }
                        isComposerFocused = true
                    }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .buttonStyle(.plain)
                .font(.system(size: 15))
                .frame(width: 26, height: 26)
                .help("Dictate locally with TinyASR")
            }
            let command = draftText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/")
            if ready && (agent == nil || !working || command) {
                Button(working && !command ? "Queue Follow-Up" : "Send Message", obIcon: working ? "text.append" : "arrow.up") {
                    submitDraft()
                }
                .buttonStyle(.borderedProminent)
                .help(working && !command ? "Queue follow-up" : "Send message (Return)")
            }
        }
        .buttonBorderShape(.circle)
        .labelStyle(.iconOnly)
        .controlSize(.regular)
        .animation(reduced ? nil : OBMotion.hover, value: ready)
        .animation(reduced ? nil : OBMotion.hover, value: working)
    }

    private func select(_ item: ChatCommandDescriptor) {
        // Some aliases (e.g. /stt) imply a subcommand. Keep the typed alias intact.
        let alias = item.aliases.first { $0.hasPrefix(draftText.lowercased()) && draftText.count > 1 }
        draftText = (alias ?? "/\(item.id)") + " "
        dismissedQuery = draftText
        isComposerFocused = true
    }

    private func suggestionList(_ suggestions: [ChatCommandDescriptor]) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text("Commands").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("↑ ↓ Choose    ⇥ Insert    Esc Close").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(suggestions.enumerated(), id: \.element.id) { index, item in
                            Button { select(item) } label: {
                                HStack(spacing: 10) {
                                    Text(item.usage).font(.callout.monospaced().weight(.medium))
                                        .layoutPriority(1)
                                    Text(item.summary).foregroundStyle(.secondary).font(.callout)
                                    Spacer(minLength: 0)
                                    Text(item.category).font(.caption).foregroundStyle(.secondary)
                                }
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(OBColor.accent.opacity(index == highlighted ? 0.16 : 0),
                                            in: .rect(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(index == highlighted ? .isSelected : [])
                            .help(([item.usage] + item.aliases + [item.summary]).joined(separator: "\n"))
                            .onHover { if $0 { highlighted = index } }
                            .id(index)
                        }
                    }
                }
                .frame(height: CGFloat(min(5, suggestions.count)) * 31)
                .accessibilityLabel("Command suggestions")
                .onChange(of: draftText) { proxy.scrollTo(0, anchor: .top) }
                .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
            }
        }
        .padding(7)
        .obFloatingSurface(radius: 18)
    }

    private var attachments: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 9) {
                ForEach(pendingAttachments) { attachment in
                    Button {
                        preview(attachment)
                    } label: {
                        ChatThumbnail(path: attachment.filePath, size: 58)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preview \(URL(fileURLWithPath: attachment.filePath).lastPathComponent)")
                    .overlay(alignment: .topTrailing) {
                        Button("Remove attachment", obIcon: "xmark.circle.fill") {
                            pendingAttachments.removeAll { $0.id == attachment.id }
                        }
                        .labelStyle(.iconOnly)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.8))
                        .buttonStyle(.plain)
                        .help("Remove attachment")
                        .offset(x: 3, y: -3)
                    }
                    .padding(5)
                }
            }
        }
        .scrollIndicators(.automatic)
    }

    private var slashCommandSuggestions: [ChatCommandDescriptor] {
        guard draftText.hasPrefix("/"), !draftText.contains(where: \.isWhitespace) else { return [] }
        return state.chatCommands(matching: draftText, for: agent)
    }

    private func insertLineBreak() {
        // Use the focused editor to preserve the insertion point, selection, undo and input method.
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
        editor.insertText("\n", replacementRange: editor.selectedRange())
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

/// Decode a small preview off the main actor. Full resolution is only needed in the lightbox.
struct ChatThumbnail: View {
    let path: String
    let size: CGFloat
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: displayScale).resizable().scaledToFill()
            } else {
                OBImage(name: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: 10))
        .task(id: path) {
            let pixels = Int((size * displayScale).rounded(.up))
            let thumbnail = await Self.thumbnail(at: path, pixels: pixels)
            if !Task.isCancelled { image = thumbnail }
        }
    }

    @concurrent private static func thumbnail(at path: String, pixels: Int) async -> CGImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ] as CFDictionary)
    }
}
