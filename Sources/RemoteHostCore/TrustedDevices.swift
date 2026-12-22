import Foundation
import RemoteKit

/// A device that proved who it is with its signing key.
public struct DeviceInfo: Equatable, Sendable {
    public let publicKey: Data
    public let name: String

    public init(publicKey: Data, name: String) {
        self.publicKey = publicKey
        // The name comes from the other side; keep it short and on one line before showing it.
        let clean = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let trimmed = String(String.UnicodeScalarView(clean)).trimmingCharacters(in: .whitespaces)
        self.name = trimmed.isEmpty ? L("Unnamed device") : String(trimmed.prefix(40))
    }
}

/// A device the person at the Mac has approved.
public struct TrustedDevice: Codable, Equatable, Identifiable, Sendable {
    public let publicKey: Data
    public var name: String
    public let added: Date

    public var id: String { publicKey.map { String(format: "%02x", $0) }.joined() }

    public init(publicKey: Data, name: String, added: Date = Date()) {
        self.publicKey = publicKey
        self.name = name
        self.added = added
    }
}

/// The approved devices, kept in a small file. Only public keys are stored, so the file holds
/// nothing that would let someone else connect.
public final class TrustedDeviceStore: @unchecked Sendable {
    private let url: URL?
    private let lock = NSLock()
    private var devices: [TrustedDevice]

    /// Called after every change, on the caller's thread.
    public var onChange: (@Sendable () -> Void)?

    /// Pass nil to keep the list in memory only.
    public init(url: URL?) {
        self.url = url
        devices = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([TrustedDevice].self, from: $0) } ?? []
    }

    public var all: [TrustedDevice] { lock.lock(); defer { lock.unlock() }; return devices }

    public func contains(_ publicKey: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return devices.contains { $0.publicKey == publicKey }
    }

    /// Adds the device, or refreshes its name if it is already trusted.
    public func add(_ device: DeviceInfo) {
        change { devices in
            if let index = devices.firstIndex(where: { $0.publicKey == device.publicKey }) {
                devices[index].name = device.name
            } else {
                devices.append(TrustedDevice(publicKey: device.publicKey, name: device.name))
            }
        }
    }

    public func remove(_ publicKey: Data) { change { $0.removeAll { $0.publicKey == publicKey } } }

    public func removeAll() { change { $0.removeAll() } }

    private func change(_ body: (inout [TrustedDevice]) -> Void) {
        lock.lock()
        body(&devices)
        let snapshot = devices
        lock.unlock()
        if let url {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        }
        onChange?()
    }
}

public extension Array where Element == TrustedDevice {
    /// What the settings list shows: newest first, and only the newest one until it is expanded.
    func shown(expanded: Bool) -> [TrustedDevice] {
        let sorted = self.sorted { $0.added > $1.added }
        return expanded ? sorted : Array(sorted.prefix(1))
    }
}
