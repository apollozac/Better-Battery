import Foundation

/// Bundled translations only: resolved once, with no timers or network work.
enum L10n {
    static let supportedLanguageCodes = ["en", "de", "es", "fr", "it", "pt-BR", "ja", "ko", "zh-Hans", "ru"]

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

    static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        let format = currentBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? format : String(
            format: format,
            locale: Locale(identifier: currentLanguageCode),
            arguments: arguments
        )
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
