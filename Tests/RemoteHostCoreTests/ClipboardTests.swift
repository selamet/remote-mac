import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

final class TestPasteboard: TextPasteboard, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var value: String?
    var changeCount: Int { lock.lock(); defer { lock.unlock() }; return count }
    func text() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    func setText(_ text: String) { lock.lock(); value = text; count += 1; lock.unlock() }
}

@Suite struct ClipboardTests {
    @Test func textCopiedOnTheMacReachesTheClient() async {
        let board = TestPasteboard()
        let h = SessionHarness(pasteboard: board)
        await h.handshake()
        board.setText("mac'ten")
        #expect(await eventually { h.received().contains(.clipboard("mac'ten")) })
        await h.session.connectionClosed()
    }

    @Test func textFromTheClientLandsOnTheMacAndIsNotSentBack() async {
        let board = TestPasteboard()
        let h = SessionHarness(pasteboard: board)
        await h.handshake()
        await h.send(.clipboard("telefondan"))
        #expect(board.text() == "telefondan")
        try? await Task.sleep(for: .milliseconds(120))
        #expect(h.received().isEmpty)
        await h.session.connectionClosed()
    }

    @Test func nothingIsSharedBeforeTheDeviceIsLetIn() async {
        let board = TestPasteboard()
        let h = SessionHarness(pasteboard: board, trusted: [], answer: { try? await Task.sleep(for: .seconds(5)); return false })
        await h.handshake()
        board.setText("gizli")
        await h.send(.clipboard("içeri sız"))
        try? await Task.sleep(for: .milliseconds(120))
        #expect(h.received() == [.approvalPending])
        #expect(board.text() == "gizli")
        await h.session.connectionClosed()
    }

    @Test func sharingStopsWhenTheSessionEnds() async {
        let board = TestPasteboard()
        let h = SessionHarness(pasteboard: board)
        await h.handshake()
        await h.session.connectionClosed()
        let before = h.channel.controls.count
        board.setText("sonradan")
        try? await Task.sleep(for: .milliseconds(120))
        #expect(h.channel.controls.count == before)
    }
}

@Suite struct TypedTextTests {
    @Test func typedTextReachesTheMacAsText() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.text("şğı kod"))
        #expect(h.sink.calls == [.text("şğı kod")])
        await h.session.connectionClosed()
    }
}
