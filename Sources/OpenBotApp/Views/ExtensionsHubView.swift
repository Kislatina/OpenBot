import OpenBotCore
import SwiftUI

struct ExtensionsHubView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var bindableState = state
        let activeCount = state.pluginsCatalog.filter { $0.status == .active }.count

        return VStack(spacing: 0) {
            OBWorkspaceHeader(
                icon: "puzzlepiece.extension.fill",
                iconTint: activeCount > 0 ? OBColor.positive : nil,
                title: "Extensions",
                badge: "\(activeCount)/\(state.pluginsCatalog.count) active",
                subtitle: "Connectors, Social Media, PDF & Word Office, and modular plugins"
            ) {
                Picker("Extensions Section", selection: $bindableState.selectedExtensionTab) {
                    ForEach(ExtensionTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
            }

            Group {
                switch state.selectedExtensionTab {
                case .catalog:
                    PluginsView()
                case .connectors:
                    PersonalConnectorsView()
                case .socialMedia:
                    SocialMediaView()
                case .documents:
                    DocumentOfficeView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OBColor.canvas(scheme))
    }
}
