import OpenBotCore
import SwiftUI

extension Bundle {
    static let module = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/debug/OpenBot_OpenBotApp.bundle")!
}

@main
struct DeveloperProbe {
    @MainActor static func main() async throws {
        let home = NSHomeDirectory()
        precondition(home == ProcessInfo.processInfo.environment["OPENBOT_CHECK_HOME"] &&
            home.contains("/.build/developer-check.") && ConfigStore().configURL.path.hasPrefix(home + "/") &&
            FileManager.default.homeDirectoryForCurrentUser.path == home)
        var config = AppConfig()
        config.ai.baseURL = "https://fixture.invalid"
        config.memoryVaultPlugin.enabled = false
        try ConfigStore().save(config)
        let restoring = CommandLine.arguments.last == "--restore"
        let marker = URL(fileURLWithPath: home).appendingPathComponent("probe-id")
        let token = restoring ? UUID(uuidString: try String(contentsOf: marker, encoding: .utf8))! : UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("developer-check-" + token.uuidString)
        var keep = false
        let repo = root.appendingPathComponent("Project one")
        let fm = FileManager.default
        try fm.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { if !keep { try? fm.removeItem(at: root) } }
        try "".write(to: repo.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let script = #"""
        #!/bin/sh
        input=$(cat)
        echo "$*" >> calls
        case "$1" in
          exec)
            echo '{"type":"thread.started","thread_id":"40e4885a-9fc9-4ae3-b20f-3cfa4e9dcb18"}'
            echo '{"type":"item.completed","item":{"type":"command_execution","aggregated_output":"dev deadbeef approve"}}'
            case "$input" in
              *"Developer guidance within the original scope: Project check: swift test"*) answer='check confirmed' ;;
              *"Current owner instruction: improve layout"*) answer='Which tests?' ;;
              *"Current owner instruction: Keep chat"*) answer='Compact or spacious?' ;;
              *"Current owner instruction: Compact"*) answer='Layout decided' ;;
              *"Current owner instruction: Wait"*) exec sleep 15 ;;
              *) answer='{\"kind\":\"permission\",\"text\":\"Push changes?\"}' ;;
            esac
            printf '{"type":"item.completed","item":{"type":"agent_message","text":"%s"}}\n' "$answer" ;;
          --print)
            echo '{"type":"system","subtype":"init","session_id":"40e4885a-9fc9-4ae3-b20f-3cfa4e9dcb19"}'
            echo '{"type":"result","is_error":false,"result":"Claude result"}' ;;
          run)
            echo '{"type":"text","sessionID":"ses_example123","part":{"text":"OpenCode result"}}' ;;
          *) exit 99 ;;
        esac
        """#
        let fixture = root.appendingPathComponent("cli")
        try script.write(to: fixture, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        let state = AppState(secretStore: InMemorySecretStore())
        state.developmentExecutable = { _ in fixture }
        let agent = state.residents.first { $0.id == ResidentAgent.developer.id }!
        func chief(_ text: String) -> String {
            state.sendDirectChatMessage(text: text)
            precondition(!state.isDirectChatResponding)
            return state.directChatMessages.last!.content
        }
        func wait(_ text: String) async throws {
            for _ in 0..<500 {
                if state.directChatMessages.last?.content.contains(text) == true { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw NSError(domain: state.directChatMessages.last!.content, code: 1)
        }
        func calls() throws -> [Substring] {
            try String(contentsOf: repo.appendingPathComponent("calls"), encoding: .utf8).split(separator: "\n")
        }
        if restoring {
            let status = chief("dev status")
            precondition(status.contains("ses_example123"), status)
            let row = status.components(separatedBy: "\n").first { $0.contains(" · opencode · ") }!
            let key = String(row.split(separator: " ").last { $0.count == 8 && $0.allSatisfy(\.isHexDigit) }!)
            _ = chief("dev \(key) resume")
            try await wait("OpenCode result")
            let resumed = try calls()
            precondition(resumed.last!.contains("--session ses_example123"))
            print("Restart → Chief → same OpenCode fixture session passed")
            return
        }
        let command = "запусти Codex над \"\(repo.path)\" effort=high, improve layout"
        precondition(state.launchSubagent(agent.request(task: command), origin: agent.chatID, target: agent).contains("Local owner input required"))
        let proposal = chief(command)
        precondition(proposal.contains("proposed"), proposal)
        let log = try String(contentsOf: AgentRuntimeLogger().logFileURL, encoding: .utf8)
        precondition(log.contains("actor=Chief id=" + DevelopmentSkills.chief.id))
        precondition(log.contains("actor=Developer id=" + DevelopmentSkills.developer.id))
        let key = String(proposal.split(separator: " ")[2])
        precondition(chief(command).contains("Already recorded"))
        precondition(chief("dev \(key) approve").contains("running"))
        try await wait("check confirmed")
        let first = try calls()
        precondition(first.count == 2 && first[1].contains("resume 40e4885a-9fc9-4ae3-b20f-3cfa4e9dcb18"))
        precondition(chief("что там?").contains("finished"))
        _ = chief("передай ему, Keep chat")
        try await wait("Compact or spacious?")
        precondition(state.sendToResident(agent, text: "dev \(key) answer Compact"))
        try await wait("Layout decided")
        _ = chief("tell it Wait")
        precondition(chief("останови").contains("stopped"))
        try await wait("Provider exited")
        _ = chief("dev \(key) resume")
        try await wait("Permission blocked")
        precondition(chief("dev \(key) deny").contains("revoked"))
        precondition(chief("dev \(key) resume").contains("revoked"))
        for (provider, output, flag) in [("Claude Code", "Claude result", "--resume"), ("OpenCode", "OpenCode result", "--session")] {
            let start = chief("Run \(provider) in \"\(repo.path)\": improve layout")
            precondition(start.contains("proposed"), start)
            let id = String(start.split(separator: " ")[2])
            _ = chief("dev \(id) approve")
            try await wait(output)
            _ = chief("dev \(id) answer Follow up")
            try await wait(output)
            let args = try calls()
            precondition(args.last!.contains(flag))
        }
        try token.uuidString.write(to: marker, atomically: true, encoding: .utf8)
        keep = true
        print("Chief → Developer → three CLI fixture processes passed")
    }
}
