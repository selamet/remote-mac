import Foundation

/// Notices when a long, heavy job on the Mac has finished, from processor load alone: busy for a
/// good while, then quiet for a few samples in a row.
public struct WorkWatcher: Sendable {
    private let busyAbove: UInt8
    private let idleBelow: UInt8
    private let minimumSeconds: Double
    private let settleSamples: Int

    /// Seconds since the job began, counting pauses inside it.
    private var busyFor: Double = 0
    private var working = false
    private var quiet = 0
    private var quietFor: Double = 0

    public init(busyAbove: UInt8 = 50, idleBelow: UInt8 = 25, minimumSeconds: Double = 45, settleSamples: Int = 3) {
        self.busyAbove = busyAbove
        self.idleBelow = idleBelow
        self.minimumSeconds = minimumSeconds
        self.settleSamples = max(settleSamples, 1)
    }

    /// Feed one load reading and the seconds since the previous one. Returns how long the job
    /// took, once, when it has just finished.
    public mutating func sample(cpu: UInt8, after seconds: Double) -> Int? {
        if cpu >= busyAbove {
            // A pause that did not last is part of the job.
            busyFor += seconds + (working ? quietFor : 0)
            working = true
            quiet = 0
            quietFor = 0
            return nil
        }
        guard working else { return nil }
        guard cpu < idleBelow else {
            // Neither busy nor idle: the job may still be running; keep waiting.
            quiet = 0
            quietFor += seconds
            return nil
        }
        quiet += 1
        quietFor += seconds
        guard quiet >= settleSamples else { return nil }
        let lasted = busyFor
        working = false
        busyFor = 0
        quiet = 0
        quietFor = 0
        return lasted >= minimumSeconds ? Int(lasted.rounded()) : nil
    }
}
