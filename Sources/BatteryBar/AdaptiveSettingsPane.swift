import AppKit

/// Keep the closed control sized to its selection. The open menu still
/// accommodates longer options and arbitrary names from saved presets.
final class IndicatorPopUpButton: NSPopUpButton {
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if let font {
            size.width = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 38
        }
        return size
    }
}

@MainActor
final class AdaptiveSettingsPane: NSObject {
    private let toggle = NSSwitch()
    private let templates = NSPopUpButton()
    private let looks: [AdaptiveConfiguration.Look]
    private var configuration: AdaptiveConfiguration
    private let onChange: (AdaptiveConfiguration) -> Void
    private var snapshot: BatterySnapshot?
    private var rows: [AdaptiveState: Row] = [:]
    private struct Row {
        let title: NSTextField
        let preview: BatterySettingsPreview
        let look: NSPopUpButton
        let format: NSPopUpButton
    }

    private(set) lazy var view = makeView()

    init(configuration: AdaptiveConfiguration, saved: [SavedConfiguration],
         onChange: @escaping (AdaptiveConfiguration) -> Void) {
        self.configuration = configuration
        self.onChange = onChange
        looks = [.general] + BatteryAppearancePreset.allCases.map { .preset($0) }
            + [.iconOnly, .emphasis, .amber] + saved.map { .preset(.saved($0)) }
        super.init()
    }

    private func makeView() -> NSView {
        toggle.identifier = .init("adaptive.enabled")
        toggle.target = self
        toggle.action = #selector(edit)
        toggle.setAccessibilityLabel(L10n.tr("Adaptive configurations"))
        let heading = NSStackView(views: [
            SettingsVisuals.label("Adaptive configurations", size: 15, weight: .semibold), NSView(), toggle
        ])
        heading.alignment = .centerY
        templates.identifier = .init("adaptive.template")
        templates.addItems(withTitles: AdaptiveConfiguration.Template.allCases.map(\.title) + [L10n.tr("Custom")])
        templates.lastItem?.isHidden = true
        templates.menu?.autoenablesItems = false
        templates.target = self
        templates.action = #selector(edit)
        let guidance = SettingsVisuals.label(
            "Use these settings as the battery state changes. The first matching row wins.",
            size: 11, secondary: true)
        let options = SettingsVisuals.card([heading, SettingsVisuals.row("Choose a starting point", control: templates),
                                           guidance], spacing: 6)

        let headings = ["Power state", "Appearance", "Format"].map {
            SettingsVisuals.label($0, size: 11, weight: .medium, secondary: true)
        }
        var controls: [NSView] = [columns(headings)]
        for (index, state) in AdaptiveState.allCases.enumerated() {
            let title = NSTextField(wrappingLabelWithString: state.title)
            title.font = .systemFont(ofSize: 12, weight: .medium)
            let preview = BatterySettingsPreview(scale: 1, rowHeight: 19)
            preview.maximumWidth = 145
            let sample = NSStackView(views: [title, preview])
            sample.orientation = .vertical
            sample.alignment = .leading
            sample.spacing = 1
            preview.widthAnchor.constraint(greaterThanOrEqualToConstant: 14).isActive = true
            title.widthAnchor.constraint(lessThanOrEqualTo: sample.widthAnchor).isActive = true
            let look = popup(looks.map(\.title), key: "Appearance", state: state, index: index)
            let format = popup([L10n.tr("Use General")] + state.formats.map(\.title),
                               key: "Format", state: state, index: index)
            rows[state] = Row(title: title, preview: preview, look: look, format: format)
            let separator = NSBox()
            separator.boxType = .separator
            controls.append(separator)
            controls.append(columns([sample, look, format]))
        }
        let table = SettingsVisuals.card(controls, spacing: 5)
        return SettingsVisuals.page([options, table], grouped: true)
    }

    private func columns(_ cells: [NSView]) -> NSStackView {
        let row = NSStackView(views: cells)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fillEqually
        row.spacing = 10
        return row
    }

    private func popup(_ titles: [String], key: String, state: AdaptiveState, index: Int) -> NSPopUpButton {
        let button = IndicatorPopUpButton()
        button.identifier = .init("adaptive.\(state.rawValue).\(key)")
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12)
        button.setAccessibilityLabel(state.title + " · " + L10n.tr(key))
        button.cell?.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for title in titles {
            // A saved preset can have the same translated name as a built-in.
            button.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
        button.tag = index
        button.target = self
        button.action = #selector(edit)
        return button
    }

    @objc private func edit(_ sender: NSControl) {
        if sender === toggle {
            configuration.enabled = toggle.state == .on
        } else if sender === templates {
            let index = templates.indexOfSelectedItem
            guard AdaptiveConfiguration.Template.allCases.indices.contains(index) else { return }
            configuration.rules = AdaptiveConfiguration.Template.allCases[index].rules
        } else {
            let state = AdaptiveState.allCases[sender.tag]
            guard let row = rows[state] else { return }
            if sender === row.look {
                configuration[state].look = looks[row.look.indexOfSelectedItem]
            } else {
                let index = row.format.indexOfSelectedItem
                configuration[state].format = index == 0 ? nil : state.formats[index - 1]
            }
        }
        refresh(snapshot: snapshot)
        onChange(configuration)
    }

    func sync(_ value: AdaptiveConfiguration) {
        configuration = value
    }

    func refresh(snapshot: BatterySnapshot?) {
        toggle.state = configuration.enabled ? .on : .off
        let choices = AdaptiveConfiguration.Template.allCases
        templates.lastItem?.isHidden = configuration.template != nil
        templates.selectItem(at: configuration.template.flatMap { choices.firstIndex(of: $0) } ?? choices.count)
        let base = AppPreferences.baseIndicator
        let now = Date()
        for (state, row) in rows {
            let rule = configuration[state]
            row.look.selectItem(at: looks.firstIndex(of: rule.look) ?? 0)
            row.look.invalidateIntrinsicContentSize()
            row.look.toolTip = rule.look.title
            let index = rule.format.flatMap { state.formats.firstIndex(of: $0) }
            row.format.selectItem(at: index.map { $0 + 1 } ?? 0)
            row.format.invalidateIntrinsicContentSize()
            row.format.isEnabled = rule.look != .iconOnly
            row.format.toolTip = (rule.format ?? base.format).title + "\n" +
                L10n.tr("When no estimate is available, the percentage is shown instead.")
            row.preview.show(rule.resolve(base), snapshot: state.example, at: now)
        }
        highlight(snapshot)
    }

    func highlight(_ snapshot: BatterySnapshot?) {
        self.snapshot = snapshot
        let active = configuration.enabled ? snapshot.map {
            AdaptiveState.current($0, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        } : nil
        for (state, row) in rows {
            row.title.stringValue = state == active ? L10n.tr("Active: %@", state.title) : state.title
            row.title.textColor = state == active ? .controlAccentColor : .labelColor
        }
    }
}
