import Foundation
import RemoteKit

/// The Macs a device has connected to, most recent first.
public struct SavedHosts: Equatable, Sendable {
    public private(set) var all: [PairingCode]

    public init(_ all: [PairingCode] = []) { self.all = all }

    /// Puts a Mac first. An entry with the same key, or the same name (its code was renewed), is replaced.
    public mutating func remember(_ code: PairingCode) {
        all.removeAll { $0.key == code.key || $0.name == code.name }
        all.insert(code, at: 0)
    }

    public mutating func forget(_ code: PairingCode) {
        all.removeAll { $0.key == code.key }
    }

    private struct Entry: Codable {
        var n: String
        var a: String?
        var k: Data
    }

    /// The whole list as one piece, keys included: it belongs in the keychain.
    public var data: Data {
        (try? JSONEncoder().encode(all.map { Entry(n: $0.name, a: $0.address, k: $0.key.raw) })) ?? Data()
    }

    /// Unreadable data gives an empty list; an entry with a bad key is left out.
    public init(data: Data) {
        let entries = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        all = entries.compactMap { entry in
            (try? SharedKey(raw: entry.k)).map { PairingCode(name: entry.n, address: entry.a, key: $0) }
        }
    }
}
