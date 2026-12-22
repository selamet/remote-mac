import Foundation
import Testing
@testable import RemoteKit

@Suite struct L10nTests {
    /// A folder laid out like an app bundle's resources, with one table per language.
    private func bundle(_ tables: [String: String]) throws -> Bundle {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString).bundle")
        for (language, table) in tables {
            let folder = root.appendingPathComponent("\(language).lproj")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try table.write(to: folder.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        }
        return try #require(Bundle(url: root))
    }

    @Test func aPlainTextIsItsOwnKey() {
        let key: L10nKey = "Connect"
        #expect(key.key == "Connect")
        #expect(key.arguments.isEmpty)
    }

    @Test func whatIsPutIntoATextBecomesAPlaceholder() {
        let name = "iPad", count = 3
        let key: L10nKey = "\(name) connected, \(count) devices"
        #expect(key.key == "%@ connected, %@ devices")
        #expect(key.arguments == ["iPad", "3"])
    }

    @Test func aPercentSignInATextWithPlaceholdersIsKeptAsIs() {
        let key: L10nKey = "percent \(40)%"
        #expect(key.key == "percent %@%%")
    }

    @Test func aTextWithoutATranslationStaysAsWritten() throws {
        let texts = L10n(resources: try bundle(["de": "\"Connect\" = \"Verbinden\";"]), language: "de")
        #expect(texts.text("Save") == "Save")
        #expect(texts.text("\(2) devices, %50") == "2 devices, %50")
    }

    @Test func aTextIsShownInTheChosenLanguage() throws {
        let resources = try bundle(["tr": "\"Connect\" = \"Bağlan\";", "de": "\"Connect\" = \"Verbinden\";"])
        #expect(L10n(resources: resources, language: "tr").text("Connect") == "Bağlan")
        #expect(L10n(resources: resources, language: "de").text("Connect") == "Verbinden")
    }

    @Test func aTranslationMayPutWhatIsFilledInInAnotherOrder() throws {
        let resources = try bundle(["tr": "\"%@ connected %@\" = \"%2$@ %1$@ bağlandı\";"])
        let device = "iPad", when = "bugün"
        #expect(L10n(resources: resources, language: "tr").text("\(device) connected \(when)") == "bugün iPad bağlandı")
    }

    @Test func aTextThatIsNotKnownUntilItRunsIsLookedUpToo() throws {
        let texts = L10n(resources: try bundle(["de": "\"Connect\" = \"Verbinden\";"]), language: "de")
        #expect(texts.text(dynamic: "Connect") == "Verbinden")
        #expect(texts.text(dynamic: "Selamet's Mac") == "Selamet's Mac")
    }

    @Test func theLanguageOfTheDeviceIsUsedWhenItIsOffered() {
        #expect(L10n.best(for: ["de-AT", "en-US"], among: ["en", "tr", "de"]) == "de")
        #expect(L10n.best(for: ["pt-PT"], among: ["en", "pt-BR"]) == "pt-BR")
        #expect(L10n.best(for: ["zh-Hans-CN"], among: ["en", "zh-Hans"]) == "zh-Hans")
    }

    @Test func englishIsUsedWhenTheDevicesLanguageIsNotOffered() {
        #expect(L10n.best(for: ["fi-FI"], among: ["en", "tr", "de"]) == "en")
    }

    @Test func aChoiceThatIsNotOfferedFallsBackToTheDevicesLanguage() {
        #expect(L10n.resolve(choice: "xx", preferred: ["tr-TR"], among: ["en", "tr"]) == "tr")
        #expect(L10n.resolve(choice: "en", preferred: ["tr-TR"], among: ["en", "tr"]) == "en")
        #expect(L10n.resolve(choice: nil, preferred: ["tr-TR"], among: ["en", "tr"]) == "tr")
    }

    @Test func withoutAnyTablesTheTextsStayAsWritten() {
        // How the package runs from the command line and in tests: no bundle resources at all.
        let texts = L10n(resources: Bundle(for: BundleToken.self), language: "en")
        #expect(texts.text("Connect") == "Connect")
    }
}

private final class BundleToken {}
