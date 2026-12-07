import OpenBotCore
import SwiftUI

struct PluginsView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Modular Plugin System")
                        .font(.title3.weight(.semibold))
                    Text("Each plugin is tagged with its compatibility status for a future 24/7 server backend, so features can be mirrored without rewriting the core.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                ForEach(state.pluginsCatalog) { plugin in
                    HStack(alignment: .top, spacing: 16) {
                        Image(systemName: plugin.iconName)
                            .font(.title2)
                            .frame(width: 42, height: 42)
                            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(plugin.name)
                                    .font(.headline)

                                Text(plugin.status.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(statusColor(plugin.status).opacity(0.16), in: Capsule())
                                    .foregroundStyle(statusColor(plugin.status))
                            }

                            Text(plugin.summary)
                                .font(.callout)
                                .foregroundStyle(.secondary)

                            Label("24/7 Server: \(plugin.serverMirror.rawValue)", systemImage: "cloud")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }
                    .padding(16)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(28)
        }
    }

    private func statusColor(_ status: PluginStatus) -> Color {
        switch status {
        case .active: .green
        case .disabled: .secondary
        case .planned: .blue
        }
    }
}
