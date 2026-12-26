import AppKit
import IOKit.ps

struct BatteryMenuSummary {
    let level: Int?
    let percentage: String
    let status: String
    let estimate: String?
    let details: [(String, String)]

    static func adapterRating() -> Int? {
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        guard let watts = adapter?[kIOPSPowerAdapterWattsKey] as? Int, watts > 0 else { return nil }
        return watts
    }

    init(snapshot: BatterySnapshot?, chargeLevels: Set<Int>, adapterWatts: Int?,
         unpluggedMinutes: Int?, lowPower: Bool, batteryUsed: Int? = nil, drainLevels: Set<Int> = [],
         currentCharge: BatteryUsageJournal.ChargeSession? = nil, now: Date = Date()) {
        level = snapshot?.percentage
        guard let snapshot else {
            percentage = "—"
            status = L10n.tr("Battery information unavailable")
            estimate = nil
            details = []
            return
        }
        percentage = L10n.percentage(snapshot.percentage)
        status = snapshot.stateDescription
        let time = snapshot.timeDescription
        estimate = time == status ? nil : time
        var rows: [(String, String)] = []
        if snapshot.isConnectedToPower {
            if let session = currentCharge {
                let minutes = max(0, Int(now.timeIntervalSince(session.start.date) / 60))
                let since = session.start.date.formatted(Date.FormatStyle(date: .numeric, time: .shortened)
                    .locale(L10n.formattingLocale))
                rows.append((session.partial ? L10n.tr("Observed since %@", since) : L10n.tr("Since plugging in"),
                             minutes == 0 ? "< " + L10n.tr("%d min", 1)
                             : BatterySnapshot.formattedDuration(minutes: minutes)))
                rows.append((L10n.tr("Battery gained"), L10n.percentage(session.gained)))
            }
            if snapshot.isCharging || snapshot.isFinishingCharge,
               let next = chargeLevels.filter({ $0 > snapshot.percentage || $0 == 100 }).min() {
                rows.append((L10n.tr("Next charge alert"), L10n.percentage(next)))
            }
            if let adapterWatts {
                rows.append((L10n.tr("Adapter rating"), L10n.tr("%d W", adapterWatts)))
            }
        } else {
            if let minutes = unpluggedMinutes {
                rows.append((L10n.tr("Since unplugging"), minutes == 0 ? "< " + L10n.tr("%d min", 1)
                             : BatterySnapshot.formattedDuration(minutes: minutes)))
            }
            if let batteryUsed {
                rows.append((L10n.tr("Battery used"), L10n.percentage(batteryUsed)))
            }
        }
        rows.append((L10n.tr("Low Power Mode"), lowPower ? L10n.tr("On") : L10n.tr("Off")))
        if !snapshot.isConnectedToPower,
           let next = drainLevels.filter({ $0 > 0 && $0 < snapshot.percentage }).max() {
            rows.append((L10n.tr("Next alert"), L10n.percentage(next)))
        }
        details = rows
    }
}

@MainActor
final class OneTimeLevelPicker: NSView {
    private let slider = NSSlider()
    private let label = NSTextField(labelWithString: "")
    var level: Int { Int(slider.doubleValue.rounded()) }

    init(range: ClosedRange<Int>, preferred: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 264, height: 30))
        slider.frame = NSRect(x: 0, y: 3, width: 194, height: 24)
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.integerValue = min(range.upperBound, max(range.lowerBound, preferred))
        slider.altIncrementValue = 1
        slider.setAccessibilityLabel(L10n.tr("Battery level"))
        slider.target = self
        slider.action = #selector(updateLabel)
        slider.isContinuous = true
        label.frame = NSRect(x: 198, y: 4, width: 66, height: 22)
        label.font = .monospacedDigitSystemFont(ofSize: 16, weight: .medium)
        label.alignment = .right
        addSubview(slider)
        addSubview(label)
        updateLabel()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func updateLabel() {
        label.stringValue = L10n.percentage(level)
        slider.setAccessibilityValueDescription(label.stringValue)
    }
}

@MainActor
final class BatteryMenuView: NSView {
    private struct Row {
        let label: NSTextField
        let value: NSTextField?
        let top: CGFloat
        let height: CGFloat
    }

    private var rows = [Row]()
    private let meter = NSProgressIndicator()
    private let divider = NSBox()
    private var dividerTop: CGFloat?
    private let inset: CGFloat = 15

    init(_ summary: BatteryMenuSummary) {
        super.init(frame: .zero)
        autoresizingMask = [.width]
        var top: CGFloat = 5
        var width: CGFloat = 266
        func field(_ title: String, font: NSFont, secondary: Bool = false) -> NSTextField {
            let label = NSTextField(labelWithString: title)
            label.font = font
            label.textColor = secondary ? .secondaryLabelColor : .labelColor
            label.sizeToFit()
            addSubview(label)
            return label
        }
        func append(_ label: NSTextField, _ detail: NSTextField? = nil, minHeight: CGFloat = 22) {
            let height = max(minHeight, label.frame.height, detail?.frame.height ?? 0)
            rows.append(Row(label: label, value: detail, top: top, height: height))
            width = max(width, ceil(label.frame.width + (detail?.frame.width ?? 0)) + inset * 2 + (detail == nil ? 0 : 18))
            top += height
        }
        append(field(L10n.tr("Battery"), font: .systemFont(ofSize: 15, weight: .semibold)),
               field(summary.percentage, font: .monospacedDigitSystemFont(ofSize: 20, weight: .semibold)),
               minHeight: 28)
        if let level = summary.level {
            meter.style = .bar
            meter.controlSize = .small
            meter.isIndeterminate = false
            meter.minValue = 0
            meter.maxValue = 100
            meter.doubleValue = Double(level)
            meter.setAccessibilityElement(false) // The summary already speaks the exact percentage.
            meter.frame = NSRect(x: inset, y: top + 1, width: width - inset * 2, height: 12)
            addSubview(meter)
            top = meter.frame.maxY + 3
        }
        let status = field(summary.status, font: .systemFont(ofSize: 12), secondary: true)
        let estimate = summary.estimate.map { field($0, font: .systemFont(ofSize: 12, weight: .medium)) }
        // Use two lines for long translations instead of widening the entire menu.
        if let estimate, status.frame.width + estimate.frame.width > 252 {
            append(status, minHeight: 18)
            append(estimate, minHeight: 18)
        } else {
            append(status, estimate, minHeight: 20)
        }
        if !summary.details.isEmpty {
            divider.boxType = .separator
            dividerTop = top + 7
            addSubview(divider)
            top += 14
            for (title, value) in summary.details {
                append(field(title, font: .menuFont(ofSize: 0), secondary: true),
                       field(value, font: .monospacedDigitSystemFont(ofSize: 13, weight: .medium)))
            }
        }
        setFrameSize(NSSize(width: width, height: top + 3))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(rows.map { [$0.label.stringValue, $0.value?.stringValue].compactMap { $0 }.joined(separator: ": ") }.joined(separator: "\n"))
        needsLayout = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        if meter.superview != nil {
            meter.setFrameSize(NSSize(width: bounds.width - inset * 2, height: meter.frame.height))
        }
        for row in rows {
            let y = floor(row.top + (row.height - row.label.frame.height) / 2)
            row.label.setFrameOrigin(NSPoint(x: inset, y: y))
            if let value = row.value {
                let valueY = floor(row.top + (row.height - value.frame.height) / 2)
                value.setFrameOrigin(NSPoint(x: bounds.width - inset - value.frame.width, y: valueY))
            }
        }
        if let dividerTop {
            divider.frame = NSRect(x: inset, y: dividerTop, width: bounds.width - inset * 2, height: 1)
        }
    }
}
