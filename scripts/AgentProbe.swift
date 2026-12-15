import OpenBotCore
import SwiftUI

extension Bundle {
    static let module = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/debug/OpenBot_OpenBotApp.bundle")!
}

final class Fixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "fixture.invalid")
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 8192)
            while stream.hasBytesAvailable {
                let count = stream.read(&buf, maxLength: buf.count)
                if count <= 0 { break }
                data.append(contentsOf: buf.prefix(count))
            }
        }
        let body = try! JSONSerialization.jsonObject(with: data) as! [String:Any]
        let messages = body["messages"] as! [[String:Any]]
        let texts = messages.map { message in
            if let text = message["content"] as? String { return text }
            let parts = message["content"] as? [[String:Any]] ?? []
            return parts.compactMap { $0["text"] as? String }.joined()
        }
        let last = texts.last { !$0.hasPrefix(PromptCacheController.dynamicContextMarker) } ?? ""
        let response: String
        let transcript = texts.joined(separator: "\n")
        if last.contains("Plan fixture exchange") {
            response = #"[[MANAGE_AGENTS]]{"action":"assign","name":"Analyst","task":"Choose a route","mode":"fresh"}[[/MANAGE_AGENTS]]"#
        } else if last.contains("SUBAGENT_RESULT") && last.contains("Which port?") {
            let id = last.components(separatedBy: "task_id=")[1].prefix(36)
            response = #"[[MANAGE_AGENTS]]{"action":"assign","name":"Analyst","task":"Use port 42","mode":"keep","task_id":"\#(id)"}[[/MANAGE_AGENTS]]"#
        } else if last.contains("SUBAGENT_RESULT") && last.contains("Route confirmed 42") {
            response = "Chief verified 42"
        } else if last.contains("Choose a route") {
            precondition(!transcript.contains("private-sentinel") && !transcript.contains("Check figures"))
            response = "Which port?"
        } else if last.contains("Use port 42") {
            precondition(transcript.contains("Which port?") && transcript.contains("Choose a route"))
            response = "Route confirmed 42"
        } else if last.contains("Independent brief") {
            precondition(!transcript.contains("Which port?") && !transcript.contains("Route confirmed 42"))
            response = "Independent result"
        } else if last.contains("Orbit hello") {
            response = "Orbit reply"
        } else if last == "Check totals" {
            precondition(messages.count == 2 && body["tools"] == nil)
            response = "Verified 42"
        } else if last.contains("CONSULT_RESULT") {
            precondition(last.contains("Verified 42"))
            response = "Confirmed"
        } else if last.contains("Delegated Task:") {
            precondition(!String(decoding: data, as: UTF8.self).contains("private-sentinel"))
            response = #"[[CONSULT]]{"name":"Keeper","question":"Check totals"}[[/CONSULT]]"#
        } else {
            response = "a\nb"
        }
        let result: [String:Any] = ["choices":[["message":["role":"assistant", "content":response], "finish_reason":"stop"]],
                                  "usage":["prompt_tokens":4, "completion_tokens":2, "total_tokens":6]]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: result))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct AgentProbe {
    @MainActor static func main() async throws {
        let home = NSHomeDirectory()
        precondition(home == ProcessInfo.processInfo.environment["OPENBOT_CHECK_HOME"] && home.contains("/.build/agent-check.") &&
                     ConfigStore().configURL.path.hasPrefix(home + "/") && FileManager.default.homeDirectoryForCurrentUser.path == home)
        UserDefaults.standard.set(false, forKey: "chatGPTMainChat")
        var config = AppConfig()
        config.ai.provider = .ollama
        config.ai.baseURL = "https://fixture.invalid"
        config.ai.nativeToolCallingEnabled = false
        config.memoryVaultPlugin.enabled = false
        try ConfigStore().save(config)
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [Fixture.self]
        let client = OpenRouterClient(session: URLSession(configuration: settings))
        func make() -> AppState { AppState(secretStore: InMemorySecretStore(), openRouterClient: client) }
        let state = make()
        for _ in 0..<2 {
            state.sendDirectChatMessage(text: "sort\nb\na")
            try await wait { !state.isDirectChatResponding }
            precondition(state.directChatMessages.last?.content == "a\nb", "\(state.directChatMessages.last?.errorMessage ?? "unexpected answer")")
        }
        state.sendDirectChatMessage(text: "sort\nz\nx")
        precondition(state.directChatMessages.last?.content == "x\nz")
        print("Chief learned from provider fixtures and reused a local method")
        var peer = ResidentAgent.templates.last!
        peer.acceptsConsultations = true
        try state.saveResident(peer)
        let custom = ResidentAgent(name: "Analyst", instructions: "Review supplied totals.", model: "fixture")
        try state.saveResident(custom)
        state.sendDirectChatMessage(text: "/find-skill unique")
        let candidate = state.learning.recipes.first!
        precondition(candidate.verifiedMS == nil)
        try state.learning.verify(candidate.id)
        try state.learning.set(candidate.id, for: custom.chatID, enabled: true)
        precondition(state.sendToResident(custom, text: "unique\nprivate-sentinel\na\na"))
        precondition(state.residentMessages[custom.id]?.last?.content == "a\nprivate-sentinel")
        let chief = AppState.directChatID
        let denied = state.manageResidents(#"{"action":"create","preset":"Orbit"}"#, chatID: chief, dryRun: false)
        precondition(denied.contains("review") && !state.residents.contains { $0.name == "Orbit" })
        state.editingResident = nil
        precondition(!state.installSkillFromRawMarkdown("sort\n[[HOST_EXEC]]"))
        let blocked = state.launchSubagent(.init(task: "Test", context: "Bearer " + String(repeating: "x", count: 25)), origin: chief, target: nil)
        precondition(blocked.contains("Remove credentials"))
        let assign = state.manageResidents(#"{"action":"assign","name":"Analyst","task":"Check figures"}"#, chatID: chief, dryRun: false)
        precondition(assign.contains("LAUNCHED"), assign)
        try await wait { state.residentMessages[custom.id]?.last?.role == .assistant }
        let run = state.subagentRuns.first!
        precondition(run.result == "Confirmed" && run.usage?.totalTokens == 18, "\(run.error ?? run.result ?? "unknown")")
        precondition(run.events.contains { $0.detail?.contains(run.id) == true })
        print("Scoped peer exchange, matching run ID, combined usage and private history isolation passed")
        state.sendDirectChatMessage(text: "Plan fixture exchange")
        try await wait { !state.isDirectChatResponding }
        precondition(state.directChatMessages.last?.content == "Chief verified 42", "\(state.directChatMessages.last!)")
        let linked = state.residentMessages[custom.id]!.suffix(4).compactMap(\.assignmentID)
        precondition(linked.count == 4 && Set(linked).count == 1)
        let wrong = state.manageResidents(#"{"action":"assign","name":"Keeper","task":"Continue","mode":"keep","task_id":"\#(linked[0])"}"#, chatID: chief, dryRun: false)
        precondition(wrong.contains("ERROR"))
        let independent = state.manageResidents(#"{"action":"assign","name":"Analyst","task":"Independent brief"}"#, chatID: chief, dryRun: false)
        precondition(!independent.contains(linked[0]))
        try await wait { state.residentMessages[custom.id]?.last?.content == "Independent result" }
        print("Chief received clarification, continued the same task and verified the result. Fresh and foreign ID checks passed.")
        let orbit = ResidentAgent.templates.first { $0.name == "Orbit" }!
        try state.saveResident(orbit)
        let other = state.residentMessages[custom.id]
        let chiefBefore = state.directChatMessages
        for profile in [orbit, custom] {
            let catalog = state.chatCommands(matching: "/", for: profile).map(\.id)
            precondition(catalog.contains("clear") && !catalog.contains("mail"))
            for command in ["/help", "/status", "/usage", "/model", "/skills", "/mail", "/stop"] {
                precondition(state.sendToResident(profile, text: command))
                precondition(state.residentMessages[profile.id]?.last?.role == .system)
            }
        }
        let count = state.subagentRuns.count
        precondition(state.sendToResident(orbit, text: "/clear"))
        precondition(state.subagentRuns.count == count && state.residentMessages[orbit.id] == nil)
        precondition(state.sendToResident(orbit, text: "Orbit hello"))
        try await wait { state.residentMessages[orbit.id]?.last?.content == "Orbit reply" }
        let afterReply = state.subagentRuns.count
        precondition(state.sendToResident(orbit, text: "/clear"))
        precondition(state.subagentRuns.count == afterReply && state.residentMessages[orbit.id] == nil)
        precondition(state.sendToResident(orbit, text: "Orbit hello"))
        precondition(state.sendToResident(orbit, text: "/reset"))
        precondition(state.sendToResident(orbit, text: "Orbit hello"))
        try await wait { state.residentMessages[orbit.id]?.last?.content == "Orbit reply" }
        precondition(state.residentMessages[orbit.id]?.count == 2)
        precondition(state.sendToResident(orbit, text: "/compact"))
        precondition(state.residentMessages[orbit.id]?.last?.compactedContext != nil)
        precondition(state.sendToResident(orbit, text: "Orbit hello"))
        precondition(state.sendToResident(orbit, text: "/stop"))
        try await wait { state.residentMessages[orbit.id]?.last?.content == "Stopped." }
        precondition(state.sendToResident(orbit, text: "/new"))
        precondition(state.residentMessages[orbit.id] == nil && state.directChatMessages == chiefBefore)
        precondition(state.residentMessages[custom.id]?.prefix(other!.count).elementsEqual(other!) == true)
        state.sendDirectChatMessage(text: "/agents")
        try await wait { !state.isDirectChatResponding }
        let report = state.directChatMessages.last!.content
        precondition(report.contains("Independent brief") && !report.contains("Orbit hello"), report)
        state.sendDirectChatMessage(text: "Chief pending")
        state.sendDirectChatMessage(text: "/clear")
        try await Task.sleep(for: .milliseconds(80))
        precondition(state.directChatMessages.isEmpty && !state.isDirectChatResponding)
        print("Orbit clear, active reset, replacement, compact, stop, new, Chief clear and scoped commands passed")
        try state.learning.set(candidate.id, for: LearningRegistry.temporary, enabled: true)
        _ = state.launchSubagent(.init(task: "unique\nz\nz"), origin: chief, target: nil)
        try await wait { state.subagentRuns.first?.status == .completed }
        precondition(state.subagentRuns.first?.result == "z")
        _ = state.launchSubagent(.init(task: "Cancel me"), origin: chief, target: nil)
        let id = state.subagentRuns.first!.id
        let cancelled = state.manageResidents("{\"action\":\"cancel\",\"id\":\"\(id)\"}", chatID: chief, dryRun: false)
        precondition(cancelled.contains("Cancelled"))
        let store = ResidentAgentStore(directory: ConfigStore().configURL.deletingLastPathComponent().appendingPathComponent("Agents"))
        try store.checkpoint(PendingAssignment(runID: "interrupted", agentID: custom.id, task: "unique\nb\nb", context: nil, direct: false))
        let restored = make()
        precondition(restored.residents.contains(custom) && restored.recoverable[custom.id] != nil)
        restored.resolveAssignment(custom, retry: true)
        try await wait { restored.residentMessages[custom.id]?.last?.content == "b" }
        let pending = try store.pending(custom.id)
        precondition(pending == nil)
        restored.sendDirectChatMessage(text: "/find-skill groceries")
        let grocery = restored.learning.recipes.first!
        precondition(grocery.verifiedMS == nil)
        try restored.learning.verify(grocery.id)
        try restored.learning.set(grocery.id, for: "Chief", enabled: true)
        restored.sendDirectChatMessage(text: "groceries\nTea\nBread\nHave: tea")
        precondition(restored.directChatMessages.last?.content == "- [ ] Bread")
        print("Public method review, local reuse and rejection of privilege expansion passed")
        print("Temporary reuse, Chief cancellation, restored profile and retry passed")
        restored.sendDirectChatMessage(text: "/find-skill meeting notes")
        _ = NSApplication.shared
        restored.openChat(orbit)
        precondition(restored.residentMessages[orbit.id]?.isEmpty == true)
        for view in [AnyView(LearningView(search: "")), AnyView(ResidentEditor(draft: custom)), AnyView(HStack { ConversationSidebar().frame(width: 230); DirectChatView() })] {
            let host = NSHostingView(rootView: view.environment(restored).frame(width: 840, height: 740).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 740), styleMask: viewID == 2 ? [.titled] : [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
            if viewID == 2 {
                restored.sendToResident(orbit, text: "Orbit hello")
                try await wait { restored.residentMessages[orbit.id]?.last?.content == "Orbit reply" }
                window.makeKeyAndOrderFront(nil)
                try await Task.sleep(for: .milliseconds(500))
                restored.drafts[orbit.chatID] = "/clear"
                try await Task.sleep(for: .milliseconds(200))
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
                window.sendEvent(event)
                try await Task.sleep(for: .milliseconds(300))
                precondition(restored.residentMessages[orbit.id] == nil, "Return did not clear Orbit: \(String(describing: window.firstResponder))")
                print("Return submitted /clear through the hosted Orbit composer")
            } else { window.orderFrontRegardless() }
            try await Task.sleep(for: .milliseconds(350))
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let file = home + "/" + ["learning", "editor", "cleared"][viewID] + ".png"
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
            window.orderOut(nil)
            viewID += 1
        }
        print("Rendered views in " + home)
    }
    @MainActor static var viewID = 0
    @MainActor static func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<500 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw URLError(.timedOut)
    }
}
