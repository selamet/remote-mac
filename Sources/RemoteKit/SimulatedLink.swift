import Foundation

/// An in-memory link that drops and reorders packets; deterministic for a given seed. Used by tests.
public struct SimulatedLink {
    private let lossPercent: Int
    private let reorderWindow: Int
    private var state: UInt64
    private var held: [Data] = []

    public init(lossPercent: Int, reorderWindow: Int, seed: UInt64) {
        self.lossPercent = lossPercent
        self.reorderWindow = max(0, reorderWindow)
        self.state = seed
    }

    /// SplitMix64.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func send(_ packet: Data) {
        if lossPercent > 0, Int(next() % 100) < lossPercent { return }
        held.append(packet)
    }

    /// Releases packets, keeping up to `reorderWindow` back so later ones can overtake them.
    public mutating func drain() -> [Data] {
        var out: [Data] = []
        while held.count > reorderWindow {
            let pick = reorderWindow == 0 ? 0 : Int(next() % UInt64(reorderWindow + 1))
            out.append(held.remove(at: pick))
        }
        return out
    }

    /// Releases everything still held, in order.
    public mutating func flush() -> [Data] {
        defer { held.removeAll() }
        return held
    }
}
