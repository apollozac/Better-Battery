#if !APP_STORE
import AppKit

/// Two rates with a shared zero and scale. Keep both values visible; the
/// bars are a visual aid, not a second battery-level indicator.
@MainActor
final class BuddyComparison: NSView {
    override var isFlipped: Bool { true }
    private let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private let number = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    private var rows = [(label: NSAttributedString, value: NSAttributedString, fraction: CGFloat)]()
    private var rowHeight: CGFloat = 0
    private var accent: NSColor = .labelColor

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func configure(_ comparison: BuddyInsights.Comparison, width: CGFloat, accent: NSColor) -> CGFloat {
        self.accent = accent
        let scale = max(comparison.current, comparison.recent, 1)
        rows = comparison.rows.map { title, rate in
            let label = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            let value = NSAttributedString(string: comparison.formatted(rate),
                attributes: [.font: number, .foregroundColor: NSColor.labelColor])
            return (label, value, CGFloat(rate / scale))
        }
        let line = ceil(rows.map { max($0.label.size().height, $0.value.size().height) }.max() ?? 16)
        let wrap = rows.contains { $0.label.size().width + $0.value.size().width + 8 > width }
        rowHeight = (wrap ? 2 : 1) * line + 16
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(comparison.caption)
        needsDisplay = true
        return rowHeight * CGFloat(rows.count)
    }

    override func draw(_ dirtyRect: NSRect) {
        let colors: [NSColor] = [accent, .secondaryLabelColor]
        for (index, row) in rows.enumerated() {
            let y = CGFloat(index) * rowHeight
            row.label.draw(at: NSPoint(x: 0, y: y))
            row.value.draw(at: NSPoint(x: bounds.width - row.value.size().width,
                                       y: y + rowHeight - 16 - ceil(row.value.size().height)))
            var bar = NSRect(x: 0, y: y + rowHeight - 12, width: bounds.width, height: 5)
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
            bar.size.width *= row.fraction
            colors[index].setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
        }
    }
}
#endif
