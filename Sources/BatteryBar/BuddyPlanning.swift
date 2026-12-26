#if !APP_STORE
import Foundation

extension BuddyInsights {
    /// One vote per day, not per plug cycle. The midpoint of a completed
    /// stretch is a better time-of-day match than when a cable was attached.
    var usualHourly: Double? {
        let calendar = journal.calendar
        func clockMinute(_ time: Date) -> Int {
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        let minute = clockMinute(date)
        var days = Set<Date>()
        var rates = [Double]()
        for session in journal.recent {
            guard (1800...14400).contains(session.seconds), session.used >= 2,
                  (12 * 3600...30 * 86400).contains(date.timeIntervalSince(session.end.date)),
                  !journal.sleeps.contains(where: {
                      $0.start.date < session.end.date && $0.end.date > session.start.date
                  }) else { continue }
            let middle = session.start.date + session.seconds / 2
            let distance = abs(clockMinute(middle) - minute)
            let rate = Double(session.used) * 3600 / session.seconds
            guard min(distance, 1440 - distance) <= 120, (1...60).contains(rate),
                  days.insert(calendar.startOfDay(for: middle)).inserted else { continue }
            rates.append(rate)
            if rates.count == 7 { break }
        }
        guard rates.count >= 3 else { return nil }
        rates.sort()
        let median = (rates[rates.count / 2] + rates[(rates.count - 1) / 2]) / 2
        let close = rates.filter { abs($0 - median) <= max(1.5, median * 0.30) }
        return close.count > rates.count / 2 ? median : nil
    }

    var personalComparison: (summary: String, detail: String)? {
        guard let pace, let usual = usualHourly,
              abs(pace.hourly - usual) >= max(3, usual * 0.3),
              abs(Double(pace.used) - usual * pace.seconds / 3600) >= 2 else { return nil }
        let summary = pace.hourly > usual
            ? L10n.tr("Your battery is draining faster than usual for this time of day.")
            : L10n.tr("Your battery is lasting longer than usual for this time of day.")
        return (summary, L10n.tr("Your pace: %@ per hour · Usually: %@ per hour",
                                 Self.rate(pace.hourly), Self.rate(usual)))
    }

    struct Plan {
        let remaining: Int?
        let summary: String
        let detail: String
    }

    /// A scenario for continuous use, not a countdown or a scheduled alert.
    /// Use the requested wall time, not the age of the latest power event.
    func plan(until: Date, now: Date) -> Plan? {
        let seconds = until.timeIntervalSince(now)
        guard let snapshot, seconds > 0, seconds <= 12 * 3600 else { return nil }
        let clock = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
            locale: L10n.formattingLocale, calendar: journal.calendar, timeZone: journal.calendar.timeZone))
        let hours = seconds / 3600
        let level = Double(snapshot.percentage)
        let rate: Double
        let basis: String
        if hours <= 4, (0...600).contains(now.timeIntervalSince(date)),
           let pace, pace.steady, pace.used >= 3, pace.hourly <= 60 {
            rate = pace.hourly
            basis = L10n.tr("Based on the last %@ on battery, not a macOS estimate.",
                            BatterySnapshot.formattedDuration(minutes: Int(pace.seconds / 60)))
        } else if hours <= 4, let usual = usualHourly {
            rate = usual
            basis = L10n.tr("Based on your usual %@ per hour around this time.", Self.rate(rate))
        } else if let average = Self.baseline(journal.buddyWeek(ending: date)), (1...60).contains(average) {
            rate = average
            basis = L10n.tr("Based on your recent average of %@ per hour.", Self.rate(rate))
        } else {
            // Rounding the limit upward could tell someone to use more
            // than they have. Don't suggest implausible short-term limits.
            let budget = (level * 10 / hours).rounded(.down) / 10
            let summary = budget > 100
                ? L10n.tr("I need a few more days on battery to spot a pattern.")
                : L10n.tr("I need more readings. To make it to %@, stay below %@ per hour.", clock, Self.rate(budget))
            let detail = snapshot.isConnectedToPower ? L10n.tr("If you unplug now") : recentUsage ?? session ?? ""
            return Plan(remaining: nil, summary: summary, detail: detail)
        }
        let remaining = max(0, Int((level - hours * rate).rounded()))
        let summary = remaining == 0
            ? L10n.tr("You may run out before %@.", clock)
            : L10n.tr("By %@, you could have about %@ left.", clock, L10n.percentage(remaining))
        var notes = [String]()
        if snapshot.isConnectedToPower { notes.append(L10n.tr("If you unplug now")) }
        notes.append(basis)
        if remaining <= 10 && !lowPower { notes.append(L10n.tr("That’s close. Try Low Power Mode.")) }
        return Plan(remaining: remaining, summary: summary, detail: notes.joined(separator: "\n"))
    }
}
#endif
