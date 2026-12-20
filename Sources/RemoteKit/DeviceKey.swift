import CryptoKit
import Foundation

/// A device's own signing key. The host remembers the public half of the devices it trusts, so
/// knowing the shared key alone is not enough to pass for one of them.
public struct DeviceKey: Sendable {
    private let key: Curve25519.Signing.PrivateKey

    public init() { key = Curve25519.Signing.PrivateKey() }

    public init(raw: Data) throws {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { throw CryptoError.badKey }
        self.key = key
    }

    /// The private key, for the keychain only.
    public var raw: Data { key.rawRepresentation }
    public var publicKey: Data { key.publicKey.rawRepresentation }

    public func sign(_ transcript: Data) -> Data {
        // Signing with a valid Curve25519 key does not fail.
        (try? key.signature(for: transcript)) ?? Data()
    }

    public static func verify(signature: Data, transcript: Data, publicKey: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: transcript)
    }
}

/// Keeps this device's signing key in the keychain.
public enum DeviceKeyStore {
    private static let account = "device-key"

    public static func loadOrCreate(service: String) throws -> DeviceKey {
        if let data = try KeyStore.loadData(service: service, account: account), let key = try? DeviceKey(raw: data) { return key }
        let key = DeviceKey()
        try KeyStore.saveData(key.raw, service: service, account: account)
        return key
    }

    @discardableResult
    public static func delete(service: String) -> Bool { KeyStore.deleteData(service: service, account: account) }
}
