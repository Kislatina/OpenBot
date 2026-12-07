import AppKit
import OpenBotCore
import SwiftUI

struct SkillsView: View {
    @Environment(AppState.self) private var state

    private enum ViewMode: String, CaseIterable {
        case installed = "Installed"
        case catalog = "Catalog"
        case commands = "Chat Commands"
    }

    @State private var mode: ViewMode = .installed
    @State private var searchText: String = ""

    // Sheets
    @State private var showCreateSheet: Bool = false
    @State private var showInstallSheet: Bool = false

    // Create Skill Form
    @State private var newName: String = ""
    @State private var newSlug: String = ""
    @State private var newDescription: String = ""
    @State private var newTriggers: String = ""
    @State private var newTags: String = ""
    @State private var newAlwaysActive: Bool = false
    @State private var newInstructions: String = "# New Skill\n\n1. First step\n2. Second step\n"

    // Install Skill Form
    @State private var installURLInput: String = ""
    @State private var installRawMarkdown: String = ""
    @State private var installRawSlug: String = ""

    // Editor state for selected skill
    @State private var draftName: String = ""
    @State private var draftDescription: String = ""
    @State private var draftTriggers: String = ""
    @State private var draftTags: String = ""
    @State private var draftInstructions: String = ""
    @State private var draftAlwaysActive: Bool = false
    @State private var isDirty: Bool = false

    private var filteredSkills: [AgentSkill] {
        guard !searchText.isEmpty else { return state.skills }
        let q = searchText.lowercased()
        return state.skills.filter {
            $0.name.lowercased().contains(q)
            || $0.id.lowercased().contains(q)
            || $0.description.lowercased().contains(q)
            || $0.tags.contains(where: { $0.lowercased().contains(q) })
            || $0.triggers.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var selectedSkill: AgentSkill? {
        state.skills.first(where: { $0.id == state.selectedSkillID })
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if let msg = state.skillsStatusMessage, !msg.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        state.skillsStatusMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(.background.secondary.opacity(0.6))
                Divider()
            }

            switch mode {
            case .installed:
                installedSkillsContent
            case .catalog:
                presetsCatalogContent
            case .commands:
                chatCommandsContent
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            createSkillSheet
        }
        .sheet(isPresented: $showInstallSheet) {
            installSkillSheet
        }
        .onChange(of: state.selectedSkillID) { _, _ in
            syncDraftFromSelected()
        }
        .onAppear {
            state.reloadSkills()
            syncDraftFromSelected()
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        @Bindable var bindable = state

        return HStack(spacing: 12) {
            Toggle("Skills System", isOn: $bindable.config.skillsPlugin.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .onChange(of: state.config.skillsPlugin.enabled) { _, _ in
                    state.saveConfig()
                }

            VStack(alignment: .leading, spacing: 2) {
                let activeCount = state.skills.filter(\.isEnabled).count
                Text("Agent Skills · \(activeCount) active of \(state.skills.count)")
                    .font(.subheadline.weight(.medium))
                Text(state.config.skillsPlugin.skillsDirectoryPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Picker("Mode", selection: $mode) {
                ForEach(ViewMode.allCases, id: \.self) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 310)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Label("Create", systemImage: "plus")
                    }
                    .buttonStyle(.glass)

                    Button {
                        showInstallSheet = true
                    } label: {
                        Label("Install", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.glassProminent)

                    Button {
                        state.reloadSkills()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.glass)
                    .help("Reload skills from disk")

                    Button {
                        let expanded = (state.config.skillsPlugin.skillsDirectoryPath as NSString).expandingTildeInPath
                        try? FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.glass)
                    .help("Open skills folder in Finder")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Installed Skills Split View

    @ViewBuilder
    private var installedSkillsContent: some View {
        if state.skills.isEmpty {
            ContentUnavailableView {
                Label("No Skills Installed Yet", systemImage: "wand.and.stars")
            } description: {
                Text("Install ready-made skills from the built-in catalog, import a SKILL.md via URL/Git, or create your own. Every skill immediately becomes a `/<id>` command in Telegram.")
            } actions: {
                HStack(spacing: 12) {
                    Button("Open Catalog") {
                        mode = .catalog
                    }
                    .buttonStyle(.glassProminent)

                    Button("Create Skill") {
                        showCreateSheet = true
                    }
                    .buttonStyle(.glass)

                    Button("Install from URL / File") {
                        showInstallSheet = true
                    }
                    .buttonStyle(.glass)
                }
            }
        } else {
            HSplitView {
                skillsSidebar
                    .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)

                skillInspector
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var skillsSidebar: some View {
        @Bindable var bindable = state

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search skills...", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(10)
            .background(.background.secondary)

            Divider()

            List(filteredSkills, selection: $bindable.selectedSkillID) { skill in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(skill.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(skill.isEnabled ? .primary : .secondary)
                                .lineLimit(1)

                            if skill.alwaysActive && skill.isEnabled {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .help("Always active in prompt")
                            }
                        }

                        Text("/\(skill.id)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Toggle("", isOn: Binding(
                        get: { skill.isEnabled },
                        set: { state.setSkillEnabled(skill.id, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                }
                .padding(.vertical, 4)
                .tag(skill.id)
            }
            .listStyle(.inset)

            Divider()

            Toggle(isOn: $bindable.config.skillsPlugin.allowAgentSelfCreateSkills) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent can create skills")
                        .font(.caption.weight(.medium))
                    Text("When requested in Telegram chat")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(12)
            .onChange(of: state.config.skillsPlugin.allowAgentSelfCreateSkills) { _, _ in
                state.saveConfig()
            }
        }
    }

    @ViewBuilder
    private var skillInspector: some View {
        if let skill = selectedSkill {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(skill.name)
                                    .font(.title3.weight(.semibold))
                                Text("/\(skill.id)")
                                    .font(.caption.monospaced())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.quaternary, in: Capsule())
                            }
                            Text("Source: \(skill.source.displayName) · v\(skill.version) · \(skill.skillFilePath)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.skillFilePath)])
                            } label: {
                                Label("SKILL.md", systemImage: "doc.text")
                            }
                            .buttonStyle(.glass)

                            Button(role: .destructive) {
                                state.deleteSkill(id: skill.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .buttonStyle(.glass)
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Name")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("Skill name", text: $draftName)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: draftName) { _, _ in isDirty = true }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Triggers (comma-separated)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("review, git diff, audit", text: $draftTriggers)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: draftTriggers) { _, _ in isDirty = true }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Description (when the agent should apply this skill)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("Short description...", text: $draftDescription)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: draftDescription) { _, _ in isDirty = true }
                        }

                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Tags (comma-separated)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("dev, productivity", text: $draftTags)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: draftTags) { _, _ in isDirty = true }
                            }

                            Toggle("Always active in prompt", isOn: $draftAlwaysActive)
                                .toggleStyle(.switch)
                                .padding(.top, 16)
                                .onChange(of: draftAlwaysActive) { _, _ in isDirty = true }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Instructions (Markdown)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextEditor(text: $draftInstructions)
                                .font(.system(.body, design: .monospaced))
                                .frame(minHeight: 260)
                                .padding(6)
                                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(.quaternary, lineWidth: 1)
                                )
                                .onChange(of: draftInstructions) { _, _ in isDirty = true }
                        }

                        HStack {
                            Text("Telegram invocation: `/\(skill.id) [prompt]` or `/use \(skill.id)`")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Spacer()

                            Button("Save Changes") {
                                var updated = skill
                                updated.name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                                updated.description = draftDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                                updated.triggers = splitCSV(draftTriggers)
                                updated.tags = splitCSV(draftTags)
                                updated.alwaysActive = draftAlwaysActive
                                updated.instructions = draftInstructions
                                state.saveEditedSkill(updated)
                                isDirty = false
                            }
                            .buttonStyle(.glassProminent)
                            .disabled(!isDirty)
                        }
                    }
                }
                .padding(24)
            }
        } else {
            ContentUnavailableView("Select a Skill", systemImage: "wand.and.stars", description: Text("Choose a skill from the list on the left to view and edit it."))
        }
    }

    // MARK: - Starter Presets Catalog

    private var presetsCatalogContent: some View {
        let installedIDs = Set(state.skills.map(\.id))

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("OpenBot Starter Skills Catalog")
                        .font(.title3.weight(.semibold))
                    Text("One-click local install to \(state.config.skillsPlugin.skillsDirectoryPath) in standard SKILL.md format. Any skill can be edited after installation.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                    ForEach(state.skillPresetsCatalog) { preset in
                        let isInstalled = installedIDs.contains(preset.id)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: preset.iconName)
                                    .font(.title2)
                                    .frame(width: 40, height: 40)
                                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.headline)
                                    HStack(spacing: 6) {
                                        Text("/\(preset.id)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                        Text("· \(preset.category)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()
                            }

                            Text(preset.description)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack {
                                ForEach(preset.tags.prefix(3), id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.quaternary.opacity(0.7), in: Capsule())
                                }

                                Spacer()

                                if isInstalled {
                                    Button("Reinstall") {
                                        state.installSkillPreset(preset.id)
                                        mode = .installed
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                } else {
                                    Button("Install") {
                                        state.installSkillPreset(preset.id)
                                        mode = .installed
                                    }
                                    .buttonStyle(.glassProminent)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(16)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: - Chat Commands Reference

    private var chatCommandsContent: some View {
        let grouped = Dictionary(grouping: state.chatCommandsCatalog, by: \.category)
        let categories = ["Conversation", "Skills", "Memory", "System"]

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Telegram Chat Slash Commands")
                        .font(.title3.weight(.semibold))
                    Text("Execute instantly in chat with the agent without extra LLM calls. Every enabled skill is also available as its own `/<skill-id>` command.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                ForEach(categories, id: \.self) { category in
                    if let items = grouped[category], !items.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(category)
                                .font(.headline)

                            VStack(spacing: 8) {
                                ForEach(items) { cmd in
                                    HStack(alignment: .top, spacing: 14) {
                                        Text(cmd.usage)
                                            .font(.callout.monospaced().weight(.medium))
                                            .frame(width: 280, alignment: .leading)
                                            .textSelection(.enabled)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(cmd.summary)
                                                .font(.callout)
                                            if !cmd.aliases.isEmpty {
                                                Text("Aliases: \(cmd.aliases.joined(separator: ", "))")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(12)
                                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                    }
                }

                let enabledSkills = state.skills.filter(\.isEnabled)
                if !enabledSkills.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Your Skill Commands")
                            .font(.headline)

                        VStack(spacing: 8) {
                            ForEach(enabledSkills) { skill in
                                HStack(alignment: .top, spacing: 14) {
                                    Text("/\(skill.id) [prompt]")
                                        .font(.callout.monospaced().weight(.medium))
                                        .frame(width: 280, alignment: .leading)
                                        .textSelection(.enabled)
                                    Text("\(skill.name) — \(skill.description)")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(12)
                                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: - Create Skill Sheet

    private var createSkillSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create New Skill")
                .font(.title3.weight(.semibold))

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name")
                        .font(.caption.weight(.medium))
                    TextField("e.g., Morning Briefing", text: $newName)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ID / Command (optional)")
                        .font(.caption.weight(.medium))
                    TextField("daily-briefing", text: $newSlug)
                        .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Description (when to apply)")
                    .font(.caption.weight(.medium))
                TextField("Briefly describe what this skill does...", text: $newDescription)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Triggers (comma-separated)")
                        .font(.caption.weight(.medium))
                    TextField("briefing, summary", text: $newTriggers)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Tags (comma-separated)")
                        .font(.caption.weight(.medium))
                    TextField("productivity, daily", text: $newTags)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Toggle("Always active in system prompt", isOn: $newAlwaysActive)

            VStack(alignment: .leading, spacing: 4) {
                Text("Instructions (Markdown)")
                    .font(.caption.weight(.medium))
                TextEditor(text: $newInstructions)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 180)
                    .padding(6)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    showCreateSheet = false
                }
                .buttonStyle(.glass)

                Button("Create Skill") {
                    state.createSkill(
                        slug: newSlug.isEmpty ? nil : newSlug,
                        name: newName,
                        description: newDescription,
                        instructions: newInstructions,
                        triggers: splitCSV(newTriggers),
                        tags: splitCSV(newTags),
                        alwaysActive: newAlwaysActive
                    )
                    newName = ""
                    newSlug = ""
                    newDescription = ""
                    newTriggers = ""
                    newTags = ""
                    newAlwaysActive = false
                    newInstructions = "# New Skill\n\n1. First step\n2. Second step\n"
                    showCreateSheet = false
                    mode = .installed
                }
                .buttonStyle(.glassProminent)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 580)
    }

    // MARK: - Install Skill Sheet

    private var installSkillSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Install Skill")
                .font(.title3.weight(.semibold))

            // 1. URL / Git
            VStack(alignment: .leading, spacing: 8) {
                Text("From URL (SKILL.md, GitHub blob) or Git repository")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 10) {
                    TextField("https://github.com/user/repo or .../SKILL.md", text: $installURLInput)
                        .textFieldStyle(.roundedBorder)

                    Button(state.isInstallingSkill ? "Downloading..." : "Install") {
                        let urlText = installURLInput
                        Task {
                            await state.installSkillFromURLOrGit(urlText)
                            installURLInput = ""
                            showInstallSheet = false
                            mode = .installed
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(installURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.isInstallingSkill)
                }
            }

            Divider()

            // 2. Local file or folder
            VStack(alignment: .leading, spacing: 8) {
                Text("From local folder or SKILL.md file")
                    .font(.subheadline.weight(.medium))
                HStack {
                    Text("Supports importing from ~/.agents/skills, ~/.claude/skills, or any folder containing SKILL.md.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose in Finder...") {
                        pickLocalSkill()
                    }
                    .buttonStyle(.glass)
                }
            }

            Divider()

            // 3. Paste raw SKILL.md
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Paste raw SKILL.md")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    TextField("slug (optional)", text: $installRawSlug)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                }

                TextEditor(text: $installRawMarkdown)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 150)
                    .padding(6)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    Spacer()
                    Button("Cancel") {
                        showInstallSheet = false
                    }
                    .buttonStyle(.glass)

                    Button("Install from Text") {
                        state.installSkillFromRawMarkdown(
                            installRawMarkdown,
                            preferredSlug: installRawSlug.isEmpty ? nil : installRawSlug
                        )
                        installRawMarkdown = ""
                        installRawSlug = ""
                        showInstallSheet = false
                        mode = .installed
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(installRawMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(24)
        .frame(width: 600)
    }

    // MARK: - Helpers

    private func syncDraftFromSelected() {
        guard let skill = selectedSkill else {
            draftName = ""
            draftDescription = ""
            draftTriggers = ""
            draftTags = ""
            draftInstructions = ""
            draftAlwaysActive = false
            isDirty = false
            return
        }
        draftName = skill.name
        draftDescription = skill.description
        draftTriggers = skill.triggers.joined(separator: ", ")
        draftTags = skill.tags.joined(separator: ", ")
        draftInstructions = skill.instructions
        draftAlwaysActive = skill.alwaysActive
        isDirty = false
    }

    private func splitCSV(_ text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func pickLocalSkill() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Install"
        panel.message = "Choose a SKILL.md file or a folder containing skills"
        if panel.runModal() == .OK, let url = panel.url {
            state.installSkillFromLocalPath(url.path)
            showInstallSheet = false
            mode = .installed
        }
    }
}
