import Darwin
import Foundation
import RemoteKit

/// Reads how busy this Mac is.
public protocol HostStatusSource: Sendable {
    func sample() -> HostStatus
}

/// The processor's tick counters, summed over all cores.
public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64, system: UInt64, idle: UInt64, nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }

    /// The share of ticks between two readings that were not idle, 0…100.
    public static func percent(from old: CPUTicks, to new: CPUTicks) -> UInt8 {
        guard new.user >= old.user, new.system >= old.system, new.idle >= old.idle, new.nice >= old.nice else { return 0 }
        let busy = (new.user - old.user) + (new.system - old.system) + (new.nice - old.nice)
        let total = busy + (new.idle - old.idle)
        guard total > 0 else { return 0 }
        return UInt8(min((Double(busy) / Double(total) * 100).rounded(), 100))
    }
}

/// The real thing: processor load since the previous reading, memory in use, and thermal state.
public final class SystemStatusSource: HostStatusSource, @unchecked Sendable {
    private let lock = NSLock()
    private var previous: CPUTicks?

    public init() { previous = Self.ticks() }

    public func sample() -> HostStatus {
        let now = Self.ticks()
        lock.lock()
        let cpu = previous.flatMap { old in now.map { CPUTicks.percent(from: old, to: $0) } } ?? 0
        if let now { previous = now }
        lock.unlock()
        return HostStatus(cpu: cpu, memory: Self.memoryPercent(), thermal: Self.thermal())
    }

    private static func ticks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
    }

    /// Active, wired and compressed pages against physical memory: roughly what Activity Monitor calls used.
    private static func memoryPercent() -> UInt8 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS, total > 0 else { return 0 }
        let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        let used = pages * UInt64(vm_kernel_page_size)
        return UInt8(min((Double(used) / Double(total) * 100).rounded(), 100))
    }

    private static func thermal() -> UInt8 {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        @unknown default: return 0
        }
    }
}
