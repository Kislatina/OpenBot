import OpenBotCore
import SwiftUI

struct ExtensionsHubView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var bindableState = state

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Extensions Section", selection: $bindableState.selectedExtensionTab) {
                    ForEach(ExtensionTab.allCases) { tab in
                        Label(tab.title, systemImage: tab.systemImage).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 460)

                Spacer()

                let activeCount = state.pluginsCatalog.filter { $0.status == .active }.count
                OBStatusBadge(
                    text: "\(activeCount) of \(state.pluginsCatalog.count) Active",
                    color: activeCount > 0 ? OBColor.positive : .secondary
                )
            }
            .padding(.horizontal, OBSpace.pagePadding)
            .padding(.vertical, 12)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)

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
