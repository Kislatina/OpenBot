import AppKit
import OpenBotCore
import SwiftUI

struct MemoryVaultView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appearanceCanvas) private var canvas
    @Environment(\.colorScheme) private var scheme

    @State private var searchText: String = ""
    @State private var showNewNoteSheet: Bool = false
    @State private var newNoteTitle: String = ""
    @State private var newNoteFolder: String = "Projects"
    @State private var newNoteTags: String = "openbot"
    @State private var newNoteLinks: String = "Memory Index"
    @State private var newNoteBody: String = ""
    @State private var showSource = false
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
        .background(canvas)
        .onChange(of: state.config.memoryVaultPlugin.enabled) { state.saveConfig() }
        .sheet(isPresented: $showNewNoteSheet) {
            newNoteModal
        }
    }

    // MARK: - Top Bar

    private var vaultHeaderBar: some View {
        @Bindable var bindable = state

        return OBWorkspaceHeader(
            icon: "brain.head.profile",
            iconTint: state.config.memoryVaultPlugin.enabled ? OBColor.positive : nil,
            title: "Memory",
            badge: state.config.memoryVaultPlugin.enabled
                ? "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links"
                : "Paused",
            badgeTint: state.config.memoryVaultPlugin.enabled ? nil : OBColor.warning,
            subtitle: "Local notes and connections"
        ) {
            OBSegmentedControl(label: "Memory view",
                options: [
                    OBSegmentedOption(value: false, title: "Notes", icon: "doc.text"),
                    OBSegmentedOption(value: true, title: "Graph", icon: "point.3.connected.trianglepath.dotted"),
                ],
                selection: $showGraphMode
            )

            Button {
                showNewNoteSheet = true
            } label: {
                Image(systemName: "plus").accessibilityLabel("New note")
            }
            .buttonStyle(.glassProminent).buttonBorderShape(.circle)
            .help("New note")

            Menu {
                Button("Open USER.md") {
                    state.selectedNoteID = "USER"
                    showGraphMode = false
                }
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
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help("Vault actions")
        }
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
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: - Notes Sidebar

    private var notesSidebar: some View {
        @Bindable var bindable = state

        return VStack(spacing: 0) {
            OBSearchField(placeholder: "Search notes and #tags…", text: $searchText)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)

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
                .padding(.vertical, 6)
                .tag(note.id)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: - Note Inspector

    @ViewBuilder
    private var noteInspector: some View {
        if let note = selectedNote {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(note.title).font(.system(size: 24, weight: .semibold))
                            .textSelection(.enabled)
                        Spacer()
                        Button(showSource ? "Read" : "Source", systemImage: showSource ? "book" : "chevron.left.forwardslash.chevron.right") {
                            showSource.toggle()
                        }.buttonStyle(.borderless).help(note.fileURL.lastPathComponent)
                    }
                    if !note.tags.isEmpty {
                        Text(note.tags.map { "#" + $0 }.joined(separator: "   "))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if showSource {
                        Text(verbatim: note.content).font(.system(size: 13, design: .monospaced))
                            .lineSpacing(4).textSelection(.enabled)
                    } else {
                        WorkspaceReader(source: note.content, title: note.title)
                    }

                    let incoming = state.memoryGraph.backlinks(for: note.id)
                    if !incoming.isEmpty || !note.outgoingLinks.isEmpty {
                        Divider().padding(.top, 12)
                        linkGroup("Linked notes", note.outgoingLinks.map { $0 })
                        linkGroup("Referenced by", incoming.map { $0 })
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(30)
            }
            .id(note.id)
            .background(canvas)
        } else {
            ContentUnavailableView("Select a Note", systemImage: "doc.text")
                .background(canvas)
        }
    }

    @ViewBuilder private func linkGroup(_ title: String, _ links: [String]) -> some View {
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.headline).foregroundStyle(.secondary)
                ForEach(links, id: \.self) { link in
                    Button(link, systemImage: "arrow.up.right") { state.selectedNoteID = link }
                        .buttonStyle(.link)
                }
            }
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
                .buttonStyle(.bordered)

                Button("Create Note") {
                    let tags = newNoteTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    let links = newNoteLinks.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    state.createMemoryNote(title: newNoteTitle, folder: newNoteFolder, body: newNoteBody, tags: tags, links: links)
                    newNoteTitle = ""
                    newNoteBody = ""
                    showNewNoteSheet = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(newNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 490)
    }
}
