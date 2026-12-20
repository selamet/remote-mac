import Foundation

/// High-rate input sent over the unreliable media channel; a lost event is superseded by the next one.
public enum InputEvent: Equatable, Sendable {
    /// Normalized 0…65535 across the streamed picture.
    case pointer(x: UInt16, y: UInt16)
    /// Pixel deltas with the `NSEvent` phase and momentum phase raw values (low 8 bits).
    case scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8)

    public func encoded() -> Data {
        var w = ByteWriter()
        switch self {
        case let .pointer(x, y):
            w.u8(0x01); w.u16(x); w.u16(y)
        case let .scroll(dx, dy, phase, momentum):
            w.u8(0x02); w.u16(UInt16(bitPattern: dx)); w.u16(UInt16(bitPattern: dy)); w.u8(phase); w.u8(momentum)
        }
        return w.data
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        switch try r.u8() {
        case 0x01: self = .pointer(x: try r.u16(), y: try r.u16())
        case 0x02:
            self = .scroll(dx: Int16(bitPattern: try r.u16()), dy: Int16(bitPattern: try r.u16()),
                           phase: try r.u8(), momentum: try r.u8())
        default: throw WireError.invalid("type")
        }
    }
}
