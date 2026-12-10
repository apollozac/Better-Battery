import Foundation
import XCTest
@testable import BatteryBar

final class LocalizationTests: XCTestCase {
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private var resourcesURL: URL {
        repositoryRoot.appendingPathComponent("Resources/Localization", isDirectory: true)
    }

    func testPreferredLanguageUsesRegionalFallbackAndEnglishForUnsupportedLanguage() {
        XCTAssertEqual(L10n.preferredLanguage(in: ["de-DE"]), "de")
        XCTAssertEqual(L10n.preferredLanguage(in: ["fr-CA"]), "fr")
        XCTAssertEqual(L10n.preferredLanguage(in: ["ja-JP"]), "ja")
        XCTAssertEqual(L10n.preferredLanguage(in: ["pt-BR"]), "pt-BR")
        for (region, expected) in [
            ("zh-TW", "zh-Hant"), ("zh-HK", "zh-Hant"),
            ("zh-Hant-TW", "zh-Hant"), ("zh-Hans-CN", "zh-Hans"),
            ("nl-NL", "nl"), ("nl-BE", "nl"), ("pl-PL", "pl"),
            ("tr-TR", "tr"), ("uk-UA", "uk"), ("id-ID", "id"),
            ("vi-VN", "vi"), ("hi-IN", "hi"), ("th-TH", "th")
        ] {
            XCTAssertEqual(L10n.preferredLanguage(in: [region]), expected, region)
        }
        XCTAssertEqual(L10n.preferredLanguage(in: ["eo"]), "en")
        XCTAssertEqual(L10n.preferredLanguage(in: ["eo", "es-MX"]), "es")
    }

    func testEveryLanguageContainsAllSourceKeysAndMatchingPlaceholders() throws {
        let english = try strings(language: "en")
        XCTAssertEqual(L10n.supportedLanguageCodes.count, 19)
        XCTAssertEqual(Set(L10n.supportedLanguageCodes).count, L10n.supportedLanguageCodes.count)
        let folders = try FileManager.default.contentsOfDirectory(at: resourcesURL, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "lproj" }.map { $0.deletingPathExtension().lastPathComponent }
        XCTAssertEqual(Set(folders), Set(L10n.supportedLanguageCodes))
        XCTAssertGreaterThan(english.count, 100)
        for language in L10n.supportedLanguageCodes {
            let translated = try strings(language: language)
            XCTAssertEqual(Set(translated.keys), Set(english.keys), "Missing or extra keys in \(language)")
            for (key, source) in english {
                let value = try XCTUnwrap(translated[key], "\(language): \(key)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertEqual(try formatSignature(in: source), try formatSignature(in: value), "\(language): \(key)")
            }
        }
    }

    func testCatalogsHaveUniqueKeysAndPreserveParagraphsWithoutInvalidCharacters() throws {
        let english = try strings(language: "en")
        let keyExpression = try NSRegularExpression(pattern: #"^\h*"((?:\\.|[^"\\])*)"\h*="#,
                                                     options: .anchorsMatchLines)
        var invalidCharacters = CharacterSet.controlCharacters
        invalidCharacters.remove(charactersIn: "\n")
        invalidCharacters.insert(charactersIn: "\u{FFFD}")
        for language in L10n.supportedLanguageCodes {
            let url = resourcesURL.appendingPathComponent("\(language).lproj/Localizable.strings")
            let source = try String(contentsOf: url, encoding: .utf8)
            let keys = try keyExpression.matches(in: source, range: NSRange(source.startIndex..., in: source)).map { match in
                let encoded = (source as NSString).substring(with: match.range(at: 1))
                return try XCTUnwrap((JSONSerialization.jsonObject(with: Data(("[\"" + encoded + "\"]").utf8)) as? [String])?.first)
            }
            // PropertyListSerialization alone silently collapses duplicate keys.
            XCTAssertEqual(keys.count, Set(keys).count, "Duplicate catalog key: \(language)")
            let catalog = try strings(language: language)
            XCTAssertEqual(keys.count, catalog.count, "Unrecognized catalog entry: \(language)")
            for (key, value) in catalog {
                XCTAssertNil(value.rangeOfCharacter(from: invalidCharacters), "Invalid character: \(language): \(key)")
                XCTAssertEqual(value.filter { $0 == "\n" }.count, english[key]?.filter { $0 == "\n" }.count,
                               "Paragraph breaks: \(language): \(key)")
                XCTAssertEqual(value.components(separatedBy: "\n\n").count,
                               english[key]?.components(separatedBy: "\n\n").count,
                               "Paragraph grouping: \(language): \(key)")
            }
        }
    }

    func testEveryParameterizedTranslationFormatsEveryArgument() throws {
        let english = try strings(language: "en")
        for language in L10n.supportedLanguageCodes {
            let catalog = try strings(language: language)
            for (key, source) in english {
                let signature = try formatSignature(in: source)
                guard !signature.arguments.isEmpty else { continue }
                let value = try XCTUnwrap(catalog[key])
                // Validate before invoking printf so a bad translation cannot
                // turn this regression test into an unsafe vararg call.
                XCTAssertEqual(try formatSignature(in: value), signature)
                guard try formatSignature(in: value) == signature else { continue }
                let arguments: [CVarArg] = signature.arguments.enumerated().map { index, type in
                    type == "d" ? (37 + index) as CVarArg : "__ARGUMENT_\(index)__" as CVarArg
                }
                let formatted = L10n.translate(key, language: language, resourcesURL: resourcesURL, arguments: arguments)
                for (index, type) in signature.arguments.enumerated() {
                    XCTAssertTrue(formatted.contains(type == "d" ? String(37 + index) : "__ARGUMENT_\(index)__"),
                                  "Lost argument \(index): \(language): \(key)")
                }
                XCTAssertEqual(formatted.filter { $0 == "%" }.count, signature.literalPercents,
                               "Escaped percent: \(language): \(key)")
            }
        }
    }

    func testFormatValidationRejectsUnsafeOrAmbiguousTranslations() throws {
        XCTAssertEqual(try formatSignature(in: "%d — %@%%"), try formatSignature(in: "%2$@ — %1$d%%"))
        XCTAssertNotEqual(try formatSignature(in: "%d — %@"), try formatSignature(in: "%@ — %d"))
        for invalid in ["%d %", "%s", "%1$d %@", "%2$d", "%1$d %1$d", "%0$d"] {
            XCTAssertThrowsError(try formatSignature(in: invalid), invalid)
        }
        // No-argument catalog values contain ordinary, unescaped percentages.
        XCTAssertEqual(try formatSignature(in: "Start at 5%"), FormatSignature(arguments: [], literalPercents: 0))
    }

    func testPercentageFormattingRespectsLanguageConvention() {
        XCTAssertEqual(L10n.percentage(54, language: "en"), "54%")
        XCTAssertEqual(L10n.percentage(54, language: "tr"), "%54")
        for language in ["de", "es", "fr", "ru"] {
            let result = L10n.percentage(54, language: language)
            XCTAssertTrue(result.hasPrefix("54"), language)
            XCTAssertTrue(result.hasSuffix("%"), language)
            XCTAssertTrue(result.contains(where: \.isWhitespace), language)
        }
        for language in L10n.supportedLanguageCodes {
            XCTAssertEqual(L10n.percentage(54, hidesPercentSymbol: true, language: language), "54", language)
            for level in [0, 1, 9, 10, 99, 100] {
                let title = L10n.percentage(level, language: language)
                XCTAssertEqual(title.filter(\.isNumber), String(level), language)
                XCTAssertEqual(title.filter { $0 == "%" }.count, 1, language)
            }
        }
    }

    func testFormattingLocaleUsesAppLanguageAndRetainsRegionalPreferences() {
        let region = Locale(identifier: "en_US@calendar=gregorian")
        let chinese = L10n.formattingLocale(for: "zh-Hant", regionalLocale: region)
        let components = NSLocale.components(fromLocaleIdentifier: chinese.identifier)
        XCTAssertEqual(components[NSLocale.Key.languageCode.rawValue], "zh")
        XCTAssertEqual(components[NSLocale.Key.scriptCode.rawValue], "Hant")
        XCTAssertEqual(components[NSLocale.Key.countryCode.rawValue], "US")
        XCTAssertEqual(chinese.calendar.identifier, .gregorian)

        let date = Date(timeIntervalSince1970: 1_704_153_600)
        let english = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(region))
        for language in ["hi", "th", "ja", "ru", "zh-Hant"] {
            let locale = L10n.formattingLocale(for: language, regionalLocale: region)
            let formatted = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
            XCTAssertNotEqual(formatted, english, language)
            XCTAssertEqual(NSLocale.components(fromLocaleIdentifier: locale.identifier)[NSLocale.Key.countryCode.rawValue], "US")
        }
    }

    func testBundleLanguageDeclarationsMatchAvailableCatalogs() throws {
        for path in ["Resources/Info.plist", "AppStore/AppStore-Info.plist"] {
            let data = try Data(contentsOf: repositoryRoot.appendingPathComponent(path))
            let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let languages = try XCTUnwrap(info["CFBundleLocalizations"] as? [String])
            XCTAssertEqual(Set(languages), Set(L10n.supportedLanguageCodes), path)
            XCTAssertEqual(languages.count, L10n.supportedLanguageCodes.count, path)
            XCTAssertEqual(info["CFBundleDevelopmentRegion"] as? String, "en", path)
        }
    }

    func testExplicitLanguageLoadsBundledTranslationAndFormatsArguments() throws {
        for language in L10n.supportedLanguageCodes {
            let dictionary = try strings(language: language)
            XCTAssertEqual(L10n.translate("Battery", language: language, resourcesURL: resourcesURL), dictionary["Battery"])
            let result = L10n.translate("Battery Reached %d%%", language: language, resourcesURL: resourcesURL, arguments: [42])
            XCTAssertTrue(result.contains("42"), language)
            XCTAssertTrue(result.contains("%"), language)
            XCTAssertFalse(result.contains("%d"), language)
            XCTAssertEqual(L10n.translate("1% Battery", language: language, resourcesURL: resourcesURL), dictionary["1% Battery"])
        }
    }

    func testUntranslatedKeyFallsBackToSourceAndUnsupportedLanguageUsesEnglish() {
        XCTAssertEqual(L10n.translate("A future label", language: "de", resourcesURL: resourcesURL), "A future label")
        XCTAssertEqual(L10n.translate("Battery", language: "eo", resourcesURL: resourcesURL), "Battery")
        XCTAssertEqual(L10n.translate("Version %@", language: "eo", resourcesURL: resourcesURL, arguments: ["1.7.3"]), "Version 1.7.3")
    }

    /// The build gate starts a fresh XCTest process for each language (the
    /// production language/bundle are deliberately resolved only once).
    func testActiveConfigurationStringsMatchRequestedCatalog() throws {
        let requested = ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_LANGUAGE"]
        if let requested { XCTAssertEqual(L10n.currentLanguageCode, requested) }
        for language in requested.map({ [$0] }) ?? L10n.supportedLanguageCodes {
            let catalog = try strings(language: language)
            for key in ["Suggested configurations", "Configure manually", "Preset", "On Battery",
                        "Charging", "Icon position", "Show percent symbol",
                        "Number Left · Reversed", "Number Right · Reversed"] {
                let value = requested == nil ? L10n.translate(key, language: language, resourcesURL: resourcesURL) : L10n.tr(key)
                XCTAssertEqual(value, try XCTUnwrap(catalog[key]), "\(language): \(key)")
            }
            XCTAssertNotEqual(catalog["Number Left · Reversed"], catalog["Number Right · Reversed"])
            for (key, argumentKey) in [("Live • %@", "On Battery"), ("Current: %@", "Number Left · Reversed"),
                                       ("Current: %@", "Number Right · Reversed")] {
                let format = try XCTUnwrap(catalog[key])
                let argument = try XCTUnwrap(catalog[argumentKey])
                let expected = String(format: format, locale: Locale(identifier: language), argument)
                let value = requested == nil ? L10n.translate(key, language: language, resourcesURL: resourcesURL, arguments: [argument]) : L10n.tr(key, argument)
                XCTAssertEqual(value, expected)
                XCTAssertTrue(value.contains(argument))
            }
        }
    }

    func testLiteralTranslationKeysAreInEnglishCatalog() throws {
        let english = try strings(language: "en")
        let sources = repositoryRoot.appendingPathComponent("Sources/BatteryBar")
        let expression = try NSRegularExpression(pattern: #"(?:L10n\.tr|SettingsVisuals\.(?:heading|row|label))\("((?:\\.|[^"\\])*)""#)
        for url in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            for match in expression.matches(in: source, range: range) {
                let encoded = (source as NSString).substring(with: match.range(at: 1))
                // Translation keys are ordinary Swift strings, using the same
                // quote/newline escapes supported by JSON.
                let data = Data(("[\"" + encoded + "\"]").utf8)
                let key = try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String])?.first)
                XCTAssertNotNil(english[key], "Missing source key in \(url.lastPathComponent): \(key)")
            }
        }
    }

    private func strings(language: String) throws -> [String: String] {
        let data = try Data(contentsOf: resourcesURL.appendingPathComponent("\(language).lproj/Localizable.strings"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    private struct FormatSignature: Equatable {
        var arguments: [String]
        var literalPercents: Int
    }

    private enum FormatError: Error { case invalid }

    private func formatSignature(in value: String) throws -> FormatSignature {
        let expression = try NSRegularExpression(pattern: #"%(?:(\d+)\$)?([@d])|%%"#)
        let range = NSRange(value.startIndex..., in: value)
        let matches = expression.matches(in: value, range: range)
        let arguments = matches.filter { (value as NSString).substring(with: $0.range) != "%%" }
        guard !arguments.isEmpty else {
            // A conversion-like token is never a literal percentage. Plain
            // "5%" in a no-argument label is intentional and remains untouched.
            let unsupported = try NSRegularExpression(pattern: #"%(?:\d+\$)?[A-Za-z@]"#)
            guard unsupported.firstMatch(in: value, range: range) == nil else { throw FormatError.invalid }
            return FormatSignature(arguments: [], literalPercents: 0)
        }
        let remainder = expression.stringByReplacingMatches(in: value, range: range, withTemplate: "")
        guard !remainder.contains("%") else { throw FormatError.invalid }
        let positioned = arguments.filter { $0.range(at: 1).location != NSNotFound }
        guard positioned.isEmpty || positioned.count == arguments.count else { throw FormatError.invalid }
        var types: [Int: String] = [:]
        for (index, match) in arguments.enumerated() {
            let position = positioned.isEmpty ? index + 1 : Int((value as NSString).substring(with: match.range(at: 1))) ?? 0
            guard position > 0, position <= arguments.count, types[position] == nil else { throw FormatError.invalid }
            types[position] = (value as NSString).substring(with: match.range(at: 2))
        }
        return FormatSignature(arguments: (1...arguments.count).compactMap { types[$0] },
                               literalPercents: matches.count - arguments.count)
    }
}
