import Foundation
import Testing
@testable import RemoteKit

/// Answers in place of the account service and keeps the requests it was sent.
private final class Service: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    private let status: Int
    private let body: String

    init(_ status: Int = 200, _ body: String = "{}") {
        self.status = status
        self.body = body
    }

    var last: URLRequest? { lock.withLock { requests.last } }

    var client: AccountClient {
        AccountClient(base: URL(string: "https://accounts.test")!) { request in
            self.lock.withLock { self.requests.append(request) }
            let response = HTTPURLResponse(url: request.url!, statusCode: self.status, httpVersion: nil, headerFields: nil)!
            return (Data(self.body.utf8), response)
        }
    }

    func sentBody() throws -> [String: Any] {
        let data = try #require(last?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@Test func askingForACodeSendsTheAddress() async throws {
    let service = Service()
    try await service.client.start(email: "selamet@example.com")
    let request = try #require(service.last)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://accounts.test/v1/auth/start")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(try service.sentBody()["email"] as? String == "selamet@example.com")
}

@Test func theCodeIsTradedForACredential() async throws {
    let service = Service(200, #"{"token": "T0KEN", "email": "selamet@example.com", "device_id": "dev1"}"#)
    let key = Data(repeating: 7, count: 32)
    let credential = try await service.client.verify(
        email: "selamet@example.com", code: "123456", deviceName: "Selamet iPhone", kind: .iphone, key: key)
    #expect(credential == AccountCredential(token: "T0KEN", email: "selamet@example.com", deviceID: "dev1"))
    let sent = try service.sentBody()
    #expect(sent["code"] as? String == "123456")
    let device = try #require(sent["device"] as? [String: Any])
    #expect(device["name"] as? String == "Selamet iPhone")
    #expect(device["kind"] as? String == "iphone")
    #expect(device["key"] as? String == key.base64EncodedString())
}

@Test func theProfileListsTheDevices() async throws {
    let relay = Data(repeating: 9, count: 16)
    let key = Data(repeating: 1, count: 32)
    let service = Service(200, """
        {"email": "selamet@example.com", "devices": [
          {"id": "a", "name": "Mac mini", "kind": "mac-host", "key": "\(key.base64EncodedString())",
           "relay_id": "\(relay.base64EncodedString())", "seen": 1700000000.5, "current": false},
          {"id": "b", "name": "Selamet iPhone", "kind": "iphone", "key": "\(key.base64EncodedString())",
           "relay_id": null, "seen": 1700000100, "current": true}
        ]}
        """)
    let profile = try await service.client.profile(token: "T0KEN")
    #expect(service.last?.httpMethod == "GET")
    #expect(service.last?.url?.path == "/v1/me")
    #expect(service.last?.value(forHTTPHeaderField: "Authorization") == "Bearer T0KEN")
    #expect(profile.email == "selamet@example.com")
    #expect(profile.devices.map(\.name) == ["Mac mini", "Selamet iPhone"])
    #expect(profile.devices[0].kind == .macHost)
    #expect(profile.devices[0].relayID == relay)
    #expect(profile.devices[0].key == key)
    #expect(profile.devices[0].seen == Date(timeIntervalSince1970: 1_700_000_000.5))
    #expect(profile.devices[1].relayID == nil)
    #expect(profile.devices[1].current)
    #expect(profile.hosts.map(\.id) == ["a"])
}

@Test func aDeviceOfAKindThisVersionDoesNotKnowIsLeftOut() async throws {
    let key = Data(repeating: 1, count: 32).base64EncodedString()
    let service = Service(200, """
        {"email": "a@example.com", "devices": [
          {"id": "a", "name": "Watch", "kind": "watch", "key": "\(key)", "relay_id": null, "seen": 1, "current": false},
          {"id": "b", "name": "Phone", "kind": "iphone", "key": "\(key)", "relay_id": null, "seen": 1, "current": true}
        ]}
        """)
    #expect(try await service.client.profile(token: "T").devices.map(\.id) == ["b"])
}

@Test func theOtherCallsGoWhereTheServiceExpectsThem() async throws {
    let service = Service()
    let client = service.client
    let relay = Data(repeating: 9, count: 16)

    try await client.updateDevice(token: "T", name: "Evdeki Mac", relayID: relay)
    #expect(service.last?.httpMethod == "PUT")
    #expect(service.last?.url?.path == "/v1/device")
    #expect(try service.sentBody()["name"] as? String == "Evdeki Mac")
    #expect(try service.sentBody()["relay_id"] as? String == relay.base64EncodedString())

    try await client.updateDevice(token: "T", name: nil, relayID: relay)
    #expect(try service.sentBody()["name"] == nil)

    try await client.signOut(token: "T")
    #expect(service.last?.httpMethod == "POST")
    #expect(service.last?.url?.path == "/v1/auth/signout")

    try await client.removeDevice(token: "T", id: "dev 1")
    #expect(service.last?.httpMethod == "DELETE")
    #expect(service.last?.url?.absoluteString == "https://accounts.test/v1/devices/dev%201")

    try await client.deleteAccount(token: "T")
    #expect(service.last?.httpMethod == "DELETE")
    #expect(service.last?.url?.path == "/v1/me")
    #expect(service.last?.value(forHTTPHeaderField: "Authorization") == "Bearer T")
}

@Test func refusalsBecomeErrorsTheAppCanExplain() async {
    let cases: [(Int, String, AccountError)] = [
        (400, #"{"error": "bad_email"}"#, .badEmail),
        (401, #"{"error": "wrong_code"}"#, .wrongCode),
        (429, #"{"error": "too_soon", "retry_after": 42}"#, .tooSoon(seconds: 42)),
        (429, #"{"error": "too_many"}"#, .tooMany),
        (409, #"{"error": "too_many_devices"}"#, .tooManyDevices),
        (401, #"{"error": "signed_out"}"#, .signedOut),
        (404, #"{"error": "not_found"}"#, .notFound),
        (500, #"{"error": "server"}"#, .server),
        (502, "<html>Bad Gateway</html>", .server),
        (418, #"{"error": "something_new"}"#, .server),
    ]
    for (status, body, expected) in cases {
        await #expect(throws: expected) { try await Service(status, body).client.start(email: "a@example.com") }
    }
}

@Test func anAnswerThatIsNotWhatWasPromisedIsAServerFault() async {
    await #expect(throws: AccountError.server) {
        try await Service(200, #"{"token": 7}"#).client.verify(
            email: "a@example.com", code: "1", deviceName: "x", kind: .mac, key: Data(count: 32))
    }
    await #expect(throws: AccountError.server) { try await Service(200, "not json").client.profile(token: "T") }
}

@Test func aServiceThatCannotBeReachedSaysSo() async {
    let client = AccountClient(base: URL(string: "https://accounts.test")!) { _ in throw URLError(.notConnectedToInternet) }
    await #expect(throws: AccountError.unreachable) { try await client.start(email: "a@example.com") }
}

@Test func theCredentialSurvivesBeingStored() throws {
    let credential = AccountCredential(token: "T0KEN", email: "selamet@example.com", deviceID: "dev1")
    #expect(try AccountCredential(data: credential.data) == credential)
    #expect((try? AccountCredential(data: Data("{}".utf8))) == nil)
}

@Test func theStandardServiceIsReachedOverTLS() {
    #expect(AccountClient.standard.scheme == "https")
    #expect(AccountClient.standard.host == "api.remotemac.selamet.dev")
}
