import Foundation
import Security

public enum SecretKey: String, CaseIterable, Sendable {
    case aiProviderAPIKey = "ai.provider.api_key"
    case decisionModelAPIKey = "ai.decision.api_key"
    case realtimeVoiceAPIKey = "realtime.voice.api_key"
    case secondaryTelegramAPIHash = "telegram.secondary.api_hash"
    case primaryTelegramAPIHash = "telegram.primary.api_hash"
}

public protocol SecretStore: Sendable {
    func saveSecret(_ value: String, for key: SecretKey) throws
    func loadSecret(for key: SecretKey) throws -> String?
    func deleteSecret(for key: SecretKey) throws
    func hasSecret(for key: SecretKey) -> Bool
}

public extension SecretStore {
    func hasSecret(for key: SecretKey) -> Bool {
        guard let value = try? loadSecret(for: key) else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum SecretStoreError: Error, LocalizedError, Sendable {
    case encodingFailed
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Не удалось закодировать секрет в UTF-8."
        case .keychainFailure(let status):
            return "Ошибка macOS Keychain (код \(status))."
        }
    }
}

/// Безопасное хранение всех API-ключей и Telegram API Hash в системном macOS Keychain.
public final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    private let service: String

    public init(service: String = "io.openbot.macos.secrets") {
        self.service = service
    }

    public func saveSecret(_ value: String, for key: SecretKey) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteSecret(for: key)
            return
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecretStoreError.keychainFailure(addStatus)
            }
            return
        }

        throw SecretStoreError.keychainFailure(updateStatus)
    }

    public func loadSecret(for key: SecretKey) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainFailure(status)
        }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    public func deleteSecret(for key: SecretKey) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status)
        }
    }
}

/// Потокобезопасное хранилище в памяти для юнит-тестов.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [SecretKey: String] = [:]

    public init() {}

    public func saveSecret(_ value: String, for key: SecretKey) throws {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            storage.removeValue(forKey: key)
        } else {
            storage[key] = trimmed
        }
    }

    public func loadSecret(for key: SecretKey) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func deleteSecret(for key: SecretKey) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }
}
