import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// The plain text on a machine's clipboard.
public protocol TextPasteboard: AnyObject, Sendable {
    /// Goes up every time the clipboard changes.
    var changeCount: Int { get }
    /// The text on the clipboard, or nil when there is none that may be shared.
    func text() -> String?
    func setText(_ text: String)
}

/// Keeps two clipboards in step during a session: a new local copy is offered once, and text that
/// arrives from the other side is written without being offered back.
public final class ClipboardSync: @unchecked Sendable {
    public static let maxBytes = 256 * 1024

    private let board: TextPasteboard
    private let lock = NSLock()
    private var seen: Int

    /// Whatever is on the clipboard now stays here: only copies made from now on are shared.
    public init(board: TextPasteboard) {
        self.board = board
        seen = board.changeCount
    }

    /// The text to send if the clipboard changed since the last look, otherwise nil.
    public func poll() -> String? {
        lock.lock(); defer { lock.unlock() }
        let count = board.changeCount
        guard count != seen else { return nil }
        seen = count
        guard let text = board.text(), !text.isEmpty, text.utf8.count <= Self.maxBytes else { return nil }
        return text
    }

    public func receive(_ text: String) {
        guard !text.isEmpty, text.utf8.count <= Self.maxBytes else { return }
        lock.lock(); defer { lock.unlock() }
        board.setText(text)
        seen = board.changeCount
    }
}

#if canImport(AppKit)
/// The Mac's general pasteboard.
public final class SystemPasteboard: TextPasteboard, @unchecked Sendable {
    /// Password managers mark what they copy with this type; it never leaves the machine.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    public init() {}

    public var changeCount: Int { NSPasteboard.general.changeCount }

    public func text() -> String? {
        let board = NSPasteboard.general
        if board.types?.contains(Self.concealed) == true { return nil }
        return board.string(forType: .string)
    }

    public func setText(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}
#endif
