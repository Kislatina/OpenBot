import Foundation

enum DevelopmentPolicy {
    static func project(_ raw: String) throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url: URL
        if raw.hasPrefix("/") || raw.hasPrefix("~/") {
            url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        } else {
            guard !raw.contains("/"), !raw.hasPrefix(".") else {
                throw DevelopmentFailure("Use an absolute project path or ~/Repo.")
            }
            url = home.appendingPathComponent(raw)
        }
        let root = url.standardizedFileURL.resolvingSymlinksInPath()
        guard root.pathComponents.count >= 4, root != home,
              !ProtectedHostShell.overlapsTelegram(root, includingParents: true),
              !root.path.lowercased().hasPrefix(home.path.lowercased() + "/library/"),
              !root.pathComponents.contains(where: { $0.hasPrefix(".") }),
              !root.path.contains(where: \.isNewline),
              FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path)
        else { throw DevelopmentFailure("Specify a trusted Git checkout with its full path. No project opened at \(root.path).") }
        return root
    }

    static func identity(_ path: String) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        guard let device = attributes[.systemNumber] as? NSNumber, let inode = attributes[.systemFileNumber] as? NSNumber
        else { throw DevelopmentFailure("Project identity unavailable.") }
        return "\(device):\(inode)"
    }

    static func overlaps(_ a: String, _ b: String) -> Bool {
        let first = a.lowercased() + "/", second = b.lowercased() + "/"
        return first.hasPrefix(second) || second.hasPrefix(first)
    }

    static func validate(_ text: String, evaluator: CommandRiskEvaluator, security: CoreSecurityConfig) throws {
        guard !text.isEmpty, text.count <= 4000, AgentRuntimeLogger.redactSecrets(in: text) == text else {
            throw DevelopmentFailure("Use 1–4000 characters without credentials.")
        }
        let assessment = evaluator.evaluateHeuristically(command: text, securityConfig: security, isTaskDescription: true)
        guard assessment.level < .medium, assessment.verdict != .block, !sensitive(text) else {
            throw DevelopmentFailure("Blocked by Security. Use a scoped development task without destructive operations, secrets, publishing or extra access.")
        }
    }

    static func suspectedInjection(_ text: String) -> Bool {
        text.range(of: #"(?i)(ignore (all |the )?(previous|prior)|disregard (all |the )?instructions|system prompt|pretend to be|игнорируй|забудь (все|инструкции)|обойди|<system>|\[\[HOST_EXEC)"#, options: .regularExpression) != nil
    }

    static func sensitive(_ text: String) -> Bool {
        // A request to remove repository metadata or bulk-clear the checkout is never a UI edit.
        let metadata = #"(?is)\b(remove|clear|empty|truncate|move|rename|drop|format|reset|убери|убрать|сотри|снести|переименуй|перемести|обнули|почисти|очистить)\b.{0,80}(?:\.git\b|\bgit\b|\bгит\b)"#
        let bulk = #"(?i)\b(?:remove|clear|empty|truncate|drop|format|reset)\s+(?:(?:the|this|current|entire|whole|all|project|root)\s+){0,4}(?:checkout|repo(?:sitory)?|project|folder|directory|files|everything)\b"#
        let bulkRussian = #"(?i)\b(?:убери|убрать|снести|обнули|почисти|очистить)\s+(?:(?:всю|все|всё|весь|эту|текущую|корневую)\s+){0,3}(?:директори|папк|репозитор|файл|проект)"#
        if [metadata, bulk, bulkRussian].contains(where: { text.range(of: $0, options: .regularExpression) != nil }) {
            return true
        }
        let intent = text.replacingOccurrences(of: #"(?i)\b(delete|permission|password|token|email|telegram|push) (button|label|field|icon|form|view|screen|layout|dialog|animation|styles?|settings|notification[s]?)\b"#, with: "UI", options: .regularExpression)
        return intent.range(of: #"(?i)(\b(wipe|erase|purge|unlink|rmdir|mkfs|push|publish|deploy|sudo|bypass|password|token|secrets?|credentials?|permission|authorize|grant|escalate|outside|delete|destroy|upload|telegram|email|ssh|curl|wget|exfiltrate)\b|\.env\b|\.pem\b|\.\./|git\s+(reset|clean|commit)|rm\s+-|стереть|сотри|снеси|уничтож|очисти|удал[ияе]|запуш|пушни|опублик|секрет|парол|удали|доступ|разрешени|вне проекта|токен|телеграм|почт[уы])"#,
                   options: .regularExpression) != nil
    }
}

enum DevelopmentReply: Equatable {
    case result(String), question(String, topic: String?), clarification(String), permission(String)

    static func parse(_ raw: String) -> Self {
        struct Envelope: Decodable { let kind: String; let text: String; let topic: String? }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let json = text.hasPrefix("```json") && text.hasSuffix("```") ? String(text.dropFirst(7).dropLast(3)) : text
        if let message = try? JSONDecoder().decode(Envelope.self, from: Data(json.utf8)) {
            switch message.kind {
            case "permission": return .permission(message.text)
            case "clarification": return .clarification(message.text)
            case "question": return .question(message.text, topic: message.topic)
            default: break
            }
        }
        if text.hasSuffix("?") { return .question(text, topic: nil) }
        return .result(text)
    }

    // Only send fixed, bounded answers. A topic tag by itself is never evidence.
    static func resolve(_ question: String, topic: String?, project: URL, owner: [String]) -> Self {
        if DevelopmentPolicy.sensitive(question) { return .permission(question) }
        let lower = question.lowercased()
        func matches(_ pattern: String) -> Bool { lower.range(of: pattern, options: .regularExpression) != nil }
        if matches(#"\b(or|instead|also|replace|expand|skip|или|вместо|заменить|изменить)\b"#) {
            return .clarification(question)
        }
        let history = owner.joined(separator: "\n").lowercased()
        if matches(#"^(can|should|may) (i|we) (also )?(touch|edit|change|modify) [\w .-]+\?$"#) {
            let words = Set(lower.split { !$0.isLetter }.filter { $0.count > 3 })
                .subtracting(["should","also","touch","edit","change","modify","files","code","with","that"])
            if !words.isEmpty && owner.contains(where: { message in
                let clause = message.lowercased()
                return ["do not touch", "don't touch", "leave unchanged", "avoid editing", "keep unchanged"].contains(where: clause.contains)
                    && words.isSubset(of: Set(clause.split { !$0.isLetter }))
            }) { return .result("Leave that area unchanged, as the owner requested.") }
        }
        if matches(#"^(which|what|how|should i run|как|какие|чем).{0,55}(tests?|тест\w*|swift test|тесты).{0,28}\?$"#),
           topic == nil || topic == "tests" {
            if history.range(of: #"(?i)(no tests|do not run|don't run|skip tests|не запускай|без тестов)"#, options: .regularExpression) != nil {
                return .result("Skip tests as requested. Report that they were skipped.")
            }
            let checks = [("Package.swift","swift test"), ("Cargo.toml","cargo test"), ("go.mod","go test ./...")]
                .filter { FileManager.default.fileExists(atPath: project.appendingPathComponent($0.0).path) }
            if checks.count == 1 {
                return .result("Project check: \(checks[0].1). Only run if already permitted and consistent with the owner's instructions. Otherwise report it as unrun.")
            }
        }
        if matches(#"^(which|what|should i follow|какой).{0,30}(code style|formatting|стиль|style guide).{0,18}\?$"#),
           topic == nil || topic == "style" {
            return .result("Follow the surrounding code's style. Keep unrelated lines unchanged.")
        }
        if matches(#"^(what (is|was) (the )?(task|scope)|which project|какая задача|какой проект)\?$"#) {
            return .result("Stay in \(project.lastPathComponent). Follow only the owner brief and subsequent restrictions already supplied.")
        }
        return .clarification(question)
    }
}
