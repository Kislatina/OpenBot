import AppKit
import OpenBotCore
import SwiftUI

struct MemoryVaultView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    @State private var searchText: String = ""
    @State private var showNewNoteSheet: Bool = false
    @State private var newNoteTitle: String = ""
    @State private var newNoteFolder: String = "Projects"
    @State private var newNoteTags: String = "openbot"
    @State private var newNoteLinks: String = "Memory Index"
    @State private var newNoteBody: String = ""
    @State private var showGraphMode: Bool = false

    private var filteredNotes: [MemoryNote] {
        guard !searchText.isEmpty else { return state.memoryGraph.notes }
        let q = searchText.lowercased()
        return state.memoryGraph.notes.filter {
            $0.title.lowercased().contains(q)
            || $0.content.lowercased().contains(q)
            || $0.tags.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var selectedNote: MemoryNote? {
        state.memoryGraph.notes.first(where: { $0.id == state.selectedNoteID })
    }

    var body: some View {
        @Bindable var bindable = state

        VStack(spacing: 0) {
            vaultHeaderBar
            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)

            if state.memoryGraph.notes.isEmpty {
                emptyVaultState
            } else if showGraphMode {
                KnowledgeGraphCanvasView(
                    graph: state.memoryGraph,
                    selectedNoteID: $bindable.selectedNoteID,
                    onOpenNote: { id in
                        state.selectedNoteID = id
                        showGraphMode = false
                    }
                )
            } else {
                HSplitView {
                    notesSidebar
                        .frame(minWidth: 236, idealWidth: 268, maxWidth: 320)

                    noteInspector
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(OBColor.canvas(scheme))
        .sheet(isPresented: $showNewNoteSheet) {
            newNoteModal
        }
    }

    // MARK: - Top Bar

    private var vaultHeaderBar: some View {
        @Bindable var bindable = state

        return HStack(spacing: 14) {
            OBIconBadge(
                systemImage: "brain.head.profile",
                size: 32,
                iconSize: 14,
                tint: state.config.memoryVaultPlugin.enabled ? OBColor.positive : nil
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Obsidian Vault")
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)

                    OBTag(
                        text: "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links",
                        monospaced: true
                    )

                    if !state.config.memoryVaultPlugin.enabled {
                        OBTag(text: "Paused", tint: OBColor.warning)
                    }
                }

                Text(state.config.memoryVaultPlugin.vaultPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 12)

            Picker("View Mode", selection: $showGraphMode) {
                Text("Notes").tag(false)
                Text("Graph").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 148)

            HStack(spacing: 8) {
                Button {
                    state.selectedNoteID = "USER"
                    showGraphMode = false
                } label: {
                    Label("USER.md", systemImage: "person.text.rectangle")
                }
                .buttonStyle(.obSecondary(compact: true))
                .help("Open owner dialectical profile (USER.md)")

                Button {
                    showNewNoteSheet = true
                } label: {
                    Label("New Note", systemImage: "plus")
                }
                .buttonStyle(.obPrimary(compact: true))

                Menu {
                    Toggle("Enable Memory Vault", isOn: $bindable.config.memoryVaultPlugin.enabled)

                    Divider()

                    Button {
                        Task {
                            let added = await state.refreshDialecticalUserProfile()
                            state.statusBanner = added > 0
                                ? "Updated USER.md with \(added) new observation(s)."
                                : "USER.md is already up to date."
                        }
                    } label: {
                        Label(
                            state.isRefreshingUserProfile ? "Refreshing USER.md…" : "Refresh USER.md from Chats",
                            systemImage: "sparkles"
                        )
                    }
                    .disabled(state.isRefreshingUserProfile)

                    Button {
                        state.initializeMemoryVault()
                    } label: {
                        Label("Reload Vault from Disk", systemImage: "arrow.clockwise")
                    }

                    Button {
                        let expanded = (state.config.memoryVaultPlugin.vaultPath as NSString).expandingTildeInPath
                        NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 28)
                .help("Vault actions")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(OBColor.surface(scheme))
    }

    // MARK: - Empty State

    private var emptyVaultState: some View {
        VStack(spacing: 14) {
            Image(systemName: "brain.head.profile")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Memory Vault Not Initialized")
                .font(.system(size: 17, weight: .semibold))
                .tracking(-0.2)

            Text("Create a local Obsidian Vault so the agent stores durable knowledge as Markdown notes with [[wikilinks]] and #tags.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Button("Initialize Obsidian Vault") {
                state.initializeMemoryVault()
            }
            .buttonStyle(.obPrimary)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: - Notes Sidebar

    private var notesSidebar: some View {
        @Bindable var bindable = state

        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Search notes and #tags", text: $searchText)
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

            List(filteredNotes, selection: $bindable.selectedNoteID) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if !note.outgoingLinks.isEmpty {
                            Text("→ \(note.outgoingLinks.count)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        let incoming = state.memoryGraph.backlinks(for: note.id).count
                        if incoming > 0 {
                            Text("← \(incoming)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ForEach(note.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 3)
                .tag(note.id)
            }
            .listStyle(.inset)
        }
    }

    // MARK: - Note Inspector

    @ViewBuilder
    private var noteInspector: some View {
        if let note = selectedNote {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(note.title)
                            .font(.system(size: 20, weight: .semibold))
                            .tracking(-0.3)

                        Spacer()

                        Text(note.fileURL.lastPathComponent)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if !note.tags.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(note.tags, id: \.self) { tag in
                                OBTag(text: "#\(tag)")
                            }
                        }
                    }

                    Text(note.content)
                        .font(.system(size: 13, design: .monospaced))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                .fill(OBColor.surface(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                        )

                    let incoming = state.memoryGraph.backlinks(for: note.id)
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Outgoing Links (\(note.outgoingLinks.count))")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                                .tracking(0.4)

                            if note.outgoingLinks.isEmpty {
                                Text("No outgoing [[wikilinks]]")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.tertiary)
                            } else {
                                ForEach(note.outgoingLinks, id: \.self) { target in
                                    Button("[[\(target)]]") {
                                        state.selectedNoteID = target
                                    }
                                    .buttonStyle(.link)
                                    .font(.system(size: 12.5))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Rectangle()
                            .fill(OBColor.divider(scheme))
                            .frame(width: 1)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Backlinks (\(incoming.count))")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                                .tracking(0.4)

                            if incoming.isEmpty {
                                Text("No backlinks yet")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.tertiary)
                            } else {
                                ForEach(incoming, id: \.self) { source in
                                    Button("← \(source)") {
                                        state.selectedNoteID = source
                                    }
                                    .buttonStyle(.link)
                                    .font(.system(size: 12.5))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                            .fill(OBColor.surface(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                    )
                }
                .padding(24)
            }
            .background(OBColor.canvas(scheme))
        } else {
            ContentUnavailableView("Select a Note", systemImage: "doc.text")
                .background(OBColor.canvas(scheme))
        }
    }

    // MARK: - New Note Modal

    private var newNoteModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Note in Obsidian Vault")
                .font(.system(size: 16, weight: .semibold))
                .tracking(-0.2)

            VStack(alignment: .leading, spacing: 5) {
                Text("Title")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Note title", text: $newNoteTitle)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("People, Projects, Events", text: $newNoteFolder)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Tags (comma-separated)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("openbot, notes", text: $newNoteTags)
                        .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Linked Notes ([[wikilinks]], comma-separated)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Memory Index", text: $newNoteLinks)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Content (Markdown)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: $newNoteBody)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(height: 150)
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
                    showNewNoteSheet = false
                }
                .buttonStyle(.obSecondary)

                Button("Create Note") {
                    let tags = newNoteTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    let links = newNoteLinks.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    state.createMemoryNote(title: newNoteTitle, folder: newNoteFolder, body: newNoteBody, tags: tags, links: links)
                    newNoteTitle = ""
                    newNoteBody = ""
                    showNewNoteSheet = false
                }
                .buttonStyle(.obPrimary)
                .disabled(newNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 490)
    }
}
