import OpenBotCore
import SwiftUI

extension Bundle {
    static let module = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/debug/OpenBot_OpenBotApp.bundle")!
}

private actor RecordingPlayer: AppleMusicPlayer {
    var calls: [AppleMusic] = []
    func perform(_ command: AppleMusic) async -> String {
        calls.append(command)
        return command == .status ? "Access denied. Check Automation." : "OK"
    }
}

@main
struct MusicProbe {
    @MainActor static func main() async throws {
        let home = NSHomeDirectory()
        precondition(home == ProcessInfo.processInfo.environment["OPENBOT_CHECK_HOME"] &&
            home.contains("/.build/music-check.") && ConfigStore().configURL.path.hasPrefix(home + "/") &&
            FileManager.default.homeDirectoryForCurrentUser.path == home)
        var config = AppConfig()
        config.ai.baseURL = "https://fixture.invalid"
        config.memoryVaultPlugin.enabled = false
        try ConfigStore().save(config)
        UserDefaults.standard.set(false, forKey: "disableAppleMusic")
        let state = AppState(secretStore: InMemorySecretStore())
        let player = RecordingPlayer()
        state.musicPlayer = player
        precondition(SystemMusicPlayer.bundleID == "com.apple.Music")
        precondition(SystemMusicPlayer.program.contains("tell application id \"com.apple.Music\""))
        precondition(SystemSkillsCatalog.buildSystemPromptIndex().contains(AppleMusic.skillID))
        precondition(AppleMusic.select("Don't pause") == nil)
        precondition(AppleMusic.select("Quoted:\nпродолжи") == nil)
        func check(_ input: String, _ expected: String = "OK") async throws {
            let count = state.directChatMessages.count
            state.sendDirectChatMessage(text: input)
            precondition(!state.isDirectChatResponding)
            for _ in 0..<100 where state.directChatMessages.count < count + 2 {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(state.directChatMessages.count == count + 2)
            precondition(state.directChatMessages.last!.content.contains(expected))
        }
        try await check("поставь на паузу")
        try await check("поставь на паузу")
        precondition(AppleMusic.select("Продолжи!") == nil)
        try await check("продолжи музыку")
        state.config.skillsPlugin.disabledSkillIDs.append(AppleMusic.skillID)
        try await check("Apple Music: продолжи", "Disabled")
        state.config.skillsPlugin.disabledSkillIDs.removeAll()
        state.config.skillsPlugin.enabled = false
        try await check("pause music", "Disabled")
        state.config.skillsPlugin.enabled = true
        try await check("следующий трек")
        try await check("предыдущий трек")
        try await check("что сейчас играет?", "Access denied")
        try await check("найди трек Blue")
        try await check("включи трек «Blue»")
        try await check("play playlist Focus")
        try await check("Apple Music: delete library", "Unsupported")
        UserDefaults.standard.set(true, forKey: "disableAppleMusic")
        try await check("resume", "Disabled")
        let calls = await player.calls
        precondition(calls == [.pause, .pause, .resume, .next, .previous, .status,
                               .search("Blue"), .playTrack("Blue"), .playPlaylist("Focus")])
        print("Chief Apple Music checks passed")
    }
}
