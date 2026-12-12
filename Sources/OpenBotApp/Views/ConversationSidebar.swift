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
    private var agents: [ResidentAgent?] { [nil] + state.residents.map { Optional($0) } }
    private var currentID: String {
        state.selectedSection == .chat ? state.selectedResident?.chatID ?? AppState.directChatID : state.selectedSection.rawValue
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Spacer()
                Button {
                    searching.toggle()
                    if !searching { query = "" }
                } label: { Image(systemName: searching ? "xmark" : "magnifyingglass").frame(width: 35, height: 35).background(.primary.opacity(0.055), in: Circle()).overlay(Circle().strokeBorder(.primary.opacity(0.07))) }
                    .keyboardShortcut("f").help("Search agents").accessibilityLabel("Search agents")
                Button { state.editingResident = ResidentAgent() } label: {
                    Image(systemName: "plus").frame(width: 35, height: 35).background(.primary.opacity(0.055), in: Circle()).overlay(Circle().strokeBorder(.primary.opacity(0.07)))
                }.disabled(state.rosterError != nil).help("Create agent").accessibilityLabel("Create agent")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary.opacity(0.85))
            .frame(height: 52).padding(.horizontal, 12)
            if searching {
                TextField("Search agents", text: $query).textFieldStyle(.plain)
                    .padding(.horizontal, 12).frame(height: 32).background(.quaternary, in: Capsule())
                    .padding(.horizontal, 12).padding(.bottom, 8)
                    .focused($focused).onAppear { focused = true }
                    .onExitCommand { query = ""; searching = false }
            }
            ScrollView {
                VStack(spacing: 4) {
                    if query.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(Array(agents.prefix(3)), id: \.self?.id) { agent in
                                agentButton(agent, large: true)
                            }
                            if agents.count < 3 { Spacer(minLength: 0) }
                        }.padding(.bottom, 7)
                    }
                    ForEach(agents.dropFirst(query.isEmpty ? 3 : 0).filter { agent in
                        query.isEmpty || (agent?.name ?? "Chief").localizedCaseInsensitiveContains(query)
                            || (agent?.scope.title ?? "Main agent").localizedCaseInsensitiveContains(query)
                    }, id: \.self?.id) { agent in
                        agentButton(agent, large: false)
                    }
                    if let error = state.rosterError { Text(error).font(.caption).foregroundStyle(.red) }
                }.padding(.horizontal, 10).padding(.top, 6)
            }
            HStack(spacing: 4) {
                ForEach([SidebarSection.cronInbox, .skills, .memory], id: \.self) { section in
                    Button {
                        state.selectedSection = section
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: section.systemImage).font(.system(size: 16))
                            Text(section.title).font(.system(size: 11, weight: .medium))
                        }.frame(maxWidth: .infinity).frame(height: 53)
                            .background { highlight(section.rawValue) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(currentID == section.rawValue ? .isSelected : [])
                        .onHover { hovered = $0 ? section.rawValue : nil }
                }
            }.padding(.horizontal, 10).padding(.bottom, 12)
            Button { openWindow(id: "preferences") } label: {
                HStack(spacing: 9) {
                    Text(NSFullUserName().split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                        .font(.system(size: 10, weight: .medium)).frame(width: 29, height: 29)
                        .background(.primary.opacity(0.09), in: Circle())
                    Text(NSFullUserName()).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer()
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }.padding(.horizontal, 15).frame(height: 46).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
        }
        .padding(.bottom, 5)
        .frame(width: 272)
        .background(scheme == .dark ? Color(red: 0.097, green: 0.098, blue: 0.093) : Color.black.opacity(0.045))
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: currentID)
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
                    }.frame(width: 81, height: 92)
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
