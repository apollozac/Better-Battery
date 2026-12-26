#if !APP_STORE
import Foundation
import XCTest
@testable import BatteryBar

final class BuddyUsageDayTests: XCTestCase {
    private var local: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private var midnight: Date {
        local.date(from: DateComponents(year: 2026, month: 1, day: 2))!
    }

    private func reading(_ level: Int, plugged: Bool = false) -> BatterySnapshot {
        .init(percentage: level, isCharging: false, isConnectedToPower: plugged, minutesRemaining: nil)
    }

    func testLateSessionMergesOnlyExactDailyTotalsAndExcludesItselfFromBaseline() throws {
        var journal = BatteryUsageJournal(calendar: local)
        let earlier = midnight - 2 * 86400
        journal.observe(reading(90), now: earlier)
        journal.observe(reading(88), now: earlier + 1800)
        journal.observe(reading(76), now: midnight - 1200)
        journal.observe(reading(73), now: midnight - 300)
        journal.screenDidSleep(at: midnight - 300)
        journal.observe(reading(71), now: midnight + 300)
        journal.screenDidWake(at: midnight + 300)
        let end = midnight + 1200
        journal.observe(reading(70), now: end)
        let original = journal.week(ending: end)
        let shifted = journal.buddyWeek(ending: end)
        XCTAssertEqual(shifted.count, 7)
        let today = try XCTUnwrap(shifted[6])
        XCTAssertEqual(today.date, local.startOfDay(for: midnight - 1))
        XCTAssertEqual(today.seconds, 2400)
        XCTAssertEqual(today.used, 6)
        XCTAssertEqual(today.screenOffSeconds, 600)
        XCTAssertEqual(today.screenOffUsed, 2)
        XCTAssertEqual(shifted.dropLast().compactMap { $0?.date }, [earlier])
        XCTAssertEqual(journal.week(ending: end), original)
        XCTAssertEqual(original[5]?.used, 3)
        XCTAssertEqual(original[6]?.used, 3)
    }

    func testEveningOnAdapterSurvivesRelaunchButDaytimeOnlyDoesNot() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for evening in [false, true] {
            var journal = BatteryUsageJournal(defaults: defaults, calendar: local)
            journal.observe(reading(80), now: midnight - 12 * 3600)
            journal.observe(reading(76, plugged: true), now: midnight - 12 * 3600 + 1800)
            if evening { journal.observe(reading(100, plugged: true), now: midnight - 600) }
            journal.flush()
            var restored = BatteryUsageJournal(defaults: defaults, calendar: local)
            let now = midnight + 300
            restored.observe(reading(100, plugged: true), now: now)
            let days = restored.buddyWeek(ending: now)
            XCTAssertEqual(days[6]?.used, evening ? 4 : nil)
            XCTAssertEqual(days[5]?.used, evening ? nil : 4)
            defaults.removePersistentDomain(forName: suite)
        }
    }

    func testEarlyWakeAndLongAdapterGapUseCalendarDay() {
        for plugged in [false, true] {
            var journal = BatteryUsageJournal(calendar: local)
            journal.observe(reading(78), now: midnight - 2400)
            journal.observe(reading(76, plugged: plugged), now: midnight - 1800)
            let wake = midnight + 9000
            if !plugged {
                journal.willSleep(at: midnight - 1800)
                journal.didWake(at: wake)
            }
            journal.observe(reading(74, plugged: plugged), now: wake)
            journal.observe(reading(73), now: wake + 600)
            XCTAssertEqual(journal.buddyWeek(ending: wake + 600), journal.week(ending: wake + 600))
        }
    }

    func testCutoffUsesLocalFourEvenWhenTheClockChanges() throws {
        for (month, day) in [(3, 8), (11, 1)] {
            let four = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: month, day: day, hour: 4)))
            let start = local.startOfDay(for: four)
            var journal = BatteryUsageJournal(calendar: local)
            journal.observe(reading(82), now: start - 900)
            journal.observe(reading(80, plugged: true), now: start - 300)
            for hour in 0..<Int(four.timeIntervalSince(start) / 3600) {
                journal.observe(reading(100, plugged: true), now: start + TimeInterval(hour * 3600))
            }
            XCTAssertEqual(journal.buddyWeek(ending: four - 1)[6]?.used, 2)
            XCTAssertEqual(journal.buddyWeek(ending: four), journal.week(ending: four))
        }
    }
}
#endif
