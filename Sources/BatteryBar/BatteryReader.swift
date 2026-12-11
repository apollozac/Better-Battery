import Foundation
import IOKit
import IOKit.ps

struct BatteryReader {
    func currentSnapshot() -> BatterySnapshot? {
        guard
            let powerSourcesInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let powerSources = IOPSCopyPowerSourcesList(powerSourcesInfo)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return nil
        }

        for powerSource in powerSources {
            guard
                let rawDescription = IOPSGetPowerSourceDescription(powerSourcesInfo, powerSource)?
                    .takeUnretainedValue() as? [String: Any],
                rawDescription[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else {
                continue
            }

            guard let percentage = Self.percentage(from: rawDescription),
                  let powerSourceState = rawDescription[kIOPSPowerSourceStateKey] as? String,
                  powerSourceState == kIOPSACPowerValue || powerSourceState == kIOPSBatteryPowerValue else {
                continue
            }

            let isCharging = rawDescription[kIOPSIsChargingKey] as? Bool ?? false
            let isConnectedToPower = powerSourceState == kIOPSACPowerValue
            let isFinishingCharge =
                rawDescription[kIOPSIsFinishingChargeKey] as? Bool ?? false
            let reportedIsCharged = rawDescription[kIOPSIsChargedKey] as? Bool
            let isFullyCharged = BatterySnapshot.isFull(percentage: percentage,
                connected: isConnectedToPower, charging: isCharging, finishing: isFinishingCharge,
                reported: reportedIsCharged)
            let estimates = Self.timeEstimates(
                isConnectedToPower: isConnectedToPower,
                isCharging: isCharging,
                isFullyCharged: isFullyCharged,
                reportedMinutesRemaining: rawDescription[kIOPSTimeToEmptyKey] as? Int,
                reportedMinutesToFull: rawDescription[kIOPSTimeToFullChargeKey] as? Int,
                globalMinutesRemaining: Self.globalMinutesRemaining,
                registryMinutesToFull: Self.registryMinutesToFull
            )

            return BatterySnapshot(
                percentage: percentage,
                isCharging: isCharging,
                isConnectedToPower: isConnectedToPower,
                isFullyCharged: isFullyCharged,
                isFinishingCharge: isFinishingCharge,
                minutesRemaining: estimates.remaining,
                minutesToFull: estimates.toFull
            )
        }

        return nil
    }

    // A partial power-source report is not a reading of zero. Leave the
    // notification tracker's last valid sample intact until macOS reports again.
    static func percentage(from description: [String: Any]) -> Int? {
        guard let current = description[kIOPSCurrentCapacityKey] as? Int, current >= 0,
              let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { return nil }
        return BatterySnapshot.percentage(current: current, maximum: maximum)
    }

    static func minutesRemaining(from seconds: TimeInterval) -> Int? {
        guard seconds.isFinite, seconds > 0 else {
            return nil
        }

        return max(1, Int((seconds / 60).rounded()))
    }

    static func timeEstimates(
        isConnectedToPower: Bool,
        isCharging: Bool,
        isFullyCharged: Bool,
        reportedMinutesRemaining: Int?,
        reportedMinutesToFull: Int?,
        globalMinutesRemaining: () -> Int?,
        registryMinutesToFull: () -> Int?
    ) -> (remaining: Int?, toFull: Int?) {
        let remaining = isConnectedToPower
            ? nil
            : validEstimate(reportedMinutesRemaining) ?? globalMinutesRemaining()

        let shouldEstimateTimeToFull =
            isConnectedToPower
                && isCharging
                && !isFullyCharged
        let toFull = shouldEstimateTimeToFull
            ? validEstimate(reportedMinutesToFull) ?? registryMinutesToFull()
            : nil

        return (remaining, toFull)
    }

    private static func validEstimate(_ minutes: Int?) -> Int? {
        guard let minutes, minutes > 0, minutes < 65_535 else {
            return nil
        }
        return minutes
    }

    private static func globalMinutesRemaining() -> Int? {
        minutesRemaining(from: IOPSGetTimeRemainingEstimate())
    }

    private static func registryMinutesToFull() -> Int? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else {
            return nil
        }
        defer {
            IOObjectRelease(service)
        }

        guard
            let value = IORegistryEntryCreateCFProperty(
                service,
                "AvgTimeToFull" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? NSNumber
        else {
            return nil
        }

        return validEstimate(value.intValue)
    }
}
