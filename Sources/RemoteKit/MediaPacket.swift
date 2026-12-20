import Foundation

public enum MediaKind: UInt8, Sendable { case video = 1, input = 2, audio = 3 }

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

/// One Opus packet of the Mac's sound. Header: number u32, captureTime u64.
public struct AudioPacket: Equatable, Sendable {
    public var number: UInt32
    public var captureTime: UInt64
    public var payload: Data

    public init(number: UInt32, captureTime: UInt64, payload: Data) {
        self.number = number; self.captureTime = captureTime; self.payload = payload
    }

    public func encoded() -> Data {
        var w = ByteWriter()
        w.u32(number); w.u64(captureTime); w.bytes(payload)
        return w.data
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        number = try r.u32(); captureTime = try r.u64()
        payload = r.rest()
    }
}
