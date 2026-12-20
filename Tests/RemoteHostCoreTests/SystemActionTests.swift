import CoreGraphics
import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Suite struct SystemActionTests {
    @Test func messageRoundTrips() throws {
        for action in [SystemAction.apps, .showDesktop, .notificationCenter] {
            #expect(try ControlMessage(decoding: ControlMessage.systemAction(action).encoded()) == .systemAction(action))
        }
        #expect(throws: (any Error).self) { try ControlMessage(decoding: Data([0x24, 99])) }
    }

    @Test func appsOpensTheAppsView() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.systemAction(.apps))
        #expect(h.sink.calls == [.apps])
        await h.session.connectionClosed()
    }

    @Test func showDesktopPressesItsKey() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.systemAction(.showDesktop))
        #expect(h.sink.calls == [.key(103, true, 0), .key(103, false, 0)])
        await h.session.connectionClosed()
    }

    @Test func notificationCentreIsOpenedFromTheClockAndThePointerPutBack() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.button(index: 0, down: true, x: 0, y: 0, clicks: 1))
        await h.send(.button(index: 0, down: false, x: 0, y: 0, clicks: 1))
        await h.send(.systemAction(.notificationCenter))
        let clock = CGPoint(x: 1280 - 36, y: 12)
        #expect(h.sink.calls.suffix(3) == [.button(0, true, clock, 1), .button(0, false, clock, 1), .pointer(CGPoint(x: 0, y: 0))])
        await h.session.connectionClosed()
    }

    @Test func aDeviceThatIsNotLetInCannotTriggerAnything() async {
        let h = SessionHarness(trusted: [], answer: { try? await Task.sleep(for: .seconds(5)); return false })
        await h.handshake()
        await h.send(.systemAction(.apps))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(h.sink.calls.isEmpty)
        await h.session.connectionClosed()
    }
}
