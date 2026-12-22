import Foundation
import RemoteKit
import Testing
@testable import RemoteUI

/// A pretend account service: answers by path and keeps what it was asked.
private final class Service: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: (Int, String)] = [:]
    private var asked: [String] = []
    private var bodies: [String: Data] = [:]
    private var down = false

    var paths: [String] { lock.withLock { asked } }

    func body(_ path: String) -> [String: Any]? {
        lock.withLock { bodies[path] }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    func answer(_ path: String, _ status: Int = 200, _ body: String = "{}") {
        lock.withLock { answers[path] = (status, body) }
    }

    func goDown() { lock.withLock { down = true } }

    var client: AccountClient {
        AccountClient(base: URL(string: "https://accounts.test")!) { request in
            let path = "\(request.httpMethod ?? "") \(request.url!.path)"
            let (isDown, answer) = self.lock.withLock {
                self.asked.append(path)
                if let body = request.httpBody { self.bodies[path] = body }
                return (self.down, self.answers[path] ?? (200, "{}"))
            }
            if isDown { throw URLError(.notConnectedToInternet) }
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!
            return (Data(answer.1.utf8), response)
        }
    }
}

/// Stands in for the keychain.
private final class Shelf: @unchecked Sendable {
    var kept: AccountCredential?
    var storage: AccountModel.Storage {
        .init(load: { self.kept }, save: { self.kept = $0 }, delete: { self.kept = nil })
    }
}

private let key = Data(repeating: 1, count: 32).base64EncodedString()
private let profileBody = """
    {"email": "selamet@example.com", "devices": [
      {"id": "mac", "name": "Mac mini", "kind": "mac-host", "key": "\(key)", "relay_id": null, "seen": 1, "current": false},
      {"id": "dev1", "name": "Selamet iPhone", "kind": "iphone", "key": "\(key)", "relay_id": null, "seen": 2, "current": true}
    ]}
    """
private let credentialBody = #"{"token": "T0KEN", "email": "selamet@example.com", "device_id": "dev1"}"#

@MainActor private func model(_ service: Service, _ shelf: Shelf = Shelf()) -> AccountModel {
    AccountModel(
        client: service.client,
        device: .init(name: "Selamet iPhone", kind: .iphone, key: Data(repeating: 1, count: 32)),
        storage: shelf.storage)
}

@MainActor private func signedIn(_ service: Service, _ shelf: Shelf = Shelf()) async -> AccountModel {
    service.answer("POST /v1/auth/verify", 200, credentialBody)
    service.answer("GET /v1/me", 200, profileBody)
    let account = model(service, shelf)
    await account.requestCode(email: "selamet@example.com")
    await account.submit(code: "123456")
    return account
}

@MainActor @Test func aNewDeviceStartsSignedOut() {
    let account = model(Service())
    #expect(account.stage == .signedOut)
    #expect(account.email == nil)
    #expect(account.token == nil)
}

@MainActor @Test func askingForACodeMovesOnToTypingIt() async {
    let service = Service()
    let account = model(service)
    await account.requestCode(email: "  Selamet@Example.com ")
    #expect(account.stage == .awaitingCode(email: "selamet@example.com"))
    #expect(account.message == nil)
    #expect(service.paths == ["POST /v1/auth/start"])
}

@MainActor @Test func theCodeMailIsAskedForInTheLanguageInUse() async {
    let service = Service()
    await model(service).requestCode(email: "selamet@example.com")
    #expect(service.body("POST /v1/auth/start")?["language"] as? String == L10n.current.language)
}

@MainActor @Test func theRightCodeSignsInAndIsKept() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    #expect(account.stage == .signedIn)
    #expect(account.email == "selamet@example.com")
    #expect(account.token == "T0KEN")
    #expect(account.profile?.devices.map(\.id) == ["mac", "dev1"])
    #expect(shelf.kept == AccountCredential(token: "T0KEN", email: "selamet@example.com", deviceID: "dev1"))
}

@MainActor @Test func aWrongCodeStaysOnTheCodeStepAndSaysWhy() async {
    let service = Service()
    service.answer("POST /v1/auth/verify", 401, #"{"error": "wrong_code"}"#)
    let account = model(service)
    await account.requestCode(email: "a@example.com")
    await account.submit(code: "000000")
    #expect(account.stage == .awaitingCode(email: "a@example.com"))
    #expect(account.message == "The code is wrong or has expired.")
    #expect(account.token == nil)
}

@MainActor @Test func refusalsAreExplainedInWords() async {
    let cases: [(Int, String, String)] = [
        (400, #"{"error": "bad_email"}"#, "This doesn't look like an email address."),
        (429, #"{"error": "too_soon", "retry_after": 42}"#, "We just sent a code. You can ask for another in 42 seconds."),
        (429, #"{"error": "too_many"}"#, "Too many codes were requested. Try again in a while."),
        (502, #"{"error": "mail_failed"}"#, "The code email couldn't be sent. Try again shortly."),
        (500, #"{"error": "server"}"#, "Something went wrong. Try again shortly."),
    ]
    for (status, body, words) in cases {
        let service = Service()
        service.answer("POST /v1/auth/start", status, body)
        let account = model(service)
        await account.requestCode(email: "a@example.com")
        #expect(account.message == words)
        #expect(account.stage == .signedOut)
    }
}

@MainActor @Test func anAddressThatIsPlainlyNotOneIsNotSent() async {
    let service = Service()
    let account = model(service)
    await account.requestCode(email: "selamet")
    #expect(account.message == "This doesn't look like an email address.")
    #expect(service.paths.isEmpty)
}

@MainActor @Test func aServiceThatCannotBeReachedSaysSo() async {
    let service = Service()
    service.goDown()
    let account = model(service)
    await account.requestCode(email: "a@example.com")
    #expect(account.message == "Couldn't reach the server. Check your internet connection.")
    #expect(account.stage == .signedOut)
}

@MainActor @Test func goingBackFromTheCodeStepForgetsTheAddress() async {
    let account = model(Service())
    await account.requestCode(email: "a@example.com")
    account.startOver()
    #expect(account.stage == .signedOut)
    #expect(account.message == nil)
}

@MainActor @Test func aKeptCredentialMeansSignedInFromTheStart() {
    let shelf = Shelf()
    shelf.kept = AccountCredential(token: "T0KEN", email: "selamet@example.com", deviceID: "dev1")
    let account = model(Service(), shelf)
    #expect(account.stage == .signedIn)
    #expect(account.email == "selamet@example.com")
    #expect(account.token == "T0KEN")
}

@MainActor @Test func refreshingBringsTheDeviceList() async {
    let service = Service()
    service.answer("GET /v1/me", 200, profileBody)
    let shelf = Shelf()
    shelf.kept = AccountCredential(token: "T0KEN", email: "selamet@example.com", deviceID: "dev1")
    let account = model(service, shelf)
    await account.refresh()
    #expect(account.profile?.hosts.map(\.name) == ["Mac mini"])
}

@MainActor @Test func refreshingWithoutANetworkKeepsTheDeviceSignedIn() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    service.goDown()
    await account.refresh()
    #expect(account.stage == .signedIn)
    #expect(account.profile != nil)
    #expect(shelf.kept != nil)
}

@MainActor @Test func aDeviceRemovedElsewhereFindsOutAndSignsOut() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    service.answer("GET /v1/me", 401, #"{"error": "signed_out"}"#)
    await account.refresh()
    #expect(account.stage == .signedOut)
    #expect(account.token == nil)
    #expect(account.profile == nil)
    #expect(shelf.kept == nil)
    #expect(account.message == "This device was removed from the account. You can sign in again.")
}

@MainActor @Test func signingOutForgetsTheAccountOnThisDevice() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    await account.signOut()
    #expect(service.paths.last == "POST /v1/auth/signout")
    #expect(account.stage == .signedOut)
    #expect(account.token == nil)
    #expect(shelf.kept == nil)
    #expect(account.message == nil)
}

@MainActor @Test func signingOutWithoutANetworkStillSignsOutHere() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    service.goDown()
    await account.signOut()
    #expect(account.stage == .signedOut)
    #expect(shelf.kept == nil)
}

@MainActor @Test func deletingTheAccountNeedsTheServiceToAgree() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    service.goDown()
    await account.deleteAccount()
    #expect(account.stage == .signedIn)
    #expect(shelf.kept != nil)
    #expect(account.message == "Couldn't reach the server. Check your internet connection.")
}

@MainActor @Test func deletingTheAccountSignsOutHere() async {
    let service = Service()
    let shelf = Shelf()
    let account = await signedIn(service, shelf)
    await account.deleteAccount()
    #expect(service.paths.last == "DELETE /v1/me")
    #expect(account.stage == .signedOut)
    #expect(shelf.kept == nil)
}

@MainActor @Test func removingAnotherDeviceRefreshesTheList() async {
    let service = Service()
    let account = await signedIn(service)
    service.answer("GET /v1/me", 200, """
        {"email": "selamet@example.com", "devices": [
          {"id": "dev1", "name": "Selamet iPhone", "kind": "iphone", "key": "\(key)", "relay_id": null, "seen": 2, "current": true}
        ]}
        """)
    await account.remove(deviceID: "mac")
    #expect(service.paths.suffix(2) == ["DELETE /v1/devices/mac", "GET /v1/me"])
    #expect(account.profile?.devices.map(\.id) == ["dev1"])
}

@MainActor @Test func anAppleTokenSignsInAndIsKept() async {
    let service = Service()
    service.answer("POST /v1/auth/apple", 200, credentialBody)
    service.answer("GET /v1/me", 200, profileBody)
    let shelf = Shelf()
    let account = model(service, shelf)
    await account.signInWithApple(identityToken: "aaa.bbb.ccc")
    #expect(account.stage == .signedIn)
    #expect(account.email == "selamet@example.com")
    #expect(account.profile?.devices.count == 2)
    #expect(shelf.kept?.token == "T0KEN")
}

@MainActor @Test func anAppleTokenThatIsTurnedAwayLeavesTheDeviceSignedOutAndSaysSo() async {
    let service = Service()
    service.answer("POST /v1/auth/apple", 401, #"{"error": "bad_apple_token"}"#)
    let account = model(service)
    await account.signInWithApple(identityToken: "x")
    #expect(account.stage == .signedOut)
    #expect(account.message == "Sign in with Apple couldn't be verified. Try again or sign in with email.")
}

@MainActor @Test func appleSignInFromTheCodeStepLeavesTheCodeStepBehind() async {
    let service = Service()
    service.answer("POST /v1/auth/apple", 200, credentialBody)
    let account = model(service)
    await account.requestCode(email: "a@example.com")
    await account.signInWithApple(identityToken: "aaa.bbb.ccc")
    #expect(account.stage == .signedIn)
}

@MainActor @Test func theAppleNonceIsBoundToThisDevicesKey() {
    let account = model(Service())
    #expect(account.appleNonce == AccountClient.appleNonce(for: Data(repeating: 1, count: 32)))
}

@MainActor @Test func anAppleSheetThatFailsSaysSo() {
    let account = model(Service())
    account.appleFailed()
    #expect(account.message == "Sign in with Apple couldn't be completed. Try again or sign in with email.")
    #expect(account.stage == .signedOut)
}
