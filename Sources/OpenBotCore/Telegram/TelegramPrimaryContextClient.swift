import Foundation

// MARK: - Primary Telegram Read-Only Context Models

public enum PrimaryTelegramAction: String, Codable, Equatable, Sendable {
    case status
    case dialogs
    case read
    case readBatch = "read_batch"
    case search
}

public struct PrimaryTelegramQuery: Equatable, Sendable {
    public let action: PrimaryTelegramAction
    public let chat: String?
    /// Multiple chats for `read_batch` (chat IDs, @usernames, or titles).
    public let chats: [String]?
    public let query: String?
    public let limit: Int?
    public let unreadOnly: Bool
    /// Optional chat type filter: `["private"]`, `["group"]`, `["channel"]`, `["bot"]`.
    public let chatTypes: [String]?

    public init(
        action: PrimaryTelegramAction,
        chat: String? = nil,
        chats: [String]? = nil,
        query: String? = nil,
        limit: Int? = nil,
        unreadOnly: Bool = false,
        chatTypes: [String]? = nil
    ) {
        self.action = action
        self.chat = chat
        self.chats = chats
        self.query = query
        self.limit = limit
        self.unreadOnly = unreadOnly
        self.chatTypes = chatTypes
    }

    public static func normalizeChatTypes(_ rawList: [String]) -> [String] {
        var result: [String] = []
        for raw in rawList {
            let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let mapped: String
            switch norm {
            case "dm", "dms", "direct", "user", "users", "private":
                mapped = "private"
            case "group", "groups", "supergroup", "megagroup":
                mapped = "group"
            case "channel", "channels":
                mapped = "channel"
            case "bot", "bots":
                mapped = "bot"
            default:
                continue
            }
            if !result.contains(mapped) {
                result.append(mapped)
            }
        }
        return result
    }

    /// Parses an agent `[[PRIMARY_TG]] ... [[/PRIMARY_TG]]` payload (JSON or shorthand text).
    public static func parse(_ raw: String) -> PrimaryTelegramQuery? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strip optional fenced code block wrappers (```json ... ```)
        var cleaned = trimmed
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let bodyLines = Array(lines.dropFirst())
                let withoutClosing = bodyLines.last?.trimmingCharacters(in: .whitespaces) == "```"
                    ? Array(bodyLines.dropLast())
                    : Array(bodyLines)
                cleaned = withoutClosing.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 1. Try JSON object parsing first
        if let data = cleaned.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let rawAction = ((obj["action"] as? String) ?? (obj["cmd"] as? String) ?? (obj["type"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            let chatVal: String? = {
                if let s = obj["chat"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let s = obj["chat_id"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let n = obj["chat_id"] as? NSNumber {
                    return n.stringValue
                }
                if let n = obj["chat"] as? NSNumber {
                    return n.stringValue
                }
                if let s = obj["username"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let s = obj["peer"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return nil
            }()

            let queryVal = ((obj["query"] as? String) ?? (obj["search"] as? String) ?? (obj["q"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let nonEmptyQuery = (queryVal?.isEmpty == false) ? queryVal : nil

            let limitVal: Int? = {
                if let i = obj["limit"] as? Int { return i }
                if let n = obj["limit"] as? NSNumber { return n.intValue }
                if let s = obj["limit"] as? String, let i = Int(s) { return i }
                return nil
            }()

            let unreadOnly: Bool = {
                if let b = obj["unread_only"] as? Bool { return b }
                if let b = obj["unreadOnly"] as? Bool { return b }
                if let b = obj["unread"] as? Bool { return b }
                return false
            }()

            let chatTypesVal: [String]? = {
                if let arr = obj["chat_types"] as? [String] {
                    let norm = normalizeChatTypes(arr)
                    return norm.isEmpty ? nil : norm
                }
                if let single = (obj["chat_type"] as? String) ?? (obj["chat_types"] as? String) {
                    let parts = single.split(separator: ",").map(String.init)
                    let norm = normalizeChatTypes(parts)
                    return norm.isEmpty ? nil : norm
                }
                return nil
            }()

            let chatsVal: [String]? = {
                if let arr = obj["chats"] as? [String] {
                    let cleaned = arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    return cleaned.isEmpty ? nil : cleaned
                }
                if let arr = obj["chats"] as? [Any] {
                    let cleaned = arr.compactMap { item -> String? in
                        if let s = item as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
                        if let n = item as? NSNumber { return n.stringValue }
                        return nil
                    }.filter { !$0.isEmpty }
                    return cleaned.isEmpty ? nil : cleaned
                }
                return nil
            }()

            switch rawAction {
            case "status", "check", "whoami", "info", "me":
                return PrimaryTelegramQuery(action: .status)
            case "dialogs", "chats", "list", "list_chats", "list_dialogs", "recent":
                return PrimaryTelegramQuery(action: .dialogs, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
            case "unread", "unread_chats", "unread_messages":
                return PrimaryTelegramQuery(action: .dialogs, query: nonEmptyQuery, limit: limitVal, unreadOnly: true, chatTypes: chatTypesVal)
            case "read_batch", "batch_read", "read_many", "read_multiple":
                return PrimaryTelegramQuery(action: .readBatch, chat: chatVal, chats: chatsVal, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
            case "read", "read_chat", "read_messages", "messages", "history", "get_messages":
                if let chatsVal, !chatsVal.isEmpty {
                    return PrimaryTelegramQuery(action: .readBatch, chat: chatVal, chats: chatsVal, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
                }
                return PrimaryTelegramQuery(action: .read, chat: chatVal, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
            case "search", "search_messages", "find":
                return PrimaryTelegramQuery(action: .search, chat: chatVal, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
            default:
                if let chatsVal, !chatsVal.isEmpty {
                    return PrimaryTelegramQuery(action: .readBatch, chat: chatVal, chats: chatsVal, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
                }
                if chatVal != nil {
                    return PrimaryTelegramQuery(action: .read, chat: chatVal, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
                }
                if nonEmptyQuery != nil {
                    return PrimaryTelegramQuery(action: .search, query: nonEmptyQuery, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
                }
                return PrimaryTelegramQuery(action: .dialogs, limit: limitVal, unreadOnly: unreadOnly, chatTypes: chatTypesVal)
            }
        }

        // 2. Fallback shorthand syntax: "status", "dialogs", "unread", "read <chat>", "search <query>"
        let firstLine = cleaned.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? cleaned
        let parts = firstLine.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let firstToken = parts.first else { return nil }
        let cmd = firstToken.lowercased()
        let rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        switch cmd {
        case "status", "check", "whoami", "info", "me":
            return PrimaryTelegramQuery(action: .status)
        case "dialogs", "chats", "list", "list_chats", "list_dialogs", "recent":
            return PrimaryTelegramQuery(action: .dialogs, query: rest.isEmpty ? nil : rest)
        case "unread", "unread_chats", "unread_messages":
            return PrimaryTelegramQuery(action: .dialogs, query: rest.isEmpty ? nil : rest, unreadOnly: true)
        case "read", "read_chat", "messages", "history":
            return PrimaryTelegramQuery(action: .read, chat: rest.isEmpty ? nil : rest)
        case "search", "find":
            return PrimaryTelegramQuery(action: .search, query: rest.isEmpty ? nil : rest)
        default:
            return nil
        }
    }
}

public struct PrimaryTelegramAccountSummary: Codable, Equatable, Sendable {
    public let userID: Int64?
    public let username: String?
    public let displayName: String?
    public let phone: String?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case username
        case displayName = "display_name"
        case phone
    }
}

public struct PrimaryTelegramDialogSummary: Codable, Equatable, Sendable {
    public let chatID: String
    public let title: String
    public let username: String?
    public let type: String
    public let unreadCount: Int
    public let readInboxMaxID: Int?
    public let lastMessageDate: String?
    public let lastMessagePreview: String?
    public let folders: [String]

    public init(
        chatID: String,
        title: String,
        username: String? = nil,
        type: String,
        unreadCount: Int,
        readInboxMaxID: Int? = nil,
        lastMessageDate: String? = nil,
        lastMessagePreview: String? = nil,
        folders: [String] = []
    ) {
        self.chatID = chatID
        self.title = title
        self.username = username
        self.type = type
        self.unreadCount = unreadCount
        self.readInboxMaxID = readInboxMaxID
        self.lastMessageDate = lastMessageDate
        self.lastMessagePreview = lastMessagePreview
        self.folders = folders
    }

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case title
        case username
        case type
        case unreadCount = "unread_count"
        case readInboxMaxID = "read_inbox_max_id"
        case lastMessageDate = "last_message_date"
        case lastMessagePreview = "last_message_preview"
        case folders
    }
}

public struct PrimaryTelegramMessageItem: Codable, Equatable, Sendable {
    public let messageID: Int
    public let chatID: String?
    public let chatTitle: String?
    public let sender: String
    public let isOutgoing: Bool
    public let isUnread: Bool?
    public let date: String
    public let text: String

    public init(
        messageID: Int,
        chatID: String? = nil,
        chatTitle: String? = nil,
        sender: String,
        isOutgoing: Bool,
        isUnread: Bool? = nil,
        date: String,
        text: String
    ) {
        self.messageID = messageID
        self.chatID = chatID
        self.chatTitle = chatTitle
        self.sender = sender
        self.isOutgoing = isOutgoing
        self.isUnread = isUnread
        self.date = date
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case chatID = "chat_id"
        case chatTitle = "chat_title"
        case sender
        case isOutgoing = "is_outgoing"
        case isUnread = "is_unread"
        case date
        case text
    }
}

public struct PrimaryTelegramBatchChatResult: Codable, Equatable, Sendable {
    public let query: String
    public let ok: Bool
    public let chatTitle: String?
    public let chatID: String?
    public let unreadCount: Int?
    public let readInboxMaxID: Int?
    public let messages: [PrimaryTelegramMessageItem]
    public let error: String?

    enum CodingKeys: String, CodingKey {
        case query
        case ok
        case chatTitle = "chat_title"
        case chatID = "chat_id"
        case unreadCount = "unread_count"
        case readInboxMaxID = "read_inbox_max_id"
        case messages
        case error
    }
}

public struct PrimaryTelegramQueryResult: Equatable, Sendable {
    public let ok: Bool
    public let action: PrimaryTelegramAction
    public let account: PrimaryTelegramAccountSummary?
    public let dialogs: [PrimaryTelegramDialogSummary]
    public let chatTitle: String?
    public let chatID: String?
    public let chatUnreadCount: Int?
    public let readInboxMaxID: Int?
    public let messages: [PrimaryTelegramMessageItem]
    public let batchResults: [PrimaryTelegramBatchChatResult]
    public let excludedCount: Int
    public let errorMessage: String?

    public init(
        ok: Bool,
        action: PrimaryTelegramAction,
        account: PrimaryTelegramAccountSummary?,
        dialogs: [PrimaryTelegramDialogSummary],
        chatTitle: String?,
        chatID: String?,
        chatUnreadCount: Int? = nil,
        readInboxMaxID: Int? = nil,
        messages: [PrimaryTelegramMessageItem],
        batchResults: [PrimaryTelegramBatchChatResult] = [],
        excludedCount: Int,
        errorMessage: String?
    ) {
        self.ok = ok
        self.action = action
        self.account = account
        self.dialogs = dialogs
        self.chatTitle = chatTitle
        self.chatID = chatID
        self.chatUnreadCount = chatUnreadCount
        self.readInboxMaxID = readInboxMaxID
        self.messages = messages
        self.batchResults = batchResults
        self.excludedCount = excludedCount
        self.errorMessage = errorMessage
    }

    /// Formats the result into a compact, unambiguous text block fed back to the LLM loop.
    public func formatForAgent(maxCharacters: Int = 5500) -> String {
        guard ok else {
            let reason = errorMessage ?? "Unknown primary Telegram error."
            return "[PRIMARY_TG_ERROR action=\(action.rawValue)]\n\(reason)"
        }

        var lines: [String] = []
        switch action {
        case .status:
            lines.append("[PRIMARY_TG_STATUS ok=true read_only=true]")
            if let acc = account {
                let name = acc.displayName ?? "Unknown"
                let handle = acc.username.map { "@\($0)" } ?? "no username"
                let uid = acc.userID.map(String.init) ?? "unknown"
                lines.append("Connected personal account: \(name) (\(handle), id=\(uid))")
            }
            lines.append("Visible dialogs checked: \(dialogs.count) (excluded by privacy filters: \(excludedCount))")

        case .dialogs:
            lines.append("[PRIMARY_TG_DIALOGS count=\(dialogs.count) excluded_by_filters=\(excludedCount) read_only=true]")
            if dialogs.isEmpty {
                lines.append("No matching chats found.")
            } else {
                for d in dialogs {
                    let handle = d.username.map { " (@\($0))" } ?? ""
                    let unread = d.unreadCount > 0 ? " [unread: \(d.unreadCount)]" : " [all read]"
                    let folderTag = d.folders.isEmpty ? "" : " [folders: \(d.folders.joined(separator: ", "))]"
                    let date = d.lastMessageDate.map { " · \($0)" } ?? ""
                    let preview = (d.lastMessagePreview ?? "")
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let clippedPreview = preview.isEmpty ? "" : " — \(String(preview.prefix(120)))"
                    let typeLabel: String = {
                        switch d.type.lowercased() {
                        case "private": return "DM"
                        case "group": return "GROUP"
                        case "channel": return "CHANNEL"
                        case "bot": return "BOT"
                        default: return d.type.uppercased()
                        }
                    }()
                    lines.append("• [\(typeLabel)] [id=\(d.chatID)] \(d.title)\(handle) (\(d.type))\(unread)\(folderTag)\(date)\(clippedPreview)")
                }
            }

        case .read:
            let headerTitle = chatTitle ?? chatID ?? "Chat"
            let unreadMeta: String = {
                guard let u = chatUnreadCount else { return "" }
                return u == 0 ? " unread_in_chat=0 (owner_caught_up=true)" : " unread_in_chat=\(u) (owner_caught_up=false)"
            }()
            lines.append("[PRIMARY_TG_MESSAGES chat=\"\(headerTitle)\" id=\(chatID ?? "") count=\(messages.count)\(unreadMeta) read_only=true]")
            if messages.isEmpty {
                lines.append("No matching messages found in this chat.")
            } else {
                for msg in messages {
                    let dir = msg.isOutgoing ? "Me" : msg.sender
                    let readBadge: String = {
                        if msg.isOutgoing { return "" }
                        guard let isUnread = msg.isUnread else { return "" }
                        return isUnread ? "[UNREAD] " : "[READ] "
                    }()
                    let body = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    lines.append("[\(msg.date)] \(readBadge)\(dir): \(String(body.prefix(500)))")
                }
            }

        case .readBatch:
            lines.append("[PRIMARY_TG_BATCH chats=\(batchResults.count) read_only=true]")
            if batchResults.isEmpty {
                lines.append("No chats were inspected in read_batch.")
            } else {
                for item in batchResults {
                    if !item.ok {
                        lines.append("--- Chat '\(item.query)': ERROR — \(item.error ?? "not found") ---")
                        continue
                    }
                    let title = item.chatTitle ?? item.query
                    let unreadMeta = (item.unreadCount ?? 0) == 0
                        ? "unread=0 (owner_caught_up=true)"
                        : "unread=\(item.unreadCount ?? 0) (owner_caught_up=false)"
                    lines.append("--- Chat \"\(title)\" [id=\(item.chatID ?? "")] \(unreadMeta) messages=\(item.messages.count) ---")
                    if item.messages.isEmpty {
                        lines.append("  (no matching messages)")
                    } else {
                        for msg in item.messages {
                            let dir = msg.isOutgoing ? "Me" : msg.sender
                            let readBadge: String = {
                                if msg.isOutgoing { return "" }
                                guard let isUnread = msg.isUnread else { return "" }
                                return isUnread ? "[UNREAD] " : "[READ] "
                            }()
                            let body = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            lines.append("  [#\(msg.messageID) | \(msg.date)] \(readBadge)\(dir): \(String(body.prefix(380)))")
                        }
                    }
                }
            }

        case .search:
            lines.append("[PRIMARY_TG_SEARCH count=\(messages.count) read_only=true]")
            if messages.isEmpty {
                lines.append("No matching messages found across allowed personal chats.")
            } else {
                for msg in messages {
                    let chatLabel = msg.chatTitle ?? msg.chatID ?? "Chat"
                    let dir = msg.isOutgoing ? "Me" : msg.sender
                    let readBadge: String = {
                        if msg.isOutgoing { return "" }
                        guard let isUnread = msg.isUnread else { return "" }
                        return isUnread ? "[UNREAD] " : "[READ] "
                    }()
                    let body = msg.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    lines.append("[\(msg.date)] \(readBadge)[\(chatLabel) | id=\(msg.chatID ?? "")] \(dir): \(String(body.prefix(350)))")
                }
            }
        }

        let joined = lines.joined(separator: "\n")
        if joined.count > maxCharacters {
            return String(joined.prefix(maxCharacters)) + "\n...[truncated]"
        }
        return joined
    }
}

private struct PrimaryTelegramBridgePayload: Decodable {
    let reqID: String?
    let status: String
    let message: String?
    let account: PrimaryTelegramAccountSummary?
    let dialogs: [PrimaryTelegramDialogSummary]?
    let chatTitle: String?
    let chatID: String?
    let unreadCount: Int?
    let readInboxMaxID: Int?
    let messages: [PrimaryTelegramMessageItem]?
    let batchResults: [PrimaryTelegramBatchChatResult]?
    let excludedCount: Int?

    enum CodingKeys: String, CodingKey {
        case reqID = "req_id"
        case status
        case message
        case account
        case dialogs
        case chatTitle = "chat_title"
        case chatID = "chat_id"
        case unreadCount = "unread_count"
        case readInboxMaxID = "read_inbox_max_id"
        case messages
        case batchResults = "batch_results"
        case excludedCount = "excluded_count"
    }
}

private struct PrimaryTelegramRealtimeEventPayload: Decodable {
    let chatID: String
    let chatTitle: String
    let chatType: String
    let sender: String
    let messageID: Int
    let text: String
    let date: String?

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case chatTitle = "chat_title"
        case chatType = "chat_type"
        case sender
        case messageID = "message_id"
        case text
        case date
    }
}

/// Strictly read-only MTProto context reader for the user's primary Telegram account.
/// Reuses the Telethon session created by `TelegramAccountManager` and enforces
/// `excludedChatFilters`, `allowedChatFilters`, and `maxContextMessagesPerChat`.
/// Never sends, edits, deletes, or marks messages as read.
public actor TelegramPrimaryContextClient {
    private let baseSessionDirectory: URL
    private let runtimeDirectory: URL

    // Persistent long-lived read-only JSON-RPC Telethon worker state
    private var workerProcess: Process?
    private var workerStdin: FileHandle?
    private var workerSessionKey: String?
    private var pendingRequests: [String: CheckedContinuation<PrimaryTelegramBridgePayload, Error>] = [:]
    private var realtimeEventHandler: (@Sendable (NormalizedTriggerEvent) async -> Void)?

    public init(baseSessionDirectory: URL? = nil, runtimeDirectory: URL? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let openBotRoot = appSupport.appendingPathComponent("OpenBot", isDirectory: true)

        self.baseSessionDirectory = baseSessionDirectory
            ?? openBotRoot.appendingPathComponent("sessions", isDirectory: true)
        self.runtimeDirectory = runtimeDirectory
            ?? openBotRoot
                .appendingPathComponent("runtime", isDirectory: true)
                .appendingPathComponent("telegram", isDirectory: true)
    }

    public func setRealtimeEventHandler(_ handler: (@Sendable (NormalizedTriggerEvent) async -> Void)?) {
        self.realtimeEventHandler = handler
    }

    public func isWorkerRunning() -> Bool {
        workerProcess?.isRunning == true
    }

    public func stopWorker() {
        if let proc = workerProcess {
            if proc.isRunning {
                proc.terminate()
            }
        }
        workerProcess = nil
        workerStdin = nil
        workerSessionKey = nil
        let pending = pendingRequests
        pendingRequests.removeAll()
        for (_, cont) in pending {
            cont.resume(throwing: NSError(domain: "PrimaryTGWorker", code: -1, userInfo: [NSLocalizedDescriptionKey: "Primary Telegram worker stopped."]))
        }
    }

    /// Soft-restarts the persistent read-only Telethon worker (used after macOS sleep/wake or by Doctor).
    public func reconnectWorker(config: PrimaryTelegramPluginConfig, apiHash: String?) async -> Bool {
        stopWorker()
        guard config.enabled,
              let numericAPIID = Int(config.apiID.trimmingCharacters(in: .whitespacesAndNewlines)), numericAPIID > 0,
              let trimmedHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedHash.isEmpty else {
            return false
        }
        return (try? ensureWorkerStarted(apiID: numericAPIID, apiHash: trimmedHash, config: config)) ?? false
    }

    private func ensureWorkerStarted(
        apiID: Int,
        apiHash: String,
        config: PrimaryTelegramPluginConfig
    ) throws -> Bool {
        let sessionPath = telethonSessionBasePath(for: config.sessionDirectoryName)
        let desiredKey = "\(apiID)|\(sessionPath)"
        if let proc = workerProcess, proc.isRunning, workerSessionKey == desiredKey {
            return true
        }
        stopWorker()

        let fm = FileManager.default
        let sessionFile = telethonSessionFileURL(for: config.sessionDirectoryName)
        guard fm.fileExists(atPath: sessionFile.path), fm.isExecutableFile(atPath: venvPythonURL.path) else {
            return false
        }

        try fm.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)
        try Self.generateReaderScript().write(to: readerScriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readerScriptURL.path)

        let proc = Process()
        proc.executableURL = venvPythonURL
        proc.arguments = [readerScriptURL.path, "--worker"]

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        env["OPENBOT_PRIMARY_API_ID"] = String(apiID)
        env["OPENBOT_PRIMARY_API_HASH"] = apiHash
        env["OPENBOT_PRIMARY_SESSION_PATH"] = sessionPath
        env["OPENBOT_PRIMARY_ALLOWED_FILTERS"] = (try? String(data: JSONSerialization.data(withJSONObject: config.allowedChatFilters), encoding: .utf8)) ?? "[]"
        env["OPENBOT_PRIMARY_EXCLUDED_FILTERS"] = (try? String(data: JSONSerialization.data(withJSONObject: config.excludedChatFilters), encoding: .utf8)) ?? "[]"
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()
        self.workerProcess = proc
        self.workerStdin = inPipe.fileHandleForWriting
        self.workerSessionKey = desiredKey

        let readHandle = outPipe.fileHandleForReading
        Task.detached(priority: .utility) { [weak self] in
            var buffer = Data()
            while true {
                let chunk = readHandle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nlIndex = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer.subdata(in: 0..<nlIndex)
                    buffer.removeSubrange(0...nlIndex)
                    if let line = String(data: lineData, encoding: .utf8) {
                        await self?.handleWorkerStdoutLine(line)
                    }
                }
            }
            await self?.handleWorkerExited()
        }

        return true
    }

    private func handleWorkerStdoutLine(_ line: String) {
        let respPrefix = "OPENBOT_PRIMARY_TG_JSON:"
        let eventPrefix = "OPENBOT_PRIMARY_TG_EVENT:"

        if line.hasPrefix(respPrefix) {
            let jsonPart = String(line.dropFirst(respPrefix.count))
            guard let data = jsonPart.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PrimaryTelegramBridgePayload.self, from: data),
                  let reqID = decoded.reqID,
                  let cont = pendingRequests.removeValue(forKey: reqID) else {
                return
            }
            cont.resume(returning: decoded)
            return
        }

        if line.hasPrefix(eventPrefix), let handler = realtimeEventHandler {
            let jsonPart = String(line.dropFirst(eventPrefix.count))
            guard let data = jsonPart.data(using: .utf8),
                  let ev = try? JSONDecoder().decode(PrimaryTelegramRealtimeEventPayload.self, from: data) else {
                return
            }
            let normalized = NormalizedTriggerEvent(
                source: .telegramNewMessage,
                channelID: ev.chatID,
                channelTitle: ev.chatTitle,
                channelType: ev.chatType,
                sender: ev.sender,
                title: ev.chatTitle,
                body: ev.text,
                messageID: ev.messageID,
                timestamp: Date(),
                isUnread: true,
                metadata: ["chat_type": ev.chatType, "date": ev.date ?? ""]
            )
            Task { await handler(normalized) }
        }
    }

    private func handleWorkerExited() {
        workerProcess = nil
        workerStdin = nil
        workerSessionKey = nil
        let pending = pendingRequests
        pendingRequests.removeAll()
        for (_, cont) in pending {
            cont.resume(throwing: NSError(domain: "PrimaryTGWorker", code: -2, userInfo: [NSLocalizedDescriptionKey: "Primary Telegram persistent worker exited unexpectedly."]))
        }
    }

    private func sendWorkerRequest(_ payload: [String: Any], timeoutSeconds: UInt64 = 25) async throws -> PrimaryTelegramBridgePayload {
        guard let stdinHandle = workerStdin, workerProcess?.isRunning == true else {
            throw NSError(domain: "PrimaryTGWorker", code: -3, userInfo: [NSLocalizedDescriptionKey: "Worker process not running."])
        }
        let reqID = UUID().uuidString
        var mutable = payload
        mutable["req_id"] = reqID
        var data = try JSONSerialization.data(withJSONObject: mutable)
        data.append(0x0A)

        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[reqID] = continuation
            do {
                try stdinHandle.write(contentsOf: data)
            } catch {
                pendingRequests.removeValue(forKey: reqID)
                continuation.resume(throwing: error)
                return
            }

            Task { [weak self] in
                try? await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
                await self?.timeoutWorkerRequest(reqID: reqID)
            }
        }
    }

    private func timeoutWorkerRequest(reqID: String) {
        if let cont = pendingRequests.removeValue(forKey: reqID) {
            cont.resume(throwing: NSError(domain: "PrimaryTGWorker", code: -4, userInfo: [NSLocalizedDescriptionKey: "Primary Telegram worker timed out."]))
        }
    }

    private var venvPythonURL: URL {
        runtimeDirectory
            .appendingPathComponent(".venv", isDirectory: true)
            .appendingPathComponent("bin/python3")
    }

    private var readerScriptURL: URL {
        runtimeDirectory.appendingPathComponent("telegram_primary_context_reader.py")
    }

    private func telethonSessionBasePath(for sessionName: String) -> String {
        baseSessionDirectory
            .appendingPathComponent(sessionName, isDirectory: true)
            .appendingPathComponent("telethon")
            .path
    }

    private func telethonSessionFileURL(for sessionName: String) -> URL {
        baseSessionDirectory
            .appendingPathComponent(sessionName, isDirectory: true)
            .appendingPathComponent("telethon.session")
    }

    /// Executes a strictly read-only query against the primary Telegram session.
    public func execute(
        query: PrimaryTelegramQuery,
        config: PrimaryTelegramPluginConfig,
        apiHash: String?
    ) async -> PrimaryTelegramQueryResult {
        guard config.enabled else {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: "Primary Telegram Context plugin is disabled in OpenBot settings."
            )
        }

        guard let numericAPIID = Int(config.apiID.trimmingCharacters(in: .whitespacesAndNewlines)), numericAPIID > 0,
              let trimmedHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedHash.isEmpty else {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: "Missing API ID or API Hash for the primary Telegram account in macOS Keychain."
            )
        }

        let fm = FileManager.default
        let sessionFile = telethonSessionFileURL(for: config.sessionDirectoryName)
        guard fm.fileExists(atPath: sessionFile.path) else {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: "Primary Telegram session file (telethon.session) not found. Reconnect the primary account in OpenBot → Telegram."
            )
        }

        guard fm.isExecutableFile(atPath: venvPythonURL.path) else {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: "Telegram Python/Telethon runtime is not installed. Reconnect a Telegram account in OpenBot → Telegram."
            )
        }

        do {
            try fm.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)
            try Self.generateReaderScript().write(to: readerScriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readerScriptURL.path)
        } catch {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: "Failed to prepare primary Telegram reader script: \(error.localizedDescription)"
            )
        }

        let maxMessages = max(1, min(300, config.maxContextMessagesPerChat))
        let effectiveLimit: Int = {
            switch query.action {
            case .status:
                return 25
            case .dialogs:
                return max(1, min(100, query.limit ?? 25))
            case .read, .readBatch, .search:
                return max(1, min(maxMessages, query.limit ?? min(20, maxMessages)))
            }
        }()

        var payload: [String: Any] = [
            "action": query.action.rawValue,
            "api_id": numericAPIID,
            "api_hash": trimmedHash,
            "session_path": telethonSessionBasePath(for: config.sessionDirectoryName),
            "limit": effectiveLimit,
            "max_messages_per_chat": maxMessages,
            "unread_only": query.unreadOnly,
            "allowed_filters": config.allowedChatFilters,
            "excluded_filters": config.excludedChatFilters,
            "read_only_enforced": true
        ]
        if let chatTypes = query.chatTypes, !chatTypes.isEmpty {
            payload["chat_types"] = chatTypes
        }
        if let chat = query.chat, !chat.isEmpty {
            payload["chat"] = chat
        }
        if let chats = query.chats, !chats.isEmpty {
            payload["chats"] = chats
        }
        if let q = query.query, !q.isEmpty {
            payload["query"] = q
        }

        // Fast path: reuse persistent warm read-only Telethon worker (with 60s dialog cache & zero cold boot)
        if (try? ensureWorkerStarted(apiID: numericAPIID, apiHash: trimmedHash, config: config)) == true {
            if let decoded = try? await sendWorkerRequest(payload) {
                return buildResult(from: decoded, action: query.action)
            }
            // If persistent worker errored/timed out, recycle it and fall through to one-shot
            stopWorker()
        }

        do {
            let jsonData = try JSONSerialization.data(withJSONObject: payload)
            let result = try await runProcess(
                executable: venvPythonURL.path,
                arguments: [readerScriptURL.path],
                stdinData: jsonData
            )

            let prefix = "OPENBOT_PRIMARY_TG_JSON:"
            if let line = result.stdout.components(separatedBy: .newlines).last(where: { $0.hasPrefix(prefix) }) {
                let jsonPart = String(line.dropFirst(prefix.count))
                let decoded = try JSONDecoder().decode(PrimaryTelegramBridgePayload.self, from: Data(jsonPart.utf8))
                return buildResult(from: decoded, action: query.action)
            }

            let errDetail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: errDetail.isEmpty
                    ? "Primary Telegram reader returned no output (exit code \(result.exitCode))."
                    : String(errDetail.prefix(350))
            )
        } catch {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: query.action,
                account: nil,
                dialogs: [],
                chatTitle: nil,
                chatID: nil,
                messages: [],
                excludedCount: 0,
                errorMessage: error.localizedDescription
            )
        }
    }

    private func buildResult(from decoded: PrimaryTelegramBridgePayload, action: PrimaryTelegramAction) -> PrimaryTelegramQueryResult {
        if decoded.status == "ok" {
            return PrimaryTelegramQueryResult(
                ok: true,
                action: action,
                account: decoded.account,
                dialogs: decoded.dialogs ?? [],
                chatTitle: decoded.chatTitle,
                chatID: decoded.chatID,
                chatUnreadCount: decoded.unreadCount,
                readInboxMaxID: decoded.readInboxMaxID,
                messages: decoded.messages ?? [],
                batchResults: decoded.batchResults ?? [],
                excludedCount: decoded.excludedCount ?? 0,
                errorMessage: nil
            )
        } else {
            return PrimaryTelegramQueryResult(
                ok: false,
                action: action,
                account: decoded.account,
                dialogs: [],
                chatTitle: decoded.chatTitle,
                chatID: decoded.chatID,
                messages: [],
                batchResults: decoded.batchResults ?? [],
                excludedCount: decoded.excludedCount ?? 0,
                errorMessage: decoded.message ?? "Primary Telegram query failed (\(decoded.status))."
            )
        }
    }

    // MARK: - Python Strictly Read-Only Telethon Reader Script

    public nonisolated static func generateReaderScript() -> String {
        """
        #!/usr/bin/env python3
        \"\"\"OpenBot Primary Telegram Strictly Read-Only Context Reader (Telethon, JSON over stdin/stdout).

        This script ONLY performs passive read operations (get_me, get_dialogs, GetDialogFiltersRequest,
        iter_messages). It never sends, edits, deletes, or marks messages as read.
        \"\"\"
        from __future__ import annotations
        import asyncio
        import json
        import os
        import sys
        import time
        from datetime import timezone
        from telethon import TelegramClient, utils
        try:
            from telethon import events
        except ImportError:
            events = None
        from telethon.errors import FloodWaitError, RPCError
        from telethon.tl.functions.messages import GetDialogFiltersRequest
        from telethon.tl.types import (
            Channel,
            Chat,
            DialogFilter,
            DialogFilterChatlist,
            User,
        )

        PREFIX = "OPENBOT_PRIMARY_TG_JSON:"
        EVENT_PREFIX = "OPENBOT_PRIMARY_TG_EVENT:"
        SAVED_ALIASES = {"saved messages", "saved", "избранное", "збережене", "self", "me"}


        def emit(obj: dict, req_id: str | None = None) -> None:
            if req_id is not None and "req_id" not in obj:
                obj = dict(obj)
                obj["req_id"] = req_id
            print(PREFIX + json.dumps(obj, ensure_ascii=False), flush=True)


        def emit_event(obj: dict) -> None:
            print(EVENT_PREFIX + json.dumps(obj, ensure_ascii=False), flush=True)


        def extract_folder_title(raw_title) -> str:
            if raw_title is None:
                return ""
            text = getattr(raw_title, "text", None)
            if isinstance(text, str):
                return text.strip()
            return str(raw_title).strip()


        def format_date(dt) -> str:
            if dt is None:
                return ""
            try:
                local_dt = dt.astimezone() if dt.tzinfo else dt.replace(tzinfo=timezone.utc).astimezone()
                return local_dt.strftime("%Y-%m-%d %H:%M")
            except Exception:
                return str(dt)


        def user_info(me) -> dict:
            first = getattr(me, "first_name", "") or ""
            last = getattr(me, "last_name", "") or ""
            full = (first + " " + last).strip()
            return {
                "user_id": getattr(me, "id", None),
                "username": getattr(me, "username", None),
                "display_name": full or None,
                "phone": getattr(me, "phone", None),
            }


        def entity_type_name(entity) -> str:
            if isinstance(entity, User):
                return "bot" if getattr(entity, "bot", False) else "private"
            if isinstance(entity, Chat):
                return "group"
            if isinstance(entity, Channel):
                if getattr(entity, "megagroup", False) or getattr(entity, "gigagroup", False):
                    return "group"
                return "channel"
            return "chat"


        def sender_display_name(msg, fallback_title: str = "") -> str:
            if getattr(msg, "out", False):
                return "Me"
            sender = getattr(msg, "sender", None)
            if sender is not None:
                first = getattr(sender, "first_name", "") or ""
                last = getattr(sender, "last_name", "") or ""
                full = (first + " " + last).strip()
                if full:
                    uname = getattr(sender, "username", None)
                    return f"{full} (@{uname})" if uname else full
                title = getattr(sender, "title", None)
                if title:
                    return str(title)
                uname = getattr(sender, "username", None)
                if uname:
                    return f"@{uname}"
            if fallback_title:
                return fallback_title
            sid = getattr(msg, "sender_id", None)
            return f"User {sid}" if sid is not None else "Unknown"


        def message_text_or_media(msg) -> str:
            text = (getattr(msg, "message", None) or getattr(msg, "raw_text", None) or "").strip()
            media = getattr(msg, "media", None)
            if media is not None:
                media_kind = type(media).__name__.replace("MessageMedia", "").lower() or "media"
                if getattr(msg, "voice", None):
                    media_kind = "voice"
                elif getattr(msg, "video_note", None):
                    media_kind = "video_note"
                elif getattr(msg, "photo", None):
                    media_kind = "photo"
                elif getattr(msg, "video", None):
                    media_kind = "video"
                elif getattr(msg, "sticker", None):
                    media_kind = "sticker"
                elif getattr(msg, "document", None):
                    media_kind = "document"
                if text:
                    return f"[{media_kind}] {text}"
                return f"[{media_kind}]"
            return text or "[empty]"


        async def load_folders(client: TelegramClient) -> list[dict]:
            folders: list[dict] = []
            try:
                res = await client(GetDialogFiltersRequest())
                raw_filters = getattr(res, "filters", res)
                if not isinstance(raw_filters, (list, tuple)):
                    return folders
                for f in raw_filters:
                    if not isinstance(f, (DialogFilter, DialogFilterChatlist)):
                        continue
                    title = extract_folder_title(getattr(f, "title", None))
                    if not title:
                        continue
                    include_ids = set()
                    for p in list(getattr(f, "pinned_peers", []) or []) + list(getattr(f, "include_peers", []) or []):
                        try:
                            include_ids.add(utils.get_peer_id(p))
                        except Exception:
                            pass
                    exclude_ids = set()
                    for p in list(getattr(f, "exclude_peers", []) or []):
                        try:
                            exclude_ids.add(utils.get_peer_id(p))
                        except Exception:
                            pass
                    folders.append({
                        "title": title,
                        "include_ids": include_ids,
                        "exclude_ids": exclude_ids,
                        "is_chatlist": isinstance(f, DialogFilterChatlist),
                        "contacts": bool(getattr(f, "contacts", False)),
                        "non_contacts": bool(getattr(f, "non_contacts", False)),
                        "groups": bool(getattr(f, "groups", False)),
                        "broadcasts": bool(getattr(f, "broadcasts", False)),
                        "bots": bool(getattr(f, "bots", False)),
                        "exclude_muted": bool(getattr(f, "exclude_muted", False)),
                        "exclude_read": bool(getattr(f, "exclude_read", False)),
                        "exclude_archived": bool(getattr(f, "exclude_archived", False)),
                    })
            except Exception:
                pass
            return folders


        def dialog_folders(dialog, folders: list[dict]) -> list[str]:
            matched: list[str] = []
            did = dialog.id
            entity = dialog.entity
            archived = bool(getattr(dialog, "archived", False))
            unread = int(getattr(dialog, "unread_count", 0) or 0)
            notify = getattr(getattr(dialog, "dialog", None), "notify_settings", None)
            muted = bool(getattr(notify, "mute_until", None)) if notify else False

            for f in folders:
                if did in f["exclude_ids"]:
                    continue
                if did in f["include_ids"]:
                    matched.append(f["title"])
                    continue
                if f["is_chatlist"]:
                    continue
                if f["exclude_archived"] and archived:
                    continue
                if f["exclude_muted"] and muted:
                    continue
                if f["exclude_read"] and unread == 0:
                    continue

                in_cat = False
                if isinstance(entity, User):
                    if getattr(entity, "bot", False):
                        in_cat = f["bots"]
                    elif getattr(entity, "contact", False):
                        in_cat = f["contacts"]
                    else:
                        in_cat = f["non_contacts"]
                elif isinstance(entity, Chat):
                    in_cat = f["groups"]
                elif isinstance(entity, Channel):
                    if getattr(entity, "megagroup", False) or getattr(entity, "gigagroup", False):
                        in_cat = f["groups"]
                    elif getattr(entity, "broadcast", False):
                        in_cat = f["broadcasts"]

                if in_cat:
                    matched.append(f["title"])
            return matched


        def matches_filter_entry(
            entry: str,
            chat_id_str: str,
            title: str,
            username: str,
            folders: list[str],
            is_self: bool,
        ) -> bool:
            norm = (entry or "").strip().casefold()
            if not norm:
                return False
            if is_self and norm in SAVED_ALIASES:
                return True
            if norm == chat_id_str.casefold():
                return True
            if username:
                norm_no_at = norm.lstrip("@")
                if norm_no_at and norm_no_at == username.casefold():
                    return True
            title_cf = (title or "").casefold()
            if title_cf and (norm == title_cf or norm in title_cf):
                return True
            for folder in folders:
                folder_cf = folder.casefold()
                if norm == folder_cf or norm in folder_cf:
                    return True
            return False


        def is_dialog_allowed(
            dialog,
            me_id: int | None,
            folders: list[str],
            allowed_filters: list[str],
            excluded_filters: list[str],
        ) -> bool:
            entity = dialog.entity
            chat_id_str = str(dialog.id)
            title = (dialog.name or "").strip()
            username = (getattr(entity, "username", None) or "").strip()
            is_self = bool(getattr(entity, "is_self", False)) or (me_id is not None and dialog.id == me_id)

            for excl in excluded_filters:
                if matches_filter_entry(excl, chat_id_str, title, username, folders, is_self):
                    return False

            if allowed_filters:
                for allow in allowed_filters:
                    if matches_filter_entry(allow, chat_id_str, title, username, folders, is_self):
                        return True
                return False

            return True


        def dialog_read_inbox_max_id(dialog) -> int:
            raw_dlg = getattr(dialog, "dialog", None)
            try:
                return int(getattr(raw_dlg, "read_inbox_max_id", 0) or 0)
            except Exception:
                return 0


        def is_message_unread(msg, read_inbox_max_id: int, unread_count: int) -> bool:
            if bool(getattr(msg, "out", False)):
                return False
            if unread_count <= 0:
                return False
            if read_inbox_max_id > 0:
                try:
                    return int(msg.id) > read_inbox_max_id
                except Exception:
                    return False
            return True


        def serialize_dialog(dialog, folders: list[str]) -> dict:
            entity = dialog.entity
            msg = getattr(dialog, "message", None)
            preview = message_text_or_media(msg)[:160] if msg is not None else ""
            return {
                "chat_id": str(dialog.id),
                "title": (dialog.name or str(dialog.id)).strip(),
                "username": getattr(entity, "username", None),
                "type": entity_type_name(entity),
                "unread_count": int(getattr(dialog, "unread_count", 0) or 0),
                "read_inbox_max_id": dialog_read_inbox_max_id(dialog),
                "last_message_date": format_date(getattr(dialog, "date", None)),
                "last_message_preview": preview,
                "folders": folders,
            }


        async def handle_request(
            client: TelegramClient,
            req: dict,
            cache: dict | None = None,
        ) -> dict:
            action = str(req.get("action") or "dialogs").strip().lower()
            limit = max(1, min(300, int(req.get("limit") or 25)))
            max_per_chat = max(1, min(300, int(req.get("max_messages_per_chat") or 50)))
            unread_only = bool(req.get("unread_only", False))
            chat_query = str(req.get("chat") or "").strip()
            chats_list = [str(x).strip() for x in (req.get("chats") or []) if str(x).strip()]
            text_query = str(req.get("query") or "").strip()
            allowed_filters = [str(x) for x in (req.get("allowed_filters") or []) if str(x).strip()]
            excluded_filters = [str(x) for x in (req.get("excluded_filters") or []) if str(x).strip()]

            if not await client.is_user_authorized():
                return {
                    "status": "error",
                    "message": "Primary Telegram session is no longer authorized. Please reconnect it in OpenBot → Telegram.",
                }

            now_ts = time.monotonic()
            cache_ttl = 60.0
            if cache is not None and cache.get("me") is not None and (now_ts - cache.get("loaded_at", 0.0)) < cache_ttl and action != "status":
                me = cache["me"]
                folders = cache["folders"]
                all_dialogs = cache["all_dialogs"]
            else:
                me = await client.get_me()
                folders = await load_folders(client)
                scan_limit = 200 if action in ("read", "read_batch", "search") else max(100, limit * 3)
                all_dialogs = await client.get_dialogs(limit=scan_limit)
                if cache is not None:
                    cache["me"] = me
                    cache["folders"] = folders
                    cache["all_dialogs"] = all_dialogs
                    cache["loaded_at"] = now_ts

            me_id = getattr(me, "id", None)
            account = user_info(me)

            allowed_dialogs = []
            excluded_dialogs = []
            allowed_by_id = {}
            for d in all_dialogs:
                d_folders = dialog_folders(d, folders)
                if is_dialog_allowed(d, me_id, d_folders, allowed_filters, excluded_filters):
                    allowed_dialogs.append((d, d_folders))
                    allowed_by_id[d.id] = (d, d_folders)
                else:
                    excluded_dialogs.append((d, d_folders))

            if action == "status":
                return {
                    "status": "ok",
                    "account": account,
                    "dialogs": [serialize_dialog(d, f) for d, f in allowed_dialogs[:limit]],
                    "excluded_count": len(excluded_dialogs),
                }

            if action == "dialogs":
                chat_types_filter = set(str(t).strip().lower() for t in (req.get("chat_types") or []) if str(t).strip())
                filtered = []
                q_cf = text_query.casefold()
                for d, d_folders in allowed_dialogs:
                    if chat_types_filter and entity_type_name(d.entity) not in chat_types_filter:
                        continue
                    if unread_only and int(getattr(d, "unread_count", 0) or 0) <= 0:
                        continue
                    if q_cf:
                        title_cf = (d.name or "").casefold()
                        uname_cf = (getattr(d.entity, "username", None) or "").casefold()
                        folder_match = any(q_cf in fn.casefold() for fn in d_folders)
                        if q_cf not in title_cf and q_cf.lstrip("@") not in uname_cf and not folder_match:
                            continue
                    filtered.append(serialize_dialog(d, d_folders))
                    if len(filtered) >= limit:
                        break

                return {
                    "status": "ok",
                    "account": account,
                    "dialogs": filtered,
                    "excluded_count": len(excluded_dialogs),
                }

            def resolve_target(target_str: str):
                t_cf = target_str.strip().casefold()
                t_no_at = t_cf.lstrip("@")

                def find_in(collection):
                    for d, f in collection:
                        uname = (getattr(d.entity, "username", None) or "").casefold()
                        title = (d.name or "").strip().casefold()
                        if str(d.id).casefold() == t_cf:
                            return d, f
                        if t_no_at and uname and uname == t_no_at:
                            return d, f
                        if title and title == t_cf:
                            return d, f
                    for d, f in collection:
                        uname = (getattr(d.entity, "username", None) or "").casefold()
                        title = (d.name or "").strip().casefold()
                        if t_cf in title or (t_no_at and uname and t_no_at in uname):
                            return d, f
                    return None

                matched_allowed = find_in(allowed_dialogs)
                if matched_allowed is not None:
                    return "allowed", matched_allowed
                matched_excluded = find_in(excluded_dialogs)
                if matched_excluded is not None:
                    return "excluded", matched_excluded
                return "not_found", None

            async def read_single_dialog(target_dialog, read_limit: int) -> dict:
                dialog_unread = int(getattr(target_dialog, "unread_count", 0) or 0)
                read_max_id = dialog_read_inbox_max_id(target_dialog)
                raw_msgs = []
                if not (unread_only and dialog_unread <= 0):
                    iter_kwargs = {
                        "limit": read_limit,
                        "search": text_query if text_query else None,
                    }
                    if unread_only and read_max_id > 0:
                        iter_kwargs["min_id"] = read_max_id
                    async for m in client.iter_messages(target_dialog.entity, **iter_kwargs):
                        raw_msgs.append(m)

                raw_msgs.reverse()
                items = []
                for m in raw_msgs:
                    msg_unread = is_message_unread(m, read_max_id, dialog_unread)
                    if unread_only and not msg_unread:
                        continue
                    items.append({
                        "message_id": int(m.id),
                        "chat_id": str(target_dialog.id),
                        "chat_title": (target_dialog.name or str(target_dialog.id)).strip(),
                        "sender": sender_display_name(m, fallback_title=target_dialog.name or ""),
                        "is_outgoing": bool(getattr(m, "out", False)),
                        "is_unread": msg_unread,
                        "date": format_date(getattr(m, "date", None)),
                        "text": message_text_or_media(m),
                    })
                return {
                    "chat_title": (target_dialog.name or str(target_dialog.id)).strip(),
                    "chat_id": str(target_dialog.id),
                    "unread_count": dialog_unread,
                    "read_inbox_max_id": read_max_id,
                    "messages": items,
                }

            if action == "read_batch":
                targets = chats_list if chats_list else ([chat_query] if chat_query else [])
                if not targets:
                    return {
                        "status": "error",
                        "message": "Specify `chats` (array of chat IDs, @usernames, or titles) for read_batch.",
                    }
                read_limit = min(limit, max_per_chat)
                batch_results = []
                for q_item in targets[:15]:
                    status_kind, target = resolve_target(q_item)
                    if status_kind == "excluded":
                        batch_results.append({
                            "query": q_item,
                            "ok": False,
                            "messages": [],
                            "error": "Blocked by Primary Telegram privacy filters.",
                        })
                        continue
                    if status_kind != "allowed" or target is None:
                        batch_results.append({
                            "query": q_item,
                            "ok": False,
                            "messages": [],
                            "error": f"Chat '{q_item}' not found among allowed dialogs.",
                        })
                        continue
                    target_dialog, _ = target
                    data = await read_single_dialog(target_dialog, read_limit)
                    batch_results.append({
                        "query": q_item,
                        "ok": True,
                        "chat_title": data["chat_title"],
                        "chat_id": data["chat_id"],
                        "unread_count": data["unread_count"],
                        "read_inbox_max_id": data["read_inbox_max_id"],
                        "messages": data["messages"],
                    })
                return {
                    "status": "ok",
                    "account": account,
                    "batch_results": batch_results,
                    "excluded_count": len(excluded_dialogs),
                }

            if action == "read":
                if not chat_query:
                    return {
                        "status": "error",
                        "message": "Specify a chat (`chat`: chat_id, @username, or chat title) to read messages.",
                    }

                status_kind, target = resolve_target(chat_query)
                if status_kind == "excluded":
                    return {
                        "status": "error",
                        "message": "Access to this chat is blocked by the user's Primary Telegram privacy filters (excluded chats/folders).",
                    }
                if status_kind != "allowed" or target is None:
                    return {
                        "status": "error",
                        "message": f"Chat '{chat_query}' was not found among allowed dialogs. Call action='dialogs' first to see available chat IDs and titles.",
                    }

                target_dialog, _ = target
                data = await read_single_dialog(target_dialog, min(limit, max_per_chat))
                return {
                    "status": "ok",
                    "account": account,
                    "chat_title": data["chat_title"],
                    "chat_id": data["chat_id"],
                    "unread_count": data["unread_count"],
                    "read_inbox_max_id": data["read_inbox_max_id"],
                    "messages": data["messages"],
                    "excluded_count": len(excluded_dialogs),
                }

            if action == "search":
                if not text_query:
                    return {
                        "status": "error",
                        "message": "Specify a search query (`query`) to search messages.",
                    }

                search_limit = min(limit, max_per_chat)
                items = []
                if chat_query:
                    status_kind, target = resolve_target(chat_query)
                    if status_kind == "excluded":
                        return {
                            "status": "error",
                            "message": "Access to this chat is blocked by the user's Primary Telegram privacy filters.",
                        }
                    if status_kind != "allowed" or target is None:
                        return {
                            "status": "error",
                            "message": f"Chat '{chat_query}' was not found among allowed dialogs.",
                        }
                    target_dialog, _ = target
                    dialog_unread = int(getattr(target_dialog, "unread_count", 0) or 0)
                    read_max_id = dialog_read_inbox_max_id(target_dialog)
                    async for m in client.iter_messages(target_dialog.entity, limit=search_limit, search=text_query):
                        msg_unread = is_message_unread(m, read_max_id, dialog_unread)
                        if unread_only and not msg_unread:
                            continue
                        items.append({
                            "message_id": int(m.id),
                            "chat_id": str(target_dialog.id),
                            "chat_title": (target_dialog.name or str(target_dialog.id)).strip(),
                            "sender": sender_display_name(m, fallback_title=target_dialog.name or ""),
                            "is_outgoing": bool(getattr(m, "out", False)),
                            "is_unread": msg_unread,
                            "date": format_date(getattr(m, "date", None)),
                            "text": message_text_or_media(m),
                        })
                else:
                    async for m in client.iter_messages(None, limit=max(search_limit * 3, 60), search=text_query):
                        cid = getattr(m, "chat_id", None)
                        if cid not in allowed_by_id:
                            continue
                        dlg, _ = allowed_by_id[cid]
                        dlg_unread = int(getattr(dlg, "unread_count", 0) or 0)
                        dlg_read_max_id = dialog_read_inbox_max_id(dlg)
                        msg_unread = is_message_unread(m, dlg_read_max_id, dlg_unread)
                        if unread_only and not msg_unread:
                            continue
                        items.append({
                            "message_id": int(m.id),
                            "chat_id": str(dlg.id),
                            "chat_title": (dlg.name or str(dlg.id)).strip(),
                            "sender": sender_display_name(m, fallback_title=dlg.name or ""),
                            "is_outgoing": bool(getattr(m, "out", False)),
                            "is_unread": msg_unread,
                            "date": format_date(getattr(m, "date", None)),
                            "text": message_text_or_media(m),
                        })
                        if len(items) >= search_limit:
                            break

                return {
                    "status": "ok",
                    "account": account,
                    "messages": items,
                    "excluded_count": len(excluded_dialogs),
                }

            return {"status": "error", "message": f"Unsupported read-only action: {action}"}


        async def run_oneshot(req: dict) -> None:
            api_id = int(req["api_id"])
            api_hash = str(req["api_hash"])
            session_path = str(req["session_path"])
            client = TelegramClient(
                session_path,
                api_id,
                api_hash,
                device_model="Mac",
                system_version="macOS",
                app_version="OpenBot 0.1.0",
                lang_code="en",
                system_lang_code="en",
                connection_retries=2,
                timeout=20,
            )
            await client.connect()
            try:
                res = await handle_request(client, req, cache=None)
                emit(res)
            finally:
                await client.disconnect()


        async def run_worker() -> None:
            api_id = int(os.environ["OPENBOT_PRIMARY_API_ID"])
            api_hash = str(os.environ["OPENBOT_PRIMARY_API_HASH"])
            session_path = str(os.environ["OPENBOT_PRIMARY_SESSION_PATH"])
            try:
                allowed_filters = json.loads(os.environ.get("OPENBOT_PRIMARY_ALLOWED_FILTERS", "[]"))
            except Exception:
                allowed_filters = []
            try:
                excluded_filters = json.loads(os.environ.get("OPENBOT_PRIMARY_EXCLUDED_FILTERS", "[]"))
            except Exception:
                excluded_filters = []

            client = TelegramClient(
                session_path,
                api_id,
                api_hash,
                device_model="Mac",
                system_version="macOS",
                app_version="OpenBot 0.1.0",
                lang_code="en",
                system_lang_code="en",
                connection_retries=3,
                timeout=20,
            )
            await client.connect()
            cache: dict = {}

            if events is not None:
                @client.on(events.NewMessage(incoming=True))
                async def on_new_message(event):
                    try:
                        msg = event.message
                        if msg is None or getattr(msg, "out", False):
                            return
                        chat = await event.get_chat()
                        if chat is None:
                            return
                        chat_id = str(getattr(event, "chat_id", getattr(chat, "id", "")))
                        title = (getattr(chat, "title", None) or getattr(chat, "first_name", None) or chat_id).strip()
                        username = (getattr(chat, "username", None) or "").strip()
                        is_self = bool(getattr(chat, "is_self", False))
                        for excl in excluded_filters:
                            if matches_filter_entry(str(excl), chat_id, title, username, [], is_self):
                                return
                        emit_event({
                            "chat_id": chat_id,
                            "chat_title": title,
                            "chat_type": entity_type_name(chat),
                            "sender": sender_display_name(msg, fallback_title=title),
                            "message_id": int(msg.id),
                            "text": message_text_or_media(msg),
                            "date": format_date(getattr(msg, "date", None)),
                        })
                    except Exception:
                        pass

            loop = asyncio.get_running_loop()
            reader = asyncio.StreamReader()
            protocol = asyncio.StreamReaderProtocol(reader)
            await loop.connect_read_pipe(lambda: protocol, sys.stdin)

            try:
                while True:
                    line = await reader.readline()
                    if not line:
                        break
                    raw = line.decode("utf-8", errors="ignore").strip()
                    if not raw:
                        continue
                    req_id = None
                    try:
                        req = json.loads(raw)
                        req_id = req.get("req_id")
                        res = await handle_request(client, req, cache=cache)
                        emit(res, req_id=req_id)
                    except FloodWaitError as exc:
                        emit({"status": "error", "message": f"Telegram rate-limited requests (FloodWait). Wait {exc.seconds}s and try again."}, req_id=req_id)
                    except RPCError as exc:
                        emit({"status": "error", "message": f"Telegram RPC error: {type(exc).__name__}: {exc}"}, req_id=req_id)
                    except Exception as exc:
                        emit({"status": "error", "message": f"Primary Telegram worker error: {type(exc).__name__}: {exc}"}, req_id=req_id)
            finally:
                await client.disconnect()


        def main() -> int:
            if "--worker" in sys.argv:
                try:
                    asyncio.run(run_worker())
                except Exception as exc:
                    emit({"status": "error", "message": f"Worker fatal error: {type(exc).__name__}: {exc}"})
                return 0

            raw = sys.stdin.read()
            if not raw.strip():
                emit({"status": "error", "message": "Empty request to primary Telegram reader."})
                return 0
            req = json.loads(raw)
            try:
                asyncio.run(run_oneshot(req))
            except FloodWaitError as exc:
                emit({"status": "error", "message": f"Telegram rate-limited requests (FloodWait). Wait {exc.seconds}s and try again."})
            except RPCError as exc:
                emit({"status": "error", "message": f"Telegram RPC error: {type(exc).__name__}: {exc}"})
            except (OSError, TimeoutError, ConnectionError) as exc:
                emit({"status": "error", "message": f"Unable to reach Telegram servers: {exc}"})
            except Exception as exc:
                emit({"status": "error", "message": f"Primary Telegram reader error: {type(exc).__name__}: {exc}"})
            return 0


        if __name__ == "__main__":
            sys.exit(main())
        """
    }

    // MARK: - Process Runner

    private func runProcess(
        executable: String,
        arguments: [String],
        stdinData: Data?
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                env["PYTHONUNBUFFERED"] = "1"
                env["PYTHONIOENCODING"] = "utf-8"
                let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                var inPipe: Pipe?
                if stdinData != nil {
                    let p = Pipe()
                    proc.standardInput = p
                    inPipe = p
                }

                do {
                    try proc.run()
                    if let stdinData, let inPipe {
                        inPipe.fileHandleForWriting.write(stdinData)
                        try? inPipe.fileHandleForWriting.close()
                    }
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let stdout = String(data: outData, encoding: .utf8) ?? ""
                    let stderr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, stdout, stderr))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
