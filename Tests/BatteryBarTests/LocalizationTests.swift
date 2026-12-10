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
        XCTAssertEqual(L10n.preferredLanguage(in: ["eo"]), "en")
        XCTAssertEqual(L10n.preferredLanguage(in: ["eo", "es-MX"]), "es")
    }

    func testEveryLanguageContainsAllSourceKeysAndMatchingPlaceholders() throws {
        let english = try strings(language: "en")
        XCTAssertEqual(L10n.supportedLanguageCodes.count, 10)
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
                XCTAssertEqual(placeholders(in: source), placeholders(in: value), "\(language): \(key)")
            }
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

    private func placeholders(in value: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: #"%(?:\d+\$)?[@d]"#)
        let range = NSRange(value.startIndex..., in: value)
        return expression.matches(in: value, range: range).map {
            String((value as NSString).substring(with: $0.range).suffix(1))
        }.sorted()
    }
}
