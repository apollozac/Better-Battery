import AppKit
import IOKit.ps

struct UnplugTracker {
    private var connected: Bool?
    private var unpluggedAt: Date?

    mutating func observe(_ snapshot: BatterySnapshot?, now: Date = Date()) {
        guard let snapshot else { return }
        if snapshot.isConnectedToPower { unpluggedAt = nil }
        else if connected == true { unpluggedAt = now }
        connected = snapshot.isConnectedToPower
    }

    func minutes(at now: Date = Date()) -> Int? {
        guard let unpluggedAt, now >= unpluggedAt else { return nil }
        return Int(now.timeIntervalSince(unpluggedAt) / 60)
    }
}

struct BatteryMenuSummary {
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
         unpluggedMinutes: Int?, lowPower: Bool) {
        guard let snapshot else {
            percentage = "—"
            status = L10n.tr("Battery information unavailable")
            estimate = nil
            details = []
            return
        }
        percentage = L10n.percentage(snapshot.percentage)
        status = snapshot.stateDescription
        estimate = snapshot.timeDescription == status ? nil : snapshot.timeDescription
        var rows: [(String, String)] = []
        if snapshot.isConnectedToPower {
            if snapshot.isCharging || snapshot.isFinishingCharge,
               let next = chargeLevels.filter({ $0 > snapshot.percentage || $0 == 100 }).min() {
                rows.append((L10n.tr("Next charge alert"), L10n.percentage(next)))
            }
            if let adapterWatts {
                rows.append((L10n.tr("Adapter rating"), L10n.tr("%d W", adapterWatts)))
            }
        } else if let minutes = unpluggedMinutes {
            rows.append((L10n.tr("Since unplugging"), minutes == 0 ? "< " + L10n.tr("%d min", 1)
                         : BatterySnapshot.formattedDuration(minutes: minutes)))
        }
        rows.append((L10n.tr("Low Power Mode"), lowPower ? L10n.tr("On") : L10n.tr("Off")))
        details = rows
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
    private let divider = NSBox()
    private var dividerTop: CGFloat?
    private let inset: CGFloat = 15

    init(_ summary: BatteryMenuSummary) {
        super.init(frame: .zero)
        autoresizingMask = [.width]
        var top: CGFloat = 6
        var width: CGFloat = 250
        func append(_ title: String, _ value: String? = nil, heading: Bool = false, secondary: Bool = false) {
            let label = NSTextField(labelWithString: title)
            label.font = heading ? .systemFont(ofSize: 14, weight: .semibold) : .menuFont(ofSize: 0)
            label.textColor = secondary ? .secondaryLabelColor : .labelColor
            label.sizeToFit()
            addSubview(label)
            let detail = value.map { NSTextField(labelWithString: $0) }
            if let detail {
                detail.font = label.font
                detail.alignment = .right
                detail.textColor = heading ? .labelColor : .secondaryLabelColor
                detail.sizeToFit()
                addSubview(detail)
            }
            let height = max(secondary ? 19 : 24, label.frame.height)
            rows.append(Row(label: label, value: detail, top: top, height: height))
            width = max(width, ceil(label.frame.width + (detail?.frame.width ?? 0)) + inset * 2 + (detail == nil ? 0 : 28))
            top += height
        }
        append(L10n.tr("Battery"), summary.percentage, heading: true)
        append(summary.status, secondary: true)
        if let estimate = summary.estimate { append(estimate, secondary: true) }
        if !summary.details.isEmpty {
            divider.boxType = .separator
            dividerTop = top + 9
            addSubview(divider)
            top += 16
            for (title, value) in summary.details { append(title, value) }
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
        for row in rows {
            let y = floor(row.top + (row.height - row.label.frame.height) / 2)
            row.label.setFrameOrigin(NSPoint(x: inset, y: y))
            if let value = row.value {
                value.setFrameOrigin(NSPoint(x: bounds.width - inset - value.frame.width, y: y))
            }
        }
        if let dividerTop {
            divider.frame = NSRect(x: inset, y: dividerTop, width: bounds.width - inset * 2, height: 1)
        }
    }
}
