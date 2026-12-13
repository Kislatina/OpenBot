import OpenBotCore
import SwiftUI

struct AvatarEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var preview: ResidentAgent
    let apply: (ResidentAgent) -> Void
    @State private var generating = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                AvatarPanel(preview: $preview, generating: $generating)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Avatar") {
                    apply(preview)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(generating)
            }.padding(16)
        }.frame(width: 350, height: 590)
    }
}

struct AvatarPanel: View {
    @Environment(AppState.self) private var state
    @Binding var preview: ResidentAgent
    @Binding var generating: Bool
    @State private var custom = false
    @State private var prompt = ""
    @State private var message: String?
    @State private var generation: Task<Void, Never>?

    private static let choices: [String?] = [nil] + AvatarGeometry.gallery.map(Optional.some)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Avatar").font(.title2.weight(.semibold))
                Spacer()
                Button("Shuffle", systemImage: "shuffle") {
                    preview.avatarJSON = Self.choices.randomElement() ?? nil
                    preview.tint = ResidentAgent.Tint.allCases.randomElement() ?? .pearl
                    message = nil
                }.disabled(generating)
            }
            AgentFace(agent: preview, size: 106)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Avatar preview")
                .accessibilityValue("\(preview.tint.chatColorName) \(shapeName(preview.avatarJSON))")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Color").fontWeight(.medium)
                    Spacer()
                    Text(preview.tint.chatColorName).foregroundStyle(OBColor.supportingText)
                }
                HStack(spacing: 0) {
                    ForEach(ResidentAgent.Tint.allCases, id: \.self) { tint in
                        Button {
                            preview.tint = tint
                        } label: {
                            Circle().fill(tint.chatColor)
                                .frame(width: 24, height: 24)
                                .overlay {
                                    if preview.tint == tint {
                                        Circle().strokeBorder(.primary, lineWidth: 2).padding(-4)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(tint.chatColorName).accessibilityLabel(tint.chatColorName)
                        .accessibilityAddTraits(preview.tint == tint ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Shape").fontWeight(.medium)
                    Spacer()
                    Text(shapeName(preview.avatarJSON)).foregroundStyle(OBColor.supportingText).lineLimit(1)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                    ForEach(Self.choices, id: \.self) { option($0) }
                }
            }
            Divider()
            DisclosureGroup("Custom avatar", isExpanded: $custom) {
                customControls.padding(.top, 8)
            }
        }
        .padding(22)
        .onDisappear { generation?.cancel() }
    }

    private var customControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Description").fontWeight(.medium)
            TextField("Description", text: $prompt, prompt: Text("A sleepy cactus"), axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder).disabled(generating)
            Text("Generate sends this description to your model and uses tokens.")
                .font(.callout).foregroundStyle(OBColor.supportingText).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Paste JSON") {
                    accept(NSPasteboard.general.string(forType: .string) ?? "")
                }.disabled(generating)
                Spacer()
                Button(generating ? "Generating…" : "Generate", systemImage: "sparkles") {
                    generating = true
                    message = nil
                    generation = Task {
                        defer { generating = false }
                        do {
                            let json = try await state.generateAvatar(prompt)
                            try Task.checkCancellation()
                            accept(json)
                        } catch {
                            if !Task.isCancelled { message = error.localizedDescription }
                        }
                    }
                }
                .disabled(generating || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shapeName(_ json: String?) -> String {
        guard let json else { return "Orb" }
        let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        return object?["name"] as? String ?? "Custom"
    }

    private func option(_ json: String?) -> some View {
        var sample = preview
        sample.avatarJSON = json
        let name = shapeName(json)
        let selected = preview.avatarJSON == json
        if !selected { sample.tint = .pearl }
        return Button {
            preview.avatarJSON = json
            message = nil
        } label: {
            AgentFace(agent: sample, size: 32, live: false)
                .grayscale(selected ? 0 : 1)
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, minHeight: 42)
                .contentShape(Rectangle())
                .background(.primary.opacity(selected ? 0.1 : 0.035), in: .rect(cornerRadius: 8))
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .help(name).accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(generating)
    }

    private func accept(_ json: String) {
        guard AvatarGeometry.load(json) != nil else {
            message = "Invalid avatar. Use Open Bot Avatar v1 JSON with a closed outline and eyes inside the shape."
            return
        }
        preview.avatarJSON = json
        message = nil
    }
}
