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

    /// The site that serves the shareable form of the link.
    public static let webHost = "remotemac.selamet.dev"

    private var queryItems: [URLQueryItem] {
        [URLQueryItem(name: "n", value: name)]
            + (address.map { [URLQueryItem(name: "a", value: $0)] } ?? [])
            + [URLQueryItem(name: "k", value: key.displayString)]
    }

    /// The form a QR code carries and the apps register: `remotemac://pair?n=…&k=…`.
    public var string: String {
        var components = URLComponents()
        components.scheme = "remotemac"
        components.host = "pair"
        components.queryItems = queryItems
        return components.string ?? ""
    }

    /// The same code as a link; opening it on a device with Remote Mac connects to this Mac.
    public var url: URL? { URL(string: string) }

    /// The form to share in messages: `https://remotemac.selamet.dev/pair#n=…&k=…`. Chat apps make it a link,
    /// it opens the app where it is installed and a page that explains the rest where it is not. Everything is
    /// after the `#`, which browsers never send to a server, so the key does not leave the devices.
    public var webString: String {
        var fragment = URLComponents()
        fragment.queryItems = queryItems
        return "https://\(Self.webHost)/pair#" + (fragment.percentEncodedQuery ?? "")
    }

    public var webURL: URL? { URL(string: webString) }

    public init?(url: URL) { self.init(string: url.absoluteString) }

    /// Either form, on its own.
    public init?(string: String) {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let items: [URLQueryItem]?
        if components.scheme == "remotemac", components.host == "pair" {
            items = components.queryItems
        } else if components.scheme == "https", components.host?.lowercased() == Self.webHost,
                  components.path == "/pair" || components.path == "/pair/", let fragment = components.percentEncodedFragment {
            var inner = URLComponents()
            inner.percentEncodedQuery = fragment
            items = inner.queryItems
        } else {
            return nil
        }
        func value(_ name: String) -> String? {
            items?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let name = value("n"), let keyText = value("k"), let key = try? SharedKey(displayString: keyText) else { return nil }
        self.init(name: name, address: value("a"), key: key)
    }

    /// The first link of either form anywhere in pasted text, such as a whole message.
    public init?(findingIn text: String) {
        for word in text.split(whereSeparator: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" }) {
            let candidate = String(word).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]'"))
            if let code = PairingCode(string: candidate) {
                self = code
                return
            }
        }
        return nil
    }

    /// Hosts to try, most likely first: the address is quickest, the name survives an address change.
    public var hosts: [String] { (address.map { [$0] } ?? []) + [name] }
}
