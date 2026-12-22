import Foundation

/// Only finished observations survive relaunch. An unplug or sleep boundary
/// missed while the app wasn't running cannot be recovered from a percentage.
struct BatteryUsageJournal {
    struct Reading: Codable, Equatable {
        let date: Date
        let level: Int

        var valid: Bool { date.timeIntervalSinceReferenceDate.isFinite && (0...100).contains(level) }
    }

    struct Period: Codable, Equatable {
        let start: Reading
        let end: Reading

        var used: Int { max(0, start.level - end.level) }
        var seconds: TimeInterval { end.date.timeIntervalSince(start.date) }
        var valid: Bool { start.valid && end.valid && seconds > 0 && seconds <= 366 * 86400 }

        func overnight(calendar: Calendar) -> Bool {
            guard seconds >= 3 * 3600 else { return false }
            // Include late bedtimes after midnight, but not ordinary afternoon naps.
            let morning = calendar.startOfDay(for: end.date)
            guard let six = calendar.date(byAdding: .hour, value: 6, to: morning) else { return false }
            return min(end.date, six).timeIntervalSince(max(start.date, morning)) >= 3600
        }
    }

    struct Day: Codable, Equatable {
        let date: Date
        var seconds: TimeInterval = 0
        var used = 0
        var rate: Double? { seconds >= 900 ? Double(used) * 3600 / seconds : nil }
    }

    private struct Records: Codable, Equatable {
        var days: [Day] = []
        var sessions: [Period] = []
        var sleeps: [Period] = []
    }

    private static let key = "BatteryUsageJournal.v1"
    private var records = Records()
    private var last: Reading?
    private var onAdapter: Bool?
    private var unplugged: Reading?
    private var sleeping = false
    private var sleepStart: Reading?
    private var wakeDate: Date?
    private var lastSave: Date?
    private var dirty = false
    private let calendar: Calendar
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = nil, calendar: Calendar = .autoupdatingCurrent) {
        self.defaults = defaults
        self.calendar = calendar
        guard let data = defaults?.data(forKey: Self.key), data.count < 128_000,
              let saved = try? JSONDecoder().decode(Records.self, from: data) else { return }
        records.sessions = Array(saved.sessions.filter(\.valid).suffix(32))
        records.sleeps = Array(saved.sleeps.filter(\.valid).suffix(32))
        records.days = Array(saved.days.filter {
            $0.date.timeIntervalSinceReferenceDate.isFinite && (0...90_000).contains($0.seconds)
                && (0...100_000).contains($0.used)
        }.suffix(7))
    }

    var current: Period? {
        guard let start = unplugged, let last, last.date >= start.date else { return nil }
        return Period(start: start, end: last)
    }

    func minutes(at now: Date = Date()) -> Int? {
        guard let unplugged, now >= unplugged.date else { return nil }
        return Int(now.timeIntervalSince(unplugged.date) / 60)
    }

    var recent: [Period] { records.sessions.reversed() }
    var lastSleep: Period? { records.sleeps.last }
    var overnight: Period? { records.sleeps.last { $0.overnight(calendar: calendar) } }

    func week(ending date: Date) -> [Day?] {
        (-6...0).map { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
            return records.days.last { calendar.isDate($0.date, inSameDayAs: day) }
        }
    }

    mutating func willSleep(at date: Date = Date()) {
        guard !sleeping else { return }
        sleeping = true
        sleepStart = nil
        wakeDate = nil
        if onAdapter == false, let last, date >= last.date, date.timeIntervalSince(last.date) <= 600 {
            addUsage(from: last, to: Reading(date: date, level: last.level))
            sleepStart = Reading(date: date, level: last.level)
        }
        flush()
    }

    mutating func didWake(at date: Date = Date()) {
        guard sleeping else { return }
        sleeping = false
        wakeDate = date
        last = nil
        onAdapter = nil
        if sleepStart == nil { unplugged = nil }
    }

    mutating func observe(_ snapshot: BatterySnapshot?, now: Date = Date()) {
        guard !sleeping, let snapshot else { return }
        let reading = Reading(date: now, level: snapshot.percentage)
        guard reading.valid else { return }
        let connected = snapshot.isConnectedToPower
        let previous = last
        if let previous, previous.date > now {
            last = nil
            onAdapter = nil
            unplugged = nil
        }

        if let start = sleepStart {
            sleepStart = nil
            let sleep = Period(start: start, end: reading)
            let delay = wakeDate.map { now.timeIntervalSince($0) } ?? .infinity
            if !connected && sleep.valid && (0...120).contains(delay) && reading.level <= start.level {
                if sleep.seconds >= 60 {
                    records.sleeps.append(sleep)
                    records.sleeps = Array(records.sleeps.suffix(32))
                    dirty = true
                }
            } else {
                // A changed power source or a gain across sleep breaks continuity.
                unplugged = nil
            }
        } else if let last, onAdapter == false {
            // A reconnect can already report a higher percentage. Don't
            // attribute newly added charge to the preceding battery session.
            let end = Reading(date: now, level: connected ? min(last.level, reading.level) : reading.level)
            addUsage(from: last, to: end)
            if connected, let start = unplugged {
                let session = Period(start: start, end: end)
                if session.valid {
                    records.sessions.append(session)
                    records.sessions = Array(records.sessions.suffix(32))
                    dirty = true
                }
            }
        } else if onAdapter == true && !connected {
            unplugged = reading
        }
        if connected { unplugged = nil }
        wakeDate = nil
        last = reading
        onAdapter = connected
        // Coalesce steady activity. No timer, per-event disk log, or new battery reads.
        if connected || previous == nil || previous?.level != reading.level ||
            lastSave.map({ now.timeIntervalSince($0) >= 900 }) != false {
            flush()
        }
    }

    private mutating func addUsage(from start: Reading, to end: Reading) {
        let interval = Period(start: start, end: end)
        guard interval.valid, interval.seconds <= 1800 else { return }
        // Split elapsed time at local midnight. Count level drops on the day
        // they were observed; never infer a battery reading at midnight.
        let dayStart = calendar.startOfDay(for: end.date)
        if start.date < dayStart {
            addDay(start.date, seconds: dayStart.timeIntervalSince(start.date), used: 0)
        }
        addDay(end.date, seconds: end.date.timeIntervalSince(max(dayStart, start.date)), used: interval.used)
    }

    private mutating func addDay(_ date: Date, seconds: TimeInterval, used: Int) {
        let day = calendar.startOfDay(for: date)
        if let index = records.days.lastIndex(where: { $0.date == day }) {
            records.days[index].seconds += seconds
            records.days[index].used += used
        } else {
            records.days.append(Day(date: day, seconds: seconds, used: used))
            records.days = Array(records.days.suffix(7))
        }
        dirty = true
    }

    mutating func flush() {
        guard dirty, let defaults, let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.key)
        lastSave = last?.date
        dirty = false
    }
}
