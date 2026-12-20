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
        #expect(hosts.all == [book, mini])
        hosts.remember(mini)
        #expect(hosts.all == [mini, book])
    }

    @Test func aMacWithANewAddressReplacesItsOldEntry() {
        var hosts = SavedHosts()
        let key = SharedKey.generate()
        hosts.remember(code("mini.local", address: "192.168.1.5", key: key))
        hosts.remember(code("mini.local", address: "192.168.1.9", key: key))
        #expect(hosts.all == [code("mini.local", address: "192.168.1.9", key: key)])
    }

    @Test func aMacThatRenewedItsCodeReplacesItsOldEntry() {
        var hosts = SavedHosts()
        hosts.remember(code("mini.local"))
        let renewed = code("mini.local")
        hosts.remember(renewed)
        #expect(hosts.all == [renewed])
    }

    @Test func forgettingRemovesOnlyThatMac() {
        var hosts = SavedHosts()
        let mini = code("mini.local"), book = code("book.local")
        hosts.remember(mini)
        hosts.remember(book)
        hosts.forget(mini)
        #expect(hosts.all == [book])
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
}
