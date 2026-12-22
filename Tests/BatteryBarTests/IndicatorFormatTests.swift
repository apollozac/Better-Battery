import Foundation
import XCTest
@testable import BatteryBar

final class IndicatorFormatTests: XCTestCase {
    private let battery = BatterySnapshot(percentage: 72, isCharging: false, isConnectedToPower: false,
                                          minutesRemaining: 384, minutesToFull: 17)
    private let charging = BatterySnapshot(percentage: 72, isCharging: true, isConnectedToPower: true,
                                           minutesRemaining: 384, minutesToFull: 17)

    func testDurationAndCompactTimeUseTheCurrentPowerSource() {
        let format = IndicatorFormat.compactTime
        XCTAssertEqual(format.title(for: battery, appearance: .init()), "6:24")
        XCTAssertEqual(format.title(for: charging, appearance: .init()), "0:17")
        let hour = BatterySnapshot(percentage: 20, isCharging: false, isConnectedToPower: false, minutesRemaining: 60)
        XCTAssertEqual(format.title(for: hour, appearance: .init()), "1:00")
        for (snapshot, digits) in [(battery, "624"), (charging, "17"), (hour, "1")] {
            let duration = IndicatorFormat.duration.title(for: snapshot, appearance: .init())
            XCTAssertEqual(duration.filter(\.isNumber), digits)
            XCTAssertTrue(duration.contains { !$0.isNumber && !$0.isWhitespace })
        }
    }

    func testVisibilityOnlyHidesPercentageInCombinedMode() {
        let hidden = BatteryPreviewAppearance(visibility: .below20)
        let duration = IndicatorFormat.duration.title(for: battery, appearance: hidden)
        XCTAssertEqual(IndicatorFormat.percentage.title(for: battery, appearance: hidden), "")
        XCTAssertEqual(IndicatorFormat.percentageAndTime.title(for: battery, appearance: hidden), duration)
        XCTAssertEqual(IndicatorFormat.percentageAndTime.title(for: battery, appearance: .init()),
                       L10n.percentage(72) + " · " + duration)
        let digits = BatteryPreviewAppearance(percentageOnly: true, hidesPercentSymbol: true, visibility: .below20)
        XCTAssertEqual(IndicatorFormat.percentageAndTime.title(for: battery, appearance: digits), "72 · " + duration)
    }

    func testClockUsesLocalizedEndTimeOnlyInMatchingState() {
        let now = Date(timeIntervalSince1970: 1_704_153_600)
        func clock(after minutes: Int) -> String {
            now.addingTimeInterval(TimeInterval(minutes * 60))
                .formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.formattingLocale))
        }
        XCTAssertEqual(IndicatorFormat.until.title(for: battery, appearance: .init(), now: now),
                       L10n.tr("Until %@", clock(after: 384)))
        XCTAssertEqual(IndicatorFormat.fullAt.title(for: charging, appearance: .init(), now: now),
                       L10n.tr("Full at %@", clock(after: 17)))
        XCTAssertEqual(IndicatorFormat.until.title(for: charging, appearance: .init()), L10n.percentage(72))
        XCTAssertEqual(IndicatorFormat.fullAt.title(for: battery, appearance: .init()), L10n.percentage(72))
    }

    func testTimeFallsBackToChargeWhenIdleFullOrMissingAnEstimate() {
        let digits = BatteryPreviewAppearance(hidesPercentSymbol: true)
        for format in IndicatorFormat.allCases where format != .percentage {
            for level in [80, 100] {
                let idle = BatterySnapshot(percentage: level, isCharging: false, isConnectedToPower: true,
                                           minutesRemaining: 300, minutesToFull: 20)
                XCTAssertEqual(format.title(for: idle, appearance: digits), String(level))
            }
            for invalid in [nil, -1, 0, 65_535, Int.max] {
                for connected in [true, false] {
                    let reading = BatterySnapshot(percentage: 72, isCharging: connected, isConnectedToPower: connected,
                                                  minutesRemaining: invalid, minutesToFull: invalid)
                    XCTAssertEqual(format.title(for: reading, appearance: .init()), L10n.percentage(72))
                }
            }
        }
    }
}
