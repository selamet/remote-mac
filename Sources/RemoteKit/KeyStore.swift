import Foundation
import Security

public enum KeyStoreError: Error { case keychain(OSStatus) }

/// Stores the shared key as a generic password in the login keychain.
public enum KeyStore {
    private static let account = "shared-key"

    private static func query(_ service: String, _ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// Any secret kept under `service`; `account` tells them apart.
    public static func loadData(service: String, account: String) throws -> Data? {
        var q = query(service, account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeyStoreError.keychain(status) }
        return data
    }

    public static func saveData(_ data: Data, service: String, account: String) throws {
        SecItemDelete(query(service, account) as CFDictionary)
        var q = query(service, account)
        q[kSecValueData] = data
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
    }

    @discardableResult
    public static func deleteData(service: String, account: String) -> Bool {
        SecItemDelete(query(service, account) as CFDictionary) == errSecSuccess
    }

    public static func load(service: String) throws -> SharedKey? {
        try loadData(service: service, account: account).flatMap { try? SharedKey(raw: $0) }
    }

    public static func save(_ key: SharedKey, service: String) throws {
        try saveData(key.raw, service: service, account: account)
    }

    public static func loadOrCreate(service: String) throws -> SharedKey {
        if let existing = try load(service: service) { return existing }
        let key = SharedKey.generate()
        try save(key, service: service)
        return key
    }

    @discardableResult
    public static func delete(service: String) -> Bool {
        deleteData(service: service, account: account)
    }
}
