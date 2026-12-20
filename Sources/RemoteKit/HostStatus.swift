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

/// What the stream favours. The client picks; the Mac turns it into size, frame rate and bitrate.
public enum StreamQuality: UInt8, CaseIterable, Sendable {
    /// Crisp text: full size, half the frames, twice the bits in each.
    case sharp = 0
    case balanced = 1
    /// Fluid motion: every frame, a smaller picture.
    case smooth = 2
    /// For slow or metered connections: small, few frames, little data.
    case saver = 3
}

/// One of the Mac's displays, as the client lists it.
public struct DisplayInfo: Equatable, Sendable {
    public let id: UInt32
    public let name: String
    /// Size in pixels.
    public let width: UInt16
    public let height: UInt16
    public let isMain: Bool

    public init(id: UInt32, name: String, width: UInt16, height: UInt16, isMain: Bool) {
        self.id = id
        self.name = String(name.prefix(60))
        self.width = width
        self.height = height
        self.isMain = isMain
    }
}

/// Things the Mac's trackpad gestures do that no key press can ask for.
public enum SystemAction: UInt8, CaseIterable, Sendable {
    /// The Apps view (Launchpad on older systems).
    case apps = 1
    case showDesktop = 2
    case notificationCenter = 3
}

/// An app open on the Mac, as the client's app strip shows it.
public struct AppInfo: Equatable, Sendable, Identifiable {
    /// Icons larger than this are left out: the wire's length field is 16 bits.
    public static let maxIconBytes = 60_000

    public let pid: UInt32
    public let name: String
    /// A small PNG, or empty when there is none.
    public let icon: Data
    public let isActive: Bool

    public var id: UInt32 { pid }

    public init(pid: UInt32, name: String, icon: Data, isActive: Bool) {
        self.pid = pid
        self.name = String(name.prefix(60))
        self.icon = icon.count <= Self.maxIconBytes ? icon : Data()
        self.isActive = isActive
    }
}
