import CryptoKit
import Foundation
import Testing
@testable import RemoteKit

private func grant(once: Bool = true) throws -> IntroductionGrant {
    let key = try SharedKey(raw: Data(repeating: 3, count: 32))
    return IntroductionGrant(code: PairingCode(name: "Mac-mini.local", address: "192.168.1.20", key: key), once: once)
}

@Test func whatTheMacSealsOnlyTheAskerOpens() throws {
    let offer = IntroductionOffer()
    let sealed = try grant().sealed(to: offer.publicKey)
    #expect(try offer.open(sealed) == grant())
    #expect(try offer.open(try grant(once: false).sealed(to: offer.publicKey)).once == false)
}

@Test func someoneElseCannotOpenIt() throws {
    let sealed = try grant().sealed(to: IntroductionOffer().publicKey)
    #expect(throws: (any Error).self) { try IntroductionOffer().open(sealed) }
}

@Test func theServiceInTheMiddleCannotReadTheKey() throws {
    let sealed = try grant().sealed(to: IntroductionOffer().publicKey)
    let secret = try grant().code.key
    #expect(sealed.range(of: secret.raw) == nil)
    #expect(sealed.range(of: Data(secret.displayString.utf8)) == nil)
    #expect(sealed.range(of: Data("Mac-mini".utf8)) == nil)
}

@Test func sealingTwiceGivesDifferentBytes() throws {
    let offer = IntroductionOffer()
    #expect(try grant().sealed(to: offer.publicKey) != (try grant().sealed(to: offer.publicKey)))
}

@Test func aTamperedAnswerIsRefused() throws {
    let offer = IntroductionOffer()
    let sealed = try grant().sealed(to: offer.publicKey)
    for index in [0, 31, 32, sealed.count - 1] {
        var changed = sealed
        changed[index] ^= 1
        #expect(throws: (any Error).self) { try offer.open(changed) }
    }
    #expect(throws: (any Error).self) { try offer.open(Data()) }
    #expect(throws: (any Error).self) { try offer.open(sealed.prefix(40)) }
}

@Test func sealingToSomethingThatIsNotAKeyFails() {
    #expect(throws: (any Error).self) { try grant().sealed(to: Data(repeating: 1, count: 5)) }
}

@Test func theSealedAnswerFitsWhatTheServiceCarries() throws {
    let key = SharedKey.generate()
    let long = IntroductionGrant(
        code: PairingCode(name: String(repeating: "M", count: 63) + ".local", address: "fe80::1ff:fe23:4567:890a%en0", key: key), once: true)
    #expect(try long.sealed(to: IntroductionOffer().publicKey).count < 2048)
}

@Test func theOfferIsSignedByTheDeviceThatMadeIt() {
    let device = DeviceKey()
    let offer = IntroductionOffer()
    let signature = offer.signature(by: device)
    #expect(signature.count == 64)
    #expect(IntroductionOffer.isGenuine(key: offer.publicKey, signature: signature, deviceKey: device.publicKey))
}

@Test func anOfferSomeoneElseSignedOrSwappedIsNotGenuine() {
    let device = DeviceKey()
    let offer = IntroductionOffer()
    let signature = offer.signature(by: device)
    #expect(!IntroductionOffer.isGenuine(key: offer.publicKey, signature: signature, deviceKey: DeviceKey().publicKey))
    #expect(!IntroductionOffer.isGenuine(key: IntroductionOffer().publicKey, signature: signature, deviceKey: device.publicKey))
    #expect(!IntroductionOffer.isGenuine(key: offer.publicKey, signature: Data(count: 64), deviceKey: device.publicKey))
}

@Test func theSignatureIsNotOneTheSessionHandshakeWouldAccept() {
    // The same device key signs session transcripts; an offer must not double as one.
    let device = DeviceKey()
    let offer = IntroductionOffer()
    #expect(!DeviceKey.verify(signature: offer.signature(by: device), transcript: offer.publicKey, publicKey: device.publicKey))
}
