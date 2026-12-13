import OpenBotCore
import SwiftUI

struct AvatarEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State var preview: ResidentAgent
    let apply: (ResidentAgent) -> Void
    @State private var prompt = ""
    @State private var message: String?
    @State private var generating = false
    @State private var generation: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 18) {
                AgentFace(agent: preview, size: 92)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Avatar").font(.title2.bold())
                    Picker("Color", selection: $preview.tint) {
                        ForEach(ResidentAgent.Tint.allCases, id: \.self) { tint in
                            Text(tint.chatColorName).tag(tint)
                        }
                    }
                }
                Button("Shuffle", systemImage: "shuffle") {
                    preview.avatarJSON = AvatarGeometry.gallery.randomElement()
                    preview.tint = ResidentAgent.Tint.allCases.randomElement() ?? .pearl
                    message = nil
                }
                .buttonStyle(.glass)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                let choices: [String?] = [nil] + AvatarGeometry.gallery.map(Optional.some)
                ForEach(0..<((choices.count + 5) / 6), id: \.self) { row in
                    GridRow {
                        ForEach(0..<6, id: \.self) { col in
                            let index = row * 6 + col
                            if index < choices.count { option(choices[index]) }
                        }
                    }
                }
            }
            Divider()
            HStack {
                TextField("Describe a character, e.g. a sleepy cactus", text: $prompt)
                    .textFieldStyle(.roundedBorder)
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
                .buttonStyle(.glass)
                .disabled(generating || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text(message ?? "Generate sends your description to the configured model and uses tokens.")
                .font(.callout).foregroundStyle(message == nil ? Color.secondary : OBColor.critical)
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("Paste JSON", systemImage: "doc.on.clipboard") {
                    accept(NSPasteboard.general.string(forType: .string) ?? "")
                }.disabled(generating)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Avatar") {
                    apply(preview)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(generating)
            }
        }
        .padding(24).frame(width: 520)
        .onDisappear { generation?.cancel() }
    }

    private func option(_ json: String?) -> some View {
        var sample = preview
        sample.avatarJSON = json
        let name = json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }?["name"] as? String ?? "Orb"
        return Button {
            preview.avatarJSON = json
            message = nil
        } label: {
            AgentFace(agent: sample, size: 52, live: false).frame(width: 66, height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(preview.avatarJSON == json ? .regular : .identity, in: .rect(cornerRadius: 16))
        .help(name).accessibilityLabel(name)
        .accessibilityAddTraits(preview.avatarJSON == json ? .isSelected : [])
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
