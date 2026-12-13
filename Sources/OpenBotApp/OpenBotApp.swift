import OpenBotCore
import SwiftUI

@main
struct OpenBotApp: App {
#if OPENBOT_UI_REVIEW
    // LaunchServices may reopen the app without its build shell. Never fall back to the live profile.
    @State private var appState: AppState? = {
        let root = NSHomeDirectory()
        guard Bundle.main.bundleIdentifier?.hasPrefix("io.openbot.ui-review.") == true,
              let expected = ProcessInfo.processInfo.environment["OPENBOT_CHECK_HOME"],
              expected == root,
              root.contains("/.build/interface-checks/"),
              ConfigStore().configURL.path.hasPrefix(root + "/"),
              FileManager.default.homeDirectoryForCurrentUser.path == root,
              ("~/Documents" as NSString).expandingTildeInPath == root + "/Documents" else {
            return nil
        }
        UserDefaults.standard.register(defaults: ["showCompanion": false, "chatGPTMainChat": false])
        let state = AppState(secretStore: InMemorySecretStore())
        if ProcessInfo.processInfo.environment["OPENBOT_SAMPLES"] == "1" {
            for resident in ResidentAgent.presets {
                if !state.residents.contains(where: { $0.name == resident.name }) {
                    try? state.saveResident(resident, select: false)
                }
            }
            state.directChatMessages = [
                DirectChatMessage(role: .user, content: "Help me prepare for the design review."),
                DirectChatMessage(role: .assistant, content: "I’d start with a short walkthrough of the workspace, then leave time for feedback.\n\n- Show how to switch between agents.\n- Find a setting by name.\n- Check the schedule and open a note.")
            ]
        }
        return state
    }()
#else
    @State private var appState: AppState? = AppState()
#endif

    var body: some Scene {
        Window("OpenBot", id: "main") {
            if let appState {
                ContentView()
                    .environment(appState)
                    .tint(OBColor.accent)
                    .frame(minWidth: 960, minHeight: 640)
            } else {
                ContentUnavailableView("Review profile unavailable", systemImage: "person.crop.circle.badge.exclamationmark",
                                       description: Text("No local profile was opened. Close this window and use the packaged review build."))
                    .frame(width: 420, height: 240)
            }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1160, height: 760)
        .commands {
            SidebarCommands()
            if let appState { NavigationCommands(appState: appState) }
        }

        Window("OpenBot Settings", id: "preferences") {
            if let appState {
                ContentView(settings: true)
                    .environment(appState)
                    .tint(OBColor.accent)
                    .frame(minWidth: 960, minHeight: 640)
            }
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
