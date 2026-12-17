import Foundation

struct DevelopmentFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct DevelopmentCLI {
    let provider: DevelopmentProvider
    var arguments: [String] = []
    var environment: [String: String]

    // Offline hints only. The CLI remains authoritative for the signed-in account.
    static func codexEfforts(model: String?, catalog: URL) -> [String] {
        let standard = ["minimal", "low", "medium", "high", "xhigh"]
        struct Catalog: Decodable {
            struct Model: Decodable {
                struct Level: Decodable { let effort: String }
                let slug: String
                let supported_reasoning_levels: [Level]?
            }
            let models: [Model]
        }
        guard let model,
              let info = try? catalog.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize, size <= 4_000_000,
              let data = try? Data(contentsOf: catalog),
              let entries = try? JSONDecoder().decode(Catalog.self, from: data),
              let levels = entries.models.first(where: { $0.slug == model })?.supported_reasoning_levels else {
            return standard
        }
        let supported = Set(levels.map(\.effort))
        return (["none"] + standard + ["max", "ultra", "persistent"]).filter(supported.contains)
    }

    init(_ request: DevelopmentTask, resume id: String?) throws {
        provider = request.provider
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        environment = ["HOME": home, "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                       "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8", "NO_COLOR": "1"]
        if let id, !Self.validID(id, provider) { throw DevelopmentFailure("Invalid provider session ID.") }
        if let model = request.model {
            let pattern = provider == .opencode
                ? #"^[a-zA-Z0-9._-]+/[a-zA-Z0-9._-]+(#[a-zA-Z0-9_-]+)?$"# : #"^[a-zA-Z0-9][a-zA-Z0-9._-]*$"#
            guard model.count < 160, !model.hasPrefix("-"), model.range(of: pattern, options: .regularExpression) != nil
            else { throw DevelopmentFailure("Invalid model. OpenCode requires provider/model or provider/model#variant.") }
        }
        let model = request.model.map { ["--model", $0] } ?? []
        let readOnly = request.mode == .readOnly
        if let approval = request.approval, provider != .codex || !["never", "on-request"].contains(approval) {
            throw DevelopmentFailure("Use Codex approval=never or approval=on-request. Other providers use their scoped file permissions.")
        }
        switch provider {
        case .codex:
            // No user MCP servers or project policy overrides. Restrict command reads as well as writes.
            let profile = #"permissions={openbot={filesystem={":workspace_roots"={"."="write",".git"="read",".env"="deny",".claude"="read",".opencode"="read",".codex"="read",".agents"="read",".aws"="deny","**/.env*"="deny","**/*.pem"="deny","**/*.key"="deny"},":minimal"="read","/usr"="read","/bin"="read","/opt/homebrew"="read","/Applications/Xcode.app"="read","/Library/Developer"="read",":tmpdir"="write"},network={enabled=false}}}"#
            let scopedProfile = readOnly ? profile.replacingOccurrences(of: #""."="write""#, with: #""."="read""#) : profile
            arguments = ["exec", "--json", "--ignore-user-config", "--ignore-rules", "-c", scopedProfile,
                         "-c", "default_permissions=\"openbot\"", "-c", "approval_policy=\"\(request.approval ?? "never")\""] + model
            if let effort = request.effort {
                let catalog = URL(fileURLWithPath: home).appendingPathComponent(".codex/models_cache.json")
                let choices = Self.codexEfforts(model: request.model, catalog: catalog)
                guard choices.contains(effort) else {
                    let hint = choices.isEmpty ? "Omit effort." : "Choose " + choices.joined(separator: ", ") + "."
                    throw DevelopmentFailure("Unsupported Codex effort for this model. " + hint)
                }
                arguments += ["-c", "model_reasoning_effort=\"\(effort)\""]
            }
            if let id { arguments += ["resume", id] }
            arguments += ["-"]
        case .claude:
            arguments = ["--print", "--output-format", "stream-json", "--verbose", "--restricted", "--safe-mode",
                         "--strict-mcp-config", "--permission-mode", readOnly ? "dontAsk" : "acceptEdits", "--permission-prompts", "none",
                         "--settings", #"{"permissions":{"deny":["Read(**/.env*)","Read(**/*.pem)","Read(**/*.key)","Edit(**/.env*)","Edit(**/*.pem)","Edit(**/*.key)"]}}"#,
                         "--tools", readOnly ? "Read,Glob,Grep" : "Read,Glob,Grep,Edit,Write"] + model
            if let effort = request.effort {
                guard ["low","medium","high","xhigh","max"].contains(effort) else {
                    throw DevelopmentFailure("Unsupported Claude effort. Use low, medium, high, xhigh or max.")
                }
                arguments += ["--effort", effort]
            }
            if let id { arguments += ["--resume", id] }
        case .opencode:
            guard request.effort == nil else { throw DevelopmentFailure("OpenCode uses model=provider/model#variant, not effort.") }
            arguments = ["run", "--standalone", "--format", "json"] + model
            if let id { arguments += ["--session", id] }
            environment["OPENCODE_CONFIG_PROJECT_DISABLE"] = "1"
            environment["OPENCODE_DISABLE_AUTOUPDATE"] = "1"
            var rules = [["action":"*", "resource":"*", "effect":"deny"]]
            for action in ["read", "edit", "glob", "grep", "list"] where !readOnly || action != "edit" {
                rules.append(["action": action, "resource":"*", "effect":"allow"])
            }
            for resource in [".git/*", ".opencode/*", "opencode.json*", "**/.env*", "*.pem", "*.key", ".aws/*", ".codex/*", ".claude/*"] {
                rules.append(["action":"*", "resource":resource, "effect":"deny"])
            }
            let data = try JSONSerialization.data(withJSONObject: ["permissions": rules])
            environment["OPENCODE_CONFIG_CONTENT"] = String(decoding: data, as: UTF8.self)
        }
    }

    static func validID(_ value: String, _ provider: DevelopmentProvider) -> Bool {
        if provider == .opencode {
            return value.range(of: #"^ses_[A-Za-z0-9_-]{4,128}$"#, options: .regularExpression) != nil
        }
        return UUID(uuidString: value) != nil
    }

    enum Event: Equatable, Sendable {
        case session(String), progress(String), message(String), permission(String), error(String)
    }

    // Only the provider's outer envelope is control data. Never recursively decode a tool's output.
    func events(_ line: String) -> [Event] {
        typealias Object = [String: Any]
        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object,
              let type = json["type"] as? String else { return [] }
        var events: [Event] = []
        func session(_ raw: Any?) {
            if let id = raw as? String, Self.validID(id, provider) { events.append(.session(id)) }
        }
        if type == "error" || type == "turn.failed" {
            let error = json["error"] as? Object
            return [.error(error?["message"] as? String ?? json["message"] as? String ?? "Provider error")]
        }
        switch provider {
        case .codex:
            if type == "thread.started" { session(json["thread_id"]) }
            if type == "item.started" || type == "item.completed",
               let item = json["item"] as? Object, let kind = item["type"] as? String {
                if kind == "agent_message", type == "item.completed", let text = item["text"] as? String {
                    events.append(.message(text))
                } else if kind == "file_change", let changes = item["changes"] as? [Object] {
                    events.append(.progress("Files: " + changes.compactMap { $0["path"] as? String }.joined(separator: ", ")))
                } else if kind == "command_execution" { events.append(.progress(type == "item.started" ? "Running a check" : "Command finished")) }
            }
        case .claude:
            if type == "system", json["subtype"] as? String == "init" { session(json["session_id"]) }
            if type == "assistant", let message = json["message"] as? Object, let blocks = message["content"] as? [Object] {
                for block in blocks where block["type"] as? String == "tool_use" {
                    events.append(.progress(block["name"] as? String ?? "Using tool"))
                }
            }
            if type == "result" {
                session(json["session_id"])
                let result = json["result"] as? String ?? ""
                if let denied = json["permission_denials"] as? [Object], !denied.isEmpty {
                    events.append(.permission("Provider denied: " + denied.compactMap { $0["tool_name"] as? String }.joined(separator: ", ")))
                } else if json["is_error"] as? Bool == true { events.append(.error(result)) }
                else { events.append(.message(result)) }
            }
        case .opencode:
            session(json["sessionID"])
            if let part = json["part"] as? Object {
                if type == "text", let text = part["text"] as? String { events.append(.message(text)) }
                if type == "tool_use" { events.append(.progress(part["tool"] as? String ?? "Using tool")) }
            }
        }
        return events
    }

    static func failure(_ text: String) -> String {
        let lower = text.lowercased()
        if ["429","quota","rate limit","usage limit","credit","rate_limit"].contains(where: lower.contains) {
            return "Usage limit or quota reached. Check the provider before resuming."
        }
        if ["401","403","login","log in","sign in","unauthorized","authenticat","api key","api_key"].contains(where: lower.contains) {
            return "Authentication failed. Sign in with the local CLI first."
        }
        return String(AgentRuntimeLogger.redactSecrets(in: text).prefix(500))
    }
}
