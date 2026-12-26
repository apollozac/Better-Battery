import AppKit

enum HistoryExport: Int, CaseIterable {
    case csv, json
}

/// History only consumes existing observations. Diagnostics are separate user actions.
@MainActor
final class BatteryHistoryPane {
    let view: NSView
    let diagnostics: PowerActivityCard
    private let awake = BatteryHistoryPane.value()
    private let screenOff = BatteryHistoryPane.value()
    private let timeline = ChargeTimelineView()
    private let used = BatteryHistoryPane.value()
    private let rate = BatteryHistoryPane.value()
    private let recentRate = BatteryHistoryPane.value()
    private let averageRow: NSView
    private let chart = UsageWeekView()
    private let rateNote = SettingsVisuals.label("Average drain appears after 15 minutes awake on battery.",
                                               size: 11, secondary: true)
    private let sleep = NSStackView()
    private let sessions = NSStackView()
    private let charges = NSStackView()
    private var lastCharges: [BatteryUsageJournal.ChargeSession]?
    private var showingCurrentCharge = false
    private var lastSessions: [BatteryUsageJournal.Period]?
    private var lastSleeps: [BatteryUsageJournal.Period]?

    private static func value() -> NSTextField {
        let field = NSTextField(labelWithString: "—")
        field.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        return field
    }

    init(target: AnyObject, healthAction: Selector, exportAction: Selector, diagnostics: PowerActivityCard) {
        self.diagnostics = diagnostics
        let health = NSButton(title: L10n.tr("Battery Health"), target: target, action: healthAction)
        health.controlSize = .small
        health.imagePosition = .imageTrailing
        health.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
        let export = NSPopUpButton(frame: .zero, pullsDown: true)
        export.identifier = .init("history.export")
        export.controlSize = .small
        export.addItem(withTitle: L10n.tr("Export History…"))
        for format in HistoryExport.allCases {
            let item = NSMenuItem(title: format == .csv ? "CSV…" : "JSON…", action: exportAction, keyEquivalent: "")
            item.target = target
            item.tag = format.rawValue
            export.menu?.addItem(item)
        }
        let heading = NSStackView(views: [SettingsVisuals.heading("Today", symbol: "sun.max"), NSView(), export])
        heading.alignment = .centerY
        let timelineRow = NSStackView(views: [timeline])
        timeline.widthAnchor.constraint(equalTo: timelineRow.widthAnchor).isActive = true
        screenOff.identifier = .init("history.screenOff")
        let chartRow = NSStackView(views: [chart])
        chart.widthAnchor.constraint(equalTo: chartRow.widthAnchor).isActive = true
        averageRow = SettingsVisuals.row("Recent average", control: recentRate)
        recentRate.identifier = .init("history.recentRate")
        recentRate.textColor = .secondaryLabelColor
        let summary = SettingsVisuals.card([
            heading, SettingsVisuals.row("Awake on battery", control: awake),
            SettingsVisuals.row("Screen off on battery", control: screenOff),
            SettingsVisuals.row("Battery used", control: used),
            SettingsVisuals.row("Average drain", control: rate), averageRow, rateNote,
            SettingsVisuals.label("Last 24 hours", size: 11, weight: .medium, secondary: true), timelineRow,
            SettingsVisuals.label("Last 7 days", size: 11, weight: .medium, secondary: true), chartRow
        ], spacing: 7, afterHeading: 10)
        summary.identifier = .init("history.today")
        for stack in [sleep, sessions, charges] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 8
        }
        let sleepCard = SettingsVisuals.card([SettingsVisuals.heading("Sleep", symbol: "moon.stars"), sleep])
        let sessionCard = SettingsVisuals.card([SettingsVisuals.heading("Recent sessions", symbol: "battery.50percent"), sessions])
        let chargeCard = SettingsVisuals.card([SettingsVisuals.heading("Charging sessions", symbol: "bolt.fill"), charges])
        chargeCard.identifier = .init("history.charges")
        sleepCard.identifier = .init("history.sleep")
        sessionCard.identifier = .init("history.sessions")
        let note = SettingsVisuals.label("Recorded locally from power changes. No extra polling.", size: 11, secondary: true)
        let footer = NSStackView(views: [note, NSView(), health])
        footer.alignment = .centerY
        footer.heightAnchor.constraint(greaterThanOrEqualTo: note.heightAnchor).isActive = true
        view = SettingsVisuals.page([summary, diagnostics.view, chargeCard, sleepCard, sessionCard, footer], grouped: true)
        view.identifier = .init("history.page")
    }

    func update(_ journal: BatteryUsageJournal, now: Date = Date()) {
        let week = journal.week(ending: now)
        let today = week.last ?? nil
        awake.stringValue = today.map { Self.duration($0.seconds) } ?? "—"
        if let today, today.screenOffSeconds > 0 {
            // A short display sleep can be timed even without two readings inside it.
            let drop = today.screenOffUsed > 0 ? " · " + L10n.percentage(today.screenOffUsed) : ""
            screenOff.stringValue = Self.duration(today.screenOffSeconds) + drop
        } else {
            screenOff.stringValue = "—"
        }
        timeline.update(journal.timeline(ending: now), ending: now, sleeps: journal.sleeps)
        used.stringValue = today.map { L10n.percentage($0.used) } ?? "—"
        rate.stringValue = today?.rate.map(Self.rateText) ?? "—"
        let average = Self.recentAverage(week)
        recentRate.stringValue = average.map(Self.rateText) ?? "—"
        averageRow.isHidden = average == nil
        rateNote.isHidden = today?.rate != nil
        chart.update(week, now: now)
        let live = journal.currentCharge != nil
        let charging = [journal.currentCharge].compactMap { $0 } + journal.recentCharges.prefix(3)
        if lastCharges != charging || showingCurrentCharge != live {
            lastCharges = charging
            showingCurrentCharge = live
            let rows = charging.enumerated().map { chargeRow($0.element, live: live && $0.offset == 0) }
            setContent(charges, rows: rows, placeholder: "No readings yet")
        }
        let nights = [journal.overnight, journal.lastSleep].compactMap { $0 }
        if lastSleeps != nights {
            lastSleeps = nights
            var views: [NSView] = []
            if let overnight = journal.overnight {
                views.append(periodRow(overnight, key: "Overnight battery drain"))
            }
            if let latest = journal.lastSleep, latest != journal.overnight {
                views.append(periodRow(latest, key: "Last sleep on battery"))
            }
            setContent(sleep, rows: views, placeholder: "Sleep data appears after your Mac sleeps and wakes on battery.")
        }
        let latest = Array(journal.recent.prefix(5))
        if lastSessions != latest {
            lastSessions = latest
            let views = latest.enumerated().map { i, period in
                periodRow(period, key: i == 0 ? "Last time on battery" : nil)
            }
            setContent(sessions, rows: views, placeholder: "Waiting for an unplug and reconnect.")
        }
    }

    // Compare like with like: the rate over observed awake hours on battery,
    // excluding today, missing days, and days too short to show their own rate.
    nonisolated static func recentAverage(_ week: [BatteryUsageJournal.Day?]) -> Double? {
        let days = week.dropLast().compactMap { $0 }.filter { $0.rate != nil }
        let seconds = days.reduce(0) { $0 + $1.seconds }
        guard seconds > 0 else { return nil }
        return days.reduce(0.0) { $0 + Double($1.used) } * 3600 / seconds
    }

    nonisolated private static func rateText(_ rate: Double) -> String {
        let value = (rate / 100).formatted(.percent.precision(.fractionLength(0...1)).locale(L10n.formattingLocale))
        return L10n.tr("%@ per hour", value)
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "< " + L10n.tr("%d min", 1) : BatterySnapshot.formattedDuration(minutes: Int(seconds / 60))
    }

    private func chargeRow(_ session: BatteryUsageJournal.ChargeSession, live: Bool) -> NSView {
        let dateStyle = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.formattingLocale)
        let start = session.start.date.formatted(dateStyle)
        var timestamp = session.partial ? L10n.tr("Observed since %@", start) : start
        if live {
            timestamp = L10n.tr("Live • %@", timestamp)
        } else {
            let sameDay = Calendar.current.isDate(session.start.date, inSameDayAs: session.end.date)
            let time = Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.formattingLocale)
            timestamp += " – " + session.end.date.formatted(sameDay ? time : dateStyle)
        }
        let title = NSTextField(wrappingLabelWithString: timestamp)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        let levels = NSTextField(labelWithString:
            L10n.percentage(session.start.level) + " → " + L10n.percentage(session.end.level))
        levels.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        levels.textColor = .secondaryLabelColor
        levels.setContentCompressionResistancePriority(.required, for: .horizontal)
        let gain = Self.value()
        gain.stringValue = (session.gained > 0 ? "+" : "") + L10n.percentage(session.gained)
        gain.setAccessibilityLabel(L10n.tr("Battery gained"))
        gain.alignment = .right
        gain.widthAnchor.constraint(greaterThanOrEqualToConstant: 49).isActive = true
        gain.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = NSStackView(views: [title, NSView(), levels, gain])
        line.alignment = .centerY
        line.heightAnchor.constraint(greaterThanOrEqualTo: title.heightAnchor).isActive = true
        let duration = session.chargingSeconds > 0 ? Self.duration(session.chargingSeconds) : "—"
        var detail = L10n.tr("Charging time") + ": " + duration
        if let watts = session.adapterWatts {
            detail += "  ·  " + L10n.tr("Adapter rating") + ": " + L10n.tr("%d W", watts)
        }
        let caption = NSTextField(wrappingLabelWithString: detail)
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        let row = NSStackView(views: [line, caption])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 2
        line.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        caption.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        return row
    }

    private func periodRow(_ period: BatteryUsageJournal.Period, key: String?) -> NSView {
        let date = period.end.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.formattingLocale))
        let label = NSTextField(wrappingLabelWithString: key.map { L10n.tr($0) } ?? date)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        let labels = NSStackView(views: [label])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        if key != nil {
            let timestamp = NSTextField(labelWithString: date)
            timestamp.font = .systemFont(ofSize: 11)
            timestamp.textColor = .secondaryLabelColor
            labels.addArrangedSubview(timestamp)
        }
        let levels = NSTextField(labelWithString:
            L10n.percentage(period.start.level) + " → " + L10n.percentage(period.end.level))
        levels.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        levels.textColor = .secondaryLabelColor
        let elapsed = Self.value()
        elapsed.stringValue = Self.duration(period.seconds)
        let result = Self.value()
        result.stringValue = "−" + L10n.percentage(period.used)
        if period.used == 0 { result.stringValue = L10n.percentage(0) }
        result.alignment = .right
        result.widthAnchor.constraint(greaterThanOrEqualToConstant: 49).isActive = true
        let row = NSStackView(views: [labels, NSView(), levels, elapsed, result])
        row.alignment = .centerY
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualTo: labels.heightAnchor).isActive = true
        return row
    }

    private func setContent(_ stack: NSStackView, rows: [NSView], placeholder: String) {
        for row in stack.arrangedSubviews { stack.removeArrangedSubview(row); row.removeFromSuperview() }
        for row in rows.isEmpty ? [SettingsVisuals.label(placeholder, size: 12, secondary: true)] : rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
}

@MainActor
private final class UsageWeekView: NSView {
    private struct Column {
        let day: String
        let value: Int?
    }
    private var columns: [Column] = []

    init() {
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: 76).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ days: [BatteryUsageJournal.Day?], now: Date) {
        let style = Date.FormatStyle().weekday(.abbreviated).locale(L10n.formattingLocale)
        columns = days.enumerated().map { index, day in
            let date = Calendar.autoupdatingCurrent.date(byAdding: .day, value: index - 6, to: now) ?? now
            return Column(day: date.formatted(style), value: day?.used)
        }
        let description = columns.map { $0.day + ": " + ($0.value.map { L10n.percentage($0) } ?? L10n.tr("No readings yet")) }
        setAccessibilityLabel(L10n.tr("Battery used") + "\n" + description.joined(separator: "\n"))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !columns.isEmpty else { return }
        let maximum = CGFloat(max(10, columns.compactMap(\.value).max() ?? 0))
        let advance = bounds.width / CGFloat(columns.count)
        for (index, column) in columns.enumerated() {
            let x = advance * (CGFloat(index) + 0.5)
            let current = index == columns.count - 1
            func caption(_ text: String, y: CGFloat, color: NSColor) {
                let title = NSAttributedString(string: text, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: current ? .semibold : .regular),
                    .foregroundColor: color
                ])
                title.draw(at: NSPoint(x: x - title.size().width / 2, y: y))
            }
            caption(column.day, y: 0, color: current ? .labelColor : .secondaryLabelColor)
            let h = max(2, CGFloat(column.value ?? 0) / maximum * 38)
            let bar = NSRect(x: x - 11, y: 19, width: 22, height: h)
            let color = current ? NSColor.controlAccentColor : NSColor.controlAccentColor.withAlphaComponent(0.54)
            (column.value == nil ? NSColor.quaternaryLabelColor : color).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
            caption(column.value.map { L10n.percentage($0) } ?? "—", y: bar.maxY + 2,
                    color: column.value == nil ? .tertiaryLabelColor : .labelColor)
        }
    }
}
