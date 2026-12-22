import XCTest
@testable import BatteryBar

final class BatteryLowBatteryNotificationTests: XCTestCase {
    private func snapshot(_ percentage: Int, power: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: percentage, isCharging: power, isConnectedToPower: power, minutesRemaining: nil)
    }

    private func delivery(_ commands: [BatteryNotificationCommand], file: StaticString = #filePath, line: UInt = #line) throws -> BatteryNotificationDelivery {
        XCTAssertEqual(commands.count, 1, file: file, line: line)
        guard case .post(let result) = commands.first else {
            XCTFail("Expected notification", file: file, line: line)
            throw NSError(domain: "test", code: 1)
        }
        return result
    }

    func testFivePercentUpdatesOneWarningSilentlyThenSoundsAtOne() throws {
        var coordinator = BatteryNotificationCoordinator()
        func process(_ level: Int) -> [BatteryNotificationCommand] {
            coordinator.process(snapshot: snapshot(level), chargingThresholds: [], dischargingThresholds: [1, 5])
        }
        XCTAssertEqual(process(6), [])
        let first = try delivery(process(5))
        XCTAssertEqual(first.identifier, BatteryNotificationDelivery.lowBatteryIdentifier)
        XCTAssertTrue(first.playSound)
        XCTAssertFalse(first.onlyIfDelivered)
        XCTAssertEqual(first.request.content.title, L10n.tr("%d%% Battery Remaining", 5))
        XCTAssertNotNil(first.request.content.sound)
        for level in [4, 3, 2] {
            let next = try delivery(process(level))
            XCTAssertEqual(next.identifier, first.identifier)
            XCTAssertFalse(next.playSound)
            XCTAssertTrue(next.onlyIfDelivered, "Do not resurrect a dismissed alert")
            XCTAssertNil(next.request.content.sound)
            XCTAssertEqual(next.request.content.title, L10n.tr("%d%% Battery Remaining", level))
        }
        let critical = try delivery(process(1))
        XCTAssertEqual(critical.identifier, first.identifier)
        XCTAssertTrue(critical.playSound)
        XCTAssertFalse(critical.onlyIfDelivered, "An enabled 1% crossing is a new alert")
        XCTAssertEqual(BatteryNotificationSound.selection(for: critical.event), .critical)
        XCTAssertEqual(process(1), [])
        XCTAssertNil(try delivery(process(0)).request.content.sound)
    }

    func testTimeWarningAndLivePercentageShareOneSoundAndResetReminder() throws {
        var coordinator = BatteryNotificationCoordinator()
        func read(_ level: Int, _ minutes: Int, _ time: TimeInterval) -> [BatteryNotificationCommand] {
            coordinator.process(snapshot: .init(percentage: level, isCharging: false,
                isConnectedToPower: false, minutesRemaining: minutes), chargingThresholds: [],
                dischargingThresholds: [5], options: .init(minutes: 30, repeatLow: true), now: time)
        }
        XCTAssertTrue(read(6, 36, 0).isEmpty)
        XCTAssertTrue(try delivery(read(5, 31, 10)).playSound)
        let commands = read(4, 29, 300)
        XCTAssertEqual(commands.count, 2)
        let alert = try delivery(Array(commands.prefix(1)))
        XCTAssertEqual(alert.extra, .timeLeft(29))
        XCTAssertTrue(alert.playSound)
        let quiet = try delivery(Array(commands.suffix(1)))
        XCTAssertEqual(quiet.identifier, BatteryNotificationDelivery.lowBatteryIdentifier)
        XCTAssertEqual(quiet.event.percentage, 4)
        XCTAssertTrue(quiet.onlyIfDelivered)
        XCTAssertFalse(quiet.playSound)
        XCTAssertTrue(read(4, 28, 320).isEmpty)
        XCTAssertEqual(try delivery(read(4, 25, 600)).extra, .repeatLow)
    }

    func testUnselectedOnePercentStaysSilent() throws {
        var coordinator = BatteryNotificationCoordinator()
        _ = coordinator.process(snapshot: snapshot(6), chargingThresholds: [], dischargingThresholds: [5])
        _ = coordinator.process(snapshot: snapshot(5), chargingThresholds: [], dischargingThresholds: [5])
        let update = try delivery(coordinator.process(snapshot: snapshot(1), chargingThresholds: [], dischargingThresholds: [5]))
        XCTAssertFalse(update.playSound)
        XCTAssertTrue(update.onlyIfDelivered)
    }

    func testUnselectedFivePercentDoesNotCreateLiveWarning() throws {
        var coordinator = BatteryNotificationCoordinator()
        for level in [6, 5, 4, 2] {
            XCTAssertEqual(coordinator.process(snapshot: snapshot(level), chargingThresholds: [], dischargingThresholds: [1]), [])
        }
        let critical = try delivery(coordinator.process(snapshot: snapshot(1), chargingThresholds: [], dischargingThresholds: [1]))
        XCTAssertEqual(critical.identifier, "battery-discharging-1")
        XCTAssertTrue(critical.playSound)
        XCTAssertEqual(BatteryNotificationSound.selection(for: critical.event), .critical)
    }

    func testPowerConnectionClearsWarningAndChargingDoesNotReopenIt() throws {
        var coordinator = BatteryNotificationCoordinator()
        _ = coordinator.process(snapshot: snapshot(6), chargingThresholds: [], dischargingThresholds: [5])
        _ = coordinator.process(snapshot: snapshot(5), chargingThresholds: [], dischargingThresholds: [5])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(4, power: true), chargingThresholds: [80], dischargingThresholds: [5]), [.clearLowBattery])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(5, power: true), chargingThresholds: [80], dischargingThresholds: [5]), [])
        let target = try delivery(coordinator.process(snapshot: snapshot(80, power: true), chargingThresholds: [80], dischargingThresholds: [5]))
        XCTAssertEqual(target.identifier, "battery-charging-80")
        XCTAssertEqual(BatteryNotificationSound.selection(for: target.event), .target)
    }

    func testDisablingFivePercentClearsWarning() {
        var coordinator = BatteryNotificationCoordinator()
        _ = coordinator.process(snapshot: snapshot(6), chargingThresholds: [], dischargingThresholds: [5])
        _ = coordinator.process(snapshot: snapshot(5), chargingThresholds: [], dischargingThresholds: [5])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(5), chargingThresholds: [], dischargingThresholds: []), [.clearLowBattery])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(4), chargingThresholds: [], dischargingThresholds: []), [])
    }

    func testRepeatedReadingsDoNoNotificationWork() {
        var coordinator = BatteryNotificationCoordinator()
        _ = coordinator.process(snapshot: snapshot(6), chargingThresholds: [], dischargingThresholds: [5])
        _ = coordinator.process(snapshot: snapshot(5), chargingThresholds: [], dischargingThresholds: [5])
        for _ in 0..<1000 {
            XCTAssertEqual(coordinator.process(snapshot: snapshot(5), chargingThresholds: [], dischargingThresholds: [5]), [])
        }
    }

    func testSkippedLevelsCoalesceIntoOneCurrentWarning() throws {
        var coordinator = BatteryNotificationCoordinator()
        _ = coordinator.process(snapshot: snapshot(21), chargingThresholds: [], dischargingThresholds: [1, 5, 20])
        let warning = try delivery(coordinator.process(snapshot: snapshot(1), chargingThresholds: [], dischargingThresholds: [1, 5, 20]))
        XCTAssertEqual(warning.identifier, BatteryNotificationDelivery.lowBatteryIdentifier)
        XCTAssertEqual(warning.event.threshold, 1)
        XCTAssertEqual(warning.event.percentage, 1)
        XCTAssertEqual(BatteryNotificationSound.selection(for: warning.event), .critical)
    }

    func testInitialReadingAndUnplugDoNotCreateStaleAlerts() {
        var coordinator = BatteryNotificationCoordinator()
        XCTAssertEqual(coordinator.process(snapshot: snapshot(4), chargingThresholds: [], dischargingThresholds: [5]), [])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(3), chargingThresholds: [], dischargingThresholds: [5]), [])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(3, power: true), chargingThresholds: [], dischargingThresholds: [5]), [])
        XCTAssertEqual(coordinator.process(snapshot: snapshot(2), chargingThresholds: [], dischargingThresholds: [5]), [])
    }

    func testRecoveryClearsThenRearmsNextCrossing() throws {
        var coordinator = BatteryNotificationCoordinator()
        func process(_ level: Int) -> [BatteryNotificationCommand] {
            coordinator.process(snapshot: snapshot(level), chargingThresholds: [], dischargingThresholds: [5])
        }
        _ = process(6)
        _ = process(5)
        XCTAssertEqual(process(6), [.clearLowBattery])
        XCTAssertTrue(try delivery(process(5)).playSound)
    }

    func testCustomThresholdBelowFiveSoundsWithoutDuplicatingWarning() throws {
        var coordinator = BatteryNotificationCoordinator()
        func process(_ level: Int) -> [BatteryNotificationCommand] {
            coordinator.process(snapshot: snapshot(level), chargingThresholds: [], dischargingThresholds: [3, 5])
        }
        _ = process(6)
        _ = process(5)
        let custom = try delivery(process(3))
        XCTAssertEqual(custom.identifier, BatteryNotificationDelivery.lowBatteryIdentifier)
        XCTAssertTrue(custom.playSound)
        XCTAssertEqual(custom.event.threshold, 3)
        XCTAssertEqual(BatteryNotificationSound.selection(for: custom.event), .low)
    }
}
