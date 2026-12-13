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
        let suggestions = dismissedQuery == draftText ? [] : slashCommandSuggestions
        VStack(spacing: 10) {
            if !suggestions.isEmpty {
                suggestionList(suggestions)
                    .transition(.opacity)
            }
            VStack(alignment: .leading, spacing: 9) {
                if !pendingAttachments.isEmpty {
                    attachments
                }
                TextField("Message \(name)", text: Binding(get: { draftText }, set: { draftText = $0 }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...7)
                    .focused(focus, equals: chatKey)
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                    .accessibilityHint(agent == nil ? "Return to send. Shift-Return for a new line. Type a slash for commands."
                                                    : "Return to send. Shift-Return for a new line.")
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

                HStack(spacing: 10) {
                    if let agent {
                        Button("Edit Agent", systemImage: "pencil") { state.editingResident = agent }
                            .help("Edit \(agent.name)")
                        Text(shortModelName(model)).lineLimit(1).foregroundStyle(.secondary).help(model)
                    } else {
                        attachmentMenu
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) {
                                modelMenu
                                reasoningMenu
                            }.fixedSize()
                            Menu("Model & Reasoning", systemImage: "cpu") {
                                modelMenu
                                reasoningMenu
                            }
                            .fixedSize()
                            Menu("Model & Reasoning", systemImage: "cpu") {
                                modelMenu
                                reasoningMenu
                            }
                            .labelStyle(.iconOnly)
                        }
                        if let skill = state.directChatActiveSkillIDs.first {
                            Text("/\(skill)").font(.caption.monospaced()).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 2)
                    sendControls
                }
                .buttonStyle(.borderless)
                .menuStyle(.borderlessButton)
                .tint(OBColor.control)
                .font(.callout)
            }
            .padding(12)
            .obFloatingSurface(radius: 24)
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.tint.opacity(isComposerFocused ? 0.48 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .animation(reduced ? nil : OBMotion.hover, value: isComposerFocused)
            .animation(reduced ? nil : OBMotion.panel, value: pendingAttachments.count)
        }
        .onChange(of: draftText) {
            highlighted = 0
            dismissedQuery = nil
        }
        .animation(reduced ? nil : OBMotion.panel, value: suggestions.isEmpty)
    }

    private var attachmentMenu: some View {
        Menu {
            Section("Images") {
                Button("Attach Images…", systemImage: "photo.on.rectangle") { pickImageFiles() }
                Button("Paste Image", systemImage: "doc.on.clipboard") { pasteImageFromClipboard() }
            }
            Section("Tools") {
                Button("Browse Commands", systemImage: "slash.circle") {
                    if draftText.isEmpty { draftText = "/" }
                    dismissedQuery = nil
                    isComposerFocused = true
                }
                .disabled(!draftText.isEmpty && slashCommandSuggestions.isEmpty)
            }
        } label: {
            Label("Attachments and commands", systemImage: "plus")
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .frame(width: 26, height: 26)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Attach images or browse commands")
    }

    private var modelMenu: some View {
        Menu {
            Section("Main chat") {
                Picker("Provider", selection: Binding(
                    get: { state.chatGPT.enabled },
                    set: { useChatGPT in
                        if useChatGPT && state.chatGPT.account == nil { openModels(.chatGPT) }
                        else { state.chatGPT.enabled = useChatGPT }
                    }
                )) {
                    Text(state.config.ai.primaryModel.isEmpty ? "Primary provider" : state.config.ai.primaryModel).tag(false)
                    Text(state.chatGPT.account == nil && !state.chatGPT.enabled ? "Connect ChatGPT…" : "ChatGPT").tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(working)
                if let window = state.chatGPT.account?.windows.first {
                    Text("Codex · \(window.usedPercent)% used")
                }
            }
            Divider()
            Button("Models & Calls…", systemImage: "gearshape") { openModels(.provider) }
        } label: {
            Label(model.isEmpty ? "Choose Model" : shortModelName(model), systemImage: "cpu")
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 200)
        }
        .accessibilityLabel("Chat model")
        .accessibilityValue(model)
        .help(model.isEmpty ? "Choose a model" : model)
    }

    private var reasoningMenu: some View {
        Menu {
            Section("Reasoning effort") {
                Picker("Effort", selection: Binding(
                    get: { state.config.ai.reasoning.level },
                    set: { state.config.ai.reasoning.level = $0; state.savePreference(\.ai.reasoning) }
                )) {
                    ForEach(ModelReasoningLevel.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Switch to automatic") {
                ForEach(ReasoningOptimizationGoal.allCases) { goal in
                    Button {
                        state.config.ai.reasoning.optimizationGoal = goal
                        state.config.ai.reasoning.level = .auto
                        state.savePreference(\.ai.reasoning)
                    } label: {
                        if state.config.ai.reasoning.level == .auto && state.config.ai.reasoning.optimizationGoal == goal {
                            Label(goal.displayName, systemImage: "checkmark")
                        } else {
                            Text(goal.displayName)
                        }
                    }
                }
            }
            if let last = state.lastReasoningResolution {
                Section("Last turn") { Text(last.compactSummary) }
            }
            Divider()
            Button("Decision Settings…", systemImage: "gearshape") { openModels(.decisions) }
        } label: {
            Label(state.config.ai.reasoning.compactLabel, systemImage: "brain")
        }
        .accessibilityLabel("Reasoning effort")
        .accessibilityValue(state.config.ai.reasoning.compactLabel)
        .help(state.lastReasoningResolution?.reason ?? state.config.ai.reasoning.level.subtitle)
    }

    private var sendControls: some View {
        HStack(spacing: 8) {
            if working {
                Button("Stop", systemImage: "stop.fill") {
                    if let run { state.cancelSubagent(id: run.id) }
                    else { state.stopDirectChatResponse() }
                }
                .buttonStyle(.bordered)
                .help("Stop response")
            }
            if !working && !ready {
                Button("Dictate", systemImage: "mic.fill") {
                    isComposerFocused = true
                    DispatchQueue.main.async {
                        if !NSApp.sendAction(NSSelectorFromString("startDictation:"), to: nil, from: nil) {
                            state.statusBanner = "Use your Mac’s Dictation shortcut or enable Dictation in Keyboard settings."
                        }
                    }
                }
                .buttonStyle(.bordered)
                .help("Start macOS Dictation")
            } else if ready && (agent == nil || !working) {
                Button(working ? "Queue Follow-Up" : "Send Message", systemImage: working ? "text.append" : "arrow.up") {
                    submitDraft()
                }
                .buttonStyle(.borderedProminent)
                .help(working ? "Queue follow-up" : "Send message (Return)")
            }
        }
        .buttonBorderShape(.circle)
        .labelStyle(.iconOnly)
        .controlSize(.large)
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
                        Button("Remove attachment", systemImage: "xmark.circle.fill") {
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
        guard agent == nil, draftText.hasPrefix("/"), !draftText.contains(where: \.isWhitespace) else { return [] }
        return state.chatCommands(matching: draftText)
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
                Image(systemName: "photo").foregroundStyle(.secondary)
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
