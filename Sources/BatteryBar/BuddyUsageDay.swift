#if !APP_STORE
import Foundation

extension BatteryUsageJournal {
    /// B.B. can finish a late evening's conversation past midnight. History,
    /// exports and saved records keep their original calendar-day boundaries.
    func buddyWeek(ending date: Date) -> [Day?] {
        let days = week(ending: date)
        guard calendar.component(.hour, from: date) < 4,
              var evening = days[days.count - 2] else { return days }

        let midnight = calendar.startOfDay(for: date)
        let breakLength: TimeInterval = 3 * 3600
        guard !sleeps.contains(where: {
            $0.end.date >= midnight && $0.end.date <= date && $0.seconds >= breakLength
        }) else { return days }

        // A short relaunch breaks the chart line, not the evening. Require
        // actual pre-midnight readings on either power source and no long
        // gap since. A gap isn't proof of sleep; when unsure, use calendar days.
        var next = date
        for point in timeline(ending: date).reversed() {
            guard next.timeIntervalSince(point.date) < breakLength else { return days }
            next = point.date
            if point.date < midnight { break }
        }
        guard next < midnight else { return days }

        // The timeline is sampled, so never reconstruct drain from its points.
        // Merge exact daily counters, keeping the evening out of the baseline.
        if let morning = days.last ?? nil {
            evening.seconds += morning.seconds
            evening.used += morning.used
            evening.screenOffSeconds += morning.screenOffSeconds
            evening.screenOffUsed += morning.screenOffUsed
        }
        var shifted = week(ending: evening.date)
        shifted[shifted.count - 1] = evening
        return shifted
    }
}
#endif
