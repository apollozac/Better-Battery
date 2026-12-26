import AppKit

/// A finite sample is started only by one of the two buttons. The card owns
/// its task and its results; neither is part of the persistent journal.
@MainActor
final class PowerActivityCard: NSObject {
    let view: NSView
    private let check = NSButton(title: L10n.tr("Check Power"), target: nil, action: nil)
    private let measure = NSButton(title: L10n.tr("Measure Apps"), target: nil, action: nil)
    private let results = NSStackView()
    private var task: Task<Void, Never>?
    private let readPower: () async -> BatteryDiagnostics.PowerSnapshot
    private let readApps: () async -> BatteryDiagnostics.AppSample?

    init(readPower: @escaping () async -> BatteryDiagnostics.PowerSnapshot = BatteryDiagnostics.measurePower,
         readApps: @escaping () async -> BatteryDiagnostics.AppSample? = BatteryDiagnostics.measureApps) {
        self.readPower = readPower
        self.readApps = readApps
        check.identifier = .init("history.checkPower")
        measure.identifier = .init("history.measureApps")
        for button in [check, measure] {
            button.controlSize = .small
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let title = SettingsVisuals.heading("Power & Activity", symbol: "bolt.horizontal.circle")
        let actions = NSStackView(views: [check])
#if !APP_STORE
        actions.addArrangedSubview(measure)
#endif
        actions.spacing = 8
        let header: NSStackView
        if title.fittingSize.width + actions.fittingSize.width + 16 <= 484 {
            header = NSStackView(views: [title, NSView(), actions])
            header.alignment = .centerY
        } else {
            header = NSStackView(views: [title, actions])
            header.orientation = .vertical
            header.alignment = .leading
        }
        results.orientation = .vertical
        results.alignment = .leading
        results.spacing = 7
        results.isHidden = true
#if APP_STORE
        view = SettingsVisuals.card([header, results], spacing: 8)
#else
        let note = SettingsVisuals.label("Check power draw and sleep blockers on demand. App estimates exclude display and GPU power.",
                                         size: 12, secondary: true)
        view = SettingsVisuals.card([header, note, results], spacing: 8)
#endif
        view.identifier = .init("history.power")
        super.init()
        check.target = self
        check.action = #selector(checkPower)
        measure.target = self
        measure.action = #selector(measureApps)
    }

    deinit { task?.cancel() }

    func reset() {
        task?.cancel()
        task = nil
        show([])
    }

    @objc private func checkPower() {
        guard task == nil else { return }
        show([SettingsVisuals.label("Measuring…", secondary: true)], busy: true)
        task = Task { [weak self, readPower] in
            guard !Task.isCancelled else { return }
            let sample = await readPower()
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            self.present(sample)
        }
    }

    @objc private func measureApps() {
        guard task == nil else { return }
        show([SettingsVisuals.label("Measuring…", secondary: true)], busy: true)
        task = Task { [weak self, readApps] in
            guard !Task.isCancelled else { return }
            let sample = await readApps()
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            self.present(sample)
        }
    }

    private func show(_ rows: [NSView], busy: Bool = false) {
        check.isEnabled = !busy
        measure.isEnabled = !busy
        for row in results.arrangedSubviews {
            results.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        for row in rows {
            results.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
        }
        results.isHidden = rows.isEmpty
    }

    private func watts(_ value: Double?) -> NSTextField {
        let text = value.map {
            L10n.tr("%@ W", $0.formatted(.number.precision(.fractionLength(1)).locale(L10n.formattingLocale)))
        } ?? L10n.tr("Unavailable")
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        return label
    }

    private func timestamp(_ date: Date) -> NSTextField {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(L10n.formattingLocale))
        let label = NSTextField(labelWithString: L10n.tr("Last checked: %@", time))
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    func present(_ sample: BatteryDiagnostics.PowerSnapshot) {
        var rows: [NSView] = [SettingsVisuals.row("Power draw", control: watts(sample.watts))]
#if !APP_STORE
        for system in [true, false] {
            let names = sample.sleepBlockers.filter { $0.preventsSystemSleep == system }.map(\.name)
            let text = names.isEmpty
                ? L10n.tr(sample.sleepBlockersAvailable ? "None" : "Unavailable")
                : names.joined(separator: ", ")
            let key = system ? "Preventing system sleep" : "Preventing display sleep"
            let value = NSTextField(wrappingLabelWithString: text)
            value.font = .systemFont(ofSize: 13, weight: .medium)
            value.alignment = .right
            let row = SettingsVisuals.row(key, control: value)
            value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            value.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.49).isActive = true
            rows.append(row)
        }
#endif
        rows.append(timestamp(sample.sampledAt))
        show(rows)
    }

    func present(_ sample: BatteryDiagnostics.AppSample?) {
        guard let sample else {
            show([SettingsVisuals.label("Unavailable", secondary: true)])
            return
        }
        var rows: [NSView] = [SettingsVisuals.label("Estimated CPU power by app", size: 12, weight: .medium)]
        for app in sample.apps {
            // App names are display data, never localization keys.
            let title = NSTextField(labelWithString: app.name)
            title.lineBreakMode = .byTruncatingTail
            title.toolTip = app.name
            let value = watts(app.watts)
            value.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = NSStackView(views: [title, NSView(), value])
            row.alignment = .centerY
            rows.append(row)
        }
        if sample.apps.isEmpty {
            rows.append(SettingsVisuals.label("No significant CPU use detected.", secondary: true))
        }
        rows.append(timestamp(sample.sampledAt))
        show(rows)
    }
}
