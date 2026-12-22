import CryptoKit
import Foundation

/// What a device signed in to an account is.
public enum DeviceKind: String, Codable, Sendable {
    /// A Mac that can be controlled.
    case macHost = "mac-host"
    case mac, iphone, ipad
}

/// A device on the account, as the service lists it.
public struct AccountDevice: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var kind: DeviceKind
    /// The public half of the device's signing key.
    public var key: Data
    /// Where a Mac waits at the relay; nil for devices that only connect.
    public var relayID: Data?
    public var seen: Date
    /// Whether this is the device asking.
    public var current: Bool

    public init(id: String, name: String, kind: DeviceKind, key: Data, relayID: Data?, seen: Date, current: Bool) {
        self.id = id
        self.name = name
        self.kind = kind
        self.key = key
        self.relayID = relayID
        self.seen = seen
        self.current = current
    }
}

public struct AccountProfile: Equatable, Sendable {
    public var email: String
    public var devices: [AccountDevice]

    public init(email: String, devices: [AccountDevice]) {
        self.email = email
        self.devices = devices
    }

    /// The Macs on the account that can be controlled.
    public var hosts: [AccountDevice] { devices.filter { $0.kind == .macHost } }
}

/// What a device keeps after signing in.
public struct AccountCredential: Equatable, Sendable {
    public var token: String
    public var email: String
    public var deviceID: String

    public init(token: String, email: String, deviceID: String) {
        self.token = token
        self.email = email
        self.deviceID = deviceID
    }

    private struct Stored: Codable {
        var token: String
        var email: String
        var deviceID: String
    }

    /// For the keychain.
    public var data: Data {
        (try? JSONEncoder().encode(Stored(token: token, email: email, deviceID: deviceID))) ?? Data()
    }

    public init(data: Data) throws {
        let stored = try JSONDecoder().decode(Stored.self, from: data)
        self.init(token: stored.token, email: stored.email, deviceID: stored.deviceID)
    }
}

/// A device asking, through the account service, to connect to this Mac.
public struct ConnectionRequest: Equatable, Identifiable, Sendable {
    public var id: String
    /// The address of the person asking, as the service knows it.
    public var email: String
    public var deviceName: String
    /// The public half of the asking device's signing key.
    public var deviceKey: Data
    /// The one-time key the answer is sealed to, and the device's signature over it.
    public var key: Data
    public var signature: Data
    /// True when the device is on the same account as this Mac.
    public var own: Bool

    public init(id: String, email: String, deviceName: String, deviceKey: Data, key: Data, signature: Data, own: Bool) {
        self.id = id
        self.email = email
        self.deviceName = deviceName
        self.deviceKey = deviceKey
        self.key = key
        self.signature = signature
        self.own = own
    }
}

/// Who a request to connect is for.
public enum RequestTarget: Equatable, Sendable {
    /// Another person, by the address of their account.
    case email(String)
    /// One of the Macs on the asker's own account, by its id.
    case device(String)
}

public enum RequestState: Equatable, Sendable {
    case pending
    case accepted(sealed: Data, deviceName: String)
    case denied
    /// Nobody answered in time; also what a request to an address nobody uses ends as.
    case expired
}

public enum AccountError: Error, Equatable, Sendable {
    case badEmail
    case wrongCode
    /// A code was mailed a moment ago; another can be asked for after this many seconds.
    case tooSoon(seconds: Int)
    case tooMany
    case tooManyDevices
    /// The token no longer belongs to a device; the account was left or deleted elsewhere.
    case signedOut
    case notFound
    /// Another Mac of the same person answered the request first.
    case answered
    /// The service did not accept what Sign in with Apple returned.
    case appleRefused
    /// The service could not mail the code.
    case mailFailed
    case unreachable
    case server
}

/// Talks to the account service. An account is optional: nothing here is needed to pair with a code.
public struct AccountClient: Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public static let standard = URL(string: "https://api.remotemac.selamet.dev")!

    private let base: URL
    private let send: Send

    public init(base: URL = AccountClient.standard, send: @escaping Send = { try await URLSession.shared.data(for: $0) }) {
        self.base = base
        self.send = send
    }

    /// Mails a sign-in code to the address, written in `language` when one is given.
    public func start(email: String, language: String? = nil) async throws {
        var body: [String: Any] = ["email": email]
        if let language { body["language"] = language }
        _ = try await call("POST", "/v1/auth/start", body: body)
    }

    public func verify(email: String, code: String, deviceName: String, kind: DeviceKind, key: Data) async throws -> AccountCredential {
        let device: [String: Any] = ["name": deviceName, "kind": kind.rawValue, "key": key.base64EncodedString()]
        let answer = try await call("POST", "/v1/auth/verify", body: ["email": email, "code": code, "device": device])
        guard let token = answer["token"] as? String, let email = answer["email"] as? String,
              let deviceID = answer["device_id"] as? String else { throw AccountError.server }
        return AccountCredential(token: token, email: email, deviceID: deviceID)
    }

    /// Trades the identity token Sign in with Apple gave the app for a credential.
    public func appleSignIn(identityToken: String, deviceName: String, kind: DeviceKind, key: Data) async throws -> AccountCredential {
        let device: [String: Any] = ["name": deviceName, "kind": kind.rawValue, "key": key.base64EncodedString()]
        let answer = try await call("POST", "/v1/auth/apple", body: ["identity_token": identityToken, "device": device])
        guard let token = answer["token"] as? String, let email = answer["email"] as? String,
              let deviceID = answer["device_id"] as? String else { throw AccountError.server }
        return AccountCredential(token: token, email: email, deviceID: deviceID)
    }

    /// What an Apple sign-in request carries as its nonce: the digest of this device's key, so the
    /// token Apple returns signs in this device and no other.
    public static func appleNonce(for key: Data) -> String {
        SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
    }

    public func profile(token: String) async throws -> AccountProfile {
        let answer = try await call("GET", "/v1/me", token: token)
        guard let email = answer["email"] as? String, let devices = answer["devices"] as? [[String: Any]] else {
            throw AccountError.server
        }
        return AccountProfile(email: email, devices: devices.compactMap(Self.device))
    }

    /// Changes this device's name, or where it waits at the relay; nil leaves a value as it is.
    public func updateDevice(token: String, name: String?, relayID: Data?, kind: DeviceKind? = nil) async throws {
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        if let relayID { body["relay_id"] = relayID.base64EncodedString() }
        if let kind { body["kind"] = kind.rawValue }
        _ = try await call("PUT", "/v1/device", token: token, body: body)
    }

    /// Takes this device off the account.
    public func signOut(token: String) async throws {
        _ = try await call("POST", "/v1/auth/signout", token: token)
    }

    public func removeDevice(token: String, id: String) async throws {
        _ = try await call("DELETE", "/v1/devices/\(Self.escaped(id))", token: token)
    }

    /// Deletes the account and everything the service keeps about it.
    public func deleteAccount(token: String) async throws {
        _ = try await call("DELETE", "/v1/me", token: token)
    }

    /// Asks to connect; returns the request's id.
    public func ask(token: String, target: RequestTarget, key: Data, signature: Data) async throws -> String {
        var body: [String: Any] = ["key": key.base64EncodedString(), "signature": signature.base64EncodedString()]
        switch target {
        case .email(let email): body["email"] = email
        case .device(let id): body["device"] = id
        }
        guard let id = try await call("POST", "/v1/requests", token: token, body: body)["id"] as? String else {
            throw AccountError.server
        }
        return id
    }

    /// The requests waiting for this Mac. With none, the service holds the call up to `wait` seconds for one.
    public func incoming(token: String, wait: TimeInterval) async throws -> [ConnectionRequest] {
        let answer = try await call("GET", "/v1/requests/incoming?wait=\(Int(wait))", token: token, timeout: wait + 10)
        guard let requests = answer["requests"] as? [[String: Any]] else { throw AccountError.server }
        return requests.compactMap { fields in
            func data(_ name: String) -> Data? { (fields[name] as? String).flatMap { Data(base64Encoded: $0) } }
            guard let id = fields["id"] as? String, let email = fields["email"] as? String,
                  let name = fields["device_name"] as? String, let deviceKey = data("device_key"),
                  let key = data("key"), let signature = data("signature") else { return nil }
            return ConnectionRequest(id: id, email: email, deviceName: name, deviceKey: deviceKey, key: key,
                                     signature: signature, own: fields["own"] as? Bool ?? false)
        }
    }

    /// Answers a request: something sealed to its key to accept, nil to refuse.
    public func answer(token: String, id: String, sealed: Data?) async throws {
        var body: [String: Any] = ["accept": sealed != nil]
        if let sealed { body["sealed"] = sealed.base64EncodedString() }
        _ = try await call("POST", "/v1/requests/\(Self.escaped(id))/answer", token: token, body: body)
    }

    /// How a request this device made stands. While pending, the service holds the call up to `wait` seconds.
    public func state(token: String, id: String, wait: TimeInterval) async throws -> RequestState {
        let answer = try await call("GET", "/v1/requests/\(Self.escaped(id))?wait=\(Int(wait))", token: token, timeout: wait + 10)
        switch answer["state"] as? String {
        case "pending": return .pending
        case "denied": return .denied
        case "expired": return .expired
        case "accepted":
            guard let sealed = (answer["sealed"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw AccountError.server }
            return .accepted(sealed: sealed, deviceName: answer["device_name"] as? String ?? "Mac")
        default: throw AccountError.server
        }
    }

    private static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? id
    }

    private static func device(_ fields: [String: Any]) -> AccountDevice? {
        // A kind this version does not know is a device it cannot do anything with.
        guard let id = fields["id"] as? String, let name = fields["name"] as? String,
              let kind = (fields["kind"] as? String).flatMap(DeviceKind.init(rawValue:)),
              let key = (fields["key"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let seen = fields["seen"] as? Double else { return nil }
        return AccountDevice(
            id: id, name: name, kind: kind, key: key,
            relayID: (fields["relay_id"] as? String).flatMap { Data(base64Encoded: $0) },
            seen: Date(timeIntervalSince1970: seen), current: fields["current"] as? Bool ?? false)
    }

    private func call(_ method: String, _ path: String, token: String? = nil, body: [String: Any]? = nil,
                      timeout: TimeInterval = 15) async throws -> [String: Any] {
        guard let url = URL(string: base.absoluteString + path) else { throw AccountError.server }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send(request)
        } catch {
            throw AccountError.unreachable
        }
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw Self.refusal(answer)
        }
        guard let answer else { throw AccountError.server }
        return answer
    }

    private static func refusal(_ answer: [String: Any]?) -> AccountError {
        switch answer?["error"] as? String {
        case "bad_email": return .badEmail
        case "wrong_code": return .wrongCode
        case "too_soon": return .tooSoon(seconds: answer?["retry_after"] as? Int ?? 60)
        case "too_many": return .tooMany
        case "too_many_devices": return .tooManyDevices
        case "signed_out": return .signedOut
        case "not_found": return .notFound
        case "answered": return .answered
        case "mail_failed": return .mailFailed
        case "bad_apple_token": return .appleRefused
        default: return .server
        }
    }
}

/// Keeps the account credential in the keychain.
public enum AccountStore {
    private static let account = "account"

    public static func load(service: String) -> AccountCredential? {
        (try? KeyStore.loadData(service: service, account: account)).flatMap { $0 }.flatMap { try? AccountCredential(data: $0) }
    }

    public static func save(_ credential: AccountCredential, service: String) throws {
        try KeyStore.saveData(credential.data, service: service, account: account)
    }

    @discardableResult
    public static func delete(service: String) -> Bool { KeyStore.deleteData(service: service, account: account) }
}
