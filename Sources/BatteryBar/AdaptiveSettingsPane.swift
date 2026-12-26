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
    private let guidance = NSTextField(wrappingLabelWithString: "")
    private let editRules = NSButton(title: L10n.tr("Edit rules"), target: nil, action: nil)
    private let restoreCustom = NSButton(title: L10n.tr("Restore custom rules"), target: nil, action: nil)
    private let content = SettingsContentSlot()
    private lazy var examples = makeExamples()
    private lazy var rulesTable = makeRulesTable()
    private var samples: [AdaptiveState: BatterySettingsPreview] = [:]
    private var customRules: [AdaptiveState: AdaptiveConfiguration.Rule]?
    private var editingWhileOff = false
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
        restoreCustom.identifier = .init("adaptive.restoreCustom")
        restoreCustom.controlSize = .small
        restoreCustom.target = self
        restoreCustom.action = #selector(edit)
        guidance.font = .systemFont(ofSize: 11)
        guidance.textColor = .secondaryLabelColor
        let options = SettingsVisuals.card([heading, SettingsVisuals.row("Choose a starting point", control: templates),
                                           restoreCustom, guidance], spacing: 6)

        editRules.identifier = .init("adaptive.editRules")
        editRules.isBordered = false
        editRules.font = .systemFont(ofSize: 13, weight: .medium)
        editRules.imagePosition = .imageLeading
        editRules.contentTintColor = .labelColor
        editRules.target = self
        editRules.action = #selector(toggleEditor)
        let rules = SettingsVisuals.card([editRules, content], spacing: SettingsVisuals.Space.related)
        content.widthAnchor.constraint(equalTo: rules.widthAnchor, constant: -2 * SettingsVisuals.Space.margin).isActive = true
        return SettingsVisuals.page([options, rules], grouped: true)
    }

    private func makeExamples() -> NSView {
        let states: [AdaptiveState] = [.below10, .onBattery, .charging]
        let strip = columns(states.map { state in
            let title = NSTextField(wrappingLabelWithString: state.title)
            title.font = .systemFont(ofSize: 12, weight: .medium)
            title.textColor = .secondaryLabelColor
            title.alignment = .center
            let preview = BatterySettingsPreview(scale: 1.3, rowHeight: 36)
            preview.maximumWidth = 145
            samples[state] = preview
            let sample = NSStackView(views: [preview, title])
            sample.orientation = .vertical
            sample.alignment = .centerX
            sample.spacing = 2
            title.widthAnchor.constraint(equalTo: sample.widthAnchor).isActive = true
            preview.widthAnchor.constraint(equalTo: sample.widthAnchor).isActive = true
            return sample
        })
        strip.identifier = .init("adaptive.examples")
        return strip
    }

    private func makeRulesTable() -> NSView {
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
        let table = NSStackView(views: controls)
        table.orientation = .vertical
        table.alignment = .leading
        table.spacing = 5
        controls.forEach { $0.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true }
        return table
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

    @objc private func toggleEditor() {
        editingWhileOff.toggle()
        refresh(snapshot: snapshot)
    }

    @objc private func edit(_ sender: NSControl) {
        if sender === toggle {
            configuration.enabled = toggle.state == .on
            editingWhileOff = false
        } else if sender === restoreCustom {
            guard let customRules else { return }
            configuration.rules = customRules
            self.customRules = nil
        } else if sender === templates {
            let index = templates.indexOfSelectedItem
            guard AdaptiveConfiguration.Template.allCases.indices.contains(index) else { return }
            // Keep the last custom set while comparing multiple templates. Never
            // restore the switch state along with the appearance and format rules.
            if configuration.template == nil { customRules = configuration.rules }
            configuration.rules = AdaptiveConfiguration.Template.allCases[index].rules
        } else {
            let state = AdaptiveState.allCases[sender.tag]
            guard let row = rows[state] else { return }
            let previous = configuration[state]
            if sender === row.look {
                configuration[state].look = looks[row.look.indexOfSelectedItem]
            } else {
                let index = row.format.indexOfSelectedItem
                configuration[state].format = index == 0 ? nil : state.formats[index - 1]
            }
            if configuration[state] != previous { customRules = nil }
        }
        refresh(snapshot: snapshot)
        onChange(configuration)
    }

    func sync(_ value: AdaptiveConfiguration) {
        if value.enabled != configuration.enabled { editingWhileOff = false }
        if value.rules != configuration.rules { customRules = nil }
        configuration = value
    }

    func refresh(snapshot: BatterySnapshot?) {
        toggle.state = configuration.enabled ? .on : .off
        let expanded = configuration.enabled || editingWhileOff
        editRules.isHidden = configuration.enabled
        editRules.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.forward", accessibilityDescription: nil)
        editRules.setAccessibilityExpanded(expanded)
        restoreCustom.isHidden = customRules == nil
        guidance.stringValue = expanded
            ? L10n.tr("Use these settings as the battery state changes. The first matching row wins.")
            : L10n.tr("Preview how your indicator changes with battery level and power source.")
        content.show(expanded ? rulesTable : examples)
        let choices = AdaptiveConfiguration.Template.allCases
        templates.lastItem?.isHidden = configuration.template != nil
        templates.selectItem(at: configuration.template.flatMap { choices.firstIndex(of: $0) } ?? choices.count)
        let base = AppPreferences.baseIndicator
        let now = Date()
        if !expanded {
            for (state, preview) in samples {
                preview.show(configuration[state].resolve(base), snapshot: state.example, at: now)
            }
            self.snapshot = snapshot
            return
        }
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
