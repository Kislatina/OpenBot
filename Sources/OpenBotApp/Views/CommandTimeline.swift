import OpenBotCore
import SwiftUI

struct CommandTimeline: View {
    let steps: [DirectChatToolStep]
    let compact: Bool
    let onInspectSubagent: (String) -> Void
    @OBReducedMotion private var reduceMotion
    @State private var expanded = true

    private var summary: String {
        let failures = steps.count { $0.status == .failed }
        if steps.contains(where: { $0.status == .awaitingApproval }) { return "Approval needed" }
        if steps.contains(where: { $0.status == .running }) {
            return failures > 0 ? "Running · \(failures) failed" : "Running"
        }
        if failures > 0 { return "\(failures) failed" }
        return "Completed"
    }

    var body: some View {
        VStack(spacing: 0) {
            if steps.count > 1 {
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        OBImage(name: "terminal").accessibilityHidden(true)
                        Text("Commands").fontWeight(.semibold)
                        Text("\(steps.count)").monospacedDigit()
                            .padding(.horizontal, 6).background(.quaternary, in: Capsule())
                        Spacer(minLength: 4)
                        Text(summary).foregroundStyle(.secondary)
                        OBImage(name: "chevron.right", size: 11).font(.caption.weight(.medium))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .font(.callout)
                    .padding(.horizontal, 12).padding(.vertical, compact ? 7 : 10)
                    .background(.quaternary.opacity(0.35))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            }
            if expanded || steps.count == 1 {
                ForEach(steps) { step in
                    CommandRow(step: step, compact: compact, onInspectSubagent: onInspectSubagent)
                        .transition(.opacity)
                }
            }
        }
        .background(.quaternary.opacity(0.22))
        .clipShape(.rect(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.separator.opacity(0.45), lineWidth: 0.6))
        .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: steps.count)
    }
}

private struct CommandRow: View {
    let step: DirectChatToolStep
    let compact: Bool
    let onInspectSubagent: (String) -> Void
    @OBReducedMotion private var reduceMotion
    @State private var expanded = false
    @State private var hovered = false

    private var title: String {
        switch step.toolName {
        case "HOST_EXEC": "Run on Mac"
        case "VM_EXEC": "Run in VM"
        case "MEMORY_READ": "Read memory"
        case "MEMORY_SEARCH": "Search memory"
        case "MEMORY_SAVE": "Save memory"
        case "SESSION_SEARCH": "Search history"
        case "PRIMARY_TG": "Telegram"
        case "WEB_SEARCH": "Search web"
        default: step.toolName.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private var preview: String {
        let raw = step.inputSummary
        if raw.first == "{", let fields = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
            let keys = ["action", "command", "query", "title", "chat", "url", "path", "task"]
            let values = keys.compactMap { fields[$0] as? String }.filter { !$0.isEmpty }
            if !values.isEmpty { return values.joined(separator: " · ") }
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
    }

    private var status: (name: String, symbol: String, color: Color) {
        switch step.status {
        case .running: ("Running", "ellipsis.circle", OBColor.accent)
        case .succeeded: ("Completed", "checkmark.circle.fill", OBColor.positive)
        case .failed: ("Failed", "exclamationmark.circle.fill", OBColor.critical)
        case .awaitingApproval: ("Approval needed", "lock.fill", OBColor.warning)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 9) {
                        OBImage(name: status.symbol)
                            .foregroundStyle(status.color)
                            .symbolEffect(.pulse, isActive: step.status == .running && !reduceMotion)
                            .frame(width: 18)
                            .help(status.name)
                            .accessibilityLabel(status.name)
                        Text(title).font(.callout.weight(.medium)).lineLimit(1).layoutPriority(1)
                        Text(preview).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if let duration = step.durationSeconds {
                            Text(String(format: "%.1fs", duration))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .fixedSize()
                        }
                        OBImage(name: "chevron.right", size: 11).font(.caption)
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .padding(.vertical, compact ? 6 : 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if let id = step.subagentID {
                    Button("Inspect") { onInspectSubagent(id) }.controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .background(.quaternary.opacity(hovered ? 0.55 : 0))
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)

            if expanded {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        OBImage(name: "chevron.left.forwardslash.chevron.right", size: 11).accessibilityHidden(true)
                        Text(step.toolName).font(.caption.monospaced()).textSelection(.enabled)
                        Spacer()
                        Text(status.name).font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    if !step.inputSummary.isEmpty { detail("Input", step.inputSummary) }
                    if let output = step.outputSummary, !output.isEmpty {
                        detail(step.status == .failed ? "Error" : "Output", output)
                    }
                }
                .padding(.horizontal, 13).padding(.top, 3).padding(.bottom, 12)
                .transition(.opacity)
            }
        }
    }

    private func detail(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.caption.weight(.semibold))
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    OBImage(name: "doc.on.doc").frame(width: 22, height: 20)
                }
                .buttonStyle(.plain).help("Copy \(label.lowercased())")
                .accessibilityLabel("Copy \(label.lowercased())")
            }
            .foregroundStyle(.secondary)
            Text(verbatim: text).font(.callout.monospaced()).lineSpacing(2)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(.background.opacity(0.65), in: .rect(cornerRadius: 10))
    }
}
