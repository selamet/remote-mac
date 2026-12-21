import CoreGraphics

/// Where a small handle sits along an edge, as a share of the room it has: 0 at the start, 1 at the end.
public enum HandlePosition {
    /// The position after a drag of `translation` points, with `room` points to move in.
    public static func dragged(from start: Double, by translation: CGFloat, room: CGFloat) -> Double {
        // A value that was stored wrong falls back to the end, where the handle starts out.
        let start = start.isNaN ? 1 : min(max(start, 0), 1)
        guard room > 0 else { return start }
        return min(max(start + Double(translation / room), 0), 1)
    }
}
