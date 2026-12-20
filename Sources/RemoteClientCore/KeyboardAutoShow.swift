import Foundation

/// Decides when a touch client's keyboard opens and closes by itself, from what the Mac reports
/// after each tap. A keyboard the person opened by hand is never closed for them.
public struct KeyboardAutoShow: Sendable {
    public enum Action: Equatable, Sendable { case show, hide }

    public var enabled = true
    private var openedByItself = false

    public init() {}

    /// The Mac looked at what has focus after a tap. Returns what to do with the keyboard, if anything.
    public mutating func focusReported(text: Bool, keyboardUp: Bool) -> Action? {
        guard enabled else { return nil }
        if text {
            guard !keyboardUp else { return nil }
            openedByItself = true
            return .show
        }
        guard keyboardUp, openedByItself else { return nil }
        openedByItself = false
        return .hide
    }

    /// The person opened the keyboard themselves; it is theirs to close.
    public mutating func userOpened() { openedByItself = false }

    /// The keyboard went away, whoever closed it.
    public mutating func keyboardClosed() { openedByItself = false }
}
