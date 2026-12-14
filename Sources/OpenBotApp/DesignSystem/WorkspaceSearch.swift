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
    func workspaceSearch<Tabs: View>(_ prompt: String, text: Binding<String>, find: WorkspaceFind,
                                     resultCount: Int? = nil,
                                     @ViewBuilder tabs: () -> Tabs) -> some View {
        modifier(WorkspaceSearch(prompt: prompt, text: text, find: find, resultCount: resultCount, tabs: tabs()))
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

private struct WorkspaceSearch<Tabs: View>: ViewModifier {
    let prompt: String
    @Binding var text: String
    let find: WorkspaceFind
    let resultCount: Int?
    let tabs: Tabs
    @State private var width: CGFloat = 0
    @State private var focusRequest = 0
    @State private var count = 0
    @OBReducedMotion private var reduced

    func body(content: Content) -> some View {
        content
            .environment(find)
            .onPreferenceChange(ResultCount.self) { count = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .focusedSceneValue(\.openWorkspaceSearch, Binding(get: { find.expanded }, set: { $0 ? open() : close() }))
            .focusedSceneValue(\.findInSidebar, resultCount == nil ? nil : Binding(get: { find.expanded }, set: { $0 ? open() : close() }))
            .toolbar {
                ToolbarItem(placement: .principal) { tabs }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .primaryAction) { searchBar }
                    .sharedBackgroundVisibility(.hidden)
            }
            .onChange(of: prompt, initial: true) { find.expanded = !text.isEmpty }
            .onChange(of: text, initial: true) {
                find.term = text
                if !text.isEmpty { find.expanded = true }
            }
    }

    private var searchBar: some View {
        let length = min(268, max(202, width - 530))
        return GlassEffectContainer(spacing: 5) {
            HStack(spacing: 0) {
                field
                    .frame(width: length, height: 36)
                    .frame(width: find.expanded ? length : 0, alignment: .leading)
                    .clipped()
                    .glassEffect(.regular, in: .capsule)
                    .padding(.trailing, find.expanded ? 7 : 0)
                    .disabled(!find.expanded)
                    .accessibilityHidden(!find.expanded)
                    .animation(reduced ? nil : .timingCurve(0.25, 0, 0.3, 1, duration: 0.17), value: find.expanded)
                Button {
                    find.expanded ? close() : open()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 29, height: 29)
                        .background(find.expanded ? Color.primary.opacity(0.14) : .clear, in: .circle)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular, in: .circle)
                .accessibilityLabel(find.expanded ? "Close search" : "Search")
                .help("\(prompt) (⌘F)")
            }
        }
        .fixedSize()
        .animation(reduced ? nil : .smooth(duration: 0.35), value: find.expanded)
    }

    private func open() {
        focusRequest &+= 1
        find.expanded = true
    }

    private func close() {
        text = ""
        find.expanded = false
    }

    private var field: some View {
        HStack(spacing: 3) {
            WorkspaceQueryField(prompt: prompt, text: $text, request: find.expanded ? focusRequest : nil,
                                submit: { if canMove { find.move(backwards: false) } }, close: close)
                .frame(minWidth: 48, maxWidth: .infinity)
            Button {
                find.caseSensitive.toggle()
                focusRequest &+= 1
            } label: {
                Text("Aa").font(.system(size: 12, weight: .semibold)).frame(width: 25, height: 26)
                    .foregroundStyle(find.caseSensitive ? Color.accentColor : .secondary)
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

/// Toolbar items live in a separate hosting view. Request focus from the field's own window.
private struct WorkspaceQueryField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let request: Int?
    let submit: () -> Void
    let close: () -> Void

    final class Field: NSTextField, NSTextFieldDelegate {
        var owner: WorkspaceQueryField?
        var lastRequest: Int?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { requestFocus() }
        }

        func requestFocus() {
            guard let request = owner?.request, lastRequest != request else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, owner?.request == request, lastRequest != request else { return }
                if window.makeFirstResponder(self) { lastRequest = request }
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
        field.placeholderString = "Search"
        field.setAccessibilityLabel(prompt)
        if field.stringValue != text { field.stringValue = text }
        field.isEnabled = request != nil
        if request == nil { field.lastRequest = nil }
        field.requestFocus()
    }
}
