import AppKit
import RemoteKit

/// Turns local AppKit events into what goes over the wire.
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

    /// Where an event of this type at `location` lands on the remote screen, or nil when it
    /// should not be sent. A press or a plain move outside the picture is dropped; a drag or a
    /// release is kept at the edge, because losing a release would leave the button held.
    public static func point(for type: NSEvent.EventType, location: CGPoint, viewSize: CGSize, pictureSize: PixelSize) -> (x: UInt16, y: UInt16)? {
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            return (0, 0)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return clamped(location, viewSize: viewSize, pictureSize: pictureSize)
        default:
            return normalized(location, viewSize: viewSize, pictureSize: pictureSize)
        }
    }

    /// Keys and mouse buttons. Nil for every other event.
    public static func controlMessage(for event: NSEvent, at n: (x: UInt16, y: UInt16)) -> ControlMessage? {
        switch event.type {
        case .keyDown, .keyUp:
            return .key(code: event.keyCode, down: event.type == .keyDown, flags: flags(event))
        case .flagsChanged:
            guard let flag = modifier(forKeyCode: event.keyCode) else { return nil }
            return .key(code: event.keyCode, down: event.modifierFlags.contains(flag), flags: flags(event))
        case .leftMouseDown, .leftMouseUp:
            return .button(index: 0, down: event.type == .leftMouseDown, x: n.x, y: n.y, clicks: clicks(event))
        case .rightMouseDown, .rightMouseUp:
            return .button(index: 1, down: event.type == .rightMouseDown, x: n.x, y: n.y, clicks: clicks(event))
        case .otherMouseDown, .otherMouseUp:
            return .button(index: UInt8(clamping: max(event.buttonNumber, 2)), down: event.type == .otherMouseDown,
                           x: n.x, y: n.y, clicks: clicks(event))
        default:
            return nil
        }
    }

    /// Pointer moves and scrolling. Nil for every other event.
    public static func inputEvent(for event: NSEvent, at n: (x: UInt16, y: UInt16)) -> InputEvent? {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return .pointer(x: n.x, y: n.y)
        case .scrollWheel:
            // A wheel mouse reports lines; ten pixels a line feels like the local machine.
            let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            return .scroll(dx: Int16(clamping: Int((event.scrollingDeltaX * unit).rounded())),
                           dy: Int16(clamping: Int((event.scrollingDeltaY * unit).rounded())),
                           phase: UInt8(truncatingIfNeeded: event.phase.rawValue),
                           momentum: UInt8(truncatingIfNeeded: event.momentumPhase.rawValue))
        default:
            return nil
        }
    }

    private static func flags(_ event: NSEvent) -> UInt32 {
        UInt32(truncatingIfNeeded: event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
    }

    private static func clicks(_ event: NSEvent) -> UInt8 { UInt8(clamping: max(event.clickCount, 1)) }

    private static func modifier(forKeyCode code: UInt16) -> NSEvent.ModifierFlags? {
        switch code {
        case 56, 60: return .shift
        case 59, 62: return .control
        case 58, 61: return .option
        case 55, 54: return .command
        case 57: return .capsLock
        case 63: return .function
        default: return nil
        }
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
