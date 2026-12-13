import OpenBotCore
import SwiftUI

struct PluginsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        OBPageContainer {
            OBPageHeader(
                title: "Plugins",
                subtitle: "Modular capabilities and 24/7 server compatibility"
            ) {
                let activeCount = state.pluginsCatalog.filter { $0.status == .active }.count
                OBStatusBadge(
                    text: "\(activeCount) of \(state.pluginsCatalog.count) Active",
                    color: activeCount > 0 ? OBColor.positive : .secondary
                )
            }

            OBSection(
                "Modular Plugin System",
                footer: "Each plugin declares its 24/7 server mirror status so capabilities can sync to a cloud companion without modifying core agent logic."
            ) {
                ForEach(Array(state.pluginsCatalog.enumerated()), id: \.element.id) { index, plugin in
                    if index > 0 { OBDivider() }

                    HStack(alignment: .top, spacing: 14) {
                        OBImage(name: plugin.iconName, size: 16)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                    .fill(OBColor.surfaceSubtle(scheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                    .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
                            )
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(plugin.name)
                                    .font(.system(size: 13.5, weight: .semibold))

                                OBTag(
                                    text: plugin.status.rawValue,
                                    tint: statusColor(plugin.status)
                                )
                            }

                            Text(plugin.summary)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 5) {
                                OBImage(name: "cloud", size: 11)
                                    .font(.system(size: 11))
                                Text("24/7 Server: \(plugin.serverMirror.rawValue)")
                                    .font(.system(size: 11.5))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                        }

                        Spacer()
                    }
                    .padding(16)
                }
            }
        }
    }

    private func statusColor(_ status: PluginStatus) -> Color {
        switch status {
        case .active: OBColor.positive
        case .disabled: .secondary
        case .planned: OBColor.info
        }
    }
}
