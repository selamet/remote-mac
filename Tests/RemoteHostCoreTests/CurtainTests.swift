import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Suite struct CurtainTests {
    @Test func curtainMessageRoundTrips() throws {
        #expect(try ControlMessage(decoding: ControlMessage.curtain(enabled: true).encoded()) == .curtain(enabled: true))
        #expect(try ControlMessage(decoding: ControlMessage.curtain(enabled: false).encoded()) == .curtain(enabled: false))
    }

    @Test func theClientDrawsAndLiftsTheCurtain() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.curtain(enabled: true))
        #expect(h.source.curtains == [true])
        await h.send(.curtain(enabled: false))
        #expect(h.source.curtains == [true, false])
        await h.session.connectionClosed()
        // Already lifted: nothing more to do.
        #expect(h.source.curtains == [true, false])
    }

    @Test func theCurtainLiftsWhenTheSessionEndsHoweverItEnds() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.curtain(enabled: true))
        await h.session.connectionClosed()
        #expect(h.source.curtains == [true, false])
    }

    @Test func theCurtainLiftsWhenTheClientGoesQuiet() async {
        let h = SessionHarness(idleTimeout: .milliseconds(150))
        await h.handshake()
        await h.send(.curtain(enabled: true))
        #expect(await eventually { h.source.curtains == [true, false] })
    }

    @Test func aDeviceThatIsNotLetInCannotBlackOutTheMac() async {
        let h = SessionHarness(trusted: [], answer: { try? await Task.sleep(for: .seconds(5)); return false })
        await h.handshake()
        await h.send(.curtain(enabled: true))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(h.source.curtains.isEmpty)
        await h.session.connectionClosed()
    }
}
