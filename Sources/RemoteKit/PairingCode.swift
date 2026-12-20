import Foundation

/// Everything another device needs to reach this Mac, as one line of text for a QR code.
public struct PairingCode: Equatable, Sendable {
    /// The Mac's Bonjour name, such as `mini.local`.
    public var name: String
    /// Its address on the local network when the code was made; may be stale later.
    public var address: String?
    public var key: SharedKey

    public init(name: String, address: String?, key: SharedKey) {
        self.name = name
        self.address = address
        self.key = key
    }

    public var string: String {
        var components = URLComponents()
        components.scheme = "remotemac"
        components.host = "pair"
        components.queryItems = [URLQueryItem(name: "n", value: name)]
            + (address.map { [URLQueryItem(name: "a", value: $0)] } ?? [])
            + [URLQueryItem(name: "k", value: key.displayString)]
        return components.string ?? ""
    }

    /// The same code as a link; opening it on a device with Remote Mac connects to this Mac.
    public var url: URL? { URL(string: string) }

    public init?(string: String) {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == "remotemac", components.host == "pair" else { return nil }
        func value(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let name = value("n"), let keyText = value("k"), let key = try? SharedKey(displayString: keyText) else { return nil }
        self.init(name: name, address: value("a"), key: key)
    }

    /// Hosts to try, most likely first: the address is quickest, the name survives an address change.
    public var hosts: [String] { (address.map { [$0] } ?? []) + [name] }
}
