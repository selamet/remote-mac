import Foundation

public enum MediaKind: UInt8, Sendable { case video = 1, input = 2 }

/// The plaintext inside every sealed datagram: one kind byte, then the body.
public enum MediaPacket {
    public static func wrap(_ kind: MediaKind, _ body: Data) -> Data {
        var d = Data(capacity: body.count + 1)
        d.append(kind.rawValue)
        d.append(body)
        return d
    }

    public static func unwrap(_ data: Data) throws -> (MediaKind, Data) {
        guard let first = data.first else { throw WireError.truncated }
        guard let kind = MediaKind(rawValue: first) else { throw WireError.invalid("kind") }
        return (kind, Data(data.dropFirst()))
    }
}
