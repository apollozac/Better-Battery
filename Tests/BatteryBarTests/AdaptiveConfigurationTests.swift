import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class AdaptiveConfigurationTests: XCTestCase {
    private func reading(_ level: Int, pluggedIn: Bool = false, charging: Bool = false,
                         finishing: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: level, isCharging: charging, isConnectedToPower: pluggedIn,
                        isFinishingCharge: finishing, minutesRemaining: pluggedIn ? nil : 78,
                        minutesToFull: charging ? 12 : nil)
    }

    func testAdaptiveStatePrioritizesPowerSourceThenLowBatteryThenLowPowerMode() {
        for lowPower in [false, true] {
            for percent in [0, 1, 5, 9, 10, 19, 20, 100] {
                let expected: AdaptiveState = percent < 10 ? .below10 : percent < 20 ? .below20
                    : lowPower ? .lowPower : .onBattery
                XCTAssertEqual(AdaptiveState.current(reading(percent), lowPower: lowPower), expected)
                XCTAssertEqual(AdaptiveState.current(reading(percent, pluggedIn: true), lowPower: lowPower),
                               percent == 100 ? .fullyCharged : .pluggedIn)
                XCTAssertEqual(AdaptiveState.current(reading(percent, pluggedIn: true, charging: true),
                                                     lowPower: lowPower), .charging)
            }
            XCTAssertEqual(AdaptiveState.current(reading(100, pluggedIn: true, finishing: true),
                                                 lowPower: lowPower), .charging)
        }
    }

    func testStateExamplesAndFormatsMatchTheirPowerSource() {
        for state in AdaptiveState.allCases {
            XCTAssertEqual(AdaptiveState.current(state.example, lowPower: state == .lowPower), state)
            XCTAssertTrue(state.formats.contains(.percentage))
            XCTAssertEqual(state.formats.contains(.until), !state.example.isConnectedToPower)
            XCTAssertEqual(state.formats.contains(.fullAt), state == .charging)
            if state == .fullyCharged || state == .pluggedIn {
                XCTAssertEqual(state.formats, [.percentage])
            }
        }
    }

    func testTransitionsRestoreGeneralWithoutCarryingAdaptiveOverrides() {
        let base = IndicatorConfiguration(appearance: .init(digitWeight: .medium, steadyWidth: true,
                                                           contrastMode: .on), format: .duration)
        var adaptive = AdaptiveConfiguration()
        XCTAssertFalse(adaptive.enabled)
        XCTAssertEqual(adaptive.resolve(base, snapshot: reading(1), lowPower: true), base)
        adaptive.enabled = true
        XCTAssertEqual(adaptive.resolve(base, snapshot: nil, lowPower: true), base)
        for level in [19, 9, 1] {
            let low = adaptive.resolve(base, snapshot: reading(level), lowPower: true)
            XCTAssertFalse(low.amber)
            XCTAssertEqual(low.appearance.digitWeight, .semibold)
            XCTAssertEqual(low.appearance.colorStyle, .batteryStatus)
            XCTAssertEqual(low.appearance.contrastMode, .on)
            XCTAssertTrue(low.appearance.steadyWidth)
        }
        XCTAssertEqual(adaptive.resolve(base, snapshot: reading(1, pluggedIn: true), lowPower: true), base)
        adaptive.rules = AdaptiveConfiguration.Template.minimal.rules
        let charging = adaptive.resolve(base, snapshot: reading(1, pluggedIn: true, charging: true), lowPower: true)
        XCTAssertEqual(charging.format, .compactTime)
        XCTAssertEqual(charging.appearance.digitWeight, .medium)
        XCTAssertTrue(adaptive.resolve(base, snapshot: reading(1), lowPower: false).appearance.percentageOnly)
        adaptive.enabled = false
        XCTAssertEqual(adaptive.resolve(base, snapshot: reading(1), lowPower: false), base)
    }

    func testIconOnlyAndAmberStillRenderFromNumberOnly() throws {
        _ = NSApplication.shared
        let base = IndicatorConfiguration(appearance: .init(percentageOnly: true), format: .percentage)
        var adaptive = AdaptiveConfiguration()
        adaptive.enabled = true
        let full = AdaptiveState.fullyCharged.example
        let icon = BatteryIndicator(full, configuration: adaptive.resolve(base, snapshot: full, lowPower: false))
        XCTAssertEqual(icon.position, .imageOnly)
        XCTAssertTrue(icon.title.isEmpty)
        XCTAssertNotNil(icon.image)

        let reading = AdaptiveState.lowPower.example
        let amber = adaptive.resolve(base, snapshot: reading, lowPower: true)
        XCTAssertTrue(amber.amber)
        let indicator = BatteryIndicator(reading, configuration: amber)
        XCTAssertFalse(try XCTUnwrap(indicator.image).isTemplate)
        XCTAssertEqual(indicator.title, L10n.percentage(reading.percentage))
        XCTAssertFalse(adaptive.resolve(base, snapshot: reading, lowPower: false).amber)
    }

    func testPersistedTemplatesCustomRulesAndDeletedPresets() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var adaptive = AdaptiveConfiguration.load(from: defaults)
        XCTAssertFalse(adaptive.enabled)
        adaptive.enabled = true
        for template in AdaptiveConfiguration.Template.allCases {
            adaptive.rules = template.rules
            adaptive.store(in: defaults)
            let restored = AdaptiveConfiguration.load(from: defaults)
            XCTAssertEqual(restored, adaptive)
            XCTAssertEqual(restored.template, template)
        }
        let desk = SavedConfiguration(name: "Desk", appearance: .init(reversed: true))
        let travel = SavedConfiguration(name: "Travel", appearance: .init(percentageOnly: true))
        adaptive[.charging] = .init(look: .preset(.saved(desk)), format: .fullAt)
        adaptive[.onBattery] = .init(look: .preset(.saved(travel)))
        adaptive.store(in: defaults)
        var restored = AdaptiveConfiguration.load(from: defaults)
        XCTAssertNil(restored.template)
        let base = IndicatorConfiguration(appearance: .init(), format: .percentage)
        let charging = AdaptiveState.charging.example
        XCTAssertEqual(restored.resolve(base, snapshot: charging, lowPower: false).appearance, desk.appearance)
        restored.removeDeletedPresets(keeping: [travel])
        restored.store(in: defaults)
        let cleaned = AdaptiveConfiguration.load(from: defaults)
        XCTAssertEqual(cleaned[.charging], .init(look: .general, format: .fullAt))
        XCTAssertEqual(cleaned.resolve(base, snapshot: charging, lowPower: false).appearance, base.appearance)
        XCTAssertEqual(cleaned[.onBattery], adaptive[.onBattery])
        XCTAssertEqual(cleaned[.below10], adaptive[.below10])
    }
}
