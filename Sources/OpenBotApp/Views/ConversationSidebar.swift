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
    var color: Color { (agent?.tint ?? .pearl).chatColor }

    var body: some View {
        AgentFace(agent: agent, mood: active ? .working : .idle, size: size, live: active || size >= 54)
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

    @State private var workspaceExpanded = true
    @State private var hoveredPage: SidebarSection?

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
        let workspace = SidebarSection.workspace
        VStack(spacing: 0) {
            HStack {
                Text("Chats")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("New Agent…", obIcon: "plus") { state.editingResident = ResidentAgent() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(width: 24, height: 24)
                    .disabled(state.rosterError != nil)
                    .help("New agent (⇧⌘N)")
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.top, 6)

            List(selection: selection) {
                AgentSidebarRow(agent: nil)
                    .tag(WorkspaceDestination.chief)
                ForEach(state.residents) { agent in
                    AgentSidebarRow(agent: agent)
                        .tag(WorkspaceDestination.specialist(agent.id))
                        .contextMenu {
                            if agent.id != ResidentAgent.developer.id {
                                Button("Edit Agent…", obIcon: "pencil") { state.editingResident = agent }
                                Divider()
                                Button("Delete Agent…", obIcon: "trash", role: .destructive) {
                                    state.pendingResidentDeletion = agent
                                }
                                .disabled(state.activeRun(for: agent) != nil || state.pendingResidentDeletion != nil)
                            }
                        }
                }
                if let error = state.rosterError {
                    Label(error, obIcon: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)

            if !workspace.isEmpty {
                VStack(spacing: 0) {
                    Button {
                        workspaceExpanded.toggle()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: workspaceExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption.bold())
                                .frame(width: 14)
                            Text("Workspace").font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(workspaceExpanded ? "Expanded" : "Collapsed")

                    if workspaceExpanded {
                        ForEach(workspace) { item in
                            workspaceRow(item, last: item == workspace.last)
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
            }
            Divider()
            sidebarActions
        }
        .navigationTitle("OpenBot")
    }

    private func workspaceRow(_ item: SidebarSection, last: Bool) -> some View {
        let selected = state.selectedSection == item
        let count = item == .cronInbox ? state.activeActivityCount : 0
        return Button {
            state.selectedSection = item
        } label: {
            HStack(spacing: 9) {
                WorkspaceBranch(last: last)
                    .stroke(.primary.opacity(0.28), lineWidth: 1)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                OBImage(name: item.systemImage)
                    .frame(width: 17)
                    .accessibilityHidden(true)
                Text(item.title).lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 {
                    Text(count, format: .number)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.primary.opacity(0.12), in: Capsule())
                }
            }
            .frame(height: 33)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .background(.primary.opacity(selected ? 0.12 : hoveredPage == item ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredPage = item }
            else if hoveredPage == item { hoveredPage = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.subtitle)
    }

    private var sidebarActions: some View {
        HStack {
            Button("Settings…", obIcon: "gearshape") { openWindow(id: "preferences") }
                .help("Settings (⌘,)")
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
            Spacer()
        }
        .frame(minHeight: 28)
        .tint(OBColor.control)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

private struct WorkspaceBranch: Shape {
    let last: Bool

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 0, y: last ? rect.midY : rect.maxY))
            path.move(to: CGPoint(x: 0, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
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
                OBImage(name: mood == .waiting ? "hand.raised.fill" : "exclamationmark.circle")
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
