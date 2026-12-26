#if !APP_STORE
import Foundation

extension BuddyInsights {
    /// Use only sleep intervals bounded by battery readings. A short nap
    /// after waking shouldn't replace the night's report.
    var overnightReport: (summary: String, detail: String?)? {
        let calendar = journal.calendar
        guard let night = journal.overnight, night.seconds <= 14 * 3600,
              calendar.isDate(night.end.date, inSameDayAs: date),
              (0...6 * 3600).contains(date.timeIntervalSince(night.end.date)) else { return nil }

        let summary = L10n.tr("Overnight, you used %@ in %@.", L10n.percentage(night.used),
                              BatterySnapshot.formattedDuration(minutes: Int(night.seconds / 60)))
        guard let typical = usualOvernightLoss(for: night) else {
            return (summary, L10n.tr("Last sleep: %@ → %@", L10n.percentage(night.start.level),
                                    L10n.percentage(night.end.level)))
        }
        // Avoid calling a one-point fluctuation or a modest relative change unusual.
        if night.used - typical >= max(3, (typical + 1) / 2) {
            return (summary, L10n.tr("That’s more than your usual %@. Let’s see if it happens again.",
                                    L10n.percentage(typical)))
        }
        return (summary, L10n.tr("You usually use about %@ on nights this long.", L10n.percentage(typical)))
    }

    private func usualOvernightLoss(for night: BatteryUsageJournal.Period) -> Int? {
        let calendar = journal.calendar
        let morning = calendar.startOfDay(for: night.end.date)
        guard let cutoff = calendar.date(byAdding: .day, value: -30, to: morning) else { return nil }
        var mornings = Set<Date>()
        var drops = [Int]()
        for sleep in journal.sleeps.reversed() {
            guard sleep.end.date >= cutoff, sleep.end.date < morning, sleep.end.date <= night.start.date,
                  abs(sleep.seconds - night.seconds) <= night.seconds * 0.2,
                  sleep.overnight(calendar: calendar),
                  mornings.insert(calendar.startOfDay(for: sleep.end.date)).inserted else { continue }
            drops.append(sleep.used)
            if drops.count == 7 { break }
        }
        guard drops.count >= 3 else { return nil }
        // A single bad night shouldn't define normal. Require a majority
        // within one percentage point (or 25% for larger losses) of the median.
        drops.sort()
        let middle = drops.count / 2
        let median = (drops[middle] + drops[(drops.count - 1) / 2] + 1) / 2
        let similar = drops.filter { abs($0 - median) <= max(1, median / 4) }
        return similar.count > middle ? median : nil
    }
}
#endif
