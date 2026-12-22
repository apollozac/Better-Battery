import Foundation
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryHealthJournalTests: XCTestCase {
    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    func testMonthlyCyclesUseOnlyCurrentMonthAndLocalDays() throws {
        var journal = BatteryHealthJournal(calendar: utc)
        let first = date("2026-02-01T01:30:00Z")
        let second = date("2026-02-02T22:00:00Z")
        let third = date("2026-02-04T12:00:00Z")
        journal.record(health(cycles: 400), at: date("2026-01-31T00:00:00Z"), calendar: utc)
        journal.record(health(cycles: 405), at: first, calendar: utc)
        XCTAssertNil(journal.monthlyCycles(at: first, calendar: utc))
        journal.record(health(cycles: 406), at: second, calendar: utc)
        journal.record(health(cycles: 409), at: third, calendar: utc)
        let month = try XCTUnwrap(journal.monthlyCycles(at: third, calendar: utc))
        XCTAssertEqual(month.baseline, first)
        XCTAssertEqual(month.added, 4)
        var west = utc
        west.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let local = try XCTUnwrap(journal.monthlyCycles(at: third, calendar: west))
        XCTAssertEqual(local.baseline, second, "The first UTC reading is still in January in California")
        XCTAssertEqual(local.added, 3)
        XCTAssertNil(journal.monthlyCycles(at: second, calendar: utc), "Do not count future readings")
        XCTAssertNil(journal.monthlyCycles(at: date("2026-03-01T00:00:00Z"), calendar: utc))
        XCTAssertNil(journal.monthlyCycles(at: Date(timeIntervalSinceReferenceDate: .infinity), calendar: utc))
    }

    func testMonthlyCyclesHandleIncompleteDaysAndCounterResets() throws {
        var journal = BatteryHealthJournal(calendar: utc)
        let first = date("2026-05-04T18:00:00Z")
        let second = date("2026-05-05T01:00:00Z")
        let third = date("2026-05-06T12:00:00Z")
        journal.record(health(cycles: nil), at: date("2026-05-03T12:00:00Z"), calendar: utc)
        journal.record(health(cycles: 100), at: first, calendar: utc)
        XCTAssertNil(journal.monthlyCycles(at: first, calendar: utc))
        journal.record(health(cycles: 100), at: second, calendar: utc)
        XCTAssertEqual(journal.monthlyCycles(at: second, calendar: utc)?.added, 0)
        XCTAssertEqual(journal.monthlyCycles(at: second, calendar: utc)?.baseline, first)
        var west = utc
        west.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertNil(journal.monthlyCycles(at: second, calendar: west), "Both readings are on May 4 locally")
        journal.record(health(cycles: nil), at: third, calendar: utc)
        XCTAssertNil(journal.monthlyCycles(at: third, calendar: utc))
        journal.record(health(cycles: 1), at: third.addingTimeInterval(60), calendar: utc)
        XCTAssertTrue(journal.hasPendingCycleReset)
        XCTAssertNil(journal.monthlyCycles(at: third.addingTimeInterval(60), calendar: utc))
        let reset = date("2026-05-07T12:00:00Z")
        journal.record(health(cycles: 2), at: reset, calendar: utc)
        XCTAssertNil(journal.monthlyCycles(at: reset, calendar: utc))
        let last = date("2026-05-09T12:00:00Z")
        journal.record(health(cycles: 5), at: last, calendar: utc)
        let month = try XCTUnwrap(journal.monthlyCycles(at: last, calendar: utc))
        XCTAssertEqual(month.baseline, reset)
        XCTAssertEqual(month.added, 3)
    }

    func testDailyDeduplicationAndBoundsPreserveFirstBaseline() {
        var journal = BatteryHealthJournal(maximumEntries: 3, calendar: utc)
        let start = date("2026-01-01T12:00:00Z")
        for day in 0..<10 {
            let observation = start.addingTimeInterval(Double(day) * 86_400)
            XCTAssertTrue(journal.record(health(capacity: 95 - day, cycles: 400 + day), at: observation, calendar: utc))
            XCTAssertFalse(journal.record(health(capacity: 90, cycles: 500 + day), at: observation.addingTimeInterval(600), calendar: utc))
        }
        XCTAssertEqual(journal.entries.count, 3)
        XCTAssertEqual(journal.entries.map(\.date), [start, start.addingTimeInterval(8 * 86_400), start.addingTimeInterval(9 * 86_400)])
        XCTAssertEqual(journal.entries.first?.maximumCapacity, 95)
        XCTAssertEqual(journal.comparisonBaseline?.date, start)
        XCTAssertEqual(journal.comparisonLatest?.maximumCapacity, 86)
    }

    func testCycleResetStartsNewComparisonWithoutDiscardingOriginalBaseline() {
        var journal = BatteryHealthJournal(maximumEntries: 3, calendar: utc)
        let start = date("2026-01-01T12:00:00Z")
        journal.record(health(capacity: 90, cycles: 400), at: start, calendar: utc)
        journal.record(health(capacity: 89, cycles: 410), at: start.addingTimeInterval(86_400), calendar: utc)
        let resetDate = start.addingTimeInterval(2 * 86_400)
        journal.record(health(capacity: 100, cycles: 2), at: resetDate, calendar: utc)
        XCTAssertTrue(journal.entries.last?.cycleCountReset == true)
        XCTAssertNil(journal.comparison)
        for day in 3..<10 {
            journal.record(health(capacity: 99, cycles: day), at: start.addingTimeInterval(Double(day) * 86_400), calendar: utc)
        }
        XCTAssertEqual(journal.entries.count, 3)
        XCTAssertEqual(journal.entries.first?.date, start)
        XCTAssertEqual(journal.comparisonBaseline?.date, resetDate)
        XCTAssertEqual(journal.comparisonBaseline?.cycleCount, 2)
        XCTAssertEqual(journal.comparisonLatest?.cycleCount, 9)
    }

    func testSameDayCounterDropSuppressesComparisonUntilTwoNewDailyPointsExist() {
        var journal = BatteryHealthJournal(calendar: utc)
        let start = date("2026-01-01T12:00:00Z")
        journal.record(health(capacity: 90, cycles: 400), at: start, calendar: utc)
        journal.record(health(capacity: 90, cycles: 401), at: start.addingTimeInterval(86_400), calendar: utc)
        XCTAssertNotNil(journal.comparison)
        XCTAssertTrue(journal.record(health(capacity: 100, cycles: 1), at: start.addingTimeInterval(86_460), calendar: utc))
        XCTAssertEqual(journal.entries.count, 2)
        XCTAssertTrue(journal.hasPendingCycleReset)
        XCTAssertNil(journal.comparison)
        journal.record(health(capacity: 100, cycles: 2), at: start.addingTimeInterval(2 * 86_400), calendar: utc)
        XCTAssertFalse(journal.hasPendingCycleReset)
        XCTAssertNil(journal.comparison)
        journal.record(health(capacity: 99, cycles: 3), at: start.addingTimeInterval(3 * 86_400), calendar: utc)
        XCTAssertEqual(journal.comparisonBaseline?.cycleCount, 2)
        XCTAssertEqual(journal.comparisonLatest?.cycleCount, 3)
    }

    func testCalendarDaysHandleDSTTimeZoneChangesAndClockRollback() {
        var chicago = Calendar(identifier: .gregorian)
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        var journal = BatteryHealthJournal(calendar: chicago)
        let beforeFallback = date("2026-11-01T06:30:00Z")
        journal.record(health(), at: beforeFallback, calendar: chicago)
        XCTAssertFalse(journal.record(health(), at: date("2026-11-01T07:30:00Z"), calendar: chicago))
        XCTAssertTrue(journal.record(health(), at: date("2026-11-02T07:30:00Z"), calendar: chicago))
        let original = journal
        XCTAssertFalse(journal.record(health(), at: date("2026-10-31T12:00:00Z"), calendar: chicago))
        XCTAssertEqual(journal, original)

        var west = Calendar(identifier: .gregorian)
        west.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var changedZone = BatteryHealthJournal(calendar: utc)
        changedZone.record(health(), at: date("2026-12-10T23:30:00Z"), calendar: utc)
        XCTAssertFalse(changedZone.record(health(), at: date("2026-12-11T00:30:00Z"), calendar: west))
        XCTAssertEqual(changedZone.entries.count, 1)
    }

    func testInvalidReadingsAreFilteredWithoutCreatingFakeHistory() {
        var journal = BatteryHealthJournal(calendar: utc)
        let today = date("2026-12-10T12:00:00Z")
        XCTAssertFalse(journal.record(health(capacity: 101, cycles: -1), at: today, calendar: utc))
        XCTAssertFalse(journal.record(BatteryHealthSnapshot(condition: "Good", maximumCapacity: nil, cycleCount: nil), at: today, calendar: utc))
        XCTAssertFalse(journal.record(health(), at: Date(timeIntervalSinceReferenceDate: .infinity), calendar: utc))
        XCTAssertTrue(journal.entries.isEmpty)
        XCTAssertTrue(journal.record(health(capacity: -3, cycles: 0), at: today, calendar: utc))
        XCTAssertNil(journal.entries.first?.maximumCapacity)
        XCTAssertEqual(journal.entries.first?.cycleCount, 0)
        XCTAssertNil(BatteryHealthJournal.validated(BatteryHealthSnapshot(condition: " \n", maximumCapacity: 101, cycleCount: -1)))
        XCTAssertEqual(BatteryHealthJournal.validated(BatteryHealthSnapshot(condition: " Good ", maximumCapacity: nil, cycleCount: nil))?.condition, "Good")
    }

    func testCachePersistsSuccessfulReadingAcrossRelaunchWithoutExtraReadsOrWrites() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock(date("2026-12-10T12:00:00Z"))
        let reader = TestReader([health()])
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, now: { clock.value }, reader: { reader.read() })
        XCTAssertEqual(defaults.stateReads, 1)
        XCTAssertEqual(defaults.stateWrites, 0)
        let first = await cache.refreshIfNeeded()
        XCTAssertEqual(first, health())
        XCTAssertEqual(reader.count, 1)
        XCTAssertEqual(defaults.stateWrites, 1)
        XCTAssertEqual(cache.lastRefresh, clock.value)
        cache.recordSuccessfulSnapshot(health(), at: clock.value)
        XCTAssertEqual(defaults.stateWrites, 1, "An identical successful state must not write again")

        let restored = BatteryHealthCache(defaults: defaults, calendar: utc, now: { clock.value }, reader: { reader.read() })
        XCTAssertEqual(restored.snapshot, cache.snapshot)
        XCTAssertEqual(restored.lastRefresh, cache.lastRefresh)
        XCTAssertEqual(restored.journal, cache.journal)
        XCTAssertEqual(defaults.stateReads, 2)
        _ = await restored.refreshIfNeeded()
        _ = await restored.refreshIfNeeded()
        XCTAssertEqual(reader.count, 1)
        XCTAssertEqual(defaults.stateWrites, 1)
    }

    func testFailedReadKeepsLastSuccessAndThrottlesRetriesWithoutPersistingFailure() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let originalDate = date("2026-12-10T10:00:00Z")
        let clock = TestClock(originalDate.addingTimeInterval(2 * 60 * 60))
        let updated = health(capacity: 91, cycles: 405)
        let reader = TestReader([nil, updated])
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, now: { clock.value }, reader: { reader.read() })
        cache.recordSuccessfulSnapshot(health(), at: originalDate)
        let originalJournal = cache.journal
        let failureResult = await cache.refreshIfNeeded()
        XCTAssertEqual(failureResult, health())
        XCTAssertEqual(cache.lastRefresh, originalDate)
        XCTAssertEqual(cache.journal, originalJournal)
        XCTAssertTrue(cache.lastAttemptFailed)
        XCTAssertEqual(defaults.stateWrites, 1)
        _ = await cache.refreshIfNeeded()
        XCTAssertEqual(reader.count, 1)
        clock.value = clock.value.addingTimeInterval(BatteryHealthCache.failureRetryInterval + 1)
        let successResult = await cache.refreshIfNeeded()
        XCTAssertEqual(successResult, updated)
        XCTAssertEqual(cache.lastRefresh, clock.value)
        XCTAssertFalse(cache.lastAttemptFailed)
        XCTAssertEqual(reader.count, 2)
        XCTAssertEqual(defaults.stateWrites, 2)
        XCTAssertEqual(cache.journal.entries.count, 1, "Successful same-day retries update the cache, not the daily baseline")
    }

    func testNextCalendarDayRefreshesEvenWithinHourlyLifetime() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock(date("2026-12-11T00:05:00Z"))
        let reader = TestReader([health(capacity: 91, cycles: 405)])
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, now: { clock.value }, reader: { reader.read() })
        cache.recordSuccessfulSnapshot(health(), at: date("2026-12-10T23:55:00Z"))
        XCTAssertTrue(cache.needsRefresh(at: clock.value))
        _ = await cache.refreshIfNeeded()
        XCTAssertEqual(reader.count, 1)
        XCTAssertEqual(cache.journal.entries.count, 2)
        XCTAssertEqual(cache.comparisonDatesForTest, [date("2026-12-10T23:55:00Z"), clock.value])
    }

    func testInvalidAndMissingReadingsDoNotCreateSuccessOrPersistence() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock(date("2026-12-10T12:00:00Z"))
        let reader = TestReader([BatteryHealthSnapshot(condition: "", maximumCapacity: 400, cycleCount: -1), nil])
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, now: { clock.value }, reader: { reader.read() })
        let first = await cache.refreshIfNeeded()
        XCTAssertNil(first)
        XCTAssertNil(cache.lastRefresh)
        clock.value = clock.value.addingTimeInterval(61)
        let second = await cache.refreshIfNeeded()
        XCTAssertNil(second)
        XCTAssertNil(cache.snapshot)
        XCTAssertNil(cache.lastRefresh)
        XCTAssertTrue(cache.journal.entries.isEmpty)
        XCTAssertEqual(defaults.stateWrites, 0)
    }

    func testRollbackRefreshesCacheWithoutBackdatingJournal() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let previousDate = date("2026-12-11T12:00:00Z")
        let clock = TestClock(date("2026-12-10T12:00:00Z"))
        let reader = TestReader([health(capacity: 91, cycles: 401)])
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, now: { clock.value }, reader: { reader.read() })
        cache.recordSuccessfulSnapshot(health(), at: previousDate)
        XCTAssertTrue(cache.needsRefresh(at: clock.value))
        _ = await cache.refreshIfNeeded()
        XCTAssertEqual(cache.lastRefresh, clock.value, "Last success records the actual current clock, not an invented future time")
        XCTAssertEqual(cache.snapshot?.cycleCount, 401)
        XCTAssertEqual(cache.journal.entries.map(\.date), [previousDate])
        XCTAssertFalse(cache.needsRefresh(at: clock.value.addingTimeInterval(60)))
    }

    func testSameDayResetSuppressionSurvivesRelaunch() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstDay = date("2026-12-09T12:00:00Z")
        let secondDay = date("2026-12-10T12:00:00Z")
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, reader: { nil })
        cache.recordSuccessfulSnapshot(health(), at: firstDay)
        cache.recordSuccessfulSnapshot(health(cycles: 401), at: secondDay)
        cache.recordSuccessfulSnapshot(health(capacity: 100, cycles: 1), at: secondDay.addingTimeInterval(60))
        XCTAssertTrue(cache.journal.hasPendingCycleReset)
        let restored = BatteryHealthCache(defaults: defaults, calendar: utc, reader: { nil })
        XCTAssertEqual(restored.journal, cache.journal)
        XCTAssertNil(restored.journal.comparison)
        XCTAssertEqual(restored.snapshot?.cycleCount, 1)
        XCTAssertEqual(restored.lastRefresh, secondDay.addingTimeInterval(60))
    }

    func testConcurrentWindowsShareOneReadAndOneCompletion() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let started = expectation(description: "The background read started")
        let gate = DispatchSemaphore(value: 0)
        let reader = TestReader([health()])
        let today = date("2026-12-10T12:00:00Z")
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, now: { today }, reader: {
            started.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            return reader.read()
        })
        let firstWindow = Task { await cache.refreshIfNeeded() }
        let secondWindow = Task { await cache.refreshIfNeeded() }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertNotNil(cache.refreshTask)
        gate.signal()
        let first = await firstWindow.value
        let second = await secondWindow.value
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, health())
        XCTAssertEqual(reader.count, 1)
        XCTAssertNil(cache.refreshTask)
        XCTAssertEqual(defaults.stateWrites, 1)
        XCTAssertEqual(cache.journal.entries.count, 1)
    }

    func testCorruptPersistenceDoesNotInventAReadingOrRewriteStorageOnOpen() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not a health journal".utf8), forKey: BatteryHealthCache.persistenceKey)
        let cache = BatteryHealthCache(defaults: defaults, calendar: utc, reader: { nil })
        XCTAssertNil(cache.snapshot)
        XCTAssertNil(cache.lastRefresh)
        XCTAssertTrue(cache.journal.entries.isEmpty)
        XCTAssertEqual(defaults.stateWrites, 1)
    }

    private func health(capacity: Int? = 92, cycles: Int? = 400) -> BatteryHealthSnapshot {
        BatteryHealthSnapshot(condition: "Good", maximumCapacity: capacity, cycleCount: cycles)
    }

    private func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }

    private func makeDefaults() throws -> (CountingDefaults, String) {
        let suite = "BetterBattery.HealthJournalTests.\(UUID().uuidString)"
        return (try XCTUnwrap(CountingDefaults(suiteName: suite)), suite)
    }

    private final class TestClock {
        var value: Date
        init(_ value: Date) { self.value = value }
    }

    private final class TestReader: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [BatteryHealthSnapshot?]
        private var reads = 0
        init(_ results: [BatteryHealthSnapshot?]) { self.results = results }
        var count: Int { lock.withLock { reads } }
        func read() -> BatteryHealthSnapshot? {
            lock.withLock {
                reads += 1
                return results.isEmpty ? nil : results.removeFirst()
            }
        }
    }

    private final class CountingDefaults: UserDefaults, @unchecked Sendable {
        private(set) var stateReads = 0
        private(set) var stateWrites = 0
        override func data(forKey defaultName: String) -> Data? {
            if defaultName == "BatteryHealthState.v1" { stateReads += 1 }
            return super.data(forKey: defaultName)
        }
        override func set(_ value: Any?, forKey defaultName: String) {
            if defaultName == "BatteryHealthState.v1" { stateWrites += 1 }
            super.set(value, forKey: defaultName)
        }
    }
}

@MainActor
private extension BatteryHealthCache {
    var comparisonDatesForTest: [Date] {
        journal.comparison.map { [$0.first.date, $0.last.date] } ?? []
    }
}
