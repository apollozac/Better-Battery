import Foundation

enum IndicatorFormat: String, Codable, CaseIterable {
    case percentage, duration, compactTime, percentageAndTime, until, fullAt

    var title: String {
        switch self {
        case .percentage: L10n.tr("Percentage")
        case .duration: L10n.tr("Time remaining")
        case .compactTime: L10n.tr("Compact time")
        case .percentageAndTime: L10n.tr("Percentage and time")
        case .until: L10n.tr("Until empty")
        case .fullAt: L10n.tr("Full at")
        }
    }

    func title(for snapshot: BatterySnapshot, appearance: BatteryPreviewAppearance,
               now: Date = Date()) -> String {
        let percentage = L10n.percentage(snapshot.percentage, hidesPercentSymbol: appearance.hidesPercentSymbol)
        let locale = L10n.formattingLocale
        switch self {
        case .percentage:
            return appearance.showsNumber(snapshot) ? percentage : ""
        case .compactTime:
            guard let minutes = estimate(for: snapshot) else { return percentage }
            return String(format: "%d:%02d", locale: locale, minutes / 60, minutes % 60)
        case .duration, .percentageAndTime:
            guard let minutes = estimate(for: snapshot) else { return percentage }
            let duration = Duration.seconds(minutes * 60).formatted(
                .units(allowed: [.hours, .minutes], width: .narrow).locale(locale)
            )
            if self == .percentageAndTime, appearance.showsNumber(snapshot) {
                return percentage + " · " + duration
            }
            return duration
        case .until, .fullAt:
            guard let minutes = estimate(for: snapshot) else { return percentage }
            let end = now.addingTimeInterval(TimeInterval(minutes * 60))
            let clock = end.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
            return self == .until ? L10n.tr("Until %@", clock) : L10n.tr("Full at %@", clock)
        }
    }

    // Ignore stale estimates from the opposite power source. Never present
    // a countdown for a plugged-in Mac with charging on hold.
    private func estimate(for snapshot: BatterySnapshot) -> Int? {
        let estimate: Int?
        if snapshot.isConnectedToPower {
            guard snapshot.isCharging, self != .until else { return nil }
            estimate = snapshot.minutesToFull
        } else {
            guard self != .fullAt else { return nil }
            estimate = snapshot.minutesRemaining
        }
        guard let minutes = estimate, (1..<65_535).contains(minutes) else { return nil }
        return minutes
    }
}
