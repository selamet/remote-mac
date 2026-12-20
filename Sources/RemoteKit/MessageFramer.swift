import Foundation

/// Length-prefixed framing for the control stream: u32 big-endian length, then the payload.
public struct MessageFramer {
    public static let maxLength = 1 << 20

    private var buffer = Data()

    public init() {}

    public static func frame(_ payload: Data) -> Data {
        var w = ByteWriter()
        w.u32(UInt32(payload.count))
        w.bytes(payload)
        return w.data
    }

    /// Returns every complete payload now available. The declared length is checked as soon as
    /// its four bytes arrive, so an oversized claim is rejected before any body is buffered.
    public mutating func append(_ chunk: Data) throws -> [Data] {
        buffer.append(chunk)
        var out: [Data] = []
        while buffer.count >= 4 {
            var r = ByteReader(buffer.prefix(4))
            let length = Int(try r.u32())
            guard length <= Self.maxLength else {
                buffer.removeAll()
                throw WireError.invalid("length")
            }
            guard buffer.count >= 4 + length else { break }
            out.append(Data(buffer.dropFirst(4).prefix(length)))
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return out
    }
}
