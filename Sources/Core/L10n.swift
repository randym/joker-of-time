import Foundation

enum L10n {
    private static let bundle: Bundle = {
        let main = Bundle.main
        let code = resolvedLanguageCode()
        guard let url = main.url(forResource: code, withExtension: "lproj"),
              let b = Bundle(url: url) else {
            return main
        }
        return b
    }()

    /// A local build's LOCALE first, the developer's override; then the language Settings saved, which honours the
    /// app's own AppleLanguages under Follow system, as the screenshot script sets it.
    private static func resolvedLanguageCode() -> String {
        if AppEnvironment.isLocal,
           let envLocale = ProcessInfo.processInfo.environment["LOCALE"]?.trimmingCharacters(in: .whitespaces).lowercased(),
           !envLocale.isEmpty {
            let two = String(envLocale.prefix(2))
            if two == "ja" || two == "en" { return two }
        }
        return AppSettings.shared.language.localization(preferredLanguages: Locale.preferredLanguages)
    }

    static func string(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: bundle, value: key, comment: "")
    }

    static func string(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), arguments: arguments)
    }
}
