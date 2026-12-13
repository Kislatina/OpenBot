import AppKit
import OpenBotCore
import SwiftUI

/// Kept in memory while switching workspaces. Only Create Note writes to the vault.
@MainActor @Observable
final class NewNoteDraft {
    var title = ""
    var folder = "Projects"
    var tags = "openbot"
    var links = "Memory Index"
    var body = ""

    var hasChanges: Bool {
        !title.isEmpty || !body.isEmpty || folder != "Projects" || tags != "openbot" || links != "Memory Index"
    }
}

private struct NoteSearch: Equatable, Sendable {
    let query: String
    let notes: [MemoryNote]

    @concurrent func results() async throws -> [MemoryNote] {
        try await Task.sleep(for: .milliseconds(100))
        let tag = String(query.dropFirst())
        return try notes.filter { note in
            try Task.checkCancellation()
            if query.first == "#" {
                return note.tags.contains { tag.isEmpty || $0.localizedStandardContains(tag) }
            }
            return note.title.localizedStandardContains(query)
                || note.tags.contains { $0.localizedStandardContains(query) }
                || note.content.localizedStandardContains(query)
        }
    }
}

struct MemoryVaultView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appearanceCanvas) private var canvas
    @Environment(\.colorScheme) private var scheme

    @State private var graphSearch = ""
    @State private var graphSubmit = 0
    @State private var searchText: String = ""
    @State private var showNewNoteSheet: Bool = false
    @State private var confirmDiscard = false
    @State private var matches: [MemoryNote] = []
    @State private var folder: URL?
    @State private var completedSearch: NoteSearch?
    @State private var showSource = false
    @State private var showGraphMode: Bool = false

    @State private var confirmReplacement = false
    @State private var saveError: String?
    @FocusState private var focusTitle: Bool
    @OBReducedMotion private var reduced

    var body: some View {
        @Bindable var bindable = state

        VStack(spacing: 0) {
            if state.memoryGraph.notes.isEmpty {
                emptyVaultState
            } else if showGraphMode {
                KnowledgeGraphCanvasView(
                    graph: state.memoryGraph,
                    selectedNoteID: $bindable.selectedNoteID,
                    onOpenNote: openNote, searchQuery: graphSearch, searchSubmit: graphSubmit
                )
            } else {
                let request = NoteSearch(query: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
                                         notes: state.memoryGraph.notes)
                let searching = !request.query.isEmpty && completedSearch != request
                let results = request.query.isEmpty || searching ? request.notes : matches
                let visible = results.filter { folder == nil || $0.fileURL.deletingLastPathComponent() == folder }
                let selected = visible.first { $0.id == state.selectedNoteID } ?? visible.first
                HSplitView {
                    notesSidebar(visible, selection: selected?.id, searching: searching)
                        .frame(minWidth: 202, idealWidth: 250, maxWidth: 320)

                    noteInspector(selected)
                        .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .topTrailing) {
                    if searching { ProgressView().controlSize(.small).padding(10) }
                }
                .task(id: request) {
                    guard !request.query.isEmpty else { matches = []; completedSearch = nil; return }
                    if let result = try? await request.results(), !Task.isCancelled {
                        matches = result
                        completedSearch = request
                    }
                }
            }
        }
        .background(canvas)
        .animation(reduced ? nil : OBMotion.panel, value: showGraphMode)
        .navigationSubtitle(subtitle)
        .workspaceSearch(showGraphMode ? "Find a note…" : "Search notes and #tags…",
                         text: state.memoryGraph.notes.isEmpty ? nil : (showGraphMode ? $graphSearch : $searchText),
                         inlineAt: 730, submit: { if showGraphMode { graphSubmit += 1 } }) {
            OBSegmentedControl(label: "Memory view", options: [
                OBSegmentedOption(value: false, title: "Notes", icon: .fileText),
                OBSegmentedOption(value: true, title: "Graph", icon: .brainCircuit)
            ], selection: $showGraphMode)
            .disabled(state.memoryGraph.notes.isEmpty)
        }
        .toolbar { vaultToolbar }
        .focusedSceneValue(\.workspaceNewItem, showNewNoteSheet ? nil : newNote)
        .onChange(of: state.memoryStatusMessage) {
            if !showNewNoteSheet { state.statusBanner = state.memoryStatusMessage }
        }
        .onChange(of: state.config.memoryVaultPlugin.enabled) { state.savePreference(\.memoryVaultPlugin.enabled) }
        .sheet(isPresented: $showNewNoteSheet) {
            newNoteModal
        }
    }

    private var subtitle: String {
        guard state.config.memoryVaultPlugin.enabled else { return "Memory paused" }
        return "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links"
    }

    private var newNote: WorkspaceNewItem {
        WorkspaceNewItem(title: state.noteDraft.hasChanges ? "Resume Draft…" : "New Note…", symbol: "square.and.pencil") {
            saveError = nil
            showNewNoteSheet = true
        }
    }

    @ToolbarContentBuilder private var vaultToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button(newNote.title, obIcon: newNote.symbol, action: newNote.perform)
                .help(state.noteDraft.hasChanges ? "Resume unsaved note (⌘N)" : "New note (⌘N)")
            vaultMenu
        }
    }

    private var vaultMenu: some View {
        @Bindable var bindable = state
        return OBActionMenu("Vault Actions", systemImage: "ellipsis.circle") {
            Toggle("Enable Memory Vault", isOn: $bindable.config.memoryVaultPlugin.enabled)
            Group {
                OBMenuHeading("User Profile")
                Button("Open USER.md", systemImage: "person.text.rectangle") {
                    openNote("USER")
                }
                .disabled(!state.memoryGraph.notes.contains { $0.id == "USER" })
                Button(state.isRefreshingUserProfile ? "Updating Profile…" : "Update Profile from Chats", systemImage: "sparkles") {
                    Task {
                        let count = await state.refreshDialecticalUserProfile()
                        state.statusBanner = count > 0
                            ? "Added \(count) new observations to USER.md."
                            : "USER.md is up to date."
                    }
                }
                .disabled(state.isRefreshingUserProfile)
            }
            Group {
                OBMenuHeading("Local Files")
                Button("Reload Vault", systemImage: "arrow.clockwise") { state.reloadMemoryVault() }
                Button("Reveal in Finder", systemImage: "folder") {
                    let path = (state.config.memoryVaultPlugin.vaultPath as NSString).expandingTildeInPath
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
            }
        }
        .help("Vault actions")
    }

    private func openNote(_ id: String) {
        folder = nil
        searchText = ""
        state.selectedNoteID = id
        showGraphMode = false
    }

    private var emptyVaultState: some View {
        ContentUnavailableView {
            Label("Set Up Memory", obIcon: "brain.head.profile")
        } description: {
            Text("Keep your agent’s notes on this Mac in an Obsidian vault. Link Markdown files with [[wiki links]] and #tags.")
        } actions: {
            Button("Initialize Vault", obIcon: "folder.badge.plus") { state.initializeMemoryVault() }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Notes Sidebar

    private func notesSidebar(_ notes: [MemoryNote], selection: String?, searching: Bool) -> some View {
        return VStack(spacing: 0) {
            let folders = Set(state.memoryGraph.notes.map { $0.fileURL.deletingLastPathComponent() })
            OBDropdownPicker(label: "Folder", selection: $folder,
                             options: [OBDropdownOption(value: nil, title: "All folders")] +
                                folders.sorted { $0.path < $1.path }.map {
                                    OBDropdownOption(value: Optional($0), title: $0.lastPathComponent)
                                })
                .padding(10)
            Divider()

            List(notes, selection: Binding(
                get: { selection },
                set: { if let id = $0 { state.selectedNoteID = id } }
            )) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.title).font(.body.weight(.medium)).lineLimit(2)
                    Text(note.fileURL.deletingLastPathComponent().lastPathComponent)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .contextMenu {
                    Button("Reveal in Finder", obIcon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([note.fileURL])
                    }
                }
                .tag(note.id)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .overlay {
                if notes.isEmpty && !searching {
                    ContentUnavailableView {
                        Label("No matching notes", obIcon: "doc.text.magnifyingglass")
                    } actions: {
                        Button("Clear filters") {
                            searchText = ""
                            folder = nil
                        }
                    }
                }
            }
        }
    }

    // MARK: - Note Inspector

    @ViewBuilder
    private func noteInspector(_ selectedNote: MemoryNote?) -> some View {
        if let note = selectedNote {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(note.title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            .textSelection(.enabled)
                        Spacer()
                        Button(showSource ? "Read" : "Source", obIcon: showSource ? "book" : "chevron.left.forwardslash.chevron.right") {
                            showSource.toggle()
                        }.buttonStyle(.bordered).help(note.fileURL.lastPathComponent)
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
            .animation(reduced ? nil : OBMotion.hover, value: showSource)
        } else {
            ContentUnavailableView {
                Label { Text("Select a Note") } icon: { OBImage(name: "doc.text", size: 44) }
            }
                .background(canvas)
        }
    }

    @ViewBuilder private func linkGroup(_ title: String, _ links: [String]) -> some View {
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.headline).foregroundStyle(.secondary)
                ForEach(links, id: \.self) { link in
                    Button(link, obIcon: "arrow.up.right") { openNote(link) }
                        .buttonStyle(.link)
                        .disabled(!state.memoryGraph.notes.contains { $0.id == link })
                }
            }
        }
    }

    // MARK: - New Note Modal

    private var newNoteModal: some View {
        @Bindable var draft = state.noteDraft
        return VStack(spacing: 0) {
            Text("New Note").font(.title2.bold()).padding(.top, 20)
            Form {
                Section {
                    TextField("Title", text: $draft.title, prompt: Text("Note title"))
                        .focused($focusTitle)
                    TextField("Folder", text: $draft.folder, prompt: Text("Projects"))
                }
                Section {
                    TextField("Tags", text: $draft.tags, prompt: Text("openbot, notes"))
                    TextField("Linked notes", text: $draft.links, prompt: Text("Memory Index"))
                } footer: {
                    Text("Separate tags and note titles with commas.")
                }
                Section("Markdown") {
                    TextEditor(text: $draft.body)
                        .font(.body.monospaced())
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 140)
                        .accessibilityLabel("Note content")
                }
                if let saveError {
                    Label(saveError, obIcon: "exclamationmark.triangle")
                        .foregroundStyle(.red).textSelection(.enabled)
                }
            }
            .formStyle(.grouped)
            HStack {
                if draft.hasChanges {
                    Button("Discard Draft…", role: .destructive) { confirmDiscard = true }
                        .confirmationDialog("Discard this note?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("Discard Draft", role: .destructive) {
                                state.noteDraft = NewNoteDraft()
                                showNewNoteSheet = false
                            }
                            Button("Keep Editing", role: .cancel) {}
                        }
                }
                Spacer()
                Button(draft.hasChanges ? "Keep Draft" : "Cancel", role: .cancel) { showNewNoteSheet = false }
                    .help("Keep this draft in memory until you quit OpenBot.")
                    .keyboardShortcut(.cancelAction)
                Button("Create Note") {
                    let title = ObsidianVaultPlugin.sanitizedNoteTitle(draft.title)
                    if state.memoryGraph.notes.contains(where: {
                        $0.id.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                    }) {
                        confirmReplacement = true
                    } else {
                        saveNote()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .confirmationDialog("Replace “\(ObsidianVaultPlugin.sanitizedNoteTitle(draft.title))”?",
                                    isPresented: $confirmReplacement, titleVisibility: .visible) {
                    Button("Replace Note", role: .destructive) { saveNote() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("A note with this title already exists. Replacing it overwrites its contents in the original folder.")
                }
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 500, height: 535)
        .onAppear { focusTitle = true }
    }

    private func saveNote() {
        let draft = state.noteDraft
        func values(_ list: String) -> [String] {
            list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        guard state.createMemoryNote(title: draft.title, folder: draft.folder, body: draft.body,
                                     tags: values(draft.tags), links: values(draft.links)) else {
            saveError = state.memoryStatusMessage
            return
        }
        openNote(ObsidianVaultPlugin.sanitizedNoteTitle(draft.title))
        state.noteDraft = NewNoteDraft()
        showNewNoteSheet = false
        state.statusBanner = state.memoryStatusMessage
    }
}
