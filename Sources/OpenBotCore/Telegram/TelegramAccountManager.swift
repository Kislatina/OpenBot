import Foundation

public enum TelegramAccountRole: String, Codable, Sendable {
    case secondaryAgent = "secondary_agent"
    case primaryContextPlugin = "primary_context_plugin"
}

public enum TelegramConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(String)
    case missingCredentials(String)
    case awaitingCode(phoneNumber: String, phoneCodeHash: String = "", deliveryDescription: String? = nil, codeLength: Int? = nil)
    case awaitingTwoFactorPassword(phoneNumber: String, passwordHint: String? = nil)
    case connected(phoneNumber: String, modeDescription: String)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isBusy: Bool {
        if case .connecting = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .disconnected: "Не подключён"
        case .connecting(let step): step
        case .missingCredentials(let reason): "Нужны данные: \(reason)"
        case .awaitingCode(let phone, _, let delivery, _):
            if let delivery, !delivery.isEmpty {
                "Ожидается код (\(phone)) — \(delivery)"
            } else {
                "Ожидается код из Telegram (\(phone))"
            }
        case .awaitingTwoFactorPassword(let phone, let hint):
            if let hint, !hint.isEmpty {
                "Ожидается 2FA-пароль (\(phone), подсказка: \(hint))"
            } else {
                "Ожидается 2FA-пароль (\(phone))"
            }
        case .connected(let phone, let mode): "Подключён (\(phone)) — \(mode)"
        case .error(let msg): "Ошибка: \(msg)"
        }
    }
}

public struct TelegramValidationIssue: Equatable, Sendable {
    public let field: String
    public let message: String

    public init(field: String, message: String) {
        self.field = field
        self.message = message
    }
}

/// Метаданные активной сессии на диске (без API Hash и секретов — секреты только в macOS Keychain).
public struct TelegramSessionMetadata: Codable, Equatable, Sendable {
    public let role: TelegramAccountRole
    public let phoneNumber: String
    public let apiID: String
    public let authorizedAt: Date
    public let isAuthorized: Bool
    public let userID: Int64?
    public let username: String?
    public let displayName: String?

    public init(
        role: TelegramAccountRole,
        phoneNumber: String,
        apiID: String,
        authorizedAt: Date = Date(),
        isAuthorized: Bool = true,
        userID: Int64? = nil,
        username: String? = nil,
        displayName: String? = nil
    ) {
        self.role = role
        self.phoneNumber = phoneNumber
        self.apiID = apiID
        self.authorizedAt = authorizedAt
        self.isAuthorized = isAuthorized
        self.userID = userID
        self.username = username
        self.displayName = displayName
    }
}

private struct TelegramBridgeResponse: Decodable {
    let status: String
    let message: String?
    let phone_code_hash: String?
    let delivery_type: String?
    let delivery_description: String?
    let code_length: Int?
    let password_hint: String?
    let user_id: Int64?
    let username: String?
    let display_name: String?
    let phone: String?
}

/// Менеджер подключения Telegram-аккаунтов (вторичный Core + основной Read-Only плагин).
/// Использует реальный MTProto (Telethon в изолированном Python-окружении через `uv` / `venv`)
/// для отправки кода подтверждения, автоматического определения 2FA (SRP) и хранения сессии вне git.
public final class TelegramAccountManager: Sendable {
    private let baseSessionDirectory: URL
    private let runtimeDirectory: URL

    public init(baseSessionDirectory: URL? = nil, runtimeDirectory: URL? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let openBotRoot = appSupport.appendingPathComponent("OpenBot", isDirectory: true)

        if let baseSessionDirectory {
            self.baseSessionDirectory = baseSessionDirectory
        } else {
            self.baseSessionDirectory = openBotRoot.appendingPathComponent("sessions", isDirectory: true)
        }

        if let runtimeDirectory {
            self.runtimeDirectory = runtimeDirectory
        } else {
            self.runtimeDirectory = openBotRoot
                .appendingPathComponent("runtime", isDirectory: true)
                .appendingPathComponent("telegram", isDirectory: true)
        }
    }

    public func sessionDirectory(for name: String) -> URL {
        baseSessionDirectory.appendingPathComponent(name, isDirectory: true)
    }

    public func telethonSessionFileURL(for sessionName: String) -> URL {
        sessionDirectory(for: sessionName).appendingPathComponent("telethon.session")
    }

    private func telethonSessionBasePath(for sessionName: String) -> String {
        sessionDirectory(for: sessionName).appendingPathComponent("telethon").path
    }

    private func metadataURL(for sessionName: String) -> URL {
        sessionDirectory(for: sessionName).appendingPathComponent("session_state.json")
    }

    private var venvDirectory: URL {
        runtimeDirectory.appendingPathComponent(".venv", isDirectory: true)
    }

    private var venvPythonURL: URL {
        venvDirectory.appendingPathComponent("bin/python3")
    }

    private var bridgeScriptURL: URL {
        runtimeDirectory.appendingPathComponent("telegram_auth_bridge.py")
    }

    // MARK: - Validation

    /// Нормализует телефон к E.164 (убирает пробелы, дефисы, скобки).
    public func normalizePhoneNumber(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let hasPlus = trimmed.hasPrefix("+")
        let digits = trimmed.filter(\.isNumber)
        return hasPlus ? "+\(digits)" : digits
    }

    /// Проверяет корректность API Hash (Telegram выдаёт 32-символьную hex-строку на my.telegram.org).
    public func isValidAPIHash(_ value: String?) -> Bool {
        guard let value else { return false }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 32 else { return false }
        let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        return trimmed.unicodeScalars.allSatisfy { hexSet.contains($0) }
    }

    public func validateCredentials(
        apiID: String,
        apiHashPresent: Bool,
        apiHashValue: String? = nil,
        phoneNumber: String,
        otherAccountPhone: String? = nil
    ) -> [TelegramValidationIssue] {
        var issues: [TelegramValidationIssue] = []

        let trimmedID = apiID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty || Int(trimmedID) == nil || (Int(trimmedID) ?? 0) <= 0 {
            issues.append(TelegramValidationIssue(field: "API ID", message: "API ID должен быть положительным числом (получается на my.telegram.org)."))
        }

        if !apiHashPresent {
            issues.append(TelegramValidationIssue(field: "API Hash", message: "Укажите API Hash и нажмите «В Keychain» (хранится безопасно в macOS Keychain)."))
        } else if let apiHashValue, !isValidAPIHash(apiHashValue) {
            issues.append(TelegramValidationIssue(field: "API Hash", message: "API Hash должен состоять из 32 hex-символов (проверьте значение с my.telegram.org)."))
        }

        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        if !normalizedPhone.hasPrefix("+") || normalizedPhone.count < 8 || normalizedPhone.count > 16 {
            issues.append(TelegramValidationIssue(field: "Телефон", message: "Введите номер в международном формате E.164, например +79991234567."))
        }

        if let other = otherAccountPhone {
            let normalizedOther = normalizePhoneNumber(other)
            if !normalizedPhone.isEmpty && !normalizedOther.isEmpty && normalizedPhone == normalizedOther {
                issues.append(TelegramValidationIssue(field: "Телефон", message: "Вторичный аккаунт агента и основной аккаунт не могут использовать один и тот же номер телефона."))
            }
        }

        return issues
    }

    // MARK: - Session Restoration

    /// Восстанавливает состояние подключения при перезапуске приложения.
    /// Если `requireRealSessionFile` == true (по умолчанию для продакшна), проверяет наличие реального файла `telethon.session`.
    public func restoreConnectionState(
        role: TelegramAccountRole,
        apiID: String,
        apiHashPresent: Bool,
        phoneNumber: String,
        sessionName: String,
        requireRealSessionFile: Bool = true
    ) -> TelegramConnectionState {
        let url = metadataURL(for: sessionName)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let meta = try? JSONDecoder().decode(TelegramSessionMetadata.self, from: data),
              meta.isAuthorized else {
            return .disconnected
        }

        if requireRealSessionFile && !FileManager.default.fileExists(atPath: telethonSessionFileURL(for: sessionName).path) {
            return .disconnected
        }

        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        guard apiHashPresent,
              meta.role == role,
              meta.apiID == apiID.trimmingCharacters(in: .whitespacesAndNewlines),
              meta.phoneNumber == normalizedPhone else {
            return .disconnected
        }

        let mode = formatConnectedDescription(role: role, username: meta.username, displayName: meta.displayName)
        return .connected(phoneNumber: normalizedPhone, modeDescription: mode)
    }

    // MARK: - Real MTProto Authorization (Telethon Bridge)

    /// Отправляет реальный запрос `auth.sendCode` на серверы Telegram (MTProto).
    public func sendAuthCode(
        role: TelegramAccountRole,
        apiID: String,
        apiHash: String?,
        phoneNumber: String,
        otherAccountPhone: String? = nil,
        sessionName: String,
        forceSMS: Bool = false,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> TelegramConnectionState {
        let trimmedHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHash = !(trimmedHash ?? "").isEmpty
        let issues = validateCredentials(
            apiID: apiID,
            apiHashPresent: hasHash,
            apiHashValue: trimmedHash,
            phoneNumber: phoneNumber,
            otherAccountPhone: otherAccountPhone
        )
        if let first = issues.first {
            return .missingCredentials(first.message)
        }

        guard let numericAPIID = Int(apiID.trimmingCharacters(in: .whitespacesAndNewlines)),
              let validHash = trimmedHash else {
            return .missingCredentials("Проверьте API ID и API Hash.")
        }

        let dir = sessionDirectory(for: sessionName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return .error("Не удалось создать директорию сессии: \(error.localizedDescription)")
        }

        do {
            try await ensureBridgeRuntimeInstalled(onProgress: onProgress)
        } catch {
            return .error(error.localizedDescription)
        }

        onProgress?("Подключение к серверам Telegram и отправка кода...")
        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        let payload: [String: Any] = [
            "action": "send_code",
            "api_id": numericAPIID,
            "api_hash": validHash,
            "phone": normalizedPhone,
            "session_path": telethonSessionBasePath(for: sessionName),
            "force_sms": forceSMS
        ]

        do {
            let resp = try await invokeBridge(payload: payload)
            switch resp.status {
            case "authorized":
                persistSession(
                    role: role,
                    apiID: "\(numericAPIID)",
                    phoneNumber: normalizedPhone,
                    sessionName: sessionName,
                    userID: resp.user_id,
                    username: resp.username,
                    displayName: resp.display_name
                )
                let mode = formatConnectedDescription(role: role, username: resp.username, displayName: resp.display_name)
                return .connected(phoneNumber: normalizedPhone, modeDescription: mode)

            case "code_sent":
                return .awaitingCode(
                    phoneNumber: normalizedPhone,
                    phoneCodeHash: resp.phone_code_hash ?? "",
                    deliveryDescription: resp.delivery_description,
                    codeLength: resp.code_length
                )

            default:
                return .error(resp.message ?? "Telegram отклонил запрос кода (\(resp.status)).")
            }
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// Подтверждает реальный одноразовый код из Telegram через MTProto `auth.signIn`.
    /// Автоматически определяет наличие 2FA (облачного пароля) по ответу Telegram.
    public func confirmAuthCode(
        _ code: String,
        role: TelegramAccountRole,
        apiID: String,
        apiHash: String?,
        phoneNumber: String,
        phoneCodeHash: String,
        sessionName: String
    ) async -> TelegramConnectionState {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines).filter(\.isNumber)
        guard cleaned.count >= 4, cleaned.count <= 8 else {
            return .error("Код подтверждения должен состоять из 4–8 цифр.")
        }

        guard let numericAPIID = Int(apiID.trimmingCharacters(in: .whitespacesAndNewlines)),
              let validHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines),
              !validHash.isEmpty else {
            return .missingCredentials("Отсутствует API ID или API Hash в Keychain.")
        }

        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        let payload: [String: Any] = [
            "action": "sign_in",
            "api_id": numericAPIID,
            "api_hash": validHash,
            "phone": normalizedPhone,
            "code": cleaned,
            "phone_code_hash": phoneCodeHash,
            "session_path": telethonSessionBasePath(for: sessionName)
        ]

        do {
            let resp = try await invokeBridge(payload: payload)
            switch resp.status {
            case "authorized":
                persistSession(
                    role: role,
                    apiID: "\(numericAPIID)",
                    phoneNumber: normalizedPhone,
                    sessionName: sessionName,
                    userID: resp.user_id,
                    username: resp.username,
                    displayName: resp.display_name
                )
                let mode = formatConnectedDescription(role: role, username: resp.username, displayName: resp.display_name)
                return .connected(phoneNumber: normalizedPhone, modeDescription: mode)

            case "two_factor_required":
                return .awaitingTwoFactorPassword(
                    phoneNumber: normalizedPhone,
                    passwordHint: resp.password_hint
                )

            default:
                return .error(resp.message ?? "Не удалось подтвердить код (\(resp.status)).")
            }
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// Подтверждает 2FA-пароль (облачный пароль Telegram) по протоколу SRP.
    public func confirmTwoFactorPassword(
        _ password: String,
        role: TelegramAccountRole,
        apiID: String,
        apiHash: String?,
        phoneNumber: String,
        sessionName: String
    ) async -> TelegramConnectionState {
        guard !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .error("Введите пароль двухфакторной аутентификации.")
        }

        guard let numericAPIID = Int(apiID.trimmingCharacters(in: .whitespacesAndNewlines)),
              let validHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines),
              !validHash.isEmpty else {
            return .missingCredentials("Отсутствует API ID или API Hash в Keychain.")
        }

        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        let payload: [String: Any] = [
            "action": "sign_in_2fa",
            "api_id": numericAPIID,
            "api_hash": validHash,
            "phone": normalizedPhone,
            "password": password,
            "session_path": telethonSessionBasePath(for: sessionName)
        ]

        do {
            let resp = try await invokeBridge(payload: payload)
            switch resp.status {
            case "authorized":
                persistSession(
                    role: role,
                    apiID: "\(numericAPIID)",
                    phoneNumber: normalizedPhone,
                    sessionName: sessionName,
                    userID: resp.user_id,
                    username: resp.username,
                    displayName: resp.display_name
                )
                let mode = formatConnectedDescription(role: role, username: resp.username, displayName: resp.display_name)
                return .connected(phoneNumber: normalizedPhone, modeDescription: mode)

            default:
                return .error(resp.message ?? "Неверный облачный пароль 2FA.")
            }
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// Проверяет живую сессию Telegram на сервере (`is_user_authorized` + `get_me`).
    public func verifyLiveSession(
        role: TelegramAccountRole,
        apiID: String,
        apiHash: String?,
        phoneNumber: String,
        sessionName: String
    ) async -> TelegramConnectionState {
        guard FileManager.default.fileExists(atPath: telethonSessionFileURL(for: sessionName).path),
              let numericAPIID = Int(apiID.trimmingCharacters(in: .whitespacesAndNewlines)),
              let validHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines),
              !validHash.isEmpty else {
            return .disconnected
        }

        do {
            try await ensureBridgeRuntimeInstalled(onProgress: nil)
            let normalizedPhone = normalizePhoneNumber(phoneNumber)
            let payload: [String: Any] = [
                "action": "check_session",
                "api_id": numericAPIID,
                "api_hash": validHash,
                "session_path": telethonSessionBasePath(for: sessionName)
            ]
            let resp = try await invokeBridge(payload: payload)
            if resp.status == "authorized" {
                persistSession(
                    role: role,
                    apiID: "\(numericAPIID)",
                    phoneNumber: normalizedPhone,
                    sessionName: sessionName,
                    userID: resp.user_id,
                    username: resp.username,
                    displayName: resp.display_name
                )
                let mode = formatConnectedDescription(role: role, username: resp.username, displayName: resp.display_name)
                return .connected(phoneNumber: normalizedPhone, modeDescription: mode)
            }
            return .disconnected
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// Корректно завершает сессию на стороне Telegram (`log_out`) и удаляет локальные файлы сессии.
    public func disconnectAsync(apiID: String, apiHash: String?, sessionName: String) async {
        if FileManager.default.fileExists(atPath: telethonSessionFileURL(for: sessionName).path),
           FileManager.default.fileExists(atPath: venvPythonURL.path),
           let numericAPIID = Int(apiID.trimmingCharacters(in: .whitespacesAndNewlines)),
           let validHash = apiHash?.trimmingCharacters(in: .whitespacesAndNewlines),
           !validHash.isEmpty {
            let payload: [String: Any] = [
                "action": "log_out",
                "api_id": numericAPIID,
                "api_hash": validHash,
                "session_path": telethonSessionBasePath(for: sessionName)
            ]
            _ = try? await invokeBridge(payload: payload)
        }
        disconnect(sessionName: sessionName)
    }

    // MARK: - Synchronous Helpers (Local Validation & Unit Tests)

    /// Локальная валидация и подготовка директории сессии (без сетевого запроса — используется в тестах).
    public func beginAuthorization(
        role: TelegramAccountRole,
        apiID: String,
        apiHashPresent: Bool,
        apiHashValue: String? = nil,
        phoneNumber: String,
        otherAccountPhone: String? = nil,
        sessionName: String
    ) -> TelegramConnectionState {
        let issues = validateCredentials(
            apiID: apiID,
            apiHashPresent: apiHashPresent,
            apiHashValue: apiHashValue,
            phoneNumber: phoneNumber,
            otherAccountPhone: otherAccountPhone
        )
        if let first = issues.first {
            return .missingCredentials(first.message)
        }

        let dir = sessionDirectory(for: sessionName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return .error("Не удалось создать директорию сессии: \(error.localizedDescription)")
        }

        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        return .awaitingCode(phoneNumber: normalizedPhone)
    }

    /// Локальная проверка формата кода (используется в оффлайн юнит-тестах).
    public func submitAuthCode(
        _ code: String,
        role: TelegramAccountRole,
        apiID: String = "",
        phoneNumber: String,
        sessionName: String? = nil,
        requires2FA: Bool = false
    ) -> TelegramConnectionState {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 4, cleaned.count <= 8, cleaned.allSatisfy(\.isNumber) else {
            return .error("Код подтверждения должен состоять из 4–8 цифр.")
        }

        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        if requires2FA {
            return .awaitingTwoFactorPassword(phoneNumber: normalizedPhone)
        }

        if let sessionName {
            persistSession(role: role, apiID: apiID, phoneNumber: normalizedPhone, sessionName: sessionName)
        }
        return .connected(phoneNumber: normalizedPhone, modeDescription: modeDescription(for: role))
    }

    public func submitTwoFactorPassword(
        _ password: String,
        role: TelegramAccountRole,
        apiID: String = "",
        phoneNumber: String,
        sessionName: String? = nil
    ) -> TelegramConnectionState {
        guard !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .error("Введите пароль двухфакторной аутентификации.")
        }
        let normalizedPhone = normalizePhoneNumber(phoneNumber)
        if let sessionName {
            persistSession(role: role, apiID: apiID, phoneNumber: normalizedPhone, sessionName: sessionName)
        }
        return .connected(phoneNumber: normalizedPhone, modeDescription: modeDescription(for: role))
    }

    /// Удаляет локальные файлы сессии.
    public func disconnect(sessionName: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: metadataURL(for: sessionName))
        let sessionBase = telethonSessionBasePath(for: sessionName)
        for suffix in [".session", ".session-journal", ".session-wal", ".session-shm"] {
            try? fm.removeItem(atPath: sessionBase + suffix)
        }
    }

    // MARK: - Python MTProto Bridge Script & Runtime

    public func generateBridgeScript() -> String {
        """
        #!/usr/bin/env python3
        \"\"\"OpenBot Telegram MTProto Auth Bridge (Telethon, JSON over stdin/stdout).\"\"\"
        import asyncio
        import json
        import sys
        from telethon import TelegramClient
        from telethon.errors import (
            ApiIdInvalidError,
            FloodWaitError,
            PasswordHashInvalidError,
            PhoneCodeEmptyError,
            PhoneCodeExpiredError,
            PhoneCodeInvalidError,
            PhoneNumberBannedError,
            PhoneNumberFloodError,
            PhoneNumberInvalidError,
            PhoneNumberUnoccupiedError,
            SendCodeUnavailableError,
            SessionPasswordNeededError,
        )
        from telethon.tl.functions.account import GetPasswordRequest

        PREFIX = "OPENBOT_TG_JSON:"

        def emit(obj: dict) -> None:
            print(PREFIX + json.dumps(obj, ensure_ascii=False), flush=True)

        def describe_code_type(code_type) -> tuple[str, str]:
            name = type(code_type).__name__ if code_type else "Unknown"
            mapping = {
                "SentCodeTypeApp": ("app", "Код отправлен в приложение Telegram на другом устройстве (чат «Telegram»)"),
                "SentCodeTypeSms": ("sms", "Код отправлен по SMS"),
                "SentCodeTypeCall": ("call", "Telegram позвонит на номер и продиктует код"),
                "SentCodeTypeFlashCall": ("call", "Входящий звонок-сброс от Telegram"),
                "SentCodeTypeMissedCall": ("call", "Входящий пропущенный звонок от Telegram"),
                "SentCodeTypeFragmentSms": ("fragment", "Код отправлен через Fragment"),
                "SentCodeTypeEmailCode": ("email", "Код отправлен на привязанный email"),
                "SentCodeTypeSetUpEmailRequired": ("email", "Требуется привязка email в официальном приложении Telegram"),
                "SentCodeTypeFirebaseSms": ("sms", "Код отправлен по SMS (Firebase)"),
            }
            return mapping.get(name, (name.lower(), f"Код отправлен ({name})"))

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

        async def run(req: dict) -> None:
            action = req.get("action")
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
                lang_code="ru",
                system_lang_code="ru",
                connection_retries=2,
                timeout=20,
            )

            await client.connect()
            try:
                if action == "check_session":
                    if await client.is_user_authorized():
                        me = await client.get_me()
                        emit({"status": "authorized", **user_info(me)})
                    else:
                        emit({"status": "unauthorized"})
                    return

                if action == "log_out":
                    if await client.is_user_authorized():
                        await client.log_out()
                    emit({"status": "logged_out"})
                    return

                if action == "send_code":
                    if await client.is_user_authorized():
                        me = await client.get_me()
                        emit({"status": "authorized", **user_info(me)})
                        return
                    phone = str(req["phone"])
                    force_sms = bool(req.get("force_sms", False))
                    sent = await client.send_code_request(phone, force_sms=force_sms)
                    delivery_type, delivery_desc = describe_code_type(sent.type)
                    code_len = getattr(sent.type, "length", None)
                    emit({
                        "status": "code_sent",
                        "phone_code_hash": sent.phone_code_hash,
                        "delivery_type": delivery_type,
                        "delivery_description": delivery_desc,
                        "code_length": code_len,
                    })
                    return

                if action == "sign_in":
                    phone = str(req["phone"])
                    code = str(req["code"])
                    phone_code_hash = str(req.get("phone_code_hash", ""))
                    try:
                        me = await client.sign_in(
                            phone=phone,
                            code=code,
                            phone_code_hash=phone_code_hash or None,
                        )
                        emit({"status": "authorized", **user_info(me)})
                    except SessionPasswordNeededError:
                        hint = None
                        try:
                            pwd = await client(GetPasswordRequest())
                            hint = getattr(pwd, "hint", None)
                        except Exception:
                            hint = None
                        emit({
                            "status": "two_factor_required",
                            "password_hint": hint,
                        })
                    return

                if action == "sign_in_2fa":
                    password = str(req["password"])
                    me = await client.sign_in(password=password)
                    emit({"status": "authorized", **user_info(me)})
                    return

                emit({"status": "error", "message": f"Неизвестное действие: {action}"})
            finally:
                await client.disconnect()

        def main() -> int:
            raw = sys.stdin.read()
            if not raw.strip():
                emit({"status": "error", "message": "Пустой запрос к Telegram bridge."})
                return 0
            req = json.loads(raw)
            try:
                asyncio.run(run(req))
            except ApiIdInvalidError:
                emit({"status": "error", "message": "Неверный API ID или API Hash. Проверьте значения на my.telegram.org (API development tools)."})
            except PhoneNumberInvalidError:
                emit({"status": "error", "message": "Неверный номер телефона. Проверьте международный формат (+...)."})
            except PhoneNumberBannedError:
                emit({"status": "error", "message": "Этот номер телефона заблокирован в Telegram."})
            except PhoneNumberUnoccupiedError:
                emit({"status": "error", "message": "На этот номер не зарегистрирован аккаунт Telegram. Сначала войдите в официальном приложении Telegram."})
            except PhoneNumberFloodError:
                emit({"status": "error", "message": "Слишком много попыток входа для этого номера. Попробуйте позже."})
            except FloodWaitError as exc:
                emit({"status": "error", "message": f"Telegram временно ограничил запросы (FloodWait). Подождите {exc.seconds} сек. и попробуйте снова."})
            except SendCodeUnavailableError:
                emit({"status": "error", "message": "Telegram не смог отправить код выбранным способом. Убедитесь, что аккаунт открыт в Telegram на другом устройстве, или попробуйте снова позже."})
            except (PhoneCodeInvalidError, PhoneCodeEmptyError):
                emit({"status": "invalid_code", "message": "Неверный код подтверждения. Проверьте цифры и попробуйте снова."})
            except PhoneCodeExpiredError:
                emit({"status": "code_expired", "message": "Срок действия кода истёк. Запросите код повторно."})
            except PasswordHashInvalidError:
                emit({"status": "invalid_password", "message": "Неверный облачный пароль 2FA. Попробуйте снова."})
            except (OSError, TimeoutError, ConnectionError) as exc:
                emit({"status": "error", "message": f"Нет связи с серверами Telegram (проверьте интернет/VPN): {exc}"})
            except Exception as exc:
                emit({"status": "error", "message": f"Ошибка Telegram MTProto: {type(exc).__name__}: {exc}"})
            return 0

        if __name__ == "__main__":
            sys.exit(main())
        """
    }

    private func ensureBridgeRuntimeInstalled(onProgress: (@Sendable (String) -> Void)?) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)

        // Всегда обновляем скрипт моста до актуальной версии
        try generateBridgeScript().write(to: bridgeScriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bridgeScriptURL.path)

        // Проверяем, установлены ли Telethon + PyTgCalls + WebSockets в изолированном venv
        if fm.isExecutableFile(atPath: venvPythonURL.path) {
            let check = try await runProcess(
                executable: venvPythonURL.path,
                arguments: ["-c", "import telethon, pytgcalls, websockets"],
                stdinData: nil
            )
            if check.exitCode == 0 {
                return
            }
        }

        let uvPath = findExecutable(named: "uv", extraCandidates: [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uv").path
        ])
        let pythonPath = findExecutable(named: "python3", extraCandidates: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ])

        guard uvPath != nil || pythonPath != nil else {
            throw NSError(
                domain: "OpenBot.Telegram",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Не найден `uv` или `python3` для запуска Telegram MTProto клиента."]
            )
        }

        onProgress?("Установка MTProto + VoIP-движка (Telethon, py-tgcalls, websockets)...")
        if let uv = uvPath {
            if !fm.isExecutableFile(atPath: venvPythonURL.path) {
                let res = try await runProcess(executable: uv, arguments: ["venv", venvDirectory.path], stdinData: nil)
                if res.exitCode != 0 {
                    throw NSError(
                        domain: "OpenBot.Telegram",
                        code: Int(res.exitCode),
                        userInfo: [NSLocalizedDescriptionKey: "Не удалось создать venv для Telegram: \(res.stderr.prefix(240))"]
                    )
                }
            }
            let install = try await runProcess(
                executable: uv,
                arguments: ["pip", "install", "--python", venvPythonURL.path, "telethon", "py-tgcalls", "websockets"],
                stdinData: nil
            )
            if install.exitCode != 0 {
                throw NSError(
                    domain: "OpenBot.Telegram",
                    code: Int(install.exitCode),
                    userInfo: [NSLocalizedDescriptionKey: "Не удалось установить Telethon/py-tgcalls: \(install.stderr.prefix(240))"]
                )
            }
        } else if let py = pythonPath {
            if !fm.isExecutableFile(atPath: venvPythonURL.path) {
                let res = try await runProcess(executable: py, arguments: ["-m", "venv", venvDirectory.path], stdinData: nil)
                if res.exitCode != 0 {
                    throw NSError(
                        domain: "OpenBot.Telegram",
                        code: Int(res.exitCode),
                        userInfo: [NSLocalizedDescriptionKey: "Не удалось создать venv для Telegram: \(res.stderr.prefix(240))"]
                    )
                }
            }
            let install = try await runProcess(
                executable: venvPythonURL.path,
                arguments: ["-m", "pip", "install", "--upgrade", "telethon", "py-tgcalls", "websockets"],
                stdinData: nil
            )
            if install.exitCode != 0 {
                throw NSError(
                    domain: "OpenBot.Telegram",
                    code: Int(install.exitCode),
                    userInfo: [NSLocalizedDescriptionKey: "Не удалось установить Telethon/py-tgcalls: \(install.stderr.prefix(240))"]
                )
            }
        }
    }

    private func invokeBridge(payload: [String: Any]) async throws -> TelegramBridgeResponse {
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let result = try await runProcess(
            executable: venvPythonURL.path,
            arguments: [bridgeScriptURL.path],
            stdinData: jsonData
        )

        let prefix = "OPENBOT_TG_JSON:"
        if let line = result.stdout.components(separatedBy: .newlines).last(where: { $0.hasPrefix(prefix) }) {
            let jsonPart = String(line.dropFirst(prefix.count))
            return try JSONDecoder().decode(TelegramBridgeResponse.self, from: Data(jsonPart.utf8))
        }

        let errDetail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        throw NSError(
            domain: "OpenBot.Telegram",
            code: Int(result.exitCode),
            userInfo: [NSLocalizedDescriptionKey: errDetail.isEmpty ? "Telegram bridge не вернул ответ (код \(result.exitCode))." : String(errDetail.prefix(300))]
        )
    }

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

    private func findExecutable(named name: String, extraCandidates: [String]) -> String? {
        let fm = FileManager.default
        for path in extraCandidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    // MARK: - Persistence & Formatting

    private func persistSession(
        role: TelegramAccountRole,
        apiID: String,
        phoneNumber: String,
        sessionName: String,
        userID: Int64? = nil,
        username: String? = nil,
        displayName: String? = nil
    ) {
        let dir = sessionDirectory(for: sessionName)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let meta = TelegramSessionMetadata(
            role: role,
            phoneNumber: phoneNumber,
            apiID: apiID.trimmingCharacters(in: .whitespacesAndNewlines),
            authorizedAt: Date(),
            isAuthorized: true,
            userID: userID,
            username: username,
            displayName: displayName
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(meta) {
            try? data.write(to: metadataURL(for: sessionName), options: .atomic)
        }
    }

    private func formatConnectedDescription(role: TelegramAccountRole, username: String?, displayName: String?) -> String {
        let base = modeDescription(for: role)
        if let username, !username.isEmpty {
            return "@\(username) · \(base)"
        }
        if let displayName, !displayName.isEmpty {
            return "\(displayName) · \(base)"
        }
        return base
    }

    private func modeDescription(for role: TelegramAccountRole) -> String {
        switch role {
        case .secondaryAgent: "Агент (диалог + звонки)"
        case .primaryContextPlugin: "Плагин контекста (read-only)"
        }
    }
}
