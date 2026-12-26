import AppKit
import IOKit.ps
import ServiceManagement
import XCTest
@testable import BatteryBar

final class BatterySnapshotTests: XCTestCase {
    func testIncompleteReadingsAreNotZero() {
        XCTAssertNil(BatteryReader.percentage(from: [kIOPSMaxCapacityKey: 100]))
        XCTAssertNil(BatteryReader.percentage(from: [kIOPSCurrentCapacityKey: 50]))
        XCTAssertNil(BatteryReader.percentage(from: [kIOPSCurrentCapacityKey: -1, kIOPSMaxCapacityKey: 100]))
        XCTAssertEqual(BatteryReader.percentage(from: [kIOPSCurrentCapacityKey: 0, kIOPSMaxCapacityKey: 100]), 0)
    }

    func testIdleAndFullHoverDoNotDuplicateState() {
        for (level, state) in [(78, "Not Charging"), (100, "Fully Charged")] {
            let value = BatterySnapshot(percentage: level, isCharging: false, isConnectedToPower: true, minutesRemaining: nil)
            XCTAssertEqual(value.timeDescription, L10n.tr(state))
            XCTAssertEqual(value.hoverDescription, [
                L10n.tr("%d%% — %@", level, L10n.tr(state)), L10n.tr("Power Source: %@", L10n.tr("Power Adapter"))
            ].joined(separator: "\n"))
        }
    }

    func testPercentageRoundsAndClamps() {
        XCTAssertEqual(BatterySnapshot.percentage(current: 49, maximum: 100), 49)
        XCTAssertEqual(BatterySnapshot.percentage(current: 1, maximum: 3), 33)
        XCTAssertEqual(BatterySnapshot.percentage(current: 120, maximum: 100), 100)
        XCTAssertEqual(BatterySnapshot.percentage(current: -10, maximum: 100), 0)
        XCTAssertNil(BatterySnapshot.percentage(current: 50, maximum: 0))
    }

    func testStateDescriptions() {
        let charging = BatterySnapshot(
            percentage: 80,
            isCharging: true,
            isConnectedToPower: true,
            minutesRemaining: nil,
            minutesToFull: 33
        )
        XCTAssertEqual(charging.stateDescription, L10n.tr("Charging"))
        XCTAssertEqual(charging.powerSourceDescription, L10n.tr("Power Adapter"))
        XCTAssertEqual(charging.timeDescription, L10n.tr("%@ until full", L10n.tr("%d min", 33)))

        let roundedToOneHundredWhileCharging = BatterySnapshot(
            percentage: 100,
            isCharging: true,
            isConnectedToPower: true,
            isFullyCharged: false,
            minutesRemaining: nil,
            minutesToFull: 10
        )
        XCTAssertEqual(
            roundedToOneHundredWhileCharging.stateDescription,
            L10n.tr("Charging")
        )
        XCTAssertEqual(
            roundedToOneHundredWhileCharging.timeDescription,
            L10n.tr("%@ until full", L10n.tr("%d min", 10))
        )

        let finishingCharge = BatterySnapshot(
            percentage: 99,
            isCharging: true,
            isConnectedToPower: true,
            isFullyCharged: false,
            isFinishingCharge: true,
            minutesRemaining: nil,
            minutesToFull: 17
        )
        XCTAssertEqual(finishingCharge.stateDescription, L10n.tr("Finishing Charge"))
        XCTAssertEqual(finishingCharge.timeDescription, L10n.tr("%@ until full", L10n.tr("%d min", 17)))

        let finishingChargeWithoutEstimate = BatterySnapshot(
            percentage: 99,
            isCharging: true,
            isConnectedToPower: true,
            isFullyCharged: false,
            isFinishingCharge: true,
            minutesRemaining: nil
        )
        XCTAssertEqual(
            finishingChargeWithoutEstimate.timeDescription,
            L10n.tr("Finishing Charge")
        )

        XCTAssertEqual(
            BatterySnapshot(
                percentage: 100,
                isCharging: false,
                isConnectedToPower: true,
                minutesRemaining: nil
            ).stateDescription,
            L10n.tr("Fully Charged")
        )
        XCTAssertEqual(
            BatterySnapshot(
                percentage: 75,
                isCharging: false,
                isConnectedToPower: false,
                minutesRemaining: 135
            ).powerSourceDescription,
            L10n.tr("Battery")
        )
        XCTAssertEqual(
            BatterySnapshot(
                percentage: 75,
                isCharging: false,
                isConnectedToPower: false,
                minutesRemaining: 135
            ).timeDescription,
            L10n.tr("%@ remaining", L10n.tr("%d hr %d min", 2, 15))
        )
    }

    func testBatteryBoltDependsOnActiveCharging() {
        XCTAssertTrue(
            BatteryIconRenderer.showsPowerBolt(
                isConnectedToPower: true
            )
        )
        XCTAssertFalse(
            BatteryIconRenderer.showsPowerBolt(
                isConnectedToPower: false
            )
        )
        XCTAssertFalse(BatteryIconRenderer.showsPowerBolt(isConnectedToPower: true, isCharging: false))
    }

    func testChargingIconStylesHaveStableTitles() {
        XCTAssertEqual(
            ChargingIconStyle.allCases,
            [.percentageFill, .original]
        )
        XCTAssertEqual(
            ChargingIconStyle.percentageFill.title,
            L10n.tr("Battery Level + Bolt")
        )
        XCTAssertEqual(
            ChargingIconStyle.original.title,
            L10n.tr("Full Battery + Bolt")
        )
    }

    func testBatteryDesignsHaveStableTitles() {
        XCTAssertEqual(BatteryDesign.allCases, [.modern, .classic, .legacy, .minimal, .vertical, .segmented])
        XCTAssertEqual(BatteryDesign.modern.title, L10n.tr("Modern"))
        XCTAssertEqual(BatteryDesign.classic.title, L10n.tr("Classic"))
    }

    func testModernFillTracksBatteryLevelOnRetinaPixelGrid() {
        XCTAssertEqual(BatteryIconRenderer.modernFillWidth(percentage: 1), 1)
        XCTAssertEqual(BatteryIconRenderer.modernFillWidth(percentage: 99), 22)
        XCTAssertEqual(BatteryIconRenderer.modernFillWidth(percentage: -1), 0)
        XCTAssertEqual(BatteryIconRenderer.modernFillWidth(percentage: 50), 11.5)
        XCTAssertEqual(BatteryIconRenderer.modernFillWidth(percentage: 95), 22)
        XCTAssertEqual(BatteryIconRenderer.modernFillWidth(percentage: 101), 23)
    }

    func testPercentageTitleCanHidePercentSymbol() {
        XCTAssertEqual(
            BatteryStatusController.percentageTitle(
                percentage: 54,
                hidesPercentSymbol: false
            ),
            L10n.percentage(54)
        )
        XCTAssertEqual(
            BatteryStatusController.percentageTitle(
                percentage: 54,
                hidesPercentSymbol: true
            ),
            L10n.percentage(54, hidesPercentSymbol: true)
        )
    }

    func testPercentSymbolSettingUsesCurrentBatteryLevel() {
        XCTAssertEqual(
            SettingsWindowController.percentSymbolDetail(percentage: 87),
            L10n.tr("Display %d instead of %d%%.", 87, 87)
        )
        XCTAssertEqual(
            SettingsWindowController.percentSymbolDetail(percentage: nil),
            L10n.tr("Display the battery level without the percent symbol.")
        )
    }

    func testPercentagePositionsHaveStableTitlesAndDefaultOrder() {
        XCTAssertEqual(
            PercentagePosition.allCases,
            [.rightOfBattery, .leftOfBattery]
        )
        XCTAssertEqual(
            PercentagePosition.rightOfBattery.title,
            L10n.tr("Right of Battery")
        )
        XCTAssertEqual(
            PercentagePosition.leftOfBattery.title,
            L10n.tr("Left of Battery")
        )
    }

    func testBatteryHealthParserUsesSystemProfilerValues() {
        let data = Data(
            """
            {
              "SPPowerDataType": [
                {
                  "sppower_battery_health_info": {
                    "sppower_battery_cycle_count": 396,
                    "sppower_battery_health": "Good",
                    "sppower_battery_health_maximum_capacity": "94%"
                  }
                }
              ]
            }
            """.utf8
        )

        let snapshot = BatteryHealthReader.parse(data: data)
        XCTAssertEqual(
            snapshot,
            BatteryHealthSnapshot(
                condition: "Good",
                maximumCapacity: 94,
                cycleCount: 396
            )
        )
    }

    func testPublicTimeEstimateConvertsSecondsToMinutes() {
        XCTAssertEqual(BatteryReader.minutesRemaining(from: 5_400), 90)
        XCTAssertEqual(BatteryReader.minutesRemaining(from: 31), 1)
        XCTAssertNil(BatteryReader.minutesRemaining(from: 0))
        XCTAssertNil(BatteryReader.minutesRemaining(from: -1))
        XCTAssertNil(BatteryReader.minutesRemaining(from: -.infinity))
    }

    func testTimeEstimateFallbacksOnlyRunForRelevantPowerState() {
        var globalFallbackCalls = 0
        var registryFallbackCalls = 0

        let fullyCharged = BatteryReader.timeEstimates(
            isConnectedToPower: true,
            isCharging: false,
            isFullyCharged: true,
            reportedMinutesRemaining: nil,
            reportedMinutesToFull: nil,
            globalMinutesRemaining: {
                globalFallbackCalls += 1
                return 120
            },
            registryMinutesToFull: {
                registryFallbackCalls += 1
                return 30
            }
        )
        XCTAssertNil(fullyCharged.remaining)
        XCTAssertNil(fullyCharged.toFull)
        XCTAssertEqual(globalFallbackCalls, 0)
        XCTAssertEqual(registryFallbackCalls, 0)

        let discharging = BatteryReader.timeEstimates(
            isConnectedToPower: false,
            isCharging: false,
            isFullyCharged: false,
            reportedMinutesRemaining: nil,
            reportedMinutesToFull: nil,
            globalMinutesRemaining: {
                globalFallbackCalls += 1
                return 120
            },
            registryMinutesToFull: {
                registryFallbackCalls += 1
                return 30
            }
        )
        XCTAssertEqual(discharging.remaining, 120)
        XCTAssertNil(discharging.toFull)
        XCTAssertEqual(globalFallbackCalls, 1)
        XCTAssertEqual(registryFallbackCalls, 0)

        let charging = BatteryReader.timeEstimates(
            isConnectedToPower: true,
            isCharging: true,
            isFullyCharged: false,
            reportedMinutesRemaining: nil,
            reportedMinutesToFull: nil,
            globalMinutesRemaining: {
                globalFallbackCalls += 1
                return 120
            },
            registryMinutesToFull: {
                registryFallbackCalls += 1
                return 30
            }
        )
        XCTAssertNil(charging.remaining)
        XCTAssertEqual(charging.toFull, 30)
        XCTAssertEqual(globalFallbackCalls, 1)
        XCTAssertEqual(registryFallbackCalls, 1)

        let finishingCharge = BatteryReader.timeEstimates(
            isConnectedToPower: true,
            isCharging: true,
            isFullyCharged: false,
            reportedMinutesRemaining: nil,
            reportedMinutesToFull: 17,
            globalMinutesRemaining: {
                globalFallbackCalls += 1
                return 120
            },
            registryMinutesToFull: {
                registryFallbackCalls += 1
                return 30
            }
        )
        XCTAssertNil(finishingCharge.remaining)
        XCTAssertEqual(finishingCharge.toFull, 17)
        XCTAssertEqual(globalFallbackCalls, 1)
        XCTAssertEqual(registryFallbackCalls, 1)
    }

    func testMenuSeparatesAdapterRatingFromChargeAlerts() {
        let snapshot = BatterySnapshot(percentage: 75, isCharging: true, isConnectedToPower: true,
                                       minutesRemaining: nil, minutesToFull: 40)
        let menu = BatteryMenuSummary(snapshot: snapshot, chargeLevels: [30, 80, 100], adapterWatts: 96,
                                      unpluggedMinutes: 42, lowPower: false)
        XCTAssertEqual(menu.details.map { $0.1 }, [L10n.percentage(80), L10n.tr("%d W", 96), L10n.tr("Off")])
        XCTAssertEqual(menu.estimate, snapshot.timeDescription)
    }

    @MainActor
    func testSafetyRefreshSlowsOnlyWhenFullyChargedOnPower() {
        let fullyCharged = BatterySnapshot(
            percentage: 100,
            isCharging: false,
            isConnectedToPower: true,
            isFullyCharged: true,
            minutesRemaining: nil
        )
        XCTAssertEqual(
            BatteryStatusController.safetyRefreshInterval(
                for: fullyCharged
            ),
            15 * 60
        )

        let charging = BatterySnapshot(
            percentage: 80,
            isCharging: true,
            isConnectedToPower: true,
            minutesRemaining: nil
        )
        XCTAssertEqual(
            BatteryStatusController.safetyRefreshInterval(for: charging),
            5 * 60
        )

        let discharging = BatterySnapshot(
            percentage: 80,
            isCharging: false,
            isConnectedToPower: false,
            minutesRemaining: 180
        )
        XCTAssertEqual(
            BatteryStatusController.safetyRefreshInterval(for: discharging),
            5 * 60
        )
        XCTAssertEqual(
            BatteryStatusController.safetyRefreshInterval(for: nil),
            5 * 60
        )
    }

    @MainActor
    func testRecentSuccessfulReadSkipsMenuOpenRefresh() {
        XCTAssertTrue(
            BatteryStatusController.shouldRefreshOnMenuOpen(
                lastSuccessfulRefreshUptime: nil,
                currentUptime: 100
            )
        )
        XCTAssertFalse(
            BatteryStatusController.shouldRefreshOnMenuOpen(
                lastSuccessfulRefreshUptime: 100,
                currentUptime: 104.99
            )
        )
        XCTAssertTrue(
            BatteryStatusController.shouldRefreshOnMenuOpen(
                lastSuccessfulRefreshUptime: 100,
                currentUptime: 105
            )
        )
    }

    @MainActor
    func testInformationalMenuRowsAreNotSelectable() {
        let item = NSMenuItem(title: "Battery information", action: nil, keyEquivalent: "")
        let menu = BatteryStatusController.makeMenu(summaryItem: item, target: NSObject())
        XCTAssertTrue(menu.items.first === item)
        XCTAssertFalse(item.isEnabled)
        let summary = BatteryMenuSummary(snapshot: nil, chargeLevels: [], adapterWatts: nil,
                                         unpluggedMinutes: nil, lowPower: false)
        XCTAssertTrue(summary.details.isEmpty)
        XCTAssertTrue(BatteryMenuView(summary).accessibilityLabel()?.contains(summary.status) == true)
    }

    func testLoginItemPresentationReflectsSystemRegistrationState() {
        XCTAssertEqual(
            LoginItemManager.presentation(for: .notRegistered),
            LoginItemPresentation(
                title: L10n.tr("Open at Login"),
                indicator: .off,
                action: .register
            )
        )
        XCTAssertEqual(
            LoginItemManager.presentation(for: .enabled),
            LoginItemPresentation(
                title: L10n.tr("Open at Login"),
                indicator: .on,
                action: .unregister
            )
        )
        XCTAssertEqual(
            LoginItemManager.presentation(for: .requiresApproval),
            LoginItemPresentation(
                title: L10n.tr("Open at Login — Approval Required"),
                indicator: .approvalRequired,
                action: .openSettings
            )
        )
        XCTAssertEqual(
            LoginItemManager.presentation(for: .notFound),
            LoginItemPresentation(
                title: L10n.tr("Open at Login"),
                indicator: .off,
                action: .register
            )
        )
    }

    @MainActor
    func testSettingsPanesHaveStableTitlesAndSymbols() {
        var panes: [BetterBatterySettingsPane] = [.general, .adaptive, .notifications, .history, .batteryHealth]
#if !APP_STORE
        panes.append(.experimental)
        XCTAssertEqual(BetterBatterySettingsPane.experimental.title, L10n.tr("Experimental"))
        XCTAssertEqual(BetterBatterySettingsPane.experimental.symbolName, "flask")
#endif
        XCTAssertEqual(BetterBatterySettingsPane.allCases, panes)
        XCTAssertEqual(BetterBatterySettingsPane.adaptive.title, L10n.tr("Adaptive"))
        XCTAssertEqual(BetterBatterySettingsPane.history.title, L10n.tr("History"))
        XCTAssertEqual(BetterBatterySettingsPane.history.symbolName, "clock.arrow.circlepath")
        XCTAssertEqual(BetterBatterySettingsPane.adaptive.symbolName, "arrow.triangle.2.circlepath")
        XCTAssertEqual(BetterBatterySettingsPane.general.title, L10n.tr("General"))
        XCTAssertEqual(
            BetterBatterySettingsPane.general.symbolName,
            "gearshape"
        )
        XCTAssertEqual(
            BetterBatterySettingsPane.notifications.title,
            L10n.tr("Notifications")
        )
        XCTAssertEqual(
            BetterBatterySettingsPane.notifications.symbolName,
            "bell"
        )
        XCTAssertEqual(
            BetterBatterySettingsPane.batteryHealth.title,
            L10n.tr("Battery Health")
        )
        XCTAssertEqual(
            BetterBatterySettingsPane.batteryHealth.symbolName,
            "battery.100percent"
        )
        XCTAssertEqual(
            SettingsWindowController.batteryCycleSupportURL.absoluteString,
            "https://support.apple.com/en-us/102888"
        )
        XCTAssertEqual(
            SettingsWindowController.systemBatteryGuidance,
            L10n.tr("Hold ⌘ and drag Apple’s battery out of the menu bar. Or open System Settings › Menu Bar and turn off Battery.")
        )
    }

    func testNotificationPolicyFindsDischargingThreshold() {
        XCTAssertEqual(
            AppPreferences.dischargingNotificationPresets,
            [1, 5, 10, 20, 50, 80]
        )
        XCTAssertEqual(
            AppPreferences.chargingNotificationPresets,
            [5, 10, 20, 50, 80, 100]
        )
        XCTAssertEqual(
            AppPreferences.defaultDischargingNotificationThresholds,
            [20]
        )
        XCTAssertEqual(
            AppPreferences.defaultChargingNotificationThresholds,
            [80]
        )

        let snapshot = BatterySnapshot(
            percentage: 20,
            isCharging: false,
            isConnectedToPower: false,
            minutesRemaining: 75
        )

        XCTAssertEqual(
            BatteryNotificationPolicy.event(
                previousPercentage: 21,
                snapshot: snapshot,
                chargingThresholds: [80],
                dischargingThresholds: [10, 20, 50]
            ),
            BatteryNotificationEvent(
                threshold: 20,
                percentage: 20,
                direction: .discharging
            )
        )
    }

    func testNotificationPolicyFindsChargingThreshold() {
        let snapshot = BatterySnapshot(
            percentage: 80,
            isCharging: true,
            isConnectedToPower: true,
            minutesRemaining: nil,
            minutesToFull: 25
        )

        XCTAssertEqual(
            BatteryNotificationPolicy.event(
                previousPercentage: 79,
                snapshot: snapshot,
                chargingThresholds: [50, 80, 100],
                dischargingThresholds: [20]
            ),
            BatteryNotificationEvent(
                threshold: 80,
                percentage: 80,
                direction: .charging
            )
        )
    }

    func testNotificationPolicyAvoidsStaleAndWrongDirectionAlerts() {
        let unchanged = BatterySnapshot(
            percentage: 20,
            isCharging: false,
            isConnectedToPower: false,
            minutesRemaining: 75
        )
        XCTAssertNil(
            BatteryNotificationPolicy.event(
                previousPercentage: 20,
                snapshot: unchanged,
                chargingThresholds: [80],
                dischargingThresholds: [20]
            )
        )

        let connectedButFalling = BatterySnapshot(
            percentage: 19,
            isCharging: false,
            isConnectedToPower: true,
            minutesRemaining: nil
        )
        XCTAssertNil(
            BatteryNotificationPolicy.event(
                previousPercentage: 21,
                snapshot: connectedButFalling,
                chargingThresholds: [20],
                dischargingThresholds: [20]
            )
        )
    }

    func testNotificationPolicyChoosesMostRelevantSkippedThreshold() {
        let discharging = BatterySnapshot(
            percentage: 4,
            isCharging: false,
            isConnectedToPower: false,
            minutesRemaining: 10
        )
        XCTAssertEqual(
            BatteryNotificationPolicy.event(
                previousPercentage: 25,
                snapshot: discharging,
                chargingThresholds: [80],
                dischargingThresholds: [5, 10, 20]
            )?.threshold,
            5
        )

        let charging = BatterySnapshot(
            percentage: 85,
            isCharging: true,
            isConnectedToPower: true,
            minutesRemaining: nil
        )
        XCTAssertEqual(
            BatteryNotificationPolicy.event(
                previousPercentage: 45,
                snapshot: charging,
                chargingThresholds: [50, 80, 100],
                dischargingThresholds: [20]
            )?.threshold,
            80
        )
    }

    func testNotificationPolicyKeepsDirectionsIndependent() {
        let chargingToTwenty = BatterySnapshot(
            percentage: 20,
            isCharging: true,
            isConnectedToPower: true,
            minutesRemaining: nil
        )
        XCTAssertNil(
            BatteryNotificationPolicy.event(
                previousPercentage: 19,
                snapshot: chargingToTwenty,
                chargingThresholds: [80],
                dischargingThresholds: [20]
            )
        )

        let dischargingToEighty = BatterySnapshot(
            percentage: 80,
            isCharging: false,
            isConnectedToPower: false,
            minutesRemaining: 240
        )
        XCTAssertNil(
            BatteryNotificationPolicy.event(
                previousPercentage: 81,
                snapshot: dischargingToEighty,
                chargingThresholds: [80],
                dischargingThresholds: [20]
            )
        )
    }

    @MainActor
    func testPercentageFontMatchesClockMetrics() {
        let font = BatteryStatusController.percentageFont
        let menuBarFont = NSFont.menuBarFont(ofSize: 0)

        XCTAssertEqual(font.pointSize, menuBarFont.pointSize)
        XCTAssertEqual(
            font.familyName,
            menuBarFont.familyName
        )

        let narrowDigits = ("11" as NSString).size(withAttributes: [.font: font]).width
        let wideDigits = ("88" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertEqual(narrowDigits, wideDigits, accuracy: 0.01)
    }

    @MainActor
    func testPercentageCentersInEveryDisplayModeOnRetinaPixelGrid() {
        XCTAssertEqual(
            BatteryStatusController.percentageBatteryAlignmentOffset,
            -0.75,
            accuracy: 0.001
        )
        for title in ["54", "54%"] {
            let attributedTitle = BatteryStatusController
                .attributedPercentageTitle(title)
            XCTAssertEqual(attributedTitle.string, title)
            XCTAssertEqual(
                attributedTitle.attribute(
                    .baselineOffset,
                    at: 0,
                    effectiveRange: nil
                ) as? CGFloat,
                -0.75
            )
        }
    }

    @MainActor
    func testStatusItemHasStableAutosaveName() {
        XCTAssertEqual(
            BatteryStatusController.statusItemAutosaveName,
            "BetterBatteryStatusItem"
        )
    }

    @MainActor
    func testSettingsMenuItemImagesAreRemoved() {
        let item = NSMenuItem(title: "Settings…", action: nil, keyEquivalent: ",")
        let image = NSImage(size: NSSize(width: 16, height: 16))
        item.image = image
        item.onStateImage = image
        item.offStateImage = image
        item.mixedStateImage = image
        item.state = .on

        BatteryStatusController.removeImages(from: item)

        XCTAssertEqual(item.preferredImageVisibility, .hidden)
        XCTAssertNil(item.image)
        XCTAssertNil(item.onStateImage)
        XCTAssertNil(item.offStateImage)
        XCTAssertNil(item.mixedStateImage)
        XCTAssertEqual(item.state, .off)
    }
}
