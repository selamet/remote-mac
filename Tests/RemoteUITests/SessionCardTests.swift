import Testing
@testable import RemoteUI

@Suite struct SessionCardTests {
    @Test func theGlyphFollowsWhatTheDeviceCallsItself() {
        #expect(SessionCard.symbol(for: "Selamet's iPad") == "ipad")
        #expect(SessionCard.symbol(for: "MacBook Air") == "laptopcomputer")
        #expect(SessionCard.symbol(for: "Selamet") == "iphone")
    }
}
