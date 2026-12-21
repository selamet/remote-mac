import Foundation
import RemoteKit
import Testing
@testable import RemoteHostCore

/// Plays the account service for a Mac: hands out scripted lists of requests and keeps the answers.
private final class Desk: @unchecked Sendable {
    private let lock = NSLock()
    private var lists: [Result<[ConnectionRequest], AccountError>] = []
    private var given: [(String, Data?)] = []
    private var polls = 0

    func script(_ lists: Result<[ConnectionRequest], AccountError>...) { lock.withLock { self.lists = lists } }
    var answers: [(String, Data?)] { lock.withLock { given } }
    var pollCount: Int { lock.withLock { polls } }

    var service: IntroductionResponder.Service {
        .init(
            incoming: { _ in
                let next: Result<[ConnectionRequest], AccountError>? = self.lock.withLock {
                    self.polls += 1
                    // The last list repeats, the way the service keeps listing a request until it is answered.
                    return self.lists.count > 1 ? self.lists.removeFirst() : self.lists.first
                }
                try await Task.sleep(for: .milliseconds(10))
                return try (next ?? .success([])).get()
            },
            answer: { id, sealed in self.lock.withLock { self.given.append((id, sealed)) } })
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var shown: [IntroductionPrompt] = []
    private var gone: [String] = []
    private var out = false
    func show(_ prompt: IntroductionPrompt) { lock.withLock { shown.append(prompt) } }
    func close(_ id: String) { lock.withLock { gone.append(id) } }
    func signOut() { lock.withLock { out = true } }
    var prompts: [IntroductionPrompt] { lock.withLock { shown } }
    var closed: [String] { lock.withLock { gone } }
    var signedOut: Bool { lock.withLock { out } }
}

private func eventually(_ condition: @escaping () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private struct Asker {
    let device = DeviceKey()
    let offer = IntroductionOffer()

    func request(id: String = "req1", own: Bool = false, name: String = "Guest iPhone") -> ConnectionRequest {
        ConnectionRequest(id: id, email: "guest@example.com", deviceName: name, deviceKey: device.publicKey,
                          key: offer.publicKey, signature: offer.signature(by: device), own: own)
    }
}

private let pairing = PairingCode(name: "Mac-mini.local", address: "192.168.1.20", key: .generate())

private func responder(_ desk: Desk, _ seen: Seen, trusted: TrustedDeviceStore = TrustedDeviceStore(url: nil),
                       code: PairingCode? = pairing) -> IntroductionResponder {
    let responder = IntroductionResponder(service: desk.service, code: { code }, trusted: trusted, retryDelay: .milliseconds(20))
    responder.onPrompt = seen.show
    responder.onClosed = seen.close
    responder.onSignedOut = seen.signOut
    return responder
}

@Test func aRequestIsShownOnceWithWhoIsAsking() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { desk.pollCount >= 3 })
    #expect(seen.prompts == [IntroductionPrompt(id: "req1", email: "guest@example.com", deviceName: "Guest iPhone",
                                                deviceKey: asker.device.publicKey, own: false)])
    #expect(desk.answers.isEmpty)
}

@Test func allowingTrustsTheDeviceAndSendsWhatOnlyItCanOpen() async throws {
    let desk = Desk(), seen = Seen(), asker = Asker(), trusted = TrustedDeviceStore(url: nil)
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen, trusted: trusted)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
    await responder.answer("req1", allow: true)
    #expect(trusted.contains(asker.device.publicKey))
    #expect(trusted.all.first?.name == "Guest iPhone")
    let (id, sealed) = try #require(desk.answers.first)
    #expect(id == "req1")
    #expect(try asker.offer.open(try #require(sealed)) == IntroductionGrant(code: pairing, once: false))
    #expect(seen.closed == ["req1"])
}

@Test func refusingSendsANoAndTrustsNothing() async throws {
    let desk = Desk(), seen = Seen(), asker = Asker(), trusted = TrustedDeviceStore(url: nil)
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen, trusted: trusted)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
    await responder.answer("req1", allow: false)
    let (id, sealed) = try #require(desk.answers.first)
    #expect(id == "req1" && sealed == nil)
    #expect(trusted.all.isEmpty)
}

@Test func anAnsweredRequestIsNotShownAgainWhileTheServiceStillListsIt() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
    await responder.answer("req1", allow: false)
    let polls = desk.pollCount
    #expect(await eventually { desk.pollCount >= polls + 3 })
    #expect(seen.prompts.count == 1)
    #expect(desk.answers.count == 1)
}

@Test func anOfferTheNamedDeviceDidNotSignIsRefusedWithoutAsking() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    var forged = asker.request()
    forged.deviceKey = DeviceKey().publicKey
    desk.script(.success([forged]))
    let responder = responder(desk, seen)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !desk.answers.isEmpty })
    #expect(desk.answers.first?.1 == nil)
    #expect(seen.prompts.isEmpty)
}

@Test func aDeviceAlreadyTrustedIsAnsweredWithoutAsking() async throws {
    let desk = Desk(), seen = Seen(), asker = Asker(), trusted = TrustedDeviceStore(url: nil)
    trusted.add(DeviceInfo(publicKey: asker.device.publicKey, name: "Guest iPhone"))
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen, trusted: trusted)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !desk.answers.isEmpty })
    #expect(try asker.offer.open(try #require(desk.answers.first?.1)).code == pairing)
    #expect(seen.prompts.isEmpty)
}

@Test func aRequestThatGoesAwayClosesItsPrompt() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.success([asker.request()]), .success([asker.request()]), .success([]))
    let responder = responder(desk, seen)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { seen.closed == ["req1"] })
    await responder.answer("req1", allow: true)
    #expect(desk.answers.isEmpty)
}

@Test func aNameFromTheOtherSideIsCleanedBeforeItIsShown() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.success([asker.request(name: "Evil\n\u{202E}Phone" + String(repeating: "x", count: 80))]))
    let responder = responder(desk, seen)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
    let name = seen.prompts[0].deviceName
    #expect(!name.contains("\n") && !name.contains("\u{202E}") && name.count <= 40)
}

@Test func withoutACodeToGiveNothingIsShownOrAnswered() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen, code: nil)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { desk.pollCount >= 3 })
    #expect(seen.prompts.isEmpty && desk.answers.isEmpty)
}

@Test func aFailingServiceIsTriedAgain() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.failure(.unreachable), .failure(.server), .success([asker.request()]))
    let responder = responder(desk, seen)
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
}

@Test func beingSignedOutStopsTheAsking() async {
    let desk = Desk(), seen = Seen()
    desk.script(.failure(.signedOut))
    let responder = responder(desk, seen)
    responder.start()
    #expect(await eventually { seen.signedOut })
    let polls = desk.pollCount
    try? await Task.sleep(for: .milliseconds(100))
    #expect(desk.pollCount == polls)
}

@Test func stoppingClosesWhatWasOpen() async {
    let desk = Desk(), seen = Seen(), asker = Asker()
    desk.script(.success([asker.request()]))
    let responder = responder(desk, seen)
    responder.start()
    #expect(await eventually { !seen.prompts.isEmpty })
    responder.stop()
    #expect(seen.closed == ["req1"])
    let polls = desk.pollCount
    try? await Task.sleep(for: .milliseconds(100))
    #expect(desk.pollCount <= polls + 1)
}

@Test func allowingOnceGivesAPassInsteadOfTrust() async throws {
    let desk = Desk(), seen = Seen(), asker = Asker(), trusted = TrustedDeviceStore(url: nil), guests = GuestPasses()
    desk.script(.success([asker.request()]))
    let responder = IntroductionResponder(service: desk.service, code: { pairing }, trusted: trusted, guests: guests,
                                          retryDelay: .milliseconds(20))
    responder.onPrompt = seen.show
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
    await responder.answer("req1", allow: true, once: true)
    #expect(guests.allows(asker.device.publicKey))
    #expect(trusted.all.isEmpty)
    #expect(try asker.offer.open(try #require(desk.answers.first?.1)) == IntroductionGrant(code: pairing, once: true))
}

@Test func aDeviceHoldingAPassIsStillAskedAboutWhenItAsksAgain() async {
    let desk = Desk(), seen = Seen(), asker = Asker(), guests = GuestPasses()
    guests.grant(asker.device.publicKey)
    desk.script(.success([asker.request()]))
    let responder = IntroductionResponder(service: desk.service, code: { pairing }, trusted: TrustedDeviceStore(url: nil),
                                          guests: guests, retryDelay: .milliseconds(20))
    responder.onPrompt = seen.show
    responder.start()
    defer { responder.stop() }
    #expect(await eventually { !seen.prompts.isEmpty })
    #expect(desk.answers.isEmpty)
}
