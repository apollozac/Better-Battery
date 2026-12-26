#if !APP_STORE
import Foundation
import XCTest
@testable import BatteryBar

final class BuddyNightTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    private var morning: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 12, hour: 8))!
    }

    private func sleep(_ journal: inout BatteryUsageJournal, wake: Date, hours: Int = 8,
                       loss: Int, plugged: Bool = false) {
        let start = wake - Double(hours) * 3600
        journal.observe(.init(percentage: 90, isCharging: false, isConnectedToPower: false,
                              minutesRemaining: nil), now: start)
        journal.willSleep(at: start)
        journal.didWake(at: wake)
        journal.observe(.init(percentage: 90 - loss, isCharging: false, isConnectedToPower: plugged,
                              minutesRemaining: nil), now: wake)
    }

    private func insights(_ journal: BatteryUsageJournal, after seconds: Double = 0) -> BuddyInsights {
        .init(snapshot: nil, journal: journal, date: morning + seconds, lowPower: false)
    }

    func testOnlyRecentObservedNightsQualifyAndANapDoesNotReplaceTheReport() throws {
        var journal = BatteryUsageJournal(calendar: calendar)
        sleep(&journal, wake: morning, loss: 2)
        let report = try XCTUnwrap(insights(journal).overnightReport)
        XCTAssertEqual(report.summary, L10n.tr("Overnight, you used %@ in %@.", L10n.percentage(2),
                                               BatterySnapshot.formattedDuration(minutes: 480)))
        XCTAssertNil(insights(journal, after: -1).overnightReport)
        sleep(&journal, wake: morning + 7200, hours: 1, loss: 1)
        XCTAssertEqual(insights(journal, after: 7200).overnightReport?.summary, report.summary)
        XCTAssertNil(insights(journal, after: 6 * 3600 + 1).overnightReport)
        for (wake, hours, plugged) in [(morning, 2, false), (morning, 8, true),
                                        (morning + 6 * 3600, 4, false), (morning, 25, false)] {
            var other = BatteryUsageJournal(calendar: calendar)
            sleep(&other, wake: wake, hours: hours, loss: 2, plugged: plugged)
            XCTAssertNil(insights(other, after: wake.timeIntervalSince(morning)).overnightReport)
        }
    }

    func testOnlyComparableRecentNightsSupportAComparison() {
        for losses in [[1, 2], [0, 5, 12]] {
            var journal = BatteryUsageJournal(calendar: calendar)
            sleep(&journal, wake: morning - 40 * 86400, loss: 1)
            sleep(&journal, wake: morning - 5 * 86400, hours: 4, loss: 1)
            for (i, loss) in losses.enumerated() {
                sleep(&journal, wake: morning - Double(3 - i) * 86400, loss: loss)
            }
            sleep(&journal, wake: morning, loss: 1)
            XCTAssertEqual(insights(journal).overnightReport?.detail,
                           L10n.tr("Last sleep: %@ → %@", L10n.percentage(90), L10n.percentage(89)))
        }
    }

    func testMedianResistsOutliersAndSmallChangesDoNotTriggerWarnings() {
        var journal = BatteryUsageJournal(calendar: calendar)
        for (i, loss) in [1, 2, 18].enumerated() {
            sleep(&journal, wake: morning - Double(3 - i) * 86400, loss: loss)
        }
        var ordinary = journal
        sleep(&ordinary, wake: morning, loss: 3)
        XCTAssertEqual(insights(ordinary).overnightReport?.detail,
                       L10n.tr("You usually use about %@ on nights this long.", L10n.percentage(2)))
        sleep(&journal, wake: morning, loss: 10)
        XCTAssertEqual(insights(journal).overnightReport?.detail,
                       L10n.tr("That’s more than your usual %@. Let’s see if it happens again.", L10n.percentage(2)))
    }
}
#endif
