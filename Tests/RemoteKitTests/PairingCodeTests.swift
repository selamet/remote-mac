import Foundation
import Testing
@testable import RemoteKit

@Test func pairingCodeRoundTrips() throws {
    let key = try SharedKey(raw: Data(repeating: 3, count: 32))
    let code = PairingCode(name: "Selamet-MacBook-Pro.local", address: "192.168.88.26", key: key)
    let parsed = try #require(PairingCode(string: code.string))
    #expect(parsed == code)
    #expect(code.string.hasPrefix("remotemac://pair?"))
}

@Test func pairingCodeWithoutAddressRoundTrips() throws {
    let code = PairingCode(name: "mini.local", address: nil, key: .generate())
    #expect(PairingCode(string: code.string) == code)
    #expect(code.hosts == ["mini.local"])
}

@Test func pairingCodeListsAddressBeforeName() {
    let code = PairingCode(name: "mini.local", address: "10.0.0.5", key: .generate())
    #expect(code.hosts == ["10.0.0.5", "mini.local"])
}

@Test func pairingCodeRejectsForeignOrBrokenText() {
    #expect(PairingCode(string: "https://example.com/pair?n=a&k=b") == nil)
    #expect(PairingCode(string: "remotemac://pair?n=mini.local") == nil)
    #expect(PairingCode(string: "remotemac://pair?n=mini.local&k=NOT-A-KEY") == nil)
    #expect(PairingCode(string: "remotemac://pair?k=\(SharedKey.generate().displayString)") == nil)
    #expect(PairingCode(string: "") == nil)
}

@Test func pairingCodeSurvivesBeingPassedAroundAsAURL() throws {
    let code = PairingCode(name: "Selamet's Mac.local", address: "10.0.0.5", key: SharedKey.generate())
    let url = try #require(code.url)
    #expect(url.scheme == "remotemac")
    #expect(PairingCode(string: url.absoluteString) == code)
}
