import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class SmartIndicatorTests: XCTestCase {
    private func reading(_ percent: Int, ac: Bool = false, charging: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: percent, isCharging: charging, isConnectedToPower: ac,
                        minutesRemaining: 192, minutesToFull: 82)
    }

    func testVisibilityAndNativePowerSymbols() {
        _ = NSApplication.shared
        let battery = reading(65)
        let charging = reading(65, ac: true, charging: true)
        let idle = reading(65, ac: true)
        XCTAssertTrue(PercentageVisibility.onBattery.includes(battery))
        XCTAssertFalse(PercentageVisibility.onBattery.includes(idle))
        XCTAssertFalse(PercentageVisibility.charging.includes(idle))
        XCTAssertTrue(PercentageVisibility.charging.includes(charging))
        for (rule, level) in [(PercentageVisibility.below20, 20), (.below50, 50)] {
            let appearance = BatteryPreviewAppearance(visibility: rule)
            let hidden = BatteryIndicator(reading(level), appearance: appearance)
            XCTAssertEqual(hidden.position, .imageOnly)
            XCTAssertNotNil(hidden.image)
            XCTAssertTrue(hidden.title.isEmpty)
            XCTAssertFalse(BatteryIndicator(reading(level - 1), appearance: appearance).title.isEmpty)
        }
        let compact = BatteryPreviewAppearance(percentageOnly: true, visibility: .below20, powerSymbol: true)
        XCTAssertEqual(BatteryIndicator(battery, appearance: compact).position, .noImage)
        for state in [charging, idle, reading(100, ac: true)] {
            let indicator = BatteryIndicator(state, appearance: compact)
            XCTAssertEqual(indicator.title, L10n.percentage(state.percentage))
            XCTAssertEqual(indicator.position, .imageTrailing)
            XCTAssertNotNil(indicator.image)
        }
        XCTAssertNil(BatteryIndicator(idle, appearance: .init(percentageOnly: true)).image)
        XCTAssertEqual(BatteryIndicator(nil, appearance: compact).title, "—")
    }

    func testUnplugTimeStartsOnlyAtObservedTransition() {
        var tracker = UnplugTracker()
        let start = Date()
        tracker.observe(reading(72), now: start)
        XCTAssertNil(tracker.minutes())
        tracker.observe(reading(72, ac: true), now: start)
        tracker.observe(reading(71), now: start)
        tracker.observe(nil)
        tracker.observe(reading(70), now: start.addingTimeInterval(90))
        XCTAssertEqual(tracker.minutes(at: start.addingTimeInterval(180)), 3)
        tracker.observe(reading(70, ac: true))
        XCTAssertNil(tracker.minutes())
    }

    func testMenuLayout() throws {
        _ = NSApplication.shared
        for sample in [reading(65, ac: true, charging: true), reading(50), reading(100, ac: true)] {
            let summary = BatteryMenuSummary(snapshot: sample, chargeLevels: [80, 100], adapterWatts: 96,
                                             unpluggedMinutes: 87, lowPower: true)
            XCTAssertEqual(summary.details.count, sample.isCharging ? 3 : 2)
            XCTAssertEqual(summary.estimate == nil, sample.isFullyCharged)
            let view = BatteryMenuView(summary)
            let host = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            host.contentView = view
            view.layoutSubtreeIfNeeded()
            let labels = view.subviews.compactMap { $0 as? NSTextField }
            for (index, label) in labels.enumerated() {
                XCTAssertTrue(view.bounds.contains(label.frame))
                XCTAssertFalse(labels.dropFirst(index + 1).contains { $0.frame.intersects(label.frame) })
            }
            if let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] {
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to:
                    URL(fileURLWithPath: path).appendingPathComponent("menu-\(sample.percentage)-\(L10n.currentLanguageCode).png"))
            }
        }
    }

    func testSavedConfigurationsRoundTrip() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recipe = BatteryPreviewAppearance(digitWeight: .semibold, steadyWidth: true,
            contrastMode: .on, visibility: .below50, powerSymbol: true)
        let saved = SavedConfiguration(name: "Desk", appearance: recipe)
        SavedConfiguration.store([saved], in: defaults)
        XCTAssertEqual(SavedConfiguration.load(from: defaults), [saved])
        XCTAssertNil(SavedConfiguration.uniqueName(" desk ", existing: [saved]))
        XCTAssertNil(SavedConfiguration.uniqueName(" ", existing: []))
        XCTAssertEqual(BatteryAppearancePreset.saved(saved).resolved(for: .init()), recipe)
        SavedConfiguration.store([], in: defaults)
        XCTAssertTrue(SavedConfiguration.load(from: defaults).isEmpty)
    }
}
