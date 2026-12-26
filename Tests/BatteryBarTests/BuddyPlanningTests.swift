#if !APP_STORE
import Foundation
import XCTest
@testable import BatteryBar

final class BuddyPlanningTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
    private var noon: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 12, hour: 12))!
    }

    private func reading(_ level: Int, plugged: Bool = false) -> BatterySnapshot {
        .init(percentage: level, isCharging: false, isConnectedToPower: plugged, minutesRemaining: nil)
    }

    // Bracket each complete hour with real power transitions. Each pair in
    // the input is the midpoint and the number of percentage points used.
    private func history(_ sessions: [(Date, Int)]) -> BatteryUsageJournal {
        var journal = BatteryUsageJournal(calendar: calendar)
        for (middle, used) in sessions {
            journal.observe(reading(90, plugged: true), now: middle - 1810)
            for tick in 0...6 {
                journal.observe(reading(90 - tick * used / 6, plugged: tick == 6),
                                now: middle - 1800 + Double(tick) * 600)
            }
        }
        return journal
    }

    private func draining(_ baseline: BatteryUsageJournal, ending end: Date, level: Int = 69) -> BuddyInsights {
        var journal = baseline
        for tick in 0...6 {
            journal.observe(reading(level + 6 - tick), now: end - 1800 + Double(tick) * 300)
        }
        return .init(snapshot: reading(level), journal: journal, date: end, lowPower: false)
    }

    func testTypicalRateUsesDistinctComparableDaysAndMedian() {
        let first = noon - 3 * 86400
        let second = noon - 2 * 86400
        let third = noon - 86400
        let sessions = [(first, 6), (second, 6)]
        for other in [second + 3900, third + 5 * 3600] {
            XCTAssertNil(draining(history(sessions + [(other, 12)]), ending: noon).usualHourly)
        }
        let normal = draining(history(sessions + [(third, 12)]), ending: noon)
        XCTAssertEqual(normal.usualHourly, 6)
        XCTAssertEqual(normal.personalComparison?.summary,
                       L10n.tr("Your battery is draining faster than usual for this time of day."))
        XCTAssertEqual(normal.plan(until: noon + 3600, now: noon)?.remaining, 57,
                       "A steady current pace should take precedence over the historical median")
    }

    func testSleepCannotSupplyTheMissingComparableSession() {
        var journal = history([(noon - 3 * 86400, 6), (noon - 2 * 86400, 6)])
        let start = noon - 86400 - 1800
        journal.observe(reading(90, plugged: true), now: start - 30)
        journal.observe(reading(90), now: start)
        journal.willSleep(at: start + 300)
        journal.didWake(at: start + 3300)
        journal.observe(reading(85), now: start + 3300)
        journal.observe(reading(84, plugged: true), now: start + 3600)
        XCTAssertEqual(journal.recent.count, 3)
        XCTAssertNil(draining(journal, ending: noon).usualHourly)
    }

    func testSlowerDrainAndOrdinaryPaceAreDistinct() {
        func sample(_ rate: Int) -> BuddyInsights {
            let sessions = [3, 2, 1].map { (noon - Double($0) * 86400, rate) }
            return draining(history(sessions), ending: noon)
        }
        XCTAssertNil(sample(12).personalComparison)
        XCTAssertEqual(sample(24).personalComparison?.summary,
                       L10n.tr("Your battery is lasting longer than usual for this time of day."))
    }

    func testMidnightWrapsForComparisonAndPlanningOnAdapter() throws {
        let midnight = calendar.startOfDay(for: noon)
        let now = midnight + 900
        // Earlier evenings at 23:15 are one hour away from 00:15, not 23.
        var journal = history([3, 2, 1].map { (midnight - Double($0) * 86400 - 2700, 8) })
        let power = reading(70, plugged: true)
        journal.observe(power, now: now)
        let sample = BuddyInsights(snapshot: power, journal: journal, date: now, lowPower: false)
        XCTAssertNil(sample.pace)
        XCTAssertEqual(sample.usualHourly, 8)
        let plan = try XCTUnwrap(sample.plan(until: now + 3600, now: now))
        XCTAssertEqual(plan.remaining, 62)
        XCTAssertTrue((plan.summary + plan.detail).contains(L10n.tr("If you unplug now")))
        let late = midnight - 900
        let active = draining(history([]), ending: late)
        XCTAssertEqual(active.plan(until: late + 3600, now: late)?.remaining, 57)
    }

    func testPriorDaysFallbackThenBudgetWithoutAFalseForecast() throws {
        let mornings = [(noon - 2 * 86400 - 4 * 3600, 6), (noon - 86400 - 4 * 3600, 10)]
        for count in 0...2 {
            let journal = history(Array(mornings.prefix(count)))
            let sample = BuddyInsights(snapshot: reading(70), journal: journal, date: noon, lowPower: false)
            XCTAssertNil(sample.usualHourly)
            let plan = try XCTUnwrap(sample.plan(until: noon + 3600, now: noon))
            XCTAssertEqual(plan.remaining, count == 2 ? 62 : nil)
            XCTAssertFalse(plan.summary.isEmpty)
        }
    }

    func testPlanBoundsAndRunningOut() {
        let sample = draining(history([]), ending: noon, level: 18)
        for offset in [-60.0, 0.0, 43260.0] {
            XCTAssertNil(sample.plan(until: noon + offset, now: noon))
        }
        XCTAssertNotNil(sample.plan(until: noon + 12 * 3600, now: noon))
        XCTAssertEqual(sample.plan(until: noon + 2 * 3600, now: noon)?.remaining, 0)
    }

    func testShortPaceDoesNotBecomeAnAllDayOrStaleForecast() throws {
        let sample = draining(history([]), ending: noon)
        let later = noon + 601
        let stale = try XCTUnwrap(sample.plan(until: later + 3600, now: later))
        let long = try XCTUnwrap(sample.plan(until: noon + 8 * 3600, now: noon))
        XCTAssertNil(stale.remaining)
        XCTAssertNil(long.remaining)
    }
}
#endif
