import AppKit

/// The owner supplies readings; this view does not fetch, schedule, or persist anything.
@MainActor
final class BatteryHealthPane {
    let dial = CapacityDial()
    private let condition = SettingsVisuals.label("Unavailable", size: 15, weight: .semibold)
    private let cycles = NSTextField(labelWithString: "—")
    private let checked = SettingsVisuals.label("Not checked yet", size: 11, secondary: true)
    private let journalDate = NSTextField(labelWithString: "")
    private let deltaCapacity = NSTextField(labelWithString: "")
    private let deltaCycles = NSTextField(labelWithString: "")
    private let monthlyCycles = NSTextField(labelWithString: "")
    private let monthlyBaseline = NSTextField(wrappingLabelWithString: "")
    private let monthlySection: NSStackView
    private let journalCard: NSView
    private let journalStack: NSStackView
    let view: NSView

    init(cycleLimit: Int?, target: AnyObject, supportAction: Selector) {
        var cards: [NSView] = []
#if !APP_STORE
        let title = SettingsVisuals.label("Maximum Capacity", size: 21, weight: .semibold)
        let conditionCaption = SettingsVisuals.label("Condition", size: 11, secondary: true)
        let info = NSStackView(views: [title, SettingsVisuals.label("Compared with when new", size: 13, secondary: true),
                                         conditionCaption, condition])
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 3
        info.setCustomSpacing(14, after: info.arrangedSubviews[1])
        let hero = NSStackView(views: [dial, info])
        hero.orientation = .horizontal
        hero.alignment = .centerY
        hero.spacing = 18
        cards.append(SettingsVisuals.card([hero]))
#endif
        cycles.font = .monospacedDigitSystemFont(ofSize: 25, weight: .medium)
        let cycleRow = SettingsVisuals.row("Cycle Count", control: cycles)
        var cycleViews = [cycleRow]
        if let cycleLimit {
            let limit = NSTextField(labelWithString: cycleLimit.formatted(.number.locale(L10n.formattingLocale)))
            limit.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
            limit.identifier = .init("health.cycleLimit")
            cycleViews.append(SettingsVisuals.row("Design cycle limit for this model", control: limit))
        }
        cards.append(SettingsVisuals.card(cycleViews, spacing: 8))

        journalStack = NSStackView()
        journalStack.orientation = .vertical
        journalStack.alignment = .leading
        journalStack.spacing = 8
        for (key, label) in [("Capacity change (percentage points)", deltaCapacity), ("Additional cycles", deltaCycles)] {
            label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
            let row = SettingsVisuals.row(key, control: label)
            journalStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: journalStack.widthAnchor).isActive = true
        }
        journalDate.font = .systemFont(ofSize: 12)
        journalDate.textColor = .secondaryLabelColor
        monthlyCycles.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        monthlyBaseline.font = .systemFont(ofSize: 11)
        monthlyBaseline.textColor = .secondaryLabelColor
        let monthlyRow = SettingsVisuals.row("Cycles this month", control: monthlyCycles)
        monthlySection = NSStackView(views: [monthlyRow, monthlyBaseline])
        monthlySection.orientation = .vertical
        monthlySection.alignment = .leading
        monthlySection.spacing = 2
        monthlySection.identifier = .init("health.monthlyCycles")
        monthlyRow.widthAnchor.constraint(equalTo: monthlySection.widthAnchor).isActive = true
        monthlyBaseline.widthAnchor.constraint(lessThanOrEqualTo: monthlySection.widthAnchor).isActive = true
        journalCard = SettingsVisuals.card([SettingsVisuals.heading("Health Journal", symbol: "book"),
                                           journalDate, journalStack, monthlySection], spacing: 8)
        journalCard.identifier = .init("health.journal")
        journalCard.isHidden = true
        cards.append(journalCard)
        checked.identifier = .init("health.lastChecked")
        let support = NSButton(title: L10n.tr("Learn about battery cycle counts…"), target: target, action: supportAction)
        support.isBordered = false
        support.alignment = .left
        support.attributedTitle = NSAttributedString(string: support.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        let footer = NSStackView(views: [checked, support])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 8
        cards.append(footer)
        view = SettingsVisuals.page(cards)
    }

    func update(snapshot: BatteryHealthSnapshot?, lastChecked: Date?, journal: BatteryHealthJournal, loading: Bool,
                now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) {
        dial.update(snapshot?.maximumCapacity)
        condition.stringValue = snapshot?.condition.map { L10n.tr($0) } ?? L10n.tr(loading ? "Loading…" : "Unavailable")
        cycles.stringValue = snapshot?.cycleCount?.formatted(.number.locale(L10n.formattingLocale)) ?? "—"
        checked.stringValue = lastChecked.map {
            L10n.tr("Last checked: %@", $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.formattingLocale)))
        }
            ?? L10n.tr("Not checked yet")

        guard let (first, latest) = journal.comparison else {
            journalCard.isHidden = true
            return
        }
        journalDate.stringValue = L10n.tr("Since %@", first.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L10n.formattingLocale)))
        var hasComparison = false
        for (index, values) in [(first.maximumCapacity, latest.maximumCapacity), (first.cycleCount, latest.cycleCount)].enumerated() {
            let row = journalStack.arrangedSubviews[index]
            if let old = values.0, let new = values.1 {
                let label = index == 0 ? deltaCapacity : deltaCycles
                label.stringValue = (new - old).formatted(.number.sign(strategy: .always(includingZero: false)).locale(L10n.formattingLocale))
                row.isHidden = false
                hasComparison = true
            } else {
                row.isHidden = true
            }
        }
        journalDate.isHidden = !hasComparison
        journalStack.isHidden = !hasComparison
        if let month = journal.monthlyCycles(at: now, calendar: calendar) {
            let date = month.baseline.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                timeZone: calendar.timeZone).locale(L10n.formattingLocale))
            monthlyCycles.stringValue = month.added.formatted(.number.locale(L10n.formattingLocale))
            monthlyBaseline.stringValue = L10n.tr("Observed since %@", date)
            monthlySection.isHidden = false
        } else {
            monthlySection.isHidden = true
        }
        journalCard.isHidden = !hasComparison && monthlySection.isHidden
    }
}

/// Capacity relative to new, not the current charge. A missing reading never paints a zero.
@MainActor
final class CapacityDial: NSView {
    private let value = NSTextField(labelWithString: "—")
    private(set) var capacity: Int?

    init() {
        super.init(frame: .zero)
        value.font = .monospacedDigitSystemFont(ofSize: 31, weight: .semibold)
        value.translatesAutoresizingMaskIntoConstraints = false
        value.setAccessibilityElement(false)
        addSubview(value)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 120), heightAnchor.constraint(equalTo: widthAnchor),
            value.centerXAnchor.constraint(equalTo: centerXAnchor), value.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel(L10n.tr("Maximum Capacity"))
        update(nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ reading: Int?) {
        capacity = reading.flatMap { (0...100).contains($0) ? $0 : nil }
        value.stringValue = capacity.map { L10n.percentage($0) } ?? "—"
        setAccessibilityValue(capacity == nil ? L10n.tr("Unavailable") : value.stringValue)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 6, dy: 6)
        let track = NSBezierPath(ovalIn: rect)
        track.lineWidth = 9
        NSColor.quaternaryLabelColor.setStroke()
        track.stroke()
        guard let capacity, capacity > 0 else { return }
        NSColor.controlAccentColor.setStroke()
        if capacity == 100 { track.stroke(); return }
        let fill = NSBezierPath()
        fill.appendArc(withCenter: .init(x: bounds.midX, y: bounds.midY), radius: rect.width / 2,
                       startAngle: 90, endAngle: 90 - CGFloat(capacity) * 3.6, clockwise: true)
        fill.lineWidth = track.lineWidth
        fill.lineCapStyle = .round
        fill.stroke()
    }
}
