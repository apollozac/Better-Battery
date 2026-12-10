import Foundation

struct BatterySnapshot: Equatable {
    let percentage: Int
    let isCharging: Bool
    let isConnectedToPower: Bool
    let isFullyCharged: Bool
    let isFinishingCharge: Bool
    let minutesRemaining: Int?
    let minutesToFull: Int?

    init(
        percentage: Int,
        isCharging: Bool,
        isConnectedToPower: Bool,
        isFullyCharged: Bool? = nil,
        isFinishingCharge: Bool = false,
        minutesRemaining: Int?,
        minutesToFull: Int? = nil
    ) {
        self.percentage = percentage
        self.isCharging = isCharging
        self.isConnectedToPower = isConnectedToPower
        self.isFullyCharged = isFullyCharged
            ?? (isConnectedToPower && !isCharging && percentage >= 100)
        self.isFinishingCharge = isFinishingCharge
        self.minutesRemaining = minutesRemaining
        self.minutesToFull = minutesToFull
    }

    var powerSourceDescription: String {
        isConnectedToPower ? L10n.tr("Power Adapter") : L10n.tr("Battery")
    }

    var stateDescription: String {
        if isFinishingCharge {
            return L10n.tr("Finishing Charge")
        }
        if isCharging {
            return L10n.tr("Charging")
        }
        if isFullyCharged {
            return L10n.tr("Fully Charged")
        }
        if isConnectedToPower {
            return L10n.tr("Power Adapter")
        }
        return L10n.tr("On Battery")
    }

    var timeDescription: String? {
        if isConnectedToPower, isCharging, let minutesToFull, minutesToFull > 0 {
            return L10n.tr("%@ until full", Self.formattedDuration(minutes: minutesToFull))
        }
        if isConnectedToPower, isFinishingCharge {
            return L10n.tr("Finishing Charge")
        }
        if isFullyCharged {
            return L10n.tr("Fully Charged")
        }

        guard !isConnectedToPower, let minutesRemaining, minutesRemaining > 0 else {
            return nil
        }

        return L10n.tr("%@ remaining", Self.formattedDuration(minutes: minutesRemaining))
    }

    var hoverDescription: String {
        var lines = [L10n.tr("%d%% — %@", percentage, stateDescription), L10n.tr("Power Source: %@", powerSourceDescription)]
        if let timeDescription { lines.append(timeDescription) }
        return lines.joined(separator: "\n")
    }

    private static func formattedDuration(minutes totalMinutes: Int) -> String {
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours == 0 {
            return L10n.tr("%d min", minutes)
        }
        if minutes == 0 {
            return L10n.tr("%d hr", hours)
        }
        return L10n.tr("%d hr %d min", hours, minutes)
    }

    static func percentage(current: Int, maximum: Int) -> Int? {
        guard maximum > 0 else {
            return nil
        }

        let value = Int((Double(current) / Double(maximum) * 100).rounded())
        return min(max(value, 0), 100)
    }
}
