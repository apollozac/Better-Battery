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
    func testSettingsOfferApplicableLevelsAndExplainUnavailableTargets() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(),
            notificationManager: nil, batterySnapshot: battery(100, ac: true, full: true))
        defer { controller.close() }
        controller.selectPane(.notifications)
        let root = try XCTUnwrap(controller.window?.contentView)
        func find(_ id: String, in view: NSView) -> NSView? {
            if view.identifier?.rawValue == id { return view }
            for child in view.subviews {
                if let match = find(id, in: child) { return match }
            }
            return nil
        }
        let disclosure = try XCTUnwrap(find("alerts.disclosure", in: root) as? NSButton)
        disclosure.performClick(nil)
        let note = try XCTUnwrap(find("alerts.oneTimeHint", in: root) as? NSTextField)
        XCTAssertTrue(note.stringValue.contains(L10n.tr("Fully charged. Unplug to set a low battery alert.")))
        controller.updateBatterySnapshot(battery(100))
        let picker = try XCTUnwrap(find("alerts.oneTimePicker", in: root) as? NSPopUpButton)
        func levels() -> [Int] {
            picker.itemArray.compactMap { ($0.representedObject as? OneTimeBatteryAlert)?.threshold }
        }
        XCTAssertEqual(levels(), [20, 10, 5])
        let low = try XCTUnwrap(picker.itemArray.first { ($0.representedObject as? OneTimeBatteryAlert)?.threshold == 20 })
        var requests = [OneTimeBatteryAlert]()
        controller.onSetOneTime = { requests.append($0) }
        let select = try XCTUnwrap(low.action)
        XCTAssertTrue(NSApp.sendAction(select, to: controller, from: low))
        XCTAssertEqual(requests.map(\.threshold), [20])
        controller.updateBatterySnapshot(battery(60, ac: true))
        XCTAssertTrue(NSApp.sendAction(select, to: controller, from: low))
        XCTAssertEqual(requests.count, 1, "Ignore a stale selection if the power source changes")
        XCTAssertEqual(levels(), [80, 90, 100])
        controller.updateBatterySnapshot(battery(98, ac: true))
        XCTAssertEqual(levels(), [100])
        XCTAssertTrue(picker.itemArray.contains { $0.action == NSSelectorFromString("customOneTime") })
        controller.updateBatterySnapshot(battery(99, ac: true))
        XCTAssertEqual(levels(), [100])
        XCTAssertFalse(picker.itemArray.contains { $0.action == NSSelectorFromString("customOneTime") })
        controller.updateBatterySnapshot(battery(1))
        XCTAssertFalse(picker.isDescendant(of: root))
        XCTAssertTrue(note.stringValue.contains(L10n.tr("Plug in to set a charging alert.")))
        controller.updateBatterySnapshot(nil)
        XCTAssertTrue(note.stringValue.contains(L10n.tr("Battery information unavailable")))
        XCTAssertEqual(OneTimeLevelPicker(range: 85...100, preferred: 80).level, 85)
        XCTAssertEqual(OneTimeLevelPicker(range: 1...1, preferred: 20).level, 1)
    }
}
