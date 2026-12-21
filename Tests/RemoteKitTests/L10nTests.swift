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
        let key: L10nKey = "Bağlan"
        #expect(key.key == "Bağlan")
        #expect(key.arguments.isEmpty)
    }

    @Test func whatIsPutIntoATextBecomesAPlaceholder() {
        let name = "iPad", count = 3
        let key: L10nKey = "\(name) bağlandı, \(count) cihaz"
        #expect(key.key == "%@ bağlandı, %@ cihaz")
        #expect(key.arguments == ["iPad", "3"])
    }

    @Test func aPercentSignInATextWithPlaceholdersIsKeptAsIs() {
        let key: L10nKey = "yüzde \(40)%"
        #expect(key.key == "yüzde %@%%")
    }

    @Test func aTextWithoutATranslationStaysAsWritten() throws {
        let texts = L10n(resources: try bundle(["en": "\"Bağlan\" = \"Connect\";"]), language: "en")
        #expect(texts.text("Kaydet") == "Kaydet")
        #expect(texts.text("\(2) cihaz, %50") == "2 cihaz, %50")
    }

    @Test func aTextIsShownInTheChosenLanguage() throws {
        let resources = try bundle(["en": "\"Bağlan\" = \"Connect\";", "de": "\"Bağlan\" = \"Verbinden\";"])
        #expect(L10n(resources: resources, language: "en").text("Bağlan") == "Connect")
        #expect(L10n(resources: resources, language: "de").text("Bağlan") == "Verbinden")
    }

    @Test func aTranslationMayPutWhatIsFilledInInAnotherOrder() throws {
        let resources = try bundle(["en": "\"%@ cihazı %@ bağlandı\" = \"Connected %2$@: %1$@\";"])
        let device = "iPad", when = "today"
        #expect(L10n(resources: resources, language: "en").text("\(device) cihazı \(when) bağlandı") == "Connected today: iPad")
    }

    @Test func aTextThatIsNotKnownUntilItRunsIsLookedUpToo() throws {
        let texts = L10n(resources: try bundle(["en": "\"Bağlan\" = \"Connect\";"]), language: "en")
        #expect(texts.text(dynamic: "Bağlan") == "Connect")
        #expect(texts.text(dynamic: "Selamet'in Mac'i") == "Selamet'in Mac'i")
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
        #expect(texts.text("Bağlan") == "Bağlan")
    }
}

private final class BundleToken {}
