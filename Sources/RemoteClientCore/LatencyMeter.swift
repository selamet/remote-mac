import Foundation

/// Capture-to-display latency. The two machines' clocks are unrelated, so the offset between
/// them is estimated from ping round trips, trusting the fastest one seen.
public struct LatencyMeter: Sendable {
    private static let window = 600

    private var offset: Int64?          // host clock minus client clock, nanoseconds
    private var bestRoundTrip = UInt64.max
    private var samples: [Double] = []  // milliseconds, oldest first

    public init() {}

    public mutating func pong(clientSent: UInt64, hostTime: UInt64, clientReceived: UInt64) {
        guard clientReceived >= clientSent else { return }
        let roundTrip = clientReceived - clientSent
        guard roundTrip <= bestRoundTrip else { return }
        bestRoundTrip = roundTrip
        offset = Int64(clamping: hostTime) - Int64(clamping: clientSent + roundTrip / 2)
    }

    public mutating func displayed(captureTime: UInt64, clientNow: UInt64) {
        guard let offset else { return }
        let captureOnClient = Int64(clamping: captureTime) - offset
        let ns = max(Int64(clamping: clientNow) - captureOnClient, 0)
        samples.append(Double(ns) / 1_000_000)
        if samples.count > Self.window { samples.removeFirst(samples.count - Self.window) }
    }

    public var p50Ms: Double? { percentile(50) }
    public var p95Ms: Double? { percentile(95) }

    private func percentile(_ p: Int) -> Double? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        return sorted[max((sorted.count * p + 99) / 100 - 1, 0)]
    }
}
