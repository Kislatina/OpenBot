import SwiftUI

extension FocusedValues {
    @Entry var openWorkspaceSearch: Binding<Bool>?
}

extension View {
    func workspaceSearch<Tabs: View>(_ prompt: String, text: Binding<String>?, inlineAt: CGFloat,
                                     submit: @escaping () -> Void = {},
                                     @ViewBuilder tabs: () -> Tabs) -> some View {
        modifier(WorkspaceSearch(prompt: prompt, text: text, inlineAt: inlineAt, submit: submit, tabs: tabs()))
    }
}

private struct WorkspaceSearch<Tabs: View>: ViewModifier {
    let prompt: String
    let text: Binding<String>?
    let inlineAt: CGFloat
    let submit: () -> Void
    let tabs: Tabs
    @State private var width: CGFloat = 0
    @State private var expanded = false
    @FocusState private var focused: Bool
    @OBReducedMotion private var reduced

    private var inline: Bool { width >= inlineAt }
    private var animation: Animation? { reduced ? nil : .smooth(duration: 0.3) }
    private var showing: Bool { expanded && text != nil }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .focusedSceneValue(\.openWorkspaceSearch, text == nil ? nil : searchRequest)
            .toolbar { workspaceToolbar }
            .safeAreaInset(edge: .top, spacing: 0) {
                if showing, !inline, let text {
                    field(text)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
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
                if inline, let text {
                    let fieldWidth = min(320, 208 + width - inlineAt)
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
        if text != nil && !showing {
            ToolbarItem(placement: .primaryAction) {
                Button("Search", systemImage: "magnifyingglass", action: open)
                    .help("\(prompt) (⌘F)")
            }
        }
    }

    private func open() {
        withAnimation(animation) { expanded = true }
        focused = true
    }

    private func close() {
        focused = false
        text?.wrappedValue = ""
        withAnimation(animation) { expanded = false }
    }

    private func field(_ query: Binding<String>) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand(perform: close)
                .task(id: showing) {
                    if showing {
                        await Task.yield()
                        if !Task.isCancelled { focused = true }
                    }
                }
            Button("Close search", systemImage: "xmark", action: close)
                .buttonStyle(.plain).labelStyle(.iconOnly).help("Close search (Esc)")
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .glassEffect(.regular, in: .capsule)
    }
}
