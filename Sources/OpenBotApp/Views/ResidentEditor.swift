import OpenBotCore
import SwiftUI

struct ResidentEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let initial: ResidentAgent
    @State private var draft: ResidentAgent
    @State private var confirmDelete = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    init(draft: ResidentAgent) {
        initial = draft
        _draft = State(initialValue: draft)
    }

    private var existing: Bool { state.residents.contains { $0.id == draft.id } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ChatCharacter(agent: draft, size: 68, active: true)
                VStack(alignment: .leading, spacing: 9) {
                    TextField("Agent name", text: $draft.name)
                        .font(.title2.weight(.semibold)).textFieldStyle(.plain)
                        .focused($nameFocused)
                    HStack(spacing: 10) {
                        ForEach(ResidentAgent.Tint.allCases, id: \.self) { tint in
                            Button { draft.tint = tint } label: {
                                Circle().fill(tint.chatColor).frame(width: 19, height: 19)
                                    .overlay {
                                        if draft.tint == tint {
                                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black)
                                        }
                                    }
                            }.buttonStyle(.plain).accessibilityLabel(tint.chatColorName)
                                .accessibilityAddTraits(draft.tint == tint ? .isSelected : [])
                        }
                    }
                }
            }.padding(.horizontal, 24).padding(.top, 14)
            if !existing {
                HStack(spacing: 10) {
                    Text("Start from").foregroundStyle(.secondary)
                    ForEach(ResidentAgent.presets, id: \.name) { preset in
                        Button {
                            draft = preset
                            if state.residents.contains(where: { $0.name.lowercased() == preset.name.lowercased() }) {
                                draft.name = ""
                            }
                        } label: {
                            HStack {
                                ChatCharacter(agent: preset, size: 17)
                                Text(preset.name)
                            }.padding(.horizontal, 8).frame(height: 30)
                        }.buttonStyle(WorkspaceHoverButton()).background(.quaternary, in: Capsule())
                            .help(preset.instructions)
                    }
                    Spacer()
                }.padding(.horizontal, 24).padding(.top, 16)
            }
            Form {
                Section {
                    Picker("Tools", selection: $draft.scope) {
                        ForEach(ResidentAgent.Scope.allCases, id: \.self) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    TextField("Model ID", text: $draft.model, prompt: Text(state.config.ai.primaryModel))
                } footer: {
                    Text("Uses the primary provider. Leave the model empty to follow its default. Linux commands require the VM and shell access.")
                }
                Section("Instructions") {
                    TextField("What should this agent do?", text: $draft.instructions, axis: .vertical)
                        .labelsHidden().lineLimit(4...8)
                }
                if state.config.skillsPlugin.enabled && state.skills.contains(where: \.isEnabled) {
                    DisclosureGroup("Skills (\(draft.skillIDs.count))") {
                        ForEach(state.skills.filter(\.isEnabled)) { skill in
                            Toggle(skill.name, isOn: Binding(
                                get: { draft.skillIDs.contains(skill.id) },
                                set: { enabled in
                                    draft.skillIDs.removeAll { $0 == skill.id }
                                    if enabled { draft.skillIDs.append(skill.id) }
                                }))
                        }
                    }
                }
            }.formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).padding(.horizontal) }
            HStack {
                if existing {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .disabled(state.activeRun(for: draft) != nil)
                }
                Spacer()
                OBDraftCancelButton()
                Button(existing ? "Save" : "Create Agent") {
                    do { try state.saveResident(draft); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft == initial || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(20)
        }
        .frame(minWidth: 460, idealWidth: 500, minHeight: 450, idealHeight: 560)
        .obDraftEditor(hasChanges: draft != initial)
        .onAppear { nameFocused = true }
        .confirmationDialog("Delete this agent and its local chat?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Agent", role: .destructive) {
                do { try state.deleteResident(draft); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}
