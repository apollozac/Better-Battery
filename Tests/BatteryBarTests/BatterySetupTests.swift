import Foundation
import UserNotifications
import XCTest
@testable import BatteryBar

@MainActor
final class BatterySetupTests: XCTestCase {
    func testSetupLaunchHonorsFirstRunAndExplicitReplay() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func shouldPresent(login: Bool = false, replay: Bool = false) -> Bool {
            BatterySetupLaunch.shouldPresent(defaults: defaults, login: login, replay: replay)
        }

        XCTAssertFalse(shouldPresent(login: true))
        XCTAssertTrue(shouldPresent())
        XCTAssertTrue(shouldPresent(), "Checking eligibility must not consume the welcome window")
        let existing: [(String, Any)] = [
            ("SetupPresented.v1", true),
            ("AppliedOpenAtLoginDefault", true),
            ("BatteryDesign", BatteryDesign.classic.rawValue),
            ("SavedConfigurations.v1", try JSONEncoder().encode([SavedConfiguration]())),
            ("ChargingNotificationThresholds", [Int]())
        ]
        for (key, value) in existing {
            defaults.set(value, forKey: key)
            XCTAssertFalse(shouldPresent(), key)
            XCTAssertTrue(shouldPresent(replay: true), key)
            XCTAssertTrue(shouldPresent(login: true, replay: true), key)
            defaults.removeObject(forKey: key)
        }
    }

    func testSetupMergesOnlyEditedAlerts() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AppPreferences.setNotificationLevels([5, 20, 31], for: .discharging, defaults: defaults)
        AppPreferences.setNotificationLevels([80, 92], for: .charging, defaults: defaults)
        var draft = BatterySetupDraft(defaults: defaults)
        XCTAssertTrue(draft.selected(20, direction: .discharging))
        XCTAssertFalse(draft.selected(100, direction: .charging))
        draft.setAlert(20, direction: .discharging, enabled: false)
        draft.setAlert(100, direction: .charging, enabled: true)
        XCTAssertFalse(draft.selected(20, direction: .discharging))
        XCTAssertTrue(draft.selected(100, direction: .charging))
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging, defaults: defaults), [5, 20, 31])
        XCTAssertEqual(AppPreferences.notificationLevels(.charging, defaults: defaults), [80, 92])

        // Settings may remain open during setup. Don't restore an obsolete snapshot.
        AppPreferences.setNotificationLevels([10, 20, 31], for: .discharging, defaults: defaults)
        AppPreferences.setNotificationLevels([50, 93], for: .charging, defaults: defaults)
        draft.saveAlerts(in: defaults)
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging, defaults: defaults), [10, 31])
        XCTAssertEqual(AppPreferences.notificationLevels(.charging, defaults: defaults), [50, 93, 100])
    }

    func testSetupRespectsExplicitlyDisabledAlerts() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = BatterySetupDraft(defaults: defaults)
        XCTAssertTrue(draft.hasAlerts)
        draft.setAlert(20, direction: .discharging, enabled: false)
        draft.setAlert(80, direction: .charging, enabled: false)
        XCTAssertFalse(draft.hasAlerts)
        draft.saveAlerts(in: defaults)
        let reopened = BatterySetupDraft(defaults: defaults)
        XCTAssertFalse(reopened.hasAlerts)
        XCTAssertFalse(reopened.selected(20, direction: .discharging))
        XCTAssertFalse(reopened.selected(80, direction: .charging))
    }

    func testFinishingBeforePermissionLookupCompletesOnlyAsksForSelectedAlerts() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = BatterySetupDraft(defaults: defaults)
        XCTAssertTrue(draft.shouldRequestPermission(nil))
        XCTAssertTrue(draft.shouldRequestPermission(.notDetermined))
        XCTAssertFalse(draft.shouldRequestPermission(.authorized))
        XCTAssertFalse(draft.shouldRequestPermission(.denied))
        XCTAssertFalse(draft.shouldRequestPermission(.provisional))
        draft.setAlert(20, direction: .discharging, enabled: false)
        draft.setAlert(80, direction: .charging, enabled: false)
        XCTAssertFalse(draft.shouldRequestPermission(nil))
        XCTAssertFalse(draft.shouldRequestPermission(.notDetermined))
    }

    func testSetupPreviewPreservesAdaptiveUntilExplicitSelection() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = BatterySetupDraft(defaults: defaults)
        XCTAssertNil(draft.preset)
        let base = IndicatorConfiguration(appearance: .init(design: .vertical, digitWeight: .medium,
            steadyWidth: true, contrastMode: .on, typeface: .rounded), format: .percentageAndTime)
        var adaptive = AdaptiveConfiguration()
        adaptive.enabled = true
        adaptive[.charging] = .init(look: .iconOnly, format: .compactTime)
        func preview(_ state: AdaptiveState?) -> IndicatorConfiguration {
            draft.configuration(base: base, adaptive: adaptive, snapshot: state?.example, lowPower: state == .lowPower)
        }
        XCTAssertEqual(preview(nil), base)
        for state in AdaptiveState.allCases {
            XCTAssertEqual(preview(state), adaptive.resolve(base, snapshot: state.example, lowPower: state == .lowPower))
        }
        draft.preset = .classic
        let expected = IndicatorConfiguration(appearance: BatteryAppearancePreset.classic.resolved(for: base.appearance),
                                              format: base.format)
        for state in AdaptiveState.allCases {
            XCTAssertEqual(preview(state), expected)
        }
        draft.preset = nil
        XCTAssertTrue(preview(.charging).iconOnly)
        XCTAssertEqual(preview(.charging).format, .compactTime)
    }
}
