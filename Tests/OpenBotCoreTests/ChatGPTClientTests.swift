import Foundation
import Testing
@testable import OpenBotCore

@Suite("ChatGPT via local Codex")
struct ChatGPTClientTests {
    @Test func separatesInstructionsAndImagesFromTurnHistory() throws {
        let input = try ChatGPTClient.input([
            ChatMessage(role: "system", content: "system-only"),
            ChatMessage(role: "user", content: "Hello\n\"there\"", attachments: [ChatMediaAttachment(base64Data: "YQ==")]),
            ChatMessage(role: "assistant", content: "Hello")
        ])
        #expect(input.count == 2)
        let json = try #require(input[0]["text"])
        let rows = try JSONDecoder().decode([[String: String]].self, from: Data(json.utf8))
        #expect(rows.count == 2)
        #expect(rows.first?["content"] == "Hello\n\"there\"")
        #expect(input[1]["url"] == "data:image/jpeg;base64,YQ==")
    }

    @Test func roundTripWithOfflineAppServer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cli = root.appendingPathComponent("codex")
        // A line-oriented fixture covers the same RPCs as the CLI without OAuth or a network call.
        let script = #"""
        #!/bin/sh
        while IFS= read -r line; do
          line=$(printf '%s' "$line" | tr -d '\\')
          case "$line" in
            *'"initialize"'*) echo '{"id":1,"result":{}}' ;;
            *'"initialized"'*) ;;
            *'"account/login/start"'*)
              echo '{"id":2,"result":{"loginId":"login","authUrl":"https://example.com"}}'
              echo '{"method":"account/login/completed","params":{"loginId":"login","success":true}}'
              touch "$CODEX_HOME/connected" ;;
            *'"account/read"'*)
              if [ -f "$CODEX_HOME/connected" ]; then
                for id in 2 3; do
                  echo "{\"id\":$id,\"result\":{\"account\":{\"type\":\"chatgpt\",\"planType\":\"plus\"}}}"
                  line=$(printf '%s' "$line" | tr -d '\\')
          case "$line" in *'"id":2'*) break ;; esac
                done
              else
                echo '{"id":2,"result":{"account":null}}'
              fi ;;
            *'"account/rateLimits/read"'*)
              for id in 3 4; do
                echo "{\"id\":$id,\"result\":{\"rateLimits\":{\"primary\":{\"usedPercent\":23,\"windowDurationMins\":300},\"secondary\":null}}}"
              done ;;
            *'"thread/start"'*)
              line=$(printf '%s' "$line" | tr -d '\\')
          case "$line" in *'"ephemeral":true'*) ;; *) exit 1 ;; esac
              echo '{"id":3,"result":{"thread":{"id":"t"},"model":"fixture"}}' ;;
            *'"turn/start"'*)
              echo '{"id":4,"result":{"turn":{"id":"turn-1"}}}'
              echo '{"method":"item/completed","params":{"threadId":"t","item":{"type":"agentMessage","text":"Answer"}}}'
              echo '{"method":"thread/tokenUsage/updated","params":{"threadId":"t","tokenUsage":{"total":{"inputTokens":30,"outputTokens":8,"cachedInputTokens":6}}}}'
              echo '{"method":"turn/completed","params":{"threadId":"t","turn":{"status":"completed"}}}' ;;
            *'"account/logout"'*) rm "$CODEX_HOME/connected"; echo '{"id":2,"result":{}}' ;;
            *) exit 1 ;;
          esac
        done
        """#
        try script.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let client = ChatGPTClient(home: root, executable: cli)
        #expect(try await client.account() == nil)
        let account = try await client.login { url in #expect(url.host == "example.com") }
        #expect(account.plan == "plus")
        #expect(account.windows.first?.usedPercent == 23)
        #expect(try await client.account() == account)
        let answer = try await client.complete(messages: [.init(role: "user", content: "Hi")], effort: .medium)
        #expect(answer.text == "Answer")
        #expect(answer.usage.totalTokens == 38)
        #expect(answer.usage.cachedPromptTokens == 6)
        try await client.logout()
        #expect(try await client.account() == nil)
    }
}
