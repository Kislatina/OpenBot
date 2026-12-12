import SwiftUI

@main
struct OpenBotApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        Window("OpenBot", id: "main") {
            ContentView()
                .environment(appState)
                .tint(OBColor.accent)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1160, height: 760)
        .commands { NavigationCommands(appState: appState) }

        Window("OpenBot Settings", id: "preferences") {
            ContentView(settings: true)
                .environment(appState)
                .tint(OBColor.accent)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1030, height: 740)
        .defaultLaunchBehavior(.suppressed)
    }
}

private struct NavigationCommands: Commands {
    let appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow(id: "preferences") }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Configuration") { appState.saveConfig() }
                .keyboardShortcut("s")
        }
        CommandMenu("Navigate") {
            ForEach(SidebarSection.allCases.filter { ![.general, .speech, .notifications, .usage].contains($0) }) { section in
                Button(section.title) {
                    if section.isWorkspace {
                        appState.selectedSection = section
                        openWindow(id: "main")
                    } else {
                        appState.settingsSection = section
                        openWindow(id: "preferences")
                    }
                }
                .keyboardShortcut(section.shortcutDigit, modifiers: .command)
            }
        }
    }
}
