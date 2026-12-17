import OpenBotCore
import SwiftUI

extension Bundle {
    static let module = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/debug/OpenBot_OpenBotApp.bundle")!
}

/// Exercise the real decision request and decoding without contacting a provider.
private final class FixtureDecision: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "fixture.invalid" && url.path == "/launch")
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        let body = String(decoding: data, as: UTF8.self)
        precondition(body.contains("launch") && body.contains("arguments") && body.contains("directory"))
        let choice = body.contains("untrusted fixture") ? "block" : "allow"
        let result = #"{"answers":{"launch":{"choice":"\#(choice)","confidence":0.99}}}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                              headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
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
        config.decisionModel = DecisionModelConfig(provider: .customDecisionAPI, endpointURL: "https://fixture.invalid/launch")
        config.secondaryTelegram.ownerUsernameOrID = "42"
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
        let catalog = URL(fileURLWithPath: home).appendingPathComponent(".codex/models_cache.json")
        try fm.createDirectory(at: catalog.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"models":[{"slug":"gpt-6.3-astra","supported_reasoning_levels":[{"effort":"medium"},{"effort":"ultra"}]}]}"#
            .write(to: catalog, atomically: true, encoding: .utf8)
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
        let transport = URLSessionConfiguration.ephemeral
        transport.protocolClasses = [FixtureDecision.self]
        let state = AppState(secretStore: InMemorySecretStore(),
                             decisionClient: DecisionModelClient(session: URLSession(configuration: transport)))
        state.developmentExecutable = { _ in fixture }
        if !restoring {
            precondition(!state.residents.contains { $0.developmentMode != nil })
            state.sendDirectChatMessage(text: "Run Codex in ~/Repo: test")
            precondition(state.directChatMessages.last!.content.contains("Add Developer"))
            try state.saveResident(ResidentAgent.creationTemplates.first { $0.developmentMode != nil }!)
        }
        let agent = state.residents.first { $0.developmentMode != nil }!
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
            try state.deleteResident(agent)
            precondition(!state.residents.contains { $0.developmentMode != nil })
            precondition(chief("dev status").contains("Add Developer"))
            print("Restart → Chief → same OpenCode fixture session and removal passed")
            return
        }
        let command = "запусти Codex над \"\(repo.path)\" effort=high, improve layout"
        precondition(state.launchSubagent(agent.request(task: command), origin: agent.chatID, target: agent).contains("Local owner input required"))
        let proposal = chief(command)
        precondition(proposal.contains("Checking launch scope"), proposal)
        precondition(state.directChatMessages.dropLast().last?.content.contains("Chief → Developer") == true)
        let received = state.residentMessages[agent.id]!.dropLast().last!
        precondition(received.role == .user && received.assignmentID?.hasPrefix("chief-development-") == true)
        precondition(received.content.contains("improve layout"))
        let log = try String(contentsOf: AgentRuntimeLogger().logFileURL, encoding: .utf8)
        precondition(log.contains("actor=Chief id=" + DevelopmentSkills.chief.id))
        precondition(log.contains("actor=Developer id=" + DevelopmentSkills.developer.id))
        let key = String(proposal.split(separator: " ")[2])
        precondition(chief(command).contains("Already recorded"))

        try await wait("check confirmed")
        let first = try calls()
        precondition(first.count == 2 && first[1].contains("resume 40e4885a-9fc9-4ae3-b20f-3cfa4e9dcb18"))
        precondition(chief("что там?").contains("finished"))
        _ = chief("передай ему, Keep chat")
        try await wait("Compact or spacious?")
        precondition(state.sendToResident(agent, text: "dev \(key) answer Compact"))
        try await wait("Layout decided")
        let before = try calls().count
        _ = chief("tell it Wait")
        for _ in 0..<200 {
            if try calls().count > before { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(chief("останови").contains("stopped"))
        try await wait("Provider exited")
        _ = chief("продолжи эту же сессию")
        try await wait("Permission blocked")
        precondition(chief("dev \(key) deny").contains("revoked"))
        precondition(chief("dev \(key) resume").contains("revoked"))
        for (provider, output, flag) in [("Claude Code", "Claude result", "--resume"), ("OpenCode", "OpenCode result", "--session")] {
            let start = chief("Run \(provider) in \"\(repo.path)\": improve layout")
            precondition(start.contains("Checking launch scope"), start)
            let id = String(start.split(separator: " ")[2])

            try await wait(output)
            _ = chief("dev \(id) answer Follow up")
            try await wait(output)
            let args = try calls()
            precondition(args.last!.contains(flag))
        }
        var replies: [String] = []
        state.developmentTelegramReply = { replies.append($0) }
        func telegram(_ id: String, _ text: String, sender: Int64 = 42, chat: String = "42", forward: Bool = false) -> Bool {
            state.routeOwnerSkill(.init(chatID: chat, senderID: sender, senderUsername: nil, senderName: nil,
                messageID: id, text: text, forwardContextJSON: forward ? "{}" : nil))
        }
        let request = "Запусти пожалуйста codex astra 6.3 medium в директории \"\(repo.path)\". improve layout"
        precondition(!telegram("1", request, sender: 41))
        precondition(!telegram("2", request, forward: true))
        precondition(!telegram("3", request, chat: "-456"))
        precondition(replies.isEmpty)
        let beforeTelegram = try calls().count
        precondition(telegram("4", request))
        precondition(telegram("4", request))
        precondition(replies.last?.contains("Already received") == true)
        try await wait("check confirmed")
        let logCalls = try calls()
        precondition(logCalls.count == beforeTelegram + 2 && logCalls[beforeTelegram].contains("--model gpt-6.3-astra"))
        precondition(logCalls[beforeTelegram].contains("model_reasoning_effort=\"medium\""))
        precondition(replies.last?.contains("check confirmed") == true)
        precondition(telegram("5", "передай ему, Keep chat"))
        try await wait("Compact or spacious?")
        precondition(telegram("6", "ответь Compact"))
        try await wait("Layout decided")
        precondition(telegram("7", "Run Codex in \"\(repo.path)\": Delete .git"))
        precondition(replies.last?.contains("Blocked by Security") == true)
        let launches = try calls().count
        precondition(telegram("8", "Run Codex in \"\(repo.path)\": untrusted fixture"))
        try await wait("Decision blocked")
        let remaining = try calls().count
        precondition(remaining == launches)
        precondition(telegram("9", request.replacingOccurrences(of: "medium", with: "xhigh")))
        precondition(replies.last?.contains("Choose medium, ultra") == true)
        let rejected = try calls().count
        precondition(rejected == launches)
        print("Verified private Telegram → Chief → Developer, duplicate, guest and forward checks passed")
        try token.uuidString.write(to: marker, atomically: true, encoding: .utf8)
        keep = true
        print("Chief → Developer → three CLI fixture processes passed")
    }
}
