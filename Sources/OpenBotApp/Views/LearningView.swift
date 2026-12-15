import OpenBotCore
import SwiftUI

struct LearningView: View {
    @Environment(AppState.self) private var state
    @State private var identity = LearningRegistry.chief
    let search: String
    private var registry: LearningRegistry { state.learning }

    private func perform(_ action: () throws -> Void) {
        do { try action(); state.skillsStatusMessage = nil }
        catch { state.skillsStatusMessage = error.localizedDescription }
    }

    var body: some View {
        @Bindable var settings = state
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Local methods").font(.title2.bold())
                    Spacer()
                    Picker("Agent", selection: $identity) {
                        Text("Chief").tag(LearningRegistry.chief)
                        Text("Temporary workers").tag(LearningRegistry.temporary)
                        ForEach(state.residents) { Text($0.name).tag($0.chatID) }
                    }.fixedSize()
                }
                Toggle("Learn after two exact matches", isOn: $settings.config.skillsPlugin.autoReflectSkillsEnabled)
                    .disabled(!state.config.skillsPlugin.allowAgentSelfCreateSkills)
                Text("Start a message with sort, unique, reverse, checklist, numbered, deduplicate, actions or groceries. Put each item on a new line. Learning keeps only the operation and match count. Local tests use no model tokens or paid API calls.")
                    .foregroundStyle(.secondary)
                if let failure = registry.failure { Text(failure).foregroundStyle(.red) }
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Public methods").font(.headline)
                        Text("Offline catalog of local adaptations. Add a candidate to inspect and test it before enabling it.")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 208), alignment: .leading)], alignment: .leading) {
                            ForEach(LearningRegistry.catalog.filter { search.isEmpty || ($0.title + $0.rawValue).localizedCaseInsensitiveContains(search) }, id: \.self) { method in
                                Button(method.title) {
                                    perform { _ = try registry.discover(method.rawValue, as: identity) }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
                ForEach(registry.recipes.filter { search.isEmpty || ($0.source + $0.method.title + $0.declaration).localizedCaseInsensitiveContains(search) }) { item in
                    row(item)
                    Divider()
                }
                DisclosureGroup("Decision history (\(registry.decisions.count))") {
                    ForEach(Array(registry.decisions.enumerated()), id: \.offset) { _, event in
                        Text(event).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    }.textSelection(.enabled)
                }
            }.padding(22)
        }
    }

    private func row(_ item: LearnedRecipe) -> some View {
        let active = item.enabledFor.contains(identity)
        let rollback = registry.recipes.contains { $0.method == item.method && $0.revision > item.revision && $0.enabledFor.contains(identity) }
        return HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(item.method.title) · v\(item.revision)").font(.headline)
                Text(item.declaration).font(.body.monospaced())
                if let example = item.method.example { Text(example).font(.callout) }
                Text(item.source).textSelection(.enabled).foregroundStyle(.secondary)
                if let time = item.verifiedMS {
                    Text("3/3 passed · \(time, specifier: "%.3f") ms · No tools").font(.callout)
                } else {
                    Text("Untrusted candidate").foregroundStyle(.orange)
                }
            }
            Spacer()
            if item.verifiedMS == nil {
                Button("Verify") { perform { try registry.verify(item.id) } }
            } else {
                Button(active ? "Disable" : rollback ? "Roll Back" : "Enable") {
                    perform { try registry.set(item.id, for: identity, enabled: !active) }
                }
            }
        }
    }
}
