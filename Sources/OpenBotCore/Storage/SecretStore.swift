import Foundation
import Security

public enum SecretKey: String, CaseIterable, Sendable {
    case aiProviderAPIKey = "ai.provider.api_key"
    case decisionModelAPIKey = "ai.decision.api_key"
    case realtimeVoiceAPIKey = "realtime.voice.api_key"
    case voiceTTSAPIKey = "voice.tts.api_key"
    case secondaryTelegramAPIHash = "telegram.secondary.api_hash"
    case primaryTelegramAPIHash = "telegram.primary.api_hash"
    case googleOAuthClientSecret = "connectors.google.oauth_client_secret"
    case googleOAuthAccessToken = "connectors.google.oauth_access_token"
    case googleOAuthRefreshToken = "connectors.google.oauth_refresh_token"
}

public protocol SecretStore: Sendable {
    func saveSecret(_ value: String, for key: SecretKey) throws
    func loadSecret(for key: SecretKey) throws -> String?
    func deleteSecret(for key: SecretKey) throws
    func hasSecret(for key: SecretKey) -> Bool
    func existingSecretKeys() -> Set<SecretKey>
}

public extension SecretStore {
    func hasSecret(for key: SecretKey) -> Bool {
        guard let value = try? loadSecret(for: key) else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func existingSecretKeys() -> Set<SecretKey> {
        Set(SecretKey.allCases.filter { hasSecret(for: $0) })
    }
}

public enum SecretStoreError: Error, LocalizedError, Sendable {
    case encodingFailed
    case decodingFailed
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode secret as UTF-8."
        case .decodingFailed:
            return "Failed to decode secrets bundle from macOS Keychain."
        case .keychainFailure(let status):
            return "macOS Keychain error (code \(status))."
        }
    }
}

/// Low-level storage backend used by `KeychainSecretStore` (injectable for unit tests).
public protocol KeychainItemBackend: Sendable {
    func readData(service: String, account: String) throws -> Data?
    func writeData(_ data: Data, service: String, account: String) throws
    func deleteItem(service: String, account: String) throws
    func listAccounts(service: String) throws -> [String]
}

/// System macOS Keychain backend backed by Security.framework.
public struct SystemKeychainBackend: KeychainItemBackend, Sendable {
    public init() {}

    public func readData(service: String, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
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
        return result as? Data
    }

    public func writeData(_ data: Data, service: String, account: String) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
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

    public func deleteItem(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status)
        }
    }

    public func listAccounts(service: String) throws -> [String] {
        // Querying attributes without kSecReturnData does not trigger macOS Keychain password prompts.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainFailure(status)
        }
        guard let items = result as? [[String: Any]] else {
            return []
        }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }
}

/// Securely stores all API keys and Telegram API hashes in a single consolidated
/// macOS Keychain item with in-memory caching so the app needs at most one Keychain
/// authorization per launch. Existing legacy per-key items are automatically and
/// non-destructively migrated into the consolidated bundle on first access.
public final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    public static let bundleAccount = "openbot.secrets.bundle.v1"

    private let service: String
    private let backend: KeychainItemBackend
    private let lock = NSLock()
    private var cachedSecrets: [SecretKey: String] = [:]
    private var isCacheLoaded = false

    public init(
        service: String = "io.openbot.macos.secrets",
        backend: KeychainItemBackend = SystemKeychainBackend()
    ) {
        self.service = service
        self.backend = backend
    }

    public func saveSecret(_ value: String, for key: SecretKey) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteSecret(for: key)
            return
        }

        lock.lock()
        defer { lock.unlock() }

        var secrets = try loadSecretsLocked()
        secrets[key] = trimmed
        try persistBundleLocked(secrets)
        cachedSecrets = secrets
        isCacheLoaded = true
    }

    public func loadSecret(for key: SecretKey) throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        let secrets = try loadSecretsLocked()
        return secrets[key]
    }

    public func hasSecret(for key: SecretKey) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let secrets = try? loadSecretsLocked() else { return false }
        return secrets[key] != nil
    }

    public func existingSecretKeys() -> Set<SecretKey> {
        lock.lock()
        defer { lock.unlock() }

        guard let secrets = try? loadSecretsLocked() else { return [] }
        return Set(secrets.keys)
    }

    public func deleteSecret(for key: SecretKey) throws {
        lock.lock()
        defer { lock.unlock() }

        var secrets = try loadSecretsLocked()
        secrets.removeValue(forKey: key)
        try persistBundleLocked(secrets)
        // Clean up any legacy per-key item for the explicitly deleted secret so it cannot reappear.
        try? backend.deleteItem(service: service, account: key.rawValue)
        cachedSecrets = secrets
        isCacheLoaded = true
    }

    public func invalidateCache() {
        lock.lock()
        defer { lock.unlock() }
        cachedSecrets = [:]
        isCacheLoaded = false
    }

    // MARK: - Private Bundle & Legacy Migration

    private func loadSecretsLocked() throws -> [SecretKey: String] {
        if isCacheLoaded {
            return cachedSecrets
        }

        if let bundleData = try backend.readData(service: service, account: Self.bundleAccount) {
            let decoded = try decodeBundle(bundleData)
            cachedSecrets = decoded
            isCacheLoaded = true
            return decoded
        }

        // Consolidated bundle does not exist yet: check for legacy per-key items without
        // triggering password prompts for keys that do not exist.
        let existingAccounts = Set(try backend.listAccounts(service: service))
        let legacyKeys = SecretKey.allCases.filter { existingAccounts.contains($0.rawValue) }

        if legacyKeys.isEmpty {
            cachedSecrets = [:]
            isCacheLoaded = true
            return [:]
        }

        var migrated: [SecretKey: String] = [:]
        for legacyKey in legacyKeys {
            // If any legacy read fails (e.g. user cancels Keychain prompt), abort migration
            // without writing a partial bundle so nothing is lost.
            if let rawData = try backend.readData(service: service, account: legacyKey.rawValue),
               let text = String(data: rawData, encoding: .utf8) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    migrated[legacyKey] = trimmed
                }
            }
        }

        // Persist the consolidated bundle while keeping legacy items untouched as a safe backup.
        try persistBundleLocked(migrated)
        cachedSecrets = migrated
        isCacheLoaded = true
        return migrated
    }

    private func persistBundleLocked(_ secrets: [SecretKey: String]) throws {
        let rawDict = Dictionary(uniqueKeysWithValues: secrets.map { ($0.key.rawValue, $0.value) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(rawDict) else {
            throw SecretStoreError.encodingFailed
        }
        try backend.writeData(data, service: service, account: Self.bundleAccount)
    }

    private func decodeBundle(_ data: Data) throws -> [SecretKey: String] {
        guard let rawDict = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw SecretStoreError.decodingFailed
        }
        var result: [SecretKey: String] = [:]
        for (rawKey, value) in rawDict {
            guard let key = SecretKey(rawValue: rawKey) else { continue }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result[key] = trimmed
            }
        }
        return result
    }
}

/// Thread-safe in-memory secret store for unit tests.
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
