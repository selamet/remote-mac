import Foundation
import RemoteKit
import Testing
@testable import RemoteClientCore

@Suite struct SavedHostsTests {
    private func code(_ name: String, address: String? = nil, key: SharedKey = .generate()) -> PairingCode {
        PairingCode(name: name, address: address, key: key)
    }

    @Test func theLastRememberedMacComesFirst() {
        var hosts = SavedHosts()
        let mini = code("mini.local"), book = code("book.local")
        hosts.remember(mini)
        hosts.remember(book)
        #expect(hosts.all.map(\.code) == [book, mini])
        hosts.remember(mini)
        #expect(hosts.all.map(\.code) == [mini, book])
    }

    @Test func aMacWithANewAddressReplacesItsOldEntry() {
        var hosts = SavedHosts()
        let key = SharedKey.generate()
        hosts.remember(code("mini.local", address: "192.168.1.5", key: key))
        hosts.remember(code("mini.local", address: "192.168.1.9", key: key))
        #expect(hosts.all.map(\.code) == [code("mini.local", address: "192.168.1.9", key: key)])
    }

    @Test func aMacThatRenewedItsCodeReplacesItsOldEntry() {
        var hosts = SavedHosts()
        hosts.remember(code("mini.local"))
        let renewed = code("mini.local")
        hosts.remember(renewed)
        #expect(hosts.all.map(\.code) == [renewed])
    }

    @Test func forgettingRemovesOnlyThatMac() {
        var hosts = SavedHosts()
        let mini = code("mini.local"), book = code("book.local")
        hosts.remember(mini)
        hosts.remember(book)
        hosts.forget(mini)
        #expect(hosts.all.map(\.code) == [book])
    }

    @Test func theListSurvivesBeingStored() {
        var hosts = SavedHosts()
        hosts.remember(code("mini.local", address: "192.168.1.5"))
        hosts.remember(code("book.local"))
        #expect(SavedHosts(data: hosts.data) == hosts)
    }

    @Test func brokenDataGivesAnEmptyList() {
        #expect(SavedHosts(data: Data("not a list".utf8)).all.isEmpty)
        #expect(SavedHosts(data: Data(#"[{"n":"mini.local","k":"c2hvcnQ="}]"#.utf8)).all.isEmpty)
    }

    @Test func aNameReadsWithoutItsNetworkSuffix() {
        #expect(SavedHost.readable("Selamet-MacBook-Air.local") == "Selamet MacBook Air")
        #expect(SavedHost.readable("mini") == "mini")
        #expect(SavedHost.readable(".local") == ".local")
    }

    @Test func aNicknameWinsOverTheName() {
        var hosts = SavedHosts()
        let mini = code("Mac-mini.local")
        hosts.remember(mini)
        #expect(hosts.all[0].title == "Mac mini")
        hosts.rename(mini, to: "  Ev  ")
        #expect(hosts.all[0].title == "Ev")
        hosts.rename(mini, to: "   ")
        #expect(hosts.all[0].title == "Mac mini")
    }

    @Test func aLongNicknameIsCut() {
        var hosts = SavedHosts()
        let mini = code("mini.local")
        hosts.remember(mini)
        hosts.rename(mini, to: String(repeating: "a", count: 90))
        #expect(hosts.all[0].nickname?.count == 40)
    }

    @Test func connectingAgainKeepsWhatWasKnown() {
        var hosts = SavedHosts()
        let key = SharedKey.generate()
        let first = Date(timeIntervalSince1970: 1_000), second = Date(timeIntervalSince1970: 2_000)
        hosts.remember(code("mini.local", key: key), at: first)
        hosts.rename(code("mini.local", key: key), to: "Ev")
        hosts.noteSession(code("mini.local", key: key), latencyMs: 9.4, relayed: false)
        hosts.remember(code("mini.local", address: "10.0.0.2", key: key), at: second)
        #expect(hosts.all.count == 1)
        #expect(hosts.all[0].nickname == "Ev")
        #expect(hosts.all[0].lastConnected == second)
        #expect(hosts.all[0].lastLatencyMs == 9.4)
        #expect(hosts.all[0].lastRelayed == false)
        #expect(hosts.all[0].code.address == "10.0.0.2")
    }

    @Test func aSessionWithoutAMeasurementKeepsTheOldLatency() {
        var hosts = SavedHosts()
        let mini = code("mini.local")
        hosts.remember(mini)
        hosts.noteSession(mini, latencyMs: 12, relayed: false)
        hosts.noteSession(mini, latencyMs: nil, relayed: true)
        #expect(hosts.all[0].lastLatencyMs == 12)
        #expect(hosts.all[0].lastRelayed == true)
    }

    @Test func whatIsKnownSurvivesBeingStored() {
        var hosts = SavedHosts()
        let mini = code("mini.local")
        hosts.remember(mini, at: Date(timeIntervalSince1970: 1_700_000_000))
        hosts.rename(mini, to: "Ev")
        hosts.noteSession(mini, latencyMs: 111, relayed: true)
        #expect(SavedHosts(data: hosts.data) == hosts)
    }

    @Test func aListStoredBeforeTheseFieldsStillReads() {
        let key = SharedKey.generate()
        let old = Data(#"[{"n":"mini.local","a":"10.0.0.2","k":"\#(key.raw.base64EncodedString())"}]"#.utf8)
        let hosts = SavedHosts(data: old)
        #expect(hosts.all.map(\.code) == [PairingCode(name: "mini.local", address: "10.0.0.2", key: key)])
        #expect(hosts.all[0].nickname == nil && hosts.all[0].lastConnected == nil)
    }
}
