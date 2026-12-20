import CoreGraphics
import RemoteKit

/// Maps what happens over the picture to what goes over the wire.
public enum InputCapture {
    /// Maps a location in view points (origin top left) to 0…65535 across the displayed picture,
    /// or nil when it falls in the letterbox bars.
    public static func normalized(_ location: CGPoint, viewSize: CGSize, pictureSize: PixelSize) -> (x: UInt16, y: UInt16)? {
        guard viewSize.width > 0, viewSize.height > 0, pictureSize.width > 0, pictureSize.height > 0 else { return nil }
        let scale = min(viewSize.width / CGFloat(pictureSize.width), viewSize.height / CGFloat(pictureSize.height))
        let width = CGFloat(pictureSize.width) * scale, height = CGFloat(pictureSize.height) * scale
        let fx = (location.x - (viewSize.width - width) / 2) / width
        let fy = (location.y - (viewSize.height - height) / 2) / height
        guard (0...1).contains(fx), (0...1).contains(fy) else { return nil }
        return (UInt16((fx * 65535).rounded()), UInt16((fy * 65535).rounded()))
    }

    /// Like `normalized`, but a point outside the picture maps to the nearest point on its edge.
    public static func clamped(_ location: CGPoint, viewSize: CGSize, pictureSize: PixelSize) -> (x: UInt16, y: UInt16)? {
        guard viewSize.width > 0, viewSize.height > 0, pictureSize.width > 0, pictureSize.height > 0 else { return nil }
        let scale = min(viewSize.width / CGFloat(pictureSize.width), viewSize.height / CGFloat(pictureSize.height))
        let width = CGFloat(pictureSize.width) * scale, height = CGFloat(pictureSize.height) * scale
        let fx = min(max((location.x - (viewSize.width - width) / 2) / width, 0), 1)
        let fy = min(max((location.y - (viewSize.height - height) / 2) / height, 0), 1)
        return (UInt16((fx * 65535).rounded()), UInt16((fy * 65535).rounded()))
    }
}

/// Remembers which keys and buttons this client has pressed on the other Mac.
public struct HeldInput {
    private var keys: [UInt16] = []
    private var buttons: [(index: UInt8, x: UInt16, y: UInt16)] = []

    public init() {}

    public mutating func note(_ message: ControlMessage) {
        switch message {
        case let .key(code, down, _):
            keys.removeAll { $0 == code }
            if down { keys.append(code) }
        case let .button(index, down, x, y, _):
            buttons.removeAll { $0.index == index }
            if down { buttons.append((index, x, y)) }
        default:
            break
        }
    }

    /// The messages that release everything still down, in the order it was pressed. Forgets it all.
    public mutating func releaseAll() -> [ControlMessage] {
        defer { keys.removeAll(); buttons.removeAll() }
        return keys.map { .key(code: $0, down: false, flags: 0) }
            + buttons.map { .button(index: $0.index, down: false, x: $0.x, y: $0.y, clicks: 1) }
    }
}
