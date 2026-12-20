import CoreGraphics
import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Suite struct DisplaySelectionTests {
    private let main = HostDisplay(info: DisplayInfo(id: 1, name: "Studio Display", width: 1280, height: 720, isMain: true),
                                   bounds: CGRect(x: 0, y: 0, width: 1280, height: 720))
    private let side = HostDisplay(info: DisplayInfo(id: 2, name: "Yan ekran", width: 1920, height: 1080, isMain: false),
                                   bounds: CGRect(x: 1280, y: 0, width: 1920, height: 1080))

    private func harness() -> SessionHarness {
        let h = SessionHarness()
        h.source.screens = [main, side]
        return h
    }

    @Test func displayListRoundTrips() throws {
        let message = ControlMessage.displays([main.info, side.info], selected: 2)
        #expect(try ControlMessage(decoding: message.encoded()) == message)
        #expect(try ControlMessage(decoding: ControlMessage.selectDisplay(7).encoded()) == .selectDisplay(7))
    }

    @Test func aLongDisplayNameIsCutNotRefused() throws {
        let long = DisplayInfo(id: 1, name: String(repeating: "ş", count: 200), width: 10, height: 10, isMain: true)
        #expect(long.name.count == 60)
    }

    @Test func theClientLearnsWhichDisplaysTheMacHas() async {
        let h = harness()
        await h.handshake()
        var seen: [ControlMessage] = []
        #expect(await eventually { seen += h.received(); return seen.contains(.displays([self.main.info, self.side.info], selected: 1)) })
        await h.session.connectionClosed()
    }

    @Test func choosingAnotherDisplayRestartsTheStreamThere() async {
        let h = harness()
        await h.handshake()
        await h.send(.configure(width: 1920, height: 1080, fps: 60))
        #expect(h.source.starts.map(\.0) == [PixelSize(width: 1280, height: 720)])
        _ = h.received()
        await h.send(.selectDisplay(2))
        #expect(await eventually { h.source.starts.count == 2 })
        #expect(h.source.stops == 1)
        #expect(h.source.starts[1].0 == PixelSize(width: 1920, height: 1080))
        var seen: [ControlMessage] = []
        #expect(await eventually {
            seen += h.received()
            return seen.contains(.displays([self.main.info, self.side.info], selected: 2))
                && seen.contains(.streamInfo(width: 1920, height: 1080, displayWidth: 1920, displayHeight: 1080))
        })
        // Clicks land on the chosen display, not the main one.
        await h.send(.button(index: 0, down: true, x: 0, y: 0, clicks: 1))
        #expect(h.sink.calls.last == .button(0, true, CGPoint(x: 1280, y: 0), 1))
        await h.session.connectionClosed()
    }

    @Test func aDisplayTheMacDoesNotHaveIsIgnored() async {
        let h = harness()
        await h.handshake()
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        await h.send(.selectDisplay(9))
        try? await Task.sleep(for: .milliseconds(150))
        #expect(h.source.starts.count == 1)
        #expect(h.source.stops == 0)
        await h.session.connectionClosed()
    }

    @Test func buttonsHeldOnTheOldDisplayAreReleasedBeforeTheSwitch() async {
        let h = harness()
        await h.handshake()
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        await h.send(.button(index: 0, down: true, x: 0, y: 0, clicks: 1))
        await h.send(.selectDisplay(2))
        #expect(await eventually { h.source.starts.count == 2 })
        #expect(h.sink.calls.contains(.button(0, false, CGPoint(x: 0, y: 0), 1)))
        await h.session.connectionClosed()
    }
}
