import Foundation
import XCTest
@testable import BatteryBar

final class BatteryUsageJournalTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_704_110_400) // January 1, 2024, UTC
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func reading(_ level: Int, ac: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: level, isCharging: ac, isConnectedToPower: ac, minutesRemaining: nil)
    }

    func testPartialLaunchTracksAwakeDrainWithoutInventingAnUnplug() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(70), now: noon)
        journal.observe(reading(69), now: noon + 300)
        journal.observe(reading(68), now: noon + 600)
        XCTAssertNil(journal.week(ending: noon)[6]?.rate, "Wait for a representative sample")
        journal.observe(reading(66), now: noon + 900)
        let day = try XCTUnwrap(journal.week(ending: noon)[6])
        XCTAssertEqual(day.seconds, 900)
        XCTAssertEqual(day.used, 4)
        XCTAssertEqual(day.rate, 16)
        XCTAssertNil(journal.current)
        XCTAssertNil(journal.minutes(at: noon + 900))
        journal.observe(reading(66, ac: true), now: noon + 920)
        XCTAssertTrue(journal.recent.isEmpty)
    }

    func testReconnectPreservesLastUnpluggedLevelWhenChargeHasAlreadyIncreased() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(90, ac: true), now: noon - 60)
        journal.observe(reading(90), now: noon)
        journal.observe(nil, now: noon + 120)
        journal.observe(reading(87), now: noon + 300)
        XCTAssertEqual(journal.current?.used, 3)
        XCTAssertEqual(journal.minutes(at: noon + 480), 8)
        journal.observe(reading(88, ac: true), now: noon + 600)
        journal.observe(reading(95, ac: true), now: noon + 900)
        XCTAssertNil(journal.current)
        XCTAssertNil(journal.minutes(at: noon + 900))
        XCTAssertEqual(journal.recent.count, 1)
        let session = try XCTUnwrap(journal.recent.first)
        XCTAssertEqual(session.start.date, noon)
        XCTAssertEqual(session.end.level, 87)
        XCTAssertEqual(session.seconds, 600)
        XCTAssertEqual(session.used, 3)
        XCTAssertEqual(journal.week(ending: noon)[6]?.used, 3)
    }

    func testOvernightSleepIsExcludedFromAwakeDrain() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        let bedtime = noon + 11 * 3600
        let morning = bedtime + 8 * 3600
        journal.observe(reading(80, ac: true), now: bedtime - 660)
        journal.observe(reading(80), now: bedtime - 600)
        journal.observe(reading(79), now: bedtime - 300)
        journal.willSleep(at: bedtime)
        journal.observe(reading(0), now: bedtime + 60)
        journal.didWake(at: morning)
        journal.observe(nil, now: morning)
        XCTAssertNil(journal.lastSleep)
        journal.observe(reading(76), now: morning + 3)
        let sleep = try XCTUnwrap(journal.overnight)
        XCTAssertEqual(sleep, journal.lastSleep)
        XCTAssertEqual(sleep.start.date, bedtime)
        XCTAssertEqual(sleep.used, 3)
        journal.observe(reading(75), now: morning + 303)
        XCTAssertEqual(journal.current?.used, 5, "The whole unplugged session includes sleep")
        let week = journal.week(ending: morning)
        XCTAssertEqual(week[5]?.seconds, 600)
        XCTAssertEqual(week[5]?.used, 1)
        XCTAssertEqual(week[6]?.seconds, 300)
        XCTAssertEqual(week[6]?.used, 1)
    }

    func testChangedPowerOrChargeGainDuringSleepBreaksContinuity() {
        for wakeReading in [reading(60, ac: true), reading(72)] {
            var journal = BatteryUsageJournal(calendar: utc)
            journal.observe(reading(70, ac: true), now: noon - 60)
            journal.observe(reading(70), now: noon)
            journal.willSleep(at: noon + 120)
            journal.didWake(at: noon + 3600)
            journal.observe(wakeReading, now: noon + 3600)
            XCTAssertNil(journal.lastSleep)
            XCTAssertNil(journal.current)
            journal.observe(reading(80, ac: true), now: noon + 3900)
            XCTAssertTrue(journal.recent.isEmpty)
        }
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(90, ac: true), now: noon)
        journal.willSleep(at: noon + 60)
        journal.didWake(at: noon + 3600)
        journal.observe(reading(75), now: noon + 3600)
        XCTAssertNil(journal.current)
        XCTAssertNil(journal.lastSleep)
    }

    func testAfternoonNapDoesNotReplaceOvernightResult() {
        var journal = BatteryUsageJournal(calendar: utc)
        let lateBedtime = noon - 10 * 3600
        journal.observe(reading(60), now: lateBedtime)
        journal.willSleep(at: lateBedtime)
        journal.didWake(at: lateBedtime + 5 * 3600)
        journal.observe(reading(58), now: lateBedtime + 5 * 3600)
        journal.observe(reading(40), now: noon)
        journal.willSleep(at: noon)
        journal.didWake(at: noon + 4 * 3600)
        journal.observe(reading(39), now: noon + 4 * 3600)
        XCTAssertEqual(journal.lastSleep?.used, 1)
        XCTAssertEqual(journal.overnight?.used, 2)
    }

    func testLocalMidnightSplitsElapsedTimeAndAttributesObservedDropOnce() {
        var west = utc
        west.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let midnight = noon - 4 * 3600
        var journal = BatteryUsageJournal(calendar: west)
        journal.observe(reading(60), now: midnight - 120)
        journal.observe(reading(59), now: midnight + 180)
        let week = journal.week(ending: midnight)
        XCTAssertEqual(week.count, 7)
        XCTAssertTrue(week.prefix(5).allSatisfy { $0 == nil })
        XCTAssertEqual(week[5]?.seconds, 120)
        XCTAssertEqual(week[5]?.used, 0)
        XCTAssertEqual(week[6]?.date, midnight)
        XCTAssertEqual(week[6]?.seconds, 180)
        XCTAssertEqual(week[6]?.used, 1)
    }

    func testStaleSamplesInvalidReadingsAndClockRollbackAreNotUsage() {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(85, ac: true), now: noon - 60)
        journal.observe(reading(85), now: noon)
        journal.observe(reading(101), now: noon + 300)
        journal.willSleep(at: noon + 1200)
        journal.didWake(at: noon + 7200)
        journal.observe(reading(40), now: noon + 7200)
        XCTAssertNil(journal.lastSleep)
        XCTAssertNil(journal.current)
        journal.observe(reading(32), now: noon + 10800)
        journal.observe(reading(25), now: noon + 10200)
        XCTAssertNil(journal.week(ending: noon)[6])
        XCTAssertTrue(journal.recent.isEmpty)
    }

    func testPersistenceIsBoundedAndDoesNotResumeOpenSessions() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var journal = BatteryUsageJournal(defaults: defaults, calendar: utc)
        for index in 0..<35 {
            let day = noon + Double(index) * 86400
            let start = index == 0 ? day - 10 * 3600 : day
            let wake = start + (index == 0 ? 4 * 3600 : 600)
            journal.observe(reading(80, ac: true), now: start - 60)
            journal.observe(reading(80), now: start)
            journal.willSleep(at: start + 300)
            journal.didWake(at: wake)
            journal.observe(reading(79), now: wake)
            journal.observe(reading(78, ac: true), now: wake + 300)
        }
        let lastDay = noon + 34 * 86400
        journal.observe(reading(78), now: lastDay + 1200)
        XCTAssertNotNil(journal.current)
        journal.flush()
        var restored = BatteryUsageJournal(defaults: defaults, calendar: utc)
        XCTAssertEqual(restored.recent, journal.recent)
        XCTAssertEqual(restored.recent.count, 32)
        XCTAssertEqual(restored.recent.first?.start.date, lastDay)
        XCTAssertEqual(restored.recent.last?.start.date, noon + 3 * 86400)
        XCTAssertEqual(restored.lastSleep?.start.date, lastDay + 300)
        XCTAssertNil(restored.overnight, "Old sleep periods should expire as well")
        XCTAssertEqual(restored.week(ending: lastDay).compactMap { $0 }.count, 7)
        XCTAssertNil(restored.week(ending: lastDay - 7 * 86400)[6])
        XCTAssertNil(restored.current)
        restored.observe(reading(80, ac: true), now: lastDay + 1500)
        XCTAssertEqual(restored.recent, journal.recent)
    }

    func testMissedWakeReadingDoesNotInventSleepDrain() {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(87), now: noon)
        journal.willSleep(at: noon + 60)
        journal.didWake(at: noon + 3600)
        journal.observe(nil, now: noon + 3600)
        journal.observe(reading(65), now: noon + 4500)
        XCTAssertNil(journal.lastSleep)
    }
}
