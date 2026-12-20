import Foundation

/// How busy the Mac is, as the client shows it during a session.
public struct HostStatus: Equatable, Sendable {
    /// Processor load across all cores, 0…100.
    public let cpu: UInt8
    /// Memory in use, 0…100.
    public let memory: UInt8
    /// 0 nominal, 1 fair, 2 serious, 3 critical.
    public let thermal: UInt8

    public init(cpu: UInt8, memory: UInt8, thermal: UInt8) {
        self.cpu = min(cpu, 100)
        self.memory = min(memory, 100)
        self.thermal = min(thermal, 3)
    }
}
