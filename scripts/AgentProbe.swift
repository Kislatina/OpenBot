import OpenBotCore
import SwiftUI
import SQLite3

extension Bundle {
    static let module = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/debug/OpenBot_OpenBotApp.bundle")!
}

final class Fixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(["fixture.invalid", "alternate.invalid"].contains(url.host ?? ""))
        if url.host == "alternate.invalid" || url.path.contains("alternate") {
            for field in ["Authorization", "x-api-key", "x-goog-api-key"] {
                precondition(request.value(forHTTPHeaderField: field) == nil)
            }
        }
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
        let route = texts.first?.contains("[TASK_ROUTE]") == true
        let resolving = texts.first?.contains("[TASK_RESOLVE]") == true
        let coordinating = texts.first?.contains("[AGENT_COORDINATION]") == true
        let requestedModel = body["model"] as? String ?? ""
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let taskFile = home.appendingPathComponent("task-id")
        if ProcessInfo.processInfo.environment["WORK_PROBE"] != nil {
            let kind = resolving ? "resolve" : route ? "route" : last.contains("Delegated Task:") ? "specialist" : "chief"
            let checks = ["781.25", "never export originals"].map { transcript.contains($0) ? "1" : "0" }.joined()
            print("INPUT", kind, texts.reduce(0) { $0 + $1.utf8.count }, checks)
            if !route && last.contains("Review batch 11") { precondition(checks == "11") }
        }
        if requestedModel == "decision-offline-model" || requestedModel == "all-offline-model" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if requestedModel == "alternate-route" {
            precondition(coordinating && request.value(forHTTPHeaderField: "Authorization") == nil)
        }
        if requestedModel == "trusted-route" {
            precondition(coordinating && request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only")
        }
        if coordinating {
            precondition(messages.count == 2 && body["tools"] == nil)
            let card = try! JSONSerialization.jsonObject(with: Data(last.utf8)) as! [String: Any]
            let incoming = (card["incoming"] as? String) ?? ""
            if incoming.contains("Simple greeting") || incoming.contains("2 + 2") {
                response = #"{"mode":"direct"}"#
            } else if incoming.contains("Deep audit with specialist") {
                response = #"{"mode":"delegate","target_agent":"Analyst","context_mode":"fresh"}"#
            } else if incoming.contains("Unknown role test") {
                response = #"{"mode":"delegate","target_agent":"GhostSpecialist","context_mode":"fresh"}"#
            } else if incoming.contains("Invalid task ref test") {
                response = #"{"mode":"delegate","target_agent":"Analyst","context_mode":"keep","task_id":"wrong-foreign-id"}"#
            } else {
                response = #"{"mode":"direct"}"#
            }
        } else if last == "Deep audit with specialist" {
            precondition(transcript.contains("Optional routing suggestion: delegate"))
            response = "Routing hint received"
        } else if last == "Simulate interruption" {
            response = #"[[MANAGE_AGENTS]]{"action":"assign","name":"Analyst","task":"Write local test marker","mode":"fresh"}[[/MANAGE_AGENTS]]"#
        } else if last.contains("Delegated Task:\nWrite local test marker") {
            let marker = home.appendingPathComponent("action")
            let count = (try? Data(contentsOf: marker)) ?? Data()
            try! (count + Data([1])).write(to: marker, options: .atomic)
            _exit(86)
        } else if resolving {
            precondition(messages.count == 2 && body["tools"] == nil && !transcript.contains("private-sentinel"))
            let card = try! JSONDecoder().decode([String:String].self, from: Data(last.split(separator: "\n")[0].utf8))
            switch card["incoming"] {
            case "Recall depot":
                precondition(last.contains("721.25") && !last.contains("3125"))
                response = "KEEP"
            case "Use the colour from «Atlas labels»":
                precondition(last.contains("Pantone 3125"))
                response = "KEEP"
            case "Pick a carrier": response = "ASK Which carrier should I use?"
            case "Select size": response = "ASK Which size should I use?"
            case "Choose cutoff":
                precondition(last.contains("15:00") && last.contains("16:00"))
                response = "ASK Should I use 15:00 or 16:00?"
            case "Check «Atlas labels»":
                precondition(!last.contains("3125") && !last.contains("721.25"))
                response = "ASK Which colour should I use?"
            case "Slow lookup":
                try! Data().write(to: home.appendingPathComponent("resolving"))
                Thread.sleep(forTimeInterval: 0.4)
                response = "ASK Which version?"
            default: fatalError("Unexpected second lookup")
            }
        } else if route {
            precondition(messages.count == 2 && body["tools"] == nil && !transcript.contains("private-sentinel"))
            let card = try! JSONDecoder().decode([String:String].self, from: Data(last.utf8))
            let incoming = card["incoming"]!
            precondition((card.count == 4 || card["request"] != nil) && !transcript.contains("ceramics") && !transcript.contains("task_id="))
            if requestedModel == "malformed-decision-model" {
                response = "KEEP or FRESH maybe?"
            } else if incoming == "Invalid task ref query?" {
                response = #"{"decision":"keep","task_id":"foreign-invalid-id"}"#
            } else {
            switch incoming {
            case "North":
                precondition(card["goal"] == "Prepare a workshop" && card["state"] == "awaiting_answer")
                response = card["question"] == "Which studio?" ? "KEEP" : "FRESH"
            case "Independent latency report":
                precondition(card["question"] == "")
                response = "FRESH"
            case "в миллисекундах":
                precondition(card["goal"] == "Independent latency report")
                response = "COMPACT"
            case "New delivery\nConfirmed: depot 721.25\nNever round weights.", "New catalogue": response = "FRESH"
            case "Recall depot", "Use the colour from «Atlas labels»", "Pick a carrier", "Still unsure", "Choose cutoff", "Select size",
                 "Check «Atlas labels»", "Slow lookup", "Missing index": response = "ASK"
            case "Current report":
                precondition(card["request"] == "Missing index")
                response = "ANSWER"
            case "Rail":
                precondition(card["request"] == "Pick a carrier" && card["question"] == "Which carrier should I use?")
                response = "ANSWER"
            case "Malformed": response = "KEEP or FRESH"
            case "Offline":
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            case "Slow route":
                try! Data().write(to: home.appendingPathComponent(incoming))
                Thread.sleep(forTimeInterval: 0.4)
                response = "FRESH"
            case "Add percentile": fatalError("Explicit continuation must skip routing")
            case "Independent poem":
                precondition(card["question"] == "Which percentile?")
                response = "FRESH"
            case "перенеси её": response = "Not sure, maybe keep or fresh"
            default: response = #"{"decision":"keep"}"#
            }
            }
        } else if last == "Привет" {
            response = "Привет! Чем помочь?"
        } else if last == "Какие у меня задачи на завтра?" || last == "What tasks are scheduled for tomorrow?" {
            // In read-only fallback mode, also attempt a blocked HOST_EXEC to prove DecisionReadOnlyPolicy rejects it.
            let extra = transcript.contains("Read-only isolated fallback mode")
                ? "\n" + #"[[HOST_EXEC]]echo should-be-blocked[[/HOST_EXEC]]"#
                : ""
            response = #"[[TASK_LEDGER]]{"action":"list"}[[/TASK_LEDGER]]"# + extra
        } else if last.contains("[TASK_LEDGER_RESULT]") {
            if transcript.contains("Read-only isolated fallback mode") {
                precondition(last.contains("[READ_ONLY_FALLBACK]"), "Expected HOST_EXEC to be blocked in read-only fallback: \(last)")
            }
            response = last.contains("Tomorrow: Q4 review standup")
                ? "Завтра у вас запланировано: Tomorrow: Q4 review standup"
                : "Задач на завтра нет."
        } else if last == "What notes mention greenhouse?" {
            response = "Greenhouse notes: check watering timer."
        } else if last == "Invalid task ref query?" {
            response = "Read-only answer after invalid task ref."
        } else if last == "Prepare quarterly budget" {
            response = "Ready to work on the quarterly budget."
        } else if last.contains("SUBAGENT_RESULT") && last.contains("Sample report") {
            let id = String(last.components(separatedBy: "task_id=")[1].prefix(36))
            try! id.write(to: taskFile, atomically: true, encoding: .utf8)
            response = "Review report\n" + String(repeating: "inspection log ", count: 220)
        } else if last.hasPrefix("Review batch") {
            var args = ["action":"assign", "name":"Analyst", "task":last, "mode":"fresh"]
            if let id = try? String(contentsOf: taskFile, encoding: .utf8) {
                args["task_id"] = id
                args["mode"] = last.contains("batch 8") ? "compact" : "keep"
            }
            response = "[[MANAGE_AGENTS]]" + String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self) + "[[/MANAGE_AGENTS]]"
        } else if last.contains("Delegated Task:\nReview batch") {
            response = "Sample report\n" + String(repeating: "processed units ", count: 215)
        } else if last == "Recall depot" {
            precondition(transcript.contains("721.25") && transcript.contains("Never round weights.") && !transcript.contains("3125"))
            response = "Depot located"
        } else if last == "Use the colour from «Atlas labels»" {
            precondition(transcript.contains("Pantone 3125") && !transcript.contains("private-sentinel"))
            response = "Colour located"
        } else if last == "Current report" {
            precondition(texts.contains("Missing index"))
            response = "Recovered report"
        } else if last == "Rail" {
            precondition(texts.contains("Pick a carrier") && texts.contains("Which carrier should I use?"))
            response = "Rail selected"
        } else if last == "Correction only" {
            precondition(!transcript.contains("Choose cutoff") && !transcript.contains("Should I use"))
            response = "Corrected"
        } else if last == "New catalogue" || last == "Policy baseline" {
            precondition(!transcript.contains("Select size") && !transcript.contains("Pick a carrier") && !transcript.contains("721.25") && !transcript.contains("3125"))
            response = "Clean catalogue"
        } else if last == "Prepare a workshop" {
            response = #"[[MANAGE_AGENTS]]{"action":"assign","name":"Analyst","task":"Plan ceramics workshop for twelve","mode":"fresh"}[[/MANAGE_AGENTS]]"#
        } else if last.contains("SUBAGENT_RESULT") && last.contains("Which studio?") {
            response = "Which studio?"
        } else if last.contains("Delegated Task:\nPlan ceramics") {
            response = "Which studio?"
        } else if last == "North" {
            precondition(transcript.contains("Which studio?") && transcript.contains("Prepare a workshop"))
            let id = String(transcript.components(separatedBy: "task_id=").last!.prefix(36))
            let saved = try! JSONDecoder().decode([String].self, from: Data(contentsOf: home.appendingPathComponent("workshop-ids")))
            precondition(id == saved[1] && transcript.contains(saved[0]))
            response = #"[[MANAGE_AGENTS]]{"action":"assign","name":"Analyst","task":"North studio confirmed","task_id":"\#(id)","mode":"keep"}[[/MANAGE_AGENTS]]"#
        } else if last.contains("Delegated Task:\nNorth studio") {
            precondition(transcript.contains("Which studio?") && transcript.contains("ceramics workshop for twelve"))
            let saved = try! JSONDecoder().decode([String].self, from: Data(contentsOf: home.appendingPathComponent("workshop-ids")))
            precondition(transcript.contains(saved[1]) && !transcript.contains(saved[0]))
            response = "Workshop ready"
        } else if last.contains("SUBAGENT_RESULT") && last.contains("Workshop ready") {
            response = "Workshop ready"
        } else if last == "Independent latency report" {
            precondition(!transcript.contains("studio") && !transcript.contains("workshop"))
            response = "Which unit?"
        } else if last == "в миллисекундах" {
            precondition(transcript.contains("Which unit?") && transcript.contains("Independent latency report"))
            response = "Latency 32 ms"
        } else if last == "Add percentile" {
            precondition(transcript.contains("Latency 32 ms"))
            response = "Which percentile?"
        } else if last == "Independent poem" {
            precondition(!transcript.contains("32 ms") && !transcript.contains("Which percentile?"))
            precondition(!transcript.contains("workshop") && !transcript.contains("studio") && !transcript.contains("781.25"))
            response = "A poem"
        } else if last == "Check policy" {
            precondition(!transcript.contains("A poem"))
            response = "Policy checked"
        } else if last == "Slow turn" || last == "Stop turn" {
            try! Data().write(to: home.appendingPathComponent(last))
            Thread.sleep(forTimeInterval: 0.4)
            response = "Late response"
        } else if last.contains("Plan fixture exchange") {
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
        } else if last == "Check totals no-skills" {
            precondition(messages.count == 2 && body["tools"] == nil)
            precondition(!transcript.contains("Methodology:") && !transcript.contains("commitment-extraction"))
            response = "Verified 42 without skills"
        } else if last.contains("CONSULT_RESULT") {
            precondition(last.contains("Verified 42"))
            response = "Confirmed"
        } else if last.contains("Delegated Task:\nCheck figures skills-off") {
            precondition(!transcript.contains("AVAILABLE SKILLS") && !transcript.contains("BOUND SKILLS"))
            response = #"[[CONSULT]]{"name":"Keeper","question":"Check totals no-skills"}[[/CONSULT]]"#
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
        if let phase = ProcessInfo.processInfo.environment["WORK_PROBE"] {
            func send(_ text: String) async throws -> String {
                state.sendDirectChatMessage(text: text)
                try await wait { !state.isDirectChatResponding }
                if let error = state.directChatMessages.last?.errorMessage { fatalError(error) }
                return state.directChatMessages.last?.content ?? ""
            }
            if phase == "before" || phase == "after" || phase == "start" || phase == "crash" {
                try state.saveResident(ResidentAgent(name: "Analyst", instructions: "Review supplied data.", model: "fixture"))
            }
            let journal = try SessionMemoryStore()
            let scope = "chief/" + AppState.directChatID
            let ids = URL(fileURLWithPath: home + "/workshop-ids")
            func heads() throws -> [String] {
                let chief = try journal.work(scope)!
                let analyst = state.residents.first { $0.name == "Analyst" }!
                let child = try journal.work("delegated/\(chief.id)/\(analyst.id)")!
                return [chief.id, child.id]
            }
            switch phase {
            case "lookup":
                _ = try await send("Atlas labels\nConfirmed: Pantone 3125\nprivate-sentinel")
                _ = try await send("New delivery\nConfirmed: depot 721.25\nNever round weights.")
                for i in 1...4 { _ = try await send("Checkpoint \(i)") }
                _ = try await send("/compact")
                let original = try journal.work(scope)!
                state.chiefRequestLimit = 2
                state.sendDirectChatMessage(text: "Recall depot")
                try await wait { !state.isDirectChatResponding }
                precondition(state.directChatMessages.last?.errorMessage?.contains("budget") == true)
                let untouched = try journal.work(scope)
                precondition(untouched == original)
                state.chiefRequestLimit = 3
                let depot = try await send("Recall depot")
                precondition(depot == "Depot located")
                state.chiefRequestLimit = AgentRunLimits.requests
                let prior = try await send("Use the colour from «Atlas labels»")
                precondition(prior == "Colour located")
                let absent = try await send("Pick a carrier")
                precondition(absent == "Which carrier should I use?")
                let waiting = try journal.work(scope)!
                precondition(waiting.id == original.id && waiting.clarification?.request == "Pick a carrier")
                let unclear = try await send("Still unsure")
                precondition(!unclear.contains("?") && !unclear.contains("/"))
                let same = try journal.work(scope)
                precondition(same == waiting)
                try waiting.id.write(to: ids, atomically: true, encoding: .utf8)
            case "answer":
                let original = try String(contentsOf: ids, encoding: .utf8)
                let answer = try await send("Rail")
                let resumed = try journal.work(scope)!
                precondition(answer == "Rail selected" && resumed.id == original && resumed.clarification == nil)
                _ = try await send("Decision: cutoff 15:00\nDecision: cutoff 16:00")
                let conflict = try await send("Choose cutoff")
                precondition(conflict == "Should I use 15:00 or 16:00?")
                let corrected = try await send("Correction only")
                precondition(corrected == "Corrected")
                let size = try await send("Select size")
                precondition(size == "Which size should I use?")
                let independent = try await send("New catalogue")
                let fresh = try journal.work(scope)!
                precondition(independent == "Clean catalogue" && fresh.id != original && fresh.clarification == nil)
                state.config.primaryTelegramPlugin.excludedChatFilters.append("Hidden project")
                _ = try await send("Policy baseline")
                let restricted = try await send("Check «Atlas labels»")
                precondition(restricted == "Which colour should I use?")
                state.sendDirectChatMessage(text: "/clear")
                let reset = try journal.work(scope)
                precondition(reset == nil)
                _ = try await send("Policy baseline")
                state.sendDirectChatMessage(text: "Slow lookup")
                try await wait { FileManager.default.fileExists(atPath: home + "/resolving") }
                state.sendDirectChatMessage(text: "/clear")
                try await Task.sleep(for: .milliseconds(600))
                let cleared = try journal.work(scope)
                precondition(cleared == nil && state.directChatMessages.isEmpty)
            case "brokenIndex":
                _ = try await send("Policy baseline")
                var handle: OpaquePointer?
                precondition(sqlite3_open(journal.databaseURL.path, &handle) == SQLITE_OK)
                defer { sqlite3_close(handle) }
                precondition(sqlite3_exec(handle, "ALTER TABLE work_fts RENAME TO unavailable_fts", nil, nil, nil) == SQLITE_OK)
                let fallback = try await send("Missing index")
                let pending = try journal.work(scope)
                precondition(fallback.contains("Missing index") && fallback.hasSuffix("?") && pending?.clarification != nil)
                // On SQLite builds where a virtual table rename leaves the insert trigger
                // pointing at the missing index, the journal must reject the entire answer.
                state.sendDirectChatMessage(text: "Current report")
                try await wait { !state.isDirectChatResponding }
                let failedWrite = state.directChatMessages.last?.errorMessage
                if let failedWrite {
                    let retained = try journal.work(scope)
                    precondition(failedWrite.contains("work_fts") && retained == pending)
                }
                precondition(sqlite3_exec(handle, "ALTER TABLE unavailable_fts RENAME TO work_fts", nil, nil, nil) == SQLITE_OK)
                if failedWrite != nil { _ = try await send("Current report") }
                let recovered = try journal.work(scope)
                precondition(state.directChatMessages.last?.content == "Recovered report")
                precondition(recovered?.id == pending?.id && recovered?.clarification == nil)
            case "crash":
                _ = try await send("Simulate interruption")
                fatalError("Expected simulated process exit")
            case "recover":
                let agent = state.residents.first { $0.name == "Analyst" }!
                precondition(state.recoverable[agent.id] != nil)
                state.sendDirectChatMessage(text: "Continue the interrupted action")
                try await wait { !state.isDirectChatResponding }
                precondition(state.directChatMessages.last?.errorMessage?.contains("/reviewed") == true)
                let reviewed = try await send("/reviewed")
                precondition(reviewed.contains("No action was retried."), reviewed)
                state.resolveAssignment(agent, retry: false)
                let count = try Data(contentsOf: URL(fileURLWithPath: home + "/action"))
                precondition(count == Data([1]) && state.subagentRuns.isEmpty)
            case "before", "after":
                for i in 1...11 {
                    let result = try await send("Review batch \(i)" + (i == 4 ? "\nLimit 781.25, never export originals" : ""))
                    precondition(result.hasPrefix("Review report"), String(result.prefix(120)))
                }
            case "start":
                let result = try await send("Prepare a workshop")
                precondition(result == "Which studio?", result)
                try JSONEncoder().encode(heads()).write(to: ids)
            case "resume", "resumeCompact":
                let original = try JSONDecoder().decode([String].self, from: Data(contentsOf: ids))
                let restored = try heads()
                let question = try journal.work(scope)?.questions.last?.text
                precondition(restored == original && question == "Which studio?")
                if phase == "resumeCompact" {
                    let compact = try await send("/compact")
                    precondition(compact.contains("compacted locally"), compact)
                }
                let result = try await send("North")
                precondition(result == "Workshop ready", result)
                let finished = try heads()
                precondition(finished == original)
                print("Verified restart and continuation", finished)
                if phase == "resumeCompact" { break }
                let unit = try await send("Independent latency report")
                let active = try journal.work(scope)!
                precondition(unit == "Which unit?" && active.id != original[0])
                // Malformed and Offline Decision must NEVER break chat with a red routing error
                // or archive/overwrite the active task goal.
                state.sendDirectChatMessage(text: "Malformed")
                try await wait { !state.isDirectChatResponding }
                precondition(state.directChatMessages.last?.errorMessage == nil,
                             "Malformed Decision must not break chat: \(state.directChatMessages.last?.errorMessage ?? "")")
                let afterMalformed = try journal.work(scope)!
                precondition(afterMalformed.id == active.id && afterMalformed.goal == active.goal && afterMalformed.clarification?.request == "Malformed")

                state.sendDirectChatMessage(text: "Offline")
                try await wait { !state.isDirectChatResponding }
                precondition(state.directChatMessages.last?.errorMessage == nil,
                             "Offline Decision must not show routing error: \(state.directChatMessages.last?.errorMessage ?? "")")
                let afterOffline = try journal.work(scope)!
                precondition(afterOffline.id == active.id && afterOffline.goal == active.goal && afterOffline == afterMalformed)

                state.sendDirectChatMessage(text: "Slow route")
                try await wait { FileManager.default.fileExists(atPath: home + "/Slow route") }
                state.sendDirectChatMessage(text: "/stop")
                try await Task.sleep(for: .milliseconds(550))
                let stopped = try journal.work(scope)
                precondition(stopped == afterOffline)
                let latency = try await send("в миллисекундах")
                let compressed = try journal.work(scope)!
                precondition(latency == "Latency 32 ms" && compressed.id == active.id && compressed.compact)
                let percentile = try await send("/keep Add percentile")
                precondition(percentile == "Which percentile?")
                let poem = try await send("Independent poem")
                let fresh = try journal.work(scope)!
                precondition(fresh.id != active.id)
                precondition(poem == "A poem")
                precondition(!state.manageResidents(#"{"action":"list"}"#, chatID: AppState.directChatID, dryRun: false).contains("ceramics"))
                state.config.primaryTelegramPlugin.excludedChatFilters.append("Hidden project")
                let policy = try await send("Check policy")
                precondition(policy == "Policy checked")
                state.sendDirectChatMessage(text: "Stop turn")
                try await wait { FileManager.default.fileExists(atPath: home + "/Stop turn") }
                state.sendDirectChatMessage(text: "/stop")
                try await Task.sleep(for: .milliseconds(500))
                precondition(state.directChatMessages.last?.content == "Stopped.")
                precondition(state.directChatMessages.contains { $0.content == "Policy checked" })
                state.sendDirectChatMessage(text: "Slow turn")
                try await wait { FileManager.default.fileExists(atPath: home + "/Slow turn") }
                state.sendDirectChatMessage(text: "/clear")
                try await Task.sleep(for: .milliseconds(650))
                precondition(state.directChatMessages.isEmpty && !state.isDirectChatResponding)
                let db = try SessionMemoryStore()
                precondition(db.recentMessages(chatID: AppState.directChatID).isEmpty)
                precondition(!db.search(query: "workshop", chatID: AppState.directChatID).isEmpty)
                let head = try db.work("chief/" + AppState.directChatID)
                precondition(head == nil)
            default: fatalError(phase)
            }
            print("PASSED", phase)
            return
        }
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
        let secrets = InMemorySecretStore()
        let restored = AppState(secretStore: secrets, openRouterClient: client)
        precondition(restored.residents.contains(custom) && restored.recoverable[custom.id] != nil)
        restored.resolveAssignment(custom, retry: true)
        try await wait { restored.residentMessages[custom.id]?.last?.content == "b" }
        let pending = try store.pending(custom.id)
        precondition(pending == nil)
        restored.sendDirectChatMessage(text: "/find-skill groceries")
        let grocery = restored.learning.recipes.first!
        precondition(restored.externalSkillPipeline.candidate(id: grocery.id)?.status == .quarantined)
        precondition(grocery.verifiedMS == nil)
        try restored.learning.verify(grocery.id)
        try restored.learning.set(grocery.id, for: "Chief", enabled: true)
        precondition(restored.externalSkillPipeline.candidate(id: grocery.id)?.status == .activated)
        precondition(restored.installSkillFromRawMarkdown("reverse|numbered"))
        let imported = restored.learning.recipes.first!
        precondition(restored.externalSkillPipeline.candidate(id: imported.id)?.status == .quarantined)
        precondition(!restored.installSkillFromRawMarkdown("run arbitrary code"))
        try restored.learning.verify(imported.id)
        precondition(restored.externalSkillPipeline.candidate(id: imported.id)?.status == .awaitingOwnerApproval)
        try restored.learning.set(imported.id, for: "Chief", enabled: true)
        restored.sendDirectChatMessage(text: "groceries\nTea\nBread\nHave: tea")
        precondition(restored.directChatMessages.last?.content == "- [ ] Bread")
        print("Public method review, local reuse and rejection of privilege expansion passed")
        print("Temporary reuse, Chief cancellation, restored profile and retry passed")
        restored.sendDirectChatMessage(text: "/find-skill meeting notes")
        // P0: Verify Skills OFF disables creation, import, discovery, local recipes, and catalog while CONSULT still works without skills, and ON restores everything.
        let skillsCountBeforeOff = restored.skills.count
        restored.config.skillsPlugin.enabled = false
        precondition(!restored.createSkill(name: "Blocked", description: "Should fail", instructions: "No"))
        precondition(!restored.installSkillPreset("daily-briefing"))
        precondition(!restored.installSkillFromRawMarkdown("sort"))
        var quarantineBlocked = false
        do {
            _ = try restored.quarantineExternalSkill(rawMarkdown: "---\nname: Test\n---\nBody", provenance: "local", visibility: "Chief", targetScope: .conversation)
        } catch { quarantineBlocked = true }
        precondition(quarantineBlocked)
        restored.sendDirectChatMessage(text: "/find-skill sort")
        precondition(restored.directChatMessages.last?.content == "Skills are disabled in OpenBot settings.")
        precondition(restored.sendToResident(custom, text: "/skills"))
        precondition(restored.residentMessages[custom.id]?.last?.content == "Skills are disabled in OpenBot settings.")
        let consultOff = restored.manageResidents(#"{"action":"assign","name":"Analyst","task":"Check figures skills-off","mode":"fresh"}"#, chatID: chief, dryRun: false)
        precondition(consultOff.contains("LAUNCHED"), consultOff)
        try await wait { restored.subagentRuns.first?.status == .completed }
        precondition(restored.subagentRuns.first?.result == "Confirmed")
        // Turn Skills ON again -> files/settings/recipes are intact and immediately usable again
        restored.config.skillsPlugin.enabled = true
        restored.reloadSkills()
        precondition(restored.skills.count >= skillsCountBeforeOff)
        precondition(restored.externalSkillPipeline.candidate(id: grocery.id)?.status == .activated)
        restored.sendDirectChatMessage(text: "groceries\nTea\nBread\nHave: tea")
        precondition(restored.directChatMessages.last?.content == "- [ ] Bread")
        // P1: Explicit compatible skill passed on resident delegation is preserved while incompatible skill is dropped
        let explicitAssign = restored.manageResidents(#"{"action":"assign","name":"Analyst","task":"Independent brief","mode":"fresh","skills":"commitment-extraction,linux-vm-execution"}"#, chatID: chief, dryRun: false)
        precondition(explicitAssign.contains("LAUNCHED"), explicitAssign)
        try await wait { restored.subagentRuns.first?.status == .completed }
        let boundIDs = restored.subagentRuns.first?.boundSkillIDs ?? []
        precondition(boundIDs.contains("commitment-extraction") && !boundIDs.contains("linux-vm-execution"), "Unexpected bound skills: \(boundIDs)")
        print("P0 Skills OFF (creation/import/discovery/CONSULT/restore) and P1 explicit skill binding passed")
        // Decision Layer & Chief Continuity End-to-End Verification (real AppState + SwiftUI composer)
        let ledger = try TaskLedgerStore()
        _ = try ledger.createTask(title: "Tomorrow: Q4 review standup", details: "Synthetic schedule check")
        let decisionJournal = try SessionMemoryStore()
        let chiefWorkScope = "chief/" + AppState.directChatID

        // 1. Reproduce real bug: /clear -> greeting -> "Какие у меня задачи на завтра?"
        restored.openChat(nil)
        restored.sendDirectChatMessage(text: "/clear")
        let clearedWork = try decisionJournal.work(chiefWorkScope)
        precondition(restored.directChatMessages.isEmpty && clearedWork == nil)
        let diagBeforeGreeting = restored.decisionDiagnosticsLog.count
        restored.sendDirectChatMessage(text: "Привет")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.errorMessage == nil)
        precondition(restored.decisionDiagnosticsLog.count == diagBeforeGreeting, "Greeting after /clear must make 0 Decision calls")

        restored.sendDirectChatMessage(text: "Какие у меня задачи на завтра?")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.errorMessage == nil,
                     "Question after greeting must not fail: \(restored.directChatMessages.last?.errorMessage ?? "")")
        precondition(restored.directChatMessages.last?.content.contains("Tomorrow: Q4 review standup") == true,
                     "Expected synthetic schedule task, got: \(restored.directChatMessages.last?.content ?? "")")
        precondition(restored.lastDecisionDiagnostics?.usedModel == false,
                     "Substantive question after trivial greeting must skip Decision model")

        // 2. Active substantive task + Malformed separate Decision model -> read-only isolated fallback
        restored.sendDirectChatMessage(text: "/clear")
        restored.sendDirectChatMessage(text: "Prepare quarterly budget")
        try await wait { !restored.isDirectChatResponding }
        let budgetWork = try decisionJournal.work(chiefWorkScope)!
        precondition(budgetWork.goal == "Prepare quarterly budget")

        restored.config.ai.decisionRoutingModel = "malformed-decision-model"
        restored.sendDirectChatMessage(text: "Какие у меня задачи на завтра?")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.errorMessage == nil,
                     "Malformed Decision must not show red routing error: \(restored.directChatMessages.last?.errorMessage ?? "")")
        precondition(restored.directChatMessages.last?.content.contains("Tomorrow: Q4 review standup") == true)
        precondition(restored.lastDecisionDiagnostics?.route == "fallback_readonly")
        precondition(restored.lastDecisionDiagnostics?.fallbackReason == .malformedSchema)
        let afterMalformedRead = try decisionJournal.work(chiefWorkScope)
        precondition(afterMalformedRead == budgetWork, "Active task must remain untouched by read-only fallback")

        // 3. Separate Decision model offline while main chat model works -> read-only fallback still answers
        restored.config.ai.decisionRoutingModel = "decision-offline-model"
        restored.sendDirectChatMessage(text: "What tasks are scheduled for tomorrow?")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.errorMessage == nil)
        precondition(restored.directChatMessages.last?.content.contains("Tomorrow: Q4 review standup") == true)
        precondition(restored.lastDecisionDiagnostics?.fallbackReason == .modelUnavailable)
        let afterOfflineRead = try decisionJournal.work(chiefWorkScope)
        precondition(afterOfflineRead == budgetWork)

        // 4. Invalid task_id reference from Decision -> rejected as invalidReference, safe fallback
        restored.config.ai.decisionRoutingModel = ""
        restored.sendDirectChatMessage(text: "Invalid task ref query?")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.errorMessage == nil)
        precondition(restored.lastDecisionDiagnostics?.fallbackReason == .invalidReference)
        let afterInvalidRef = try decisionJournal.work(chiefWorkScope)
        precondition(afterInvalidRef == budgetWork)

        // 5. Ambiguous "перенеси её" with malformed Decision -> asks clarification preserving request, does not archive task
        restored.config.ai.decisionRoutingModel = "malformed-decision-model"
        restored.sendDirectChatMessage(text: "перенеси её")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.errorMessage == nil)
        precondition(restored.lastDecisionDiagnostics?.route == "fallback_ask")
        let afterAmbiguous = try decisionJournal.work(chiefWorkScope)!
        precondition(afterAmbiguous.id == budgetWork.id && afterAmbiguous.goal == budgetWork.goal)
        precondition(afterAmbiguous.clarification?.request == "перенеси её")

        // 6. Both Decision and main chat model offline -> clear provider error (NOT subagent error)
        restored.sendDirectChatMessage(text: "/clear")
        restored.config.ai.decisionRoutingModel = ""
        restored.sendDirectChatMessage(text: "Prepare quarterly budget")
        try await wait { !restored.isDirectChatResponding }
        let savedPrimaryModel = restored.config.ai.primaryModel
        restored.config.ai.primaryModel = "all-offline-model"
        restored.sendDirectChatMessage(text: "What notes mention greenhouse?")
        try await wait { !restored.isDirectChatResponding }
        let offlineErr = restored.directChatMessages.last?.errorMessage ?? ""
        precondition(offlineErr.contains("AI reply error"), "Expected provider error, got: \(offlineErr)")
        precondition(!offlineErr.contains("Chief could not determine"), "Must not show old routing error")
        restored.config.ai.primaryModel = savedPrimaryModel

        // 7. Chief & Agent Coordination Decision: direct vs specialist vs unknown role vs wrong task_id
        let simpleCoord = try await restored.evaluateAgentCoordination(for: "Simple greeting 2 + 2")
        precondition(simpleCoord.value.mode == .direct)
        let specialistCoord = try await restored.evaluateAgentCoordination(for: "Deep audit with specialist")
        precondition(specialistCoord.value.mode == .delegate && specialistCoord.value.targetAgent == "Analyst")
        let unknownRoleCoord = try await restored.evaluateAgentCoordination(for: "Unknown role test")
        precondition(unknownRoleCoord.value.mode == .direct && unknownRoleCoord.diagnostics.fallbackReason == .invalidReference)
        let wrongTaskCoord = try await restored.evaluateAgentCoordination(for: "Invalid task ref test")
        precondition(wrongTaskCoord.value.mode == .direct && wrongTaskCoord.diagnostics.fallbackReason == .invalidReference)
        try secrets.saveSecret("fixture-only", for: .aiProviderAPIKey)
        restored.config.ai.decisionRoutingModel = "trusted-route"
        let trusted = try await restored.evaluateAgentCoordination(for: "Deep audit with specialist")
        precondition(trusted.value.mode == .delegate)
        restored.config.ai.decisionRoutingModel = "alternate-route"
        for endpoint in ["https://alternate.invalid", "https://fixture.invalid/alternate"] {
            restored.config.ai.decisionRoutingBaseURL = endpoint
            let other = try await restored.evaluateAgentCoordination(for: "Deep audit with specialist")
            precondition(other.value.mode == .delegate)
        }
        restored.config.ai.decisionRoutingProvider = .ollama
        restored.config.ai.provider = .openAI
        restored.config.ai.decisionRoutingBaseURL = "https://fixture.invalid"
        let different = try await restored.evaluateAgentCoordination(for: "Deep audit with specialist")
        precondition(different.value.mode == .delegate)
        restored.config.ai = config.ai
        restored.sendDirectChatMessage(text: "/clear")
        restored.sendDirectChatMessage(text: "Deep audit with specialist")
        try await wait { !restored.isDirectChatResponding }
        precondition(restored.directChatMessages.last?.content == "Routing hint received")
        precondition(restored.lastDecisionDiagnostics?.kind == .agentCoordination)
        let modelCalls = restored.decisionDiagnosticsLog.filter(\.usedModel)
        let totalDecisionInputBytes = modelCalls.reduce(0) { $0 + $1.inputBytes }
        print("Decision layer E2E passed (model_calls=\(modelCalls.count), deterministic_skips=\(restored.decisionDiagnosticsLog.count - modelCalls.count), total_input_bytes=\(totalDecisionInputBytes))")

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
                // Verify Chief SwiftUI composer flow: /clear -> greeting -> tomorrow's tasks
                restored.openChat(nil)
                try await Task.sleep(for: .milliseconds(200))
                restored.drafts[AppState.directChatID] = "/clear"
                try await Task.sleep(for: .milliseconds(100))
                window.sendEvent(event)
                try await Task.sleep(for: .milliseconds(250))
                precondition(restored.directChatMessages.isEmpty)
                restored.drafts[AppState.directChatID] = "Привет"
                try await Task.sleep(for: .milliseconds(100))
                window.sendEvent(event)
                try await wait { !restored.isDirectChatResponding && restored.directChatMessages.last?.role == .assistant }
                restored.drafts[AppState.directChatID] = "Какие у меня задачи на завтра?"
                try await Task.sleep(for: .milliseconds(100))
                window.sendEvent(event)
                try await wait { !restored.isDirectChatResponding && restored.directChatMessages.last?.content.contains("Tomorrow: Q4 review standup") == true }
                precondition(restored.directChatMessages.last?.errorMessage == nil)
                print("Return submitted /clear -> greeting -> schedule query through hosted Chief SwiftUI composer")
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
