import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Suite struct StreamQualityTests {
    private let display = PixelSize(width: 2560, height: 1440)
    private let asked = PixelSize(width: 1920, height: 1080)

    @Test func balancedIsWhatTheStreamAlwaysWas() {
        let plan = StreamProfile.plan(display: display, requested: asked, fps: 60, quality: .balanced)
        #expect(plan.size == StreamGeometry.fit(display: display, into: asked))
        #expect(plan.fps == 60)
        #expect(plan.settings == EncoderSettings.make(size: plan.size, fps: 60))
    }

    @Test func sharpHalvesTheFrameRateAndSpendsTheSameBitsOnFewerFrames() {
        let balanced = StreamProfile.plan(display: display, requested: asked, fps: 60, quality: .balanced)
        let sharp = StreamProfile.plan(display: display, requested: asked, fps: 60, quality: .sharp)
        #expect(sharp.size == balanced.size)
        #expect(sharp.fps == 30)
        #expect(sharp.settings.averageBitRate == balanced.settings.averageBitRate)
    }

    @Test func smoothKeepsTheFrameRateAndShrinksThePicture() {
        let smooth = StreamProfile.plan(display: display, requested: asked, fps: 60, quality: .smooth)
        #expect(smooth.size == PixelSize(width: 1440, height: 810))
        #expect(smooth.fps == 60)
    }

    @Test func saverUsesFarLessDataThanBalanced() {
        let balanced = StreamProfile.plan(display: display, requested: asked, fps: 60, quality: .balanced)
        let saver = StreamProfile.plan(display: display, requested: asked, fps: 60, quality: .saver)
        #expect(saver.fps == 30)
        #expect(saver.size.width < balanced.size.width)
        #expect(saver.settings.averageBitRate * 4 <= balanced.settings.averageBitRate)
    }

    @Test func aClientThatAsksForFewFramesIsNotGivenMore() {
        #expect(StreamProfile.plan(display: display, requested: asked, fps: 24, quality: .sharp).fps == 24)
    }

    @Test func sizesStayEven() {
        for quality in [StreamQuality.sharp, .balanced, .smooth, .saver] {
            let size = StreamProfile.plan(display: PixelSize(width: 1366, height: 768), requested: PixelSize(width: 1001, height: 777), fps: 60, quality: quality).size
            #expect(size.width % 2 == 0 && size.height % 2 == 0)
        }
    }

    @Test func qualityMessageRoundTrips() throws {
        for quality in [StreamQuality.sharp, .balanced, .smooth, .saver] {
            #expect(try ControlMessage(decoding: ControlMessage.quality(quality).encoded()) == .quality(quality))
        }
        #expect(throws: (any Error).self) { try ControlMessage(decoding: Data([0x13, 99])) }
    }

    @Test func changingQualityDuringASessionRebuildsTheStream() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        #expect(h.source.starts.map(\.1) == [60])
        _ = h.received()
        await h.send(.quality(.sharp))
        #expect(await eventually { h.source.reconfigures.count == 1 })
        #expect(h.source.reconfigures[0].0 == PixelSize(width: 1280, height: 720))
        #expect(h.source.reconfigures[0].1 == 30)
        #expect(await eventually { h.received() == [.streamInfo(width: 1280, height: 720, displayWidth: 1280, displayHeight: 720)] })
        await h.send(.quality(.smooth))
        #expect(await eventually { h.source.reconfigures.count == 2 })
        #expect(h.source.reconfigures[1].0 == PixelSize(width: 960, height: 540))
        #expect(h.source.reconfigures[1].1 == 60)
        await h.session.connectionClosed()
    }

    @Test func aQualityChosenBeforeTheStreamStartsAppliesFromTheFirstFrame() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.quality(.saver))
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        #expect(h.source.starts.count == 1)
        #expect(h.source.starts[0].1 == 30)
        #expect(h.source.starts[0].0.width < 1280)
        await h.session.connectionClosed()
    }
}
