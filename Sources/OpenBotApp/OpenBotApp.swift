import OpenBotCore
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
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1160, height: 760)
        .commands {
            SidebarCommands()
            NavigationCommands(appState: appState)
        }

        Window("OpenBot Settings", id: "preferences") {
            ContentView(settings: true)
                .environment(appState)
                .tint(OBColor.accent)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1080, height: 740)
        .defaultLaunchBehavior(.suppressed)
    }
}

private struct NavigationCommands: Commands {
    let appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…", systemImage: "gearshape") { openWindow(id: "preferences") }
                .keyboardShortcut(",")
        }
        CommandGroup(after: .newItem) {
            Button("New Agent…", systemImage: "person.crop.circle.badge.plus") {
                openWindow(id: "main")
                appState.editingResident = ResidentAgent()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(appState.rosterError != nil || appState.editingResident != nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Configuration", systemImage: "square.and.arrow.down") { appState.saveConfig() }
                .keyboardShortcut("s")
        }
        CommandMenu("Navigate") {
            Section("Workspace") {
                destination(.chat)
                ForEach(SidebarSection.workspace) { item in destination(item) }
            }
            Menu("Chats", systemImage: "bubble.left.and.bubble.right") {
                Button("Chief") { appState.openChat(nil); openWindow(id: "main") }
                ForEach(appState.residents) { agent in
                    Button(agent.name) { appState.openChat(agent); openWindow(id: "main") }
                }
            }
            Divider()
            ForEach(SidebarSection.preferences, id: \.name) { group in
                Section(group.name) {
                    ForEach(group.sections) { item in destination(item) }
                }
            }
        }
    }

    @ViewBuilder
    private func destination(_ section: SidebarSection) -> some View {
        let button = Button(section.title, systemImage: section.systemImage) {
            if section.isWorkspace {
                appState.selectedSection = section
                openWindow(id: "main")
            } else {
                appState.navigate(to: SettingsDestination(section: section))
                openWindow(id: "preferences")
            }
        }
        if [.general, .notifications, .speech, .usage].contains(section) {
            button
        } else {
            button.keyboardShortcut(section.shortcutDigit)
        }
    }
}
