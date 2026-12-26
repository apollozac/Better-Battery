#if !APP_STORE
import Foundation

/// Derive the conversation from observations the status item already made.
/// No timers, process reads or persistence in the buddy's everyday views.
struct BuddyInsights {
    let snapshot: BatterySnapshot?
    let journal: BatteryUsageJournal
    let date: Date
    let lowPower: Bool

    var mood: BuddyMood {
        guard let snapshot else { return .quiet }
        if snapshot.isCharging || snapshot.isFinishingCharge { return .charging }
        if snapshot.isFullyCharged { return .full }
        if snapshot.isConnectedToPower { return .quiet }
        return snapshot.percentage <= 20 ? .sleepy : .happy
    }

    var status: String {
        guard let snapshot else { return L10n.tr("No reading") }
        return L10n.percentage(snapshot.percentage) + "  ·  " + snapshot.stateDescription
    }

    var estimate: String? {
        guard let snapshot else { return nil }
        let minutes: Int?
        if snapshot.isCharging || snapshot.isFinishingCharge {
            minutes = snapshot.minutesToFull
        } else if !snapshot.isConnectedToPower && snapshot.percentage > 10 {
            minutes = snapshot.minutesRemaining
        } else {
            return nil
        }
        guard let minutes, minutes > 0 else { return nil }
        return BatterySnapshot.formattedDuration(minutes: minutes)
    }

    var now: String {
        guard let snapshot else { return L10n.tr("Battery information unavailable") }
        if snapshot.isFullyCharged { return L10n.tr("All charged up. Ready when you are!") }
        if snapshot.isCharging || snapshot.isFinishingCharge {
            if let estimate { return L10n.tr("About %@ until full.", estimate) }
            if snapshot.isFinishingCharge { return L10n.tr("Almost there. Your Mac is finishing the charge.") }
            return L10n.tr("Charging! I’ll show the time when I have it.")
        }
        if snapshot.isConnectedToPower {
            return L10n.tr("Plugged in, but charging is on pause.")
        }
        if snapshot.percentage <= 1 { return L10n.tr("Save your work and plug in now.") }
        if snapshot.percentage <= 10 {
            return L10n.tr("Running low. Let’s save your work and plug in.")
        }
        if let estimate { return L10n.tr("About %@ left at this pace.", estimate) }
        return L10n.tr("I’m waiting for your Mac’s time estimate.")
    }

    var session: String? {
        if snapshot?.isConnectedToPower == true, let charge = journal.currentCharge, charge.gained > 0 {
            let today = Calendar.autoupdatingCurrent.isDate(charge.start.date, inSameDayAs: date)
            let label = charge.partial
                ? L10n.tr("Observed since %@", charge.start.date.formatted(
                    Date.FormatStyle(date: today ? .omitted : .abbreviated, time: .shortened).locale(L10n.formattingLocale)))
                : L10n.tr("Since plugging in")
            return label + ": " + L10n.percentage(charge.start.level) + " → " + L10n.percentage(charge.end.level)
        }
        guard snapshot?.isConnectedToPower == false, let period = journal.current, period.seconds >= 60 else { return nil }
        return L10n.tr("Since you unplugged: %@ to %@ in %@.", L10n.percentage(period.start.level),
                       L10n.percentage(period.end.level), Self.duration(period.seconds))
    }

    var recentUsage: String? {
        guard let pace else { return nil }
        return L10n.tr("Last %@ on battery: %@ used.", Self.duration(pace.seconds), L10n.percentage(pace.used))
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        BatterySnapshot.formattedDuration(minutes: Int(seconds / 60))
    }

    /// Only the most recent continuous stretch counts. The journal marks
    /// gaps, sleep and restarts; never bridge them or project across a charge.
    struct Pace {
        let seconds: TimeInterval
        let used: Int
        let steady: Bool
        var hourly: Double { Double(used) * 3600 / seconds }

        func minutes(from level: Int, to target: Int) -> Int? {
            guard steady, used >= 3, target > 0, level - target >= 2 else { return nil }
            let minutes = Double(level - target) * seconds / (60 * Double(used))
            guard (5...240).contains(minutes) else { return nil }
            return Int((minutes / 5).rounded()) * 5
        }
    }

    var pace: Pace? {
        guard let snapshot, !snapshot.isConnectedToPower else { return nil }
        let points = journal.timeline(ending: date)
        guard let end = points.last, !end.connected, !end.startsSegment,
              end.level == snapshot.percentage, date.timeIntervalSince(end.date) <= 600 else { return nil }
        // A short reconnect can fall between the two retained points of a
        // five-minute bucket. The observed unplug time still bounds our window.
        let unplugged = journal.current?.start.date ?? .distantPast
        var start = end
        for earlier in points.dropLast().reversed() {
            guard !start.startsSegment, !earlier.connected, earlier.date >= unplugged, earlier.level >= start.level,
                  start.date.timeIntervalSince(earlier.date) <= 600,
                  end.date.timeIntervalSince(earlier.date) <= 2700 else { break }
            start = earlier
        }
        let seconds = end.date.timeIntervalSince(start.date)
        guard seconds >= 1800 else { return nil }
        let midpoint = start.date.addingTimeInterval(seconds / 2)
        guard let mid = points.min(by: {
            abs($0.date.timeIntervalSince(midpoint)) < abs($1.date.timeIntervalSince(midpoint))
        }) else { return nil }
        let first = Double(start.level - mid.level) / mid.date.timeIntervalSince(start.date)
        let last = Double(mid.level - end.level) / end.date.timeIntervalSince(mid.date)
        return Pace(seconds: seconds, used: start.level - end.level,
                    steady: min(first, last) > 0 && max(first, last) <= min(first, last) * 2.5)
    }

    /// Use the same time-weighted denominator as History, with more evidence
    /// required for advice than for a simple chart.
    static func baseline(_ week: [BatteryUsageJournal.Day?]) -> Double? {
        let prior = week.dropLast().compactMap { $0 }.filter { $0.rate != nil }
        guard prior.count >= 2, prior.reduce(0, { $0 + $1.seconds }) >= 7200,
              let recent = BatteryHistoryPane.recentAverage(week), recent > 0 else { return nil }
        return recent
    }

    static func rate(_ value: Double) -> String {
        // Match the menu bar's percent spacing and symbol placement, including
        // when the app language and the Mac's regional format differ.
        (value / 100).formatted(.percent.precision(.fractionLength(0...1))
            .locale(Locale(identifier: L10n.currentLanguageCode)))
    }

    struct Comparison: Equatable {
        let current: Double
        let recent: Double
        var caption: String {
            L10n.tr("Today: %@ per hour · Recent: %@ per hour", rate(current), rate(recent))
        }
        var rows: [(String, Double)] {
            [(L10n.tr("Today"), current), (L10n.tr("Recent average"), recent)]
        }
        func formatted(_ value: Double) -> String { L10n.tr("%@ per hour", rate(value)) }
    }

    var today: (summary: String, detail: String?, comparison: Comparison?) {
        let week = journal.buddyWeek(ending: date)
        let day = week.last ?? nil
        var notes = [String]()
        var comparison: Comparison?
        var summary: String
        if let day, day.seconds >= 60 {
            if day.date < journal.calendar.startOfDay(for: date) {
                notes.append(L10n.tr("Since %@", day.date.formatted(
                    Date.FormatStyle(locale: L10n.formattingLocale, calendar: journal.calendar,
                                     timeZone: journal.calendar.timeZone).month(.abbreviated).day())))
            }
            summary = L10n.tr("%@ awake on battery · %@ used",
                              Self.duration(day.seconds), L10n.percentage(day.used))
            if let rate = day.rate {
                if week.dropLast().compactMap({ $0?.rate }).count >= 2, let recent = BatteryHistoryPane.recentAverage(week) {
                    // Don't give tiny changes or a short, quantized reading a storyline.
                    if day.seconds >= 3600, Self.baseline(week) != nil {
                        notes.append(summary)
                        let tolerance = max(1.0, recent * 0.15)
                        if rate > recent + tolerance {
                            summary = L10n.tr("We’re using battery faster than usual today.")
                        } else if rate < recent - tolerance {
                            summary = L10n.tr("We’re stretching this charge further than usual today.")
                        } else {
                            summary = L10n.tr("Today’s drain is close to your usual pace.")
                        }
                    }
                    comparison = Comparison(current: rate, recent: recent)
                } else {
                    notes.append(L10n.tr("%@ per hour", Self.rate(rate)) + " · " +
                                 L10n.tr("I need a few more days on battery to spot a pattern."))
                }
            } else {
                notes.append(L10n.tr("Average drain appears after 15 minutes awake on battery."))
            }
            if day.screenOffSeconds >= 60, day.screenOffUsed > 0 {
                notes.append(L10n.tr("Screen off, Mac awake: %@ used in %@.",
                                     L10n.percentage(day.screenOffUsed), Self.duration(day.screenOffSeconds)))
            }
        } else {
            summary = L10n.tr("I’ll know today’s pace after 15 minutes awake on battery.")
        }
        if let night = overnightReport {
            if (day?.seconds ?? 0) < 900 {
                if (day?.seconds ?? 0) >= 60 { notes = [summary] }
                summary = night.summary
            } else {
                notes.append(night.summary)
            }
            if let detail = night.detail { notes.append(detail) }
        } else if let nap = journal.lastSleep, nap.end.date <= date,
           nap.end.date >= (day?.date ?? journal.calendar.startOfDay(for: date)) {
            notes.append(L10n.tr("Last sleep: %@ → %@",
                                 L10n.percentage(nap.start.level), L10n.percentage(nap.end.level)))
        }
        return (summary, notes.isEmpty ? nil : notes.joined(separator: "\n"), comparison)
    }

    struct Tip: Equatable {
        enum Kind { case urgent, plugged, check, screenOff, sleepLoss, pace, target, today, power, screen, sleep, call, work, compare }
        let kind: Kind
        let text: String
        var evidence: String?
    }

    /// Rank specific, observed opportunities before general advice. Each
    /// card has an identity independent of the numbers in its localized copy.
    func tips(target: Int?, hint: Check.Hint? = nil) -> [Tip] {
        let week = journal.buddyWeek(ending: date)
        var cards = [Tip]()
        func add(_ kind: Tip.Kind, _ text: String, _ evidence: String? = nil) {
            cards.append(Tip(kind: kind, text: text, evidence: evidence))
        }
        if let snapshot {
            if !snapshot.isConnectedToPower && snapshot.percentage <= 10 {
                add(.urgent, snapshot.percentage <= 1 ? now : L10n.tr("Power is low. Save your work and plug in when you can."))
            }
            switch hint {
            case .sleep: add(.check, L10n.tr("An app asked to keep your Mac awake during your last check. If you’re done with its task, try pausing it."))
            case .busy: add(.check, L10n.tr("Your last check found a busy app. Pause its task if you can, then compare two checks in Usage."))
            case nil: break
            }
            if let pace, snapshot.percentage > 10 {
                if let pattern = personalComparison {
                    add(.pace, pattern.summary, pattern.detail)
                } else if let baseline = Self.baseline(week), pace.used >= 4,
                   pace.hourly > baseline + max(3, baseline * 0.35) {
                    add(.pace, L10n.tr("You lost %@ over the last %@. That’s faster than your recent average. Check Usage for a snapshot.",
                                       L10n.percentage(pace.used), Self.duration(pace.seconds)),
                        L10n.tr("%@ per hour", Self.rate(pace.hourly))
                        + " · " + L10n.tr("Recent average") + ": " + L10n.tr("%@ per hour", Self.rate(baseline)))
                }
                if let target, let minutes = pace.minutes(from: snapshot.percentage, to: target) {
                    add(.target, L10n.tr("At this pace, you could reach %@ in about %@.", L10n.percentage(target),
                                         BatterySnapshot.formattedDuration(minutes: minutes)),
                        L10n.tr("Based on the last %@ on battery, not a macOS estimate.", Self.duration(pace.seconds)))
                }
            }
        }
        if let day = week.last ?? nil {
            if day.screenOffUsed >= 2, day.screenOffSeconds >= 600 {
                add(.screenOff, L10n.tr("You used %@ in %@ with the screen off today. Check Usage for apps asking to keep your Mac awake.",
                                         L10n.percentage(day.screenOffUsed), Self.duration(day.screenOffSeconds)))
            }
            if let rate = day.rate, day.seconds >= 3600, let prior = Self.baseline(week),
               rate > prior + max(1, prior * 0.15), !cards.contains(where: { $0.kind == .pace }) {
                add(.today, L10n.tr("Today’s drain is higher than usual. Try a Usage check, pause a busy task, then check again."),
                    Comparison(current: rate, recent: prior).caption)
            }
        }
        if let nap = journal.lastSleep, nap.seconds >= 3600, nap.used >= 3,
           (0...12 * 3600).contains(date.timeIntervalSince(nap.end.date)) {
            add(.sleepLoss, L10n.tr("Your last sleep used %@ in %@. If that keeps happening, check what’s running before closing the lid.",
                                     L10n.percentage(nap.used), Self.duration(nap.seconds)))
        }
        if let snapshot, snapshot.isConnectedToPower {
            if snapshot.isFullyCharged {
                add(.plugged, L10n.tr("You’re fully charged. Now’s a good time for a big export if you want to save battery for later."))
            } else if snapshot.isCharging || snapshot.isFinishingCharge {
                add(.plugged, chargingAdvice ?? L10n.tr("Still charging? If you’re in a hurry, pause heavy tasks until you unplug."), session)
            } else {
                add(.plugged, L10n.tr("Your Mac is on external power but isn’t charging. If you expected a charge, check the cable and power adapter."))
            }
        } else if snapshot != nil {
            add(.power, lowPower
                ? L10n.tr("Saving power already! Low Power Mode is on. A little less screen brightness can help too.")
                : L10n.tr("Away from an outlet? Try Low Power Mode in Battery settings."))
            if !lowPower { add(.screen, L10n.tr("Try dimming the display a notch. It’s a quick way to stretch a charge.")) }
            add(.work, L10n.tr("Big export or game? Save it for when you’re plugged in if you need this charge to last."))
        }
        if !cards.contains(where: { $0.kind == .screenOff || $0.kind == .check }) {
            add(.sleep, L10n.tr("Stepping away? Put your Mac to sleep. A dark screen doesn’t always mean your Mac is asleep."))
        }
        add(.call, L10n.tr("Video call over? Leave the call and stop screen sharing so the camera and graphics can rest."))
        if !cards.contains(where: { [.check, .pace, .today].contains($0.kind) }) {
            add(.compare, L10n.tr("Curious about a busy app? Pause its task, then measure again and compare the two snapshots."))
        }
        return cards
    }

    struct Check: Equatable {
        enum Hint { case sleep, busy }
        let summary: String
        let detail: String
        let stamp: String
        let sampledAt: Date
        let hint: Hint?
        private let systemWatts: Double?
        private let leader: BatteryDiagnostics.AppImpact?

        func isFresh(at now: Date) -> Bool { (0...600).contains(now.timeIntervalSince(sampledAt)) }

        init(power: BatteryDiagnostics.PowerSnapshot, apps: BatteryDiagnostics.AppSample?, previous: Check? = nil) {
            func watts(_ value: Double) -> String {
                L10n.tr("%@ W", value.formatted(.number.precision(.fractionLength(1)).locale(L10n.formattingLocale)))
            }
            func name(_ raw: String) -> String {
                raw.count > 30 ? String(raw.prefix(29)) + "…" : raw
            }
            sampledAt = power.sampledAt
            systemWatts = power.watts
            leader = apps?.apps.first
            let prior = previous?.isFresh(at: power.sampledAt) == true ? previous : nil
            if power.sleepBlockers.contains(where: { $0.preventsSystemSleep }) { hint = .sleep }
            else if let first = leader, first.watts >= 1 { hint = .busy }
            else { hint = nil }
            var lines = [String]()
            if let before = prior?.systemWatts, let after = power.watts {
                lines.append(L10n.tr("System draw: %@ → %@ since your last check.", watts(before), watts(after)))
            } else {
                lines.append(L10n.tr("System") + " · " + L10n.tr("Power draw") + ": " + (power.watts.map(watts) ?? L10n.tr("Unavailable")))
            }
            if let first = leader {
                if let last = prior?.leader, last.name == first.name {
                    summary = L10n.tr("%@ led both CPU samples: %@ → %@.", name(first.name), watts(last.watts), watts(first.watts))
                } else {
                    summary = L10n.tr("%@ used the most CPU power in this sample, about %@.",
                                      name(first.name), watts(first.watts))
                }
                for app in apps?.apps.dropFirst().prefix(2) ?? [] {
                    lines.append("CPU · " + name(app.name) + "  " + watts(app.watts))
                }
            } else {
                summary = apps == nil ? L10n.tr("I couldn’t measure app activity this time.")
                    : L10n.tr("No significant CPU use detected.")
            }
            if let blocker = power.sleepBlockers.first {
                lines.append(blocker.preventsSystemSleep
                    ? L10n.tr("%@ asked to keep your Mac awake.", name(blocker.name))
                    : L10n.tr("%@ asked to keep your screen on.", name(blocker.name)))
            }
            if apps?.apps.isEmpty == false {
                lines.append(L10n.tr("App estimates exclude the display and graphics."))
            }
            detail = lines.joined(separator: "\n")
            stamp = L10n.tr("Last checked: %@", power.sampledAt.formatted(
                Date.FormatStyle(date: .omitted, time: .standard).locale(L10n.formattingLocale)))
        }
    }
}
#endif
