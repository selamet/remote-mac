import Foundation
import RemoteKit

/// A Mac this device has connected to, with what it learned about it along the way.
public struct SavedHost: Equatable, Sendable {
    public var code: PairingCode
    /// A name the person gave it, such as "Home".
    public var nickname: String?
    public var lastConnected: Date?
    /// The usual round trip of the last session that measured one.
    public var lastLatencyMs: Double?
    /// Whether the last session went through the relay.
    public var lastRelayed: Bool?

    public init(code: PairingCode, nickname: String? = nil, lastConnected: Date? = nil, lastLatencyMs: Double? = nil, lastRelayed: Bool? = nil) {
        self.code = code
        self.nickname = nickname
        self.lastConnected = lastConnected
        self.lastLatencyMs = lastLatencyMs
        self.lastRelayed = lastRelayed
    }

    /// What to call it on screen.
    public var title: String { nickname ?? Self.readable(code.name) }

    /// A Bonjour name as a person would say it: `Mac-mini.local` becomes `Mac mini`.
    public static func readable(_ name: String) -> String {
        var text = name
        if text.hasSuffix(".local") { text.removeLast(6) }
        text = text.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? name : text
    }
}

/// The Macs a device has connected to, most recent first.
public struct SavedHosts: Equatable, Sendable {
    public static let maxNicknameLength = 40

    public private(set) var all: [SavedHost]

    public init(_ all: [SavedHost] = []) { self.all = all }

    /// Puts a Mac first. An entry with the same key, or the same name (its code was renewed), is
    /// replaced, and what was known about it stays.
    public mutating func remember(_ code: PairingCode, at date: Date = Date()) {
        var host = all.first { $0.code.key == code.key || $0.code.name == code.name } ?? SavedHost(code: code)
        host.code = code
        host.lastConnected = date
        all.removeAll { $0.code.key == code.key || $0.code.name == code.name }
        all.insert(host, at: 0)
    }

    public mutating func forget(_ code: PairingCode) {
        all.removeAll { $0.code.key == code.key }
    }

    /// An empty name goes back to the Mac's own.
    public mutating func rename(_ code: PairingCode, to name: String?) {
        guard let index = all.firstIndex(where: { $0.code.key == code.key }) else { return }
        let trimmed = String((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNicknameLength))
        all[index].nickname = trimmed.isEmpty ? nil : trimmed
    }

    /// How the session that just ended went. A session too short to measure keeps the old figure.
    public mutating func noteSession(_ code: PairingCode, latencyMs: Double?, relayed: Bool) {
        guard let index = all.firstIndex(where: { $0.code.key == code.key }) else { return }
        if let latencyMs { all[index].lastLatencyMs = latencyMs }
        all[index].lastRelayed = relayed
    }

    private struct Entry: Codable {
        var n: String
        var a: String?
        var k: Data
        var nick: String?
        var t: Date?
        var l: Double?
        var r: Bool?
    }

    /// The whole list as one piece, keys included: it belongs in the keychain.
    public var data: Data {
        let entries = all.map {
            Entry(n: $0.code.name, a: $0.code.address, k: $0.code.key.raw, nick: $0.nickname, t: $0.lastConnected, l: $0.lastLatencyMs, r: $0.lastRelayed)
        }
        return (try? JSONEncoder().encode(entries)) ?? Data()
    }

    /// Unreadable data gives an empty list; an entry with a bad key is left out.
    public init(data: Data) {
        let entries = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        all = entries.compactMap { entry in
            (try? SharedKey(raw: entry.k)).map {
                SavedHost(code: PairingCode(name: entry.n, address: entry.a, key: $0), nickname: entry.nick,
                          lastConnected: entry.t, lastLatencyMs: entry.l, lastRelayed: entry.r)
            }
        }
    }
}
