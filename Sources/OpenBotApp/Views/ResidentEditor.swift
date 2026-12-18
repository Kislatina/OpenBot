import OpenBotCore
import SwiftUI

struct ResidentEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let initial: ResidentAgent
    @State private var draft: ResidentAgent
    @State private var generating = false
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
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    AvatarPanel(preview: $draft, generating: $generating)
                }
                .frame(width: 320)
                .background(.primary.opacity(0.035))
                Divider()
                ScrollView {
                    configuration.padding(24)
                }
            }
            Divider()
            if let error {
                Label(error, obIcon: "exclamationmark.triangle")
                    .padding(.horizontal).padding(.top, 12)
            }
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
                .disabled(generating || (existing && draft == initial) || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal, 22).padding(.vertical, 16)
        }
        .frame(minWidth: 740, idealWidth: 800, minHeight: 470, idealHeight: 590)
        .obDraftEditor(hasChanges: draft != initial)
        .onAppear { nameFocused = true }
        .confirmationDialog("Delete this agent and its local chat?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Agent", role: .destructive) {
                do { try state.deleteResident(draft); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(existing ? "Edit Agent" : "New Agent").font(.title2.weight(.semibold))
            if !existing {
                Menu("Start from a role") {
                    ForEach(ResidentAgent.templates) { template in
                        Button(template.name) {
                            draft.name = template.name
                            draft.instructions = template.instructions
                            draft.scope = template.scope
                            draft.tint = template.tint
                            draft.skillIDs = template.skillIDs
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").fontWeight(.medium)
                TextField("Name", text: $draft.name, prompt: Text("Agent name"))
                    .focused($nameFocused)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Instructions").fontWeight(.medium)
                TextField("Instructions", text: $draft.instructions,
                          prompt: Text("What should this agent do?"), axis: .vertical)
                    .lineLimit(5...10)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Tools") {
                    OBDropdownPicker(label: "Tools", selection: $draft.scope,
                        options: ResidentAgent.Scope.allCases.map { OBDropdownOption(value: $0, title: $0.title) }).fixedSize()
                }
                .onChange(of: draft.scope) { _, newScope in
                    let allowedIDs = Set(
                        state.skills
                            .filter { $0.isCompatible(with: newScope, vmAvailable: true) }
                            .map { $0.id.lowercased() }
                    )
                    draft.skillIDs.removeAll { !allowedIDs.contains($0.lowercased()) }
                }
                if draft.scope.usesVM {
                    Text("Linux commands require the VM and shell access.")
                        .font(.callout).foregroundStyle(OBColor.supportingText)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Model ID").fontWeight(.medium)
                TextField("Model ID", text: $draft.model, prompt: Text(state.config.ai.primaryModel))
                Text("Leave blank to use the primary provider’s default model.")
                    .font(.callout).foregroundStyle(OBColor.supportingText)
            }
            Divider()
            Toggle("Use the last 16 chat messages", isOn: Binding(
                get: { draft.rememberHistory ?? true }, set: { draft.rememberHistory = $0 }))
            Text("Direct replies can send recent messages to the configured model. Delegated tasks exclude chat history.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("Accept tool-free questions from local agents", isOn: Binding(
                get: { draft.acceptsConsultations ?? false }, set: { draft.acceptsConsultations = $0 }))
            if state.config.skillsPlugin.enabled && state.skills.contains(where: \.isEnabled) {
                let compatible = state.skills.filter { $0.isEnabled && $0.isCompatible(with: draft.scope, vmAvailable: true) }
                DisclosureGroup("Skills (\(draft.skillIDs.count))") {
                    if compatible.isEmpty {
                        Text("No enabled skills are compatible with \(draft.scope.title).")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        ForEach(compatible) { skill in
                            Toggle("\(skill.name) (v\(skill.version))", isOn: Binding(
                                get: { draft.skillIDs.contains(skill.id) },
                                set: { enabled in
                                    draft.skillIDs.removeAll { $0 == skill.id }
                                    if enabled { draft.skillIDs.append(skill.id) }
                                }))
                        }
                    }
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
