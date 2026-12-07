import SwiftUI

@main
struct OpenBotApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("OpenBot") {
            ContentView()
                .environment(appState)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1120, height: 740)
    }
}
