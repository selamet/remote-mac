import Foundation
import Testing
@testable import RemoteKit

final class FakePasteboard: TextPasteboard, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var value: String?

    init(_ initial: String? = nil) { value = initial }

    var changeCount: Int { lock.lock(); defer { lock.unlock() }; return count }
    func text() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    func setText(_ text: String) { lock.lock(); value = text; count += 1; lock.unlock() }
    /// The person copies something on this machine. Nil stands for content that is not shareable text.
    func copy(_ text: String?) { lock.lock(); value = text; count += 1; lock.unlock() }
}

@Suite struct ClipboardSyncTests {
    @Test func whatWasCopiedBeforeTheSessionIsNotSent() {
        let sync = ClipboardSync(board: FakePasteboard("old secret"))
        #expect(sync.poll() == nil)
    }

    @Test func aNewCopyIsSentOnce() {
        let board = FakePasteboard()
        let sync = ClipboardSync(board: board)
        board.copy("merhaba")
        #expect(sync.poll() == "merhaba")
        #expect(sync.poll() == nil)
    }

    @Test func receivedTextLandsOnTheBoardAndIsNotEchoedBack() {
        let board = FakePasteboard()
        let sync = ClipboardSync(board: board)
        sync.receive("from the other side")
        #expect(board.text() == "from the other side")
        #expect(sync.poll() == nil)
    }

    @Test func contentThatIsNotShareableTextIsSkipped() {
        let board = FakePasteboard()
        let sync = ClipboardSync(board: board)
        board.copy(nil)
        #expect(sync.poll() == nil)
        board.copy("")
        #expect(sync.poll() == nil)
    }

    @Test func textOverTheLimitIsNotSentOrAccepted() {
        let board = FakePasteboard()
        let sync = ClipboardSync(board: board)
        let huge = String(repeating: "a", count: ClipboardSync.maxBytes + 1)
        board.copy(huge)
        #expect(sync.poll() == nil)
        sync.receive(huge)
        #expect(board.text() == huge) // still the local copy; nothing was written
        #expect(board.changeCount == 1)
    }

    @Test func clipboardMessageRoundTrips() throws {
        let message = ControlMessage.clipboard("şğı çöü — 😀 code")
        #expect(try ControlMessage(decoding: message.encoded()) == message)
    }
}
