import Foundation
import XCTest
@testable import BatteryBar

final class BatteryAlertRulesTests: XCTestCase {
    private func battery(_ percentage: Int = 38, minutes: Int? = nil) -> BatterySnapshot {
        BatterySnapshot(percentage: percentage, isCharging: false, isConnectedToPower: false,
                        minutesRemaining: minutes)
    }

    private func adapter(_ percentage: Int = 38, charging: Bool = true, finishing: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: percentage, isCharging: charging, isConnectedToPower: true,
                        isFinishingCharge: finishing, minutesRemaining: nil)
    }

    func testOptionsAreOptInAndOnlyPersistSupportedTimeThresholds() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = BatteryAlertOptions.load(from: defaults)
        XCTAssertFalse(initial.disconnect)
        XCTAssertFalse(initial.slowCharge)
        XCTAssertFalse(initial.repeatLow)
        XCTAssertEqual(initial.minutes, 0)
        var options = initial
        options.disconnect = true
        options.slowCharge = true
        options.repeatLow = true
        for minutes in [15, 30, 60, 0] {
            options.minutes = minutes
            options.store(in: defaults)
            XCTAssertEqual(BatteryAlertOptions.load(from: defaults), options)
        }
        for minutes in [-1, 1, 29, 61, 65_535] {
            options.minutes = minutes
            options.store(in: defaults)
            XCTAssertEqual(BatteryAlertOptions.load(from: defaults).minutes, 0)
        }
        initial.store(in: defaults)
        XCTAssertEqual(BatteryAlertOptions.load(from: defaults), initial)
    }

    func testDisconnectRequiresObservedTransitionAndDoesNotRepeat() {
        var rules = BatteryAlertRules()
        var options = BatteryAlertOptions()
        options.disconnect = true
        XCTAssertNil(rules.observe(battery(), options: options, now: 1))
        XCTAssertNil(rules.observe(adapter(charging: false), options: options, now: 2))
        XCTAssertNil(rules.observe(adapter(), options: options, now: 3))
        XCTAssertEqual(rules.observe(battery(), options: options, now: 4), .disconnected)
        XCTAssertNil(rules.observe(battery(), options: options, now: 5))
        XCTAssertNil(rules.observe(adapter(), options: options, now: 6))
        XCTAssertEqual(rules.observe(battery(), options: options, now: 7), .disconnected)
        XCTAssertNil(rules.observe(adapter(), options: BatteryAlertOptions(), now: 8))
        XCTAssertNil(rules.observe(battery(), options: BatteryAlertOptions(), now: 9))
    }

    func testTimeWarningRequiresDownwardCrossingAndIgnoresEstimateJitter() {
        for threshold in [15, 30, 60] {
            var rules = BatteryAlertRules()
            var options = BatteryAlertOptions()
            options.minutes = threshold
            XCTAssertNil(rules.observe(battery(minutes: threshold - 1), options: options, now: 0))
            XCTAssertNil(rules.observe(battery(minutes: threshold + 8), options: options, now: 60))
            XCTAssertEqual(rules.observe(battery(minutes: threshold), options: options, now: 120), .timeLeft(threshold))
            XCTAssertNil(rules.observe(battery(minutes: threshold + 5), options: options, now: 180))
            XCTAssertNil(rules.observe(battery(minutes: threshold - 1), options: options, now: 240))
            XCTAssertNil(rules.observe(battery(minutes: threshold + 6), options: options, now: 300))
            XCTAssertEqual(rules.observe(battery(minutes: threshold - 2), options: options, now: 360), .timeLeft(threshold - 2))
        }
    }

    func testInvalidOrPluggedInEstimatesCannotTriggerTimeWarning() {
        var options = BatteryAlertOptions()
        options.minutes = 30
        for invalid in [nil, -1, 0, 65_535] {
            var rules = BatteryAlertRules()
            XCTAssertNil(rules.observe(battery(minutes: 40), options: options, now: 0))
            XCTAssertNil(rules.observe(battery(minutes: invalid), options: options, now: 60))
            XCTAssertNil(rules.observe(adapter(), options: options, now: 120))
            XCTAssertNil(rules.observe(battery(minutes: 25), options: options, now: 180))
            XCTAssertNil(rules.observe(battery(minutes: invalid), options: options, now: 240))
            XCTAssertNil(rules.observe(battery(minutes: 24), options: options, now: 300))
        }
    }

    func testCriticalReminderIsSpacedAndCancelledByPowerOrRecovery() {
        var rules = BatteryAlertRules()
        var options = BatteryAlertOptions()
        options.repeatLow = true
        XCTAssertNil(rules.observe(battery(6), options: options, now: 0))
        XCTAssertNil(rules.observe(battery(5), options: options, now: 100))
        XCTAssertNil(rules.observe(battery(4), options: options, now: 399))
        XCTAssertEqual(rules.observe(battery(4), options: options, now: 400), .repeatLow)
        XCTAssertNil(rules.observe(battery(3), options: options, now: 699))
        XCTAssertEqual(rules.observe(battery(3), options: options, now: 710), .repeatLow)
        XCTAssertNil(rules.observe(adapter(3), options: options, now: 1010))
        XCTAssertNil(rules.observe(battery(3), options: options, now: 1200))
        XCTAssertNil(rules.observe(battery(6), options: options, now: 1500))
        XCTAssertNil(rules.observe(battery(4), options: options, now: 1600))
        XCTAssertEqual(rules.observe(battery(4), options: options, now: 1900), .repeatLow)
    }

    func testSlowChargeNeedsThirtyMinutesBelowFivePointsAndOnlyFiresOncePerConnection() {
        var options = BatteryAlertOptions()
        options.slowCharge = true
        var rules = BatteryAlertRules()
        for step in 0...12 {
            let result = rules.observe(adapter(40 + min(step, 4)), options: options, now: Double(step * 300))
            XCTAssertEqual(result, step == 6 ? .slowCharge : nil, "Step \(step)")
        }
        XCTAssertNil(rules.observe(battery(44), options: options, now: 3700))
        for step in 0...6 {
            let result = rules.observe(adapter(44), options: options, now: 3800 + Double(step * 300))
            XCTAssertEqual(result, step == 6 ? .slowCharge : nil)
        }
        var normal = BatteryAlertRules()
        for step in 0...6 {
            XCTAssertNil(normal.observe(adapter(40 + min(step, 5)), options: options, now: Double(step * 300)))
        }
    }

    func testSlowChargeIgnoresHighLevelsAndRestartsAfterInterruptionOrSleep() {
        var options = BatteryAlertOptions()
        options.slowCharge = true
        let interruptions: [BatterySnapshot?] = [
            adapter(45, charging: false), adapter(45, finishing: true),
            adapter(80), adapter(100, charging: false), nil
        ]
        for interruption in interruptions {
            var rules = BatteryAlertRules()
            for step in 0..<6 {
                XCTAssertNil(rules.observe(adapter(45), options: options, now: Double(step * 300)))
            }
            if let interruption {
                XCTAssertNil(rules.observe(interruption, options: options, now: 1800))
            } else {
                rules.resetForSleep()
            }
            for step in 0...6 {
                let result = rules.observe(adapter(45), options: options, now: 2100 + Double(step * 300))
                XCTAssertEqual(result, step == 6 ? .slowCharge : nil, "Step \(step) after \(String(describing: interruption))")
            }
        }
    }

    func testGapsAndRecentThresholdSoundsCannotGenerateSpuriousReminders() {
        var rules = BatteryAlertRules()
        var options = BatteryAlertOptions()
        options.slowCharge = true
        options.repeatLow = true
        XCTAssertNil(rules.observe(adapter(25), options: options, now: 0))
        XCTAssertNil(rules.observe(adapter(26), options: options, now: 1800))
        XCTAssertNil(rules.observe(battery(5), options: options, now: 2400))
        XCTAssertNil(rules.observe(battery(4), options: options, now: 2640))
        rules.soundedLowWarning(at: 2640)
        XCTAssertNil(rules.observe(battery(4), options: options, now: 2700))
        XCTAssertEqual(rules.observe(battery(4), options: options, now: 2940), .repeatLow)
        rules.resetForSleep()
        XCTAssertNil(rules.observe(battery(4), options: options, now: 3600))
    }
}
