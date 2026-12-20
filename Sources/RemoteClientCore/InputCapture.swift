#if canImport(AppKit)
import AppKit
import RemoteKit

/// Turns local AppKit events into what goes over the wire.
public extension InputCapture {
    /// Where an event of this type at `location` lands on the remote screen, or nil when it
    /// should not be sent. A press or a plain move outside the picture is dropped; a drag or a
    /// release is kept at the edge, because losing a release would leave the button held.
    static func point(for type: NSEvent.EventType, location: CGPoint, viewSize: CGSize, pictureSize: PixelSize) -> (x: UInt16, y: UInt16)? {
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
    static func controlMessage(for event: NSEvent, at n: (x: UInt16, y: UInt16)) -> ControlMessage? {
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
    static func inputEvent(for event: NSEvent, at n: (x: UInt16, y: UInt16)) -> InputEvent? {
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
#endif
