import Foundation

/// One finished or running session, as the history shows it.
public struct ConnectionRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let deviceName: String
    public let deviceKey: Data
    public let started: Date
    /// Nil while the session runs, and for a session the app did not see end.
    public var ended: Date?

    public var duration: TimeInterval? { ended.map { max($0.timeIntervalSince(started), 0) } }

    public static func lengthText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        if total < 60 { return "\(total) sn" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) dk" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) sa" : "\(minutes / 60) sa \(rest) dk"
    }
}

/// Who connected and for how long, newest first, kept in a small file.
public final class ConnectionLogStore: @unchecked Sendable {
    private let url: URL?
    private let limit: Int
    private let lock = NSLock()
    private var records: [ConnectionRecord]

    /// Called after every change, on the caller's thread.
    public var onChange: (@Sendable () -> Void)?

    public init(url: URL?, limit: Int = 50) {
        self.url = url
        self.limit = max(limit, 1)
        if let url, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([ConnectionRecord].self, from: data) {
            records = Array(saved.prefix(self.limit))
        } else {
            records = []
        }
    }

    public var all: [ConnectionRecord] { lock.withLock { records } }

    @discardableResult
    public func begin(device: DeviceInfo, at date: Date = Date()) -> UUID {
        let record = ConnectionRecord(id: UUID(), deviceName: device.name, deviceKey: device.publicKey, started: date, ended: nil)
        change { $0.insert(record, at: 0); if $0.count > limit { $0.removeLast($0.count - limit) } }
        return record.id
    }

    public func end(_ id: UUID, at date: Date = Date()) {
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }), list[index].ended == nil else { return }
            list[index].ended = date
        }
    }

    public func clear() { change { $0.removeAll() } }

    private func change(_ body: (inout [ConnectionRecord]) -> Void) {
        lock.lock()
        let before = records
        body(&records)
        let after = records
        lock.unlock()
        guard after != before else { return }
        if let url, let data = try? JSONEncoder().encode(after) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        onChange?()
    }
}
