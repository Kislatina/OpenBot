import SwiftUI

struct ScheduleGlassMenu<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = .secondary
    var width: CGFloat = 255
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 14, weight: .medium))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .fixedSize()
        .popover(isPresented: $expanded, arrowEdge: .bottom) {
            VStack(spacing: 0) { content() }
                .padding(7)
                .frame(width: width)
                .focusSection()
                .onExitCommand { expanded = false }
        }
    }
}

struct ScheduleMenuRow: View {
    let title: String
    var symbol: String?
    var checked: Bool = false
    var role: ButtonRole?
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    var body: some View {
        Button(role: role) {
            dismiss()
            action()
        } label: {
            HStack(spacing: 9) {
                if let symbol {
                    Image(systemName: symbol)
                        .frame(width: 19)
                        .foregroundStyle(checked ? Color.accentColor : .secondary)
                }
                Text(title)
                Spacer(minLength: 4)
                if checked {
                    Image(systemName: "checkmark").bold().foregroundStyle(Color.accentColor)
                }
            }
            .font(.system(size: 14))
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.accentColor.opacity(hovered && enabled ? 0.22 : checked ? 0.13 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

struct ScheduleFilterMenu<Filter: CaseIterable & RawRepresentable & Hashable>: View
where Filter.RawValue == String {
    let label: String
    @Binding var selection: Filter

    var body: some View {
        ScheduleGlassMenu(title: selection.rawValue, symbol: "line.3.horizontal.decrease", width: 176) {
            ForEach(Array(Filter.allCases), id: \.self) { filter in
                ScheduleMenuRow(title: filter.rawValue, checked: selection == filter) {
                    selection = filter
                }
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(selection.rawValue)
    }
}
