#if !APP_STORE
import Foundation
import XCTest
@testable import BatteryBar

final class BuddyInsightsTests: XCTestCase {
    private let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 12, hour: 12))!

    private func reading(_ level: Int, plugged: Bool = false, charging: Bool = false) -> BatterySnapshot {
        .init(percentage: level, isCharging: charging, isConnectedToPower: plugged, minutesRemaining: nil)
    }

    private func trace(_ levels: [Int], history: BatteryUsageJournal = .init()) -> BuddyInsights {
        var journal = history
        for (index, level) in levels.enumerated() {
            journal.observe(reading(level), now: noon + Double(index) * 300)
        }
        return .init(snapshot: reading(levels.last!), journal: journal,
                     date: noon + Double(levels.count - 1) * 300, lowPower: false)
    }

    func testForecastRequiresSteadyObservedDrainAndANearbyLowerTarget() throws {
        let sample = trace([75, 74, 73, 72, 71, 70, 69])
        let pace = try XCTUnwrap(sample.pace)
        XCTAssertEqual(pace.hourly, 12)
        XCTAssertEqual(pace.minutes(from: 69, to: 60), 45)
        XCTAssertEqual(sample.tips(target: 60).first?.kind, .target)
        XCTAssertNotNil(sample.tips(target: 60).first?.evidence)
        for target in [0, 20, 68, 69, 80] {
            XCTAssertNil(pace.minutes(from: 69, to: target))
        }
        for levels in [[75, 74, 73], [75, 75, 75, 74, 74, 73, 73], [75, 74, 74, 74, 72, 70, 69],
                       [75, 74, 73, 76, 71, 70, 69]] {
            XCTAssertFalse(trace(levels).tips(target: 60).contains { $0.kind == .target })
        }
    }

    func testForecastDoesNotBridgeSleepGapsOrAdapterUse() {
        let sample = trace([75, 74, 73, 72, 71, 70, 69])
        let end = sample.date
        func pace(_ journal: BatteryUsageJournal, at time: Date) -> BuddyInsights.Pace? {
            BuddyInsights(snapshot: reading(69), journal: journal, date: time, lowPower: false).pace
        }
        XCTAssertNil(pace(sample.journal, at: end + 601))
        for interruption in [nil, reading(69, plugged: true)] {
            var journal = sample.journal
            journal.observe(interruption, now: end + 300)
            journal.observe(reading(69), now: end + 600)
            XCTAssertNil(pace(journal, at: end + 600))
        }
        var journal = sample.journal
        journal.observe(reading(69, plugged: true), now: end + 5)
        journal.observe(reading(69), now: end + 10)
        XCTAssertNil(pace(journal, at: end + 10))
        journal = sample.journal
        journal.willSleep(at: end)
        journal.didWake(at: end + 300)
        journal.observe(reading(69), now: end + 300)
        XCTAssertNil(pace(journal, at: end + 300))
    }

    func testFasterPaceNeedsTwoPriorDaysAndTwoHoursOfObservations() {
        var journal = BatteryUsageJournal()
        let levels = [75, 74, 73, 72, 71, 70, 69]
        for offset in [-2, -1] {
            let start = noon + Double(offset) * 86400
            journal.observe(reading(85), now: start)
            journal.observe(reading(82), now: start + 1800)
            XCTAssertFalse(trace(levels, history: journal).tips(target: 60).contains { $0.kind == .pace })
            journal.observe(reading(79), now: start + 3600)
        }
        let sample = trace(levels, history: journal)
        XCTAssertEqual(sample.today.comparison?.recent, 6)
        XCTAssertEqual(sample.tips(target: 60).first?.kind, .pace)
        XCTAssertFalse(trace([75, 75, 74, 74, 73, 73, 72], history: journal)
            .tips(target: 60).contains { $0.kind == .pace })
    }

    func testScreenOffAndSleepLossUseSeparateEvidenceAndSleepAdviceExpires() {
        var journal = BatteryUsageJournal()
        journal.observe(reading(80), now: noon)
        journal.screenDidSleep(at: noon)
        journal.observe(reading(78), now: noon + 600)
        journal.willSleep(at: noon + 600)
        journal.didWake(at: noon + 4200)
        journal.observe(reading(75), now: noon + 4200)
        func kinds(at time: Date) -> [BuddyInsights.Tip.Kind] {
            BuddyInsights(snapshot: reading(75), journal: journal, date: time, lowPower: false)
                .tips(target: nil).map(\.kind)
        }
        let now = kinds(at: noon + 4200)
        XCTAssertEqual(Array(now.prefix(2)), [.screenOff, .sleepLoss])
        XCTAssertFalse(now.contains(.sleep))
        XCTAssertFalse(kinds(at: noon + 4200 + 13 * 3600).contains(.sleepLoss))
    }

    func testAdvicePrioritizesLowBatteryAndRespondsToPowerState() {
        func sample(_ snapshot: BatterySnapshot, lowPower: Bool = false) -> BuddyInsights {
            .init(snapshot: snapshot, journal: .init(), date: noon, lowPower: lowPower)
        }
        let low = sample(reading(1))
        XCTAssertEqual(low.tips(target: nil, hint: .busy).first?.text, low.now)
        XCTAssertEqual(sample(reading(8)).tips(target: nil, hint: .sleep).first?.kind, .urgent)
        XCTAssertEqual(sample(reading(75)).tips(target: nil, hint: .sleep).first?.kind, .check)
        let onBattery = sample(reading(75)).tips(target: nil)
        let saving = sample(reading(75), lowPower: true).tips(target: nil)
        XCTAssertNotEqual(onBattery.first?.text, saving.first?.text)
        XCTAssertFalse(saving.contains { $0.kind == .screen })
        let plugged = [reading(75, plugged: true), reading(75, plugged: true, charging: true), reading(100, plugged: true)]
        let advice = plugged.map { sample($0).tips(target: nil) }
        XCTAssertTrue(advice.allSatisfy { $0.first?.kind == .plugged && !$0.contains { $0.kind == .power } })
        XCTAssertEqual(Set(advice.compactMap { $0.first?.text }).count, 3)
    }

    func testChecksCompareOnlyFreshSamplesAndTheSameLeader() {
        func check(at date: Date, name: String, previous: BuddyInsights.Check? = nil) -> BuddyInsights.Check {
            .init(power: .init(sampledAt: date, watts: previous == nil ? 10 : 6, sleepBlockers: []),
                  apps: .init(sampledAt: date, apps: [.init(name: name, watts: previous == nil ? 2 : 0.5)]),
                  previous: previous)
        }
        let first = check(at: noon, name: "Editor")
        XCTAssertEqual(first.hint, .busy)
        let fresh = check(at: noon + 60, name: "Editor", previous: first)
        XCTAssertNil(fresh.hint)
        XCTAssertTrue(fresh.summary.contains("→"))
        XCTAssertTrue(fresh.detail.contains("→"))
        let changed = check(at: noon + 60, name: "Music", previous: first)
        XCTAssertFalse(changed.summary.contains("→"))
        XCTAssertFalse(changed.summary.contains("Editor"))
        for date in [noon - 1, noon + 601] {
            let stale = check(at: date, name: "Editor", previous: first)
            XCTAssertFalse(stale.summary.contains("→"))
            XCTAssertFalse(stale.detail.contains("→"))
        }
    }
}
#endif
