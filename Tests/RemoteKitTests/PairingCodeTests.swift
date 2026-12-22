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

@Suite struct PairingWebLinkTests {
    let code = PairingCode(name: "muhammed-macbook-air.local", address: "192.168.1.83", key: try! SharedKey(raw: Data(repeating: 7, count: 32)))

    @Test func theWebLinkKeepsTheKeyAfterTheHashSoNoServerSeesIt() throws {
        let link = code.webString
        #expect(link.hasPrefix("https://remotemac.selamet.dev/pair#"))
        let url = try #require(URL(string: link))
        #expect(url.query == nil)
        #expect(url.fragment?.contains("k=\(code.key.displayString)") == true)
    }

    @Test func bothFormsReadBackAsTheSameCode() {
        #expect(PairingCode(string: code.webString) == code)
        #expect(PairingCode(string: code.string) == code)
        #expect(code.webURL.map { PairingCode(url: $0) } == code)
    }

    @Test func aLinkPastedAmongOtherWordsIsFound() {
        #expect(PairingCode(findingIn: "Connect to my Mac: \(code.webString) thanks!") == code)
        #expect(PairingCode(findingIn: "here:\n\(code.string)\n") == code)
        #expect(PairingCode(findingIn: "nothing to see") == nil)
    }

    @Test func onlyOurOwnSiteCounts() {
        let foreign = code.webString.replacingOccurrences(of: "remotemac.selamet.dev", with: "evil.example")
        #expect(PairingCode(string: foreign) == nil)
        let otherPath = code.webString.replacingOccurrences(of: "/pair#", with: "/other#")
        #expect(PairingCode(string: otherPath) == nil)
    }
}
