import Foundation
import Testing
@testable import RemoteUI

@Suite struct SiteMarkTests {
    @Test func thePatternShownInTheLogoMatchesTheSiteName() throws {
        let regex = try Regex(SiteMark.pattern)
        #expect(SiteMark.name.wholeMatch(of: regex) != nil)
    }

    @Test func theHiddenPartIsExactlyWhatThePatternSkips() {
        #expect(SiteMark.first + SiteMark.hidden + SiteMark.last == SiteMark.name)
        #expect(SiteMark.hidden.count == 9)
    }

    @Test func theLinkPointsAtTheSite() {
        #expect(PoweredBy.url.absoluteString == "https://" + SiteMark.name)
    }
}
