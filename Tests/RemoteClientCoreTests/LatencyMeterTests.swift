import Foundation
import Testing
import RemoteKit
@testable import RemoteClientCore

@Test func latencyUsesOffsetFromFastestRoundTrip() {
    var m = LatencyMeter()
    #expect(m.p50Ms == nil)
    m.displayed(captureTime: 1, clientNow: 2)
    #expect(m.p50Ms == nil)                       // no clock offset yet
    // Host clock runs 1 s ahead of the client. Slow round trip first (asymmetric, misleading), then a fast one.
    m.pong(clientSent: 0, hostTime: 1_090_000_000, clientReceived: 100_000_000)
    m.pong(clientSent: 200_000_000, hostTime: 1_201_000_000, clientReceived: 202_000_000)
    // Captured at host 1.300 s = client 0.300 s; displayed at client 0.320 s -> 20 ms.
    m.displayed(captureTime: 1_300_000_000, clientNow: 320_000_000)
    #expect(abs((m.p50Ms ?? 0) - 20) < 0.001)
}

@Test func latencyPercentilesOverWindow() {
    var m = LatencyMeter()
    m.pong(clientSent: 0, hostTime: 0, clientReceived: 0)
    for i in 1...100 { m.displayed(captureTime: 0, clientNow: UInt64(i) * 1_000_000) }
    #expect(m.p50Ms == 50); #expect(m.p95Ms == 95)
    for _ in 0..<600 { m.displayed(captureTime: 0, clientNow: 7_000_000) }
    #expect(m.p50Ms == 7); #expect(m.p95Ms == 7)       // only the last 600 count
}

@Test func latencyNeverGoesNegative() {
    var m = LatencyMeter()
    m.pong(clientSent: 0, hostTime: 0, clientReceived: 0)
    m.displayed(captureTime: 5_000_000, clientNow: 1_000_000)
    #expect(m.p50Ms == 0)
}
