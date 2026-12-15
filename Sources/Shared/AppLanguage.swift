import Foundation

/// The interface language. All interface text lives in `Resources/<code>.lproj/Localizable.strings`,
/// keyed by its English wording. Adding a language means adding one such folder. Apart from English,
/// the language of the keys, nothing in the code names a particular language.
struct AppLanguage: RawRepresentable, Hashable {
    /// An .lproj name such as "en" or "zh-Hans". Empty follows the system.
    let rawValue: String

    init(rawValue: String) {
        // Builds before 0.1 (2) stored these names.
        switch rawValue {
        case "system": self.rawValue = ""
        case "english": self.rawValue = "en"
        case "chinese": self.rawValue = "zh-Hans"
        default: self.rawValue = rawValue
        }
    }

    static let key = "interfaceLanguage"
    static let system = AppLanguage(rawValue: "")
    static let fallback = "en"
    static let english = AppLanguage(rawValue: fallback)

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "")
    }

    /// Languages the app ships, one per .lproj folder, English first.
    static let available: [String] = {
        let codes = Bundle.main.localizations.filter { $0 != "Base" }
        return codes.contains(fallback) ? [fallback] + codes.filter { $0 != fallback }.sorted() : codes.sorted()
    }()

    /// The language actually shown: the chosen one, or the first system language the app ships, else English.
    var identifier: String {
        if Self.available.contains(rawValue) { return rawValue }
        for preferred in Locale.preferredLanguages {
            if let match = Bundle.preferredLocalizations(from: Self.available, forPreferences: [preferred]).first,
               Locale(identifier: match).language.languageCode == Locale(identifier: preferred).language.languageCode {
                return match
            }
        }
        return Self.fallback
    }

    var locale: Locale { Locale(identifier: identifier) }

    /// A language's name in that language, for the language picker.
    static func name(_ code: String) -> String {
        let locale = Locale(identifier: code)
        return locale.localizedString(forIdentifier: code).map { $0.prefix(1).uppercased(with: locale) + $0.dropFirst() } ?? code
    }

    /// The text for an English key. Missing translations fall back to English.
    func text(_ key: String) -> String {
        let english = Self.bundles[Self.fallback]?.localizedString(forKey: key, value: key, table: nil) ?? key
        let code = identifier
        guard code != Self.fallback, let bundle = Self.bundles[code] else { return english }
        return bundle.localizedString(forKey: key, value: english, table: nil)
    }

    /// Text with values filled in. Keys mark values with printf specifiers (%@ for text, %ld for whole numbers);
    /// a translation may reorder them as %1$@, %2$ld.
    func format(_ key: String, _ values: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: values)
    }

    private static let bundles: [String: Bundle] = Dictionary(uniqueKeysWithValues: available.compactMap { code in
        Bundle.main.url(forResource: code, withExtension: "lproj").flatMap(Bundle.init(url:)).map { (code, $0) }
    })

    static var calendar: Calendar {
        var calendar = AppCalendar.current
        calendar.locale = current.locale
        return calendar
    }
}
