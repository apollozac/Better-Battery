import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class SmartIndicatorTests: XCTestCase {
    func testMenuKeepsSummaryAndOnlyPrimaryCommands() {
        _ = NSApplication.shared
        let target = NSObject()
        let summary = NSMenuItem()
        let menu = BatteryStatusController.makeMenu(summaryItem: summary, target: target)
        XCTAssertTrue(menu.items.first === summary)
        XCTAssertFalse(summary.isEnabled)
        XCTAssertEqual(menu.items.filter(\.isSeparatorItem).count, 2)
        let commands = menu.items.dropFirst().filter { !$0.isSeparatorItem }
        var actions = ["openSettings", "openSystemBatterySettings", "quit"]
#if !APP_STORE
        actions.insert("toggleBatteryBuddy", at: 0)
#endif
        XCTAssertEqual(commands.map(\.action), actions.map(NSSelectorFromString))
        XCTAssertTrue(commands.allSatisfy { $0.submenu == nil && $0.target === target })
    }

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
        var tracker = BatteryUsageJournal()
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

    func testMenuUsesOnlyTheNextAlertInTheCurrentDirection() {
        func summary(_ snapshot: BatterySnapshot?) -> BatteryMenuSummary {
            BatteryMenuSummary(snapshot: snapshot, chargeLevels: [80, 100], adapterWatts: 96,
                               unpluggedMinutes: 77, lowPower: false, batteryUsed: 23, drainLevels: [5, 15, 20, 80])
        }
        let menu = summary(reading(20))
        XCTAssertEqual(menu.details.map { $0.0 }, ["Since unplugging", "Battery used", "Low Power Mode", "Next alert"].map { L10n.tr($0) })
        XCTAssertEqual(menu.details.map { $0.1 }, [BatterySnapshot.formattedDuration(minutes: 77),
                                                   L10n.percentage(23), L10n.tr("Off"), L10n.percentage(15)])
        XCTAssertEqual(summary(reading(60)).details.last?.1, L10n.percentage(20))
        XCTAssertEqual(summary(reading(5)).details.last?.0, L10n.tr("Low Power Mode"))
        let charging = summary(reading(20, ac: true, charging: true))
        XCTAssertEqual(charging.details.first?.1, L10n.percentage(80))
        XCTAssertEqual(charging.details.map { $0.0 }, ["Next charge alert", "Adapter rating", "Low Power Mode"].map { L10n.tr($0) })
        XCTAssertEqual(summary(reading(20, ac: true)).details.map { $0.0 }, [L10n.tr("Adapter rating"), L10n.tr("Low Power Mode")])
        XCTAssertTrue(summary(nil).details.isEmpty)
        let partial = BatteryMenuSummary(snapshot: reading(62), chargeLevels: [], adapterWatts: nil,
                                         unpluggedMinutes: nil, lowPower: true)
        XCTAssertEqual(partial.details.map { $0.0 }, [L10n.tr("Low Power Mode")])
    }

    func testMenuLayout() throws {
        _ = NSApplication.shared
        let unknown = BatteryMenuSummary(snapshot: nil, chargeLevels: [], adapterWatts: nil, unpluggedMinutes: nil, lowPower: false)
        XCTAssertFalse(BatteryMenuView(unknown).subviews.contains { $0 is NSProgressIndicator })
        for sample in [reading(65, ac: true, charging: true), reading(50), reading(100, ac: true), reading(1)] {
            let summary = BatteryMenuSummary(snapshot: sample, chargeLevels: [80, 100], adapterWatts: 96,
                                             unpluggedMinutes: 87, lowPower: true, batteryUsed: 28, drainLevels: [20, 10])
            XCTAssertEqual(summary.details.count, sample.isFullyCharged ? 2 : sample.percentage == 50 ? 4 : 3)
            XCTAssertEqual(summary.estimate == nil, sample.isFullyCharged)
            let view = BatteryMenuView(summary)
            let host = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            host.contentView = view
            view.layoutSubtreeIfNeeded()
            let meter = try XCTUnwrap(view.subviews.compactMap { $0 as? NSProgressIndicator }.first)
            XCTAssertFalse(meter.isIndeterminate)
            XCTAssertEqual(meter.doubleValue, Double(sample.percentage))
            XCTAssertEqual(meter.maxValue, 100)
            XCTAssertTrue(view.bounds.contains(meter.frame))
            XCTAssertGreaterThan(meter.frame.width, view.bounds.width * 0.8)
            let spoken = try XCTUnwrap(view.accessibilityLabel())
            XCTAssertTrue(spoken.contains(summary.percentage))
            XCTAssertTrue(spoken.contains(summary.status))
            for (title, value) in summary.details {
                XCTAssertTrue(spoken.contains(title + ": " + value))
            }
            let labels = view.subviews.compactMap { $0 as? NSTextField }
            for (index, label) in labels.enumerated() {
                XCTAssertTrue(view.bounds.contains(label.frame))
                XCTAssertFalse(meter.frame.intersects(label.frame))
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
