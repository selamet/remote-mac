import Foundation
import RemoteKit
import Security

public enum KeyStoreError: Error { case keychain(OSStatus) }

/// Stores the shared key as a generic password in the login keychain.
public enum KeyStore {
    private static let account = "shared-key"

    private static func query(_ service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    public static func load(service: String) throws -> SharedKey? {
        var q = query(service)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeyStoreError.keychain(status) }
        return try? SharedKey(raw: data)
    }

    public static func save(_ key: SharedKey, service: String) throws {
        SecItemDelete(query(service) as CFDictionary)
        var q = query(service)
        q[kSecValueData] = key.raw
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
    }

    public static func loadOrCreate(service: String) throws -> SharedKey {
        if let existing = try load(service: service) { return existing }
        let key = SharedKey.generate()
        try save(key, service: service)
        return key
    }

    @discardableResult
    public static func delete(service: String) -> Bool {
        SecItemDelete(query(service) as CFDictionary) == errSecSuccess
    }
}
