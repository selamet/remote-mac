import Foundation
import RemoteKit
import Testing
@testable import RemoteClientCore

private func device(_ id: String, _ kind: DeviceKind, relay: Data?, current: Bool = false) -> AccountDevice {
    AccountDevice(id: id, name: id, kind: kind, key: Data(repeating: 1, count: 32), relayID: relay, seen: Date(), current: current)
}

@Test func theAccountsMacsThatAreNotSavedYetAreTheOnesOffered() {
    let known = PairingCode(name: "mini.local", address: nil, key: .generate())
    let profile = AccountProfile(email: "a@example.com", devices: [
        device("saved-mac", .macHost, relay: RelayWire.id(for: known.key)),
        device("new-mac", .macHost, relay: Data(repeating: 7, count: 16)),
        device("phone", .iphone, relay: nil, current: true),
        device("other-mac-client", .mac, relay: nil),
    ])
    #expect(profile.hostsNotSaved(in: [known]).map(\.id) == ["new-mac"])
    #expect(profile.hostsNotSaved(in: []).map(\.id) == ["saved-mac", "new-mac"])
}

@Test func aMacThatHasNotSaidWhereItWaitsYetIsStillOffered() {
    let profile = AccountProfile(email: "a@example.com", devices: [device("fresh-mac", .macHost, relay: nil)])
    let known = PairingCode(name: "mini.local", address: nil, key: .generate())
    #expect(profile.hostsNotSaved(in: [known]).map(\.id) == ["fresh-mac"])
}

@Test func thisMacItselfIsNotOfferedToItself() {
    let profile = AccountProfile(email: "a@example.com", devices: [device("me", .macHost, relay: nil, current: true)])
    #expect(profile.hostsNotSaved(in: []).isEmpty)
}
