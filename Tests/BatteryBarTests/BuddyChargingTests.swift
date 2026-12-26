#if !APP_STORE
import Foundation
import XCTest
@testable import BatteryBar

final class BuddyChargingTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func reading(_ level: Int, charging: Bool = true, connected: Bool = true) -> BatterySnapshot {
        .init(percentage: level, isCharging: charging, isConnectedToPower: connected, minutesRemaining: nil)
    }

    private func journal(gains: [Int] = [14, 15, 16], start: Int = 35, hold: Bool = false) -> BatteryUsageJournal {
        var history = BatteryUsageJournal()
        for (index, gain) in gains.enumerated() {
            let time = now - Double(gains.count - index) * 86400
            history.observe(reading(start, charging: false, connected: false), now: time - 30)
            history.observe(reading(start), now: time, adapterWatts: 67)
            let midway = reading(start + gain / 2, charging: !hold)
            history.observe(midway, now: time + 450)
            if hold { history.observe(reading(midway.percentage), now: time + 510) }
            history.observe(reading(start + gain, charging: false, connected: false), now: time + 900)
        }
        return history
    }

    private func advice(_ history: BatteryUsageJournal, start: Int = 35, watts: Int? = 67,
                        gain: Int? = nil, interrupted: Bool = false, partial: Bool = false) -> String? {
        var history = history
        if !partial { history.observe(reading(start, charging: false, connected: false), now: now - 30) }
        history.observe(reading(start), now: now, adapterWatts: watts)
        if let gain {
            history.observe(reading(start + gain / 2), now: now + 450)
            if interrupted {
                history.willSleep(at: now + 450)
                history.didWake(at: now + 600)
            }
            history.observe(reading(start + gain), now: now + 900)
        }
        return BuddyInsights(snapshot: reading(start + (gain ?? 0)), journal: history,
                             date: gain == nil ? now : now + 900, lowPower: false).chargingAdvice
    }

    func testForecastAndSlowChargeUseDifferentEvidence() {
        let history = journal()
        let rating = L10n.tr("%@ W", 67.formatted(.number.locale(L10n.formattingLocale)))
        XCTAssertEqual(advice(history), L10n.tr(
            "In 15 min, you could go from %@ to %@. Based on similar charges with a %@ adapter.",
            L10n.percentage(35), L10n.percentage(50), rating))
        XCTAssertEqual(advice(history, gain: 4), L10n.tr(
            "Charging more slowly than usual for a %@ adapter. Heavy tasks can slow things down.", rating))
        XCTAssertNil(advice(history, gain: 24))
    }

    func testInsufficientOrIncomparableChargesGiveNoAdvice() {
        XCTAssertNil(advice(journal(gains: [15, 15])))
        XCTAssertNil(advice(journal(gains: [8, 15, 21])))
        XCTAssertNil(advice(journal(), watts: nil))
        XCTAssertNil(advice(journal(), watts: 35))
        XCTAssertNil(advice(journal(), start: 10))
        XCTAssertNil(advice(journal(start: 58), start: 67))
        XCTAssertNil(advice(journal(hold: true)))
        XCTAssertNil(advice(journal(), gain: 5, interrupted: true))
        XCTAssertNil(advice(journal(), partial: true))
    }
}
#endif
