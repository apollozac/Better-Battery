import AppKit
import XCTest
@testable import BatteryBar

private final class TestUpdater: NSObject {
    @objc dynamic var canCheckForUpdates = true
    var checks = 0
    @objc func checkForUpdates(_ sender: Any?) { checks += 1 }
}

final class BatteryAppearanceTests: XCTestCase {
    func testAppearancePreferencesAreOptInAndPersist() {
        let defaults = UserDefaults.standard
        let keys = ["PercentageTextStyle", "ReverseBattery"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, original) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        keys.forEach { defaults.removeObject(forKey: $0) }
        XCTAssertEqual(AppPreferences.percentageTextStyle, .readable)
        XCTAssertFalse(AppPreferences.reverseBattery)
        defaults.set("unknown-future-style", forKey: keys[0])
        XCTAssertEqual(AppPreferences.percentageTextStyle, .readable)
        AppPreferences.percentageTextStyle = .compact
        AppPreferences.reverseBattery = true
        XCTAssertEqual(AppPreferences.percentageTextStyle, .compact)
        XCTAssertTrue(AppPreferences.reverseBattery)
        XCTAssertEqual(defaults.string(forKey: keys[0]), "compact")
        XCTAssertTrue(defaults.bool(forKey: keys[1]))
    }

    @MainActor
    func testCompactUsesSmallerMonospacedDigitsAndStandardBaseline() {
        let regular = BatteryStatusController.percentageFont
        let compact = BatteryStatusController.percentageFont(for: .compact)
        XCTAssertEqual(compact.pointSize, regular.pointSize - 1)
        XCTAssertEqual(("11" as NSString).size(withAttributes: [.font: compact]).width,
                       ("88" as NSString).size(withAttributes: [.font: compact]).width, accuracy: 0.01)
        let offset = BatteryStatusController.percentageBaselineOffset(for: .compact)
        let centeredRegularBaseline = -(regular.ascender + regular.descender) / 2
        let compactBaseline = -(compact.ascender + compact.descender) / 2 + offset
        XCTAssertEqual(compactBaseline, centeredRegularBaseline, accuracy: 0.001)
        for title in ["1", "1%", "54", "54%", "100", "100%"] {
            let text = BatteryStatusController.attributedPercentageTitle(title, style: .compact)
            XCTAssertEqual(text.string, title)
            XCTAssertEqual(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, compact)
            XCTAssertEqual(text.attribute(.baselineOffset, at: 0, effectiveRange: nil) as? CGFloat, offset)
        }
    }

    func testVersionUsesBundleMetadata() {
        XCTAssertEqual(SettingsWindowController.versionDescription(info: ["CFBundleShortVersionString": "1.7.3"]), L10n.tr("Version %@", "1.7.3"))
        XCTAssertEqual(SettingsWindowController.versionDescription(info: [:]), L10n.tr("Development Build"))
    }

    func testTipLinkRequiresConfiguredLiveStripeCheckout() {
        XCTAssertNil(SettingsWindowController.tipURL(info: [:]))
        for value in ["http://buy.stripe.com/abc", "https://example.com/abc", "https://buy.stripe.com/test_abc", "https://buy.stripe.com/"] {
            XCTAssertNil(SettingsWindowController.tipURL(info: ["BetterBatteryTipURL": value]))
        }
        XCTAssertEqual(SettingsWindowController.tipURL(info: ["BetterBatteryTipURL": "https://buy.stripe.com/abc"])?.host, "buy.stripe.com")
    }

    @MainActor
    func testSettingsUpdateButtonRoutesActionAndObservesAvailability() throws {
        _ = NSApplication.shared
        let updateButton = NSButton(title: "Check for Updates…", target: nil, action: nil)
        updateButton.isHidden = true
        let updater = TestUpdater()
        let availability = TestUpdater()
        SettingsWindowController.configureUpdatesButton(updateButton, target: updater, availability: availability, action: #selector(TestUpdater.checkForUpdates(_:)))
        defer { updateButton.unbind(.enabled) }
        XCTAssertFalse(updateButton.isHidden)
        XCTAssertTrue(updateButton.isEnabled)
        updateButton.performClick(nil)
        XCTAssertEqual(updater.checks, 1)
        availability.canCheckForUpdates = false
        XCTAssertFalse(updateButton.isEnabled)
    }

    @MainActor
    func testBatterySettingsShortcutTargetsBatteryPane() {
        XCTAssertEqual(BatteryStatusController.systemBatterySettingsURL.absoluteString,
                       "x-apple.systempreferences:com.apple.Battery-Settings.extension")
    }

    @MainActor
    func testMenuPlacesAppSettingsBeforeBatterySystemSettings() throws {
        _ = NSApplication.shared
        let target = NSObject()
        let menu = BatteryStatusController.makeMenu(
            powerSourceItem: NSMenuItem(title: "", action: nil, keyEquivalent: ""),
            timeItem: NSMenuItem(title: "", action: nil, keyEquivalent: ""),
            target: target
        )
        let settingsIndex = try XCTUnwrap(menu.items.firstIndex { $0.action == NSSelectorFromString("openSettings") })
        let systemIndex = try XCTUnwrap(menu.items.firstIndex { $0.action == NSSelectorFromString("openSystemBatterySettings") })
        XCTAssertEqual(systemIndex, settingsIndex + 1)
        let settings = menu.items[settingsIndex]
        let system = menu.items[systemIndex]
        // NSMenuItem normalizes the catalog's nonbreaking spaces in titles.
        func menuTitle(_ value: String) -> String {
            value.replacingOccurrences(of: "\u{00a0}", with: " ")
                .replacingOccurrences(of: "\u{202f}", with: " ")
        }
        XCTAssertEqual(menuTitle(settings.title), menuTitle(L10n.tr("Settings…")))
        XCTAssertEqual(menuTitle(system.title), menuTitle(L10n.tr("Battery System Settings…")))
        XCTAssertNotEqual(settings.title, system.title)
        XCTAssertTrue(settings.target === target)
        XCTAssertTrue(system.target === target)
        XCTAssertEqual(settings.keyEquivalent, ",")
        XCTAssertEqual(settings.keyEquivalentModifierMask, .command)
        XCTAssertTrue(system.keyEquivalent.isEmpty)
    }
}
