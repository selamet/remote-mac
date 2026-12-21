import CryptoKit
import Foundation

/// What a device sends when it asks, through the account service, to connect to a Mac: a
/// one-time public key the Mac seals its answer to, signed by the device's own key.
public struct IntroductionOffer: Sendable {
    private static let signingContext = Data("remote-mac introduction offer v1".utf8)

    private let key: Curve25519.KeyAgreement.PrivateKey

    public init() { key = Curve25519.KeyAgreement.PrivateKey() }

    public var publicKey: Data { key.publicKey.rawRepresentation }

    /// Ties the one-time key to the device, so the Mac knows which device it would be letting in.
    public func signature(by device: DeviceKey) -> Data {
        device.sign(Self.signingContext + publicKey)
    }

    public static func isGenuine(key: Data, signature: Data, deviceKey: Data) -> Bool {
        key.count == 32 && DeviceKey.verify(signature: signature, transcript: signingContext + key, publicKey: deviceKey)
    }

    /// Opens what the Mac sealed to this offer.
    public func open(_ sealed: Data) throws -> IntroductionGrant {
        guard sealed.count > 32,
              let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: sealed.prefix(32)),
              let secret = try? key.sharedSecretFromKeyAgreement(with: theirs),
              let box = try? ChaChaPoly.SealedBox(combined: sealed.dropFirst(32)),
              let plain = try? ChaChaPoly.open(box, using: IntroductionGrant.key(secret, sender: Data(sealed.prefix(32)), receiver: publicKey)),
              let grant = IntroductionGrant(plain: plain) else { throw CryptoError.authentication }
        return grant
    }
}

/// The Mac's yes: what the device needs to connect, and whether the permission is for one session.
public struct IntroductionGrant: Equatable, Sendable {
    public var code: PairingCode
    /// True when the Mac let the device in for this session only.
    public var once: Bool

    public init(code: PairingCode, once: Bool) {
        self.code = code
        self.once = once
    }

    /// Seals the grant to the offer's key. The account service carries the result but cannot open it.
    public func sealed(to offerKey: Data) throws -> Data {
        guard let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: offerKey) else { throw CryptoError.badKey }
        let ours = Curve25519.KeyAgreement.PrivateKey()
        let sender = ours.publicKey.rawRepresentation
        guard let secret = try? ours.sharedSecretFromKeyAgreement(with: theirs),
              let plain = try? JSONSerialization.data(withJSONObject: ["c": code.string, "o": once]),
              let box = try? ChaChaPoly.seal(plain, using: Self.key(secret, sender: sender, receiver: offerKey)) else {
            throw CryptoError.badKey
        }
        return sender + box.combined
    }

    init?(plain: Data) {
        guard let fields = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any],
              let code = (fields["c"] as? String).flatMap(PairingCode.init(string:)),
              let once = fields["o"] as? Bool else { return nil }
        self.init(code: code, once: once)
    }

    static func key(_ secret: SharedSecret, sender: Data, receiver: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: sender + receiver,
                                       sharedInfo: Data("remote-mac introduction v1".utf8), outputByteCount: 32)
    }
}
