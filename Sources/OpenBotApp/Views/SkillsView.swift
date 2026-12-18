import AppKit
import OpenBotCore
import SwiftUI
import UniformTypeIdentifiers

struct SkillsView: View {
    @AppStorage("disableAppleMusic") private var disableAppleMusic = false
    @Environment(AppState.self) private var state
    @Environment(\.appearanceCanvas) private var canvas
    @OBReducedMotion private var reduced

    private enum Mode: String, CaseIterable {
        case installed = "Installed"
        case catalog = "Catalog"
        case commands = "Commands"
        case learning = "Learning"

        var icon: OBIcon {
            switch self {
            case .installed: .checked
            case .catalog: .dashboard
            case .commands: .terminal
            case .learning: .checked
            }
        }
    }

    private enum Confirmation {
        case delete(AgentSkill)
        case reinstall(SkillPreset)

        var title: String {
            switch self {
            case .delete(let skill): "Delete “\(skill.name)”?"
            case .reinstall(let preset): "Reinstall “\(preset.name)”?"
            }
        }
    }

    @State private var mode = Mode.installed
    @State private var search = ""
    @State private var find = WorkspaceFind()
    @State private var highlighted: String?
    @State private var draft: SkillDraft?
    @State private var importing = false
    @State private var confirmation: Confirmation?

    private var newSkill: WorkspaceNewItem {
        WorkspaceNewItem(title: "New Skill…", symbol: "plus") { draft = SkillDraft() }
    }

    private var subtitle: String {
        guard state.config.skillsPlugin.enabled else { return "Skills paused" }
        return "\(state.skills.filter(\.isEnabled).count) of \(state.skills.count) active"
    }

    private func matches(_ fields: [String]) -> Bool {
        let query = find.query(search)
        return query.text.isEmpty || fields.contains(where: query.matches)
    }

    private var searchPrompt: String {
        switch mode {
        case .installed: "Search skills"
        case .catalog: "Search the catalog"
        case .commands: "Find a command or alias"
        case .learning: "Search methods and sources"
        }
    }

    private var matchingSkills: [AgentSkill] {
        state.skills.filter { matches([$0.name, "/" + $0.id, $0.description, $0.instructions] + $0.tags + $0.triggers) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let message = state.skillsStatusMessage, !message.isEmpty {
                OBInlineNotice(message: message, tone: .info) { state.skillsStatusMessage = nil }
                    .padding(.horizontal, 18).padding(.vertical, 10)
            }
            switch mode {
            case .installed: installed
            case .catalog: catalog
            case .commands: commands
            case .learning: LearningView(search: search)
            }
        }
        .background(canvas)
        .navigationSubtitle(subtitle)
        .focusedSceneValue(\.workspaceNewItem, draft == nil && !importing ? newSkill : nil)
        .animation(reduced ? nil : OBMotion.panel, value: mode)
        .onChange(of: mode) { search = "" }
        .onChange(of: find.query(search)) { highlighted = nil }
        .task { await state.refreshSkillsForDisplay() }
        .onChange(of: state.config.skillsPlugin.enabled) { state.savePreference(\.skillsPlugin) }
        .onChange(of: state.config.skillsPlugin.allowAgentSelfCreateSkills) { state.savePreference(\.skillsPlugin) }
        .onChange(of: state.config.skillsPlugin.autoReflectSkillsEnabled) { state.savePreference(\.skillsPlugin) }
        .workspaceSearch(searchPrompt, text: $search, find: find, title: "Skills", subtitle: subtitle) {
            OBSegmentedControl(label: "Skills view", options: Mode.allCases.map {
                OBSegmentedOption(value: $0, title: $0.rawValue, icon: $0.icon)
            }, selection: $mode)
        } actions: {
            HStack(spacing: 0) {
                Button(newSkill.title, systemImage: newSkill.symbol, action: newSkill.perform)
                    .help("Create skill (⌘N)")
                Button("Import Skill", systemImage: "square.and.arrow.down") { importing = true }
                    .help("Import from a URL, file or text")
                actions
            }
            .workspaceActions()
        }
        .sheet(item: $draft) { item in SkillEditor(initial: item, onSaved: showInstalled) }
        .sheet(isPresented: $importing) { SkillImport { mode = .learning } }
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { action in
            switch action {
            case .delete(let skill):
                Button("Delete Skill", role: .destructive) { state.deleteSkill(id: skill.id) }
            case .reinstall(let preset):
                Button("Reinstall", role: .destructive) { install(preset) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            switch action {
            case .delete: Text("This removes the local skill and its slash command.")
            case .reinstall: Text("This replaces the installed skill, including any local edits.")
            }
        }
    }

    private var actions: some View {
        @Bindable var bindable = state
        return OBActionMenu("Skill Actions", systemImage: "ellipsis.circle") {
            Toggle("Enable Skills", isOn: $bindable.config.skillsPlugin.enabled)
            Toggle("Apple Music Control", isOn: Binding(
                get: { !disableAppleMusic && SkillActionPolicy.enabled(AppleMusic.skillID, settings: state.config.skillsPlugin) },
                set: { enabled in
                    disableAppleMusic = !enabled
                    state.setSkillEnabled(AppleMusic.skillID, enabled: enabled)
                }
            ))
            Toggle("Allow Learning and Discovery", isOn: $bindable.config.skillsPlugin.allowAgentSelfCreateSkills)
            Divider()
            Button("Reload Skills", systemImage: "arrow.clockwise") { state.reloadSkills() }
            Button("Show Skills Folder", systemImage: "folder") {
                let path = (state.config.skillsPlugin.skillsDirectoryPath as NSString).expandingTildeInPath
                do {
                    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                } catch { state.skillsStatusMessage = error.localizedDescription }
            }
        }
        .help("Skill actions")
    }

    @ViewBuilder private var installed: some View {
        if state.skills.isEmpty {
            ContentUnavailableView {
                Label("No Skills Installed", obIcon: "wand.and.stars")
            } description: {
                Text("Choose a starter skill, write your own or import a declaration. Enabled skills are available as Telegram commands.")
            } actions: {
                HStack {
                    Button("Open Catalog") { mode = .catalog }.buttonStyle(.borderedProminent)
                    Button("Create Skill") { draft = SkillDraft() }
                    Button("Import…") { importing = true }
                }
            }
        } else {
            let skills = matchingSkills
            let visible = skills.first { $0.id == state.selectedSkillID } ?? skills.first
            HSplitView {
                sidebar(skills, selection: visible?.id).frame(minWidth: 202, idealWidth: 250, maxWidth: 318)
                inspector(visible).frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func sidebar(_ skills: [AgentSkill], selection: String?) -> some View {
        return VStack(spacing: 0) {
            List(skills, selection: Binding(
                get: { selection },
                set: { if let id = $0 { state.selectedSkillID = id } }
            )) { skill in
                HStack(spacing: 9) {
                    OBImage(name: skill.isEnabled ? "checkmark.circle.fill" : "pause.circle")
                        .foregroundStyle(skill.isEnabled ? OBColor.positive : .secondary)
                        .accessibilityLabel(skill.isEnabled ? "Enabled" : "Disabled")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(skill.name).font(.body.weight(.medium))
                        Text("/\(skill.id)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if skill.alwaysActive && skill.isEnabled {
                        OBImage(name: "pin.fill").foregroundStyle(.secondary)
                            .help("Always in the system prompt").accessibilityLabel("Always active")
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .contextMenu {
                    Button(skill.isEnabled ? "Disable Skill" : "Enable Skill") {
                        state.setSkillEnabled(skill.id, enabled: !skill.isEnabled)
                    }
                    Button("Edit Skill…", obIcon: "pencil") { draft = SkillDraft(skill) }
                    skillActions(skill)
                }
                .tag(skill.id)
            }
            .listStyle(.sidebar)
            .searchResults(skills.map(\.id), current: selection) { state.selectedSkillID = $0 }
            .scrollContentBackground(.hidden)
            .overlay { if skills.isEmpty { ContentUnavailableView.search(text: search) } }
        }
    }

    @ViewBuilder private func skillActions(_ skill: AgentSkill) -> some View {
        Button("Show SKILL.md in Finder", obIcon: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.skillFilePath)])
        }
        Divider()
        Button("Delete Skill…", obIcon: "trash", role: .destructive) { confirmation = .delete(skill) }
    }

    @ViewBuilder private func inspector(_ selection: AgentSkill?) -> some View {
        if let skill = selection {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Toggle("Enabled", isOn: Binding(
                            get: { skill.isEnabled }, set: { state.setSkillEnabled(skill.id, enabled: $0) }
                        )).toggleStyle(.switch).controlSize(.small)
                        Spacer()
                        Button("Edit", obIcon: "pencil") { draft = SkillDraft(skill) }
                        OBActionMenu("Skill Options", obIcon: "ellipsis.circle") { skillActions(skill) }
                            .labelStyle(.iconOnly).help("Skill options")
                            .accessibilityLabel("Options for \(skill.name)")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(skill.name).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text("/\(skill.id)  ·  \(skill.source.displayName)  ·  v\(skill.version)")
                            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text(skill.description).foregroundStyle(.secondary).textSelection(.enabled)
                    if !skill.triggers.isEmpty {
                        Label(skill.triggers.joined(separator: ", "), obIcon: "bolt")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Divider()
                    WorkspaceReader(source: skill.instructions, title: skill.name)
                }
                .frame(maxWidth: 680, alignment: .leading).padding(26)
            }
            .id(skill.id)
        } else {
            ContentUnavailableView {
                Label { Text("Select a Skill") } icon: { OBImage(name: "wand.and.stars", size: 44) }
            } description: {
                Text("Choose a skill to read or edit its instructions.")
            }
        }
    }

    private var catalog: some View {
        let installed = Set(state.skills.map(\.id))
        let results = state.skillPresetsCatalog.filter { skill in
            matches([skill.name, "/" + skill.id, skill.category, skill.description] + skill.tags + skill.triggers)
        }
        return OBPageContainer {
            OBPageHeader(title: "Starter Skills", subtitle: "Install a local SKILL.md in \(state.config.skillsPlugin.skillsDirectoryPath).")
            if results.isEmpty { ContentUnavailableView.search(text: search) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 264), spacing: 14)], spacing: 14) {
                ForEach(results) { preset in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            OBIconBadge(systemImage: preset.iconName, size: 34, iconSize: 16)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.name).font(.headline)
                                Text(preset.category).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        Text(preset.description).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if !preset.tags.isEmpty {
                            Text(preset.tags.prefix(3).map { "#" + $0 }.joined(separator: "  "))
                                .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("/\(preset.id)").font(.callout.monospaced()).textSelection(.enabled).lineLimit(1)
                            Spacer()
                            if installed.contains(preset.id) {
                                Button("Reinstall…") { confirmation = .reinstall(preset) }
                            } else {
                                Button("Install") { install(preset) }.buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .obGroupSurface()
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(highlighted == preset.id ? Color.accentColor : .clear))
                    .id(preset.id)
                }
            }
        }
        .searchResults(results.map(\.id), current: highlighted) { highlighted = $0 }
    }

    private func install(_ preset: SkillPreset) {
        if state.installSkillPreset(preset.id) { showInstalled() }
    }

    private func showInstalled() {
        mode = .installed
        search = ""
    }

    private var commands: some View {
        let results = state.chatCommands(matching: "").filter {
            matches([$0.id, $0.usage, $0.summary, $0.category] + $0.aliases)
        }
        let grouped = Dictionary(grouping: results, by: \.category)
        let categories = results.map(\.category).reduce(into: [String]()) { ordered, name in
            if !ordered.contains(name) { ordered.append(name) }
        }
        return OBPageContainer {
            OBPageHeader(title: "Chat Commands", subtitle: state.config.skillsPlugin.enabled
                ? "Search by name or description. Type / in the Chief chat to browse commands and active skills."
                : "Skills are paused. Only built-in commands are available.")
            if results.isEmpty { ContentUnavailableView.search(text: search) }
            ForEach(categories, id: \.self) { name in
                OBSection(name) {
                    ForEach(Array((grouped[name] ?? []).enumerated()), id: \.element.id) { index, command in
                        if index > 0 { OBDivider() }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(command.usage).font(.body.monospaced().weight(.medium))
                            Text(command.summary)
                            if !command.aliases.isEmpty {
                                Text("Aliases: \(command.aliases.joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(highlighted == command.id ? Color.accentColor.opacity(0.16) : .clear)
                        .id(command.id)
                    }
                }
            }
        }
        .searchResults(categories.flatMap { grouped[$0, default: []].map(\.id) }, current: highlighted) { highlighted = $0 }
    }
}

private struct SkillDraft: Identifiable, Equatable {
    let id = UUID()
    let source: AgentSkill?
    var name: String
    var slug: String
    var summary: String
    var triggers: String
    var tags: String
    var instructions: String
    var alwaysActive: Bool

    init(_ skill: AgentSkill? = nil) {
        source = skill
        name = skill?.name ?? ""
        slug = skill?.id ?? ""
        summary = skill?.description ?? ""
        triggers = skill?.triggers.joined(separator: ", ") ?? ""
        tags = skill?.tags.joined(separator: ", ") ?? ""
        instructions = skill?.instructions ?? "# New Skill\n\n1. First step\n2. Second step\n"
        alwaysActive = skill?.alwaysActive ?? false
    }

    @MainActor func save(to state: AppState) -> Bool {
        func items(_ text: String) -> [String] {
            text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if var skill = source {
            skill.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            skill.description = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            skill.triggers = items(triggers)
            skill.tags = items(tags)
            skill.alwaysActive = alwaysActive
            skill.instructions = instructions
            return state.saveEditedSkill(skill)
        }
        return state.createSkill(slug: slug.isEmpty ? nil : slug, name: name, description: summary,
                                 instructions: instructions, triggers: items(triggers), tags: items(tags),
                                 alwaysActive: alwaysActive)
    }
}

private struct SkillEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SkillDraft
    @State private var error: String?
    @FocusState private var nameFocused: Bool
    let initial: SkillDraft
    let onSaved: () -> Void

    init(initial: SkillDraft, onSaved: @escaping () -> Void) {
        self.initial = initial
        self.onSaved = onSaved
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(initial.source == nil ? "New Skill" : "Edit Skill")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader).padding(.top, 20)
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("Morning Briefing")).focused($nameFocused)
                    if let skill = initial.source {
                        LabeledContent("Telegram command", value: "/\(skill.id) [prompt] or /use \(skill.id)")
                            .textSelection(.enabled)
                    } else {
                        TextField("Command ID", text: $draft.slug, prompt: Text("Optional, e.g. daily-briefing"))
                    }
                    TextField("Description", text: $draft.summary, prompt: Text("When to apply this skill"), axis: .vertical)
                }
                Section {
                    TextField("Triggers", text: $draft.triggers, prompt: Text("briefing, summary"), axis: .vertical)
                    TextField("Tags", text: $draft.tags, prompt: Text("productivity, daily"), axis: .vertical)
                    Toggle("Always include in system prompt", isOn: $draft.alwaysActive)
                } footer: {
                    Text("Separate triggers and tags with commas.")
                }
                Section("Markdown instructions") {
                    TextEditor(text: $draft.instructions).font(.body.monospaced())
                        .scrollContentBackground(.hidden).frame(minHeight: 168)
                        .accessibilityLabel("Skill instructions")
                }
            }
            .formStyle(.grouped)
            if let error {
                Label(error, obIcon: "exclamationmark.triangle")
                    .foregroundStyle(OBColor.critical).textSelection(.enabled).padding([.horizontal, .bottom])
            }
            HStack {
                Spacer()
                OBDraftCancelButton()
                Button(initial.source == nil ? "Create Skill" : "Save Changes") {
                    if draft.save(to: state) {
                        onSaved()
                        dismiss()
                    } else {
                        error = state.skillsStatusMessage
                        if let error { AccessibilityNotification.Announcement(error).post() }
                    }
                }
                .disabled(draft == initial || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(minWidth: 510, idealWidth: 560, minHeight: 490, idealHeight: 590)
        .obDraftEditor(hasChanges: draft != initial)
        .onAppear { nameFocused = true }
    }
}

private struct SkillImport: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @OBReducedMotion private var reduced
    @State private var source = Source.file
    @State private var url = ""
    @State private var markdown = ""
    @State private var selection: URL?
    @State private var choosingFile = false
    @State private var error: String?
    let onInstalled: () -> Void

    private enum Source: String, CaseIterable {
        case file = "File"
        case url = "Pinned URL"
        case text = "Paste Text"
    }

    private var canImport: Bool {
        switch source {
        case .file: selection != nil
        case .url: !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .text: !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var hasChanges: Bool {
        !url.isEmpty || !markdown.isEmpty
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Import Skill").font(.title2.bold())
            OBSegmentedControl(label: "Import source", options: Source.allCases.map {
                OBSegmentedOption(value: $0, title: $0.rawValue)
            }, selection: $source)
            Group {
                switch source {
                case .file:
                    ContentUnavailableView {
                        Label(selection?.lastPathComponent ?? "Declaration file", obIcon: "folder")
                    } description: {
                        Text(selection?.path ?? "Choose a plain text .recipe file containing one operation.")
                            .textSelection(.enabled)
                    } actions: {
                        Button("Choose…") { choosingFile = true }
                    }
                    .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.text, .data]) { result in
                        do { selection = try result.get() } catch { self.error = error.localizedDescription }
                    }
                case .url:
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Public GitHub declaration at a fixed commit", obIcon: "link").font(.headline)
                        TextField("Skill URL", text: $url, prompt: Text("https://raw.githubusercontent.com/user/repo/sha/list.recipe"))
                            .textFieldStyle(.roundedBorder)
                    }
                case .text:
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Declaration").font(.headline)
                        TextEditor(text: $markdown).font(.body.monospaced())
                            .accessibilityLabel("Declaration")
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 198)
            .animation(reduced ? nil : OBMotion.panel, value: source)
            .onChange(of: source) { error = nil }
            Text("Use sort, unique, reverse, checklist, numbered or deduplicate. Combine steps like unique|checklist. Review candidates in Learning. Scripts and instructions are blocked.")
                .font(.callout).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if state.isInstallingSkill { ProgressView("Installing…").controlSize(.small) }
                Spacer()
                OBDraftCancelButton()
                Button("Add Candidate", action: install).disabled(!canImport).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 524)
        .disabled(state.isInstallingSkill)
        .obDraftEditor(hasChanges: hasChanges, busy: state.isInstallingSkill)
    }

    private func install() {
        error = nil
        switch source {
        case .url:
            Task { finish(await state.installSkillFromURLOrGit(url)) }
        case .file:
            guard let selection else { return }
            let scoped = selection.startAccessingSecurityScopedResource()
            defer { if scoped { selection.stopAccessingSecurityScopedResource() } }
            finish(state.installSkillFromLocalPath(selection.path))
        case .text:
            finish(state.installSkillFromRawMarkdown(markdown))
        }
    }

    private func finish(_ success: Bool) {
        if success {
            onInstalled()
            dismiss()
        } else {
            error = state.skillsStatusMessage
        }
    }
}
