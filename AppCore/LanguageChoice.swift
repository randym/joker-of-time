import Foundation

/// The language Settings saves for the app: the OS's, or one of the two the app has.
public enum LanguageChoice: String, CaseIterable {
    case followSystem = "system"
    case english = "en"
    case japanese = "ja"

    /// The localization the app loads, "en" or "ja": the one chosen; under Follow system the first of the OS's
    /// preferred languages the app has, matched by its language before any region or script, else English.
    public func localization(preferredLanguages: [String]) -> String {
        guard self == .followSystem else { return rawValue }
        let localizations = [Self.english.rawValue, Self.japanese.rawValue]
        let languages = preferredLanguages.map { tag in String(tag.prefix { $0 != "-" && $0 != "_" }) }
        return languages.first { localizations.contains($0) } ?? Self.english.rawValue
    }
}
