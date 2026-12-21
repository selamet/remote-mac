import Foundation
import RemoteKit
import Testing
@testable import RemoteClientCore

/// Plays the account service for a device that asks: records the offer, then answers the way a Mac would.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [String]
    private var asked: [[String: Any]] = []
    private let askStatus: Int
    /// Builds the body of an accepted answer from the offer's key.
    var seal: (@Sendable (Data) -> String)?

    init(_ states: [String], askStatus: Int = 200) {
        self.states = states
        self.askStatus = askStatus
    }

    var offers: [[String: Any]] { lock.withLock { asked } }

    var client: AccountClient {
        AccountClient(base: URL(string: "https://accounts.test")!) { request in
            func reply(_ status: Int, _ body: String) -> (Data, URLResponse) {
                (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            if request.httpMethod == "POST" {
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
                self.lock.withLock { self.asked.append(body) }
                return self.askStatus == 200 ? reply(200, #"{"id": "req1", "expires_in": 120}"#) : reply(self.askStatus, #"{"error": "too_many"}"#)
            }
            let state: String = self.lock.withLock { self.states.count > 1 ? self.states.removeFirst() : self.states[0] }
            if state == "accepted" {
                let key = self.lock.withLock { self.asked.last?["key"] as? String }.flatMap { Data(base64Encoded: $0) } ?? Data()
                return reply(200, #"{"state": "accepted", "device_name": "Owner Mac", "sealed": "\#(self.seal?(key) ?? "")"}"#)
            }
            return reply(200, #"{"state": "\#(state)"}"#)
        }
    }
}

private let pairing = PairingCode(name: "Mac-mini.local", address: "192.168.1.20", key: .generate())

@Test func askingByEmailEndsWithTheCodeTheMacSealed() async throws {
    let counter = Counter(["pending", "pending", "accepted"])
    counter.seal = { key in (try? IntroductionGrant(code: pairing, once: true).sealed(to: key))?.base64EncodedString() ?? "" }
    let device = DeviceKey()
    let outcome = await IntroductionRequester(client: counter.client, device: device).ask(token: "T", target: .email("owner@example.com"))
    #expect(outcome == .granted(IntroductionGrant(code: pairing, once: true), deviceName: "Owner Mac"))
    let offer = try #require(counter.offers.first)
    #expect(offer["email"] as? String == "owner@example.com")
    let key = try #require((offer["key"] as? String).flatMap { Data(base64Encoded: $0) })
    let signature = try #require((offer["signature"] as? String).flatMap { Data(base64Encoded: $0) })
    #expect(IntroductionOffer.isGenuine(key: key, signature: signature, deviceKey: device.publicKey))
}

@Test func aRefusalAndSilenceAreToldApart() async {
    let refused = await IntroductionRequester(client: Counter(["pending", "denied"]).client, device: DeviceKey())
        .ask(token: "T", target: .email("owner@example.com"))
    #expect(refused == .denied)
    let silent = await IntroductionRequester(client: Counter(["pending", "expired"]).client, device: DeviceKey())
        .ask(token: "T", target: .device("mac1"))
    #expect(silent == .unanswered)
}

@Test func anAnswerSealedForSomeoneElseIsNotAccepted() async {
    let counter = Counter(["accepted"])
    counter.seal = { _ in
        (try? IntroductionGrant(code: pairing, once: true).sealed(to: IntroductionOffer().publicKey))?.base64EncodedString() ?? ""
    }
    let outcome = await IntroductionRequester(client: counter.client, device: DeviceKey()).ask(token: "T", target: .email("o@example.com"))
    #expect(outcome == .failed(.server))
}

@Test func aRefusalToTakeTheRequestIsPassedOn() async {
    let outcome = await IntroductionRequester(client: Counter(["pending"], askStatus: 429).client, device: DeviceKey())
        .ask(token: "T", target: .email("owner@example.com"))
    #expect(outcome == .failed(.tooMany))
}

@Test func givingUpStopsTheWaiting() async {
    let requester = IntroductionRequester(client: Counter(["pending"]).client, device: DeviceKey())
    let task = Task { await requester.ask(token: "T", target: .email("owner@example.com")) }
    try? await Task.sleep(for: .milliseconds(50))
    task.cancel()
    #expect(await task.value == .cancelled)
}
