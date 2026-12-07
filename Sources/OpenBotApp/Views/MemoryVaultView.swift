import AppKit
import OpenBotCore
import SwiftUI

struct MemoryVaultView: View {
    @Environment(AppState.self) private var state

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
            Divider()

            if state.memoryGraph.notes.isEmpty {
                ContentUnavailableView {
                    Label("Memory Vault Not Initialized", systemImage: "brain.head.profile")
                } description: {
                    Text("Create a local Obsidian Vault — the agent will store knowledge in Markdown files with [[wikilinks]] and tags.")
                } actions: {
                    Button("Initialize Obsidian Vault") {
                        state.initializeMemoryVault()
                    }
                    .buttonStyle(.glassProminent)
                }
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
                        .frame(minWidth: 230, idealWidth: 260, maxWidth: 320)

                    noteInspector
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(isPresented: $showNewNoteSheet) {
            newNoteModal
        }
    }

    private var vaultHeaderBar: some View {
        @Bindable var bindable = state

        return HStack(spacing: 12) {
            Toggle("Memory Plugin", isOn: $bindable.config.memoryVaultPlugin.enabled)
                .toggleStyle(.switch)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                Text("Obsidian Vault · \(state.memoryGraph.notes.count) notes · \(state.memoryGraph.edges.count) links")
                    .font(.subheadline.weight(.medium))
                Text(state.config.memoryVaultPlugin.vaultPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Picker("Mode", selection: $showGraphMode) {
                Label("Notes", systemImage: "doc.text").tag(false)
                Label("Knowledge Graph", systemImage: "point.3.connected.trianglepath.dotted").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 210)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        showNewNoteSheet = true
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .buttonStyle(.glass)

                    Button {
                        state.initializeMemoryVault()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.glass)

                    Button {
                        let expanded = (state.config.memoryVaultPlugin.vaultPath as NSString).expandingTildeInPath
                        NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                    } label: {
                        Label("Finder", systemImage: "folder")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var notesSidebar: some View {
        @Bindable var bindable = state

        return VStack(spacing: 0) {
            TextField("Search notes and #tags", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(10)

            List(filteredNotes, selection: $bindable.selectedNoteID) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.title)
                        .font(.subheadline.weight(.medium))
                    HStack(spacing: 6) {
                        if !note.outgoingLinks.isEmpty {
                            Text("→ \(note.outgoingLinks.count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        let incoming = state.memoryGraph.backlinks(for: note.id).count
                        if incoming > 0 {
                            Text("← \(incoming)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(note.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)
                .tag(note.id)
            }
        }
    }

    @ViewBuilder
    private var noteInspector: some View {
        if let note = selectedNote {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(note.title)
                            .font(.title2.weight(.semibold))
                        Spacer()
                        Text(note.fileURL.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !note.tags.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(note.tags, id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }

                    Text(note.content)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))

                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Outgoing Links (\(note.outgoingLinks.count))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if note.outgoingLinks.isEmpty {
                                Text("No outgoing [[links]]").font(.caption).foregroundStyle(.tertiary)
                            } else {
                                ForEach(note.outgoingLinks, id: \.self) { target in
                                    Button("[[\(target)]]") {
                                        state.selectedNoteID = target
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        let incoming = state.memoryGraph.backlinks(for: note.id)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Backlinks (\(incoming.count))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if incoming.isEmpty {
                                Text("No backlinks yet").font(.caption).foregroundStyle(.tertiary)
                            } else {
                                ForEach(incoming, id: \.self) { source in
                                    Button("← \(source)") {
                                        state.selectedNoteID = source
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(24)
            }
        } else {
            ContentUnavailableView("Select a Note", systemImage: "doc.text")
        }
    }

    private var newNoteModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Note in Obsidian Vault")
                .font(.headline)

            TextField("Note title", text: $newNoteTitle)
                .textFieldStyle(.roundedBorder)
            TextField("Folder (e.g., People, Projects, Events)", text: $newNoteFolder)
                .textFieldStyle(.roundedBorder)
            TextField("Comma-separated tags", text: $newNoteTags)
                .textFieldStyle(.roundedBorder)
            TextField("Link to notes, comma-separated ([[wikilinks]])", text: $newNoteLinks)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $newNoteBody)
                .font(.body)
                .frame(height: 150)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))

            HStack {
                Spacer()
                Button("Cancel") {
                    showNewNoteSheet = false
                }
                Button("Create") {
                    let tags = newNoteTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    let links = newNoteLinks.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    state.createMemoryNote(title: newNoteTitle, folder: newNoteFolder, body: newNoteBody, tags: tags, links: links)
                    newNoteTitle = ""
                    newNoteBody = ""
                    showNewNoteSheet = false
                }
                .buttonStyle(.glassProminent)
                .disabled(newNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
