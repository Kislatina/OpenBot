import Foundation

public enum TelegramAccountRole: String, Codable, Sendable {
    case secondaryAgent = "secondary_agent"
    case primaryContextPlugin = "primary_context_plugin"
}

public enum TelegramConnectionState: Equatable, Sendable {
    case disconnected
    case missingCredentials(String)
    case awaitingCode(phoneNumber: String)
    case awaitingTwoFactorPassword(phoneNumber: String)
    case connected(phoneNumber: String, modeDescription: String)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .disconnected: "Не подключён"
        case .missingCredentials(let reason): "Нужны данные: \(reason)"
        case .awaitingCode(let phone): "Ожидается код из Telegram (\(phone))"
        case .awaitingTwoFactorPassword(let phone): "Ожидается 2FA-пароль (\(phone))"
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

/// Абстракция транспорта MTProto / TDLib.
/// В MVP используется локальная валидация и state-machine; в следующем этапе сюда
/// подключается реальный TDLib Swift-биндинг без изменения UI и доменной логики.
public final class TelegramAccountManager: Sendable {
    private let baseSessionDirectory: URL

    public init(baseSessionDirectory: URL? = nil) {
        if let baseSessionDirectory {
            self.baseSessionDirectory = baseSessionDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.baseSessionDirectory = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("sessions", isDirectory: true)
        }
    }

    public func sessionDirectory(for name: String) -> URL {
        baseSessionDirectory.appendingPathComponent(name, isDirectory: true)
    }

    public func validateCredentials(apiID: String, apiHashPresent: Bool, phoneNumber: String) -> [TelegramValidationIssue] {
        var issues: [TelegramValidationIssue] = []

        let trimmedID = apiID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty || Int(trimmedID) == nil {
            issues.append(TelegramValidationIssue(field: "API ID", message: "API ID должен быть числом (получается на my.telegram.org)."))
        }

        if !apiHashPresent {
            issues.append(TelegramValidationIssue(field: "API Hash", message: "Укажите API Hash (хранится безопасно в macOS Keychain)."))
        }

        let trimmedPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPhone.hasPrefix("+") || trimmedPhone.count < 8 {
            issues.append(TelegramValidationIssue(field: "Телефон", message: "Введите номер в международном формате, например +79991234567."))
        }

        return issues
    }

    /// Инициирует шаг авторизации (подготавливает изолированную директорию сессии вне git).
    public func beginAuthorization(
        role: TelegramAccountRole,
        apiID: String,
        apiHashPresent: Bool,
        phoneNumber: String,
        sessionName: String
    ) -> TelegramConnectionState {
        let issues = validateCredentials(apiID: apiID, apiHashPresent: apiHashPresent, phoneNumber: phoneNumber)
        if let first = issues.first {
            return .missingCredentials(first.message)
        }

        let dir = sessionDirectory(for: sessionName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return .error("Не удалось создать директорию сессии: \(error.localizedDescription)")
        }

        return .awaitingCode(phoneNumber: phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Подтверждает одноразовый код из Telegram (и опционально переходит к 2FA или подключению).
    public func submitAuthCode(
        _ code: String,
        role: TelegramAccountRole,
        phoneNumber: String,
        requires2FA: Bool = false
    ) -> TelegramConnectionState {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 4, cleaned.allSatisfy(\.isNumber) else {
            return .error("Код подтверждения должен состоять минимум из 4 цифр.")
        }

        if requires2FA {
            return .awaitingTwoFactorPassword(phoneNumber: phoneNumber)
        }

        let mode = role == .secondaryAgent
            ? "Агент (диалог + звонки)"
            : "Плагин контекста (read-only)"
        return .connected(phoneNumber: phoneNumber, modeDescription: mode)
    }

    public func submitTwoFactorPassword(
        _ password: String,
        role: TelegramAccountRole,
        phoneNumber: String
    ) -> TelegramConnectionState {
        guard !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .error("Введите пароль двухфакторной аутентификации.")
        }
        let mode = role == .secondaryAgent
            ? "Агент (диалог + звонки)"
            : "Плагин контекста (read-only)"
        return .connected(phoneNumber: phoneNumber, modeDescription: mode)
    }
}
