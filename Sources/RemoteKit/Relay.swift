import CryptoKit
import Foundation

/// Where the relay lives. Both sides connect out to it when they are not on the same network.
public struct RelayRoute: Equatable, Sendable {
    public static let standard = RelayRoute(host: "relay.remotemac.selamet.dev", tcpPort: 47810, udpPort: 47811)

    public let host: String
    public let tcpPort: UInt16
    public let udpPort: UInt16

    public init(host: String, tcpPort: UInt16, udpPort: UInt16) {
        self.host = host
        self.tcpPort = tcpPort
        self.udpPort = udpPort
    }
}

/// `probe` only asks whether a Mac is waiting; the relay answers and hangs up.
public enum RelayRole: UInt8, Sendable { case host = 1, client = 2, probe = 3 }

/// The few bytes spoken to the relay itself. Everything after them is the ordinary session,
/// sealed end to end, which the relay passes on without being able to read it.
public enum RelayWire {
    /// What the Mac waits under and the client asks for. Derived from the pairing key, so only
    /// someone holding the key can find the Mac, and the relay never sees the key.
    public static func id(for key: SharedKey) -> Data {
        let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key.raw), salt: Data(),
                                             info: Data("remote-mac relay id v1".utf8), outputByteCount: 16)
        return derived.withUnsafeBytes { Data($0) }
    }

    public static func preamble(role: RelayRole, id: Data) -> Data {
        Data("RMR1".utf8) + [role.rawValue] + id
    }

    /// Sent as a datagram, and repeated, so the relay knows where this end's packets come from.
    public static func registration(role: RelayRole, token: Data) -> Data {
        Data("RMRU".utf8) + token + [role.rawValue]
    }
}

/// Reads the relay's answer on a new connection: pings while a Mac waits, then either the
/// session token or the news that the Mac is not there.
public struct RelayGreeting: Sendable {
    public enum Event: Equatable, Sendable {
        /// Joined to the other side. `rest` is whatever arrived after the token: session bytes.
        case paired(token: Data, rest: Data)
        case offline
        case invalid
    }

    private var buffer = Data()
    private var started = false
    private var finished = false

    public init() {}

    /// Nil while more bytes are needed.
    public mutating func append(_ data: Data) -> Event? {
        guard !finished else { return .invalid }
        buffer.append(data)
        if !started {
            while let first = buffer.first, first == 0 { buffer.removeFirst() }
            guard let first = buffer.first else { return nil }
            switch first {
            case 1: started = true; buffer.removeFirst()
            case 2: finished = true; return .offline
            default: finished = true; return .invalid
            }
        }
        guard buffer.count >= 8 else { return nil }
        finished = true
        return .paired(token: Data(buffer.prefix(8)), rest: Data(buffer.dropFirst(8)))
    }
}
