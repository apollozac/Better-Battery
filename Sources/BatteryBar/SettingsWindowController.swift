import AppKit

@MainActor
final class CustomBatteryAlertRow: NSStackView, NSTextFieldDelegate {
    let checkbox = NSButton(checkboxWithTitle: L10n.tr("Custom"), target: nil, action: nil)
    let field = NSTextField(string: "")
    private let stepper = NSStepper()
    var onChange: (() -> Void)?
    var level: Int { field.integerValue }
    var isEnabled: Bool { checkbox.state == .on }

    init(level: Int, enabled: Bool, direction: String) {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 6
        checkbox.font = .systemFont(ofSize: 14)
        checkbox.state = enabled ? .on : .off
        checkbox.target = self
        checkbox.action = #selector(toggle)
        field.integerValue = level
        field.font = .systemFont(ofSize: 14)
        field.alignment = .right
        field.delegate = self
        field.target = self
        field.action = #selector(commit)
        field.setAccessibilityLabel(L10n.tr(direction == "charging" ? "Custom charging percentage" : "Custom draining percentage"))
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        formatter.minimum = 1
        formatter.maximum = 100
        field.formatter = formatter
        stepper.minValue = 1
        stepper.maxValue = 100
        stepper.integerValue = level
        stepper.target = self
        stepper.action = #selector(step)
        stepper.setAccessibilityLabel(L10n.tr(direction == "charging" ? "Custom charging percentage" : "Custom draining percentage"))
        let percent = NSTextField(labelWithString: "%")
        percent.font = .systemFont(ofSize: 14)
        let controls = L10n.percentSymbolPrecedesNumber
            ? [checkbox, percent, field, stepper] : [checkbox, field, stepper, percent]
        controls.forEach { addArrangedSubview($0) }
        field.isEnabled = enabled
        stepper.isEnabled = enabled
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggle() {
        field.isEnabled = isEnabled
        stepper.isEnabled = isEnabled
        onChange?()
    }

    @objc private func commit() {
        field.integerValue = min(max(field.integerValue, 1), 100)
        stepper.integerValue = field.integerValue
        onChange?()
    }

    @objc private func step() {
        field.integerValue = stepper.integerValue
        onChange?()
    }

    func controlTextDidEndEditing(_ notification: Notification) { commit() }
}

private final class FlippedSettingsView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class BatteryHealthCache {
    var snapshot: BatteryHealthSnapshot?
    var lastRefresh: Date?
    private(set) var journal: BatteryHealthJournal
    private(set) var refreshTask: Task<BatteryHealthSnapshot?, Never>?
    private(set) var lastAttempt: Date?
    private(set) var lastAttemptFailed = false

    static let persistenceKey = "BatteryHealthState.v1"
    static let cacheLifetime: TimeInterval = 60 * 60
    static let failureRetryInterval: TimeInterval = 60
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date
    private let reader: @Sendable () -> BatteryHealthSnapshot?
    private var lastPersistedData: Data?

    init(defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent,
         now: @escaping () -> Date = Date.init,
         reader: @escaping @Sendable () -> BatteryHealthSnapshot? = { BatteryHealthReader().currentSnapshot() }) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        self.reader = reader
        journal = BatteryHealthJournal()
        guard let data = defaults.data(forKey: Self.persistenceKey), data.count <= 1_000_000,
              let stored = try? JSONDecoder().decode(StoredState.self, from: data), stored.version == 1 else { return }
        lastPersistedData = data
        journal = BatteryHealthJournal(entries: stored.entries, calendar: calendar,
                                       hasPendingCycleReset: stored.hasPendingCycleReset)
        if stored.lastRefresh.timeIntervalSinceReferenceDate.isFinite,
           let value = BatteryHealthJournal.validated(stored.snapshot.value) {
            snapshot = value
            lastRefresh = stored.lastRefresh
        }
    }

    func needsRefresh(at date: Date) -> Bool {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return false }
        if snapshot != nil, let lastRefresh {
            let age = date.timeIntervalSince(lastRefresh)
            if age >= 0, age < Self.cacheLifetime, calendar.isDate(date, inSameDayAs: lastRefresh) { return false }
        }
        if lastAttemptFailed, let lastAttempt {
            let age = date.timeIntervalSince(lastAttempt)
            if age >= 0, age < Self.failureRetryInterval { return false }
        }
        return true
    }

    func refreshIfNeeded() async -> BatteryHealthSnapshot? {
        if let refreshTask { return await refreshTask.value }
        guard needsRefresh(at: now()) else { return snapshot }
        lastAttempt = now()
        let read = reader
        // The cache owns both the shared read and its single completion. Each
        // window can await it without repeating journal/persistence updates.
        let task = Task { @MainActor [self] in
            let value = await Task.detached(priority: .utility, operation: read).value
            if let value {
                lastAttemptFailed = !recordSuccessfulSnapshot(value, at: now())
            } else {
                lastAttemptFailed = true
            }
            refreshTask = nil
            return snapshot
        }
        refreshTask = task
        return await task.value
    }

    @discardableResult
    func recordSuccessfulSnapshot(_ value: BatteryHealthSnapshot, at date: Date) -> Bool {
        guard date.timeIntervalSinceReferenceDate.isFinite,
              let value = BatteryHealthJournal.validated(value) else { return false }
        snapshot = value
        lastRefresh = date
        lastAttemptFailed = false
        journal.record(value, at: date, calendar: calendar)
        persistSuccessfulState()
        return true
    }

    private func persistSuccessfulState() {
        guard let snapshot, let lastRefresh else { return }
        let state = StoredState(version: 1, snapshot: StoredSnapshot(snapshot), lastRefresh: lastRefresh,
                                entries: journal.entries, hasPendingCycleReset: journal.hasPendingCycleReset)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(state), data != lastPersistedData else { return }
        defaults.set(data, forKey: Self.persistenceKey)
        lastPersistedData = data
    }

    private struct StoredSnapshot: Codable {
        let condition: String?
        let maximumCapacity: Int?
        let cycleCount: Int?
        init(_ snapshot: BatteryHealthSnapshot) {
            condition = snapshot.condition
            maximumCapacity = snapshot.maximumCapacity
            cycleCount = snapshot.cycleCount
        }
        var value: BatteryHealthSnapshot {
            BatteryHealthSnapshot(condition: condition, maximumCapacity: maximumCapacity, cycleCount: cycleCount)
        }
    }

    private struct StoredState: Codable {
        let version: Int
        let snapshot: StoredSnapshot
        let lastRefresh: Date
        let entries: [BatteryHealthJournal.Entry]
        let hasPendingCycleReset: Bool
    }
}

enum BetterBatterySettingsPane: String, CaseIterable {
    case general
    case notifications
    case batteryHealth

    var title: String {
        switch self {
        case .general:
            L10n.tr("General")
        case .notifications:
            L10n.tr("Notifications")
        case .batteryHealth:
            L10n.tr("Battery Health")
        }
    }

    var symbolName: String {
        switch self {
        case .general:
            "gearshape"
        case .notifications:
            "bell"
        case .batteryHealth:
            "battery.100percent"
        }
    }

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("BetterBatterySettings.\(rawValue)")
    }
}

@MainActor
final class SettingsWindowController:
    NSWindowController,
    NSWindowDelegate,
    NSToolbarDelegate,
    NSTextFieldDelegate
{
    private static let contentSize = NSSize(width: 620, height: 650)
    static let batteryCycleSupportURL = URL(
        string: "https://support.apple.com/en-us/102888"
    )!
    static var systemBatteryGuidance: String {
        L10n.tr("Hold ⌘ and drag Apple’s battery out of the menu bar. Or open System Settings › Menu Bar and turn off Battery.")
    }

    var onClose: (() -> Void)?

    private let batteryHealthCache: BatteryHealthCache
    private let applicationInfo: [String: Any]
    private let notificationManager: BatteryNotificationManager?
    private let appearancePreview = BatterySettingsPreview()
    private var batterySnapshot: BatterySnapshot?
    private let livePreviewStateLabel = SettingsVisuals.label("Unavailable", size: 11, secondary: true)
    private let examplePreviews: [BatterySettingsPreview] = [5, 20, 50, 80, 100].map { level in
        BatterySettingsPreview(snapshot: BatterySnapshot(
            percentage: level,
            isCharging: level == 80,
            isConnectedToPower: level >= 80,
            minutesRemaining: nil
        ), scale: 1)
    }
    private let loginItemManager = LoginItemManager()
    private let layoutSelector = NSSegmentedControl(labels: [L10n.tr("Left"), L10n.tr("Right"), L10n.tr("No icon")],
                                                     trackingMode: .selectOne, target: nil, action: nil)
    private let showPercentButton = NSButton(checkboxWithTitle: L10n.tr("Show percent symbol"), target: nil, action: nil)
    private let reverseButton = NSButton(checkboxWithTitle: L10n.tr("Reverse Battery"), target: nil, action: nil)
    private let textMenu = NSPopUpButton()
    private let weightMenu = NSPopUpButton()
    private let steadyWidthButton = NSButton(checkboxWithTitle: L10n.tr("Reserve space for three digits"), target: nil, action: nil)
    private let contrastMenu = NSPopUpButton()
    private let designMenu = NSPopUpButton()
    private let chargingMenu = NSPopUpButton()
    private let colorMenu = NSPopUpButton()
    private let examplesButton = NSButton(title: L10n.tr("Examples"), target: nil, action: nil)
    private let proofButton = NSButton(title: L10n.tr("Actual size"), target: nil, action: nil)
    private lazy var proofView = LegibilityProofView()
    private let examplesStrip = NSStackView()
    private let examplesSlot = SettingsContentSlot()
    private var presetButtons: [SettingsPresetButton] = []
    private let routePicker = ConfigurationRoutePicker()
    private let routeSlot = SettingsContentSlot()
    private var manualContent: NSView?
    private var tableContent: NSView?
    private let configurationLabel = SettingsVisuals.label("Custom", size: 11, secondary: true)
    private let openAtLoginCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("Open at Login"),
        target: nil,
        action: nil
    )
    private let checkForUpdatesButton = NSButton(title: L10n.tr("Check for Updates…"), target: nil, action: nil)
    private let loginDetailLabel = SettingsWindowController.makeDetailLabel("")
    private var dischargingNotificationThresholdCheckboxes: [Int: NSButton] = [:]
    private var chargingNotificationThresholdCheckboxes: [Int: NSButton] = [:]
    private let customDischargingNotificationCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("Custom"),
        target: nil,
        action: nil
    )
    private let customDischargingNotificationField = NSTextField(string: "30")
    private let customDischargingNotificationStepper = NSStepper()
    private let customChargingNotificationCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("Custom"),
        target: nil,
        action: nil
    )
    private let customChargingNotificationField = NSTextField(string: "90")
    private let customChargingNotificationStepper = NSStepper()
    private let notificationStatusLabel =
        SettingsWindowController.makeDetailLabel("")
    private let notificationStatusSlot = SettingsContentSlot()
    private var drainingCustomRows: [CustomBatteryAlertRow] = []
    private var chargingCustomRows: [CustomBatteryAlertRow] = []
    private let drainingCustomStack = NSStackView()
    private let chargingCustomStack = NSStackView()

    private lazy var generalView = makeGeneralView()
    private lazy var notificationsView = makeNotificationsView()
    private lazy var healthPane = BatteryHealthPane(cycleLimit: BatteryCycleLimit.current, target: self,
                                                    supportAction: #selector(openBatteryCycleSupport))
    private var healthRefreshInProgress = false

    init(
        batteryHealthCache: BatteryHealthCache,
        notificationManager: BatteryNotificationManager?,
        batterySnapshot: BatterySnapshot? = nil,
        applicationInfo: [String: Any] = Bundle.main.infoDictionary ?? [:]
    ) {
        self.batteryHealthCache = batteryHealthCache
        self.applicationInfo = applicationInfo
        self.notificationManager = notificationManager
        self.batterySnapshot = batterySnapshot
        let window = NSWindow(
            contentRect: NSRect(
                origin: .zero,
                size: Self.contentSize
            ),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = BetterBatterySettingsPane.general.title
        window.toolbarStyle = .preference
        window.collectionBehavior = [.moveToActiveSpace]
        window.center()
        window.setFrameAutosaveName("BetterBatterySettingsWindow")

        super.init(window: window)
        window.delegate = self

        let toolbar = NSToolbar(identifier: "BetterBatterySettingsToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier =
            BetterBatterySettingsPane.general.toolbarIdentifier
        window.toolbar = toolbar

        checkForUpdatesButton.isHidden = true
        openAtLoginCheckbox.target = self
        openAtLoginCheckbox.action = #selector(toggleOpenAtLogin)
        customDischargingNotificationCheckbox.target = self
        customDischargingNotificationCheckbox.action =
            #selector(toggleCustomDischargingNotification)
        customDischargingNotificationField.delegate = self
        customDischargingNotificationField.target = self
        customDischargingNotificationField.action =
            #selector(changeCustomDischargingNotification)
        customDischargingNotificationStepper.target = self
        customDischargingNotificationStepper.action =
            #selector(stepCustomDischargingNotification)
        customChargingNotificationCheckbox.target = self
        customChargingNotificationCheckbox.action =
            #selector(toggleCustomChargingNotification)
        customChargingNotificationField.delegate = self
        customChargingNotificationField.target = self
        customChargingNotificationField.action =
            #selector(changeCustomChargingNotification)
        customChargingNotificationStepper.target = self
        customChargingNotificationStepper.action =
            #selector(stepCustomChargingNotification)

        selectPane(.general)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    /// The status controller owns the updater; settings only routes its button
    /// to that existing target. No updater is created for App Store builds.
    func configureUpdates(target: NSObject, availability: NSObject, action: Selector) {
        Self.configureUpdatesButton(checkForUpdatesButton, target: target, availability: availability, action: action)
    }

    static func configureUpdatesButton(_ button: NSButton, target: NSObject, availability: NSObject, action: Selector) {
        button.target = target
        button.action = action
        button.bind(.enabled, to: availability, withKeyPath: "canCheckForUpdates", options: nil)
        button.isHidden = false
    }

    nonisolated static func versionDescription(info: [String: Any]) -> String {
        guard let version = info["CFBundleShortVersionString"] as? String else {
            return L10n.tr("Development Build")
        }
        return L10n.tr("Version %@", version)
    }

    nonisolated static func tipURL(info: [String: Any]) -> URL? {
        guard let value = info["BetterBatteryTipURL"] as? String,
              let url = URL(string: value), url.scheme == "https",
              url.host == "buy.stripe.com", url.user == nil, url.password == nil,
              url.path.count > 1, !url.path.hasPrefix("/test_") else { return nil }
        return url
    }

    func showGeneralSettings() {
        selectPane(.general)
        refreshGeneralControls()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// The status item supplies its existing snapshot. Settings never starts a
    /// separate battery reader, timer, or power-source observation.
    func updateBatterySnapshot(_ snapshot: BatterySnapshot?) {
        guard batterySnapshot != snapshot else { return }
        batterySnapshot = snapshot
        refreshLivePreview()
    }

    private func refreshLivePreview() {
        appearancePreview.update(snapshot: batterySnapshot)
        livePreviewStateLabel.stringValue = batterySnapshot.map {
            L10n.tr("Live • %@", $0.stateDescription)
        } ?? L10n.tr("Battery information unavailable")
    }

    func refreshAppearancePreviews() {
        refreshLivePreview()
        appearancePreview.refresh()
        examplePreviews.forEach { $0.refresh() }
        let current = BatteryPreviewAppearance.current
        layoutSelector.selectedSegment = current.percentageOnly ? 2 : (current.position == .rightOfBattery ? 0 : 1)
        showPercentButton.state = current.hidesPercentSymbol ? .off : .on
        reverseButton.state = current.reversed ? .on : .off
        textMenu.selectItem(at: PercentageTextStyle.allCases.firstIndex(of: current.textStyle)!)
        designMenu.selectItem(at: BatteryDesign.allCases.firstIndex(of: current.design)!)
        chargingMenu.selectItem(at: ChargingIconStyle.allCases.firstIndex(of: current.chargingStyle)!)
        colorMenu.selectItem(at: BatteryColorStyle.allCases.firstIndex(of: current.colorStyle)!)
        weightMenu.selectItem(at: PercentageDigitWeight.allCases.firstIndex(of: current.digitWeight)!)
        steadyWidthButton.state = current.steadyWidth ? .on : .off
        contrastMenu.selectItem(at: BatteryContrastMode.allCases.firstIndex(of: current.contrastMode)!)
        if proofButton.state == .on { proofView.refresh() }
        presetButtons.forEach { $0.refresh(current: current) }
        let name = BatteryAppearancePreset.allCases.first { $0.appearance.withLegibility(from: current) == current }?.title ?? L10n.tr("Custom")
        configurationLabel.stringValue = L10n.tr("Current: %@", name)
    }

    func selectPane(_ pane: BetterBatterySettingsPane) {
        window?.title = pane.title
        window?.toolbar?.selectedItemIdentifier = pane.toolbarIdentifier
        switch pane {
        case .general:
            window?.contentView = generalView
        case .notifications:
            window?.contentView = notificationsView
        case .batteryHealth:
            window?.contentView = healthPane.view
        }
        window?.setContentSize(Self.contentSize)

        switch pane {
        case .general:
            refreshGeneralControls()
        case .notifications:
            refreshNotificationControls()
        case .batteryHealth:
            refreshBatteryHealthIfNeeded()
        }
    }

    private func makeGeneralView() -> NSView {
        openAtLoginCheckbox.font = .systemFont(ofSize: 13)
        configureExamples()
        let previewTools = NSStackView(views: [examplesButton, proofButton])
        previewTools.spacing = 14
        let liveTitle = NSStackView(views: [SettingsVisuals.label("Menu Bar", size: 17, weight: .semibold),
                                            livePreviewStateLabel, previewTools])
        liveTitle.orientation = .vertical
        liveTitle.alignment = .leading
        liveTitle.spacing = 4
        let previewHeader = NSStackView(views: [liveTitle, NSView(), appearancePreview])
        previewHeader.alignment = .centerY
        appearancePreview.widthAnchor.constraint(equalToConstant: 172).isActive = true
        let previewHeaderSection = sheetSection([previewHeader, examplesSlot, Self.separator()], spacing: 4)
        examplesSlot.widthAnchor.constraint(equalTo: previewHeaderSection.widthAnchor).isActive = true
        examplesSlot.show(nil)

        layoutSelector.identifier = .init("general.layout")
        layoutSelector.segmentStyle = .rounded
        for (i, key) in ["Icon on Left", "Icon on Right", "Percentage Only"].enumerated() {
            layoutSelector.setToolTip(L10n.tr(key), forSegment: i)
        }
        showPercentButton.identifier = .init("general.showPercent")
        reverseButton.identifier = .init("general.reverse")
        weightMenu.identifier = .init("general.digitWeight")
        contrastMenu.identifier = .init("general.contrast")
        steadyWidthButton.identifier = .init("general.steadyWidth")
        contrastMenu.toolTip = L10n.tr("Follow Increase Contrast or Differentiate Without Color in macOS.")
        for (menu, titles) in [(textMenu, PercentageTextStyle.allCases.map(\.title)),
                               (weightMenu, PercentageDigitWeight.allCases.map(\.title)),
                               (contrastMenu, BatteryContrastMode.allCases.map(\.title)),
                               (designMenu, BatteryDesign.allCases.map(\.title)),
                               (chargingMenu, ChargingIconStyle.allCases.map(\.title)),
                               (colorMenu, BatteryColorStyle.allCases.map(\.title))] {
            menu.addItems(withTitles: titles)
        }
        colorMenu.item(at: 1)?.toolTip = L10n.tr("Red ≤10% · Yellow ≤20%")
        colorMenu.item(at: 2)?.toolTip = L10n.tr("Low battery + green charging")
        for control: NSControl in [layoutSelector, showPercentButton, reverseButton, textMenu, designMenu, chargingMenu, colorMenu,
                                   weightMenu, steadyWidthButton, contrastMenu] {
            control.target = self
            control.action = #selector(changeSheetOption(_:))
        }
        let layoutSection = SettingsVisuals.card([
            SettingsVisuals.label("Layout & Percentage", size: 15, weight: .semibold),
            SettingsVisuals.row("Icon position", control: layoutSelector), showPercentButton,
            SettingsVisuals.row("Percentage Text", control: textMenu),
            SettingsVisuals.row("Digit weight", control: weightMenu), steadyWidthButton
        ], spacing: 18, afterHeading: 20)
        layoutSection.identifier = .init("general.layoutGroup")
        let iconSection = SettingsVisuals.card([
            SettingsVisuals.label("Battery Icon", size: 15, weight: .semibold),
            SettingsVisuals.row("Battery Design", control: designMenu), reverseButton,
            SettingsVisuals.row("Charging Icon", control: chargingMenu), SettingsVisuals.row("Battery Color", control: colorMenu),
            SettingsVisuals.row("High-contrast fill", control: contrastMenu)
        ], spacing: 18, afterHeading: 20)
        iconSection.identifier = .init("general.iconGroup")
        let hideApple = NSButton(title: L10n.tr("Hide Apple’s Battery…"), target: self, action: #selector(showSystemBatteryHelp))
        hideApple.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)
        hideApple.imagePosition = .imageLeading
        let loginGroup = NSStackView(views: [openAtLoginCheckbox, loginDetailLabel])
        loginGroup.orientation = .vertical
        loginGroup.alignment = .leading
        loginGroup.spacing = 4

        let versionLabel = Self.makeDetailLabel(Self.versionDescription(info: applicationInfo))
        let updatesRow = NSStackView(views: [versionLabel, NSView(), checkForUpdatesButton])
        updatesRow.alignment = .centerY
        let supportRow = NSStackView(views: [hideApple, NSView()])
        supportRow.alignment = .centerY
#if !APP_STORE
        if Self.tipURL(info: applicationInfo) != nil {
            let tip = NSButton(title: L10n.tr("Tip the Developer…"), target: self, action: #selector(openTipPage))
            tip.image = NSImage(systemSymbolName: "heart", accessibilityDescription: nil)
            tip.imagePosition = .imageLeading
            supportRow.addArrangedSubview(tip)
        }
#endif
        let appSection = SettingsVisuals.card([
            SettingsVisuals.label("App", size: 15, weight: .semibold), loginGroup, updatesRow, supportRow
        ], spacing: 18, afterHeading: 20)
        appSection.identifier = .init("general.appGroup")
        manualContent = sheetSection([layoutSection, iconSection], spacing: 24)
        for group in [layoutSection, iconSection] {
            group.widthAnchor.constraint(equalTo: manualContent!.widthAnchor).isActive = true
        }
        manualContent?.identifier = .init("general.manual")
        return SettingsVisuals.page([makeConfigurationSection(), appSection],
                                   pinnedHeader: previewHeaderSection, grouped: true)
    }

    private func sheetSection(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.detachesHiddenViews = false
        for view in views where view is NSStackView || view is NSBox {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func makeConfigurationSection() -> NSView {
        configurationLabel.identifier = .init("currentConfiguration")
        configurationLabel.alignment = .right
        let header = NSStackView(views: [
            SettingsVisuals.label("Configurations", size: 17, weight: .semibold), NSView(), configurationLabel
        ])
        header.alignment = .centerY
        header.spacing = 10
        routePicker.identifier = .init("general.configurationRoute")
        routePicker.setAccessibilityLabel(L10n.tr("Configurations"))
        routePicker.setAccessibilityHelp(L10n.tr("Choose a suggestion or set up your indicator manually."))
        routePicker.onSelect = { [weak self] _ in self?.showConfigurationRoute() }
        presetButtons = BatteryAppearancePreset.allCases.map { preset in
            let button = SettingsPresetButton(preset: preset)
            button.onSelect = { [weak self] in
                self?.applyConfiguration(preset)
            }
            return button
        }
        let columnHeader = SettingsPresetButton.makeComparisonHeader()
        let table = NSStackView(views: [columnHeader] + presetButtons)
        table.identifier = .init("general.comparisonTable")
        table.orientation = .vertical
        table.alignment = .leading
        table.spacing = 0
        table.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true }
        tableContent = SettingsVisuals.card([table], spacing: 0, verticalInset: 8)
        tableContent?.identifier = .init("general.comparisonPanel")
        showConfigurationRoute()
        let section = sheetSection([header, routePicker, routeSlot], spacing: 16)
        routePicker.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        routeSlot.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func applyConfiguration(_ preset: BatteryAppearancePreset) {
        AppPreferences.applyAppearance(preset.appearance.withLegibility(from: .current))
        refreshAppearancePreviews()
    }

    @objc private func showConfigurationRoute() {
        if let content = routePicker.selectedIndex == 1 ? manualContent : tableContent {
            routeSlot.show(content)
        }
    }

    private func configureExamples() {
        examplesStrip.identifier = .init("general.examples")
        examplesStrip.orientation = .horizontal
        examplesStrip.alignment = .centerY
        examplesStrip.distribution = .fillEqually
        examplesStrip.spacing = 8
        examplePreviews.forEach(examplesStrip.addArrangedSubview)

        examplesButton.identifier = .init("general.showExamples")
        proofButton.identifier = .init("general.showProof")
        for button in [examplesButton, proofButton] {
            button.setButtonType(.pushOnPushOff)
            button.isBordered = false
            button.font = .systemFont(ofSize: 12)
            button.contentTintColor = .secondaryLabelColor
            button.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.symbolConfiguration = .init(pointSize: 10, weight: .medium)
            button.setAccessibilityLabel(button.title)
            button.setAccessibilityExpanded(false)
            button.target = self
            button.action = #selector(togglePreviewDetails(_:))
        }
    }

    @objc private func togglePreviewDetails(_ sender: NSButton) {
        let other = sender === proofButton ? examplesButton : proofButton
        other.state = .off
        other.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
        other.setAccessibilityExpanded(false)
        let expanded = sender.state == .on
        sender.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.forward", accessibilityDescription: nil)
        sender.setAccessibilityExpanded(expanded)
        if expanded, sender === proofButton {
            proofView.refresh()
            examplesSlot.show(proofView)
        } else {
            examplesSlot.show(expanded ? examplesStrip : nil)
        }
    }

    @objc private func changeSheetOption(_ sender: NSControl) {
        var appearance = BatteryPreviewAppearance.current
        switch sender {
        case layoutSelector:
            appearance.percentageOnly = layoutSelector.selectedSegment == 2
            if !appearance.percentageOnly {
                appearance.position = layoutSelector.selectedSegment == 0 ? .rightOfBattery : .leftOfBattery
            }
        case showPercentButton: appearance.hidesPercentSymbol = showPercentButton.state != .on
        case reverseButton: appearance.reversed = reverseButton.state == .on
        case textMenu: appearance.textStyle = PercentageTextStyle.allCases[textMenu.indexOfSelectedItem]
        case weightMenu: appearance.digitWeight = PercentageDigitWeight.allCases[weightMenu.indexOfSelectedItem]
        case steadyWidthButton: appearance.steadyWidth = steadyWidthButton.state == .on
        case contrastMenu: appearance.contrastMode = BatteryContrastMode.allCases[contrastMenu.indexOfSelectedItem]
        case designMenu: appearance.design = BatteryDesign.allCases[designMenu.indexOfSelectedItem]
        case chargingMenu: appearance.chargingStyle = ChargingIconStyle.allCases[chargingMenu.indexOfSelectedItem]
        case colorMenu: appearance.colorStyle = BatteryColorStyle.allCases[colorMenu.indexOfSelectedItem]
        default: return
        }
        AppPreferences.applyAppearance(appearance)
        refreshAppearancePreviews()
    }

    @objc private func openTipPage() {
        guard let url = Self.tipURL(info: applicationInfo) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func showSystemBatteryHelp() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("Hide Apple’s Battery")
        alert.informativeText = Self.systemBatteryGuidance
        alert.addButton(withTitle: L10n.tr("OK"))
        alert.addButton(withTitle: L10n.tr("Open Menu Bar Settings"))
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func showLowBatteryHelp() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("Low Battery Alerts")
        alert.informativeText = L10n.tr("5% → 4% → 3% → 2% → 1%\nOne warning updates as the battery drops. Dismiss it to stop quiet updates, or plug in to clear it. Sound plays only at selected levels; 1% has its own tone.\n\nFor an onscreen alert that stays until dismissed, choose Alerts/Persistent in macOS notification settings. This applies to all Better Battery notifications. Sound and banners follow your notification and Focus settings.")
        alert.addButton(withTitle: L10n.tr("OK"))
        if let window { alert.beginSheetModal(for: window) }
    }

    private static func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    private func makeNotificationsView() -> NSView {
        func thresholds(charging: Bool) -> NSView {
            let levels = charging ? AppPreferences.chargingNotificationPresets : AppPreferences.dischargingNotificationPresets
            let buttons: [NSButton] = levels.map { level in
                let button = NSButton(checkboxWithTitle: L10n.percentage(level), target: self,
                    action: charging ? #selector(toggleChargingNotificationThreshold(_:)) : #selector(toggleDischargingNotificationThreshold(_:)))
                button.tag = level
                button.font = .systemFont(ofSize: 13)
                if charging { chargingNotificationThresholdCheckboxes[level] = button }
                else { dischargingNotificationThresholdCheckboxes[level] = button }
                return button
            }
            // Two rows leave room for accessibility sizing and translated custom controls.
            let rows = stride(from: 0, to: buttons.count, by: 3).map { start in
                let row = NSStackView(views: Array(buttons[start..<min(start + 3, buttons.count)]))
                row.orientation = .horizontal
                row.distribution = .fillEqually
                row.spacing = 20
                return row
            }
            let stack = NSStackView(views: rows)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 10
            rows.forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
            return stack
        }
        configureCustomRows(charging: false)
        configureCustomRows(charging: true)
        func thresholdCard(charging: Bool) -> NSView {
            let label = SettingsVisuals.label(charging ? "Notify when the level rises to:" : "Notify when the level falls to:", size: 12, secondary: true)
            let levels = thresholds(charging: charging)
            let custom = charging ? chargingCustomStack : drainingCustomStack
            let controls = NSStackView(views: [label, levels, custom])
            controls.orientation = .vertical
            controls.alignment = .leading
            controls.spacing = 10
            controls.setCustomSpacing(16, after: levels)
            [label, levels, custom].forEach { $0.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true }
            return SettingsVisuals.card([
                SettingsVisuals.heading(charging ? "Battery Charging" : "Battery Draining",
                    symbol: charging ? "arrow.up.circle.fill" : "arrow.down.circle.fill",
                    color: charging ? .systemGreen : .systemOrange),
                SettingsVisuals.directionExample(charging: charging), controls
            ], spacing: 20, afterHeading: 14)
        }
        let draining = thresholdCard(charging: false)
        let charging = thresholdCard(charging: true)

        let testButton = NSPopUpButton(frame: .zero, pullsDown: true)
        testButton.addItem(withTitle: L10n.tr("Test Notification"))
        for sound in BatteryNotificationSound.allCases {
            let item = NSMenuItem(title: sound.displayName, action: #selector(testNotification(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sound.rawValue
            testButton.menu?.addItem(item)
        }
        testButton.menu?.addItem(.separator())
        let previewItem = NSMenuItem(title: L10n.tr("Updating 5% Alert"), action: nil, keyEquivalent: "")
        let previewMenu = NSMenu()
        for (title, level) in [("Start at 5%", 5), ("Update to 4% (Silent)", 4), ("Update to 1%", 1), ("Clear Preview", 0)] {
            let item = NSMenuItem(title: L10n.tr(title), action: #selector(testLowBatteryWarning(_:)), keyEquivalent: "")
            item.tag = level
            item.target = self
            previewMenu.addItem(item)
        }
        previewItem.submenu = previewMenu
        testButton.menu?.addItem(previewItem)
        testButton.setAccessibilityLabel(L10n.tr("Test notification sound"))
        let settingsButton = NSButton(title: L10n.tr("Open Notification Settings"), target: self, action: #selector(openNotificationSettings))
        let helpButton = NSButton(title: L10n.tr("About Low Battery Alerts…"), target: self, action: #selector(showLowBatteryHelp))
        helpButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        helpButton.imagePosition = .imageLeading
        let deliveryActions = NSStackView(views: [testButton, settingsButton, NSView()])
        deliveryActions.orientation = .horizontal
        deliveryActions.alignment = .centerY
        deliveryActions.spacing = 12
        testButton.setContentHuggingPriority(.required, for: .horizontal)
        settingsButton.setContentHuggingPriority(.required, for: .horizontal)
        let deliveryControls = NSStackView(views: [deliveryActions, notificationStatusSlot])
        deliveryControls.orientation = .vertical
        deliveryControls.alignment = .leading
        deliveryControls.spacing = 10
        deliveryActions.widthAnchor.constraint(equalTo: deliveryControls.widthAnchor).isActive = true
        notificationStatusSlot.widthAnchor.constraint(equalTo: deliveryControls.widthAnchor).isActive = true
        notificationStatusSlot.show(nil)
        let delivery = SettingsVisuals.card([
            SettingsVisuals.heading("Sound & Delivery", symbol: "speaker.wave.2"),
            deliveryControls, helpButton
        ], spacing: 18, afterHeading: 16)
        return SettingsVisuals.page([draining, charging, delivery])
    }

    private func configureCustomRows(charging: Bool) {
        let stack = charging ? chargingCustomStack : drainingCustomStack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        var levels = charging ? AppPreferences.additionalChargingThresholds : AppPreferences.additionalDischargingThresholds
        if charging, AppPreferences.customChargingNotificationEnabled {
            levels.insert(AppPreferences.customChargingNotificationPercentage)
        } else if !charging, AppPreferences.customDischargingNotificationEnabled {
            levels.insert(AppPreferences.customDischargingNotificationPercentage)
        }
        for level in levels.sorted() { appendCustomRow(charging: charging, level: level, enabled: true) }
        appendCustomRow(charging: charging, level: charging ? 90 : 30, enabled: false)
    }

    private func appendCustomRow(charging: Bool, level: Int, enabled: Bool) {
        let row = CustomBatteryAlertRow(level: level, enabled: enabled, direction: charging ? "charging" : "draining")
        row.onChange = { [weak self] in self?.saveCustomRows(charging: charging) }
        if charging {
            chargingCustomRows.append(row)
            chargingCustomStack.addArrangedSubview(row)
        } else {
            drainingCustomRows.append(row)
            drainingCustomStack.addArrangedSubview(row)
        }
    }

    private func saveCustomRows(charging: Bool) {
        let rows = charging ? chargingCustomRows : drainingCustomRows
        let levels = Set(rows.filter(\.isEnabled).map(\.level))
        if charging {
            AppPreferences.additionalChargingThresholds = levels
            AppPreferences.customChargingNotificationEnabled = false
        } else {
            AppPreferences.additionalDischargingThresholds = levels
            AppPreferences.customDischargingNotificationEnabled = false
        }
        if rows.last?.isEnabled == true {
            appendCustomRow(charging: charging, level: charging ? 90 : 30, enabled: false)
        }
        requestNotificationAuthorizationIfNeeded()
    }

    @objc private func testNotification(_ sender: NSMenuItem) {
        guard let filename = sender.representedObject as? String,
              let sound = BatteryNotificationSound(rawValue: filename) else { return }
        notificationManager?.sendTestNotification(sound: sound) { [weak self] message in
            self?.showNotificationStatus(message)
        }
    }

    @objc private func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func makeCustomNotificationRow(
        checkbox: NSButton,
        field: NSTextField,
        stepper: NSStepper
    ) -> NSStackView {
        checkbox.font = .systemFont(ofSize: 14)
        field.alignment = .right
        field.font = .systemFont(ofSize: 14)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let numberFormatter = NumberFormatter()
        numberFormatter.allowsFloats = false
        numberFormatter.minimum = 1
        numberFormatter.maximum = 100
        field.formatter = numberFormatter

        stepper.minValue = 1
        stepper.maxValue = 100
        stepper.increment = 1
        stepper.valueWraps = false
        let percentLabel = NSTextField(labelWithString: "%")
        percentLabel.font = .systemFont(ofSize: 14)
        let row = NSStackView(
            views: L10n.percentSymbolPrecedesNumber
                ? [checkbox, percentLabel, field, stepper] : [checkbox, field, stepper, percentLabel]
        )
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    private func refreshGeneralControls() {
        refreshAppearancePreviews()

        let presentation = loginItemManager.presentation
        loginDetailLabel.isHidden = presentation.indicator == .off || presentation.indicator == .on
        switch presentation.indicator {
        case .off:
            openAtLoginCheckbox.state = .off
            openAtLoginCheckbox.isEnabled = true
            loginDetailLabel.stringValue =
                L10n.tr("Automatically open Better Battery when you log in.")
        case .on:
            openAtLoginCheckbox.state = .on
            openAtLoginCheckbox.isEnabled = true
            loginDetailLabel.stringValue =
                L10n.tr("Better Battery will open automatically when you log in.")
        case .approvalRequired:
            openAtLoginCheckbox.state = .mixed
            openAtLoginCheckbox.isEnabled = true
            loginDetailLabel.stringValue =
                L10n.tr("Approval is required in System Settings.")
        case .unavailable:
            openAtLoginCheckbox.state = .off
            openAtLoginCheckbox.isEnabled = false
            loginDetailLabel.stringValue =
                L10n.tr("Open at Login is unavailable for this copy of the app.")
        }
    }

    private func refreshNotificationControls() {
        let dischargingThresholds =
            AppPreferences.dischargingNotificationThresholds
        for (threshold, checkbox) in
            dischargingNotificationThresholdCheckboxes
        {
            checkbox.state = dischargingThresholds.contains(threshold) ? .on : .off
        }
        let chargingThresholds = AppPreferences.chargingNotificationThresholds
        for (threshold, checkbox) in chargingNotificationThresholdCheckboxes {
            checkbox.state = chargingThresholds.contains(threshold) ? .on : .off
        }

        refreshCustomNotificationControls(
            checkbox: customDischargingNotificationCheckbox,
            field: customDischargingNotificationField,
            stepper: customDischargingNotificationStepper,
            enabled: AppPreferences.customDischargingNotificationEnabled,
            percentage: AppPreferences.customDischargingNotificationPercentage
        )
        refreshCustomNotificationControls(
            checkbox: customChargingNotificationCheckbox,
            field: customChargingNotificationField,
            stepper: customChargingNotificationStepper,
            enabled: AppPreferences.customChargingNotificationEnabled,
            percentage: AppPreferences.customChargingNotificationPercentage
        )

        refreshNotificationAuthorizationStatus()
    }

    private func refreshCustomNotificationControls(
        checkbox: NSButton,
        field: NSTextField,
        stepper: NSStepper,
        enabled: Bool,
        percentage: Int
    ) {
        checkbox.state = enabled ? .on : .off
        field.integerValue = percentage
        stepper.integerValue = percentage
        field.isEnabled = enabled
        stepper.isEnabled = enabled
    }

    private func showNotificationStatus(_ message: String) {
        notificationStatusLabel.stringValue = message
        notificationStatusSlot.show(message.isEmpty ? nil : notificationStatusLabel)
    }

    private func refreshNotificationAuthorizationStatus() {
        guard AppPreferences.hasAnyNotificationThreshold else {
            showNotificationStatus(L10n.tr("Notifications are off until you choose a battery level."))
            return
        }

        notificationManager?.authorizationStatus { [weak self] status in
            switch status {
            case .authorized, .provisional, .ephemeral:
                self?.showNotificationStatus(L10n.tr("Notifications are enabled."))
            case .denied:
                self?.showNotificationStatus(L10n.tr("Notifications are disabled in System Settings."))
            case .notDetermined:
                self?.showNotificationStatus(L10n.tr("macOS will ask for permission to send notifications."))
            @unknown default:
                self?.showNotificationStatus(L10n.tr("Notification permission is unavailable."))
            }
        }
    }

    @objc private func testLowBatteryWarning(_ sender: NSMenuItem) {
        notificationManager?.sendLowBatteryPreview(percentage: sender.tag) { [weak self] message in
            self?.showNotificationStatus(message)
        }
    }

    private func requestNotificationAuthorizationIfNeeded() {
        guard AppPreferences.hasAnyNotificationThreshold else {
            refreshNotificationAuthorizationStatus()
            return
        }
        notificationManager?.requestAuthorization { [weak self] _ in
            self?.refreshNotificationAuthorizationStatus()
        }
    }

    nonisolated static func percentSymbolDetail(percentage: Int?) -> String {
        guard let percentage else {
            return L10n.tr("Display the battery level without the percent symbol.")
        }
        return L10n.tr("Display %d instead of %d%%.", percentage, percentage)
    }

    @objc private func toggleOpenAtLogin() {
        do {
            try loginItemManager.performToggle()
            refreshGeneralControls()
        } catch {
            refreshGeneralControls()
            loginDetailLabel.stringValue = error.localizedDescription
        }
    }

    @objc private func toggleDischargingNotificationThreshold(
        _ sender: NSButton
    ) {
        let threshold = sender.tag
        guard AppPreferences.dischargingNotificationPresets.contains(threshold)
        else {
            return
        }
        var thresholds = AppPreferences.dischargingNotificationThresholds
        if sender.state == .on {
            thresholds.insert(threshold)
        } else {
            thresholds.remove(threshold)
        }
        AppPreferences.dischargingNotificationThresholds = thresholds
        requestNotificationAuthorizationIfNeeded()
    }

    @objc private func toggleChargingNotificationThreshold(_ sender: NSButton) {
        let threshold = sender.tag
        guard AppPreferences.chargingNotificationPresets.contains(threshold)
        else {
            return
        }
        var thresholds = AppPreferences.chargingNotificationThresholds
        if sender.state == .on {
            thresholds.insert(threshold)
        } else {
            thresholds.remove(threshold)
        }
        AppPreferences.chargingNotificationThresholds = thresholds
        requestNotificationAuthorizationIfNeeded()
    }

    @objc private func toggleCustomDischargingNotification() {
        let enabled = customDischargingNotificationCheckbox.state == .on
        AppPreferences.customDischargingNotificationEnabled = enabled
        customDischargingNotificationField.isEnabled = enabled
        customDischargingNotificationStepper.isEnabled = enabled
        requestNotificationAuthorizationIfNeeded()
    }

    @objc private func toggleCustomChargingNotification() {
        let enabled = customChargingNotificationCheckbox.state == .on
        AppPreferences.customChargingNotificationEnabled = enabled
        customChargingNotificationField.isEnabled = enabled
        customChargingNotificationStepper.isEnabled = enabled
        requestNotificationAuthorizationIfNeeded()
    }

    @objc private func changeCustomDischargingNotification() {
        commitCustomDischargingNotificationPercentage()
    }

    @objc private func stepCustomDischargingNotification() {
        customDischargingNotificationField.integerValue =
            customDischargingNotificationStepper.integerValue
        commitCustomDischargingNotificationPercentage()
    }

    @objc private func changeCustomChargingNotification() {
        commitCustomChargingNotificationPercentage()
    }

    @objc private func stepCustomChargingNotification() {
        customChargingNotificationField.integerValue =
            customChargingNotificationStepper.integerValue
        commitCustomChargingNotificationPercentage()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === customDischargingNotificationField {
            commitCustomDischargingNotificationPercentage()
        } else if field === customChargingNotificationField {
            commitCustomChargingNotificationPercentage()
        }
    }

    private func commitCustomDischargingNotificationPercentage() {
        let percentage = min(
            max(customDischargingNotificationField.integerValue, 1),
            100
        )
        customDischargingNotificationField.integerValue = percentage
        customDischargingNotificationStepper.integerValue = percentage
        AppPreferences.customDischargingNotificationPercentage = percentage
    }

    private func commitCustomChargingNotificationPercentage() {
        let percentage = min(
            max(customChargingNotificationField.integerValue, 1),
            100
        )
        customChargingNotificationField.integerValue = percentage
        customChargingNotificationStepper.integerValue = percentage
        AppPreferences.customChargingNotificationPercentage = percentage
    }

    @objc private func openBatteryCycleSupport() {
        NSWorkspace.shared.open(Self.batteryCycleSupportURL)
    }

    private func refreshBatteryHealthIfNeeded() {
        guard !healthRefreshInProgress else {
            return
        }
        applyBatteryHealth(batteryHealthCache.snapshot,
                           isLoading: batteryHealthCache.snapshot == nil && batteryHealthCache.needsRefresh(at: Date()))
        guard batteryHealthCache.refreshTask != nil || batteryHealthCache.needsRefresh(at: Date()) else { return }
        healthRefreshInProgress = true
        Task { [weak self, batteryHealthCache] in
            let snapshot = await batteryHealthCache.refreshIfNeeded()
            self?.healthRefreshInProgress = false
            self?.applyBatteryHealth(snapshot, isLoading: false)
        }
    }

    private func applyBatteryHealth(
        _ snapshot: BatteryHealthSnapshot?,
        isLoading: Bool
    ) {
        healthPane.update(snapshot: snapshot ?? batteryHealthCache.snapshot, lastChecked: batteryHealthCache.lastRefresh,
                          journal: batteryHealthCache.journal, loading: isLoading)
    }

    @objc private func selectGeneralPane() {
        selectPane(.general)
    }

    @objc private func selectNotificationsPane() {
        selectPane(.notifications)
    }

    @objc private func selectBatteryHealthPane() {
        selectPane(.batteryHealth)
    }

    func toolbarAllowedItemIdentifiers(
        _ toolbar: NSToolbar
    ) -> [NSToolbarItem.Identifier] {
        BetterBatterySettingsPane.allCases.map(\.toolbarIdentifier)
    }

    func toolbarDefaultItemIdentifiers(
        _ toolbar: NSToolbar
    ) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(
        _ toolbar: NSToolbar
    ) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard
            let pane = BetterBatterySettingsPane.allCases.first(where: {
                $0.toolbarIdentifier == itemIdentifier
            })
        else {
            return nil
        }

        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = pane.title
        item.paletteLabel = pane.title
        item.image = NSImage(
            systemSymbolName: pane.symbolName,
            accessibilityDescription: pane.title
        )
        item.target = self
        switch pane {
        case .general:
            item.action = #selector(selectGeneralPane)
        case .notifications:
            item.action = #selector(selectNotificationsPane)
        case .batteryHealth:
            item.action = #selector(selectBatteryHealthPane)
        }
        return item
    }

    private static func makeControlStack(
        control: NSView,
        detail: NSTextField
    ) -> NSStackView {
        let stack = NSStackView(views: [control, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return stack
    }

    private static func makeDetailLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        return label
    }

    private static func makeRowLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .secondaryLabelColor
        return label
    }

}
