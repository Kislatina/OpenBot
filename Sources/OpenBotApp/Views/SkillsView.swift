import AppKit
import OpenBotCore
import SwiftUI

struct SkillsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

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

    private let catalogColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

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
            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)

            if let msg = state.skillsStatusMessage, !msg.isEmpty {
                OBInlineNotice(message: msg, tone: .info) {
                    state.skillsStatusMessage = nil
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(OBColor.canvas(scheme))

                Rectangle()
                    .fill(OBColor.divider(scheme))
                    .frame(height: 1)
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
        .background(OBColor.canvas(scheme))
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
                .accessibilityLabel("Enable Skills System")
                .onChange(of: state.config.skillsPlugin.enabled) { _, _ in
                    state.saveConfig()
                }

            VStack(alignment: .leading, spacing: 2) {
                let activeCount = state.skills.filter(\.isEnabled).count
                Text("Agent Skills · \(activeCount) active of \(state.skills.count)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Text(state.config.skillsPlugin.skillsDirectoryPath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            Picker("Mode", selection: $mode) {
                ForEach(ViewMode.allCases, id: \.self) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)

            HStack(spacing: 6) {
                Button {
                    showCreateSheet = true
                } label: {
                    Label("Create", systemImage: "plus")
                }
                .buttonStyle(.obSecondary(compact: true))

                Button {
                    showInstallSheet = true
                } label: {
                    Label("Install", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.obPrimary(compact: true))

                Button {
                    state.reloadSkills()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.obSecondary(compact: true))
                .help("Reload skills from disk")
                .accessibilityLabel("Reload skills from disk")

                Button {
                    let expanded = (state.config.skillsPlugin.skillsDirectoryPath as NSString).expandingTildeInPath
                    try? FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.obSecondary(compact: true))
                .help("Open skills folder in Finder")
                .accessibilityLabel("Open skills folder in Finder")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(OBColor.surface(scheme))
    }

    // MARK: - Installed Skills Split View

    @ViewBuilder
    private var installedSkillsContent: some View {
        if state.skills.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("No Skills Installed Yet")
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.2)

                Text("Install starter skills from the catalog, import a SKILL.md via URL or Git, or author your own. Every enabled skill becomes a /<id> command in Telegram.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)

                HStack(spacing: 8) {
                    Button("Open Catalog") {
                        mode = .catalog
                    }
                    .buttonStyle(.obPrimary)

                    Button("Create Skill") {
                        showCreateSheet = true
                    }
                    .buttonStyle(.obSecondary)

                    Button("Install from URL / File") {
                        showInstallSheet = true
                    }
                    .buttonStyle(.obSecondary)
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
        } else {
            HSplitView {
                skillsSidebar
                    .frame(minWidth: 248, idealWidth: 276, maxWidth: 330)

                skillInspector
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var skillsSidebar: some View {
        @Bindable var bindable = state

        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Search skills...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.divider(scheme))
                .frame(height: 1)

            List(filteredSkills, selection: $bindable.selectedSkillID) { skill in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(skill.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(skill.isEnabled ? .primary : .secondary)
                                .lineLimit(1)

                            if skill.alwaysActive && skill.isEnabled {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(OBColor.warning)
                                    .help("Always active in system prompt")
                            }
                        }

                        Text("/\(skill.id)")
                            .font(.system(size: 11.5, design: .monospaced))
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
                    .accessibilityLabel("Enable \(skill.name)")
                }
                .padding(.vertical, 3)
                .tag(skill.id)
            }
            .listStyle(.inset)

            Rectangle()
                .fill(OBColor.divider(scheme))
                .frame(height: 1)

            Toggle(isOn: $bindable.config.skillsPlugin.allowAgentSelfCreateSkills) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent can create skills")
                        .font(.system(size: 12, weight: .medium))
                    Text("When requested in Telegram chat")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(12)
            .background(OBColor.surface(scheme))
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
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(skill.name)
                                    .font(.system(size: 19, weight: .semibold))
                                    .tracking(-0.25)

                                OBTag(text: "/\(skill.id)", monospaced: true)
                            }

                            Text("Source: \(skill.source.displayName) · v\(skill.version) · \(skill.skillFilePath)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        HStack(spacing: 6) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.skillFilePath)])
                            } label: {
                                Label("SKILL.md", systemImage: "doc.text")
                            }
                            .buttonStyle(.obSecondary(compact: true))

                            Button(role: .destructive) {
                                state.deleteSkill(id: skill.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .buttonStyle(.obDestructive(compact: true))
                        }
                    }

                    OBSection("Skill Definition") {
                        HStack(alignment: .top, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Name")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField("Skill name", text: $draftName)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: draftName) { _, _ in isDirty = true }
                            }
                            .frame(maxWidth: .infinity)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Triggers (comma-separated)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField("review, git diff, audit", text: $draftTriggers)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: draftTriggers) { _, _ in isDirty = true }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        OBDivider()

                        OBFieldGroup(label: "Description (when the agent should apply this skill)") {
                            TextField("Short description...", text: $draftDescription)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: draftDescription) { _, _ in isDirty = true }
                        }

                        OBDivider()

                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Tags (comma-separated)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField("dev, productivity", text: $draftTags)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: draftTags) { _, _ in isDirty = true }
                            }
                            .frame(maxWidth: .infinity)

                            Toggle("Always active in prompt", isOn: $draftAlwaysActive)
                                .toggleStyle(.switch)
                                .padding(.top, 18)
                                .onChange(of: draftAlwaysActive) { _, _ in isDirty = true }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        OBDivider()

                        OBFieldGroup(label: "Instructions (Markdown)") {
                            TextEditor(text: $draftInstructions)
                                .font(.system(size: 12.5, design: .monospaced))
                                .frame(minHeight: 260)
                                .padding(6)
                                .background(OBColor.canvas(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                        .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                                )
                                .onChange(of: draftInstructions) { _, _ in isDirty = true }
                        }

                        OBDivider()

                        HStack {
                            Text("Telegram invocation: /\(skill.id) [prompt] or /use \(skill.id)")
                                .font(.system(size: 11.5, design: .monospaced))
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
                            .buttonStyle(.obPrimary)
                            .disabled(!isDirty)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
                .padding(24)
            }
            .background(OBColor.canvas(scheme))
        } else {
            ContentUnavailableView(
                "Select a Skill",
                systemImage: "wand.and.stars",
                description: Text("Choose a skill from the sidebar to inspect or edit its SKILL.md.")
            )
            .background(OBColor.canvas(scheme))
        }
    }

    // MARK: - Starter Presets Catalog

    private var presetsCatalogContent: some View {
        let installedIDs = Set(state.skills.map(\.id))

        return OBPageContainer {
            OBPageHeader(
                title: "Starter Skills Catalog",
                subtitle: "One-click local install to \(state.config.skillsPlugin.skillsDirectoryPath) in standard SKILL.md format."
            )

            LazyVGrid(columns: catalogColumns, spacing: 12) {
                ForEach(state.skillPresetsCatalog) { preset in
                    let isInstalled = installedIDs.contains(preset.id)
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: preset.iconName)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 34, height: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                        .fill(OBColor.surfaceSubtle(scheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                        .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                                )
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                HStack(spacing: 5) {
                                    Text("/\(preset.id)")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text("· \(preset.category)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()
                        }

                        Text(preset.description)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 2)

                        HStack {
                            HStack(spacing: 5) {
                                ForEach(preset.tags.prefix(3), id: \.self) { tag in
                                    OBTag(text: "#\(tag)")
                                }
                            }

                            Spacer()

                            if isInstalled {
                                Button("Reinstall") {
                                    state.installSkillPreset(preset.id)
                                    mode = .installed
                                }
                                .buttonStyle(.obSecondary(compact: true))
                            } else {
                                Button("Install") {
                                    state.installSkillPreset(preset.id)
                                    mode = .installed
                                }
                                .buttonStyle(.obPrimary(compact: true))
                            }
                        }
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        }
    }

    // MARK: - Chat Commands Reference

    private var chatCommandsContent: some View {
        let grouped = Dictionary(grouping: state.chatCommandsCatalog, by: \.category)
        let categories = ["Conversation", "Skills", "Memory", "System"]
        let enabledSkills = state.skills.filter(\.isEnabled)

        return OBPageContainer {
            OBPageHeader(
                title: "Telegram Chat Slash Commands",
                subtitle: "Execute immediately in chat without extra LLM overhead. Every enabled skill also registers as /<skill-id>."
            )

            ForEach(categories, id: \.self) { category in
                if let items = grouped[category], !items.isEmpty {
                    OBSection(category) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, cmd in
                            if index > 0 { OBDivider() }
                            HStack(alignment: .top, spacing: 16) {
                                Text(cmd.usage)
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .frame(width: 260, alignment: .leading)
                                    .textSelection(.enabled)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cmd.summary)
                                        .font(.system(size: 12.5))
                                    if !cmd.aliases.isEmpty {
                                        Text("Aliases: \(cmd.aliases.joined(separator: ", "))")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                        }
                    }
                }
            }

            if !enabledSkills.isEmpty {
                OBSection("Active Skill Commands") {
                    ForEach(Array(enabledSkills.enumerated()), id: \.element.id) { index, skill in
                        if index > 0 { OBDivider() }
                        HStack(alignment: .top, spacing: 16) {
                            Text("/\(skill.id) [prompt]")
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                .frame(width: 260, alignment: .leading)
                                .textSelection(.enabled)

                            Text("\(skill.name) — \(skill.description)")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)

                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                    }
                }
            }
        }
    }

    // MARK: - Create Skill Sheet

    private var createSkillSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create New Skill")
                .font(.system(size: 16, weight: .semibold))
                .tracking(-0.2)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Name")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("e.g., Morning Briefing", text: $newName)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("ID / Command (optional)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("daily-briefing", text: $newSlug)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Description (when to apply)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Briefly describe what this skill does...", text: $newDescription)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Triggers (comma-separated)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("briefing, summary", text: $newTriggers)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Tags (comma-separated)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("productivity, daily", text: $newTags)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Toggle("Always active in system prompt", isOn: $newAlwaysActive)
                .toggleStyle(.switch)

            VStack(alignment: .leading, spacing: 5) {
                Text("Instructions (Markdown)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: $newInstructions)
                    .font(.system(size: 12.5, design: .monospaced))
                    .frame(minHeight: 180)
                    .padding(6)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                    )
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    showCreateSheet = false
                }
                .buttonStyle(.obSecondary)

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
                .buttonStyle(.obPrimary)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 580)
    }

    // MARK: - Install Skill Sheet

    private var installSkillSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Install Skill")
                .font(.system(size: 16, weight: .semibold))
                .tracking(-0.2)

            VStack(alignment: .leading, spacing: 6) {
                Text("From URL (SKILL.md, GitHub blob) or Git repository")
                    .font(.system(size: 12.5, weight: .semibold))
                HStack(spacing: 8) {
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
                    .buttonStyle(.obPrimary)
                    .disabled(installURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.isInstallingSkill)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("From local folder or SKILL.md file")
                    .font(.system(size: 12.5, weight: .semibold))
                HStack {
                    Text("Imports from ~/.agents/skills, ~/.claude/skills, or any folder containing SKILL.md.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose in Finder...") {
                        pickLocalSkill()
                    }
                    .buttonStyle(.obSecondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Paste raw SKILL.md")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    TextField("slug (optional)", text: $installRawSlug)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .font(.system(size: 12, design: .monospaced))
                }

                TextEditor(text: $installRawMarkdown)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 150)
                    .padding(6)
                    .background(OBColor.surface(scheme), in: RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                    )

                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel") {
                        showInstallSheet = false
                    }
                    .buttonStyle(.obSecondary)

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
                    .buttonStyle(.obPrimary)
                    .disabled(installRawMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(22)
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
