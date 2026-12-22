import Foundation

/// Daily, locally stored observations. It never schedules or reads hardware.
struct BatteryHealthJournal: Equatable {
    struct Entry: Codable, Equatable {
        let date: Date
        let maximumCapacity: Int?
        let cycleCount: Int?
        let cycleCountReset: Bool

        init(date: Date, maximumCapacity: Int?, cycleCount: Int?, cycleCountReset: Bool = false) {
            self.date = date
            self.maximumCapacity = maximumCapacity
            self.cycleCount = cycleCount
            self.cycleCountReset = cycleCountReset
        }
    }

    static let maximumEntryCount = 366
    private(set) var entries: [Entry] = []
    private(set) var hasPendingCycleReset = false
    private let maximumEntries: Int

    init(entries: [Entry] = [], maximumEntries: Int = maximumEntryCount,
         calendar: Calendar = .autoupdatingCurrent, hasPendingCycleReset: Bool = false) {
        self.maximumEntries = max(3, min(maximumEntries, Self.maximumEntryCount))
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            append(entry, calendar: calendar)
        }
        self.hasPendingCycleReset = self.hasPendingCycleReset || hasPendingCycleReset
    }

    /// A new counter series is not compared with the previous battery/counter.
    /// One reading alone is a baseline, not evidence of a trend.
    var comparison: (first: Entry, last: Entry)? {
        guard !hasPendingCycleReset, entries.count >= 2 else { return nil }
        let start = entries.lastIndex(where: \.cycleCountReset) ?? entries.startIndex
        guard start < entries.count - 1 else { return nil }
        return (entries[start], entries[entries.count - 1])
    }

    var comparisonBaseline: Entry? { comparison?.first }
    var comparisonLatest: Entry? { comparison?.last }

    /// Count only the change we observed this month. Never substitute a
    /// previous month's reading, or compare across a battery replacement.
    func monthlyCycles(at now: Date, calendar: Calendar = .autoupdatingCurrent) -> (baseline: Date, added: Int)? {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              let (seriesStart, latest) = comparison, latest.date <= now,
              let end = latest.cycleCount,
              let month = calendar.dateInterval(of: .month, for: now) else { return nil }
        let cutoff = max(seriesStart.date, month.start)
        guard let first = entries.first(where: { $0.date >= cutoff && $0.cycleCount != nil }),
              let start = first.cycleCount, end >= start,
              !calendar.isDate(first.date, inSameDayAs: latest.date) else { return nil }
        return (first.date, end - start)
    }

    @discardableResult
    mutating func record(_ snapshot: BatteryHealthSnapshot, at date: Date,
                         calendar: Calendar = .autoupdatingCurrent) -> Bool {
        append(Entry(date: date, maximumCapacity: snapshot.maximumCapacity, cycleCount: snapshot.cycleCount), calendar: calendar)
    }

    static func validated(_ snapshot: BatteryHealthSnapshot?) -> BatteryHealthSnapshot? {
        guard let snapshot else { return nil }
        let trimmed = snapshot.condition?.trimmingCharacters(in: .whitespacesAndNewlines)
        let condition = trimmed.flatMap { !$0.isEmpty && $0.count <= 256 ? $0 : nil }
        let capacity = snapshot.maximumCapacity.flatMap { (0...100).contains($0) ? $0 : nil }
        let cycles = snapshot.cycleCount.flatMap { (0...100_000).contains($0) ? $0 : nil }
        guard condition != nil || capacity != nil || cycles != nil else { return nil }
        return BatteryHealthSnapshot(condition: condition, maximumCapacity: capacity, cycleCount: cycles)
    }

    @discardableResult
    private mutating func append(_ entry: Entry, calendar: Calendar) -> Bool {
        guard entry.date.timeIntervalSinceReferenceDate.isFinite,
              let value = Self.validated(BatteryHealthSnapshot(condition: nil,
                maximumCapacity: entry.maximumCapacity, cycleCount: entry.cycleCount)) else { return false }
        if let last = entries.last, entry.date < last.date {
            // Clock rollback is not a historical sample. Wait for real time to
            // catch up rather than inventing dates or overwriting the baseline.
            return false
        }
        let previousCycles = entries.reversed().compactMap(\.cycleCount).first
        let reset = entry.cycleCountReset || value.cycleCount.map { current in
            previousCycles.map { current < $0 } ?? false
        } == true
        if let last = entries.last, calendar.isDate(last.date, inSameDayAs: entry.date) {
            // Keep the first valid observation of each local calendar day. A
            // later same-day reset suppresses comparisons until the next point.
            if reset && !hasPendingCycleReset {
                hasPendingCycleReset = true
                return true
            }
            return false
        }
        entries.append(Entry(date: entry.date, maximumCapacity: value.maximumCapacity,
                             cycleCount: value.cycleCount, cycleCountReset: reset || hasPendingCycleReset))
        hasPendingCycleReset = false
        trimToBound()
        return true
    }

    private mutating func trimToBound() {
        guard entries.count > maximumEntries else { return }
        // Retain the original baseline and the current counter-series baseline,
        // then the newest observations. All retained points are genuine reads.
        var protected: Set<Int> = [0]
        if let index = entries.lastIndex(where: \.cycleCountReset) { protected.insert(index) }
        let recent = entries.indices.filter { !protected.contains($0) }
            .suffix(maximumEntries - protected.count)
        protected.formUnion(recent)
        entries = protected.sorted().map { entries[$0] }
    }
}
