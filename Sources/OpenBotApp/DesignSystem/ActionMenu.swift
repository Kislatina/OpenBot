import SwiftUI

extension View {
    func obPopover<Panel: View>(isPresented: Binding<Bool>, @ViewBuilder panel: @escaping () -> Panel) -> some View {
        popover(isPresented: isPresented, arrowEdge: .bottom) {
            panel()
                .focusSection()
                .onExitCommand { isPresented.wrappedValue = false }
        }
    }
}

/// A plain trigger keeps the workspace tint out of the button's background.
struct OBActionMenu<Content: View, Trigger: View>: View {
    @State private var expanded = false
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    var width: CGFloat = 264
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Trigger

    var body: some View {
        Button { expanded.toggle() } label: {
            label()
                .contentShape(Rectangle())
                .background(.primary.opacity(enabled && (expanded || hovered) ? 0.1 : 0), in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .obPopover(isPresented: $expanded) {
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(width: width)
            .frame(maxHeight: 420)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .buttonStyle(OBMenuActionStyle(expanded: $expanded))
            .toggleStyle(OBMenuToggleStyle())
            .labelStyle(.titleAndIcon)
            .controlSize(.regular)
            .font(.system(size: 13))
            .foregroundStyle(.primary)
            .padding(7)
    }
}

extension OBActionMenu where Trigger == Label<Text, OBImage> {
    init(_ title: String, obIcon: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Label(title, obIcon: obIcon) }
    }
}

private struct OBMenuActionStyle: PrimitiveButtonStyle {
    @Binding var expanded: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            expanded = false
            configuration.trigger()
        } label: {
            configuration.label
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(minHeight: 31)
                .contentShape(Rectangle())
        }
        .buttonStyle(OBMenuHighlight())
        .accessibilityAction {
            expanded = false
            configuration.trigger()
        }
    }
}

private struct OBMenuHighlight: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
            .background(.primary.opacity(configuration.isPressed ? 0.18 : hovered && enabled ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}

private struct OBMenuToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer(minLength: 6)
                if configuration.isOn { Image(systemName: "checkmark").bold() }
            }
        }
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

struct OBMenuHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct OBMenuChoice: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let checked: Bool
    let action: () -> Void

    var body: some View {
        Button {
            dismiss()
            action()
        } label: {
            HStack {
                Text(title).lineLimit(3)
                Spacer(minLength: 6)
                if checked { Image(systemName: "checkmark").bold() }
            }
        }
        .background(.primary.opacity(checked ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

extension OBActionMenu where Trigger == Label<Text, Image> {
    init(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
}
