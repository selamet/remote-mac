import Foundation
import Testing
@testable import RemoteKit

private let clientNonce = Data(repeating: 0xC1, count: 32)
private let hostNonce = Data(repeating: 0x40, count: 32)

private func keys(_ byte: UInt8 = 1) throws -> SessionKeys {
    SessionKeys(shared: try SharedKey(raw: Data(repeating: byte, count: 32)), clientNonce: clientNonce, hostNonce: hostNonce)
}

@Test func sealOpenRoundTrips() throws {
    var s = try keys().sealer(.hostToClient); var o = try keys().opener(.hostToClient)
    for text in ["a", "", "third packet"] { #expect(try o.open(s.seal(Data(text.utf8))) == Data(text.utf8)) }
}

@Test func tamperedCiphertextFailsAuthentication() throws {
    var s = try keys().sealer(.hostToClient); var o = try keys().opener(.hostToClient)
    var sealed = s.seal(Data("hello".utf8)); sealed[sealed.startIndex + 9] ^= 0x01
    #expect(throws: CryptoError.authentication) { try o.open(sealed) }
}

@Test func replayedPacketIsRejected() throws {
    var s = try keys().sealer(.hostToClient); var o = try keys().opener(.hostToClient)
    let sealed = s.seal(Data([1]))
    _ = try o.open(sealed)
    #expect(throws: CryptoError.replay) { try o.open(sealed) }
}

@Test func outOfOrderWithinWindowIsAccepted() throws {
    var s = try keys().sealer(.hostToClient); var o = try keys().opener(.hostToClient)
    let p = (1...3).map { s.seal(Data([UInt8($0)])) }
    #expect(try o.open(p[2]) == Data([3])); #expect(try o.open(p[0]) == Data([1])); #expect(try o.open(p[1]) == Data([2]))
}

@Test func packetOlderThanWindowIsRejected() throws {
    var s = try keys().sealer(.hostToClient); var o = try keys().opener(.hostToClient)
    let p = (0..<70).map { s.seal(Data([UInt8($0)])) }
    _ = try o.open(p[69])
    #expect(throws: CryptoError.replay) { try o.open(p[0]) }
    #expect(try o.open(p[10]) == Data([10]))
}

@Test func forgedPacketDoesNotAdvanceTheReplayWindow() throws {
    var s = try keys().sealer(.hostToClient); var o = try keys().opener(.hostToClient)
    let first = s.seal(Data([1]))
    var forged = Data(count: 8 + 1 + 16); forged[7] = 200
    #expect(throws: CryptoError.authentication) { try o.open(forged) }
    #expect(try o.open(first) == Data([1]))
}

@Test func tooShortPacketFailsAuthentication() throws {
    var o = try keys().opener(.hostToClient)
    #expect(throws: CryptoError.authentication) { try o.open(Data([1, 2, 3])) }
}

@Test func wrongSharedKeyFailsProofAndOpen() throws {
    let a = try keys(1), b = try keys(2)
    #expect(a.hostProof() != b.hostProof()); #expect(a.clientProof() != b.clientProof())
    #expect(a.hostProof() != a.clientProof()); #expect(a.hostProof().count == 32)
    var s = a.sealer(.hostToClient); var o = b.opener(.hostToClient)
    #expect(throws: CryptoError.authentication) { try o.open(s.seal(Data([1]))) }
}

@Test func directionsUseDifferentKeys() throws {
    var s = try keys().sealer(.clientToHost); var o = try keys().opener(.hostToClient)
    #expect(throws: CryptoError.authentication) { try o.open(s.seal(Data([1]))) }
}

@Test func controlAndMediaUseDifferentKeys() throws {
    var s = try keys().sealer(.clientToHost, control: true); var o = try keys().opener(.clientToHost)
    #expect(throws: CryptoError.authentication) { try o.open(s.seal(Data([1]))) }
}

@Test func displayStringRoundTrips() throws {
    let k = SharedKey.generate()
    #expect(k.raw.count == 32)
    #expect(try SharedKey(displayString: k.displayString) == k)
    #expect(try SharedKey(displayString: k.displayString.lowercased().replacingOccurrences(of: "-", with: " ")) == k)
    #expect(k.displayString.split(separator: "-").allSatisfy { $0.count == 4 })
    #expect(throws: CryptoError.badKey) { try SharedKey(displayString: "ABCD-EFGH") }
    #expect(throws: CryptoError.badKey) { try SharedKey(displayString: "not a key!") }
    #expect(throws: CryptoError.badKey) { try SharedKey(raw: Data(count: 16)) }
}

@Test func sealedSizeIsPlaintextPlusOverhead() throws {
    var s = try keys().sealer(.hostToClient)
    #expect(s.seal(Data(count: 100)).count == 100 + sealOverhead)
}

@Test func mediaPacketWrapsKindAndBody() throws {
    let (kind, body) = try MediaPacket.unwrap(MediaPacket.wrap(.input, Data([5, 6])))
    #expect(kind == .input); #expect(body == Data([5, 6]))
    #expect(throws: WireError.invalid("kind")) { try MediaPacket.unwrap(Data([0x77, 1])) }
    #expect(throws: WireError.truncated) { try MediaPacket.unwrap(Data()) }
}
