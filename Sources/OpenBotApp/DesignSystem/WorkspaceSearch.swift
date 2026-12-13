import SwiftUI

extension FocusedValues {
    @Entry var openWorkspaceSearch: Binding<Bool>?
}

extension View {
    func workspaceSearch<Tabs: View>(_ prompt: String, text: Binding<String>?, inlineAt: CGFloat,
                                     presentation: Binding<Bool>? = nil, trailing: Bool = false, submit: @escaping () -> Void = {},
                                     @ViewBuilder tabs: () -> Tabs) -> some View {
        modifier(WorkspaceSearch(prompt: prompt, text: text, inlineAt: inlineAt, presentation: presentation, trailing: trailing, submit: submit, tabs: tabs()))
    }
}

private struct WorkspaceSearch<Tabs: View>: ViewModifier {
    let prompt: String
    let text: Binding<String>?
    let inlineAt: CGFloat
    let presentation: Binding<Bool>?
    let trailing: Bool
    let submit: () -> Void
    let tabs: Tabs
    @State private var width: CGFloat = 0
    @State private var localPresentation = false
    private var expanded: Bool {
        get { presentation?.wrappedValue ?? localPresentation }
        nonmutating set {
            if let presentation { presentation.wrappedValue = newValue }
            else { localPresentation = newValue }
        }
    }
    @State private var focusRequest = 0
    @OBReducedMotion private var reduced

        private var animation: Animation? { reduced ? nil : .smooth(duration: 0.3) }
    private var showing: Bool { expanded && text != nil }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .focusedSceneValue(\.openWorkspaceSearch, text == nil ? nil : searchRequest)
            .toolbar { workspaceToolbar }
            .onChange(of: prompt, initial: true) { expanded = !(text?.wrappedValue.isEmpty ?? true) }
            .onChange(of: text?.wrappedValue) {
                if text?.wrappedValue.isEmpty == false { expanded = true }
            }
    }

    private var searchRequest: Binding<Bool> {
        Binding(get: { showing }, set: { if $0 { open() } else { close() } })
    }

    @ToolbarContentBuilder private var workspaceToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 0) {
                tabs.layoutPriority(1)
                if !trailing, let text {
                    let fieldWidth = min(320, max(150, 180 + width - inlineAt))
                    field(text)
                        .frame(width: fieldWidth)
                        .frame(width: showing ? fieldWidth : 0, alignment: .trailing)
                        .clipped()
                        .opacity(showing ? 1 : 0)
                        .padding(.leading, showing ? 10 : 0)
                        .disabled(!showing)
                        .accessibilityHidden(!showing)
                }
            }
            .animation(animation, value: showing)
        }
        .sharedBackgroundVisibility(.hidden)
        if trailing, let text {
            ToolbarItem(placement: .primaryAction) {
                field(text)
                    .frame(width: 300)
                    .frame(width: showing ? 300 : 0, alignment: .trailing)
                    .clipped()
                    .opacity(showing ? 1 : 0)
                    .disabled(!showing)
                    .accessibilityHidden(!showing)
                    .animation(animation, value: showing)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if presentation == nil && text != nil && !showing {
            ToolbarItem(placement: .primaryAction) {
                Button("Search", systemImage: "magnifyingglass", action: open)
                    .help("\(prompt) (⌘F)")
            }
        }
    }

    private func open() {
        focusRequest &+= 1
        withAnimation(animation) { expanded = true }
    }

    private func close() {
        text?.wrappedValue = ""
        withAnimation(animation) { expanded = false }
    }

    private func field(_ query: Binding<String>) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            WorkspaceQueryField(prompt: prompt, text: query, request: showing ? focusRequest : nil,
                                submit: submit, close: close)
            Button("Close search", systemImage: "xmark", action: close)
                .buttonStyle(.plain).labelStyle(.iconOnly).help("Close search (Esc)")
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .glassEffect(.regular, in: .capsule)
    }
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
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        if field.stringValue != text { field.stringValue = text }
        field.isEnabled = request != nil
        if request == nil { field.lastRequest = nil }
        field.requestFocus()
    }
}
