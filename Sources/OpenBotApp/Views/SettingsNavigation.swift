import OpenBotCore
import SwiftUI

/// Shared by the sidebar, the Navigate menu and Settings search.
extension SidebarSection {
    static let workspace: [Self] = [.cronInbox, .skills, .memory]
    static let preferences: [(name: String, sections: [Self])] = [
        ("OpenBot", [.overview, .general, .notifications, .usage]),
        ("Models & Voice", [.aiAndCalls, .speech, .localVoice]),
        ("Connections", [.telegram, .extensions]),
        ("System", [.agentVM, .security])
    ]

    var panes: [SettingsPane] {
        switch self {
        case .aiAndCalls: [.provider, .chatGPT, .decisions, .calls, .efficiency, .test]
        case .telegram: [.agent, .context, .guests, .progress]
        case .security: [.protection, .permissions, .coverage, .check]
        case .agentVM: [.desktop, .configuration, .console]
        case .localVoice: [.engine, .tinyASR, .parakeet, .audio]
        case .extensions: [.catalog, .connectors, .media, .documents]
        default: []
        }
    }

    var offersSave: Bool {
        switch self {
        case .aiAndCalls, .localVoice, .telegram, .extensions, .agentVM, .security: true
        default: false
        }
    }
}

enum SettingsPane: String, Hashable, Identifiable {
    case provider = "Provider", chatGPT = "ChatGPT", decisions = "Decisions", calls = "Calls"
    case efficiency = "Cache", test = "Test"
    case agent = "Agent", context = "Personal account", guests = "Guests", progress = "Progress"
    case protection = "Protection", permissions = "Permissions", coverage = "Coverage", check = "Risk test"
    case desktop = "Desktop", configuration = "Configuration", console = "Console"
    case engine = "Engine", tinyASR = "TinyASR", parakeet = "Parakeet", audio = "Audio test"
    case catalog = "Plugins", connectors = "Connectors", media = "Social media", documents = "PDF & Word"

    var id: String { rawValue }

    var keywords: String {
        switch self {
        case .provider: "primary endpoint api key model openrouter anthropic openai ollama routing fallback"
        case .chatGPT: "openai codex login sign in sign out plan account limits subscription"
        case .decisions: "decision reasoning thinking effort budget auto optimization model api key"
        case .calls: "realtime voice audio xai grok gemini tts synthesis call microphone"
        case .efficiency: "prompt caching context pruning tools tokens"
        case .test: "prompt quick response provider connection"
        case .agent: "secondary bot phone api id hash login session daemon connection"
        case .context: "primary telegram account filter allowlist blocklist exclude chats"
        case .guests: "external access guest users communication"
        case .progress: "live format preview demo"
        case .protection: "commands risk checks guard"
        case .permissions: "approval preset allow bundle actions permissions"
        case .coverage: "decision rules guard"
        case .check: "evaluate test command risk"
        case .desktop: "ubuntu guest start stop browser shell linux terminal"
        case .configuration: "cpu memory storage resources virtual machine folder workspace"
        case .console: "logs diagnostics serial"
        case .engine: "speech recognition offline stt integration pipeline language"
        case .tinyASR: "rust install default"
        case .parakeet: "mlx whisper fallback install"
        case .audio: "file transcription transcript"
        case .catalog: "plugin status active"
        case .connectors: "apple mail calendar notes gmail google oauth sync preview"
        case .media: "youtube instagram tiktok threads twitter x videos subtitles extract"
        case .documents: "office document docx pdf convert edit"
        }
    }

    var extensionTab: ExtensionTab? {
        switch self {
        case .catalog: .catalog
        case .connectors: .connectors
        case .media: .socialMedia
        case .documents: .documents
        default: nil
        }
    }
}

struct SettingsDestination: Hashable, Identifiable {
    var section: SidebarSection
    var pane: SettingsPane? = nil
    var id: Self { self }

    static func results(for query: String) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return [] }
        func matches(_ text: String) -> Bool {
            terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
        return SidebarSection.preferences.flatMap(\.sections).flatMap { section -> [Self] in
            let title = section.title
            if matches(title) { return [Self(section: section)] }
            let matchesByPane = section.panes.filter {
                matches("\(title) \($0.rawValue) \($0.keywords)")
            }
            if !matchesByPane.isEmpty { return matchesByPane.map { Self(section: section, pane: $0) } }
            return matches("\(title) \(section.subtitle) \(section.searchKeywords)") ? [Self(section: section)] : []
        }
    }
}

extension AppState {
    var settingsPane: SettingsPane? {
        if settingsSection == .extensions {
            return settingsSection.panes.first { $0.extensionTab == selectedExtensionTab }
        }
        return settingsPanes[settingsSection] ?? settingsSection.panes.first
    }

    func navigate(to destination: SettingsDestination) {
        guard !destination.section.isWorkspace else { return }
        settingsSection = destination.section
        if let pane = destination.pane, settingsSection.panes.contains(pane) {
            if let tab = pane.extensionTab {
                selectedExtensionTab = tab
            } else {
                settingsPanes[settingsSection] = pane
            }
        }
    }
}

struct SettingsSidebar: View {
    @Environment(AppState.self) private var state
    @State private var query = ""

    private var selection: Binding<SettingsDestination?> {
        Binding {
            let selection = SettingsDestination(section: state.settingsSection, pane: state.settingsPane)
            if !query.isEmpty && SettingsDestination.results(for: query).contains(selection) {
                return selection
            }
            return SettingsDestination(section: state.settingsSection)
        } set: { value in
            if let value { state.navigate(to: value) }
        }
    }

    var body: some View {
        List(selection: selection) {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(SidebarSection.preferences, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.sections) { item in
                            row(SettingsDestination(section: item))
                        }
                    }
                }
            } else {
                let results = SettingsDestination.results(for: query)
                if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowSeparator(.hidden)
                } else {
                    Section("Results") {
                        ForEach(results) { item in row(item) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
        .onSubmit(of: [.search, .text]) {
            if let result = SettingsDestination.results(for: query).first { state.navigate(to: result) }
        }
        .task(id: query) {
            // Reveal unambiguous matches without navigating through every prefix as the user types.
            let results = SettingsDestination.results(for: query)
            guard results.count == 1, let result = results.first else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            if !Task.isCancelled { state.navigate(to: result) }
        }
        .navigationTitle("Settings")
    }

    private func row(_ item: SettingsDestination) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.pane?.rawValue ?? item.section.title)
                if item.pane != nil {
                    Text(item.section.title).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: item.section.systemImage)
        }
        .padding(.vertical, 4)
        .help(item.section.subtitle)
        .tag(item)
    }
}
