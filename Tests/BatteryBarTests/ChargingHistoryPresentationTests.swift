import XCTest
@testable import BatteryBar

final class ChargingHistoryPresentationTests: XCTestCase {
    func testRecentAverageUsesOnlyRecordedAwakeTimeBeforeToday() throws {
        func day(_ minutes: Double, _ used: Int) -> BatteryUsageJournal.Day {
            var value = BatteryUsageJournal.Day(date: Date())
            value.seconds = minutes * 60
            value.used = used
            return value
        }
        let week = [nil, day(60, 5), day(180, 30), day(14, 3), day(60, 40)]
        XCTAssertEqual(try XCTUnwrap(BatteryHistoryPane.recentAverage(week)), 8.75, accuracy: 0.01)
        XCTAssertEqual(BatteryHistoryPane.recentAverage([day(15, 0), nil]), 0)
        XCTAssertNil(BatteryHistoryPane.recentAverage([nil, day(14, 3), day(60, 5)]))
    }

    func testPluggedInMenuDistinguishesObservedAndPartialConnections() {
        let now = Date()
        let pluggedIn = BatterySnapshot(percentage: 77, isCharging: true, isConnectedToPower: true, minutesRemaining: nil)
        let unplugged = BatterySnapshot(percentage: 77, isCharging: false, isConnectedToPower: false, minutesRemaining: nil)
        func summary(_ snapshot: BatterySnapshot, partial: Bool = false) -> BatteryMenuSummary {
            let charge = BatteryUsageJournal.ChargeSession(start: .init(date: now - 3600, level: 27),
                end: .init(date: now, level: 77), chargingSeconds: 1800, adapterWatts: 70, partial: partial)
            return BatteryMenuSummary(snapshot: snapshot, chargeLevels: [80], adapterWatts: 70,
                unpluggedMinutes: nil, lowPower: false, currentCharge: charge, now: now)
        }
        let menu = summary(pluggedIn)
        XCTAssertEqual(menu.details.first?.0, L10n.tr("Since plugging in"))
        XCTAssertEqual(menu.details.first?.1, BatterySnapshot.formattedDuration(minutes: 60))
        XCTAssertTrue(menu.details.contains { $0.0 == L10n.tr("Battery gained") && $0.1 == L10n.percentage(50) })
        XCTAssertNotEqual(summary(pluggedIn, partial: true).details.first?.0, L10n.tr("Since plugging in"))
        XCTAssertFalse(summary(unplugged).details.contains { $0.0 == L10n.tr("Battery gained") })
    }
}
