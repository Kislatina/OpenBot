import OpenBotCore
import SwiftUI

private final class RuntimeDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication,
              event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
                || event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem)?.booleanValue == true else { return }
        // Keep the SwiftUI scene alive so the companion retains its openWindow action.
        DispatchQueue.main.async {
            for window in NSApp.windows where window.canBecomeMain && !(window is NSPanel) {
                window.orderOut(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct OpenBotApp: App {
    @NSApplicationDelegateAdaptor(RuntimeDelegate.self) private var runtimeDelegate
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
        return try? UIReview.makeState()
    }()
#else
    @State private var appState: AppState? = {
        // When HOME is explicitly overridden to an isolated profile directory, keep secrets isolated
        // in memory instead of reading the real macOS user's login Keychain.
        let realHome: String? = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) }
        let isIsolatedHome = realHome.map { NSHomeDirectory() != $0 } ?? false
        return AppState(secretStore: isIsolatedHome ? InMemorySecretStore() : KeychainSecretStore())
    }()
#endif

    @AppStorage("chiefAvatar") private var chiefAvatar = ""
    @AppStorage("chiefTint") private var chiefTint = ResidentAgent.Tint.pearl

    var body: some Scene {
        Window("OpenBot", id: "main") {
            if let appState {
                ContentView()
                    .onChange(of: ChiefPortrait(avatar: chiefAvatar, tint: chiefTint), initial: true) { _, portrait in
                        NSApp.applicationIconImage = portrait.render(telegram: false)
                    }
                    .environment(appState)
                    .tint(OBColor.accent)
                    .frame(minWidth: 960, minHeight: 640)
            } else {
                ContentUnavailableView {
                    Label { Text("Review profile unavailable") } icon: { OBImage(name: "person.crop.circle.badge.exclamationmark", size: 44) }
                } description: {
                    Text("No local profile was opened. Close this window and use the packaged review build.")
                }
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
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .environment(appState)
                    .tint(OBColor.accent)
                    .frame(minWidth: 960, minHeight: 640)
            }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1080, height: 740)
        .defaultLaunchBehavior(.suppressed)
    }
}

/// Published by the active workspace view so the menu and toolbar open the same editor.
struct WorkspaceNewItem {
    let title: String
    let symbol: String
    let perform: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var workspaceNewItem: WorkspaceNewItem?
}

private struct NavigationCommands: Commands {
    let appState: AppState
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.workspaceNewItem) private var newItem
    @FocusedValue(\.openWorkspaceSearch) private var openWorkspaceSearch
    @FocusedValue(\.findInSidebar) private var findInSidebar

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…", obIcon: "gearshape") { openWindow(id: "preferences") }
                .keyboardShortcut(",")
        }
        CommandGroup(after: .newItem) {
            if let newItem {
                Button(newItem.title, obIcon: newItem.symbol, action: newItem.perform)
                    .keyboardShortcut("n")
            }
            Button("New Agent…", obIcon: "person.crop.circle.badge.plus") {
                openWindow(id: "main")
                appState.editingResident = ResidentAgent()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(appState.rosterError != nil || appState.editingResident != nil)
        }
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(after: .textEditing) {
            Button("Find", obIcon: "magnifyingglass") {
                if let openWorkspaceSearch { openWorkspaceSearch.wrappedValue = true }
                else { findInSidebar?.wrappedValue = true }
            }
            .keyboardShortcut("f")
            .disabled(openWorkspaceSearch == nil && findInSidebar == nil)
            Button("Find in Sidebar", obIcon: "sidebar.left") { findInSidebar?.wrappedValue = true }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(findInSidebar == nil)
        }
        CommandMenu("Navigate") {
            Section("Workspace") {
                destination(.chat)
                ForEach(SidebarSection.workspace) { item in destination(item) }
            }
            Menu("Chats", obIcon: "bubble.left.and.bubble.right") {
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
        let button = Button(section.title, obIcon: section.systemImage) {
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
