import OpenBotCore
import SwiftUI

extension FocusedValues {
    @Entry var openWorkspaceSearch: Binding<Bool>?
}

@MainActor @Observable
final class WorkspaceFind {
    var expanded = false
    var caseSensitive = false
    var backwards = false
    var step = 0
    var term = ""

    func move(backwards: Bool) {
        self.backwards = backwards
        step &+= 1
    }

    func query(_ text: String) -> WorkspaceQuery {
        WorkspaceQuery(text, caseSensitive: caseSensitive)
    }
}

private struct ResultCount: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}

extension View {
    func workspaceSearch<Tabs: View, Actions: View, Filters: View>(_ prompt: String, text: Binding<String>, find: WorkspaceFind,
                                     title: String, subtitle: String? = nil,
                                     resultCount: Int? = nil,
                                     @ViewBuilder tabs: () -> Tabs, @ViewBuilder actions: () -> Actions,
                                     @ViewBuilder filters: () -> Filters = { EmptyView() }) -> some View {
        modifier(WorkspaceSearch(prompt: prompt, text: text, find: find, title: title, subtitle: subtitle,
                                 resultCount: resultCount, tabs: tabs(), actions: actions(), filters: filters()))
    }

    func searchResults<ID: Hashable>(_ ids: [ID], current: ID?, select: @escaping (ID) -> Void) -> some View {
        modifier(SearchResults(ids: ids, current: current, select: select))
    }
}

private struct SearchResults<ID: Hashable>: ViewModifier {
    @Environment(WorkspaceFind.self) var find
    let ids: [ID]
    let current: ID?
    let select: (ID) -> Void

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .preference(key: ResultCount.self, value: ids.count)
                .onChange(of: find.step) {
                    if let id = find.query(find.term).adjacent(in: ids, current: current, backwards: find.backwards) {
                        select(id)
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
        }
    }
}

private struct WorkspaceSearch<Tabs: View, Actions: View, Filters: View>: ViewModifier {
    let prompt: String
    @Binding var text: String
    let find: WorkspaceFind
    let title: String
    let subtitle: String?
    let resultCount: Int?
    let tabs: Tabs
    let actions: Actions
    let filters: Filters
    @State private var filterWidth: CGFloat = 0
    @State private var tabWidth: CGFloat = 0
    @State private var actionWidth: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var focusRequest = 0
    @State private var focus = SearchFocus()
    @State private var count = 0
    @OBReducedMotion private var reduced

    func body(content: Content) -> some View {
        content
            .environment(find)
            .onPreferenceChange(ResultCount.self) { count = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .focusedSceneValue(\.openWorkspaceSearch, Binding(get: { find.expanded }, set: { $0 ? open() : close() }))
            .focusedSceneValue(\.findInSidebar, resultCount == nil ? nil : Binding(get: { find.expanded }, set: { $0 ? open() : close() }))
            .toolbar(removing: .title)
            .toolbar {
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { strip }
                    .sharedBackgroundVisibility(.hidden)
            }
            .safeAreaInset(edge: .top, alignment: .trailing, spacing: 0) {
                Group {
                    if filtersBelow && !find.expanded {
                        filters.padding(.trailing, 12).padding(.bottom, 6)
                    } else if separateRow && find.expanded {
                        field.frame(width: 268, height: 36)
                            .glassEffect(.regular, in: .capsule)
                            .padding(.trailing, 12).padding(.bottom, 6)
                            .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
                    }
                }
                .animation(reveal, value: find.expanded)
            }
            .onChange(of: prompt, initial: true) { find.expanded = !text.isEmpty }
            .onChange(of: text, initial: true) {
                find.term = text
                if !text.isEmpty { find.expanded = true }
            }
    }

    // Keep a constant toolbar footprint. AppKit otherwise pushes the entire
    // search item into overflow before SwiftUI can move the picker.
    private var stripWidth: CGFloat { max(1, width - 76) }
    private var available: CGFloat { stripWidth - actionWidth - 36 - 12 }
    private var length: CGFloat { min(268, max(0, available - tabWidth - 7)) }
    private var separateRow: Bool { length < 194 }
    private var filtersOnLeft: Bool {
        filterWidth > 0 && available - tabOrigin - tabWidth < filterWidth + 8
    }
    private var filtersBelow: Bool { filtersOnLeft && tabOrigin < filterWidth + 8 }
    private var inline: Bool { find.expanded && !separateRow }
    private var tabOrigin: CGFloat {
        let centered = (stripWidth - tabWidth) / 2 - 30
        let limit = available - tabWidth - (inline ? length + 7 : 0)
        return max(0, min(centered, limit))
    }

    private var strip: some View {
        ZStack(alignment: .leading) {
            let leadingSpace = tabWidth > 0 ? tabOrigin : available - (inline ? length + 7 : 0)
            let titleWidth = leadingSpace - 8 - (filtersOnLeft && !filtersBelow && !find.expanded ? filterWidth + 6 : 0)
            if titleWidth > 0 {
                ViewThatFits(in: .horizontal) {
                    if let subtitle {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).font(.headline)
                            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(title).font(.headline).padding(.horizontal, 12).frame(height: 36).glassEffect()
                    }
                    Color.clear.frame(width: 0, height: 0)
                }
                .lineLimit(1)
                .frame(width: titleWidth, alignment: .leading)
                // Leave 8 pt of the 24 pt gap after the sidebar toggle.
                .offset(x: -16)
                .transition(.opacity)
            }
            HStack(spacing: 0) { filters }
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { filterWidth = $0 }
                .offset(x: filtersOnLeft ? max(0, tabOrigin - filterWidth - 8) : available - filterWidth)
                .opacity(find.expanded || filtersBelow ? 0 : 1)
                .animation(reveal, value: find.expanded)
                .allowsHitTesting(!find.expanded && !filtersBelow)
                .accessibilityHidden(find.expanded || filtersBelow)
            HStack(spacing: 0) { tabs }
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabWidth = $0 }
                .offset(x: tabOrigin)
                .animation(reveal, value: tabOrigin)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if subtitle == nil { actionGroup }
                searchBar
                if subtitle != nil { actionGroup }
            }
        }
        .frame(width: stripWidth, height: 38)
    }

    private var actionGroup: some View {
        HStack(spacing: 6) { actions }
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { actionWidth = $0 }
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            if !separateRow {
                // AppKit's field editor must never follow an animated zero-width
                // frame. Reveal the surface while its editing bounds stay fixed.
                field
                    .frame(width: length, height: 36)
                    .background {
                        Color.clear
                            .frame(width: find.expanded ? length : 0, height: 36)
                            .glassEffect(.regular, in: .capsule)
                            .frame(width: length, alignment: .trailing)
                            .animation(reveal, value: find.expanded)
                    }
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: find.expanded ? length : 0)
                            .animation(reveal, value: find.expanded)
                    }
                    .opacity(find.expanded ? 1 : 0)
                    .animation(reveal, value: find.expanded)
                    .allowsHitTesting(find.expanded)
                    .accessibilityHidden(!find.expanded)
            }
            Button {
                find.expanded ? close() : open()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 29, height: 29)
                    .background(find.expanded ? Color.primary.opacity(0.14) : .clear, in: .circle)
                    .frame(width: 36, height: 36)
                    .animation(reveal, value: find.expanded)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: .circle)
            .accessibilityLabel(find.expanded ? "Close search" : "Search")
            .help("\(prompt) (⌘F)")
        }
        .fixedSize()
    }

    private var reveal: Animation? {
        reduced ? nil : OBMotion.control
    }

    private func open() {
        focusRequest &+= 1
        find.expanded = true
    }

    private func close() {
        focus.endEditing()
        text = ""
        find.expanded = false
    }

    private var field: some View {
        HStack(spacing: 3) {
            WorkspaceQueryField(prompt: prompt, text: $text, focus: focus, request: find.expanded ? focusRequest : nil,
                                submit: { if canMove { find.move(backwards: false) } }, close: close)
                .frame(minWidth: 48, maxWidth: .infinity)
            Button {
                find.caseSensitive.toggle()
                focusRequest &+= 1
            } label: {
                Text("Aa").font(.system(size: 12, weight: .semibold)).frame(width: 25, height: 26)
                    .foregroundStyle(find.caseSensitive ? Color.accentColor : .secondary)
                    .animation(reveal, value: find.caseSensitive)
            }
            .help("Match case")
            .accessibilityLabel("Match case")
            .accessibilityValue(find.caseSensitive ? "On" : "Off")
            ForEach([true, false], id: \.self) { backwards in
                Button { find.move(backwards: backwards) } label: {
                    Image(systemName: backwards ? "chevron.up" : "chevron.down").frame(width: 23, height: 26)
                }
                .disabled(!canMove)
                .accessibilityLabel(backwards ? "Previous result" : "Next result")
                .help(backwards ? "Previous result" : "Next result")
            }
            Button(action: close) { Image(systemName: "xmark").frame(width: 24, height: 26) }
                .accessibilityLabel("Close search").help("Close search (Esc)")
        }
        .buttonStyle(.plain)
        .padding(.leading, 14)
        .padding(.trailing, 7)
    }

    private var canMove: Bool { !find.query(text).text.isEmpty && (resultCount ?? count) > 0 }
}

@MainActor private final class SearchFocus {
    weak var field: NSTextField?

    func endEditing() {
        guard let field, field.currentEditor() != nil else { return }
        field.window?.makeFirstResponder(nil)
    }
}

/// Toolbar items live in a separate hosting view. Request focus from the field's own window.
private struct WorkspaceQueryField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let focus: SearchFocus
    let request: Int?
    let submit: () -> Void
    let close: () -> Void

    final class Field: NSTextField, NSTextFieldDelegate {
        var owner: WorkspaceQueryField?
        var lastRequest: Int?
        var pendingRequest: Int?
        override var acceptsFirstResponder: Bool { owner?.request != nil && super.acceptsFirstResponder }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { requestFocus() }
        }

        func requestFocus() {
            guard let request = owner?.request, lastRequest != request, pendingRequest != request else { return }
            pendingRequest = request
            DispatchQueue.main.async { [weak self] in
                guard let self, pendingRequest == request else { return }
                pendingRequest = nil
                guard let window, owner?.request == request, lastRequest != request else { return }
                lastRequest = request
                if currentEditor() == nil && !window.makeFirstResponder(self) { lastRequest = nil }
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            owner?.text = stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.cancelOperation(_:)): owner?.close()
            case #selector(NSResponder.insertNewline(_:)): owner?.submit()
            default: return false
            }
            return true
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = field
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.owner = self
        focus.field = field
        if field.placeholderString == nil { field.placeholderString = "Search" }
        field.setAccessibilityLabel(prompt)
        if field.stringValue != text { field.stringValue = text }
        if request == nil { field.lastRequest = nil; field.pendingRequest = nil }
        field.requestFocus()
    }
}

extension View {
    func workspaceActions() -> some View {
        labelStyle(.iconOnly)
            .buttonStyle(WorkspaceActionStyle())
            .padding(.horizontal, 5)
            .frame(height: 36)
            .glassEffect(.regular, in: .capsule)
    }
}

private struct WorkspaceActionStyle: ButtonStyle {
    @OBReducedMotion private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: 32, height: 30)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(reduced ? nil : OBMotion.press, value: configuration.isPressed)
    }
}
