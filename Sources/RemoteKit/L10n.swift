import Combine
import Foundation

/// A text as it is written in the code, in English, with what is filled in at run time set aside.
/// The written text is the key translations are looked up by.
public struct L10nKey: ExpressibleByStringInterpolation, Sendable {
    public let key: String
    public let arguments: [String]

    public init(stringLiteral value: String) {
        key = value
        arguments = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var key = ""
        var arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            key += literal.replacingOccurrences(of: "%", with: "%%")
        }

        public mutating func appendInterpolation<Value>(_ value: Value) {
            key += "%@"
            arguments.append(String(describing: value))
        }
    }
}

/// The texts of one language, read from the `<language>.lproj` folders an app carries.
public struct L10n: @unchecked Sendable {
    /// The languages the apps are translated into, with the name each calls itself.
    public static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("tr", "Türkçe"), ("de", "Deutsch"), ("es", "Español"), ("fr", "Français"),
        ("it", "Italiano"), ("pt-BR", "Português (Brasil)"), ("ru", "Русский"), ("ja", "日本語"),
        ("ko", "한국어"), ("zh-Hans", "简体中文"),
    ]

    public let language: String
    private let table: Bundle?

    public init(resources: Bundle, language: String) {
        self.language = language
        table = resources.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    public var locale: Locale { Locale(identifier: language) }

    public func text(_ text: L10nKey) -> String {
        let format = table?.localizedString(forKey: text.key, value: text.key, table: nil) ?? text.key
        guard !text.arguments.isEmpty else { return format }
        return String(format: format, arguments: text.arguments)
    }

    /// For a text that is only known at run time, such as a message kept in a model.
    public func text(dynamic text: String) -> String {
        table?.localizedString(forKey: text, value: text, table: nil) ?? text
    }

    /// The offered language closest to what the device prefers; English when none is.
    public static func best(for preferred: [String], among offered: [String]) -> String {
        for wanted in preferred {
            if let exact = offered.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }) { return exact }
            let parts = wanted.split(separator: "-").map(String.init)
            // "zh-Hans-CN" is tried as "zh-Hans" before plain "zh".
            for length in stride(from: parts.count - 1, to: 0, by: -1) {
                let shorter = parts.prefix(length).joined(separator: "-")
                if let match = offered.first(where: { $0.caseInsensitiveCompare(shorter) == .orderedSame }) { return match }
            }
            if let sameLanguage = offered.first(where: { $0.split(separator: "-").first.map(String.init) == parts.first }) {
                return sameLanguage
            }
        }
        return "en"
    }

    public static func resolve(choice: String?, preferred: [String], among offered: [String]) -> String {
        if let choice, offered.contains(choice) { return choice }
        return best(for: preferred, among: offered)
    }

    // MARK: The language in use

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: L10n?

    /// The texts in the language in use.
    public static var current: L10n {
        get {
            lock.lock(); defer { lock.unlock() }
            if let stored { return stored }
            let made = L10n(resources: .main, language: resolve(
                choice: UserDefaults.standard.string(forKey: AppLanguage.defaultsKey),
                preferred: Locale.preferredLanguages, among: languages.map(\.code)))
            stored = made
            return made
        }
        set {
            lock.lock(); defer { lock.unlock() }
            stored = newValue
        }
    }
}

/// The language picked in the settings. Views that watch it are drawn again when it changes.
@MainActor
public final class AppLanguage: ObservableObject {
    public static let shared = AppLanguage()
    nonisolated static let defaultsKey = "language"

    /// A language code, or nil to follow the device.
    @Published public var choice: String? {
        didSet {
            UserDefaults.standard.set(choice, forKey: Self.defaultsKey)
            L10n.current = L10n(resources: .main, language: L10n.resolve(
                choice: choice, preferred: Locale.preferredLanguages, among: L10n.languages.map(\.code)))
        }
    }

    /// The language in use, for redrawing and for dates.
    public var code: String { L10n.current.language }
    public var locale: Locale { L10n.current.locale }

    private init() {
        choice = UserDefaults.standard.string(forKey: Self.defaultsKey)
    }
}

/// The text in the language in use.
public func L(_ text: L10nKey) -> String { L10n.current.text(text) }

/// Marks a text to be translated later, when it is shown; until then it stays in English. The tables and their
/// tests find its texts the same way as those passed to `L`.
public func LKey(_ text: L10nKey) -> L10nKey { text }
