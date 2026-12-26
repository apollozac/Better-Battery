import Foundation
import XCTest
@testable import BatteryBar

final class BatteryAppearancePresetTests: XCTestCase {
    private let appearanceKeys = [
        "TranslucentOutline",
        "BatteryDesign", "ChargingIconStyle", "PercentagePosition", "PercentageTextStyle", "PercentageTypeface",
        "ReverseBattery", "ShowPercentageOnly", "HidePercentSymbol", "BatteryColorStyle",
        "PercentageDigitWeight", "SteadyPercentageWidth", "BatteryContrastMode", "NumberPowerSymbol", "PercentageVisibility"
    ]

    func testTranslucentOutlineRoundTripsWithoutChangingExistingLooks() throws {
        let original = SavedConfiguration(name: "Original", appearance: .init(design: .classic))
        let oldData = try JSONEncoder().encode(original)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("translucentOutline"))
        XCTAssertEqual(try JSONDecoder().decode(SavedConfiguration.self, from: oldData), original)
        var soft = original.appearance
        soft.translucentOutline = true
        var rules = AdaptiveConfiguration()
        rules[.charging] = .init(look: .preset(.saved(.init(name: "Soft", appearance: soft))))
        let data = try JSONEncoder().encode(rules)
        XCTAssertEqual(try JSONDecoder().decode(AdaptiveConfiguration.self, from: data), rules)
        withSavedDefaults(keys: appearanceKeys) {
            AppPreferences.applyAppearance(soft)
            XCTAssertEqual(BatteryPreviewAppearance.current, soft)
            AppPreferences.applyAppearance(original.appearance)
            XCTAssertEqual(BatteryPreviewAppearance.current, original.appearance)
        }
    }

    func testLooksSavedBeforeDigitStyleStillDecode() throws {
        var appearance = BatteryPreviewAppearance()
        let original = try JSONEncoder().encode(appearance)
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("typeface"))
        XCTAssertEqual(try JSONDecoder().decode(BatteryPreviewAppearance.self, from: original).digitStyle, .system)
        appearance.digitStyle = .rounded
        appearance.design = .legacy
        let updated = try JSONEncoder().encode(appearance)
        XCTAssertEqual(try JSONDecoder().decode(BatteryPreviewAppearance.self, from: updated), appearance)
    }

    func testDefaultPresetMatchesFreshInstall() {
        withSavedDefaults(keys: appearanceKeys) {
            appearanceKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            XCTAssertEqual(BatteryAppearancePreset.standard.appearance, .current)
            XCTAssertEqual(BatteryAppearancePreset.standard.appearance, BatteryPreviewAppearance())

            let recorder = NotificationRecorder()
            let observer = observeAppearanceChanges(recorder)
            defer { NotificationCenter.default.removeObserver(observer) }
            AppPreferences.applyAppearance(BatteryAppearancePreset.standard.appearance)
            XCTAssertTrue(recorder.snapshots.isEmpty)
            XCTAssertTrue(appearanceKeys.allSatisfy { UserDefaults.standard.object(forKey: $0) == nil })
        }
    }

    func testPresetDefinitionsAreCompleteAndIndependent() {
        let expected: [(BatteryAppearancePreset, String, BatteryPreviewAppearance)] = [
            (.standard, "Default", BatteryPreviewAppearance()),
            (.color, "Color", BatteryPreviewAppearance(colorStyle: .batteryStatus)),
            (.classic, "Classic", BatteryPreviewAppearance(
                design: .classic, chargingStyle: .original,
                position: .leftOfBattery, textStyle: .compact
            )),
            (.tahoe, "Tahoe", BatteryPreviewAppearance(
                design: .classic, chargingStyle: .original, position: .leftOfBattery,
                textStyle: .compact, translucentOutline: true
            )),
            (.compact, "Compact", BatteryPreviewAppearance(textStyle: .compact, hidesPercentSymbol: true)),
            (.reversed, "Number Right · Reversed", BatteryPreviewAppearance(reversed: true)),
            (.reversedNumberLeft, "Number Left · Reversed", BatteryPreviewAppearance(position: .leftOfBattery, reversed: true)),
            (.numberOnly, "Number Only", BatteryPreviewAppearance(percentageOnly: true)),
            (.highVisibility, "High Visibility", BatteryPreviewAppearance(
                textStyle: .large, digitWeight: .semibold, steadyWidth: true, contrastMode: .on
            ))
        ]
        XCTAssertEqual(BatteryAppearancePreset.allCases.count, expected.count)
        for (preset, title, appearance) in expected {
            XCTAssertEqual(preset.title, L10n.tr(title))
            XCTAssertEqual(preset.appearance, appearance)
        }
        for (index, preset) in BatteryAppearancePreset.allCases.enumerated() {
            XCTAssertEqual(preset.appearance, expected[index].2)
            for other in BatteryAppearancePreset.allCases.dropFirst(index + 1) {
                XCTAssertNotEqual(preset.appearance, other.appearance)
            }
        }
    }

    func testHighVisibilityOptsIntoAidsWithoutReplacingTypefaceOrMutatingGeneralAppearance() throws {
        let original = BatteryPreviewAppearance(textStyle: .compact, digitWeight: .medium,
                                                contrastMode: .followSystem, typeface: .rounded)
        let preset = BatteryAppearancePreset.highVisibility
        let expected = BatteryPreviewAppearance(textStyle: .large, digitWeight: .semibold,
                                               steadyWidth: true, contrastMode: .on, typeface: .rounded)
        XCTAssertEqual(preset.resolved(for: original), expected)
        XCTAssertEqual(preset.resolved(for: expected), expected)
        let saved = SavedConfiguration(name: "Readable", appearance: expected)
        XCTAssertEqual(try JSONDecoder().decode(SavedConfiguration.self, from: JSONEncoder().encode(saved)), saved)
        var rules = AdaptiveConfiguration(enabled: true)
        rules[.charging] = .init(look: .preset(preset))
        let decoded = try JSONDecoder().decode(AdaptiveConfiguration.self, from: JSONEncoder().encode(rules))
        let base = IndicatorConfiguration(appearance: original, format: .percentage)
        let snapshot = BatterySnapshot(percentage: 54, isCharging: true, isConnectedToPower: true, minutesRemaining: nil)
        XCTAssertEqual(decoded.resolve(base, snapshot: snapshot, lowPower: false).appearance, expected)
        XCTAssertEqual(base.appearance, original)
    }

    func testBatchNotifiesOnceWithCompleteAppearanceAndIsIdempotent() {
        withSavedDefaults(keys: appearanceKeys) {
            AppPreferences.applyAppearance(BatteryAppearancePreset.numberOnly.appearance)
            let recorder = NotificationRecorder()
            let observer = observeAppearanceChanges(recorder)
            defer { NotificationCenter.default.removeObserver(observer) }

            let requested = BatteryPreviewAppearance(
                design: .classic, chargingStyle: .original, position: .leftOfBattery,
                textStyle: .compact, reversed: true, percentageOnly: false,
                hidesPercentSymbol: true, colorStyle: .lowBattery
            )
            AppPreferences.applyAppearance(requested)
            XCTAssertEqual(BatteryPreviewAppearance.current, requested)
            XCTAssertEqual(recorder.snapshots, [requested], "Observers must never receive a partially applied appearance")
            let persisted = appearanceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
            AppPreferences.applyAppearance(requested)
            XCTAssertEqual(recorder.snapshots, [requested])
            XCTAssertEqual(appearanceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, persisted)
        }
    }

    func testAllPresetsPersistAndLeaveNotificationAndLoginPreferencesUnchanged() {
        let unrelated: [String: Any] = [
            "AppliedOpenAtLoginDefault": true,
            "DischargingNotificationThresholds": [5, 20],
            "ChargingNotificationThresholds": [80, 100],
            "CustomDischargingNotificationEnabled": true,
            "CustomDischargingNotificationPercentage": 35,
            "CustomChargingNotificationEnabled": true,
            "CustomChargingNotificationPercentage": 90,
            "BetterBatteryPresetTestUnrelatedValue": "preserve me"
        ]
        withSavedDefaults(keys: appearanceKeys + unrelated.keys.sorted()) {
            for (key, value) in unrelated { UserDefaults.standard.set(value, forKey: key) }
            AppPreferences.applyAppearance(BatteryAppearancePreset.numberOnly.appearance)
            let recorder = NotificationRecorder()
            let observer = observeAppearanceChanges(recorder)
            defer { NotificationCenter.default.removeObserver(observer) }

            for preset in BatteryAppearancePreset.allCases {
                AppPreferences.applyAppearance(preset.appearance)
                XCTAssertEqual(BatteryPreviewAppearance.current, preset.appearance)
                for (key, value) in unrelated {
                    XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? NSObject, value as? NSObject)
                }
            }
            XCTAssertEqual(recorder.snapshots, BatteryAppearancePreset.allCases.map(\.appearance))
        }
    }

    private func withSavedDefaults(keys: [String], _ body: () -> Void) {
        let defaults = UserDefaults.standard
        let original = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, original) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        body()
    }

    private func observeAppearanceChanges(_ recorder: NotificationRecorder) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: AppPreferences.displayModeDidChangeNotification, object: nil, queue: nil
        ) { _ in recorder.captureCurrentAppearance() }
    }

    private final class NotificationRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var captured: [BatteryPreviewAppearance] = []

        var snapshots: [BatteryPreviewAppearance] {
            lock.lock()
            defer { lock.unlock() }
            return captured
        }

        func captureCurrentAppearance() {
            lock.lock()
            defer { lock.unlock() }
            captured.append(.current)
        }
    }
}
