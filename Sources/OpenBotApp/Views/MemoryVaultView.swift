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

    @State private var confirmReplacement = false
    @State private var saveError: String?
    @FocusState private var focusTitle: Bool
    @OBReducedMotion private var reduced

    private var filteredNotes: [MemoryNote] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return state.memoryGraph.notes }
        if query.first == "#" {
            let tag = String(query.dropFirst())
            return state.memoryGraph.notes.filter { note in
                note.tags.contains { tag.isEmpty || $0.localizedStandardContains(tag) }
            }
        }
        return state.memoryGraph.notes.filter { note in
            note.title.localizedStandardContains(query)
            || note.tags.contains { $0.localizedStandardContains(query) }
            || note.content.localizedStandardContains(query)
        }
    }

    private var selectedNote: MemoryNote? {
        state.memoryGraph.notes.first(where: { $0.id == state.selectedNoteID })
    }

    var body: some View {
        @Bindable var bindable = state

        VStack(spacing: 0) {
            if state.memoryGraph.notes.isEmpty {
                emptyVaultState
            } else if showGraphMode {
                KnowledgeGraphCanvasView(
                    graph: state.memoryGraph,
                    selectedNoteID: $bindable.selectedNoteID,
                    onOpenNote: openNote
                )
            } else {
                HSplitView {
                    notesSidebar
                        .frame(minWidth: 202, idealWidth: 250, maxWidth: 320)

                    noteInspector
                        .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(canvas)
        .animation(reduced ? nil : OBMotion.panel, value: showGraphMode)
        .navigationSubtitle(subtitle)
        .toolbar { vaultToolbar }
        .onChange(of: state.memoryStatusMessage) {
            if !showNewNoteSheet { state.statusBanner = state.memoryStatusMessage }
        }
        .onChange(of: state.config.memoryVaultPlugin.enabled) { state.saveConfig() }
        .sheet(isPresented: $showNewNoteSheet) {
            newNoteModal
        }
    }

    private var subtitle: String {
        guard state.config.memoryVaultPlugin.enabled else { return "Memory paused" }
        return "\(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links"
    }

    @ToolbarContentBuilder private var vaultToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            OBSegmentedControl(label: "Memory view", options: [
                OBSegmentedOption(value: false, title: "Notes", icon: "doc.text"),
                OBSegmentedOption(value: true, title: "Graph", icon: "point.3.connected.trianglepath.dotted")
            ], selection: $showGraphMode)
            .disabled(state.memoryGraph.notes.isEmpty)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("New Note", systemImage: "square.and.pencil") {
                saveError = nil
                showNewNoteSheet = true
            }
            .help("New note")
            vaultMenu
        }
    }

    private var vaultMenu: some View {
        @Bindable var bindable = state
        return Menu("Vault Actions", systemImage: "ellipsis.circle") {
            Toggle("Enable Memory Vault", isOn: $bindable.config.memoryVaultPlugin.enabled)
            Section("User Profile") {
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
            Section("Local Files") {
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
        searchText = ""
        state.selectedNoteID = id
        showGraphMode = false
    }

    private var emptyVaultState: some View {
        ContentUnavailableView {
            Label("Set Up Memory", systemImage: "brain.head.profile")
        } description: {
            Text("Keep your agent’s notes on this Mac in an Obsidian vault. Link Markdown files with [[wiki links]] and #tags.")
        } actions: {
            Button("Initialize Vault", systemImage: "folder.badge.plus") { state.initializeMemoryVault() }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Notes Sidebar

    private var notesSidebar: some View {
        @Bindable var bindable = state

        let notes = filteredNotes
        return VStack(spacing: 0) {
            OBSearchField(placeholder: "Search notes and #tags…", text: $searchText)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)

            Rectangle()
                .fill(OBColor.divider(scheme))
                .frame(height: 1)

            List(notes, selection: $bindable.selectedNoteID) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if !note.outgoingLinks.isEmpty {
                            Label("\(note.outgoingLinks.count)", systemImage: "arrow.up.right")
                                .accessibilityLabel("\(note.outgoingLinks.count) outgoing links")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        let incoming = state.memoryGraph.backlinks(for: note.id).count
                        if incoming > 0 {
                            Label("\(incoming)", systemImage: "arrow.down.left")
                                .accessibilityLabel("\(incoming) incoming links")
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
                .accessibilityElement(children: .combine)
                .contextMenu {
                    Button("Reveal in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([note.fileURL])
                    }
                }
                .tag(note.id)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .overlay {
                if notes.isEmpty { ContentUnavailableView.search(text: searchText) }
            }
        }
    }

    // MARK: - Note Inspector

    @ViewBuilder
    private var noteInspector: some View {
        if let note = selectedNote {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(note.title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            .textSelection(.enabled)
                        Spacer()
                        Button(showSource ? "Read" : "Source", systemImage: showSource ? "book" : "chevron.left.forwardslash.chevron.right") {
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
            ContentUnavailableView("Select a Note", systemImage: "doc.text")
                .background(canvas)
        }
    }

    @ViewBuilder private func linkGroup(_ title: String, _ links: [String]) -> some View {
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.headline).foregroundStyle(.secondary)
                ForEach(links, id: \.self) { link in
                    Button(link, systemImage: "arrow.up.right") { openNote(link) }
                        .buttonStyle(.link)
                        .disabled(!state.memoryGraph.notes.contains { $0.id == link })
                }
            }
        }
    }

    // MARK: - New Note Modal

    private var newNoteModal: some View {
        VStack(spacing: 0) {
            Text("New Note").font(.title2.bold()).padding(.top, 20)
            Form {
                Section {
                    TextField("Title", text: $newNoteTitle, prompt: Text("Note title"))
                        .focused($focusTitle)
                    TextField("Folder", text: $newNoteFolder, prompt: Text("Projects"))
                }
                Section {
                    TextField("Tags", text: $newNoteTags, prompt: Text("openbot, notes"))
                    TextField("Linked notes", text: $newNoteLinks, prompt: Text("Memory Index"))
                } footer: {
                    Text("Separate tags and note titles with commas.")
                }
                Section("Markdown") {
                    TextEditor(text: $newNoteBody)
                        .font(.body.monospaced())
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 140)
                        .accessibilityLabel("Note content")
                }
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red).textSelection(.enabled)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { showNewNoteSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Create Note") {
                    let title = ObsidianVaultPlugin.sanitizedNoteTitle(newNoteTitle)
                    if state.memoryGraph.notes.contains(where: {
                        $0.id.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                    }) {
                        confirmReplacement = true
                    } else {
                        saveNote()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(newNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .confirmationDialog("Replace “\(ObsidianVaultPlugin.sanitizedNoteTitle(newNoteTitle))”?",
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
        func values(_ list: String) -> [String] {
            list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        guard state.createMemoryNote(title: newNoteTitle, folder: newNoteFolder, body: newNoteBody,
                                     tags: values(newNoteTags), links: values(newNoteLinks)) else {
            saveError = state.memoryStatusMessage
            return
        }
        openNote(ObsidianVaultPlugin.sanitizedNoteTitle(newNoteTitle))
        newNoteTitle = ""
        newNoteBody = ""
        showNewNoteSheet = false
        state.statusBanner = state.memoryStatusMessage
    }
}
