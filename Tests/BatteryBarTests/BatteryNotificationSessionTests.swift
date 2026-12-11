import XCTest
@testable import BatteryBar

final class BatteryNotificationTrackerTests: XCTestCase {
    @MainActor
    func testCustomRowEnablesAndDisablesIndependently() {
        let row = CustomBatteryAlertRow(level: 35, enabled: false, direction: .discharging)
        var changes = 0
        row.onChange = { changes += 1 }
        XCTAssertFalse(row.isEnabled)
        XCTAssertFalse(row.field.isEnabled)
        row.checkbox.performClick(nil)
        XCTAssertTrue(row.isEnabled)
        XCTAssertTrue(row.field.isEnabled)
        XCTAssertEqual(row.level, 35)
        row.checkbox.performClick(nil)
        XCTAssertFalse(row.isEnabled)
        XCTAssertFalse(row.field.isEnabled)
        XCTAssertEqual(changes, 2)
    }

    private func snapshot(_ level: Int, power: Bool = true) -> BatterySnapshot {
        BatterySnapshot(percentage: level, isCharging: power, isConnectedToPower: power, minutesRemaining: power ? nil : 120, minutesToFull: power ? 30 : nil)
    }

    func testCustomLevelsAndMigration() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([1, 80, 90, 90], forKey: "AdditionalChargingThresholds")
        defaults.set(true, forKey: "CustomChargingNotificationEnabled")
        defaults.set(91, forKey: "CustomChargingNotificationPercentage")
        XCTAssertEqual(AppPreferences.notificationLevels(.charging, defaults: defaults), [80, 90, 91])
        AppPreferences.setNotificationLevels([1, 90, 100], for: .charging, defaults: defaults)
        XCTAssertEqual(AppPreferences.notificationLevels(.charging, defaults: defaults), [90, 100])
        AppPreferences.setNotificationLevels([1, 30, 100], for: .discharging, defaults: defaults)
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging, defaults: defaults), [1, 30])
        XCTAssertEqual(BatteryNotificationDirection.discharging.nextLevel(excluding: [30]), 29)
        XCTAssertNil(BatteryNotificationDirection.charging.nextLevel(excluding: Set(2...100)))
    }

    func testFullAlertWaitsForCompletionEvenAtSamePercentage() {
        var tracker = BatteryNotificationTracker()
        func process(_ level: Int, charging: Bool, full: Bool, finishing: Bool = false) -> Int? {
            let value = BatterySnapshot(percentage: level, isCharging: charging, isConnectedToPower: true,
                isFullyCharged: full, isFinishingCharge: finishing, minutesRemaining: nil)
            return tracker.process(snapshot: value, chargingThresholds: [80, 100], dischargingThresholds: [])?.threshold
        }
        XCTAssertNil(process(79, charging: true, full: false))
        XCTAssertEqual(process(100, charging: true, full: false), 80)
        XCTAssertNil(process(100, charging: false, full: true, finishing: true))
        XCTAssertNil(process(100, charging: false, full: false))
        XCTAssertEqual(process(100, charging: false, full: true), 100)
        XCTAssertNil(process(100, charging: false, full: true))
    }

    func testRepeatedCrossingsNotifyAndPowerChangeEstablishesBaseline() {
        var tracker = BatteryNotificationTracker()
        func process(_ level: Int, power: Bool = true) -> BatteryNotificationEvent? {
            tracker.process(snapshot: snapshot(level, power: power), chargingThresholds: [80], dischargingThresholds: [20])
        }
        XCTAssertNil(process(79))
        XCTAssertEqual(process(80)?.threshold, 80)
        XCTAssertNil(process(79))
        XCTAssertEqual(process(80)?.threshold, 80)
        XCTAssertNil(process(79, power: false))
        XCTAssertNil(process(79))
        XCTAssertEqual(process(80)?.threshold, 80)
    }

    func testEveryCrossingOption() {
        var tracker = BatteryNotificationTracker()
        for level in [79, 80, 79, 80] {
            let event = tracker.process(snapshot: snapshot(level), chargingThresholds: [80], dischargingThresholds: [])
            XCTAssertEqual(event?.threshold, level == 80 ? 80 : nil)
        }
    }

    func testWakeJumpCoalescesButDoesNotSuppressLaterCrossings() {
        var tracker = BatteryNotificationTracker()
        func process(_ level: Int) -> BatteryNotificationEvent? {
            tracker.process(snapshot: snapshot(level, power: false), chargingThresholds: [], dischargingThresholds: [5, 10, 20])
        }
        XCTAssertNil(process(25))
        XCTAssertEqual(process(8)?.threshold, 10)
        XCTAssertNil(process(21))
        XCTAssertEqual(process(19)?.threshold, 20)
        XCTAssertEqual(process(5)?.threshold, 5)
    }

    func testHoverIncludesLiveEstimateAndPowerSource() {
        XCTAssertEqual(snapshot(75).hoverDescription, [
            L10n.tr("%d%% — %@", 75, L10n.tr("Charging")),
            L10n.tr("Power Source: %@", L10n.tr("Power Adapter")),
            L10n.tr("%@ until full", L10n.tr("%d min", 30))
        ].joined(separator: "\n"))
        XCTAssertEqual(snapshot(20, power: false).hoverDescription, [
            L10n.tr("%d%% — %@", 20, L10n.tr("On Battery")),
            L10n.tr("Power Source: %@", L10n.tr("Battery")),
            L10n.tr("%@ remaining", L10n.tr("%d hr", 2))
        ].joined(separator: "\n"))
    }
}
