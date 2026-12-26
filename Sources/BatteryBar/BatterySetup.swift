import AppKit
import UserNotifications

enum BatterySetupLaunch {
    static let marker = "SetupPresented.v1"

    /// Evaluate before the login-item default is registered on first launch.
    static func shouldPresent(defaults: UserDefaults, login: Bool, replay: Bool) -> Bool {
        if replay { return true }
        guard !login else { return false }
        let existing = [marker, "AppliedOpenAtLoginDefault", "BatteryDesign", "ShowPercentageOnly",
                        "SavedConfigurations.v1", "AdaptiveConfiguration.v1", "IndicatorFormat",
                        "DischargingNotificationThresholds", "ChargingNotificationThresholds",
                        "BatteryHealthState.v1", "BatteryUsageJournal.v1"]
        return !existing.contains { defaults.object(forKey: $0) != nil }
    }
}

/// Changes stay in the welcome window until Finish. Only merge the levels
/// touched here; custom levels and edits in a separate Settings window survive.
struct BatterySetupDraft {
    var preset: BatteryAppearancePreset?
    private let initial: [BatteryNotificationDirection: Set<Int>]
    private var levels: [BatteryNotificationDirection: Set<Int>]

    init(defaults: UserDefaults = .standard) {
        initial = [.charging: AppPreferences.notificationLevels(.charging, defaults: defaults),
                   .discharging: AppPreferences.notificationLevels(.discharging, defaults: defaults)]
        levels = initial
    }

    var hasAlerts: Bool { levels.values.contains { !$0.isEmpty } }

    func shouldRequestPermission(_ permission: UNAuthorizationStatus?) -> Bool {
        // Finish can beat the asynchronous status lookup on first launch.
        hasAlerts && (permission == nil || permission == .notDetermined)
    }

    func selected(_ level: Int, direction: BatteryNotificationDirection) -> Bool {
        levels[direction]?.contains(level) == true
    }

    mutating func setAlert(_ level: Int, direction: BatteryNotificationDirection, enabled: Bool) {
        if enabled { levels[direction]?.insert(level) }
        else { levels[direction]?.remove(level) }
    }

    func saveAlerts(in defaults: UserDefaults = .standard) {
        for (direction, selection) in levels {
            guard let before = initial[direction], selection != before else { continue }
            var current = AppPreferences.notificationLevels(direction, defaults: defaults)
            current.subtract(before.subtracting(selection))
            current.formUnion(selection.subtracting(before))
            AppPreferences.setNotificationLevels(current, for: direction, defaults: defaults)
        }
    }

    func configuration(base: IndicatorConfiguration, adaptive: AdaptiveConfiguration,
                       snapshot: BatterySnapshot?, lowPower: Bool) -> IndicatorConfiguration {
        guard let preset else { return adaptive.resolve(base, snapshot: snapshot, lowPower: lowPower) }
        return IndicatorConfiguration(appearance: preset.resolved(for: base.appearance), format: base.format)
    }
}

private final class WelcomeSurface: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// Keep the entire choice, including its sample, a single native radio button.
private final class StarterChoice: NSButton {
    private let sample = BatterySettingsPreview(
        snapshot: BatterySnapshot(percentage: 20, isCharging: false, isConnectedToPower: false, minutesRemaining: nil),
        scale: 0.95, rowHeight: 28
    )
    private var lastContrast: Bool?

    func installSample(index: Int) {
        sample.identifier = .init("setup.sample.\(index)")
        sample.maximumWidth = 72
        sample.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sample)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            sample.widthAnchor.constraint(equalToConstant: 72),
            sample.trailingAnchor.constraint(equalTo: trailingAnchor),
            sample.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func refresh(_ recipe: BatteryPreviewAppearance, selected: Bool) {
        state = selected ? .on : .off
        font = .systemFont(ofSize: 12, weight: selected ? .semibold : .regular)
        let contrast = recipe.contrastMode.isEnabled
        guard sample.appearanceOverride != recipe || contrast != lastContrast else { return }
        lastContrast = contrast
        sample.appearanceOverride = recipe
        sample.refresh()
        sample.setAccessibilityElement(false)
        sample.toolTip = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func accessibilityChildren() -> [Any]? { [] }
}

@MainActor
final class BatterySetupController: NSWindowController, NSWindowDelegate {
    static let contentSize = NSSize(width: 480, height: 398)
    private let width = contentSize.width - 56
    private var draft: BatterySetupDraft
    private var snapshot: BatterySnapshot?
    private var date: Date
    private var page = 0
    private let content = SettingsContentSlot()
    private let heading = NSTextField(wrappingLabelWithString: "")
    private let step = NSTextField(labelWithString: "")
    private let progress = (0..<3).map { _ in NSBox() }
    private let preview = BatterySettingsPreview(scale: 1.8, rowHeight: 44)
    private let live = NSTextField(labelWithString: "")
    private var options: [(BatteryAppearancePreset, StarterChoice)] = []
    private let keep = NSButton(title: L10n.tr("Keep current settings"), target: nil, action: nil)
    private let hint = SettingsVisuals.label("You can change these anytime in Settings.", size: 12, secondary: true)
    private let forward = NSButton(title: "", target: nil, action: nil)
    private let back = NSButton(title: L10n.tr("Back"), target: nil, action: nil)
    private let skip = NSButton(title: L10n.tr("Skip setup"), target: nil, action: nil)
    private let status = NSTextField(wrappingLabelWithString: "")
    private let openNotifications = NSButton(title: L10n.tr("Open Notification Settings"), target: nil, action: nil)
    private var permission: UNAuthorizationStatus?
    var onFinish: ((BatterySetupDraft, Bool) -> Void)?
    var onClose: (() -> Void)?
    var onActivate: (() -> Void)?

    init(snapshot: BatterySnapshot?, date: Date = Date(), draft: BatterySetupDraft = .init()) {
        self.draft = draft
        self.snapshot = snapshot
        self.date = date
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.contentSize),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L10n.tr("Welcome to Better Battery")
        window.contentView = WelcomeSurface(frame: NSRect(origin: .zero, size: Self.contentSize))
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace]
        super.init(window: window)
        window.delegate = self
        assemble(in: window)
        window.center()
        displayPage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func windowWillClose(_ notification: Notification) { onClose?() }
    func windowDidBecomeKey(_ notification: Notification) { onActivate?() }

    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func update(_ snapshot: BatterySnapshot?, at date: Date) {
        self.snapshot = snapshot
        self.date = date
        updatePreview()
    }

    func updatePermission(_ permission: UNAuthorizationStatus) {
        self.permission = permission
        if page == 2 { updateAlertMessage() }
    }

    private func assemble(in window: NSWindow) {
        guard let root = window.contentView else { return }
        let mark = NSImageView(image: NSApp.applicationIconImage)
        mark.imageScaling = .scaleProportionallyUpOrDown
        mark.widthAnchor.constraint(equalToConstant: 44).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 44).isActive = true
        mark.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: "Better Battery")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        step.font = .systemFont(ofSize: 12, weight: .medium)
        step.textColor = .secondaryLabelColor
        for segment in progress {
            segment.boxType = .custom
            segment.cornerRadius = 2
            segment.borderWidth = 0
            segment.widthAnchor.constraint(equalToConstant: 22).isActive = true
            segment.heightAnchor.constraint(equalToConstant: 4).isActive = true
            segment.setAccessibilityElement(false)
        }
        let meter = NSStackView(views: progress)
        meter.spacing = 4
        let header = NSStackView(views: [mark, title, NSView(), step, meter])
        header.alignment = .centerY
        heading.font = .systemFont(ofSize: 22, weight: .bold)
        heading.alignment = .center
        preview.maximumWidth = width - 50
        preview.identifier = .init("setup.preview")
        live.textColor = .secondaryLabelColor
        live.font = .systemFont(ofSize: 11, weight: .medium)
        live.alignment = .center

        for (button, action, name) in [(skip, #selector(cancelSetup), "skip"), (back, #selector(previousPage), "back"),
                                       (forward, #selector(advance), "continue")] {
            button.identifier = .init("setup." + name)
            button.target = self
            button.action = action
        }
        skip.keyEquivalent = "\u{1b}"
        forward.keyEquivalent = "\r"
        window.defaultButtonCell = forward.cell as? NSButtonCell
        let buttons = NSStackView(views: [skip, NSView(), back, forward])
        buttons.alignment = .centerY
        let line = NSBox()
        line.boxType = .separator
        for view in [header, heading, content, line, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
            view.centerXAnchor.constraint(equalTo: root.centerXAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            heading.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 13),
            content.topAnchor.constraint(greaterThanOrEqualTo: heading.bottomAnchor, constant: 10),
            content.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: 15),
            line.topAnchor.constraint(greaterThanOrEqualTo: content.bottomAnchor, constant: 10),
            line.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20)
        ])
    }

    private func displayPage() {
        step.stringValue = L10n.tr("Step %d of %d", page + 1, progress.count)
        for (index, segment) in progress.enumerated() {
            segment.fillColor = index <= page ? .controlAccentColor : .quaternaryLabelColor
        }
        heading.stringValue = switch page {
        case 0: L10n.tr("Choose your indicator")
        case 1: L10n.tr("Hide Apple’s Battery (optional)")
        default: L10n.tr("Choose your alerts")
        }
        forward.title = L10n.tr(page == 2 ? "Finish" : "Continue")
        skip.title = L10n.tr("Skip setup")
        if skip.intrinsicContentSize.width + back.intrinsicContentSize.width + forward.intrinsicContentSize.width + 32 > width {
            skip.title = L10n.tr("Skip")
        }
        back.isHidden = page == 0
        content.show(nil)
        switch page {
        case 0: content.show(indicators())
        case 1: content.show(hideSystemBattery())
        default: content.show(alertChoices())
        }
        window?.recalculateKeyViewLoop()
        window?.contentView?.layoutSubtreeIfNeeded()
        if window?.isVisible == true {
            NSAccessibility.post(element: heading, notification: .titleChanged)
        }
    }

    private func column(_ views: [NSView], gap: CGFloat = 12) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = gap
        for view in views where view is NSTextField || view is NSStackView || view is BatterySettingsPreview {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func indicators() -> NSView {
        options.removeAll()
        let choices: [BatteryAppearancePreset] = [.standard, .classic, .color, .numberOnly]
        for (index, preset) in choices.enumerated() {
            let button = StarterChoice(frame: .zero)
            button.setButtonType(.radio)
            button.title = preset.title
            button.target = self
            button.action = #selector(choose(_:))
            button.tag = index
            button.identifier = .init("setup.choice.\(index)")
            button.alignment = .left
            button.installSample(index: index)
            options.append((preset, button))
        }
        let pairs = [0, 2].map { start in
            let row = NSStackView(views: [options[start].1, options[start+1].1])
            row.distribution = .fillEqually
            row.spacing = 12
            return row
        }
        keep.target = self
        keep.action = #selector(restoreSelection)
        keep.identifier = .init("setup.keep")
        keep.isBordered = false
        keep.contentTintColor = .linkColor
        keep.controlSize = .small
        hint.alignment = .center
        updatePreview()
        let panel = SettingsVisuals.card(pairs, spacing: 6, verticalInset: 9)
        let stack = column([preview, live, panel, hint, keep], gap: 10)
        stack.setCustomSpacing(0, after: preview)
        stack.setCustomSpacing(2, after: hint)
        panel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func updatePreview() {
        guard page == 0 else { return }
        let base = AppPreferences.baseIndicator
        let adaptive = AdaptiveConfiguration.load()
        let configuration = draft.configuration(base: base, adaptive: adaptive, snapshot: snapshot,
                                                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        preview.show(configuration, snapshot: snapshot, at: date)
        live.stringValue = snapshot.map { L10n.tr("Live • %@", $0.stateDescription) }
            ?? L10n.tr("Battery information unavailable")
        for (preset, button) in options {
            let recipe = preset.resolved(for: base.appearance)
            let selected = draft.preset.map { $0 == preset } ?? (!adaptive.enabled && recipe == base.appearance)
            button.refresh(recipe, selected: selected)
        }
        keep.isHidden = draft.preset == nil
        let willDisableAdaptive = adaptive.enabled && draft.preset != nil
        hint.isHidden = !keep.isHidden && !willDisableAdaptive
        hint.stringValue = willDisableAdaptive
            ? L10n.tr("This choice turns off Adaptive.")
            : L10n.tr("You can change these anytime in Settings.")
    }

    @objc private func choose(_ sender: NSButton) {
        draft.preset = options[sender.tag].0
        updatePreview()
    }

    @objc private func restoreSelection() {
        draft.preset = nil
        updatePreview()
    }

    private func hideSystemBattery() -> NSView {
        let symbols = ["command", "plus", "battery.75", "arrow.down.right", "xmark.circle"]
        let art = NSStackView(views: symbols.enumerated().map { index, name in
            let symbol = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage())
            symbol.symbolConfiguration = .init(pointSize: [22, 12, 27, 15, 21][index], weight: .medium)
            symbol.widthAnchor.constraint(equalToConstant: symbol.intrinsicContentSize.width).isActive = true
            symbol.contentTintColor = index == 0 || index == 2 ? .labelColor : .secondaryLabelColor
            symbol.setAccessibilityElement(false)
            return symbol
        })
        art.spacing = 14
        art.alignment = .centerY
        art.heightAnchor.constraint(equalToConstant: 44).isActive = true
        art.widthAnchor.constraint(equalToConstant: art.fittingSize.width).isActive = true
        let illustration = NSView()
        art.translatesAutoresizingMaskIntoConstraints = false
        illustration.addSubview(art)
        NSLayoutConstraint.activate([
            illustration.widthAnchor.constraint(equalTo: art.widthAnchor),
            illustration.heightAnchor.constraint(equalToConstant: 44),
            art.centerXAnchor.constraint(equalTo: illustration.centerXAnchor),
            art.centerYAnchor.constraint(equalTo: illustration.centerYAnchor)
        ])
        let text = NSTextField(wrappingLabelWithString: SettingsWindowController.systemBatteryGuidance)
        text.alignment = .center
        text.font = .systemFont(ofSize: 14)
        let open = NSButton(title: L10n.tr("Open Menu Bar Settings"), target: self, action: #selector(openMenuBar))
        open.identifier = .init("setup.menuBar")
        return column([illustration, text, open], gap: 18)
    }

    @objc private func openMenuBar() {
        NSWorkspace.shared.open(SettingsWindowController.menuBarSettingsURL)
    }

    private func alertChoices() -> NSView {
        let rows = [20, 80, 100].map { level -> NSStackView in
            let direction: BatteryNotificationDirection = level == 20 ? .discharging : .charging
            let label = level == 20 ? "Low Battery" : level == 80 ? "Charge Target" : "Full Charge"
            let button = NSButton(checkboxWithTitle: L10n.tr(label), target: self, action: #selector(toggleAlert(_:)))
            button.state = draft.selected(level, direction: direction) ? .on : .off
            button.tag = level
            button.setAccessibilityLabel(L10n.tr(label) + ", " + L10n.percentage(level))
            button.identifier = .init("setup.alert.\(level)")
            let levelLabel = NSTextField(labelWithString: L10n.percentage(level))
            levelLabel.alignment = .right
            levelLabel.widthAnchor.constraint(equalToConstant: 56).isActive = true
            levelLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            let image = NSImageView(image: BatteryIconRenderer.image(percentage: level,
                isConnectedToPower: level != 20, chargingIconStyle: .percentageFill, batteryDesign: .modern,
                colorStyle: .batteryStatus, isCharging: level == 80, isFullyCharged: level == 100))
            image.setAccessibilityElement(false)
            let row = NSStackView(views: [button, NSView(), image, levelLabel])
            row.alignment = .centerY
            return row
        }
        let panel = SettingsVisuals.card(rows, spacing: 15, verticalInset: 16)
        status.alignment = .center
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        openNotifications.target = self
        openNotifications.action = #selector(openNotificationSettings)
        openNotifications.controlSize = .small
        let stack = column([panel, status, openNotifications])
        panel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        updateAlertMessage()
        return stack
    }

    @objc private func openNotificationSettings() {
        NSWorkspace.shared.open(SettingsWindowController.notificationSettingsURL)
    }

    @objc private func toggleAlert(_ sender: NSButton) {
        draft.setAlert(sender.tag, direction: sender.tag == 20 ? .discharging : .charging, enabled: sender.state == .on)
        updateAlertMessage()
    }

    private func updateAlertMessage() {
        openNotifications.isHidden = permission != .denied || !draft.hasAlerts
        if !openNotifications.isHidden {
            status.stringValue = L10n.tr("Notifications are disabled in System Settings.")
        } else if draft.shouldRequestPermission(permission) {
            status.stringValue = L10n.tr("Apply your choices and allow notifications when macOS asks.")
        } else {
            status.stringValue = L10n.tr("You can change these anytime in Settings.")
        }
    }

    @objc private func cancelSetup() { close() }
    @objc private func previousPage() {
        guard page > 0 else { return }
        page -= 1
        displayPage()
    }

    @objc private func advance() {
        guard page == 2 else {
            page += 1
            displayPage()
            return
        }
        onFinish?(draft, draft.shouldRequestPermission(permission))
        close()
    }
}
