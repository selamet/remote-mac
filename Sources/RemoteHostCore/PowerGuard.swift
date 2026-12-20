import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac and its display awake while a client is connected.
public final class PowerGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var assertion: IOPMAssertionID = 0
    private var holding = false

    public init() {}

    public var isHolding: Bool { lock.lock(); defer { lock.unlock() }; return holding }

    public func hold() {
        lock.lock(); defer { lock.unlock() }
        guard !holding else { return }
        let status = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Remote Mac session" as CFString, &assertion)
        holding = status == kIOReturnSuccess
    }

    public func release() {
        lock.lock(); defer { lock.unlock() }
        guard holding else { return }
        IOPMAssertionRelease(assertion)
        holding = false
    }
}
