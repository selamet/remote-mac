import CoreGraphics
import Foundation
import RemoteKit

public extension InputCapture {
    /// Where the picture sits inside the view when it is fitted without cropping.
    static func pictureRect(viewSize: CGSize, pictureSize: PixelSize) -> CGRect {
        guard viewSize.width > 0, viewSize.height > 0, pictureSize.width > 0, pictureSize.height > 0 else { return .zero }
        let scale = min(viewSize.width / CGFloat(pictureSize.width), viewSize.height / CGFloat(pictureSize.height))
        let width = CGFloat(pictureSize.width) * scale, height = CGFloat(pictureSize.height) * scale
        return CGRect(x: (viewSize.width - width) / 2, y: (viewSize.height - height) / 2, width: width, height: height)
    }
}

/// The Mac's pointer, steered like a trackpad: the finger moves it from where it is instead of
/// jumping to where the finger lands.
public struct TrackpadPointer: Sendable {
    /// Position as a share of the picture, 0…1.
    public private(set) var x = 0.5
    public private(set) var y = 0.5

    public init() {}

    public var normalized: (x: UInt16, y: UInt16) {
        (UInt16((x * 65535).rounded()), UInt16((y * 65535).rounded()))
    }

    /// Start from where a direct touch last put the pointer.
    public mutating func place(x: UInt16, y: UInt16) {
        self.x = Double(x) / 65535
        self.y = Double(y) / 65535
    }

    /// Moves by a finger delta in points. `pictureSize` is the picture's size on screen in points
    /// before zoom; zooming in makes the same finger movement finer.
    @discardableResult
    public mutating func move(dx: CGFloat, dy: CGFloat, pictureSize: CGSize, zoom: CGFloat) -> (x: UInt16, y: UInt16) {
        guard pictureSize.width > 0, pictureSize.height > 0, zoom > 0 else { return normalized }
        let gain = Self.gain(forDistance: hypot(dx, dy))
        x = min(max(x + Double(dx * gain / (pictureSize.width * zoom)), 0), 1)
        y = min(max(y + Double(dy * gain / (pictureSize.height * zoom)), 0), 1)
        return normalized
    }

    /// Slow movement is exact; a quick flick crosses the screen without lifting the finger twice.
    static func gain(forDistance distance: CGFloat) -> CGFloat {
        1 + min(max(distance - 2, 0) / 8, 2.5)
    }
}

/// Reads one finger on a trackpad surface: a quick touch is a click, a second one right after is
/// a double click, and a tap followed at once by a drag holds the button down while dragging.
public struct TrackpadGesture: Sendable {
    public enum Action: Equatable, Sendable {
        case move(dx: CGFloat, dy: CGFloat)
        case click(count: UInt8)
        case dragBegan
        case dragEnded
    }

    private let tapTime: TimeInterval
    private let tapGap: TimeInterval
    private let slop: CGFloat

    private var start = CGPoint.zero
    private var last = CGPoint.zero
    private var startTime: TimeInterval = 0
    private var moved = false
    private var dragging = false
    private var followsTap = false
    private var lastTap: (time: TimeInterval, count: UInt8)?

    public init(tapTime: TimeInterval = 0.25, tapGap: TimeInterval = 0.3, slop: CGFloat = 8) {
        self.tapTime = tapTime
        self.tapGap = tapGap
        self.slop = slop
    }

    public mutating func began(at point: CGPoint, time: TimeInterval) {
        start = point
        last = point
        startTime = time
        moved = false
        dragging = false
        if let tap = lastTap, time - tap.time <= tapGap {
            followsTap = true
        } else {
            followsTap = false
            lastTap = nil
        }
    }

    public mutating func moved(to point: CGPoint, time: TimeInterval) -> [Action] {
        if !moved {
            guard hypot(point.x - start.x, point.y - start.y) >= slop else { return [] }
            // Movement counts from here, so the pointer does not jump by the slack.
            moved = true
            last = point
            guard followsTap else { return [] }
            dragging = true
            return [.dragBegan]
        }
        let action = Action.move(dx: point.x - last.x, dy: point.y - last.y)
        last = point
        return [action]
    }

    public mutating func ended(time: TimeInterval) -> [Action] {
        if dragging {
            dragging = false
            lastTap = nil
            return [.dragEnded]
        }
        guard !moved, time - startTime <= tapTime else {
            lastTap = nil
            return []
        }
        let count = followsTap ? min((lastTap?.count ?? 0) + 1, 3) : 1
        lastTap = (time, count)
        return [.click(count: count)]
    }

    /// The touch was taken away (a second finger, a system gesture): nothing may stay pressed.
    public mutating func cancelled() -> [Action] {
        lastTap = nil
        moved = true
        guard dragging else { return [] }
        dragging = false
        return [.dragEnded]
    }
}

/// How far the picture is zoomed and shifted. The view is scaled about its centre, then moved by
/// `offset`; the offset is kept small enough that the picture's edge never comes into view.
public struct ZoomViewport: Equatable, Sendable {
    public static let maxScale: CGFloat = 4

    public private(set) var scale: CGFloat = 1
    public private(set) var offset = CGSize.zero

    public init() {}

/// How much of the view's bottom something else covers (the on-screen keyboard).
    public private(set) var cover: CGFloat = 0

    public mutating func setScale(_ newScale: CGFloat, viewSize: CGSize) {
        scale = min(max(newScale, 1), Self.maxScale)
        clamp(viewSize)
    }

    /// The picture may slide up by as much as is covered, so its bottom can be brought into view.
    public mutating func setCover(_ newCover: CGFloat, viewSize: CGSize) {
        cover = min(max(newCover, 0), viewSize.height)
        clamp(viewSize)
    }

    /// Whether the whole picture can be seen above what covers the view, without zoom.
    public func fits(pictureHeight: CGFloat, viewSize: CGSize) -> Bool {
        scale == 1 && cover > 0 && pictureHeight > 0 && pictureHeight <= viewSize.height - cover
    }

    /// Lifts a picture that fits just clear of the cover, and no further: the space above it
    /// belongs to the bars. False when it does not fit.
    @discardableResult
    public mutating func seatAboveCover(pictureHeight: CGFloat, viewSize: CGSize, gap: CGFloat = 8) -> Bool {
        guard fits(pictureHeight: pictureHeight, viewSize: viewSize) else { return false }
        let bottom = (viewSize.height + pictureHeight) / 2, top = (viewSize.height - pictureHeight) / 2
        let lift = max(0, bottom - (viewSize.height - cover - gap))
        offset = CGSize(width: 0, height: -min(lift, top))
        return true
    }

    /// Moves the picture by hand, as far as zoom and cover allow.
    public mutating func slide(dx: CGFloat = 0, dy: CGFloat, viewSize: CGSize) {
        offset.width += dx
        offset.height += dy
        clamp(viewSize)
    }

    /// Shifts the picture so `point` (in unzoomed view coordinates) is on screen, `margin` in from
    /// the edges of the part that is not covered.
    public mutating func keepVisible(_ point: CGPoint, viewSize: CGSize, margin: CGFloat = 60) {
        guard scale > 1 || cover > 0 else { return }
        let visibleHeight = viewSize.height - cover
        let inset = CGSize(width: min(margin, viewSize.width / 4), height: min(margin, visibleHeight / 4))
        let screenX = viewSize.width / 2 + scale * (point.x - viewSize.width / 2) + offset.width
        let screenY = viewSize.height / 2 + scale * (point.y - viewSize.height / 2) + offset.height
        if screenX < inset.width { offset.width += inset.width - screenX }
        if screenX > viewSize.width - inset.width { offset.width -= screenX - (viewSize.width - inset.width) }
        if screenY < inset.height { offset.height += inset.height - screenY }
        if screenY > visibleHeight - inset.height { offset.height -= screenY - (visibleHeight - inset.height) }
        clamp(viewSize)
    }

    private mutating func clamp(_ viewSize: CGSize) {
        let limitX = (scale - 1) * viewSize.width / 2, limitY = (scale - 1) * viewSize.height / 2
        offset.width = min(max(offset.width, -limitX), limitX)
        offset.height = min(max(offset.height, -limitY - cover), limitY)
    }
}

/// Three fingers swiped across the screen, turned into the Mac shortcut its own trackpad
/// gesture stands for. These are the Mac's default Mission Control shortcuts.
public enum TrackpadSwipe {
    public enum Direction: Sendable { case left, right, up, down }

    public static func messages(fingers: Int, direction: Direction) -> [ControlMessage] {
        guard fingers == 3 else { return [] }
        let key: SpecialKey
        switch direction {
        // The desktops move with the fingers: swiping left reveals the one on the right.
        case .left: key = .right
        case .right: key = .left
        case .up: key = .up
        case .down: key = .down
        }
        return KeyComposer().shortcut([.control], key)
    }
}

/// Four fingers closing in or moving apart, as on the Mac's trackpad. Feed it every finger's
/// position; it answers once per gesture.
public struct FingerPinch: Sendable {
    public enum Result: Equatable, Sendable { case pinchedIn, spread }

    private var startSpread: CGFloat?
    private var reported = false

    public init() {}

    public mutating func began(_ points: [CGPoint]) {
        startSpread = points.count >= 4 ? Self.spread(of: points) : nil
        reported = false
    }

    public mutating func moved(_ points: [CGPoint]) -> Result? {
        guard !reported, let startSpread, startSpread > 0, points.count >= 4 else { return nil }
        let ratio = Self.spread(of: points) / startSpread
        guard ratio < 0.7 || ratio > 1.4 else { return nil }
        reported = true
        return ratio < 1 ? .pinchedIn : .spread
    }

    /// Mean distance of the fingers from their centre: unchanged when the hand merely slides.
    private static func spread(of points: [CGPoint]) -> CGFloat {
        let count = CGFloat(points.count)
        let centre = CGPoint(x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
        return points.reduce(0) { $0 + hypot($1.x - centre.x, $1.y - centre.y) } / count
    }
}

/// A finger on the picture in direct-touch mode. The press is held back for a moment: if a
/// second finger follows, it was the start of a scroll or a swipe and nothing is clicked.
public struct DirectPress: Sendable {
    public enum Action: Equatable, Sendable {
        case down(CGPoint)
        case move(CGPoint)
        case up(CGPoint)
    }

    /// How long a still finger waits before it counts as a press.
    public static let wait: TimeInterval = 0.12
    static let slop: CGFloat = 8

    private enum State { case idle, pending(CGPoint, TimeInterval), down(CGPoint) }
    private var state = State.idle

    public init() {}

    public var isActive: Bool { if case .idle = state { return false } else { return true } }

    public mutating func began(at point: CGPoint, time: TimeInterval) -> [Action] {
        state = .pending(point, time)
        return []
    }

    public mutating func moved(to point: CGPoint, time: TimeInterval) -> [Action] {
        switch state {
        case .idle:
            return []
        case let .pending(start, began):
            guard hypot(point.x - start.x, point.y - start.y) > Self.slop || time - began >= Self.wait else { return [] }
            state = .down(point)
            return [.down(start), .move(point)]
        case .down:
            state = .down(point)
            return [.move(point)]
        }
    }

    /// Call a little after `began`: a finger that stayed put is now pressing.
    public mutating func held(time: TimeInterval) -> [Action] {
        guard case let .pending(start, began) = state, time - began >= Self.wait else { return [] }
        state = .down(start)
        return [.down(start)]
    }

    public mutating func ended(at point: CGPoint, time: TimeInterval) -> [Action] {
        defer { state = .idle }
        switch state {
        case .idle: return []
        case .pending: return [.down(point), .up(point)]
        case .down: return [.up(point)]
        }
    }

    /// Another finger or a gesture took over.
    public mutating func cancelled() -> [Action] {
        defer { state = .idle }
        if case let .down(point) = state { return [.up(point)] }
        return []
    }
}

/// Whether two fingers are scrolling or zooming. Decided once per gesture, so a scroll never
/// wobbles the zoom and a zoom never scrolls the page.
public struct TwoFingerIntent: Sendable {
    public enum Kind: Equatable, Sendable { case undecided, scroll, zoom }

    private let zoomAllowed: Bool
    public private(set) var kind = Kind.undecided

    public init(zoomAllowed: Bool = true) { self.zoomAllowed = zoomAllowed }

    /// `travelled`: how far the fingers' centre has moved; `scale`: their distance against the start.
    public mutating func update(travelled: CGFloat, scale: CGFloat) -> Kind {
        guard kind == .undecided else { return kind }
        if !zoomAllowed { kind = .scroll }
        else if abs(scale - 1) >= 0.15 { kind = .zoom }
        else if travelled >= 12 { kind = .scroll }
        return kind
    }

    public mutating func reset() { kind = .undecided }
}
