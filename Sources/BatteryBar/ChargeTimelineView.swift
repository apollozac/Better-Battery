import AppKit

/// Uses only the observations already in the journal. Selection, including
/// accessibility navigation, always resolves to a real recorded sample.
@MainActor
final class ChargeTimelineView: NSView {
    private typealias Point = BatteryUsageJournal.TimelinePoint
    private var samples: [Point] = []
    private var sleeps: [BatteryUsageJournal.Period] = []
    private var end = Date()
    private static let span: TimeInterval = 86_400
    private enum Inspection: Equatable {
        case point(Int), sleep(Int), gap
    }
    private var focus: Inspection?
    private var anchor: Int?
    private var dragging = false
    private var tracking: NSTrackingArea?
    static let hintKey = "Drag or use Shift + arrow keys to compare."
    static var hintFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .regular) }
    private let hint = L10n.tr(ChargeTimelineView.hintKey)
    private var readout = ""

    init() {
        super.init(frame: .zero)
        identifier = .init("history.timeline")
        heightAnchor.constraint(equalToConstant: 111).isActive = true
        focusRingType = .exterior
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L10n.tr("Battery level") + " · " + L10n.tr("Last 24 hours"))
        setAccessibilityHelp(hint)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ samples: [BatteryUsageJournal.TimelinePoint], ending date: Date,
                sleeps: [BatteryUsageJournal.Period] = []) {
        // The rolling journal can evict the oldest point or replace its tail.
        // Never silently move a selection to the observation at a reused index.
        let oldFocus = focusedIndex.map { self.samples[$0].date }
        let oldAnchor = anchor.map { self.samples[$0].date }
        self.samples = samples
        self.sleeps = sleeps.filter { $0.valid && $0.end.date > date - Self.span && $0.start.date < date }
        end = date
        focus = oldFocus.flatMap { date in samples.firstIndex { $0.date == date } }.map(Inspection.point)
        anchor = oldAnchor.flatMap { date in samples.firstIndex { $0.date == date } }
        if focus == nil || anchor == nil { dragging = false; anchor = nil }
        setAccessibilityEnabled(!samples.isEmpty)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(max(0, samples.count - 1))
        updateReadout()
    }

    private var focusedIndex: Int? {
        if case let .point(index) = focus { return index }
        return nil
    }

    private var comparison: ClosedRange<Int>? {
        guard let anchor, let index = focusedIndex, index != anchor else { return nil }
        return min(anchor, index)...max(anchor, index)
    }

    private func updateReadout() {
        func reading(_ point: Point) -> String {
            time(point.date) + " · " + L10n.percentage(point.level)
        }
        func change(_ delta: Int, _ seconds: TimeInterval) -> String {
            let sign = delta < 0 ? "−" : delta > 0 ? "+" : ""
            let duration = seconds < 60 ? "< " + L10n.tr("%d min", 1)
                : BatterySnapshot.formattedDuration(minutes: Int(seconds / 60))
            return duration + "  ·  " + sign + L10n.percentage(abs(delta))
        }
        var description: String
        switch focus {
        case .point(let index):
            let point = samples[index]
            if let range = comparison {
                let a = samples[range.lowerBound], b = samples[range.upperBound]
                // The net change between measured endpoints is known even if
                // the path isn't. Never derive a usage rate across a break.
                let breaks = samples[range].dropFirst().filter(\.startsSegment)
                let result = change(b.level - a.level, b.date.timeIntervalSince(a.date))
                if breaks.isEmpty {
                    description = reading(a) + "  →  " + reading(b) + "    " + result
                } else {
                    let knownSleep = breaks.allSatisfy { wake in sleeps.contains { $0.end.date == wake.date } }
                    let reason = knownSleep ? L10n.tr("Sleep") : L10n.tr("No reading")
                    description = reading(a) + "  …  " + reading(b) + "    " + result + "  ·  " + reason
                }
            } else {
                let state = point.charging ? "Charging" : point.connected ? "Power Adapter" : "On Battery"
                description = reading(point) + " · " + L10n.tr(state)
            }
        case .sleep(let index):
            let sleep = sleeps[index]
            description = L10n.tr("Sleep") + "  ·  " + time(sleep.start.date) + " → "
                + time(sleep.end.date) + "    " + change(-sleep.used, sleep.seconds)
        case .gap: description = L10n.tr("No reading")
        case nil:
            if let first = samples.first, let last = samples.last {
                description = reading(first) + " → " + reading(last)
            } else {
                description = L10n.tr("No readings yet")
            }
        }
        readout = focus == nil ? hint : description
        setAccessibilityValue(focusedIndex ?? max(0, samples.count - 1))
        setAccessibilityValueDescription(description)
        needsDisplay = true
    }

    private func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.formattingLocale))
    }

    var plotBounds: NSRect {
        let width = ceil((L10n.percentage(100) as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        ]).width)
        return NSRect(x: width + 9, y: 42, width: max(1, bounds.width - width - 14),
                      height: max(1, bounds.height - 49))
    }

    private func hit(at event: NSEvent) -> Inspection? {
        let location = convert(event.locationInWindow, from: nil)
        let area = plotBounds
        guard !samples.isEmpty, dragging || area.insetBy(dx: -5, dy: -6).contains(location) else { return nil }
        let fraction = min(1, max(0, (location.x - area.minX) / area.width))
        let date = end - Self.span * (1 - fraction)
        let next = samples.firstIndex { $0.date >= date } ?? samples.count
        let left = max(0, next - 1), right = min(next, samples.count - 1)
        let nearest = date.timeIntervalSince(samples[left].date) < samples[right].date.timeIntervalSince(date)
            ? left : right
        // Allow a few pixels around isolated points, but don't snap a cursor
        // in empty space to a reading many hours away.
        let distance = abs(samples[nearest].date.timeIntervalSince(date)) * area.width / Self.span
        if distance < 0.5 || (left != right && !samples[right].startsSegment) { return .point(nearest) }
        if let index = sleeps.firstIndex(where: { $0.start.date <= date && date < $0.end.date }) {
            return .sleep(index)
        }
        return distance <= 3 ? .point(nearest) : .gap
    }

    private func inspect(_ target: Inspection?, from start: Int? = nil) {
        guard target != focus || anchor != start else { return }
        focus = target
        anchor = start
        updateReadout()
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
            options: [.inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        if !dragging { inspect(hit(at: event)) }
    }
    override func mouseExited(with event: NSEvent) {
        if !dragging { inspect(nil) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let target = hit(at: event)
        if case .point(let index) = target {
            dragging = true
            inspect(target, from: index)
        } else {
            inspect(target)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if dragging { inspect(hit(at: event), from: anchor) }
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        mouseDragged(with: event)
        dragging = false
    }

    override var acceptsFirstResponder: Bool { !samples.isEmpty }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        dragging = false
        inspect(nil)
        return true
    }

    @discardableResult
    private func move(_ step: Int, extending: Bool = false) -> Bool {
        guard !samples.isEmpty else { return false }
        let current = focusedIndex ?? samples.count - 1
        let target = min(samples.count - 1, max(0, current + step))
        inspect(.point(target), from: extending ? anchor ?? current : nil)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }

    override func accessibilityPerformIncrement() -> Bool { move(1) }
    override func accessibilityPerformDecrement() -> Bool { move(-1) }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        let extend = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 123: move(-1, extending: extend)
        case 124: move(1, extending: extend)
        case 115: move(-samples.count, extending: extend)
        case 119: move(samples.count, extending: extend)
        case 53: dragging = false; inspect(nil)
        default: super.keyDown(with: event)
        }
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
        let plot = plotBounds
        func x(_ date: Date) -> CGFloat {
            let fraction = min(1, max(0, 1 + date.timeIntervalSince(end) / Self.span))
            return plot.minX + fraction * plot.width
        }
        func band(_ a: Date, _ b: Date) -> NSRect {
            NSRect(x: x(a), y: plot.minY, width: x(b) - x(a), height: plot.height)
        }
        for (i, sleep) in sleeps.enumerated() {
            let rect = band(sleep.start.date, sleep.end.date)
            NSColor.systemIndigo.withAlphaComponent(focus == .sleep(i) ? 0.22 : 0.1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            if rect.width > 22,
               let moon = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: nil),
               let context = NSGraphicsContext.current?.cgContext {
                // Direct drawing doesn't tint template symbols like NSImageView.
                let icon = NSRect(x: rect.midX - 7, y: rect.midY - 7, width: 14, height: 14)
                NSGraphicsContext.saveGraphicsState()
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                moon.draw(in: icon)
                NSColor.secondaryLabelColor.setFill()
                icon.fill(using: .sourceIn)
                context.endTransparencyLayer()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        if let range = comparison, !samples[range].dropFirst().contains(where: \.startsSegment) {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            band(samples[range.lowerBound].date, samples[range.upperBound].date).fill()
        }
        for level in [0, 50, 100] {
            let y = plot.minY + CGFloat(level) / 100 * plot.height
            caption(L10n.percentage(level), x: (plot.minX - 9) / 2, y: y - 6)
            NSColor.separatorColor.withAlphaComponent(0.35).setFill()
            NSRect(x: plot.minX, y: y, width: plot.width, height: 0.5).fill()
        }
        for step in 0...4 {
            let fraction = Double(step) / 4
            let label = step == 4 ? L10n.tr("Now") : time(end - Self.span * (1 - fraction))
            caption(label, x: plot.minX + fraction * plot.width, y: 20)
        }
        guard !samples.isEmpty else {
            caption(L10n.tr("No readings yet"), x: plot.midX, y: plot.midY - 6)
            return
        }
        func position(_ sample: Point) -> NSPoint {
            NSPoint(x: x(sample.date), y: plot.minY + plot.height * CGFloat(sample.level) / 100)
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
                else if first.connected { path.setLineDash([1, 4], count: 2, phase: 0) }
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
        func marker(_ index: Int) {
            let sample = samples[index], center = position(sample)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: center.x, y: plot.minY))
            line.line(to: NSPoint(x: center.x, y: plot.maxY))
            NSColor.secondaryLabelColor.setStroke()
            line.stroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
            color(sample).setFill()
            circle.fill()
            NSColor.controlBackgroundColor.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
        }
        if let anchor, anchor != focusedIndex { marker(anchor) }
        if let index = focusedIndex { marker(index) }
        let readoutStyle = NSMutableParagraphStyle()
        readoutStyle.alignment = .center
        readoutStyle.lineBreakMode = .byTruncatingTail
        (readout as NSString).draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: 17),
            withAttributes: [
                .font: focus == nil ? Self.hintFont : NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: focus == nil ? NSColor.secondaryLabelColor : NSColor.labelColor,
                .paragraphStyle: readoutStyle
            ])
    }
}
