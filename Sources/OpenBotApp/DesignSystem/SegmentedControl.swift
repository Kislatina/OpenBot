import SwiftUI

enum WorkspaceTabStyle: String, CaseIterable {
    case both = "Icons & Text"
    case text = "Text"
    case icons = "Icons"
}

struct OBSegmentedControl<Selection: Hashable>: View {
    let label: String
    let options: [OBSegmentedOption<Selection>]
    @Binding var selection: Selection
    var miniature = false
    @AppStorage("workspaceTabStyle") private var style = WorkspaceTabStyle.both
    @Namespace private var track
    @OBReducedMotion private var reduced
    @OBOpaquePanels private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.layoutDirection) private var direction
    @FocusState private var focused: Selection?
    @State private var hovered: Selection?

    // A computed toolbar binding can refresh outside the original click transaction.
    // Keep the visual selection local, just as for a State-backed workspace tab.
    @State private var displayedSelection: Selection?

    private var workspace: Bool { options.allSatisfy { $0.icon != nil } }
    private var presentation: WorkspaceTabStyle { workspace ? style : .text }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(options) { option in
                    segment(option)
                }
            }
            .background {
                // A single persistent lens moves behind stationary, full-width labels.
                Capsule(style: .circular)
                    .fill(Color.accentColor)
                    .overlay(Capsule(style: .circular).stroke(.white.opacity(0.2), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    .matchedGeometryEffect(id: displayedSelection ?? selection, in: track, isSource: false)
                    .allowsHitTesting(false)
            }
            .padding(miniature ? 2 : 3)
            .background {
                if opaque {
                    Capsule(style: .circular).fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    Capsule(style: .circular).fill(.regularMaterial)
                }
            }
            .overlay(Capsule(style: .circular).stroke(.primary.opacity(scheme == .dark ? 0.15 : 0.1), lineWidth: 0.8))
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)

            Picker(label, selection: $selection) {
                ForEach(options) { Text($0.displayName).tag($0.value) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .opacity(enabled ? 1 : 0.55)
        .onChange(of: selection, initial: true) { _, value in
            let animate = !reduced && displayedSelection.map { previous in
                options.contains { $0.value == previous }
            } == true
            withAnimation(animate ? OBMotion.control : nil) {
                displayedSelection = value
            }
        }
    }

    private func segment(_ option: OBSegmentedOption<Selection>) -> some View {
        let active = (displayedSelection ?? selection) == option.value
        let over = hovered == option.value && enabled
        return Button {
            selection = option.value
        } label: {
            HStack(spacing: 6) {
                if let icon = option.icon, presentation != .text {
                    OBIconView(icon: icon, size: 16, strokeWidth: 1.35, isHovered: over && !reduced)
                }
                if presentation != .icons {
                    Text(option.displayName).font(.system(size: miniature ? 10 : 13, weight: .medium))
                }
            }
            .foregroundStyle(active ? Color.white : Color.primary.opacity(over ? 1 : 0.82))
            .padding(.horizontal, miniature ? 6 : workspace ? 12 : 11)
            .frame(height: miniature ? 16 : workspace ? 29 : 26)
            .background(.primary.opacity(over && !active ? 0.07 : 0), in: Capsule(style: .circular))
            .contentShape(Capsule(style: .circular))
            .animation(reduced ? nil : OBMotion.hover, value: over)
        }
        .buttonStyle(.plain)
        .focused($focused, equals: option.value)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard let index = options.firstIndex(where: { $0.value == option.value }) else { return .ignored }
            let forward = (key.key == .rightArrow) == (direction == .leftToRight)
            let next = index + (forward ? 1 : -1)
            guard options.indices.contains(next) else { return .handled }
            selection = options[next].value
            focused = selection
            return .handled
        }
        .onHover { inside in
            if inside { hovered = option.value }
            else if over { hovered = nil }
        }
        .help(option.displayName)
        .accessibilityLabel(option.displayName)
        .accessibilityAddTraits(selection == option.value ? .isSelected : [])
        .matchedGeometryEffect(id: option.value, in: track)
    }
}
