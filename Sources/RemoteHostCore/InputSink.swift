import AppKit
import CoreGraphics
import Foundation

/// Where remote input ends up. Points are global display coordinates.
public protocol InputSink: AnyObject {
    func key(code: UInt16, down: Bool, flags: UInt32)
    func button(index: UInt8, down: Bool, at point: CGPoint, clicks: UInt8)
    func pointer(to point: CGPoint)
    func scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8)
    /// Types the text as it is, independent of the keyboard layout.
    func text(_ string: String)
    /// Opens the Mac's Apps view.
    func openApps()
}

public extension InputSink {
    func text(_ string: String) {}
    func openApps() {}
}

public enum PointerMapper {
    /// Maps 0…65535 across the picture to a point inside `displayBounds`.
    public static func point(x: UInt16, y: UInt16, displayBounds: CGRect) -> CGPoint {
        let fx = CGFloat(x) / 65535, fy = CGFloat(y) / 65535
        return CGPoint(x: (displayBounds.minX + fx * max(displayBounds.width - 1, 0)).rounded(),
                       y: (displayBounds.minY + fy * max(displayBounds.height - 1, 0)).rounded())
    }
}

/// Remembers which keys and buttons are down so they can be released if the client vanishes.
public struct PressedKeyTracker {
    private var keys: Set<UInt16> = []
    private var buttons: Set<UInt8> = []

    public init() {}

    public mutating func key(code: UInt16, down: Bool) {
        if down { keys.insert(code) } else { keys.remove(code) }
    }

    public mutating func button(index: UInt8, down: Bool) {
        if down { buttons.insert(index) } else { buttons.remove(index) }
    }

    /// Returns what was held, sorted ascending, and forgets it.
    public mutating func releaseAll() -> (keys: [UInt16], buttons: [UInt8]) {
        defer { keys.removeAll(); buttons.removeAll() }
        return (keys.sorted(), buttons.sorted())
    }
}

/// Wraps another sink and tracks what is held down.
public final class TrackingInputSink: InputSink, @unchecked Sendable {
    private let inner: InputSink
    private let lock = NSLock()
    private var tracker = PressedKeyTracker()

    public init(wrapping inner: InputSink) { self.inner = inner }

    public func openApps() { inner.openApps() }

    public func key(code: UInt16, down: Bool, flags: UInt32) {
        lock.lock(); tracker.key(code: code, down: down); lock.unlock()
        inner.key(code: code, down: down, flags: flags)
    }

    public func button(index: UInt8, down: Bool, at point: CGPoint, clicks: UInt8) {
        lock.lock(); tracker.button(index: index, down: down); lock.unlock()
        inner.button(index: index, down: down, at: point, clicks: clicks)
    }

    public func pointer(to point: CGPoint) { inner.pointer(to: point) }

    public func text(_ string: String) { inner.text(string) }

    public func scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8) {
        inner.scroll(dx: dx, dy: dy, phase: phase, momentum: momentum)
    }

    /// Sends a release for every key and button still held. Safe to call more than once.
    public func releaseAll(at point: CGPoint) {
        lock.lock(); let held = tracker.releaseAll(); lock.unlock()
        for code in held.keys { inner.key(code: code, down: false, flags: 0) }
        for index in held.buttons { inner.button(index: index, down: false, at: point, clicks: 1) }
    }
}

/// A real keyboard marks some keys with extra flags, and the system's own shortcuts (switching
/// desktops, Mission Control) only match events that carry them.
public enum KeyFlags {
    private static let secondaryFn: UInt32 = 0x800000
    private static let numericPad: UInt32 = 0x200000
    private static let arrows: Set<UInt16> = [123, 124, 125, 126]
    /// Home, page up, forward delete, end, page down, and F1…F12.
    private static let functionArea: Set<UInt16> = [115, 116, 117, 119, 121, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    public static func complete(code: UInt16, flags: UInt32) -> UInt32 {
        if arrows.contains(code) { return flags | secondaryFn | numericPad }
        if functionArea.contains(code) { return flags | secondaryFn }
        return flags
    }
}

/// Posts events into the HID event stream. Needs the Accessibility permission.
public final class CGEventInputSink: InputSink, @unchecked Sendable {
    private let source = CGEventSource(stateID: .hidSystemState)
    private let lock = NSLock()
    private var heldButtons: Set<UInt8> = []

    public init() {}

    public func openApps() {
        let paths = ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
        guard let path = paths.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    public func key(code: UInt16, down: Bool, flags: UInt32) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { return }
        event.flags = CGEventFlags(rawValue: UInt64(KeyFlags.complete(code: code, flags: flags)))
        event.post(tap: .cghidEventTap)
    }

    public func button(index: UInt8, down: Bool, at point: CGPoint, clicks: UInt8) {
        lock.lock()
        if down { heldButtons.insert(index) } else { heldButtons.remove(index) }
        lock.unlock()
        let type: CGEventType
        let button: CGMouseButton
        switch index {
        case 0: type = down ? .leftMouseDown : .leftMouseUp; button = .left
        case 1: type = down ? .rightMouseDown : .rightMouseUp; button = .right
        default: type = down ? .otherMouseDown : .otherMouseUp; button = .center
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(max(clicks, 1)))
        if index > 1 { event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(index)) }
        event.post(tap: .cghidEventTap)
    }

    public func pointer(to point: CGPoint) {
        lock.lock(); let held = heldButtons; lock.unlock()
        let type: CGEventType
        let button: CGMouseButton
        if held.contains(0) { type = .leftMouseDragged; button = .left }
        else if held.contains(1) { type = .rightMouseDragged; button = .right }
        else if !held.isEmpty { type = .otherMouseDragged; button = .center }
        else { type = .mouseMoved; button = .left }
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)?
            .post(tap: .cghidEventTap)
    }

    public func text(_ string: String) {
        // One event carries only a short run of characters, so longer text goes in pieces.
        let units = Array(string.utf16)
        var start = 0
        while start < units.count {
            var end = min(start + 16, units.count)
            // Never split a surrogate pair across two events.
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            let piece = Array(units[start..<end])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: piece)
                event.post(tap: .cghidEventTap)
            }
            start = end
        }
    }

    public func scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8) {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Self.scrollPhase(fromEventPhase: phase))
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Self.momentumPhase(fromEventPhase: momentum))
        event.post(tap: .cghidEventTap)
    }

    /// `NSEvent.Phase` raw value (as sent by the client) to `CGScrollPhase`.
    static func scrollPhase(fromEventPhase raw: UInt8) -> Int64 {
        switch raw {
        case 1: return 1      // began
        case 4: return 2      // changed
        case 8: return 4      // ended
        case 16: return 8     // cancelled
        case 32: return 128   // may begin
        default: return 0
        }
    }

    /// `NSEvent.Phase` raw value of the momentum phase to `CGMomentumScrollPhase`.
    static func momentumPhase(fromEventPhase raw: UInt8) -> Int64 {
        switch raw {
        case 1: return 1      // begin
        case 4: return 2      // continue
        case 8: return 3      // end
        default: return 0
        }
    }
}
