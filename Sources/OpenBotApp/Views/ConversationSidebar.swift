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

struct ConversationSidebar: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection
    @State private var searching = false
    @State private var query = ""
    @State private var hovered: String?
    @FocusState private var focused: Bool
    private var currentID: String {
        state.selectedSection == .chat ? state.selectedResident?.chatID ?? AppState.directChatID : state.selectedSection.rawValue
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Spacer(minLength: 72)
                if searching {
                    TextField("Find", text: $query)
                        .textFieldStyle(.plain).focused($focused)
                        .padding(.leading, 11).padding(.trailing, 6).frame(height: 32)
                        .background(.thinMaterial, in: Capsule())
                        .transition(.scale(scale: 0.1, anchor: .trailing).combined(with: .opacity))
                        .onAppear { focused = true }
                        .onExitCommand { toggleSearch() }
                }
                HStack(spacing: 1) {
                    Button(action: toggleSearch) {
                        Image(systemName: searching ? "xmark" : "magnifyingglass")
                            .frame(width: 28, height: 28)
                    }.keyboardShortcut("f").help("Search agents").accessibilityLabel("Search agents")
                    Button { state.editingResident = ResidentAgent() } label: {
                        Image(systemName: "plus").frame(width: 28, height: 28)
                    }.disabled(state.rosterError != nil).help("Create agent").accessibilityLabel("Create agent")
                }
                .buttonStyle(WorkspaceHoverButton())
                .padding(3).background(.primary.opacity(0.055), in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.06)))
            }.frame(height: 52).padding(.horizontal, 10)
            agentButton(nil, large: true).padding(.horizontal, 10)
            Divider().padding(14)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(state.residents.filter {
                        query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                            || $0.scope.title.localizedCaseInsensitiveContains(query)
                    }) { agent in
                        agentButton(agent, large: false)
                    }
                    if !query.isEmpty && !state.residents.contains(where: {
                        $0.name.localizedCaseInsensitiveContains(query) || $0.scope.title.localizedCaseInsensitiveContains(query)
                    }) {
                        Text("No matching specialists").foregroundStyle(.secondary)
                    }
                    if let error = state.rosterError { Text(error).font(.caption).foregroundStyle(.red) }
                }.padding(.horizontal, 10).padding(.top, 6)
            }
            VStack(spacing: 3) {
                ForEach([SidebarSection.cronInbox, .skills, .memory], id: \.self) { section in
                    Button { state.selectedSection = section } label: {
                        navigationLabel(section.title, section.systemImage)
                            .background { highlight(section.rawValue) }
                    }
                    .accessibilityAddTraits(currentID == section.rawValue ? .isSelected : [])
                    .onHover { hovered = $0 ? section.rawValue : nil }
                }
                Divider().padding(6)
                Button { openWindow(id: "preferences") } label: {
                    navigationLabel("Settings", "gearshape").foregroundStyle(.secondary)
                        .background { highlight("preferences") }
                }.onHover { hovered = $0 ? "preferences" : nil }.help("Settings (⌘,)")
            }.buttonStyle(.plain).padding(10)
        }
        .frame(width: 248)
        .background(scheme == .dark ? Color(red: 0.097, green: 0.098, blue: 0.093) : Color.black.opacity(0.045))
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: currentID)
    }

    private func toggleSearch() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
            searching.toggle()
            if !searching { query = "" }
        }
    }

    private func navigationLabel(_ text: String, _ symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 20)
            Text(text).font(.system(size: 13, weight: .medium))
            Spacer()
        }.padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
    }

    @ViewBuilder private func highlight(_ id: String) -> some View {
        if currentID == id {
            RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(0.085))
                .matchedGeometryEffect(id: "selection", in: selection)
        } else if hovered == id {
            RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(0.05))
        }
    }

    private func agentButton(_ agent: ResidentAgent?, large: Bool) -> some View {
        let id = agent?.chatID ?? AppState.directChatID
        let name = agent?.name ?? "Chief"
        let busy = state.mood(for: agent) == .working
        let face = ChatCharacter(agent: agent, size: large ? 54 : 36, active: busy || hovered == id)
        return Button { state.openChat(agent) } label: {
            Group {
                if large {
                    VStack(spacing: 8) {
                        face
                        Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    }.frame(maxWidth: .infinity).frame(height: 102)
                } else {
                    HStack(spacing: 9) {
                        face
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).font(.system(size: 13, weight: .medium))
                            Text(busy ? state.phase(for: agent) : preview(agent))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 8).frame(height: 53)
                }
            }.background { highlight(id) }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 ? id : nil }
        .accessibilityAddTraits(currentID == id ? .isSelected : [])
        .contextMenu {
            if let agent { Button("Edit Agent…") { state.editingResident = agent } }
        }
        .help(name + " · " + (busy ? state.phase(for: agent) : agent?.scope.title ?? "Main agent"))
    }

    private func preview(_ agent: ResidentAgent?) -> String {
        let messages = agent.map { state.residentMessages[$0.id] ?? [] } ?? state.directChatMessages
        return messages.last(where: { !$0.content.isEmpty && $0.role != .system })?.content
            ?? agent?.scope.title ?? "Main agent"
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
