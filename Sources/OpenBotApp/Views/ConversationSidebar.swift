import OpenBotCore
import SwiftUI

extension ResidentAgent.Tint {
    var chatColor: Color {
        switch self {
        case .pearl: Color(red: 0.30, green: 0.70, blue: 0.62)
        case .seafoam: Color(red: 0.49, green: 0.34, blue: 0.97)
        case .lilac: Color(red: 0.95, green: 0.24, blue: 0.55)
        case .apricot: .orange
        case .rose: Color(red: 0.35, green: 0.76, blue: 0.43)
        case .sky: .blue
        }
    }

    var chatColorName: String {
        switch self {
        case .pearl: "Mint"
        case .seafoam: "Violet"
        case .lilac: "Pink"
        case .apricot: "Orange"
        case .rose: "Green"
        case .sky: "Blue"
        }
    }
}

/// Shape and color stay consistent between the roster, title and activity indicator.
struct ChatCharacter: View {
    var agent: ResidentAgent?
    var size: CGFloat
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reduceAnimations") private var reduced = false

    private var style: ResidentAgent.Tint { agent?.tint ?? .pearl }
    var color: Color { style.chatColor }

    var body: some View {
        let moving = active && !reduceMotion && !reduced
        ZStack {
            switch style {
            case .pearl: Circle()
            case .seafoam:
                RoundedRectangle(cornerRadius: size * 0.11).padding(size * 0.065)
            case .apricot: Capsule().frame(height: size * 0.68)
            case .lilac, .rose, .sky:
                let petals = style == .lilac ? 6 : 4
                ForEach(0..<petals, id: \.self) { i in
                    Circle().frame(width: size * 0.55).offset(y: -size * 0.235)
                        .rotationEffect(.degrees(Double(i) * 360 / Double(petals)))
                }
            }
        }
        .foregroundStyle(color)
        .frame(width: size, height: size)
        .overlay {
            HStack(spacing: size * 0.085) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().fill(Color(white: 0.105))
                        .frame(width: size * 0.096, height: size * 0.245)
                }
            }
            .rotationEffect(.degrees(style == .pearl ? -12 : -7))
            .offset(x: size * (style == .pearl ? 0.18 : 0.085), y: -size * (style == .pearl ? 0.13 : 0.02))
        }
        .rotationEffect(.degrees(style == .seafoam ? -21 : -17))
        .phaseAnimator(moving ? [0.0, 1.0, 0.0, -1.0] : [0.0]) { view, phase in
            view.rotationEffect(.degrees(phase * 9)).offset(y: -abs(phase) * size * 0.065)
        } animation: { _ in .easeInOut(duration: 0.32) }
        .accessibilityHidden(true)
    }
}

private enum WorkspaceDestination: Hashable {
    case chief
    case specialist(UUID)
    case page(SidebarSection)
}

struct ConversationSidebar: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var selection: Binding<WorkspaceDestination?> {
        Binding {
            guard state.selectedSection == .chat else { return .page(state.selectedSection) }
            guard let selected = state.selectedResident else { return .chief }
            return .specialist(selected.id)
        } set: { destination in
            switch destination {
            case .chief: state.openChat(nil)
            case let .specialist(id):
                if let agent = state.residents.first(where: { $0.id == id }) { state.openChat(agent) }
            case let .page(section): state.selectedSection = section
            case nil: break
            }
        }
    }

    var body: some View {
        let specialists = state.residents.filter {
            search.isEmpty || $0.name.localizedStandardContains(search) || $0.scope.title.localizedStandardContains(search)
        }
        let showChief = search.isEmpty || "Chief main chat".localizedStandardContains(search)
        let workspace = SidebarSection.workspace.filter {
            search.isEmpty || $0.title.localizedStandardContains(search) || $0.searchKeywords.localizedStandardContains(search)
        }
        List(selection: selection) {
            if showChief || !specialists.isEmpty {
                Section("Chats") {
                    if showChief {
                        AgentSidebarRow(agent: nil)
                            .tag(WorkspaceDestination.chief)
                    }
                    ForEach(specialists) { agent in
                        AgentSidebarRow(agent: agent)
                            .tag(WorkspaceDestination.specialist(agent.id))
                            .contextMenu {
                                Button("Edit Agent…", systemImage: "pencil") { state.editingResident = agent }
                                Divider()
                                Button("Delete Agent…", systemImage: "trash", role: .destructive) {
                                    state.pendingResidentDeletion = agent
                                }
                                .disabled(state.activeRun(for: agent) != nil || state.pendingResidentDeletion != nil)
                            }
                    }
                }
            }
            if let error = state.rosterError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if !showChief && specialists.isEmpty && workspace.isEmpty && state.rosterError == nil {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search OpenBot")
        .searchFocused($searchFocused)
        .focusedSceneValue(\.findInSidebar, $searchFocused)
        .onChange(of: selection.wrappedValue) { _, destination in
            guard !search.isEmpty else { return }
            switch destination {
            case .chief where !showChief: query = ""
            case let .specialist(id) where !specialists.contains(where: { $0.id == id }): query = ""
            case let .page(section) where !workspace.contains(section): query = ""
            default: break
            }
        }
        .onSubmit(of: [.search, .text]) {
            guard !search.isEmpty else { return }
            if showChief { state.openChat(nil) }
            else if let first = specialists.first { state.openChat(first) }
            else if let first = workspace.first { state.selectedSection = first }
            else { return }
            query = ""
            searchFocused = false
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if !workspace.isEmpty {
                    List(selection: selection) {
                        Section("Workspace") {
                            ForEach(workspace) { item in
                                Label(item.title, systemImage: item.systemImage)
                                    .badge(item == .cronInbox ? state.activeActivityCount : 0)
                                    .padding(.vertical, 4)
                                    .tag(WorkspaceDestination.page(item))
                                    .help(item.subtitle)
                            }
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollDisabled(true)
                    .frame(height: 44 + CGFloat(workspace.count) * 40)
                }
                Divider()
                sidebarActions
            }
        }
        .navigationTitle("OpenBot")
    }

    private var sidebarActions: some View {
        Group {
            HStack {
                Button("Settings…", systemImage: "gearshape") { openWindow(id: "preferences") }
                    .help("Settings (⌘,)")
                    .buttonStyle(.borderless)
                    .foregroundStyle(.primary)
                Spacer()
                Button("New Agent…", systemImage: "plus") { state.editingResident = ResidentAgent() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .disabled(state.rosterError != nil)
                    .help("New agent (⇧⌘N)")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }
}

/// Keep progress and transcript observations local to the row that displays them.
private struct AgentSidebarRow: View {
    @Environment(AppState.self) private var state
    let agent: ResidentAgent?

    private var preview: String {
        let history = agent.map { state.residentMessages[$0.id] ?? [] } ?? state.directChatMessages
        if let text = history.last(where: { !$0.content.isEmpty && $0.role != .system })?.content {
            return text.prefix(100).replacingOccurrences(of: "\n", with: " ")
        }
        return agent?.scope.title ?? "Main conversation"
    }

    var body: some View {
        let mood = state.mood(for: agent)
        let active = mood == .working
        let name = agent?.name ?? "Chief"
        let detail = active || mood == .waiting || mood == .error ? state.phase(for: agent) : preview
        HStack(spacing: 10) {
            ChatCharacter(agent: agent, size: 34, active: active)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.body.weight(.medium))
                Text(detail).foregroundStyle(.secondary).font(.callout)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if mood == .waiting || mood == .error {
                Image(systemName: mood == .waiting ? "hand.raised.fill" : "exclamationmark.circle")
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .help(name + " · " + (active ? detail : agent?.scope.title ?? "Main agent"))
    }
}

struct WorkspaceHoverButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabelView(configuration: configuration)
    }
    private struct LabelView: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.contentShape(Rectangle())
                .background(.primary.opacity(configuration.isPressed ? 0.18 : hovering ? 0.1 : 0), in: Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
