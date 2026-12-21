import Foundation

/// Devices let in for one session. Nothing is written down: a pass is gone when its session is
/// over, when nobody used it in time, or when the app quits.
public final class GuestPasses: @unchecked Sendable {
    private enum Stage {
        case unused(since: Date)
        case inSession
        /// The session dropped; the device may come back for a moment, as a lost connection would.
        case ended(at: Date)
    }

    private let unusedLifetime: TimeInterval
    private let reconnectGrace: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var passes: [Data: Stage] = [:]

    public init(unusedLifetime: TimeInterval = 180, reconnectGrace: TimeInterval = 60,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.unusedLifetime = unusedLifetime
        self.reconnectGrace = reconnectGrace
        self.now = now
    }

    public func grant(_ key: Data) {
        lock.withLock { passes[key] = .unused(since: now()) }
    }

    /// Whether the device may connect without being asked about.
    public func allows(_ key: Data) -> Bool {
        lock.withLock {
            switch passes[key] {
            case nil: return false
            case .inSession: return true
            case .unused(let since): if now().timeIntervalSince(since) <= unusedLifetime { return true }
            case .ended(let at): if now().timeIntervalSince(at) <= reconnectGrace { return true }
            }
            passes[key] = nil
            return false
        }
    }

    /// Whether the device is connected on a pass right now.
    public func isGuest(_ key: Data) -> Bool {
        lock.withLock { if case .inSession = passes[key] { return true } else { return false } }
    }

    public func sessionBegan(_ key: Data) {
        lock.withLock { if passes[key] != nil { passes[key] = .inSession } }
    }

    /// The Mac serves one device at a time, so the session that ended is the one in progress.
    public func sessionEnded() {
        lock.withLock {
            let ended = now()
            for (key, stage) in passes {
                if case .inSession = stage { passes[key] = .ended(at: ended) }
            }
        }
    }

    public func revoke(_ key: Data) { lock.withLock { passes[key] = nil } }
    public func revokeAll() { lock.withLock { passes.removeAll() } }
}
