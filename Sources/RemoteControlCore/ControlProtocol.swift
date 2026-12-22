import Foundation

/// What the `remote-mac` command can ask the running app to do. One JSON object per line.
public enum ControlCommand: String, Codable, Sendable, CaseIterable {
    /// Reply with the current state.
    case status
    /// Turn sharing on.
    case start
    /// Turn sharing off; nothing listens on the network afterwards.
    case stop
    /// Reply now, and again every time the state changes, until the connection closes.
    case watch
    /// Let a waiting device in and remember it. `argument` picks one by id; without it, the oldest.
    case allow
    /// Turn a waiting device away. `argument` as for `allow`.
    case deny
    /// Forget a trusted device, by id or name, so it has to be approved again.
    case forget
    /// End the current session; the device may connect again.
    case disconnect
    /// Make a new pairing key: every device has to scan again and be approved again.
    case newKey = "new-key"
    /// Ask macOS for the permissions still missing: its prompts and the matching System Settings panes open on
    /// this Mac's screen, where someone at the Mac can turn them on.
    case permissions
}

public struct ControlRequest: Codable, Equatable, Sendable {
    public var command: ControlCommand
    public var argument: String?

    public init(_ command: ControlCommand, argument: String? = nil) {
        self.command = command
        self.argument = argument
    }
}

/// Every answer carries the state after the request, so the command never needs a second round trip.
public struct ControlReply: Codable, Equatable, Sendable {
    public var ok: Bool
    /// Why the request did not do anything, in words to show as they are.
    public var error: String?
    public var status: HostSnapshot

    public init(ok: Bool = true, error: String? = nil, status: HostSnapshot) {
        self.ok = ok
        self.error = error
        self.status = status
    }
}

/// The sharing side of the app as the command shows it.
public struct HostSnapshot: Codable, Equatable, Sendable {
    public struct Session: Codable, Equatable, Sendable {
        public var device: String
        public var since: Date
        public init(device: String, since: Date) { self.device = device; self.since = since }
    }

    /// A device knocking that nobody has answered yet. Both screens show `code`.
    public struct Pending: Codable, Equatable, Sendable {
        public var id: String
        public var device: String
        public var code: String
        public init(id: String, device: String, code: String) { self.id = id; self.device = device; self.code = code }
    }

    public struct Trusted: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var added: Date
        public init(id: String, name: String, added: Date) { self.id = id; self.name = name; self.added = added }
    }

    /// The app's version, so a command from another release can say so.
    public var version: String
    public var sharing: Bool
    public var screenRecording: Bool
    public var accessibility: Bool
    /// Whether the session server is up. Sharing waits for both permissions before it listens.
    public var listening: Bool
    public var problem: String?
    /// This Mac's network name and address, as the pairing code carries them.
    public var name: String?
    public var address: String?
    /// The pairing link to share: `https://remotemac.selamet.dev/pair#…`.
    public var link: String?
    /// What the QR code encodes: `remotemac://pair?…`, which every version of the apps reads.
    public var qr: String?
    public var session: Session?
    public var pending: [Pending]
    public var trusted: [Trusted]
    /// A newer version on the site, when the app has seen one.
    public var update: String?

    public init(version: String, sharing: Bool, screenRecording: Bool, accessibility: Bool, listening: Bool,
                problem: String? = nil, name: String? = nil, address: String? = nil, link: String? = nil, qr: String? = nil,
                session: Session? = nil, pending: [Pending] = [], trusted: [Trusted] = [], update: String? = nil) {
        self.update = update
        self.version = version
        self.sharing = sharing
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.listening = listening
        self.problem = problem
        self.name = name
        self.address = address
        self.link = link
        self.qr = qr
        self.session = session
        self.pending = pending
        self.trusted = trusted
    }

    /// Both permissions macOS asks for are in place.
    public var permitted: Bool { screenRecording && accessibility }
}

/// Lines on the socket: compact JSON, dates as ISO 8601, one object per line.
public enum ControlCodec {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value) + Data([0x0A])
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: line)
    }

    /// For `--json`: the same object, laid out for people.
    public static func pretty<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

/// Where the app listens: a socket only this user can open.
public enum ControlSocket {
    public static var defaultPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("RemoteMac/control.sock").path
    }
}
