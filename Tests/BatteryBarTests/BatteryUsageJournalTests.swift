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

    private func held(_ level: Int) -> BatterySnapshot {
        BatterySnapshot(percentage: level, isCharging: false, isConnectedToPower: true, minutesRemaining: nil)
    }

    func testChargingSessionSeparatesHoldsFromActiveTimeAndReadsRatingOnce() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        var lookups = 0
        func rating() -> Int { lookups += 1; return 70 }
        journal.observe(reading(25), now: noon - 60, adapterWatts: rating())
        journal.observe(held(24), now: noon, adapterWatts: rating())
        XCTAssertEqual(journal.currentCharge?.partial, false)
        XCTAssertEqual(journal.currentCharge?.gained, 0)
        journal.observe(reading(24, ac: true), now: noon + 60, adapterWatts: rating())
        journal.observe(reading(30, ac: true), now: noon + 360, adapterWatts: rating())
        journal.observe(held(32), now: noon + 480, adapterWatts: rating())
        journal.observe(held(31), now: noon + 780, adapterWatts: rating())
        let live = try XCTUnwrap(journal.currentCharge)
        XCTAssertEqual(live.seconds, 780)
        XCTAssertEqual(live.chargingSeconds, 420)
        XCTAssertEqual(live.gained, 7, "Net increase, not the sum of all rises")
        XCTAssertTrue(journal.recentCharges.isEmpty)
        journal.observe(reading(31, ac: true), now: noon + 800, adapterWatts: rating())
        journal.observe(reading(35), now: noon + 1000, adapterWatts: rating())
        XCTAssertEqual(lookups, 1)
        XCTAssertNil(journal.currentCharge)
        XCTAssertEqual(journal.current?.start.level, 35)
        let charge = try XCTUnwrap(journal.recentCharges.first)
        XCTAssertEqual(charge.start.level, 24)
        XCTAssertEqual(charge.end.level, 35)
        XCTAssertEqual(charge.gained, 11)
        XCTAssertEqual(charge.seconds, 1000)
        XCTAssertEqual(charge.chargingSeconds, 620)
        XCTAssertEqual(charge.adapterWatts, 70)
        XCTAssertFalse(charge.partial)
    }

    func testAlreadyConnectedLaunchIsPartialAndIdleTimeIsNotACharge() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(held(80), now: noon)
        XCTAssertNil(journal.currentCharge)
        journal.observe(reading(80, ac: true), now: noon + 100, adapterWatts: -1)
        XCTAssertEqual(journal.currentCharge?.start.date, noon + 100)
        XCTAssertEqual(journal.currentCharge?.partial, true)
        journal.observe(held(100), now: noon + 400)
        journal.observe(held(100), now: noon + 1300)
        journal.observe(reading(99), now: noon + 1450)
        let charge = try XCTUnwrap(journal.recentCharges.first)
        XCTAssertNil(charge.adapterWatts)
        XCTAssertEqual(charge.chargingSeconds, 300)
        XCTAssertEqual(charge.gained, 20)
        XCTAssertEqual(charge.end.level, 100)
        journal.observe(held(99), now: noon + 1500)
        journal.observe(reading(99), now: noon + 1550)
        XCTAssertEqual(journal.recentCharges, [charge])
    }

    func testChargingDoesNotCountSleepStaleOrInvalidIntervals() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(35), now: noon - 1)
        journal.observe(reading(35, ac: true), now: noon)
        journal.observe(reading(40, ac: true), now: noon + 300)
        journal.willSleep(at: noon + 300)
        journal.didWake(at: noon + 900)
        journal.observe(reading(47, ac: true), now: noon + 900)
        journal.observe(nil, now: noon + 1000)
        journal.observe(reading(48, ac: true), now: noon + 1100)
        journal.observe(reading(52, ac: true), now: noon + 5000)
        journal.observe(reading(101, ac: true), now: noon + 5001)
        journal.observe(reading(53, ac: true), now: noon + 5050)
        journal.observe(reading(54, ac: true), now: noon + 5100)
        journal.willSleep(at: noon + 5100)
        journal.didWake(at: noon + 5400)
        journal.observe(reading(51), now: noon + 5400)
        let charge = try XCTUnwrap(journal.recentCharges.first)
        XCTAssertEqual(charge.chargingSeconds, 350)
        XCTAssertEqual(charge.end, .init(date: noon + 5100, level: 54))
        XCTAssertEqual(charge.gained, 19)
        XCTAssertNil(journal.currentCharge)
        XCTAssertNil(journal.current, "Unplug while asleep is not an observed unplug")
        XCTAssertTrue(journal.sleeps.isEmpty, "No battery-only sleep observed")
    }

    func testClockRollbackRestartsPartialCharge() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(51), now: noon - 30)
        journal.observe(reading(51, ac: true), now: noon)
        journal.observe(reading(53, ac: true), now: noon + 300)
        journal.observe(reading(54, ac: true), now: noon + 100)
        let charge = try XCTUnwrap(journal.currentCharge)
        XCTAssertTrue(charge.partial)
        XCTAssertEqual(charge.start.date, noon + 100)
        XCTAssertEqual(charge.chargingSeconds, 0)
        XCTAssertTrue(journal.recentCharges.isEmpty)
    }

    func testFinishingCountsAsChargingButFullyChargedDoesNot() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(99), now: noon - 60)
        let finishing = BatterySnapshot(percentage: 100, isCharging: false, isConnectedToPower: true,
                                        isFinishingCharge: true, minutesRemaining: nil)
        journal.observe(finishing, now: noon)
        journal.observe(held(100), now: noon + 300)
        journal.observe(held(100), now: noon + 600)
        XCTAssertEqual(journal.timeline(ending: noon + 600).map(\.charging), [false, true, false, false])
        XCTAssertEqual(journal.currentCharge?.chargingSeconds, 300)
    }

    func testChargeHistoryIsBoundedAndDoesNotResumeOnLaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var journal = BatteryUsageJournal(defaults: defaults, calendar: utc)
        journal.observe(reading(20), now: noon - 60)
        for index in 0..<35 {
            let start = noon + Double(index * 600)
            journal.observe(reading(20, ac: true), now: start, adapterWatts: 67)
            journal.observe(reading(25), now: start + 300)
        }
        journal.observe(reading(25, ac: true), now: noon + 35 * 600)
        journal.flush()
        let restored = BatteryUsageJournal(defaults: defaults, calendar: utc)
        XCTAssertEqual(restored.recentCharges, journal.recentCharges)
        XCTAssertEqual(restored.recentCharges.count, 32)
        XCTAssertEqual(restored.recentCharges.first?.start.date, noon + 34 * 600)
        XCTAssertEqual(restored.recentCharges.last?.start.date, noon + 3 * 600)
        XCTAssertNil(restored.currentCharge)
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

    func testDenseTimelineCoversAWholeDayAndPreservesLatestLevel() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        let start = noon - 86_400
        for minute in -60...0 {
            journal.observe(reading(100, ac: true), now: start + Double(minute * 60))
        }
        for minute in 1...1440 {
            journal.observe(reading(100 - minute % 80), now: start + Double(minute * 60))
        }
        let points = journal.timeline(ending: noon)
        XCTAssertEqual(points.first?.date, start)
        XCTAssertTrue(try XCTUnwrap(points.first).startsSegment)
        XCTAssertFalse(points.dropFirst().contains(where: \.startsSegment))
        XCTAssertEqual(points.last?.date, noon)
        XCTAssertLessThanOrEqual(points.count, 578)
        journal.observe(reading(75), now: noon + 10)
        journal.observe(reading(74), now: noon + 15)
        journal.observe(reading(73), now: noon + 20)
        let newer = journal.timeline(ending: noon + 20)
        XCTAssertGreaterThan(try XCTUnwrap(newer.first).date, start)
        XCTAssertEqual(newer.suffix(2).map(\.date), [noon, noon + 20])
        XCTAssertEqual(newer.last?.level, 73)
        XCTAssertTrue(journal.timeline(ending: noon + 86_421).isEmpty)
    }

    func testTimelineBreaksAtSleepInvalidSamplesGapsRollbackAndRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var journal = BatteryUsageJournal(defaults: defaults, calendar: utc)
        journal.observe(reading(90), now: noon)
        journal.willSleep(at: noon + 10)
        journal.didWake(at: noon + 120)
        journal.observe(reading(88), now: noon + 121)
        journal.observe(reading(87), now: noon + 145)
        XCTAssertEqual(journal.timeline(ending: noon + 145).map(\.startsSegment), [true, true])
        journal.observe(reading(86), now: noon + 300)
        journal.observe(nil, now: noon + 360)
        journal.observe(reading(125), now: noon + 390)
        journal.observe(reading(85), now: noon + 600)
        journal.observe(reading(80), now: noon + 3600)
        let points = journal.timeline(ending: noon + 3600)
        XCTAssertEqual(points.map(\.level), [90, 87, 86, 85, 80])
        XCTAssertEqual(points.map(\.startsSegment), [true, true, false, true, true])
        journal.observe(reading(83), now: noon + 900)
        journal.flush()
        var restored = BatteryUsageJournal(defaults: defaults, calendar: utc)
        restored.observe(reading(82), now: noon + 950)
        let restoredPoints = restored.timeline(ending: noon + 3600)
        XCTAssertEqual(restoredPoints.map(\.level), [90, 87, 86, 85, 83, 82])
        XCTAssertTrue(restoredPoints.suffix(2).allSatisfy(\.startsSegment))
    }

    func testScreenOffDrainRequiresBracketedReadingsAndExcludesSleepAndAdapterTime() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(95, ac: true), now: noon - 300)
        journal.screenDidSleep(at: noon - 180)
        journal.screenDidWake(at: noon - 30)
        journal.observe(reading(95), now: noon)
        journal.screenDidSleep(at: noon + 180)
        journal.screenDidSleep(at: noon + 190)
        journal.observe(reading(93), now: noon + 300) // Mixed usage, not necessarily a screen-off drop.
        journal.observe(reading(92), now: noon + 600)
        journal.screenDidWake(at: noon + 660)
        journal.screenDidWake(at: noon + 690)
        journal.observe(reading(91), now: noon + 900)
        journal.screenDidSleep(at: noon + 960)
        journal.willSleep(at: noon + 990)
        journal.screenDidWake(at: noon + 1100)
        journal.didWake(at: noon + 2000)
        journal.observe(reading(89), now: noon + 2000)
        journal.observe(reading(88), now: noon + 2300)
        let day = try XCTUnwrap(journal.week(ending: noon)[6])
        XCTAssertEqual(day.screenOffSeconds, 510)
        XCTAssertEqual(day.screenOffUsed, 1)
        XCTAssertEqual(journal.lastSleep?.used, 2)
        XCTAssertEqual(day.seconds, 1290)
        XCTAssertEqual(day.used, 5)
    }

    func testShortDisplaySleepsSplitAtMidnightWithoutSynthesizingReadings() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        let midnight = noon + 43_200
        journal.observe(reading(75), now: midnight - 120)
        journal.screenDidSleep(at: midnight - 90)
        journal.screenDidWake(at: midnight + 60)
        journal.screenDidSleep(at: midnight + 100)
        journal.screenDidWake(at: midnight + 130)
        journal.observe(reading(74), now: midnight + 180)
        let week = journal.week(ending: midnight)
        XCTAssertEqual(week[5]?.screenOffSeconds, 90)
        XCTAssertEqual(week[6]?.screenOffSeconds, 90)
        XCTAssertEqual(week[6]?.screenOffUsed, 0)
        XCTAssertEqual(journal.timeline(ending: midnight + 180).count, 2)
    }

    func testLegacyRecordsAndCoalescedAdapterPersistence() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "BatteryUsageJournal.v1"
        let midnight = utc.startOfDay(for: noon)
        let legacy = """
        {"days":[{"date":\(midnight.timeIntervalSinceReferenceDate),"seconds":1200,"used":8}],"sessions":[],"sleeps":[]}
        """
        defaults.set(Data(legacy.utf8), forKey: key)
        var journal = BatteryUsageJournal(defaults: defaults, calendar: utc)
        let day = try XCTUnwrap(journal.week(ending: noon)[6])
        XCTAssertEqual(day.used, 8)
        XCTAssertEqual(day.screenOffUsed, 0)
        XCTAssertEqual(day.screenOffSeconds, 0)
        XCTAssertTrue(journal.recentCharges.isEmpty)
        XCTAssertTrue(journal.timeline(ending: noon).isEmpty)
        let full = BatterySnapshot(percentage: 100, isCharging: false, isConnectedToPower: true, minutesRemaining: nil)
        journal.observe(full, now: noon)
        let saved = defaults.data(forKey: key)
        journal.observe(full, now: noon + 900)
        XCTAssertEqual(defaults.data(forKey: key), saved)
        journal.willSleep(at: noon + 960)
        let restored = BatteryUsageJournal(defaults: defaults, calendar: utc)
        XCTAssertEqual(restored.week(ending: noon)[6], day)
        XCTAssertEqual(restored.timeline(ending: noon + 960).map(\.date), [noon, noon + 900])
    }

    func testHistoryExportsIncludeOnlyRecordedUsageAndAlignedColumns() throws {
        var journal = BatteryUsageJournal(calendar: utc)
        journal.observe(reading(84, ac: true), now: noon - 60)
        journal.observe(reading(84), now: noon)
        journal.screenDidSleep(at: noon)
        journal.observe(reading(82), now: noon + 300)
        journal.willSleep(at: noon + 300)
        journal.didWake(at: noon + 900)
        journal.observe(reading(81), now: noon + 900)
        journal.observe(reading(81, ac: true), now: noon + 1200, adapterWatts: 70)
        let end = noon + 1500
        journal.observe(reading(86), now: end)
        let json = try JSONSerialization.jsonObject(with: journal.exportJSON(now: end))
        let payload = try XCTUnwrap(json as? [String: [[String: Any]]])
        XCTAssertEqual(Set(payload.keys), ["days", "sessions", "sleeps", "timeline", "charges"])
        // This fixture starts mid-charge, then observes an entire second charge.
        XCTAssertEqual(payload["charges"]?.count, 2)
        XCTAssertEqual(payload["charges"]?.first?["partial"] as? Bool, true)
        let charge = try XCTUnwrap(payload["charges"]?.last)
        XCTAssertEqual(charge["adapterWatts"] as? Int, 70)
        XCTAssertEqual(charge["chargingSeconds"] as? Int, 300)
        XCTAssertEqual(charge["partial"] as? Bool, false)
        XCTAssertEqual(payload["days"]?.first?["screenOffUsed"] as? Int, 2)
        XCTAssertEqual(payload["timeline"]?.count, journal.timeline(ending: end).count)
        let rows = journal.exportCSV(now: end).split(separator: "\n").map {
            $0.split(separator: ",", omittingEmptySubsequences: false)
        }
        XCTAssertTrue(rows.allSatisfy { $0.count == 16 })
        XCTAssertEqual(Set(rows.map { String($0[0]) }), ["kind", "day", "session", "sleep", "charge", "reading"])
        let chargeRow = try XCTUnwrap(rows.last { $0[0] == "charge" })
        XCTAssertEqual(Array(chargeRow.suffix(4)), ["5", "300", "70", "false"])
        XCTAssertEqual(rows.last?[1], "2024-01-01T12:25:00Z")
        XCTAssertEqual(rows.last?[9], "false")
        XCTAssertEqual(rows[1][7], "300")
        XCTAssertEqual(rows[1][8], "2")
    }
}
