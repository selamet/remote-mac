import CryptoKit
import Foundation

public enum CryptoError: Error, Equatable { case badKey, authentication, replay }

/// Bytes a sealed packet adds to its plaintext: 8-byte counter and 16-byte tag.
public let sealOverhead = 24

/// The 256-bit secret both sides are given once, out of band.
public struct SharedKey: Equatable, Sendable {
    public let raw: Data

    public init(raw: Data) throws {
        guard raw.count == 32 else { throw CryptoError.badKey }
        self.raw = Data(raw)
    }

    public static func generate() -> SharedKey {
        let key = SymmetricKey(size: .bits256)
        return SharedKey(unchecked: key.withUnsafeBytes { Data($0) })
    }

    private init(unchecked raw: Data) { self.raw = raw }

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    /// Base32 in dash-separated groups of four, easy to read aloud and to type.
    public var displayString: String {
        var chars: [Character] = []
        var acc: UInt32 = 0, bits = 0
        for byte in raw {
            acc = (acc << 8) | UInt32(byte); bits += 8
            while bits >= 5 {
                bits -= 5
                chars.append(Self.alphabet[Int((acc >> UInt32(bits)) & 31)])
            }
        }
        if bits > 0 { chars.append(Self.alphabet[Int((acc << UInt32(5 - bits)) & 31)]) }
        return stride(from: 0, to: chars.count, by: 4)
            .map { String(chars[$0..<min($0 + 4, chars.count)]) }
            .joined(separator: "-")
    }

    /// Accepts any case; dashes and whitespace are ignored.
    public init(displayString: String) throws {
        var bytes = Data()
        var acc: UInt32 = 0, bits = 0
        for ch in displayString.uppercased() where ch != "-" && !ch.isWhitespace {
            guard let value = Self.alphabet.firstIndex(of: ch) else { throw CryptoError.badKey }
            acc = ((acc << 5) | UInt32(value)) & 0xFFFF; bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((acc >> UInt32(bits)) & 0xFF))
            }
        }
        try self.init(raw: bytes)
    }
}

public enum Direction: Sendable { case clientToHost, hostToClient }

/// Per-session keys derived from the shared key and both sides' nonces.
public struct SessionKeys: Sendable {
    private let shared: SymmetricKey
    private let salt: Data

    public init(shared: SharedKey, clientNonce: Data, hostNonce: Data) {
        self.shared = SymmetricKey(data: shared.raw)
        self.salt = clientNonce + hostNonce
    }

    private func derive(_ info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: shared, salt: salt, info: Data(info.utf8), outputByteCount: 32)
    }

    private func proof(_ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: derive("remote-mac v1 proof")))
    }

    /// Proves the host knows the shared key.
    public func hostProof() -> Data { proof("host") }
    /// Proves the client knows the shared key.
    public func clientProof() -> Data { proof("client") }

    /// What a device signs to prove, for this session only, that it owns `publicKey`.
    public func deviceTranscript(publicKey: Data, name: String) -> Data {
        Data("remote-mac v2 device".utf8) + salt + publicKey + Data(name.utf8)
    }

    /// Four digits both screens show while a new device waits for approval, so the person at the
    /// Mac can tell they are approving the device in their hand.
    public func approvalCode(devicePublicKey: Data) -> String {
        let mac = Data(HMAC<SHA256>.authenticationCode(for: devicePublicKey, using: derive("remote-mac v2 approval")))
        let number = mac.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let digits = String(number % 10_000)
        return String(repeating: "0", count: 4 - digits.count) + digits
    }

    private func key(_ d: Direction, control: Bool) -> SymmetricKey {
        derive("remote-mac v1 " + (d == .clientToHost ? "c2h" : "h2c") + (control ? " ctl" : ""))
    }

    /// The control channel and the media channel use separate keys so their counters never collide.
    public func sealer(_ d: Direction, control: Bool = false) -> PacketSealer { PacketSealer(key: key(d, control: control)) }
    public func opener(_ d: Direction, control: Bool = false) -> PacketOpener { PacketOpener(key: key(d, control: control)) }
}

private func nonce(for counter: UInt64) -> ChaChaPoly.Nonce {
    var bytes = Data(count: 4)
    withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
    // 12 bytes is always a valid ChaChaPoly nonce.
    return try! ChaChaPoly.Nonce(data: bytes)
}

/// Seals packets as: u64 counter, ciphertext, 16-byte tag.
public struct PacketSealer: Sendable {
    private let key: SymmetricKey
    private var counter: UInt64 = 0

    init(key: SymmetricKey) { self.key = key }

    public mutating func seal(_ plaintext: Data) -> Data {
        counter += 1
        // Sealing with a fresh nonce and a valid key cannot fail.
        let box = try! ChaChaPoly.seal(plaintext, using: key, nonce: nonce(for: counter))
        var out = Data(capacity: plaintext.count + sealOverhead)
        withUnsafeBytes(of: counter.bigEndian) { out.append(contentsOf: $0) }
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }
}

/// Opens sealed packets and rejects replays with a 64-packet sliding window.
public struct PacketOpener: Sendable {
    private let key: SymmetricKey
    private var highest: UInt64 = 0
    /// Bit i set means counter `highest - i` was seen.
    private var window: UInt64 = 0

    init(key: SymmetricKey) { self.key = key }

    public mutating func open(_ sealed: Data) throws -> Data {
        guard sealed.count >= sealOverhead else { throw CryptoError.authentication }
        var r = ByteReader(sealed)
        guard let counter = try? r.u64(), counter > 0 else { throw CryptoError.authentication }
        if counter <= highest {
            let age = highest - counter
            guard age < 64, window & (1 << age) == 0 else { throw CryptoError.replay }
        }
        let body = r.rest()
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(nonce: nonce(for: counter), ciphertext: body.dropLast(16), tag: body.suffix(16))
            plaintext = try ChaChaPoly.open(box, using: key)
        } catch {
            throw CryptoError.authentication
        }
        // Only an authenticated packet may move the window.
        if counter > highest {
            let shift = counter - highest
            window = shift >= 64 ? 0 : window << shift
            window |= 1
            highest = counter
        } else {
            window |= 1 << (highest - counter)
        }
        return plaintext
    }
}
