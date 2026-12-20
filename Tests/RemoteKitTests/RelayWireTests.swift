import Foundation
import Testing
@testable import RemoteKit

@Suite struct RelayWireTests {
    @Test func theIdDependsOnlyOnTheKeyAndDoesNotRevealIt() throws {
        let key = try SharedKey(raw: Data(repeating: 7, count: 32)), other = try SharedKey(raw: Data(repeating: 8, count: 32))
        let id = RelayWire.id(for: key)
        #expect(id.count == 16)
        #expect(id == RelayWire.id(for: key))
        #expect(id != RelayWire.id(for: other))
        #expect(id != key.raw.prefix(16))
    }

    @Test func openingBytesAreWhatTheRelayExpects() {
        let id = Data(repeating: 0xAB, count: 16)
        #expect(RelayWire.preamble(role: .host, id: id) == Data("RMR1".utf8) + [1] + id)
        #expect(RelayWire.preamble(role: .client, id: id) == Data("RMR1".utf8) + [2] + id)
        let token = Data([1, 2, 3, 4, 5, 6, 7, 8])
        #expect(RelayWire.registration(role: .client, token: token) == Data("RMRU".utf8) + token + [2])
    }

    @Test func aWaitingHostSkipsPingsUntilItIsPaired() {
        var greeting = RelayGreeting()
        #expect(greeting.append(Data([0, 0])) == nil)
        #expect(greeting.append(Data([0, 1, 9, 9, 9])) == nil)
        let token = Data([9, 9, 9, 9, 9, 9, 9, 9])
        // Whatever follows the token already belongs to the session.
        #expect(greeting.append(Data([9, 9, 9, 9, 9, 0xEE, 0xFF])) == .paired(token: token, rest: Data([0xEE, 0xFF])))
    }

    @Test func aClientLearnsTheHostIsOffline() {
        var greeting = RelayGreeting()
        #expect(greeting.append(Data([2])) == .offline)
    }

    @Test func anythingElseIsNotARelay() {
        var greeting = RelayGreeting()
        #expect(greeting.append(Data("HTTP/1.1 400".utf8)) == .invalid)
    }

    @Test func nothingMoreIsReadOnceItHasAnswered() {
        var greeting = RelayGreeting()
        _ = greeting.append(Data([1, 1, 2, 3, 4, 5, 6, 7, 8]))
        #expect(greeting.append(Data([1])) == .invalid)
    }
}
