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
        await h.send(.clipboard("sneak in"))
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
        await h.send(.text("şğı code"))
        #expect(h.sink.calls == [.text("şğı code")])
        await h.session.connectionClosed()
    }
}

final class FakeFocusProbe: FocusProbe, @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var asked = 0
    var onText: Bool { get { lock.lock(); defer { lock.unlock() }; return value } set { lock.lock(); value = newValue; lock.unlock() } }
    var timesAsked: Int { lock.lock(); defer { lock.unlock() }; return asked }
    func textFieldFocused() -> Bool { lock.lock(); defer { lock.unlock() }; asked += 1; return value }
}

@Suite struct TextFocusTests {
    private func click(_ h: SessionHarness) async {
        await h.send(.button(index: 0, down: true, x: 100, y: 100, clicks: 1))
        await h.send(.button(index: 0, down: false, x: 100, y: 100, clicks: 1))
    }

    @Test func aClickOnATextFieldIsReportedToTheClient() async {
        let probe = FakeFocusProbe(); probe.onText = true
        let h = SessionHarness(focusProbe: probe)
        await h.handshake()
        await click(h)
        #expect(await eventually { h.received() == [.textFocus(true)] })
        await h.session.connectionClosed()
    }

    @Test func aClickElsewhereIsReportedAsNoTextField() async {
        let probe = FakeFocusProbe()
        let h = SessionHarness(focusProbe: probe)
        await h.handshake()
        await click(h)
        #expect(await eventually { h.received() == [.textFocus(false)] })
        await h.session.connectionClosed()
    }

    @Test func aFieldThatTakesFocusLateIsStillReported() async {
        // Some apps move focus a moment after the click; the second look catches it.
        let probe = FakeFocusProbe()
        let h = SessionHarness(focusProbe: probe)
        await h.handshake()
        await click(h)
        #expect(await eventually { probe.timesAsked == 1 })
        probe.onText = true
        // Each read returns only what is new, so collect the two reports as they come.
        var seen: [ControlMessage] = []
        #expect(await eventually { seen += h.received(); return seen == [.textFocus(false), .textFocus(true)] })
        await h.session.connectionClosed()
    }

    @Test func nothingIsAskedOrSentWithoutAClick() async {
        let probe = FakeFocusProbe(); probe.onText = true
        let h = SessionHarness(focusProbe: probe)
        await h.handshake()
        await h.send(.key(code: 0, down: true, flags: 0))
        try? await Task.sleep(for: .milliseconds(150))
        #expect(probe.timesAsked == 0)
        #expect(h.received().isEmpty)
        await h.session.connectionClosed()
    }

    @Test func textFocusMessageRoundTrips() throws {
        #expect(try ControlMessage(decoding: ControlMessage.textFocus(true).encoded()) == .textFocus(true))
        #expect(try ControlMessage(decoding: ControlMessage.textFocus(false).encoded()) == .textFocus(false))
    }
}
