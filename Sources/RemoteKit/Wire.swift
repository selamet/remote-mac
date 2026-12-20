import Foundation

public enum WireError: Error, Equatable {
    case truncated
    case invalid(String)
}

/// Appends big-endian integers and byte runs to a buffer.
public struct ByteWriter {
    public private(set) var data = Data()

    public init() {}

    public mutating func u8(_ v: UInt8) { data.append(v) }
    public mutating func u16(_ v: UInt16) { integer(v) }
    public mutating func u32(_ v: UInt32) { integer(v) }
    public mutating func u64(_ v: UInt64) { integer(v) }

    public mutating func bytes(_ d: Data) { data.append(d) }

    /// Writes a u16 length followed by the bytes. Callers keep payloads under 64 KiB.
    public mutating func lengthPrefixed(_ d: Data) {
        precondition(d.count <= Int(UInt16.max), "lengthPrefixed payload too large")
        u16(UInt16(d.count))
        data.append(d)
    }

    private mutating func integer<T: FixedWidthInteger>(_ v: T) {
        withUnsafeBytes(of: v.bigEndian) { data.append(contentsOf: $0) }
    }
}

/// Reads big-endian integers and byte runs, throwing `WireError.truncated` past the end.
public struct ByteReader {
    private let data: Data
    private var offset: Int

    public init(_ data: Data) {
        self.data = data
        self.offset = data.startIndex
    }

    public var remaining: Int { data.endIndex - offset }

    public mutating func u8() throws -> UInt8 { try integer() }
    public mutating func u16() throws -> UInt16 { try integer() }
    public mutating func u32() throws -> UInt32 { try integer() }
    public mutating func u64() throws -> UInt64 { try integer() }

    public mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, count <= remaining else { throw WireError.truncated }
        defer { offset += count }
        return Data(data[offset..<(offset + count)])
    }

    public mutating func lengthPrefixed() throws -> Data {
        try bytes(Int(try u16()))
    }

    public mutating func rest() -> Data {
        defer { offset = data.endIndex }
        return Data(data[offset...])
    }

    private mutating func integer<T: FixedWidthInteger>() throws -> T {
        let size = MemoryLayout<T>.size
        guard size <= remaining else { throw WireError.truncated }
        var value: T = 0
        for byte in data[offset..<(offset + size)] { value = (value << 8) | T(byte) }
        offset += size
        return value
    }
}
