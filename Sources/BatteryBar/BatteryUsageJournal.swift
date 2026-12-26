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

    /// Plugged-in time includes holds. Only observed, awake charging intervals
    /// count toward chargingSeconds. A partial session has no known plug time.
    struct ChargeSession: Codable, Equatable {
        let start: Reading
        var end: Reading
        var chargingSeconds: TimeInterval = 0
        let adapterWatts: Int?
        let partial: Bool

        var seconds: TimeInterval { end.date.timeIntervalSince(start.date) }
        var gained: Int { max(0, end.level - start.level) }
        var valid: Bool {
            Period(start: start, end: end).valid && (0...seconds).contains(chargingSeconds)
                && (adapterWatts ?? 1) > 0 && (chargingSeconds > 0 || gained > 0)
        }
    }

    struct Day: Codable, Equatable {
        let date: Date
        var seconds: TimeInterval = 0
        var used = 0
        var screenOffSeconds: TimeInterval = 0
        var screenOffUsed = 0
        var rate: Double? { seconds >= 900 ? Double(used) * 3600 / seconds : nil }

        init(date: Date) { self.date = date }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            date = try c.decode(Date.self, forKey: .date)
            seconds = try c.decode(TimeInterval.self, forKey: .seconds)
            used = try c.decode(Int.self, forKey: .used)
            // Pre-2.1 journals have awake totals but no display breakdown.
            screenOffSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .screenOffSeconds) ?? 0
            screenOffUsed = try c.decodeIfPresent(Int.self, forKey: .screenOffUsed) ?? 0
        }
    }

    struct TimelinePoint: Codable, Equatable {
        let date: Date
        let level: Int
        let connected: Bool
        let charging: Bool
        var startsSegment: Bool

        fileprivate var bucket: Double { floor(date.timeIntervalSinceReferenceDate / 300) }
    }

    private struct Records: Codable, Equatable {
        var days: [Day] = []
        var sessions: [Period] = []
        var charges: [ChargeSession] = []
        var sleeps: [Period] = []
        var timeline: [TimelinePoint] = []

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            days = try c.decode([Day].self, forKey: .days)
            sessions = try c.decode([Period].self, forKey: .sessions)
            charges = (try? c.decode([ChargeSession].self, forKey: .charges)) ?? []
            sleeps = try c.decode([Period].self, forKey: .sleeps)
            // A missing or malformed new chart must not erase legacy history.
            timeline = (try? c.decode([TimelinePoint].self, forKey: .timeline)) ?? []
        }
    }

    private static let key = "BatteryUsageJournal.v1"
    private static let timelineSpan: TimeInterval = 24 * 3600
    // A rolling day can include a partial five-minute bucket at both ends.
    private static let maxPoints = 2 * (Int(timelineSpan / 300) + 1)
    private var records = Records()
    private var last: Reading?
    private var onAdapter: Bool?
    private(set) var currentCharge: ChargeSession?
    private var wasCharging = false
    private var unplugged: Reading?
    private var sleeping = false
    private var sleepStart: Reading?
    private var wakeDate: Date?
    private var screenOffSince: Date?
    private var screenOffIntervals: [DateInterval] = []
    private var startNewSegment = true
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
        records.charges = Array(saved.charges.filter(\.valid).suffix(32))
        records.sleeps = Array(saved.sleeps.filter(\.valid).suffix(32))
        records.days = Array(saved.days.filter {
            $0.date.timeIntervalSinceReferenceDate.isFinite && (0...90_000).contains($0.seconds)
                && (0...100_000).contains($0.used)
                && $0.screenOffSeconds >= 0 && $0.screenOffSeconds <= $0.seconds
                && $0.screenOffUsed >= 0 && $0.screenOffUsed <= $0.used
        }.suffix(7))
        for point in saved.timeline.suffix(Self.maxPoints) {
            guard point.date.timeIntervalSinceReferenceDate.isFinite, (0...100).contains(point.level),
                  records.timeline.last.map({ $0.date < point.date }) ?? true else { continue }
            records.timeline.append(point)
        }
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
    var recentCharges: [ChargeSession] { records.charges.reversed() }
    var sleeps: [Period] { records.sleeps }
    var lastSleep: Period? { records.sleeps.last }
    var overnight: Period? { records.sleeps.last { $0.overnight(calendar: calendar) } }

    func week(ending date: Date) -> [Day?] {
        (-6...0).map { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
            return records.days.last { calendar.isDate($0.date, inSameDayAs: day) }
        }
    }

    func timeline(ending date: Date = Date()) -> [TimelinePoint] {
        let cutoff = date - Self.timelineSpan
        var points = records.timeline.filter { $0.date >= cutoff && $0.date <= date }
        if !points.isEmpty { points[0].startsSegment = true }
        return points
    }

    // Screen notifications are boundaries, never new level measurements. Keep
    // elapsed screen-off time even when no power event falls inside a short nap.
    mutating func screenDidSleep(at date: Date = Date()) {
        guard !sleeping, screenOffSince == nil, date.timeIntervalSinceReferenceDate.isFinite else { return }
        screenOffSince = date
    }

    mutating func screenDidWake(at date: Date = Date()) {
        guard let start = screenOffSince else { return }
        screenOffSince = nil
        guard !sleeping, onAdapter == false, let last, date > max(last.date, start),
              date.timeIntervalSince(last.date) <= 1800 else { return }
        screenOffIntervals.append(DateInterval(start: max(last.date, start), end: date))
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
        screenOffSince = nil
        screenOffIntervals.removeAll()
        startNewSegment = true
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

    mutating func observe(_ snapshot: BatterySnapshot?, now: Date = Date(),
                          adapterWatts: @autoclosure () -> Int? = nil) {
        guard !sleeping, let snapshot else { startNewSegment = true; return }
        let reading = Reading(date: now, level: snapshot.percentage)
        guard reading.valid else { startNewSegment = true; return }
        let connected = snapshot.isConnectedToPower
        if let previous = last, previous.date > now {
            last = nil
            onAdapter = nil
            unplugged = nil
            screenOffSince = nil
            startNewSegment = true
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
        let charging = connected && (snapshot.isCharging || snapshot.isFinishingCharge)
        observeCharge(reading, connected: connected, charging: charging, adapterWatts: adapterWatts)
        recordTimelinePoint(reading, connected: connected, charging: charging)
        let sourceChanged = onAdapter != connected
        screenOffIntervals.removeAll(keepingCapacity: true)
        wakeDate = nil
        last = reading
        onAdapter = connected
        // Batch samples between existing power, sleep and termination events.
        let saveInterval: TimeInterval = connected && snapshot.isFullyCharged ? 3600 : 900
        if sourceChanged || lastSave.map({ now < $0 || now.timeIntervalSince($0) >= saveInterval }) != false {
            flush()
        }
    }

    private mutating func observeCharge(_ reading: Reading, connected: Bool, charging: Bool,
                                        adapterWatts: () -> Int?) {
        defer { wasCharging = charging }
        // Rollback can also happen across sleep when last is already nil.
        if let currentCharge, reading.date < currentCharge.end.date {
            self.currentCharge = nil
        }
        if var session = currentCharge {
            let elapsed = reading.date.timeIntervalSince(session.end.date)
            // A state change ends the preceding interval. Never carry that
            // state across sleep, missing readings or a stale sample.
            let continuous = !startNewSegment && elapsed <= (wasCharging ? 600 : 1200)
            if continuous && wasCharging {
                session.chargingSeconds += elapsed
            }
            if connected {
                session.end = reading
                currentCharge = session
            } else {
                // A wake on battery doesn't tell us when power disconnected.
                // Only include an observed transition. A level drop immediately
                // after disconnect belongs to battery use, not the charge.
                if continuous {
                    session.end = Reading(date: reading.date, level: max(session.end.level, reading.level))
                }
                if session.valid {
                    records.charges.append(session)
                    if records.charges.count > 32 { records.charges.removeFirst() }
                    dirty = true
                }
                currentCharge = nil
            }
            return
        }
        guard connected else { return }
        let observedPlug = onAdapter == false && !startNewSegment
            && last.map { reading.date.timeIntervalSince($0.date) <= 600 } == true
        guard observedPlug || charging else { return }
        // An adapter lookup is made at most once per session, never for
        // every charge-level callback or on the safety refresh.
        let watts = adapterWatts().flatMap { $0 > 0 ? $0 : nil }
        currentCharge = ChargeSession(start: reading, end: reading, adapterWatts: watts, partial: !observedPlug)
    }

    private mutating func recordTimelinePoint(_ reading: Reading, connected: Bool, charging: Bool) {
        let cutoff = reading.date - Self.timelineSpan
        // Rollbacks must not leave future samples in front of new measurements.
        while let latest = records.timeline.last, latest.date > reading.date {
            records.timeline.removeLast()
            startNewSegment = true
        }
        let expired = records.timeline.prefix { $0.date < cutoff }.count
        if expired > 0 { records.timeline.removeFirst(expired) }
        var point = TimelinePoint(date: reading.date, level: reading.level, connected: connected,
                                  charging: charging, startsSegment: startNewSegment)
        if let latest = records.timeline.last {
            // Allow for the existing 5 min safety refresh (15 min on a full adapter).
            let maxGap: TimeInterval = latest.connected ? 1200 : 600
            if reading.date.timeIntervalSince(latest.date) > maxGap { point.startsSegment = true }
            // Keep first and latest in each bucket, never an average or a
            // fabricated point. Replacing the tail must preserve any break.
            let count = records.timeline.count
            if latest.date == point.date || (count >= 2 && records.timeline[count - 2].bucket == point.bucket) {
                point.startsSegment = point.startsSegment || latest.startsSegment
                records.timeline.removeLast()
            }
        } else {
            point.startsSegment = true
        }
        records.timeline.append(point)
        startNewSegment = false
        dirty = true
    }

    private mutating func addUsage(from start: Reading, to end: Reading) {
        let interval = Period(start: start, end: end)
        guard interval.valid, interval.seconds <= 1800 else { return }
        // Count a drop as screen-off only if the entire observation interval
        // was screen-off. We can't assign a change across a display transition.
        let fullyOff = screenOffSince.map { $0 <= start.date } == true ||
            screenOffIntervals.contains { $0.start <= start.date && $0.end >= end.date }
        // Split elapsed time at local midnight. Count level drops on the day
        // they were observed; never infer a battery reading at midnight.
        let dayStart = calendar.startOfDay(for: end.date)
        if start.date < dayStart {
            addDay(from: start.date, to: dayStart, used: 0, fullyOff: fullyOff)
        }
        addDay(from: max(dayStart, start.date), to: end.date, used: interval.used, fullyOff: fullyOff)
    }

    private mutating func addDay(from start: Date, to end: Date, used: Int, fullyOff: Bool) {
        let day = calendar.startOfDay(for: start)
        let seconds = end.timeIntervalSince(start)
        var off = screenOffSince.map { max(0, end.timeIntervalSince(max($0, start))) } ?? 0
        for interval in screenOffIntervals {
            off += max(0, min(end, interval.end).timeIntervalSince(max(start, interval.start)))
        }
        let index: Int
        if let existing = records.days.lastIndex(where: { $0.date == day }) {
            index = existing
        } else {
            records.days.append(Day(date: day))
            if records.days.count > 7 { records.days.removeFirst() }
            index = records.days.count - 1
        }
        records.days[index].seconds += seconds
        records.days[index].used += used
        records.days[index].screenOffSeconds += min(seconds, off)
        if fullyOff { records.days[index].screenOffUsed += used }
        dirty = true
    }

    mutating func flush() {
        guard dirty, let defaults, let data = try? JSONEncoder().encode(records), data.count < 128_000 else { return }
        defaults.set(data, forKey: Self.key)
        lastSave = last?.date
        dirty = false
    }

    // Exports are explicit snapshots of the journal only. Diagnostics and
    // process names are neither stored with these observations nor exported.
    func exportJSON(now: Date = Date()) throws -> Data {
        var snapshot = records
        snapshot.timeline = timeline(ending: now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot)
    }

    func exportCSV(now: Date = Date()) -> String {
        let iso = ISO8601DateFormatter()
        var rows = ["kind,start,end,start_level,end_level,used_percent,duration_seconds,screen_off_seconds,screen_off_percent,connected,charging,starts_segment,gained_percent,charging_seconds,adapter_watts,partial"]
        for day in records.days {
            rows.append("day,\(iso.string(from: day.date)),,,,\(day.used),\(Int(day.seconds)),\(Int(day.screenOffSeconds)),\(day.screenOffUsed),,,,,,,")
        }
        for (kind, periods) in [("session", records.sessions), ("sleep", records.sleeps)] {
            for period in periods {
                rows.append("\(kind),\(iso.string(from: period.start.date)),\(iso.string(from: period.end.date)),\(period.start.level),\(period.end.level),\(period.used),\(Int(period.seconds)),,,,,,,,,")
            }
        }
        for charge in records.charges {
            let rating = charge.adapterWatts.map(String.init) ?? ""
            rows.append("charge,\(iso.string(from: charge.start.date)),\(iso.string(from: charge.end.date)),\(charge.start.level),\(charge.end.level),,\(Int(charge.seconds)),,,,,,\(charge.gained),\(Int(charge.chargingSeconds)),\(rating),\(charge.partial)")
        }
        for point in timeline(ending: now) {
            rows.append("reading,\(iso.string(from: point.date)),,\(point.level),,,,,,\(point.connected),\(point.charging),\(point.startsSegment),,,,")
        }
        return rows.joined(separator: "\n") + "\n"
    }
}
