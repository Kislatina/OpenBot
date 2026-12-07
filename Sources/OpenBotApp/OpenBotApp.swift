import SwiftUI

@main
struct OpenBotApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("OpenBot") {
            ContentView()
                .environment(appState)
                .tint(OBColor.accent)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1160, height: 760)
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Save Configuration") {
                    appState.saveConfig()
                }
                .keyboardShortcut("s", modifiers: .command)
            }

            CommandMenu("Navigate") {
                ForEach(SidebarSection.allCases) { section in
                    Button(section.title) {
                        appState.selectedSection = section
                    }
                    .keyboardShortcut(section.shortcutDigit, modifiers: .command)
                }
            }
        }
    }
}
