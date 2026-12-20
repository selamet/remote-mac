import Testing
import RemoteKit
@testable import RemoteHostCore

@Test func fitKeepsAspectAndEvenDimensions() {
    #expect(StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 2880, height: 1800)) == .init(width: 2880, height: 1620))
    #expect(StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 1001, height: 2000)) == .init(width: 1000, height: 562))
}

@Test func fitNeverUpscalesAndHasFloor() {
    #expect(StreamGeometry.fit(display: .init(width: 1920, height: 1080), into: .init(width: 5000, height: 5000)) == .init(width: 1920, height: 1080))
    let tiny = StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 10, height: 10))
    #expect(tiny.width >= 320); #expect(tiny.height >= 200); #expect(tiny.width % 2 == 0); #expect(tiny.height % 2 == 0)
    #expect(StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 0, height: 0)).width >= 320)
}

@Test func rateControlModeSwitchesAt1920x1200() {
    #expect(EncoderSettings.make(size: .init(width: 1920, height: 1200), fps: 60).lowLatencyRateControl)
    #expect(!EncoderSettings.make(size: .init(width: 2880, height: 1800), fps: 60).lowLatencyRateControl)
}

@Test func bitRateIsClampedBetween4And40Megabits() {
    #expect(EncoderSettings.make(size: .init(width: 320, height: 200), fps: 30).averageBitRate == 4_000_000)
    #expect(EncoderSettings.make(size: .init(width: 1920, height: 1200), fps: 60).averageBitRate == 17_280_000)
    #expect(EncoderSettings.make(size: .init(width: 3840, height: 2160), fps: 60).averageBitRate == 40_000_000)
}
