import AppKit

/// Draws the journal when visible. No animation, timers or live data sources.
@MainActor
final class ChargeTimelineView: NSView {
    private typealias Point = BatteryUsageJournal.TimelinePoint
    private var samples: [Point] = []
    private var end = Date()
    private static let span: TimeInterval = 86_400

    init() {
        super.init(frame: .zero)
        identifier = .init("history.timeline")
        heightAnchor.constraint(equalToConstant: 91).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ samples: [BatteryUsageJournal.TimelinePoint], ending date: Date) {
        self.samples = samples
        self.end = date
        var summary = L10n.tr("No readings yet")
        if let first = samples.first, let latest = samples.last {
            let state = latest.charging ? "Charging" : latest.connected ? "Power Adapter" : "On Battery"
            summary = time(first.date) + ": " + L10n.percentage(first.level) + " → "
                + time(latest.date) + ": " + L10n.percentage(latest.level) + " · " + L10n.tr(state)
        }
        setAccessibilityLabel(L10n.tr("Battery level") + " · " + L10n.tr("Last 24 hours") + ": " + summary)
        needsDisplay = true
    }

    private func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.formattingLocale))
    }

    override func draw(_ dirtyRect: NSRect) {
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        func caption(_ text: String, x: CGFloat, y: CGFloat) {
            let string = NSAttributedString(string: text, attributes: style)
            let origin = min(max(0, x - string.size().width / 2), bounds.width - string.size().width)
            string.draw(at: NSPoint(x: origin, y: y))
        }
        let labelWidth = ceil(NSAttributedString(string: L10n.percentage(100), attributes: style).size().width)
        let plot = NSRect(x: labelWidth + 9, y: 22, width: max(1, bounds.width - labelWidth - 14),
                          height: bounds.height - 29)
        for level in [0, 50, 100] {
            let y = plot.minY + CGFloat(level) / 100 * plot.height
            caption(L10n.percentage(level), x: labelWidth / 2, y: y - 6)
            NSColor.separatorColor.withAlphaComponent(0.35).setFill()
            NSRect(x: plot.minX, y: y, width: plot.width, height: 0.5).fill()
        }
        for step in 0...4 {
            let fraction = Double(step) / 4
            let label = step == 4 ? L10n.tr("Now") : time(end - Self.span * (1 - fraction))
            caption(label, x: plot.minX + fraction * plot.width, y: 0)
        }
        guard !samples.isEmpty else {
            caption(L10n.tr("No readings yet"), x: plot.midX, y: plot.midY - 6)
            return
        }
        func position(_ sample: Point) -> NSPoint {
            let x = 1 + sample.date.timeIntervalSince(end) / Self.span
            return NSPoint(x: plot.minX + plot.width * x, y: plot.minY + plot.height * CGFloat(sample.level) / 100)
        }
        func color(_ sample: Point) -> NSColor {
            sample.charging ? .systemGreen : (sample.connected ? .secondaryLabelColor : .controlAccentColor)
        }
        // Batch contiguous strokes. No interpolation across sleep, missing
        // readings or launches. Use a dashed stroke as a second charging cue.
        var start = 0
        while start < samples.count {
            let first = samples[start]
            var last = start
            while last + 1 < samples.count && !samples[last + 1].startsSegment {
                last += 1
                if samples[last].charging != first.charging || samples[last].connected != first.connected { break }
            }
            let a = position(first)
            let b = position(samples[last])
            let ink = color(first)
            if last > start {
                let path = NSBezierPath()
                path.move(to: a)
                for sample in samples[(start + 1)...last] { path.line(to: position(sample)) }
                path.lineWidth = 2
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                if first.charging { path.setLineDash([4, 3], count: 2, phase: 0) }
                ink.setStroke()
                path.stroke()
                path.line(to: NSPoint(x: b.x, y: plot.minY))
                path.line(to: NSPoint(x: a.x, y: plot.minY))
                path.close()
                ink.withAlphaComponent(0.1).setFill()
                path.fill()
            }
            if start == last || last == samples.count - 1 {
                color(samples[last]).setFill()
                NSBezierPath(ovalIn: NSRect(x: b.x - 3, y: b.y - 3, width: 6, height: 6)).fill()
            }
            start = last > start && last + 1 < samples.count && !samples[last + 1].startsSegment ? last : last + 1
        }
    }
}
