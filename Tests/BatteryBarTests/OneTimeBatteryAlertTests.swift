import AppKit
import XCTest
@testable import BatteryBar

final class OneTimeBatteryAlertTests: XCTestCase {
    private func battery(_ level: Int, ac: Bool = false, full: Bool = false) -> BatterySnapshot {
        .init(percentage: level, isCharging: ac && !full, isConnectedToPower: ac,
              isFullyCharged: full, minutesRemaining: nil)
    }

    func testOneTimeLevelsOnlyOfferFutureTargetsIncludingTrueFull() throws {
        XCTAssertNil(OneTimeBatteryAlert.availableLevels(for: battery(1)))
        XCTAssertEqual(OneTimeBatteryAlert.availableLevels(for: battery(2)), 1...1)
        XCTAssertEqual(OneTimeBatteryAlert.availableLevels(for: battery(82, ac: true)), 83...100)
        XCTAssertNil(OneTimeBatteryAlert(threshold: 82, snapshot: battery(82, ac: true)))
        XCTAssertNil(OneTimeBatteryAlert.availableLevels(for: battery(100, ac: true, full: true)))
        let finishing = battery(100, ac: true)
        var coordinator = BatteryNotificationCoordinator()
        coordinator.oneTimeAlert = try XCTUnwrap(OneTimeBatteryAlert(threshold: 100, snapshot: finishing))
        XCTAssertTrue(coordinator.process(snapshot: finishing, chargingThresholds: [], dischargingThresholds: []).isEmpty)
        coordinator.resetForSleep()
        let fullyCharged = battery(100, ac: true, full: true)
        let commands = coordinator.process(snapshot: fullyCharged, chargingThresholds: [], dischargingThresholds: [])
        guard case .post(let delivery) = commands.first else { return XCTFail("No completion") }
        XCTAssertEqual(delivery.event.threshold, 100)
        XCTAssertNil(coordinator.oneTimeAlert)
        XCTAssertTrue(coordinator.process(snapshot: fullyCharged, chargingThresholds: [], dischargingThresholds: []).isEmpty)
    }

    func testRecurringAndOneTimeShareOneSoundAfterSkippingATarget() throws {
        let start = battery(78, ac: true)
        var coordinator = BatteryNotificationCoordinator()
        func observe(_ snapshot: BatterySnapshot) -> [BatteryNotificationCommand] {
            coordinator.process(snapshot: snapshot, chargingThresholds: [80], dischargingThresholds: [])
        }
        XCTAssertTrue(observe(start).isEmpty)
        coordinator.oneTimeAlert = try XCTUnwrap(OneTimeBatteryAlert(threshold: 80, snapshot: start))
        let delivered = observe(battery(82, ac: true))
        XCTAssertEqual(delivered.count, 1)
        guard case .post(let item) = delivered.first else { return XCTFail("Expected one post") }
        XCTAssertTrue(item.playSound)
        XCTAssertEqual(item.event.percentage, 82)
        XCTAssertNil(coordinator.oneTimeAlert)
        XCTAssertTrue(observe(start).isEmpty)
        XCTAssertEqual(observe(battery(80, ac: true)).count, 1, "The recurring level stays armed")
    }

    func testOneTimeDoesNotBecomePersistentAndCancelsOnSourceChange() throws {
        var coordinator = BatteryNotificationCoordinator()
        func observe(_ snapshot: BatterySnapshot) -> [BatteryNotificationCommand] {
            coordinator.process(snapshot: snapshot, chargingThresholds: [], dischargingThresholds: [])
        }
        let start = battery(26)
        XCTAssertTrue(observe(start).isEmpty)
        coordinator.oneTimeAlert = try XCTUnwrap(OneTimeBatteryAlert(threshold: 20, snapshot: start))
        XCTAssertTrue(observe(battery(19, ac: true)).isEmpty)
        XCTAssertNil(coordinator.oneTimeAlert)
        XCTAssertTrue(observe(start).isEmpty)
        coordinator.oneTimeAlert = OneTimeBatteryAlert(threshold: 20, snapshot: start)
        coordinator.oneTimeAlert = OneTimeBatteryAlert(threshold: 5, snapshot: start)
        XCTAssertTrue(observe(battery(19)).isEmpty)
        let commands = observe(battery(4))
        guard case .post(let delivery) = commands.first else { return XCTFail("Missed crossing") }
        XCTAssertNotEqual(delivery.identifier, BatteryNotificationDelivery.lowBatteryIdentifier)
        XCTAssertEqual(delivery.event.threshold, 5)
        XCTAssertTrue(observe(battery(3)).isEmpty)
        XCTAssertNil(coordinator.oneTimeAlert)
        coordinator.oneTimeAlert = OneTimeBatteryAlert(threshold: 2, snapshot: battery(3))
        coordinator.oneTimeAlert = nil
        XCTAssertTrue(observe(battery(2)).isEmpty)
    }

    @MainActor
    func testMenuShowsApplicableLevelsCustomAndCancel() throws {
        _ = NSApplication.shared
        let target = NSObject()
        let menu = BatteryStatusController.makeMenu(summaryItem: NSMenuItem(), target: target)
        let parent = try XCTUnwrap(menu.items.first { $0.identifier?.rawValue == "battery.oneTime" })
        let choices = try XCTUnwrap(parent.submenu)
        func show(_ snapshot: BatterySnapshot, level: Int? = nil) -> [Int] {
            let active = level.flatMap { OneTimeBatteryAlert(threshold: $0, snapshot: snapshot) }
            BatteryStatusController.populateAlertMenu(parent, snapshot: snapshot, active: active, target: target)
            return choices.items.compactMap { ($0.representedObject as? OneTimeBatteryAlert)?.threshold }
        }
        XCTAssertEqual(show(battery(60, ac: true)), [80, 90, 100])
        XCTAssertEqual(show(battery(98, ac: true)), [100])
        XCTAssertTrue(choices.items.contains { $0.representedObject is BatterySnapshot })
        XCTAssertEqual(show(battery(99, ac: true)), [100])
        XCTAssertFalse(choices.items.contains { $0.representedObject is BatterySnapshot })
        XCTAssertEqual(show(battery(40), level: 17), [20, 17, 10, 5])
        XCTAssertEqual(choices.items.filter { $0.state == .on }.count, 1)
        XCTAssertTrue(choices.items.contains { $0.action == NSSelectorFromString("cancelOneTime") })
        XCTAssertTrue(show(battery(1)).isEmpty)
        XCTAssertFalse(parent.isEnabled)
        XCTAssertEqual(OneTimeLevelPicker(range: 85...100, preferred: 80).level, 85)
        XCTAssertEqual(OneTimeLevelPicker(range: 1...1, preferred: 20).level, 1)
    }
}
