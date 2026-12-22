import Foundation
import Testing
@testable import RemoteKit

/// The tables in `Localization/` against the texts the code looks up.
@Suite struct LocalizationTablesTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every text passed to `L("…")` or `LKey("…")`, as the key a table carries.
    private static func keysInCode() throws -> Set<String> {
        let hole = #"\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)"#
        let call = try NSRegularExpression(pattern: #"\bL(?:Key)?\("((?:[^"\\\n]|"# + hole + #"|\\.)*)"\)"#)
        let holes = try NSRegularExpression(pattern: hole)
        var keys: Set<String> = []
        for folder in ["Sources", "ios/App"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift" else { continue }
                let source = try String(contentsOf: file, encoding: .utf8)
                for match in call.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    var text = String(source[Range(match.range(at: 1), in: source)!])
                    let range = NSRange(text.startIndex..., in: text)
                    if holes.firstMatch(in: text, range: range) != nil {
                        // What is filled in becomes %@; a percent sign written out is doubled.
                        let marked = holes.stringByReplacingMatches(in: text, range: range, withTemplate: "\u{1}")
                        text = marked.replacingOccurrences(of: "%", with: "%%").replacingOccurrences(of: "\u{1}", with: "%@")
                    }
                    keys.insert(text.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\""))
                }
            }
        }
        return keys
    }

    private static func table(_ language: String, _ name: String = "Localizable") throws -> [String: String] {
        let file = root.appendingPathComponent("Localization/\(language).lproj/\(name).strings")
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        return try #require(list as? [String: String])
    }

    private static func placeholders(_ text: String) -> Int {
        (try? NSRegularExpression(pattern: #"%(?:\d\$)?@"#))?
            .numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) ?? 0
    }

    @Test func theCodeLooksUpAReasonableNumberOfTexts() throws {
        // Guards the scan itself: an empty result would make every other check pass.
        #expect(try Self.keysInCode().count > 250)
    }

    @Test(arguments: L10n.languages.map(\.code))
    func everyTextTheCodeLooksUpIsTranslated(language: String) throws {
        let table = try Self.table(language)
        let missing = try Self.keysInCode().subtracting(table.keys)
        #expect(missing.isEmpty, "\(language) lacks: \(missing.sorted().prefix(5))")
    }

    @Test(arguments: L10n.languages.map(\.code))
    func noTableCarriesATextTheCodeNoLongerUses(language: String) throws {
        let unused = Set(try Self.table(language).keys).subtracting(try Self.keysInCode())
        #expect(unused.isEmpty, "\(language) has unused: \(unused.sorted().prefix(5))")
    }

    @Test(arguments: L10n.languages.map(\.code))
    func aTranslationFillsInAsManyThingsAsItsSource(language: String) throws {
        for (key, value) in try Self.table(language) {
            #expect(Self.placeholders(key) == Self.placeholders(value), "\(language): \(key)")
            #expect(!value.isEmpty, "\(language): \(key)")
        }
    }

    @Test(arguments: L10n.languages.map(\.code))
    func whatTheSystemAsksPermissionWithIsTranslated(language: String) throws {
        let table = try Self.table(language, "InfoPlist")
        #expect(Set(table.keys) == ["NSCameraUsageDescription", "NSLocalNetworkUsageDescription", "NSScreenCaptureUsageDescription"])
    }

    @Test func theEnglishTableIsTheTextAsWritten() throws {
        for (key, value) in try Self.table("en") { #expect(key == value) }
    }

    @Test func noKeyIsWrittenInTurkish() throws {
        let turkish = CharacterSet(charactersIn: "çğıöşüÇĞİÖŞÜ")
        for key in try Self.table("en").keys { #expect(key.rangeOfCharacter(from: turkish) == nil, "\(key)") }
    }
}
