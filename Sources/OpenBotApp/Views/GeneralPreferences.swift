import ServiceManagement
import SwiftUI

enum Appearance: String, CaseIterable {
    case light = "Light", system = "System", dark = "Dark", black = "Black", warm = "Warm"

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark, .black: .dark
        case .light, .warm: .light
        }
    }

    func canvas(_ current: ColorScheme) -> Color {
        switch self {
        case .black: Color(white: 0.105)
        case .warm: Color(red: 0.973, green: 0.954, blue: 0.918)
        default: OBColor.canvas(scheme ?? current)
        }
    }
}

extension EnvironmentValues {
    @Entry var appearanceCanvas: Color = Color(nsColor: .windowBackgroundColor)
}

enum TranscriptWidth: String, CaseIterable {
    case narrow = "Narrow", medium = "Medium", wide = "Wide"
    var points: CGFloat {
        switch self {
        case .narrow: 590
        case .medium: 840
        case .wide: 1080
        }
    }
}

struct PreferenceCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OBColor.surface(scheme))
            .clipShape(.rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(OBColor.border(scheme), lineWidth: 0.7))
            .toggleStyle(.switch)
    }
}

struct GeneralPreferences: View {
    @AppStorage("workspaceTabStyle") private var tabs = WorkspaceTabStyle.both
    @AppStorage("appearance") private var theme = Appearance.system
    @AppStorage("transcriptWidth") private var width = TranscriptWidth.medium
    @AppStorage("reduceAnimations") private var reduced = false
    @AppStorage("opaquePanels") private var opaque = false
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @Environment(\.accessibilityReduceTransparency) private var systemTransparency
    @State private var loginError = ""
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    @AppStorage("showCompanion") private var companion = true

    var body: some View {
        OBPageContainer {
            PreferenceCard {
                Text("Theme").font(.headline).padding([.top, .horizontal], 16)
                HStack(spacing: 14) {
                    ForEach(Appearance.allCases, id: \.self) { option in
                        Button { theme = option } label: {
                            VStack(spacing: 12) {
                                ThemeSample(theme: option)
                                    .overlay {
                                        if option == theme {
                                            RoundedRectangle(cornerRadius: 13).stroke(.tint, lineWidth: 2).padding(-4)
                                                .transition(.opacity)
                                        }
                                    }
                                Label(option.rawValue, obIcon: option == theme ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(option == theme ? OBColor.accent : Color.primary)
                            }
                            .animation(reduced || systemMotion ? nil : OBMotion.control, value: option == theme)
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(option == theme ? .isSelected : [])
                    }
                }.padding(18)
                Divider().padding(.horizontal)
                OBRow(title: "Workspace tabs", subtitle: "Memory, Skills and Schedule") {
                    OBSegmentedControl(label: "Workspace tabs", options: WorkspaceTabStyle.allCases.map {
                        OBSegmentedOption(value: $0, title: $0.rawValue)
                    }, selection: $tabs)
                }
                Divider().padding(.horizontal)
                OBRow(title: "Transcript width", subtitle: "Maximum width of messages and the composer.") {
                    OBSegmentedControl(label: "Transcript width", options: TranscriptWidth.allCases.map {
                        OBSegmentedOption(value: $0, title: $0.rawValue)
                    }, selection: $width)
                }
                Divider().padding(.horizontal)
                OBRow(title: "Motion", subtitle: systemMotion ? "Reduce Motion is on in macOS." : "Follow macOS or reduce interface animations.") {
                    OBSegmentedControl(label: "Motion", options: [OBSegmentedOption(value: false, title: "System"),
                                                 OBSegmentedOption(value: true, title: "Reduced")], selection: $reduced)
                }
                Divider().padding(.horizontal)
                OBRow(title: "Floating panels", subtitle: systemTransparency
                      ? "Reduce Transparency is on in macOS."
                      : "Use solid backgrounds for the composer, graph controls and notifications.") {
                    OBSegmentedControl(label: "Floating panels", options: [
                        OBSegmentedOption(value: false, title: "System"),
                        OBSegmentedOption(value: true, title: "Opaque")
                    ], selection: $opaque)
                }
            }
            PreferenceCard {
                OBRow(title: "Open at login", subtitle: loginError.isEmpty ? "Closing the window keeps OpenBot running." : loginError) {
                    Toggle("Open at login", isOn: Binding(get: { loginEnabled }, set: { enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                            loginError = SMAppService.mainApp.status == .requiresApproval ? "Approve OpenBot in System Settings → Login Items." : ""
                        } catch { loginError = error.localizedDescription }
                        loginEnabled = SMAppService.mainApp.status == .enabled
                    })).labelsHidden()
                }
                OBRow(title: "Stop background work", subtitle: "Quit OpenBot until its next launch.") {
                    Button("Quit OpenBot") { NSApp.terminate(nil) }
                }
                OBRow(title: "Notch companion", subtitle: "Show agent activity at the top of your screen.") {
                    Toggle("Notch companion", isOn: $companion).labelsHidden()
                }
            }
            Text("Keyboard shortcuts").font(.headline).padding(.leading, 14)
            PreferenceCard {
                shortcut("Settings", "⌘ ,")
                shortcut("Find in the current view", "⌘ F")
                shortcut("Find in the sidebar", "⇧ ⌘ F")
                shortcut("New task, monitor, note or skill", "⌘ N")
                shortcut("New agent", "⇧ ⌘ N")
                shortcut("Background tasks in chat", "⌥ ⌘ I")
                shortcut("Chat", "⌘ 2")
                shortcut("Schedule", "⌘ 3")
                shortcut("Refresh schedule", "⌘ R")
                shortcut("Memory", "⌘ 6")
                shortcut("Skills", "⌘ 7", last: true)
            }
        }
    }
    @ViewBuilder private func shortcut(_ action: String, _ keys: String, last: Bool = false) -> some View {
        OBRow(title: action) { Text(keys).monospaced() }
            .accessibilityElement(children: .combine)
        if !last { Divider().padding(.horizontal) }
    }
}

private struct ThemeSample: View {
    let theme: Appearance
    var body: some View {
        sample(theme == .system ? .light : theme)
            .overlay {
                if theme == .system {
                    sample(.dark).mask {
                        GeometryReader { proxy in
                            Path { path in
                                let w = proxy.size.width, h = proxy.size.height
                                path.addLines([CGPoint(x: w * 0.62, y: 0), CGPoint(x: w, y: 0),
                                               CGPoint(x: w, y: h), CGPoint(x: w * 0.38, y: h)])
                                path.closeSubpath()
                            }
                        }
                    }
                }
            }.clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
    }

    private func sample(_ style: Appearance) -> some View {
        HStack(spacing: 5) {
            VStack(spacing: 5) {
                ForEach(0..<4) { _ in Capsule().fill(.primary.opacity(0.25)).frame(height: 3) }
                Spacer()
            }.padding(4).frame(width: 23).background(.primary.opacity(0.06))
            VStack(alignment: .leading, spacing: 5) {
                Circle().fill(OBColor.accent).frame(width: 7, height: 7)
                Capsule().fill(.orange.opacity(0.48)).frame(width: 29, height: 7).frame(maxWidth: .infinity, alignment: .trailing)
                Capsule().fill(.secondary.opacity(0.24)).frame(height: 5)
                Capsule().fill(.secondary.opacity(0.18)).frame(width: 25, height: 5)
                Spacer(minLength: 0)
                Capsule().fill(.primary.opacity(0.09)).frame(height: 8)
            }.padding(4)
        }
        .frame(height: 66).background(style.canvas(.light))
        .clipShape(.rect(cornerRadius: 6)).shadow(color: .black.opacity(0.16), radius: 3, y: 1)
        .padding(7).background(style.canvas(.light).overlay(.primary.opacity(0.1)))
        .environment(\.colorScheme, style.scheme ?? .light)
    }
}
