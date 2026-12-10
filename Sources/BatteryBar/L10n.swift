import Foundation

/// Bundled translations only: resolved once, with no timers or network work.
enum L10n {
    static let supportedLanguageCodes = [
        "en", "de", "es", "fr", "it", "pt-BR", "ja", "ko", "zh-Hans", "ru",
        "zh-Hant", "nl", "pl", "tr", "uk", "id", "vi", "hi", "th"
    ]

    static let currentLanguageCode: String = {
#if DEBUG
        if let previewLanguage = ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_LANGUAGE"],
           supportedLanguageCodes.contains(previewLanguage) {
            return previewLanguage
        }
#endif
        return preferredLanguage(in: Locale.preferredLanguages)
    }()

    private static let resourcesURL: URL? = {
#if DEBUG
        // Deterministic offscreen UI previews run in XCTest's bundle, not the
        // app bundle. This opt-in test hook never changes user preferences.
        if let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_LOCALIZATION_RESOURCES"],
           path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
#endif
        return Bundle.main.resourceURL
    }()
    private static let currentBundle = localizationBundle(
        language: currentLanguageCode,
        resourcesURL: resourcesURL
    )

    static let formattingLocale = formattingLocale(for: currentLanguageCode, regionalLocale: .current)

    /// App-specific language and script, with the user's region and calendar
    /// preferences retained. This also keeps offscreen localization previews
    /// from mixing translated labels with English dates.
    static func formattingLocale(for language: String, regionalLocale: Locale) -> Locale {
        var components = NSLocale.components(fromLocaleIdentifier: regionalLocale.identifier)
        let translated = NSLocale.components(fromLocaleIdentifier: language)
        for key in [NSLocale.Key.languageCode.rawValue, NSLocale.Key.scriptCode.rawValue] {
            components[key] = translated[key]
        }
        return Locale(identifier: NSLocale.localeIdentifier(fromComponents: components))
    }

    static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        let format = currentBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? format : String(
            format: format,
            locale: Locale(identifier: currentLanguageCode),
            arguments: arguments
        )
    }

    /// Keep percent placement and spacing consistent in the menu bar and
    /// settings (for example, Turkish uses %54, while French uses 54 %).
    /// Format styles are value types; this adds no polling or background work.
    static func percentage(_ value: Int, hidesPercentSymbol: Bool = false,
                           language: String = currentLanguageCode) -> String {
        let locale = Locale(identifier: language)
        if hidesPercentSymbol {
            return value.formatted(.number.grouping(.never).locale(locale))
        }
        return (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    static var percentSymbolPrecedesNumber: Bool {
        percentage(1).first == "%"
    }

    static func preferredLanguage(in preferences: [String]) -> String {
        Bundle.preferredLocalizations(from: supportedLanguageCodes, forPreferences: preferences).first ?? "en"
    }

    /// Explicit language and resource root make translations testable without
    /// changing the user's preferred language or restarting the app.
    static func translate(
        _ key: String,
        language: String,
        resourcesURL: URL,
        arguments: [CVarArg] = []
    ) -> String {
        let code = preferredLanguage(in: [language])
        let bundle = localizationBundle(language: code, resourcesURL: resourcesURL)
        let format = bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? format : String(format: format, locale: Locale(identifier: code), arguments: arguments)
    }

    private static func localizationBundle(language: String, resourcesURL: URL?) -> Bundle? {
        guard let resourcesURL else { return nil }
        for code in [language, "en"] {
            if let bundle = Bundle(url: resourcesURL.appendingPathComponent("\(code).lproj", isDirectory: true)) {
                return bundle
            }
        }
        return nil
    }
}
