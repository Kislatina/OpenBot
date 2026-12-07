import Foundation

public enum TelegramAgentDaemonState: Equatable, Sendable {
    case stopped
    case starting
    case online(username: String?, displayName: String?, userID: Int64?)
    case error(String)

    public var isRunning: Bool {
        if case .online = self { return true }
        return false
    }

    public var isBusy: Bool {
        if case .starting = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .stopped:
            return "Остановлен (офлайн)"
        case .starting:
            return "Запуск агента и выход в сеть..."
        case .online(let username, let displayName, _):
            let who = username.map { "@\($0)" } ?? displayName ?? "Telegram"
            return "В сети (\(who))"
        case .error(let msg):
            return "Ошибка: \(msg)"
        }
    }
}

public struct IncomingTelegramMessage: Equatable, Sendable {
    public let chatID: String
    public let senderID: Int64
    public let senderUsername: String?
    public let senderName: String?
    public let messageID: String
    public let text: String
    public let isVoice: Bool
    public let mediaPath: String?

    public init(
        chatID: String,
        senderID: Int64,
        senderUsername: String?,
        senderName: String?,
        messageID: String,
        text: String,
        isVoice: Bool = false,
        mediaPath: String? = nil
    ) {
        self.chatID = chatID
        self.senderID = senderID
        self.senderUsername = senderUsername
        self.senderName = senderName
        self.messageID = messageID
        self.text = text
        self.isVoice = isVoice
        self.mediaPath = mediaPath
    }
}

public enum TelegramCallState: Equatable, Sendable {
    case idle
    case ringingIncoming(chatID: String, callerName: String?)
    case ringingOutgoing(chatID: String, purpose: String?)
    case active(chatID: String, isOutgoing: Bool, callerName: String?, purpose: String?)
    case error(String)

    public var isInCall: Bool {
        switch self {
        case .ringingIncoming, .ringingOutgoing, .active:
            return true
        case .idle, .error:
            return false
        }
    }

    public var label: String {
        switch self {
        case .idle:
            return "Нет активного звонка"
        case .ringingIncoming(_, let caller):
            return "Входящий звонок от \(caller ?? "владельца")..."
        case .ringingOutgoing(_, let purpose):
            if let purpose, !purpose.isEmpty {
                return "Набираю владельца (\(String(purpose.prefix(40))))..."
            }
            return "Набираю владельца..."
        case .active(_, let isOutgoing, let caller, _):
            let dir = isOutgoing ? "Исходящий" : "Входящий"
            return "\(dir) звонок активен (\(caller ?? "владелец"))"
        case .error(let msg):
            return "Ошибка звонка: \(msg)"
        }
    }
}

public struct TelegramCallSummary: Equatable, Sendable {
    public let chatID: String
    public let isOutgoing: Bool
    public let durationSeconds: Int
    public let transcript: String
    public let reason: String

    public init(chatID: String, isOutgoing: Bool, durationSeconds: Int, transcript: String, reason: String) {
        self.chatID = chatID
        self.isOutgoing = isOutgoing
        self.durationSeconds = durationSeconds
        self.transcript = transcript
        self.reason = reason
    }
}

public struct TelegramCallToolAction: Equatable, Sendable {
    public let chatID: String
    public let toolName: String
    public let arguments: [String: String]
    public let tags: [String]
    public let notifyInChat: Bool

    public init(
        chatID: String,
        toolName: String,
        arguments: [String: String],
        tags: [String] = [],
        notifyInChat: Bool = true
    ) {
        self.chatID = chatID
        self.toolName = toolName
        self.arguments = arguments
        self.tags = tags
        self.notifyInChat = notifyInChat
    }
}

public struct TelegramDaemonCallConfig: Equatable, Sendable {
    public let allowIncomingCalls: Bool
    public let allowOutgoingCalls: Bool
    public let realtimeEnabled: Bool
    public let realtimeProvider: String
    public let realtimeEndpointURL: String
    public let realtimeModel: String
    public let realtimeVoice: String
    public let realtimeAPIKey: String?
    public let baseInstructions: String

    public init(
        allowIncomingCalls: Bool = true,
        allowOutgoingCalls: Bool = true,
        realtimeEnabled: Bool = false,
        realtimeProvider: String = "xai_grok_realtime",
        realtimeEndpointURL: String = "wss://api.x.ai/v1/realtime",
        realtimeModel: String = "grok-2-realtime",
        realtimeVoice: String = "Ara",
        realtimeAPIKey: String? = nil,
        baseInstructions: String = ""
    ) {
        self.allowIncomingCalls = allowIncomingCalls
        self.allowOutgoingCalls = allowOutgoingCalls
        self.realtimeEnabled = realtimeEnabled
        self.realtimeProvider = realtimeProvider
        self.realtimeEndpointURL = realtimeEndpointURL
        self.realtimeModel = realtimeModel
        self.realtimeVoice = realtimeVoice
        self.realtimeAPIKey = realtimeAPIKey
        self.baseInstructions = baseInstructions
    }

    func toDictionary() -> [String: Any] {
        [
            "allow_incoming_calls": allowIncomingCalls,
            "allow_outgoing_calls": allowOutgoingCalls,
            "realtime_enabled": realtimeEnabled,
            "realtime_provider": realtimeProvider,
            "realtime_endpoint_url": realtimeEndpointURL,
            "realtime_model": realtimeModel,
            "realtime_voice": realtimeVoice,
            "realtime_api_key": realtimeAPIKey ?? "",
            "base_instructions": baseInstructions
        ]
    }
}

public enum TelegramAgentDaemonError: Error, LocalizedError, Sendable {
    case notRunning
    case runtimeMissing(String)
    case commandFailed(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .notRunning:
            return "Telegram-агент не запущен."
        case .runtimeMissing(let details):
            return details
        case .commandFailed(let details):
            return details
        case .timeout:
            return "Превышено время ожидания ответа от Telegram MTProto."
        }
    }
}

/// Постоянный MTProto-демон вторичного Telegram-аккаунта OpenBot (Telethon).
/// Держит аккаунт в статусе «в сети» (online heartbeat), слушает входящие сообщения от владельца
/// и реализует `TelegramMessagingTransport` (send / edit / delete) для живого прогресса и ответов.
public final class TelegramAgentDaemon: TelegramMessagingTransport, @unchecked Sendable {
    private let baseSessionDirectory: URL
    private let runtimeDirectory: URL

    private let lock = NSLock()
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var stdoutBuffer = Data()
    private var pendingRequests: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var isStopping = false
    private var logLines: [String] = []

    public var onStateChange: (@Sendable (TelegramAgentDaemonState) -> Void)?
    public var onIncomingMessage: (@Sendable (IncomingTelegramMessage) -> Void)?
    public var onLogUpdate: (@Sendable (String) -> Void)?
    public var onCallStateChange: (@Sendable (TelegramCallState) -> Void)?
    public var onCallEnded: (@Sendable (TelegramCallSummary) -> Void)?
    public var onCallToolAction: (@Sendable (TelegramCallToolAction) -> Void)?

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

    private var venvPythonURL: URL {
        runtimeDirectory
            .appendingPathComponent(".venv", isDirectory: true)
            .appendingPathComponent("bin/python3")
    }

    private var daemonScriptURL: URL {
        runtimeDirectory.appendingPathComponent("telegram_agent_daemon.py")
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

    public var isAlive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true
    }

    public func readLogs() -> String {
        lock.lock()
        defer { lock.unlock() }
        return logLines.joined(separator: "\n")
    }

    // MARK: - Lifecycle

    public func start(
        apiID: String,
        apiHash: String,
        sessionName: String,
        ownerUsernameOrID: String,
        keepOnlineIntervalSeconds: Int = 45,
        callConfig: TelegramDaemonCallConfig = TelegramDaemonCallConfig()
    ) throws {
        guard let numericAPIID = Int(apiID.trimmingCharacters(in: .whitespacesAndNewlines)), numericAPIID > 0 else {
            throw TelegramAgentDaemonError.runtimeMissing("Некорректный API ID для вторичного аккаунта Telegram.")
        }
        let trimmedHash = apiHash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHash.isEmpty else {
            throw TelegramAgentDaemonError.runtimeMissing("Отсутствует API Hash в Keychain для вторичного аккаунта Telegram.")
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: telethonSessionFileURL(for: sessionName).path) else {
            throw TelegramAgentDaemonError.runtimeMissing("Файл сессии telethon.session не найден. Сначала подключите вторичный аккаунт Telegram.")
        }
        guard fm.isExecutableFile(atPath: venvPythonURL.path) else {
            throw TelegramAgentDaemonError.runtimeMissing("Python/Telethon runtime не установлен. Переподключите вторичный аккаунт Telegram.")
        }

        // Останавливаем предыдущий экземпляр, если он ещё жив
        stop()

        try fm.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)
        try generateDaemonScript().write(to: daemonScriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: daemonScriptURL.path)

        let proc = Process()
        proc.executableURL = venvPythonURL
        proc.arguments = ["-u", daemonScriptURL.path]

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        lock.lock()
        self.isStopping = false
        self.stdoutBuffer = Data()
        self.process = proc
        self.stdinPipe = inPipe
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe
        lock.unlock()

        onStateChange?(.starting)
        appendLog("Запуск Telegram MTProto-агента (онлайн-присутствие + приём сообщений)...")

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.consumeStdout(chunk)
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") {
                let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    self?.appendLog("[stderr] \(clean)")
                }
            }
        }

        proc.terminationHandler = { [weak self] terminatedProc in
            guard let self else { return }
            self.lock.lock()
            let wasStopping = self.isStopping
            let pending = self.pendingRequests
            self.pendingRequests.removeAll()
            self.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
            self.stderrPipe?.fileHandleForReading.readabilityHandler = nil
            if self.process === terminatedProc {
                self.process = nil
                self.stdinPipe = nil
                self.stdoutPipe = nil
                self.stderrPipe = nil
            }
            self.lock.unlock()

            for (_, cont) in pending {
                cont.resume(throwing: TelegramAgentDaemonError.notRunning)
            }

            if wasStopping {
                self.appendLog("Telegram-агент остановлен (офлайн).")
                self.onCallStateChange?(.idle)
                self.onStateChange?(.stopped)
            } else {
                let code = terminatedProc.terminationStatus
                self.appendLog("Процесс Telegram-агента завершился неожиданно (код \(code)).")
                self.onCallStateChange?(.idle)
                self.onStateChange?(.error("Процесс агента завершился (код \(code))"))
            }
        }

        try proc.run()

        // Отправляем стартовую конфигурацию по stdin (секреты не светятся в ps)
        let bootConfig: [String: Any] = [
            "api_id": numericAPIID,
            "api_hash": trimmedHash,
            "session_path": telethonSessionBasePath(for: sessionName),
            "owner_filter": ownerUsernameOrID.trimmingCharacters(in: .whitespacesAndNewlines),
            "keep_online_interval_seconds": max(15, keepOnlineIntervalSeconds),
            "call_config": callConfig.toDictionary()
        ]
        try writeJSONLine(bootConfig)
    }

    public func stop() {
        lock.lock()
        guard let proc = process else {
            lock.unlock()
            return
        }
        isStopping = true
        lock.unlock()

        // Просим Python-демон корректно выставить offline=True и закрыть соединение
        _ = try? writeJSONLine(["cmd": "shutdown"])

        let deadline = Date().addingTimeInterval(2.5)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
        }

        lock.lock()
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        let pending = pendingRequests
        pendingRequests.removeAll()
        process = nil
        stdinPipe = nil
        stdoutPipe = nil
        stderrPipe = nil
        lock.unlock()

        for (_, cont) in pending {
            cont.resume(throwing: TelegramAgentDaemonError.notRunning)
        }
        onCallStateChange?(.idle)
        onStateChange?(.stopped)
    }

    // MARK: - TelegramMessagingTransport

    public func sendMessage(chatID: String, text: String) async throws -> String {
        let resp = try await sendCommand([
            "cmd": "send_message",
            "chat_id": chatID,
            "text": text
        ])
        if let msgID = resp["message_id"] as? String {
            return msgID
        }
        if let msgInt = resp["message_id"] as? Int {
            return String(msgInt)
        }
        return ""
    }

    public func editMessage(chatID: String, messageID: String, text: String) async throws {
        _ = try await sendCommand([
            "cmd": "edit_message",
            "chat_id": chatID,
            "message_id": messageID,
            "text": text
        ])
    }

    public func deleteMessage(chatID: String, messageID: String) async throws {
        _ = try await sendCommand([
            "cmd": "delete_message",
            "chat_id": chatID,
            "message_id": messageID
        ])
    }

    public func sendTyping(chatID: String) async {
        _ = try? await sendCommand([
            "cmd": "set_typing",
            "chat_id": chatID
        ])
    }

    public func setOnline(_ online: Bool) async {
        _ = try? await sendCommand([
            "cmd": "set_online",
            "online": online
        ])
    }

    // MARK: - Voice Calls (Telegram P2P VoIP + Realtime Bridge)

    public func startCall(chatID: String? = nil, purpose: String, instructions: String? = nil) async throws {
        var payload: [String: Any] = [
            "cmd": "start_call",
            "purpose": purpose
        ]
        if let chatID, !chatID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["chat_id"] = chatID
        }
        if let instructions, !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["instructions"] = instructions
        }
        _ = try await sendCommand(payload)
    }

    public func endCall(chatID: String? = nil) async throws {
        var payload: [String: Any] = ["cmd": "end_call"]
        if let chatID, !chatID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["chat_id"] = chatID
        }
        _ = try await sendCommand(payload)
    }

    public func updateCallConfig(_ callConfig: TelegramDaemonCallConfig) async {
        guard isAlive else { return }
        _ = try? await sendCommand([
            "cmd": "update_call_config",
            "call_config": callConfig.toDictionary()
        ])
    }

    // MARK: - Internal IPC

    private func sendCommand(_ payload: [String: Any]) async throws -> [String: Any] {
        guard isAlive else {
            throw TelegramAgentDaemonError.notRunning
        }

        let reqID = UUID().uuidString
        var fullPayload = payload
        fullPayload["req_id"] = reqID

        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            guard process?.isRunning == true else {
                lock.unlock()
                continuation.resume(throwing: TelegramAgentDaemonError.notRunning)
                return
            }
            pendingRequests[reqID] = continuation
            lock.unlock()

            do {
                try writeJSONLine(fullPayload)
            } catch {
                lock.lock()
                let removed = pendingRequests.removeValue(forKey: reqID)
                lock.unlock()
                removed?.resume(throwing: error)
            }
        }
    }

    private func writeJSONLine(_ dict: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: dict) + Data("\n".utf8)
        lock.lock()
        let pipe = stdinPipe
        lock.unlock()
        guard let pipe else {
            throw TelegramAgentDaemonError.notRunning
        }
        try pipe.fileHandleForWriting.write(contentsOf: data)
    }

    private func consumeStdout(_ chunk: Data) {
        lock.lock()
        stdoutBuffer.append(chunk)
        var lines: [Data] = []
        let newline: UInt8 = 0x0A
        while let idx = stdoutBuffer.firstIndex(of: newline) {
            let lineData = stdoutBuffer.subdata(in: stdoutBuffer.startIndex..<idx)
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex...idx)
            if !lineData.isEmpty {
                lines.append(lineData)
            }
        }
        lock.unlock()

        for lineData in lines {
            handleEventLine(lineData)
        }
    }

    private func handleEventLine(_ lineData: Data) {
        guard let text = String(data: lineData, encoding: .utf8) else { return }
        let prefix = "OPENBOT_AGENT_JSON:"
        guard text.hasPrefix(prefix) else {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                appendLog(clean)
            }
            return
        }

        let jsonStr = String(text.dropFirst(prefix.count))
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else {
            return
        }

        switch event {
        case "ready":
            let username = obj["username"] as? String
            let displayName = obj["display_name"] as? String
            let userID = (obj["user_id"] as? NSNumber)?.int64Value
            let who = username.map { "@\($0)" } ?? displayName ?? "Telegram"
            appendLog("Агент подключён и в сети: \(who)")
            onStateChange?(.online(username: username, displayName: displayName, userID: userID))

        case "cmd_result":
            guard let reqID = obj["req_id"] as? String else { return }
            lock.lock()
            let cont = pendingRequests.removeValue(forKey: reqID)
            lock.unlock()
            let ok = (obj["ok"] as? Bool) ?? false
            if ok {
                cont?.resume(returning: obj)
            } else {
                let errMsg = (obj["error"] as? String) ?? "Неизвестная ошибка команды Telegram"
                cont?.resume(throwing: TelegramAgentDaemonError.commandFailed(errMsg))
            }

        case "incoming_message":
            let chatID = (obj["chat_id"] as? String) ?? String((obj["chat_id"] as? NSNumber)?.int64Value ?? 0)
            let senderID = (obj["sender_id"] as? NSNumber)?.int64Value ?? 0
            let senderUsername = obj["sender_username"] as? String
            let senderName = obj["sender_name"] as? String
            let msgID = (obj["message_id"] as? String) ?? String((obj["message_id"] as? NSNumber)?.int64Value ?? 0)
            let msgText = (obj["text"] as? String) ?? ""
            let isVoice = (obj["is_voice"] as? Bool) ?? false
            let mediaPath = obj["media_path"] as? String
            let who = senderUsername.map { "@\($0)" } ?? senderName ?? "ID \(senderID)"
            appendLog("Входящее от \(who): \(isVoice ? "[голосовое]" : String(msgText.prefix(80)))")
            let incoming = IncomingTelegramMessage(
                chatID: chatID,
                senderID: senderID,
                senderUsername: senderUsername,
                senderName: senderName,
                messageID: msgID,
                text: msgText,
                isVoice: isVoice,
                mediaPath: mediaPath
            )
            onIncomingMessage?(incoming)

        case "call_state":
            let stateName = (obj["state"] as? String) ?? "idle"
            let chatID = (obj["chat_id"] as? String) ?? String((obj["chat_id"] as? NSNumber)?.int64Value ?? 0)
            let callerName = obj["caller_name"] as? String
            let purpose = obj["purpose"] as? String
            let isOutgoing = (obj["is_outgoing"] as? Bool) ?? false
            switch stateName {
            case "ringing_incoming":
                onCallStateChange?(.ringingIncoming(chatID: chatID, callerName: callerName))
            case "ringing_outgoing":
                onCallStateChange?(.ringingOutgoing(chatID: chatID, purpose: purpose))
            case "active":
                onCallStateChange?(.active(chatID: chatID, isOutgoing: isOutgoing, callerName: callerName, purpose: purpose))
            case "error":
                let msg = (obj["message"] as? String) ?? "Ошибка звонка"
                onCallStateChange?(.error(msg))
            default:
                onCallStateChange?(.idle)
            }

        case "call_ended":
            let chatID = (obj["chat_id"] as? String) ?? String((obj["chat_id"] as? NSNumber)?.int64Value ?? 0)
            let isOutgoing = (obj["is_outgoing"] as? Bool) ?? false
            let duration = (obj["duration_seconds"] as? NSNumber)?.intValue ?? 0
            let transcript = (obj["transcript"] as? String) ?? ""
            let reason = (obj["reason"] as? String) ?? "Завершён"
            appendLog("Звонок завершён (\(duration)с, \(reason)).")
            onCallStateChange?(.idle)
            onCallEnded?(TelegramCallSummary(
                chatID: chatID,
                isOutgoing: isOutgoing,
                durationSeconds: duration,
                transcript: transcript,
                reason: reason
            ))

        case "call_tool_action":
            let chatID = (obj["chat_id"] as? String) ?? String((obj["chat_id"] as? NSNumber)?.int64Value ?? 0)
            let toolName = (obj["tool_name"] as? String) ?? ""
            let rawArgs = (obj["arguments"] as? [String: Any]) ?? [:]
            var stringArgs: [String: String] = [:]
            for (k, v) in rawArgs {
                if let s = v as? String {
                    stringArgs[k] = s
                } else if let b = v as? Bool {
                    stringArgs[k] = b ? "true" : "false"
                } else if let n = v as? NSNumber {
                    stringArgs[k] = n.stringValue
                }
            }
            let tags = (rawArgs["tags"] as? [String]) ?? []
            let notifyInChat = (rawArgs["notify_in_chat"] as? Bool) ?? true
            appendLog("Голосовой инструмент \(toolName) вызван во время звонка.")
            onCallToolAction?(TelegramCallToolAction(
                chatID: chatID,
                toolName: toolName,
                arguments: stringArgs,
                tags: tags,
                notifyInChat: notifyInChat
            ))

        case "log":
            if let msg = obj["message"] as? String {
                appendLog(msg)
            }

        case "error":
            let msg = (obj["message"] as? String) ?? "Неизвестная ошибка MTProto"
            appendLog("Ошибка: \(msg)")
            onStateChange?(.error(msg))

        default:
            break
        }
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        lock.lock()
        logLines.append(line)
        if logLines.count > 120 {
            logLines = Array(logLines.suffix(100))
        }
        let snapshot = logLines.joined(separator: "\n")
        lock.unlock()
        onLogUpdate?(snapshot)
    }

    // MARK: - Python Live MTProto Daemon Script

    public func generateDaemonScript() -> String {
        """
        #!/usr/bin/env python3
        \"\"\"OpenBot Live Telegram MTProto Agent Daemon (Online Presence + Messaging + P2P VoIP Calls + Realtime Audio Bridge).\"\"\"
        import array
        import asyncio
        import base64
        import json
        import os
        import signal
        import sys
        import tempfile
        import time
        from urllib.parse import urlencode, urlparse, urlunparse, parse_qsl
        from telethon import TelegramClient, events
        from telethon.tl.functions.account import UpdateStatusRequest
        from telethon.tl.functions.messages import SetTypingRequest
        from telethon.tl.types import SendMessageTypingAction

        try:
            from ntgcalls import FrameData, StreamDevice
            from pytgcalls import PyTgCalls, filters
            from pytgcalls.types import (
                CallConfig,
                ChatUpdate,
                Device,
                Direction,
                ExternalMedia,
                MediaStream,
                RecordStream,
                StreamFrames,
            )
            from pytgcalls.types.raw import AudioParameters
            HAS_PYTGCALLS = True
        except Exception as _tgcalls_err:
            HAS_PYTGCALLS = False
            PYTGCALLS_IMPORT_ERROR = str(_tgcalls_err)

        try:
            import websockets
            HAS_WEBSOCKETS = True
        except Exception as _ws_err:
            HAS_WEBSOCKETS = False
            WEBSOCKETS_IMPORT_ERROR = str(_ws_err)

        PREFIX = "OPENBOT_AGENT_JSON:"
        # Нативная частота WebRTC/Opus в Telegram — 48 кГц mono s16le (20 мс = 1920 байт)
        TG_SAMPLE_RATE = 48000
        CHANNELS = 1
        FRAME_DURATION_S = 0.02
        FRAME_BYTES = int(TG_SAMPLE_RATE * CHANNELS * 2 * FRAME_DURATION_S)  # 1920 bytes
        SILENCE_FRAME = bytes(FRAME_BYTES)
        PREBUFFER_FRAMES = 6  # 120 мс jitter-буфер перед началом фразы
        PREBUFFER_BYTES = FRAME_BYTES * PREBUFFER_FRAMES


        def emit(obj: dict) -> None:
            print(PREFIX + json.dumps(obj, ensure_ascii=False), flush=True)


        def normalize_handle(value: str) -> str:
            return (value or "").strip().lstrip("@").lower()


        def sender_matches_owner(sender, sender_id: int, owner_filter: str) -> bool:
            raw = (owner_filter or "").strip()
            if not raw:
                return True
            target = normalize_handle(raw)
            if not target:
                return True
            if str(sender_id) == target:
                return True
            username = normalize_handle(getattr(sender, "username", "") or "")
            if username and username == target:
                return True
            phone = (getattr(sender, "phone", "") or "").lstrip("+")
            if phone and phone == target.lstrip("+"):
                return True
            return False


        def format_sender_name(sender) -> str:
            first = getattr(sender, "first_name", "") or ""
            last = getattr(sender, "last_name", "") or ""
            return (first + " " + last).strip()


        def downsample_48k_to_24k(pcm_bytes: bytes) -> bytes:
            if not pcm_bytes:
                return b""
            src = array.array("h")
            src.frombytes(pcm_bytes[: len(pcm_bytes) - (len(pcm_bytes) % 2)])
            n = len(src)
            if n < 2:
                return b""
            out = array.array("h", ((src[i] + src[i + 1]) >> 1 for i in range(0, n - 1, 2)))
            return out.tobytes()


        def downsample_48k_to_16k(pcm_bytes: bytes) -> bytes:
            if not pcm_bytes:
                return b""
            src = array.array("h")
            src.frombytes(pcm_bytes[: len(pcm_bytes) - (len(pcm_bytes) % 2)])
            n = len(src)
            if n < 3:
                return b""
            out = array.array("h", ((src[i] + src[i + 1] + src[i + 2]) // 3 for i in range(0, n - 2, 3)))
            return out.tobytes()


        def upsample_24k_to_48k(pcm_bytes: bytes) -> bytes:
            if not pcm_bytes:
                return b""
            src = array.array("h")
            src.frombytes(pcm_bytes[: len(pcm_bytes) - (len(pcm_bytes) % 2)])
            n = len(src)
            if n == 0:
                return b""
            out = array.array("h")
            for i in range(n - 1):
                s0 = src[i]
                s1 = src[i + 1]
                out.append(s0)
                out.append((s0 + s1) >> 1)
            out.append(src[-1])
            out.append(src[-1])
            return out.tobytes()


        def append_query_params(url: str, extra: dict) -> str:
            parsed = urlparse(url)
            q = dict(parse_qsl(parsed.query))
            for k, v in extra.items():
                if v and k not in q:
                    q[k] = v
            return urlunparse(parsed._replace(query=urlencode(q)))


        VOICE_TOOLS_SPEC = [
            {
                "type": "function",
                "name": "end_call",
                "description": "Завершить и сбросить текущий голосовой звонок в Telegram. Вызывай после того, как попрощался с пользователем, или когда пользователь попросил положить трубку / завершить разговор.",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "reason": {
                            "type": "string",
                            "description": "Краткая причина завершения звонка (например: 'Разговор завершён', 'Пользователь попрощался').",
                        }
                    },
                    "required": ["reason"],
                },
            },
            {
                "type": "function",
                "name": "save_to_memory",
                "description": "Сохранить важный факт, договорённость, задачу или заметку из разговора в долгосрочную память пользователя (Obsidian Vault).",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "title": {
                            "type": "string",
                            "description": "Короткий понятный заголовок заметки.",
                        },
                        "content": {
                            "type": "string",
                            "description": "Содержимое заметки с деталями из разговора.",
                        },
                        "tags": {
                            "type": "array",
                            "items": {"type": "string"},
                            "description": "Необязательные теги без символа # (например: ['звонок', 'решение']).",
                        },
                    },
                    "required": ["title", "content"],
                },
            },
            {
                "type": "function",
                "name": "handoff_to_agent",
                "description": "Передать ответ пользователя, принятое решение или новую задачу из звонка основному текстовому агенту OpenBot (у которого есть доступ к Linux VM, памяти и чату Telegram). Вызывай сразу, как только пользователь дал ответ на срочный вопрос или попросил что-то сделать.",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "summary": {
                            "type": "string",
                            "description": "Краткое резюме того, о чём договорились в звонке.",
                        },
                        "user_answer": {
                            "type": "string",
                            "description": "Точный ответ или решение пользователя.",
                        },
                        "action_required": {
                            "type": "string",
                            "description": "Что конкретно должен сделать основной агент OpenBot (выполнить команду, продолжить задачу, проверить что-то и т.д.). Оставь пустым, если действие не требуется.",
                        },
                        "notify_in_chat": {
                            "type": "boolean",
                            "description": "Нужно ли основному агенту написать подтверждение или результат в текстовый чат Telegram.",
                        },
                    },
                    "required": ["summary", "user_answer"],
                },
            },
            {
                "type": "function",
                "name": "send_chat_message",
                "description": "Отправить текстовое сообщение пользователю в чат Telegram прямо во время звонка (например, краткий список, итог или заметку).",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "text": {
                            "type": "string",
                            "description": "Текст сообщения для отправки в чат Telegram.",
                        }
                    },
                    "required": ["text"],
                },
            },
        ]


        class ActiveVoiceCall:
            def __init__(
                self,
                chat_id: int,
                is_outgoing: bool,
                caller_name: str,
                purpose: str,
                instructions: str,
                call_cfg: dict,
                calls_client,
                tg_client,
                on_closed_cb,
            ):
                self.chat_id = chat_id
                self.is_outgoing = is_outgoing
                self.caller_name = caller_name
                self.purpose = purpose
                self.instructions = instructions
                self.call_cfg = dict(call_cfg)
                self.calls_client = calls_client
                self.tg_client = tg_client
                self.on_closed_cb = on_closed_cb

                self.started_at = time.monotonic()
                self.closed = False
                self.ws = None
                self.ws_ready = asyncio.Event()
                self.outbound_pcm = bytearray()
                self.playing_utterance = False
                self.utterance_eof = False
                self.pending_hangup_reason: str | None = None
                self.handled_tool_call_ids: set[str] = set()
                self.inbound_queue: asyncio.Queue[bytes] = asyncio.Queue(maxsize=300)
                self.transcript_lines: list[str] = []
                self._assistant_buf: list[str] = []
                self._tasks: list[asyncio.Task] = []

            @property
            def provider(self) -> str:
                return str(self.call_cfg.get("realtime_provider") or "xai_grok_realtime")

            def enqueue_inbound_audio(self, pcm_bytes: bytes) -> None:
                if self.closed or not pcm_bytes:
                    return
                if self.inbound_queue.full():
                    try:
                        self.inbound_queue.get_nowait()
                    except asyncio.QueueEmpty:
                        pass
                try:
                    self.inbound_queue.put_nowait(pcm_bytes)
                except asyncio.QueueFull:
                    pass

            def enqueue_outbound_audio(self, pcm_bytes: bytes, source_rate: int = TG_SAMPLE_RATE) -> None:
                if self.closed or not pcm_bytes:
                    return
                if source_rate == 24000:
                    pcm_bytes = upsample_24k_to_48k(pcm_bytes)
                self.utterance_eof = False
                self.outbound_pcm.extend(pcm_bytes)

            def clear_outbound_audio(self) -> None:
                self.outbound_pcm.clear()
                self.playing_utterance = False
                self.utterance_eof = False

            def build_transcript(self) -> str:
                if self._assistant_buf:
                    text = "".join(self._assistant_buf).strip()
                    if text:
                        self.transcript_lines.append(f"Агент: {text}")
                    self._assistant_buf.clear()
                return chr(10).join(self.transcript_lines[-32:])

            def start_loops(self) -> None:
                self._tasks.append(asyncio.create_task(self._audio_sender_loop()))
                self._tasks.append(asyncio.create_task(self._realtime_ws_loop()))

            async def _push_frame_fast(self, chunk: bytes) -> None:
                binding = getattr(self.calls_client, "_binding", None)
                if binding is not None:
                    await binding.send_external_frame(
                        self.chat_id,
                        StreamDevice.MICROPHONE,
                        chunk,
                        FrameData(),
                    )
                else:
                    await self.calls_client.send_frame(self.chat_id, Device.MICROPHONE, chunk)

            async def _audio_sender_loop(self) -> None:
                loop = asyncio.get_running_loop()
                next_tick = loop.time()
                try:
                    while not self.closed:
                        # Jitter-буфер: накапливаем 120 мс аудио перед стартом новой фразы,
                        # чтобы сетевые задержки WebSocket не вызывали прерывания звука.
                        if not self.playing_utterance:
                            if len(self.outbound_pcm) >= PREBUFFER_BYTES or (self.utterance_eof and len(self.outbound_pcm) > 0):
                                self.playing_utterance = True

                        if self.playing_utterance:
                            if len(self.outbound_pcm) >= FRAME_BYTES:
                                chunk = bytes(self.outbound_pcm[:FRAME_BYTES])
                                del self.outbound_pcm[:FRAME_BYTES]
                            elif len(self.outbound_pcm) > 0 and self.utterance_eof:
                                tail = bytes(self.outbound_pcm)
                                self.outbound_pcm.clear()
                                chunk = tail + bytes(FRAME_BYTES - len(tail))
                                self.playing_utterance = False
                                self.utterance_eof = False
                            elif len(self.outbound_pcm) == 0:
                                self.playing_utterance = False
                                chunk = SILENCE_FRAME
                            else:
                                # Ждём добора полного 20мс кадра, не прерывая WebRTC heartbeat
                                chunk = SILENCE_FRAME
                        else:
                            # Постоянный поток тишины каждые 20 мс держит WebRTC/Opus стабильным без щелчков
                            chunk = SILENCE_FRAME

                        try:
                            await self._push_frame_fast(chunk)
                        except Exception as exc:
                            if not self.closed:
                                emit({"event": "log", "message": f"Ошибка отправки аудиофрейма в звонок: {exc}"})
                            break

                        next_tick += FRAME_DURATION_S
                        delay = next_tick - loop.time()
                        if delay > 0:
                            await asyncio.sleep(delay)
                        elif delay < -0.15:
                            next_tick = loop.time()
                except asyncio.CancelledError:
                    pass

            async def _schedule_graceful_hangup(self, reason: str) -> None:
                if self.pending_hangup_reason is not None:
                    return
                self.pending_hangup_reason = reason
                emit({"event": "log", "message": f"Агент завершает звонок ({reason})..."})
                # Даём модели договорить прощальную фразу и освободить аудио-буфер
                deadline = time.monotonic() + 7.0
                await asyncio.sleep(0.5)
                while not self.closed and time.monotonic() < deadline:
                    if len(self.outbound_pcm) == 0 and not self.playing_utterance:
                        break
                    await asyncio.sleep(0.15)
                await asyncio.sleep(0.45)
                if not self.closed:
                    await self.close(reason=reason, leave_telegram=True)

            async def _execute_voice_tool(self, ws, provider: str, call_id: str, name: str, raw_args: str) -> None:
                if call_id and call_id in self.handled_tool_call_ids:
                    return
                if call_id:
                    self.handled_tool_call_ids.add(call_id)

                try:
                    args = json.loads(raw_args) if isinstance(raw_args, str) and raw_args.strip() else {}
                    if not isinstance(args, dict):
                        args = {}
                except Exception:
                    args = {}

                result_obj = {"ok": True}
                should_trigger_followup = True

                if name == "end_call":
                    reason = str(args.get("reason") or "Агент завершил звонок").strip()
                    result_obj = {"ok": True, "message": "Звонок будет завершён сразу после прощания."}
                    asyncio.create_task(self._schedule_graceful_hangup(reason))
                elif name == "save_to_memory":
                    title = str(args.get("title") or "Заметка из звонка").strip()
                    content = str(args.get("content") or "").strip()
                    tags = args.get("tags") if isinstance(args.get("tags"), list) else []
                    emit({
                        "event": "call_tool_action",
                        "chat_id": str(self.chat_id),
                        "tool_name": "save_to_memory",
                        "arguments": {"title": title, "content": content, "tags": [str(t) for t in tags]},
                    })
                    result_obj = {"ok": True, "message": f"Сохранено в память (Obsidian Vault): {title}"}
                elif name == "handoff_to_agent":
                    summary = str(args.get("summary") or "").strip()
                    user_answer = str(args.get("user_answer") or "").strip()
                    action_required = str(args.get("action_required") or "").strip()
                    notify_in_chat = bool(args.get("notify_in_chat", True))
                    emit({
                        "event": "call_tool_action",
                        "chat_id": str(self.chat_id),
                        "tool_name": "handoff_to_agent",
                        "arguments": {
                            "summary": summary,
                            "user_answer": user_answer,
                            "action_required": action_required,
                            "notify_in_chat": notify_in_chat,
                        },
                    })
                    result_obj = {"ok": True, "message": "Ответ и задача переданы основному агенту OpenBot."}
                elif name == "send_chat_message":
                    text = str(args.get("text") or "").strip()
                    if text:
                        try:
                            await self.tg_client.send_message(self.chat_id, text)
                            emit({
                                "event": "call_tool_action",
                                "chat_id": str(self.chat_id),
                                "tool_name": "send_chat_message",
                                "arguments": {"text": text},
                            })
                            result_obj = {"ok": True, "message": "Сообщение отправлено в чат Telegram."}
                        except Exception as send_exc:
                            result_obj = {"ok": False, "error": str(send_exc)}
                    else:
                        result_obj = {"ok": False, "error": "Пустой текст сообщения."}
                else:
                    result_obj = {"ok": False, "error": f"Unknown tool: {name}"}

                if self.closed or ws is None:
                    return

                if provider == "gemini_live":
                    await ws.send(json.dumps({
                        "toolResponse": {
                            "functionResponses": [{
                                "id": call_id,
                                "name": name,
                                "response": result_obj,
                            }]
                        }
                    }))
                    return

                await ws.send(json.dumps({
                    "type": "conversation.item.create",
                    "item": {
                        "type": "function_call_output",
                        "call_id": call_id,
                        "output": json.dumps(result_obj, ensure_ascii=False),
                    },
                }))
                if should_trigger_followup and not self.closed:
                    await ws.send(json.dumps({"type": "response.create"}))

            async def _realtime_ws_loop(self) -> None:
                if not HAS_WEBSOCKETS:
                    emit({"event": "log", "message": f"websockets не установлен: {WEBSOCKETS_IMPORT_ERROR}"})
                    return

                endpoint = str(self.call_cfg.get("realtime_endpoint_url") or "").strip()
                api_key = str(self.call_cfg.get("realtime_api_key") or "").strip()
                model = str(self.call_cfg.get("realtime_model") or "").strip()
                voice = str(self.call_cfg.get("realtime_voice") or "Ara").strip()
                provider = self.provider

                if not endpoint:
                    emit({"event": "log", "message": "Realtime endpoint не задан — аудиомост не запущен."})
                    return
                if provider != "custom_ws" and not api_key:
                    emit({"event": "log", "message": "Не задан API-ключ Realtime Voice — аудиомост не запущен."})
                    return

                headers = {}
                ws_url = endpoint
                if provider == "xai_grok_realtime":
                    headers["Authorization"] = f"Bearer {api_key}"
                    if model and model.startswith("grok-voice"):
                        ws_url = append_query_params(ws_url, {"model": model})
                elif provider == "openai_realtime":
                    headers["Authorization"] = f"Bearer {api_key}"
                    headers["OpenAI-Beta"] = "realtime=v1"
                    if model:
                        ws_url = append_query_params(ws_url, {"model": model})
                elif provider == "gemini_live":
                    ws_url = append_query_params(ws_url, {"key": api_key})
                else:
                    if api_key:
                        headers["Authorization"] = f"Bearer {api_key}"

                try:
                    emit({"event": "log", "message": f"Подключение к Realtime Voice ({provider}, 48кГц)..."})
                    async with websockets.connect(
                        ws_url,
                        additional_headers=headers if headers else None,
                        ping_interval=20,
                        ping_timeout=20,
                        max_size=None,
                    ) as ws:
                        self.ws = ws
                        await self._send_session_init(ws, provider, model, voice)
                        self.ws_ready.set()
                        emit({"event": "log", "message": f"Realtime Voice подключён ({provider}, голос {voice}, инструменты активны)."})

                        sender_task = asyncio.create_task(self._inbound_audio_forwarder(ws, provider))
                        try:
                            async for raw_msg in ws:
                                if self.closed:
                                    break
                                if isinstance(raw_msg, bytes):
                                    try:
                                        raw_msg = raw_msg.decode("utf-8")
                                    except Exception:
                                        continue
                                try:
                                    ev = json.loads(raw_msg)
                                except Exception:
                                    continue
                                await self._handle_realtime_event(ws, ev, provider)
                        finally:
                            sender_task.cancel()
                            try:
                                await sender_task
                            except Exception:
                                pass
                except asyncio.CancelledError:
                    pass
                except Exception as exc:
                    emit({"event": "log", "message": f"Ошибка Realtime Voice WebSocket: {type(exc).__name__}: {exc}"})

            async def _send_session_init(self, ws, provider: str, model: str, voice: str) -> None:
                if provider == "gemini_live":
                    gemini_model = model if model.startswith("models/") else f"models/{model or 'gemini-2.5-flash-native-audio-preview'}"
                    gemini_decls = [
                        {
                            "name": t["name"],
                            "description": t["description"],
                            "parameters": t["parameters"],
                        }
                        for t in VOICE_TOOLS_SPEC
                    ]
                    setup_msg = {
                        "setup": {
                            "model": gemini_model,
                            "generationConfig": {
                                "responseModalities": ["AUDIO"],
                                "speechConfig": {
                                    "voiceConfig": {
                                        "prebuiltVoiceConfig": {"voiceName": voice or "Puck"}
                                    }
                                },
                            },
                            "systemInstruction": {
                                "parts": [{"text": self.instructions}]
                            },
                            "tools": [{"functionDeclarations": gemini_decls}],
                        }
                    }
                    await ws.send(json.dumps(setup_msg))
                    opening = (
                        f"Пользователь только что взял трубку в твоём исходящем звонке. Цель звонка: {self.purpose}. Поздоровайся и сразу скажи то, ради чего звонишь."
                        if self.is_outgoing
                        else "Пользователь позвонил тебе в Telegram, и ты только что взял трубку. Коротко и естественно поприветствуй его."
                    )
                    await ws.send(json.dumps({
                        "clientContent": {
                            "turns": [{"role": "user", "parts": [{"text": opening}]}],
                            "turnComplete": True,
                        }
                    }))
                    return

                if provider == "xai_grok_realtime":
                    # xAI нативно поддерживает 48000 Гц PCM — идеально совпадает с Telegram WebRTC!
                    session_obj = {
                        "voice": voice or "Ara",
                        "instructions": self.instructions,
                        "turn_detection": {
                            "type": "server_vad",
                            "threshold": 0.6,
                            "prefix_padding_ms": 300,
                            "silence_duration_ms": 650,
                        },
                        "audio": {
                            "input": {"format": {"type": "audio/pcm", "rate": TG_SAMPLE_RATE}},
                            "output": {"format": {"type": "audio/pcm", "rate": TG_SAMPLE_RATE}},
                        },
                        "tools": VOICE_TOOLS_SPEC,
                    }
                else:
                    session_obj = {
                        "modalities": ["audio", "text"],
                        "voice": voice or "alloy",
                        "instructions": self.instructions,
                        "input_audio_format": "pcm16",
                        "output_audio_format": "pcm16",
                        "turn_detection": {
                            "type": "server_vad",
                            "threshold": 0.6,
                            "prefix_padding_ms": 300,
                            "silence_duration_ms": 650,
                        },
                        "tools": VOICE_TOOLS_SPEC,
                    }

                await ws.send(json.dumps({"type": "session.update", "session": session_obj}))

                opening = (
                    f"Пользователь только что ответил на твой исходящий звонок. Цель звонка: {self.purpose}. Сразу поздоровайся и скажи по делу."
                    if self.is_outgoing
                    else "Пользователь только что позвонил тебе в Telegram, и ты взял трубку. Коротко и естественно поздоровайся и спроси, чем помочь."
                )
                await ws.send(json.dumps({
                    "type": "conversation.item.create",
                    "item": {
                        "type": "message",
                        "role": "user",
                        "content": [{"type": "input_text", "text": opening}],
                    },
                }))
                await ws.send(json.dumps({"type": "response.create"}))

            async def _inbound_audio_forwarder(self, ws, provider: str) -> None:
                buf = bytearray()
                chunk_target = FRAME_BYTES * 5  # ~100ms chunks at 48kHz
                try:
                    while not self.closed:
                        try:
                            pcm = await asyncio.wait_for(self.inbound_queue.get(), timeout=0.12)
                            buf.extend(pcm)
                        except asyncio.TimeoutError:
                            if not buf:
                                continue

                        if len(buf) >= chunk_target or (buf and self.inbound_queue.empty()):
                            raw = bytes(buf)
                            buf.clear()
                            if provider == "gemini_live":
                                raw_16k = downsample_48k_to_16k(raw)
                                if not raw_16k:
                                    continue
                                b64 = base64.b64encode(raw_16k).decode("ascii")
                                await ws.send(json.dumps({
                                    "realtimeInput": {
                                        "mediaChunks": [{
                                            "mimeType": "audio/pcm;rate=16000",
                                            "data": b64,
                                        }]
                                    }
                                }))
                            elif provider == "xai_grok_realtime":
                                # Нативный 48 кГц PCM напрямую в xAI без ресемплинга
                                b64 = base64.b64encode(raw).decode("ascii")
                                await ws.send(json.dumps({
                                    "type": "input_audio_buffer.append",
                                    "audio": b64,
                                }))
                            else:
                                raw_24k = downsample_48k_to_24k(raw)
                                if not raw_24k:
                                    continue
                                b64 = base64.b64encode(raw_24k).decode("ascii")
                                await ws.send(json.dumps({
                                    "type": "input_audio_buffer.append",
                                    "audio": b64,
                                }))
                except asyncio.CancelledError:
                    pass
                except Exception as exc:
                    if not self.closed:
                        emit({"event": "log", "message": f"Ошибка отправки аудио в Realtime WS: {exc}"})

            async def _handle_realtime_event(self, ws, ev: dict, provider: str) -> None:
                if provider == "gemini_live":
                    tool_call = ev.get("toolCall") or {}
                    for fc in tool_call.get("functionCalls") or []:
                        fc_id = str(fc.get("id") or "")
                        fc_name = str(fc.get("name") or "")
                        fc_args = json.dumps(fc.get("args") or {}, ensure_ascii=False)
                        await self._execute_voice_tool(ws, provider, fc_id, fc_name, fc_args)

                    sc = ev.get("serverContent") or {}
                    if sc.get("interrupted"):
                        self.clear_outbound_audio()
                    mt = sc.get("modelTurn") or {}
                    for part in mt.get("parts") or []:
                        inline = part.get("inlineData") or {}
                        data_b64 = inline.get("data")
                        if data_b64:
                            try:
                                self.enqueue_outbound_audio(base64.b64decode(data_b64), source_rate=24000)
                            except Exception:
                                pass
                        text_part = part.get("text")
                        if text_part:
                            self._assistant_buf.append(text_part)
                    if sc.get("turnComplete"):
                        self.utterance_eof = True
                        if self._assistant_buf:
                            msg = "".join(self._assistant_buf).strip()
                            if msg:
                                self.transcript_lines.append(f"Агент: {msg}")
                            self._assistant_buf.clear()
                    return

                ev_type = ev.get("type") or ""
                if ev_type in ("response.output_audio.delta", "response.audio.delta"):
                    delta = ev.get("delta")
                    if delta:
                        try:
                            src_rate = TG_SAMPLE_RATE if provider == "xai_grok_realtime" else 24000
                            self.enqueue_outbound_audio(base64.b64decode(delta), source_rate=src_rate)
                        except Exception:
                            pass
                elif ev_type in ("response.output_audio.done", "response.audio.done"):
                    self.utterance_eof = True
                elif ev_type == "input_audio_buffer.speech_started":
                    # Пользователь перебил агента — очищаем буфер воспроизведения
                    self.clear_outbound_audio()
                elif ev_type == "response.function_call_arguments.done":
                    call_id = str(ev.get("call_id") or "")
                    name = str(ev.get("name") or "")
                    raw_args = str(ev.get("arguments") or "{}")
                    await self._execute_voice_tool(ws, provider, call_id, name, raw_args)
                elif ev_type == "response.output_item.done":
                    item = ev.get("item") or {}
                    if item.get("type") == "function_call":
                        call_id = str(item.get("call_id") or "")
                        name = str(item.get("name") or "")
                        raw_args = str(item.get("arguments") or "{}")
                        await self._execute_voice_tool(ws, provider, call_id, name, raw_args)
                elif ev_type in ("response.output_audio_transcript.delta", "response.audio_transcript.delta"):
                    delta = ev.get("delta") or ""
                    if delta:
                        self._assistant_buf.append(delta)
                elif ev_type in ("response.output_audio_transcript.done", "response.audio_transcript.done", "response.done"):
                    self.utterance_eof = True
                    if self._assistant_buf:
                        msg = "".join(self._assistant_buf).strip()
                        if msg:
                            self.transcript_lines.append(f"Агент: {msg}")
                        self._assistant_buf.clear()
                elif ev_type == "conversation.item.input_audio_transcription.completed":
                    transcript = (ev.get("transcript") or "").strip()
                    if transcript:
                        self.transcript_lines.append(f"Пользователь: {transcript}")
                elif ev_type == "error":
                    err_obj = ev.get("error") or ev
                    emit({"event": "log", "message": f"Realtime API ошибка: {err_obj}"})

            async def close(self, reason: str = "Завершён", leave_telegram: bool = False) -> None:
                if self.closed:
                    return
                self.closed = True
                self.outbound_pcm.clear()
                self.playing_utterance = False

                if self.ws is not None:
                    try:
                        await self.ws.close()
                    except Exception:
                        pass
                    self.ws = None

                for t in self._tasks:
                    if not t.done():
                        t.cancel()
                for t in self._tasks:
                    try:
                        await t
                    except Exception:
                        pass
                self._tasks.clear()

                if leave_telegram:
                    try:
                        await self.calls_client.leave_call(self.chat_id)
                    except Exception:
                        pass

                duration = max(0, int(time.monotonic() - self.started_at))
                transcript = self.build_transcript()
                emit({
                    "event": "call_ended",
                    "chat_id": str(self.chat_id),
                    "is_outgoing": self.is_outgoing,
                    "duration_seconds": duration,
                    "transcript": transcript,
                    "reason": reason,
                })
                if self.on_closed_cb:
                    self.on_closed_cb(self.chat_id)


        async def run_daemon(cfg: dict) -> None:
            api_id = int(cfg["api_id"])
            api_hash = str(cfg["api_hash"])
            session_path = str(cfg["session_path"])
            owner_filter = str(cfg.get("owner_filter") or "")
            online_interval = max(15, int(cfg.get("keep_online_interval_seconds", 45)))
            call_cfg = dict(cfg.get("call_config") or {})

            client = TelegramClient(
                session_path,
                api_id,
                api_hash,
                device_model="Mac",
                system_version="macOS",
                app_version="OpenBot 0.1.0",
                lang_code="ru",
                system_lang_code="ru",
                auto_reconnect=True,
                connection_retries=10,
                retry_delay=2,
                timeout=20,
            )

            stop_event = asyncio.Event()
            loop = asyncio.get_running_loop()

            for sig in (signal.SIGTERM, signal.SIGINT):
                try:
                    loop.add_signal_handler(sig, stop_event.set)
                except NotImplementedError:
                    pass

            await client.connect()
            if not await client.is_user_authorized():
                emit({"event": "error", "message": "Сессия Telegram не авторизована. Переподключите аккаунт."})
                await client.disconnect()
                return

            me = await client.get_me()
            my_id = getattr(me, "id", None)

            # Инициализируем VoIP-движок PyTgCalls (входящие и исходящие P2P звонки)
            calls_client = None
            active_calls: dict[int, ActiveVoiceCall] = {}
            last_owner_chat_id: int | None = None

            def remove_active_call(cid: int) -> None:
                active_calls.pop(cid, None)

            if HAS_PYTGCALLS:
                try:
                    calls_client = PyTgCalls(client)
                    await calls_client.start()
                    emit({"event": "log", "message": "VoIP-движок Telegram (py-tgcalls) запущен — входящие и исходящие звонки активны."})
                except Exception as call_init_exc:
                    calls_client = None
                    emit({"event": "log", "message": f"Не удалось запустить VoIP-движок py-tgcalls: {call_init_exc}"})
            else:
                emit({"event": "log", "message": f"py-tgcalls не установлен ({PYTGCALLS_IMPORT_ERROR}) — звонки недоступны."})

            # Сразу переводим аккаунт агента в статус «в сети» (Online)
            try:
                await client(UpdateStatusRequest(offline=False))
            except Exception as exc:
                emit({"event": "log", "message": f"Не удалось выставить статус online: {exc}"})

            emit({
                "event": "ready",
                "user_id": my_id,
                "username": getattr(me, "username", None),
                "display_name": format_sender_name(me) or None,
                "online": True,
            })

            def realtime_ready_error() -> str | None:
                if not call_cfg.get("realtime_enabled", False):
                    return "Голосовые Realtime-звонки выключены в настройках OpenBot («AI и Звонки»)."
                provider = str(call_cfg.get("realtime_provider") or "")
                api_key = str(call_cfg.get("realtime_api_key") or "").strip()
                if provider != "custom_ws" and not api_key:
                    return "Не задан API-ключ для Realtime Voice в OpenBot («AI и Звонки»)."
                if not HAS_WEBSOCKETS:
                    return "В Python-окружении не установлена библиотека websockets."
                return None

            async def attach_voice_session(
                chat_id: int,
                is_outgoing: bool,
                caller_name: str,
                purpose: str,
                instructions: str,
            ) -> None:
                # Включаем захват входящего аудио от собеседника (48kHz mono PCM)
                await calls_client.record(
                    chat_id,
                    RecordStream(
                        audio=True,
                        audio_parameters=AudioParameters(bitrate=TG_SAMPLE_RATE, channels=CHANNELS),
                    ),
                )
                session = ActiveVoiceCall(
                    chat_id=chat_id,
                    is_outgoing=is_outgoing,
                    caller_name=caller_name,
                    purpose=purpose,
                    instructions=instructions,
                    call_cfg=call_cfg,
                    calls_client=calls_client,
                    tg_client=client,
                    on_closed_cb=remove_active_call,
                )
                active_calls[chat_id] = session
                emit({
                    "event": "call_state",
                    "state": "active",
                    "chat_id": str(chat_id),
                    "is_outgoing": is_outgoing,
                    "caller_name": caller_name,
                    "purpose": purpose,
                })
                session.start_loops()

            if calls_client is not None:
                @calls_client.on_update(filters.chat_update(ChatUpdate.Status.INCOMING_CALL))
                async def on_incoming_call(_client, update: ChatUpdate):
                    chat_id = update.chat_id
                    try:
                        caller = await client.get_entity(chat_id)
                    except Exception:
                        caller = None
                    caller_name = format_sender_name(caller) or getattr(caller, "username", None) or f"ID {chat_id}"

                    if not call_cfg.get("allow_incoming_calls", True):
                        emit({"event": "log", "message": f"Входящий звонок от {caller_name} отклонён (приём звонков выключен в настройках)."})
                        try:
                            await calls_client.leave_call(chat_id)
                        except Exception:
                            pass
                        return

                    if caller is not None and not sender_matches_owner(caller, chat_id, owner_filter):
                        emit({"event": "log", "message": f"Входящий звонок от {caller_name} игнорирован (не владелец {owner_filter})."})
                        return

                    emit({
                        "event": "log",
                        "message": f"Входящий звонок от {caller_name} — поднимаю трубку...",
                    })
                    emit({
                        "event": "call_state",
                        "state": "ringing_incoming",
                        "chat_id": str(chat_id),
                        "caller_name": caller_name,
                    })

                    rt_err = realtime_ready_error()
                    if rt_err:
                        emit({"event": "log", "message": f"Не могу вести голосовой звонок: {rt_err}"})
                        emit({"event": "call_state", "state": "error", "chat_id": str(chat_id), "message": rt_err})
                        try:
                            await calls_client.leave_call(chat_id)
                        except Exception:
                            pass
                        try:
                            await client.send_message(chat_id, f"Вижу твой звонок, но голосовой модуль не готов: {rt_err}")
                        except Exception:
                            pass
                        emit({"event": "call_state", "state": "idle", "chat_id": str(chat_id)})
                        return

                    try:
                        await calls_client.play(
                            chat_id,
                            MediaStream(
                                ExternalMedia.AUDIO,
                                audio_parameters=AudioParameters(bitrate=TG_SAMPLE_RATE, channels=CHANNELS),
                            ),
                            config=CallConfig(timeout=45),
                        )
                        base_instr = str(call_cfg.get("base_instructions") or "Ты OpenBot — персональный ИИ-агент пользователя. Говори естественно, кратко и по делу на русском.")
                        await attach_voice_session(
                            chat_id=chat_id,
                            is_outgoing=False,
                            caller_name=caller_name,
                            purpose="Входящий звонок от пользователя",
                            instructions=base_instr,
                        )
                    except Exception as exc:
                        emit({"event": "log", "message": f"Ошибка при приёме входящего звонка: {type(exc).__name__}: {exc}"})
                        emit({"event": "call_state", "state": "idle", "chat_id": str(chat_id)})

                @calls_client.on_update(filters.stream_frame(Direction.INCOMING, Device.MICROPHONE))
                async def on_incoming_frames(_client, update: StreamFrames):
                    session = active_calls.get(update.chat_id)
                    if session is None:
                        return
                    for frame in update.frames:
                        if frame.frame:
                            session.enqueue_inbound_audio(frame.frame)

                @calls_client.on_update(filters.chat_update(ChatUpdate.Status.LEFT_CALL))
                async def on_left_call(_client, update: ChatUpdate):
                    session = active_calls.get(update.chat_id)
                    if session is not None:
                        await session.close(reason="Собеседник завершил звонок", leave_telegram=False)
                    else:
                        emit({"event": "call_state", "state": "idle", "chat_id": str(update.chat_id)})

            @client.on(events.NewMessage(incoming=True))
            async def on_new_message(event):
                nonlocal last_owner_chat_id
                try:
                    if not event.is_private:
                        return
                    sender_id = event.sender_id or 0
                    if sender_id == 777000 or (my_id is not None and sender_id == my_id):
                        return
                    sender = await event.get_sender()
                    if getattr(sender, "bot", False):
                        return
                    if not sender_matches_owner(sender, sender_id, owner_filter):
                        sender_un = getattr(sender, "username", None) or str(sender_id)
                        emit({
                            "event": "log",
                            "message": f"Игнорировано сообщение от {sender_un} (не совпадает с владельцем {owner_filter}).",
                        })
                        return

                    last_owner_chat_id = int(event.chat_id)
                    text = event.raw_text or ""
                    is_voice = bool(event.message and event.message.voice)
                    media_path = None
                    if is_voice:
                        try:
                            tmp_dir = os.path.join(tempfile.gettempdir(), "openbot_tg_voice")
                            os.makedirs(tmp_dir, exist_ok=True)
                            media_path = await event.download_media(
                                file=os.path.join(tmp_dir, f"voice_{event.chat_id}_{event.id}.ogg")
                            )
                        except Exception as dl_exc:
                            emit({"event": "log", "message": f"Не удалось скачать голосовое: {dl_exc}"})

                    if not text.strip() and not is_voice:
                        return

                    # Отмечаем сообщение прочитанным и показываем статус «печатает...»
                    try:
                        await client.send_read_acknowledge(event.chat_id, event.message)
                        await client(UpdateStatusRequest(offline=False))
                        await client(SetTypingRequest(peer=event.chat_id, action=SendMessageTypingAction()))
                    except Exception:
                        pass

                    emit({
                        "event": "incoming_message",
                        "chat_id": str(event.chat_id),
                        "sender_id": sender_id,
                        "sender_username": getattr(sender, "username", None),
                        "sender_name": format_sender_name(sender) or None,
                        "message_id": str(event.id),
                        "text": text,
                        "is_voice": is_voice,
                        "media_path": media_path,
                    })
                except Exception as exc:
                    emit({"event": "log", "message": f"Ошибка обработки входящего сообщения: {exc}"})

            async def online_heartbeat():
                while not stop_event.is_set():
                    try:
                        await asyncio.wait_for(stop_event.wait(), timeout=online_interval)
                        break
                    except asyncio.TimeoutError:
                        if client.is_connected():
                            try:
                                await client(UpdateStatusRequest(offline=False))
                            except Exception as exc:
                                emit({"event": "log", "message": f"Heartbeat online ошибка: {exc}"})

            async def resolve_call_target(raw_chat_id) -> tuple[int, str]:
                target = raw_chat_id or last_owner_chat_id or owner_filter
                if not target:
                    raise RuntimeError("Не указан получатель звонка (задайте @username или ID владельца в настройках Telegram).")
                if isinstance(target, str) and target.strip().lstrip("-").isdigit():
                    target = int(target.strip())
                entity = await client.get_entity(target)
                name = format_sender_name(entity) or getattr(entity, "username", None) or str(entity.id)
                return int(entity.id), name

            async def handle_command(req: dict):
                cmd = req.get("cmd")
                req_id = req.get("req_id")
                try:
                    if cmd == "shutdown":
                        stop_event.set()
                        return

                    if cmd == "update_call_config":
                        new_cfg = req.get("call_config")
                        if isinstance(new_cfg, dict):
                            call_cfg.update(new_cfg)
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True})
                        return

                    if cmd == "start_call":
                        if calls_client is None:
                            raise RuntimeError("VoIP-движок py-tgcalls не запущен.")
                        if not call_cfg.get("allow_outgoing_calls", True):
                            raise RuntimeError("Исходящие звонки выключены в настройках Telegram.")
                        rt_err = realtime_ready_error()
                        if rt_err:
                            raise RuntimeError(rt_err)

                        target_id, target_name = await resolve_call_target(req.get("chat_id"))
                        if target_id in active_calls:
                            raise RuntimeError("Звонок с этим собеседником уже идёт.")

                        purpose = str(req.get("purpose") or "Поговорить с пользователем").strip()
                        instructions = str(req.get("instructions") or call_cfg.get("base_instructions") or "Ты OpenBot — персональный ИИ-агент пользователя. Говори естественно, кратко и по делу на русском.").strip()

                        emit({"event": "log", "message": f"Исходящий звонок {target_name}: {purpose}"})
                        emit({
                            "event": "call_state",
                            "state": "ringing_outgoing",
                            "chat_id": str(target_id),
                            "purpose": purpose,
                        })

                        try:
                            await calls_client.play(
                                target_id,
                                MediaStream(
                                    ExternalMedia.AUDIO,
                                    audio_parameters=AudioParameters(bitrate=TG_SAMPLE_RATE, channels=CHANNELS),
                                ),
                                config=CallConfig(timeout=45),
                            )
                            await attach_voice_session(
                                chat_id=target_id,
                                is_outgoing=True,
                                caller_name=target_name,
                                purpose=purpose,
                                instructions=instructions,
                            )
                            emit({"event": "cmd_result", "req_id": req_id, "ok": True, "chat_id": str(target_id)})
                        except Exception as call_exc:
                            emit({"event": "call_state", "state": "idle", "chat_id": str(target_id)})
                            raise RuntimeError(f"Не удалось дозвониться ({type(call_exc).__name__}: {call_exc})")
                        return

                    if cmd == "end_call":
                        raw_cid = req.get("chat_id")
                        if raw_cid is not None and str(raw_cid).lstrip("-").isdigit():
                            cid = int(str(raw_cid))
                            sess = active_calls.get(cid)
                            if sess is not None:
                                await sess.close(reason="Завершён агентом", leave_telegram=True)
                            elif calls_client is not None:
                                try:
                                    await calls_client.leave_call(cid)
                                except Exception:
                                    pass
                        else:
                            for sess in list(active_calls.values()):
                                await sess.close(reason="Завершён агентом", leave_telegram=True)
                        emit({"event": "call_state", "state": "idle", "chat_id": str(raw_cid or "")})
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True})
                        return

                    if cmd == "send_message":
                        peer = int(req["chat_id"]) if str(req["chat_id"]).lstrip("-").isdigit() else req["chat_id"]
                        msg = await client.send_message(peer, str(req["text"]))
                        try:
                            await client(UpdateStatusRequest(offline=False))
                        except Exception:
                            pass
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True, "message_id": str(msg.id)})
                        return

                    if cmd == "edit_message":
                        peer = int(req["chat_id"]) if str(req["chat_id"]).lstrip("-").isdigit() else req["chat_id"]
                        msg_id = int(req["message_id"])
                        await client.edit_message(peer, msg_id, str(req["text"]))
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True})
                        return

                    if cmd == "delete_message":
                        peer = int(req["chat_id"]) if str(req["chat_id"]).lstrip("-").isdigit() else req["chat_id"]
                        msg_id = int(req["message_id"])
                        await client.delete_messages(peer, [msg_id])
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True})
                        return

                    if cmd == "set_typing":
                        peer = int(req["chat_id"]) if str(req["chat_id"]).lstrip("-").isdigit() else req["chat_id"]
                        await client(SetTypingRequest(peer=peer, action=SendMessageTypingAction()))
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True})
                        return

                    if cmd == "set_online":
                        online = bool(req.get("online", True))
                        await client(UpdateStatusRequest(offline=not online))
                        emit({"event": "cmd_result", "req_id": req_id, "ok": True})
                        return

                    emit({"event": "cmd_result", "req_id": req_id, "ok": False, "error": f"Unknown cmd: {cmd}"})
                except Exception as exc:
                    if req_id:
                        emit({"event": "cmd_result", "req_id": req_id, "ok": False, "error": str(exc)})

            async def stdin_reader():
                reader = asyncio.StreamReader()
                protocol = asyncio.StreamReaderProtocol(reader)
                await loop.connect_read_pipe(lambda: protocol, sys.stdin)
                while not stop_event.is_set():
                    line = await reader.readline()
                    if not line:
                        stop_event.set()
                        break
                    text = line.decode("utf-8", errors="ignore").strip()
                    if not text:
                        continue
                    try:
                        req = json.loads(text)
                        asyncio.create_task(handle_command(req))
                    except Exception as exc:
                        emit({"event": "log", "message": f"Некорректная команда stdin: {exc}"})

            hb_task = asyncio.create_task(online_heartbeat())
            stdin_task = asyncio.create_task(stdin_reader())

            try:
                await stop_event.wait()
            finally:
                hb_task.cancel()
                stdin_task.cancel()
                for sess in list(active_calls.values()):
                    try:
                        await sess.close(reason="Агент остановлен", leave_telegram=True)
                    except Exception:
                        pass
                try:
                    if client.is_connected():
                        await client(UpdateStatusRequest(offline=True))
                except Exception:
                    pass
                await client.disconnect()
                emit({"event": "stopped"})


        def main() -> int:
            first_line = sys.stdin.readline()
            if not first_line.strip():
                emit({"event": "error", "message": "Пустая конфигурация запуска Telegram-агента."})
                return 1
            cfg = json.loads(first_line)
            try:
                asyncio.run(run_daemon(cfg))
            except Exception as exc:
                emit({"event": "error", "message": f"{type(exc).__name__}: {exc}"})
                return 1
            return 0


        if __name__ == "__main__":
            sys.exit(main())
        """
    }
}
