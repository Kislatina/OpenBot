import Foundation

/// Represents a single extracted prompt-based tool call with its source order.
public struct ExtractedToolCall: Equatable, Sendable {
    public let tag: String
    public let payload: String
    public let location: Int

    public init(tag: String, payload: String, location: Int = 0) {
        self.tag = tag
        self.payload = payload
        self.location = location
    }
}

/// Unified parser and sanitizer for OpenBot prompt-based tool blocks (`[[TAG]]...[[/TAG]]`)
/// with fallback support for leaked native model tool-call formats such as DeepSeek DSML
/// (`< | DSML | invoke name="...">`, `<｜DSML｜invoke name="...">`), Anthropic/XML `<invoke>`,
/// and Qwen/Hermes `<tool_call>` JSON blocks.
public enum ToolBlockParser {

    /// Tools whose payload is expected to be a plain string (shell command, skill slug, purpose, etc.)
    /// rather than a JSON object when unwrapped from a single-parameter DSML/JSON call.
    private static let plainTextSingleParamTools: Set<String> = [
        "HOST_EXEC",
        "VM_EXEC",
        "SKILL_READ",
        "SKILL_CREATE",
        "CALL_OWNER",
        "VOICE_RETRANSCRIBE"
    ]

    /// Preferred parameter names to unwrap directly for plain-text tools.
    private static let plainTextPreferredKeys: [String: [String]] = [
        "HOST_EXEC": ["command", "cmd", "script", "shell"],
        "VM_EXEC": ["command", "cmd", "script", "shell"],
        "SKILL_READ": ["slug", "id", "skill_id", "skill", "name"],
        "SKILL_CREATE": ["spec", "content", "markdown", "skill"],
        "CALL_OWNER": ["purpose", "reason", "message", "topic"],
        "VOICE_RETRANSCRIBE": ["engine", "audio_path", "path"]
    ]

    // MARK: - Extraction

    /// Extracts ALL occurrences of any known tool tag from `text` in their original order.
    /// Prevents silently dropping a 2nd or 3rd tool block when the model emits multiple tools in one turn.
    public static func extractAll(from text: String, knownTags: [String]) -> [ExtractedToolCall] {
        var found: [ExtractedToolCall] = []
        let nsText = text as NSString
        let fullLength = nsText.length

        for tag in knownTags {
            let upperTag = tag.uppercased()
            // 1. All [[TAG]]...[[/TAG]] occurrences
            let openToken = "[[\(tag)]]"
            let closeToken = "[[/\(tag)]]"
            var searchStart = text.startIndex
            var matchedBracket = false
            while searchStart < text.endIndex,
                  let startRange = text.range(of: openToken, range: searchStart..<text.endIndex),
                  let endRange = text.range(of: closeToken, range: startRange.upperBound..<text.endIndex) {
                let body = String(text[startRange.upperBound..<endRange.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let loc = NSRange(startRange, in: text).location
                if !body.isEmpty || upperTag == "LOOP_LIST" || upperTag == "NO_ACTION" || upperTag == "NO_REPLY" {
                    found.append(ExtractedToolCall(tag: upperTag, payload: body, location: loc))
                    matchedBracket = true
                }
                searchStart = endRange.upperBound
            }
            if matchedBracket { continue }

            // 2. All DSML / XML <invoke name="TAG"> occurrences (including namespaced e.g. <atem:invoke>)
            let escapedTag = NSRegularExpression.escapedPattern(for: tag)
            let invokePattern = #"<(?:\s*[|｜]\s*DSML\s*[|｜]\s*|[a-z0-9_-]+:)?invoke\b[^>]*\bname\s*=\s*["']"# + escapedTag + #"["'][^>]*>([\s\S]*?)</(?:\s*[|｜]\s*DSML\s*[|｜]\s*|[a-z0-9_-]+:)?invoke\s*>"#
            if let invokeRegex = try? NSRegularExpression(pattern: invokePattern, options: [.caseInsensitive]) {
                let matches = invokeRegex.matches(in: text, options: [], range: NSRange(location: 0, length: fullLength))
                var matchedInvoke = false
                for match in matches where match.numberOfRanges >= 2 {
                    let innerBody = nsText.substring(with: match.range(at: 1))
                    if let payload = parseInvokeParameters(innerBody: innerBody, toolTag: tag) {
                        found.append(ExtractedToolCall(tag: upperTag, payload: payload, location: match.range.location))
                        matchedInvoke = true
                    }
                }
                if matchedInvoke { continue }
            }

            // 3. All <tool_call>{"name": "TAG", ...}</tool_call> occurrences
            if let jsonPattern = try? NSRegularExpression(pattern: #"<tool_call\b[^>]*>([\s\S]*?)</tool_call\s*>"#, options: [.caseInsensitive]) {
                let matches = jsonPattern.matches(in: text, options: [], range: NSRange(location: 0, length: fullLength))
                for match in matches where match.numberOfRanges >= 2 {
                    let rawJSON = nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let data = rawJSON.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let name = obj["name"] as? String,
                          name.caseInsensitiveCompare(tag) == .orderedSame else {
                        continue
                    }
                    if let argsDict = obj["arguments"] as? [String: Any] {
                        var stringValues: [String: String] = [:]
                        for (k, v) in argsDict {
                            if let s = v as? String { stringValues[k] = s }
                        }
                        if let formatted = formatParameters(argsDict, stringValues: stringValues, for: tag) {
                            found.append(ExtractedToolCall(tag: upperTag, payload: formatted, location: match.range.location))
                        }
                    } else if let argsString = obj["arguments"] as? String {
                        let trimmed = argsString.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            found.append(ExtractedToolCall(tag: upperTag, payload: trimmed, location: match.range.location))
                        }
                    }
                }
            }
        }

        return found.sorted { $0.location < $1.location }
    }

    /// Extracts the payload for `tag` from `text`.
    /// Checks in order:
    /// 1. Standard `[[TAG]]...[[/TAG]]`
    /// 2. DeepSeek DSML or XML `<...invoke name="TAG">...</...invoke>`
    /// 3. `<tool_call>{"name": "TAG", "arguments": ...}</tool_call>`
    public static func extract(named tag: String, from text: String) -> String? {
        if let standard = extractBracketBlock(named: tag, from: text) {
            return standard
        }
        if let dsml = extractInvokeBlock(named: tag, from: text) {
            return dsml
        }
        if let toolCall = extractJSONToolCallBlock(named: tag, from: text) {
            return toolCall
        }
        return nil
    }

    private static func extractBracketBlock(named tag: String, from text: String) -> String? {
        guard let startRange = text.range(of: "[[\(tag)]]"),
              let endRange = text.range(of: "[[/\(tag)]]", range: startRange.upperBound..<text.endIndex) else {
            return nil
        }
        let body = String(text[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    /// Parses DeepSeek DSML (`< | DSML | invoke name="TAG">` / `<｜DSML｜invoke name="TAG">`)
    /// and standard or namespaced XML `<invoke name="TAG">` / `<atem:invoke name="TAG">` blocks.
    private static func extractInvokeBlock(named tag: String, from text: String) -> String? {
        let escapedTag = NSRegularExpression.escapedPattern(for: tag)
        // Matches optional DSML or XML namespace prefix like `< | DSML | invoke ...>`, `<atem:invoke ...>`, or `<invoke ...>`
        let invokePattern = #"<(?:\s*[|｜]\s*DSML\s*[|｜]\s*|[a-z0-9_-]+:)?invoke\b[^>]*\bname\s*=\s*["']"# + escapedTag + #"["'][^>]*>([\s\S]*?)</(?:\s*[|｜]\s*DSML\s*[|｜]\s*|[a-z0-9_-]+:)?invoke\s*>"#
        guard let invokeRegex = try? NSRegularExpression(pattern: invokePattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        guard let match = invokeRegex.firstMatch(in: text, options: [], range: fullRange),
              match.numberOfRanges >= 2 else {
            return nil
        }

        let innerBody = nsText.substring(with: match.range(at: 1))
        return parseInvokeParameters(innerBody: innerBody, toolTag: tag)
    }

    private static func parseInvokeParameters(innerBody: String, toolTag: String) -> String? {
        let paramPattern = #"<(?:\s*[|｜]\s*DSML\s*[|｜]\s*|[a-z0-9_-]+:)?parameter\b([^>]*)>([\s\S]*?)</(?:\s*[|｜]\s*DSML\s*[|｜]\s*|[a-z0-9_-]+:)?parameter\s*>"#
        guard let paramRegex = try? NSRegularExpression(pattern: paramPattern, options: [.caseInsensitive]) else {
            let trimmed = innerBody.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let nsInner = innerBody as NSString
        let matches = paramRegex.matches(in: innerBody, options: [], range: NSRange(location: 0, length: nsInner.length))

        if matches.isEmpty {
            let trimmed = decodeXMLEntities(innerBody.trimmingCharacters(in: .whitespacesAndNewlines))
            return trimmed.isEmpty ? nil : trimmed
        }

        var params: [String: Any] = [:]
        var stringValues: [String: String] = [:]

        for match in matches where match.numberOfRanges >= 3 {
            let attrs = nsInner.substring(with: match.range(at: 1))
            let rawValue = decodeXMLEntities(nsInner.substring(with: match.range(at: 2)))
            guard let name = extractAttribute(named: "name", from: attrs), !name.isEmpty else {
                continue
            }
            let stringAttr = extractAttribute(named: "string", from: attrs)?.lowercased()
            let trimmedValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            stringValues[name] = trimmedValue

            if stringAttr == "false" {
                params[name] = parseTypedJSONValue(trimmedValue)
            } else {
                params[name] = rawValue
            }
        }

        guard !params.isEmpty else { return nil }
        return formatParameters(params, stringValues: stringValues, for: toolTag)
    }

    /// Parses `<tool_call>{"name": "TAG", "arguments": {...}}</tool_call>` blocks.
    private static func extractJSONToolCallBlock(named tag: String, from text: String) -> String? {
        let pattern = #"<tool_call\b[^>]*>([\s\S]*?)</tool_call\s*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        for match in matches where match.numberOfRanges >= 2 {
            let rawJSON = nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = rawJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = obj["name"] as? String,
                  name.caseInsensitiveCompare(tag) == .orderedSame else {
                continue
            }
            if let argsDict = obj["arguments"] as? [String: Any] {
                var stringValues: [String: String] = [:]
                for (k, v) in argsDict {
                    if let s = v as? String { stringValues[k] = s }
                }
                return formatParameters(argsDict, stringValues: stringValues, for: tag)
            }
            if let argsString = obj["arguments"] as? String {
                let trimmed = argsString.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }
        return nil
    }

    private static func formatParameters(
        _ params: [String: Any],
        stringValues: [String: String],
        for toolTag: String
    ) -> String? {
        let upperTag = toolTag.uppercased()
        if plainTextSingleParamTools.contains(upperTag) {
            if let preferred = plainTextPreferredKeys[upperTag] {
                for key in preferred {
                    if let value = stringValues[key], !value.isEmpty {
                        return value
                    }
                }
            }
            if stringValues.count == 1, let onlyValue = stringValues.values.first, !onlyValue.isEmpty {
                return onlyValue
            }
        }

        guard JSONSerialization.isValidJSONObject(params),
              let data = try? JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]),
              let jsonString = String(data: data, encoding: .utf8) else {
            return nil
        }
        return jsonString
    }

    private static func extractAttribute(named attr: String, from attributesText: String) -> String? {
        let escapedAttr = NSRegularExpression.escapedPattern(for: attr)
        let pattern = #"\b"# + escapedAttr + #"\s*=\s*["']([^"']*)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = attributesText as NSString
        guard let match = regex.firstMatch(in: attributesText, options: [], range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    private static func parseTypedJSONValue(_ raw: String) -> Any {
        if raw.lowercased() == "true" { return true }
        if raw.lowercased() == "false" { return false }
        if let intVal = Int(raw) { return intVal }
        if let doubleVal = Double(raw) { return doubleVal }
        if (raw.hasPrefix("{") && raw.hasSuffix("}")) || (raw.hasPrefix("[") && raw.hasSuffix("]")),
           let data = raw.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) {
            return parsed
        }
        return raw
    }

    private static func decodeXMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: - Stripping & Detection

    /// Returns `true` if `text` contains any leaked native tool-calling markup
    /// (DeepSeek DSML, `<｜tool▁calls▁begin｜>`, `<function_calls>`, `<tool_call>`).
    public static func containsLeakedToolMarkup(_ text: String) -> Bool {
        for pattern in leakedMarkupPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let ns = text as NSString
                if regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) != nil {
                    return true
                }
            }
        }
        return false
    }

    /// Returns `true` if `text` contains any opened `[[TAG]]` from `knownTags` that is missing
    /// its matching `[[/TAG]]` closing marker (e.g. truncated output or a mismatched closing tag
    /// like `[[MEMORY_SEARCH]] ... [[/MEMORY_READ]]`).
    public static func containsMalformedBracketToolMarkup(_ text: String, knownTags: [String]) -> Bool {
        for tag in knownTags {
            let upperTag = tag.uppercased()
            if upperTag == "NO_ACTION" || upperTag == "NO_REPLY" { continue }
            let openToken = "[[\(tag)]]"
            let closeToken = "[[/\(tag)]]"
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let startRange = text.range(of: openToken, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
                guard let endRange = text.range(of: closeToken, options: [.caseInsensitive], range: startRange.upperBound..<text.endIndex) else {
                    return true
                }
                searchStart = endRange.upperBound
            }
        }
        return false
    }

    /// Returns `true` when the assistant response explicitly signals that no text message should be sent
    /// (e.g. `[[NO_ACTION]][[/NO_ACTION]]`, `[[NO_ACTION]]`, `[[NO_REPLY]][[/NO_REPLY]]`, `[[NO_REPLY]]`)
    /// with no other user-facing text.
    public static func isExplicitSilentReply(_ text: String) -> Bool {
        let silentTags = ["NO_ACTION", "NO_REPLY"]
        let hasSilentMarker = silentTags.contains { tag in
            text.range(of: "[[\(tag)]]", options: [.caseInsensitive]) != nil
        }
        guard hasSilentMarker else { return false }
        let stripped = stripToolBlocks(named: silentTags, from: text)
        return stripped.isEmpty
    }

    /// Strips all occurrences of `[[TAG]]...[[/TAG]]` for the given `tags`, plus standalone
    /// `[[NO_ACTION]]` / `[[NO_REPLY]]` markers and any leaked DSML / XML / `<tool_call>` /
    /// DeepSeek tool-call markup so raw protocol blocks never reach users.
    public static func stripToolBlocks(named tags: [String], from text: String) -> String {
        var copy = text
        for tag in tags {
            while let startRange = copy.range(of: "[[\(tag)]]", options: [.caseInsensitive]),
                  let endRange = copy.range(of: "[[/\(tag)]]", options: [.caseInsensitive], range: startRange.upperBound..<copy.endIndex) {
                copy.removeSubrange(startRange.lowerBound..<endRange.upperBound)
            }
            if tag.caseInsensitiveCompare("NO_ACTION") == .orderedSame
                || tag.caseInsensitiveCompare("NO_REPLY") == .orderedSame {
                while let bareRange = copy.range(of: "[[\(tag)]]", options: [.caseInsensitive]) {
                    copy.removeSubrange(bareRange)
                }
                while let bareCloseRange = copy.range(of: "[[/\(tag)]]", options: [.caseInsensitive]) {
                    copy.removeSubrange(bareCloseRange)
                }
            }
        }
        // Also strip mismatched `[[KNOWN_TAG]]...[[/OTHER_KNOWN_TAG]]` blocks so typoed tool markup never leaks to users.
        for tag in tags {
            while let startRange = copy.range(of: "[[\(tag)]]", options: [.caseInsensitive]) {
                var earliestClose: Range<String.Index>?
                for otherTag in tags {
                    if let closeRange = copy.range(of: "[[/\(otherTag)]]", options: [.caseInsensitive], range: startRange.upperBound..<copy.endIndex) {
                        if earliestClose == nil || closeRange.lowerBound < earliestClose!.lowerBound {
                            earliestClose = closeRange
                        }
                    }
                }
                if let closeRange = earliestClose {
                    copy.removeSubrange(startRange.lowerBound..<closeRange.upperBound)
                } else {
                    break
                }
            }
        }
        copy = stripLeakedToolMarkup(from: copy)
        return copy.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strips a single `[[TAG]]...[[/TAG]]` block (all occurrences) and any leaked native tool markup.
    public static func stripBlock(named tag: String, from text: String) -> String {
        stripToolBlocks(named: [tag], from: text)
    }

    /// Strips all leaked native tool-calling markup (DeepSeek DSML, `<function_calls>`, `<tool_call>`,
    /// DeepSeek V3 `<｜tool▁calls▁begin｜>`, including truncated/unclosed blocks).
    public static func stripLeakedToolMarkup(from text: String) -> String {
        var copy = text
        for pattern in leakedMarkupPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let ns = copy as NSString
            copy = regex.stringByReplacingMatches(
                in: copy,
                options: [],
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
        }
        // Collapse 3+ consecutive newlines left behind after stripping blocks.
        if let nlRegex = try? NSRegularExpression(pattern: #"\n{3,}"#, options: []) {
            let ns = copy as NSString
            copy = nlRegex.stringByReplacingMatches(
                in: copy,
                options: [],
                range: NSRange(location: 0, length: ns.length),
                withTemplate: "\n\n"
            )
        }
        return copy.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ordered patterns from complete container blocks down to standalone or truncated leaked tags.
    private static let leakedMarkupPatterns: [String] = [
        // 1. DeepSeek DSML container: < | DSML | calls>...</ | DSML | calls> or <｜DSML｜function_calls>...</｜DSML｜function_calls>
        #"<\s*[|｜]\s*DSML\s*[|｜]\s*(?:function_)?calls\b[^>]*>[\s\S]*?</\s*[|｜]\s*DSML\s*[|｜]\s*(?:function_)?calls\s*>"#,
        // 2. Standalone DeepSeek DSML invoke block
        #"<\s*[|｜]\s*DSML\s*[|｜]\s*invoke\b[^>]*>[\s\S]*?</\s*[|｜]\s*DSML\s*[|｜]\s*invoke\s*>"#,
        // 3. Unclosed/truncated DeepSeek DSML block (e.g. cut off by max_tokens)
        #"<\s*[|｜]\s*DSML\s*[|｜]\s*(?:function_)?(?:calls|invoke|parameter)\b[\s\S]*$"#,
        // 4. Stray DSML closing tags
        #"</\s*[|｜]\s*DSML\s*[|｜]\s*[^>]*>"#,
        // 5. DeepSeek V3 token-style tool call blocks
        #"<｜tool▁calls▁begin｜>[\s\S]*?(?:<｜tool▁calls▁end｜>|$)"#,
        #"<｜tool▁call▁begin｜>[\s\S]*?(?:<｜tool▁call▁end｜>|$)"#,
        // 6. Anthropic/XML or namespaced function_calls block (closed or truncated), e.g. <atem:function_calls>
        #"<(?:[a-z0-9_-]+:)?function_calls\b[^>]*>[\s\S]*?(?:</(?:[a-z0-9_-]+:)?function_calls\s*>|$)"#,
        // 7. Standalone XML or namespaced invoke block (closed or truncated), e.g. <atem:invoke>
        #"<(?:[a-z0-9_-]+:)?invoke\b[^>]*>[\s\S]*?(?:</(?:[a-z0-9_-]+:)?invoke\s*>|$)"#,
        // 8. Qwen/Hermes or namespaced <tool_call> block (closed or truncated)
        #"<(?:[a-z0-9_-]+:)?tool_call\b[^>]*>[\s\S]*?(?:</(?:[a-z0-9_-]+:)?tool_call\s*>|$)"#
    ]
}
