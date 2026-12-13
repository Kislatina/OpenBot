import OpenBotCore
import SwiftUI

struct ExtensionsHubView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        tabContent.obPageFade(for: state.selectedExtensionTab)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch state.selectedExtensionTab {
        case .catalog: PluginsView()
        case .connectors: PersonalConnectorsView()
        case .socialMedia: SocialMediaView()
        case .documents: DocumentOfficeView()
        }
    }
}
