import Foundation
import Testing
@testable import RemoteControlCore

@Suite struct ReleaseTests {
    @Test(arguments: [("0.3.6", "0.3.5", true), ("0.4", "0.3.9", true), ("0.10.0", "0.9.9", true), ("1.0", "1.0.0", false),
                      ("0.3.5", "0.3.5", false), ("0.3.4", "0.3.5", false), ("0.3.5.1", "0.3.5", true), ("garbage", "0.3.5", false)])
    func versionsCompareByNumber(newer: String, older: String, expected: Bool) {
        #expect(Release.isVersion(newer, newerThan: older) == expected)
    }

    @Test func theManifestReadsBack() throws {
        let json = #"{"version":"0.3.6","url":"https://remotemac.selamet.dev/RemoteMac-0.3.6.dmg","sha256":"ab12"}"#
        let release = try JSONDecoder().decode(Release.self, from: Data(json.utf8))
        #expect(release == Release(version: "0.3.6", url: "https://remotemac.selamet.dev/RemoteMac-0.3.6.dmg", sha256: "ab12"))
        #expect(Release.manifestURL.absoluteString == "https://remotemac.selamet.dev/version.json")
    }

    @Test func aReleaseIsAnUpdateOnlyWhenNewer() {
        let release = Release(version: "0.3.6", url: "u", sha256: "s")
        #expect(release.isUpdate(for: "0.3.5"))
        #expect(!release.isUpdate(for: "0.3.6"))
        #expect(!release.isUpdate(for: nil))
    }
}
