import AppKit
import UniformTypeIdentifiers
import UserNotifications

@MainActor
final class CustomBatteryAlertRow: NSStackView, NSTextFieldDelegate {
    let checkbox = NSButton(checkboxWithTitle: L10n.tr("Custom"), target: nil, action: nil)
    let field = NSTextField(string: "")
    private let stepper = NSStepper()
    var onChange: (() -> Void)?
    private(set) var level: Int
    private let range: ClosedRange<Int>
    private let presets: Set<Int>
    var unavailableLevels: () -> Set<Int> = { [] }
    var isEnabled: Bool { checkbox.state == .on }

    init(level: Int, enabled: Bool, direction: BatteryNotificationDirection) {
        range = direction.validLevels
        presets = Set(direction == .charging ? AppPreferences.chargingNotificationPresets : AppPreferences.dischargingNotificationPresets)
        self.level = min(max(level, range.lowerBound), range.upperBound)
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 6
        checkbox.font = .systemFont(ofSize: 14)
        checkbox.state = enabled ? .on : .off
        checkbox.target = self
        checkbox.action = #selector(toggle)
        field.integerValue = self.level
        field.font = .systemFont(ofSize: 14)
        field.alignment = .right
        field.delegate = self
        let label = L10n.tr(direction == .charging ? "Custom charging percentage" : "Custom draining percentage")
        checkbox.setAccessibilityLabel(label)
        field.setAccessibilityLabel(label)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        formatter.minimum = NSNumber(value: range.lowerBound)
        formatter.maximum = NSNumber(value: range.upperBound)
        field.formatter = formatter
        stepper.minValue = Double(range.lowerBound)
        stepper.maxValue = Double(range.upperBound)
        stepper.valueWraps = false
        stepper.integerValue = self.level
        stepper.target = self
        stepper.action = #selector(step)
        stepper.setAccessibilityLabel(label)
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

    func setLevel(_ value: Int) {
        guard range.contains(value) else { return }
        level = value
        field.integerValue = level
        stepper.integerValue = level
    }

    @objc private func step() {
        var candidate = stepper.integerValue
        let delta = candidate > level ? 1 : -1
        // Stepping through 20% must not convert a custom alert into a preset
        // and remove its own control mid-edit. Explicit typing still can.
        let used = unavailableLevels().union(presets)
        while range.contains(candidate), used.contains(candidate) { candidate += delta }
        commit(candidate)
    }

    private func commit(_ value: Int) {
        guard range.contains(value), !unavailableLevels().contains(value) else {
            setLevel(level)
            NSSound.beep()
            return
        }
        guard value != level else { return }
        setLevel(value)
        onChange?()
    }

    func controlTextDidEndEditing(_ notification: Notification) { commit(field.integerValue) }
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
    case adaptive
    case notifications
    case history
    case batteryHealth
#if !APP_STORE
    case experimental
#endif

    var title: String {
        switch self {
        case .general:
            L10n.tr("General")
        case .adaptive:
            L10n.tr("Adaptive")
        case .notifications:
            L10n.tr("Notifications")
        case .history:
            L10n.tr("History")
        case .batteryHealth:
            L10n.tr("Battery Health")
#if !APP_STORE
        case .experimental:
            L10n.tr("Experimental")
#endif
        }
    }

    var symbolName: String {
        switch self {
        case .general:
            "gearshape"
        case .adaptive:
            "arrow.triangle.2.circlepath"
        case .notifications:
            "bell"
        case .history:
            "clock.arrow.circlepath"
        case .batteryHealth:
            "battery.100percent"
#if !APP_STORE
        case .experimental:
            "flask"
#endif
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
    NSTextFieldDelegate,
    NSToolbarDelegate
{
    static let contentSize = NSSize(width: 560, height: 520)
    // Allow for the page and card margins, even with always-visible scroll bars.
    private static var cardWidth: CGFloat {
        contentSize.width - 4 * SettingsVisuals.Space.margin
            - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }
    static let batteryCycleSupportURL = URL(
        string: "https://support.apple.com/en-us/102888"
    )!
    static let menuBarSettingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
    static let notificationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
    static var systemBatteryGuidance: String {
        L10n.tr("Hold ⌘ and drag Apple’s battery out of the menu bar. Or open System Settings › Menu Bar and turn off Battery.")
    }

    var onClose: (() -> Void)?
    var onShowSetup: (() -> Void)?
    var onSetOneTime: ((OneTimeBatteryAlert) -> Void)?
    var onCancelOneTime: (() -> Void)?
#if !APP_STORE
    var onToggleBuddy: (() -> Void)?
    var onToggleBuddyDock: (() -> Void)?
    private var buddyVisible = false
    private var buddyInDock = false
    private lazy var experimentalPane = BuddySettingsPane(
        toggleBuddy: { [weak self] in self?.onToggleBuddy?() },
        toggleDock: { [weak self] in self?.onToggleBuddyDock?() })

    func updateBuddySettings(visible: Bool, inDock: Bool) {
        buddyVisible = visible
        buddyInDock = inDock
        if window?.toolbar?.selectedItemIdentifier == BetterBatterySettingsPane.experimental.toolbarIdentifier {
            experimentalPane.update(visible: visible, inDock: inDock)
        }
    }

    @objc private func selectExperimentalPane() {
        selectPane(.experimental)
    }
#endif

    private let batteryHealthCache: BatteryHealthCache
    private let applicationInfo: [String: Any]
    private let notificationManager: BatteryNotificationManager?
    private let appearancePreview = BatterySettingsPreview(rowHeight: 46)
    private let adaptiveNotice = SettingsContentSlot()
    private lazy var adaptiveLink: NSStackView = {
        let message = SettingsVisuals.label("Previewing General. Adaptive controls the menu bar.", size: 12, secondary: true)
        let button = NSButton(title: L10n.tr("Adaptive"), target: self, action: #selector(selectAdaptivePane))
        button.identifier = .init("general.manageAdaptive")
        button.controlSize = .small
        button.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
        button.imagePosition = .imageTrailing
        let row = NSStackView(views: [message, NSView(), button])
        row.alignment = .centerY
        return row
    }()
    private let formatMenu = IndicatorPopUpButton()
    private var readingDate: Date
    private var adaptive = AdaptiveConfiguration.load()
    private var adaptivePane: AdaptiveSettingsPane?
    private var batterySnapshot: BatterySnapshot?
    private let livePreviewStateLabel = SettingsVisuals.label("Unavailable", size: 11, secondary: true)
    private let examplePreviews: [BatterySettingsPreview] = [5, 20, 50, 80, 100].map { level in
        BatterySettingsPreview(snapshot: BatterySnapshot(
            percentage: level,
            isCharging: level == 80,
            isConnectedToPower: level >= 80,
            minutesRemaining: level < 80 ? level * 5 : nil,
            minutesToFull: level == 80 ? 41 : nil
        ), scale: 1)
    }
    private let loginItemManager = LoginItemManager()
    private let layoutSelector = NSSegmentedControl(labels: [L10n.tr("Left"), L10n.tr("Right"), L10n.tr("No icon")],
                                                     trackingMode: .selectOne, target: nil, action: nil)
    private let showPercentButton = NSButton(checkboxWithTitle: L10n.tr("Show percent symbol"), target: nil, action: nil)
    private let reverseButton = NSButton(checkboxWithTitle: L10n.tr("Reverse Battery"), target: nil, action: nil)
    private let translucentOutlineButton = NSButton(checkboxWithTitle: L10n.tr("Translucent outline"), target: nil, action: nil)
    private let visibilityMenu = NSPopUpButton()
    private let powerSymbolButton = NSButton(checkboxWithTitle: L10n.tr("Show bolt or plug"), target: nil, action: nil)
    private let textMenu = NSPopUpButton()
    private let typefaceMenu = NSPopUpButton()
    private let weightMenu = NSPopUpButton()
    private let steadyWidthButton = NSButton(checkboxWithTitle: L10n.tr("Reserve space for three digits"), target: nil, action: nil)
    private let contrastMenu = NSPopUpButton()
    private let designMenu = NSPopUpButton()
    private var previewsUseTranslucentOutline: Bool?
    private let chargingMenu = NSPopUpButton()
    private let colorMenu = NSPopUpButton()
    private let examplesButton = NSButton(title: L10n.tr("Examples"), target: nil, action: nil)
    private let proofButton = NSButton(title: L10n.tr("Actual size"), target: nil, action: nil)
    private lazy var proofView = LegibilityProofView()
    private let examplesStrip = NSStackView()
    private let examplesSlot = SettingsContentSlot()
    private let alertOptionsSlot = SettingsContentSlot()
    private lazy var moreAlerts = NSButton(title: "", target: self, action: #selector(toggleAlertOptions(_:)))
    private lazy var notificationSettings = NSButton(title: L10n.tr("Open Notification Settings"),
                                                     target: self, action: #selector(openNotificationSettings))
    private let oneTimeSlot = SettingsContentSlot()
    private let oneTimeChoices = SettingsContentSlot()
    private let oneTimeButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private lazy var oneTimePickerRow = SettingsVisuals.row("One-Time Alert", control: oneTimeButton)
    private let oneTimeHint = NSTextField(wrappingLabelWithString: "")
    private let oneTimeLabel = NSTextField(wrappingLabelWithString: "")
    private lazy var oneTimeRow: NSStackView = {
        let cancel = NSButton(title: L10n.tr("Cancel Alert"), target: self, action: #selector(cancelOneTime))
        cancel.controlSize = .small
        cancel.identifier = .init("alerts.cancelOneTime")
        oneTimeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        oneTimeLabel.identifier = .init("alerts.oneTime")
        let row = NSStackView(views: [oneTimeLabel, NSView(), cancel])
        row.alignment = .centerY
        return row
    }()
    private let toneStyle = NSPopUpButton()
    private let toneVolume = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let volumeIcon = NSImageView()
    private let volumeLabel = NSTextField(labelWithString: "")
    private let timeWarning = NSPopUpButton()
    private let disconnectWarning = NSButton(checkboxWithTitle: L10n.tr("When power disconnects"), target: nil, action: nil)
    private let slowWarning = NSButton(checkboxWithTitle: L10n.tr("Slow charging"), target: nil, action: nil)
    private let repeatWarning = NSButton(checkboxWithTitle: L10n.tr("Repeat low battery warning"), target: nil, action: nil)
    private lazy var alertControls = makeAlertControls()
    private var presetButtons: [SettingsPresetButton] = []
    private let routePicker = ConfigurationRoutePicker()
    private let routeSlot = SettingsContentSlot()
    private var manualContent: NSView?
    private var iconGroup: NSView?
    private var visibilityRow: NSView?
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
    private let permissionSlot = SettingsContentSlot()
    private let permissionLabel = SettingsWindowController.makeDetailLabel("")
    private lazy var enableButton = NSButton(title: L10n.tr("Enable Notifications"), target: self,
                                             action: #selector(enableNotifications))
    private lazy var permissionBanner: NSStackView = {
        let stack = NSStackView(views: [permissionLabel, enableButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        permissionLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }()
    private var permissionRequestID = 0

    private let notificationStatusLabel =
        SettingsWindowController.makeDetailLabel("")
    private let notificationStatusSlot = SettingsContentSlot()
    private let drainingCustomStack = NSStackView()
    private let chargingCustomStack = NSStackView()

    private lazy var generalView = makeGeneralView()
    private lazy var notificationsView = makeNotificationsView()
    private let historySource: () -> BatteryUsageJournal
    private let makeDiagnostics: @MainActor () -> PowerActivityCard
    private lazy var historyPane = BatteryHistoryPane(target: self, healthAction: #selector(selectBatteryHealthPane),
                                                      exportAction: #selector(exportHistory(_:)), diagnostics: makeDiagnostics())
    private lazy var healthPane = BatteryHealthPane(cycleLimit: BatteryCycleLimit.current, target: self,
                                                    supportAction: #selector(openBatteryCycleSupport))
    private var healthRefreshInProgress = false

    init(
        batteryHealthCache: BatteryHealthCache,
        notificationManager: BatteryNotificationManager?,
        batterySnapshot: BatterySnapshot? = nil,
        readingDate: Date = Date(),
        applicationInfo: [String: Any] = Bundle.main.infoDictionary ?? [:],
        historySource: @escaping () -> BatteryUsageJournal = { BatteryUsageJournal() },
        makeDiagnostics: @escaping @MainActor () -> PowerActivityCard = { PowerActivityCard() }
    ) {
        self.historySource = historySource
        self.makeDiagnostics = makeDiagnostics
        self.batteryHealthCache = batteryHealthCache
        self.applicationInfo = applicationInfo
        self.notificationManager = notificationManager
        self.batterySnapshot = batterySnapshot
        self.readingDate = readingDate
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
        selectPane(.general)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        endHistorySession()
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
        showSettings(.general)
    }

    func showSettings(_ pane: BetterBatterySettingsPane) {
        selectPane(pane)
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// The status item supplies its existing snapshot. Settings never starts a
    /// separate battery reader, timer, or power-source observation.
    func updateBatterySnapshot(_ snapshot: BatterySnapshot?, at date: Date = Date()) {
        readingDate = date
        batterySnapshot = snapshot
        if !alertOptionsSlot.subviews.isEmpty { updateOneTimeChoices() }
        refreshPowerMode()
    }

    func refreshPowerMode() {
        refreshLivePreview()
        adaptivePane?.highlight(batterySnapshot)
    }

    func updateHistory() {
        if window?.contentView?.identifier?.rawValue == "history.page" {
            historyPane.update(historySource())
        }
    }

    func endHistorySession() {
        // The toolbar selection may have already changed when its action runs.
        if window?.contentView?.identifier?.rawValue == "history.page" {
            historyPane.diagnostics.reset()
        }
    }

    @objc private func exportHistory(_ sender: NSMenuItem) {
        guard let window, let format = HistoryExport(rawValue: sender.tag) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .json ? .json : .commaSeparatedText]
        panel.nameFieldStringValue = "Better Battery." + (format == .json ? "json" : "csv")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                // Never change the destination after macOS has checked for an existing file.
                let usage = self.historySource()
                let data = format == .json ? try usage.exportJSON() : Data(usage.exportCSV().utf8)
                try data.write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    func syncAdaptiveConfiguration(_ configuration: AdaptiveConfiguration) {
        adaptive = configuration
        adaptivePane?.sync(configuration)
        refreshAppearancePreviews()
    }

    private func refreshLivePreview() {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let editingBase = adaptive.enabled
            && window?.toolbar?.selectedItemIdentifier == BetterBatterySettingsPane.general.toolbarIdentifier
        let configuration = editingBase ? AppPreferences.baseIndicator :
            adaptive.resolve(AppPreferences.baseIndicator, snapshot: batterySnapshot, lowPower: lowPower)
        adaptiveNotice.show(editingBase ? adaptiveLink : nil)
        appearancePreview.show(configuration, snapshot: batterySnapshot, at: readingDate)
        livePreviewStateLabel.stringValue = batterySnapshot.map {
            editingBase ? $0.stateDescription : adaptive.enabled
                ? L10n.tr("Adaptive") + " · " + AdaptiveState.current($0, lowPower: lowPower).title
                : L10n.tr("Live • %@", $0.stateDescription)
        } ?? L10n.tr("Battery information unavailable")
    }

    func refreshAppearancePreviews() {
        refreshLivePreview()
        formatMenu.selectItem(at: IndicatorFormat.allCases.firstIndex(of: AppPreferences.indicatorFormat)!)
        formatMenu.invalidateIntrinsicContentSize()
        adaptivePane?.refresh(snapshot: batterySnapshot)
        if examplesButton.state == .on { refreshExamples() }
        let current = BatteryPreviewAppearance.current
        layoutSelector.selectedSegment = current.percentageOnly ? 2 : (current.position == .rightOfBattery ? 0 : 1)
        showPercentButton.state = current.hidesPercentSymbol ? .off : .on
        visibilityMenu.selectItem(at: PercentageVisibility.allCases.firstIndex(of: current.visibility)!)
        powerSymbolButton.state = current.powerSymbol ? .on : .off
        powerSymbolButton.isHidden = !current.percentageOnly
        iconGroup?.isHidden = current.percentageOnly
        let format = AppPreferences.indicatorFormat
        visibilityRow?.isHidden = current.percentageOnly || (format != .percentage && format != .percentageAndTime)
        steadyWidthButton.isHidden = format != .percentage
        for control: NSControl in [visibilityMenu, reverseButton, contrastMenu, designMenu, chargingMenu, colorMenu] {
            control.isEnabled = !current.percentageOnly
        }
        reverseButton.state = current.reversed ? .on : .off
        translucentOutlineButton.isHidden = !current.design.hasOutline
        translucentOutlineButton.isEnabled = !current.percentageOnly && !current.contrastMode.isEnabled
        translucentOutlineButton.state = current.translucentOutline == true ? .on : .off
        let softRim = current.translucentOutline == true && !current.contrastMode.isEnabled
        if previewsUseTranslucentOutline != softRim {
            previewsUseTranslucentOutline = softRim
            for (index, design) in BatteryDesign.allCases.enumerated() {
                designMenu.item(at: index)?.image = BatteryIconRenderer.image(
                    percentage: 62, isConnectedToPower: false, chargingIconStyle: .percentageFill,
                    batteryDesign: design, translucentOutline: softRim)
            }
        }
        textMenu.selectItem(at: PercentageTextStyle.allCases.firstIndex(of: current.textStyle)!)
        typefaceMenu.selectItem(at: DigitStyle.allCases.firstIndex(of: current.digitStyle)!)
        designMenu.selectItem(at: BatteryDesign.allCases.firstIndex(of: current.design)!)
        chargingMenu.selectItem(at: ChargingIconStyle.allCases.firstIndex(of: current.chargingStyle)!)
        colorMenu.selectItem(at: BatteryColorStyle.allCases.firstIndex(of: current.colorStyle)!)
        weightMenu.selectItem(at: PercentageDigitWeight.allCases.firstIndex(of: current.digitWeight)!)
        steadyWidthButton.state = current.steadyWidth ? .on : .off
        contrastMenu.selectItem(at: BatteryContrastMode.allCases.firstIndex(of: current.contrastMode)!)
        if proofButton.state == .on { proofView.refresh() }
        let match = presetButtons.first { $0.preset.resolved(for: current) == current }
        for button in presetButtons { button.refresh(current: current, selected: button === match) }
        let name = match?.preset.title ?? L10n.tr("Custom")
        let isSaved = saved.contains { $0.appearance == current }
        saveButton.isEnabled = !isSaved
        saveButton.isHidden = isSaved
        deleteButton.isHidden = !isSaved
        configurationLabel.toolTip = name
        configurationLabel.stringValue = adaptive.enabled
            ? L10n.tr("General") + " · " + name
            : L10n.tr("Current: %@", name)
    }

    func selectPane(_ pane: BetterBatterySettingsPane) {
        if pane != .history { endHistorySession() }
        window?.title = pane.title
        window?.toolbar?.selectedItemIdentifier = pane.toolbarIdentifier
        switch pane {
        case .general:
            window?.contentView = generalView
        case .adaptive:
            if adaptivePane == nil {
                adaptivePane = AdaptiveSettingsPane(configuration: adaptive, saved: saved) { [weak self] configuration in
                    guard let self else { return }
                    self.adaptive = configuration
                    configuration.store()
                    self.refreshLivePreview()
                }
            }
            window?.contentView = adaptivePane?.view
        case .notifications:
            window?.contentView = notificationsView
        case .history:
            window?.contentView = historyPane.view
        case .batteryHealth:
            window?.contentView = healthPane.view
#if !APP_STORE
        case .experimental:
            window?.contentView = experimentalPane.view
#endif
        }
        window?.setContentSize(Self.contentSize)

        switch pane {
        case .general:
            refreshGeneralControls()
        case .adaptive:
            adaptivePane?.refresh(snapshot: batterySnapshot)
        case .notifications:
            refreshNotificationControls()
        case .history:
            updateHistory()
        case .batteryHealth:
            refreshBatteryHealthIfNeeded()
#if !APP_STORE
        case .experimental:
            experimentalPane.update(visible: buddyVisible, inDock: buddyInDock)
#endif
        }
    }

    @objc private func changeFormat() {
        AppPreferences.indicatorFormat = IndicatorFormat.allCases[formatMenu.indexOfSelectedItem]
        refreshAppearancePreviews()
    }

    private func makeGeneralView() -> NSView {
        openAtLoginCheckbox.font = .systemFont(ofSize: 13)
        configureExamples()
        let previewTools = NSStackView(views: [examplesButton, proofButton])
        previewTools.spacing = 14
        formatMenu.identifier = .init("general.format")
        formatMenu.controlSize = .small
        formatMenu.font = .systemFont(ofSize: 12)
        formatMenu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        formatMenu.cell?.lineBreakMode = .byTruncatingTail
        formatMenu.addItems(withTitles: IndicatorFormat.allCases.map(\.title))
        formatMenu.target = self
        formatMenu.action = #selector(changeFormat)
        formatMenu.setAccessibilityLabel(L10n.tr("Display format"))
        formatMenu.toolTip = L10n.tr("When no estimate is available, the percentage is shown instead.")
        let heading = NSStackView(views: [SettingsVisuals.label("Menu Bar", size: 17, weight: .semibold), formatMenu])
        heading.alignment = .centerY
        let liveTitle = NSStackView(views: [heading, livePreviewStateLabel, previewTools])
        liveTitle.orientation = .vertical
        liveTitle.alignment = .leading
        liveTitle.spacing = 4
        let result = NSStackView(views: [appearancePreview, configurationLabel])
        result.orientation = .vertical
        result.alignment = .centerX
        result.spacing = 0
        configurationLabel.widthAnchor.constraint(equalTo: appearancePreview.widthAnchor).isActive = true
        let previewHeader = NSStackView(views: [liveTitle, NSView(), result])
        previewHeader.alignment = .centerY
        appearancePreview.maximumWidth = 215
        appearancePreview.widthAnchor.constraint(equalToConstant: 215).isActive = true
        let previewHeaderSection = sheetSection([previewHeader, examplesSlot, adaptiveNotice], spacing: 2)
        for slot in [examplesSlot, adaptiveNotice] {
            slot.widthAnchor.constraint(equalTo: previewHeaderSection.widthAnchor).isActive = true
        }
        examplesSlot.show(nil)

        layoutSelector.identifier = .init("general.layout")
        layoutSelector.segmentStyle = .rounded
        for (i, key) in ["Icon on Left", "Icon on Right", "Percentage Only"].enumerated() {
            layoutSelector.setToolTip(L10n.tr(key), forSegment: i)
        }
        showPercentButton.identifier = .init("general.showPercent")
        reverseButton.identifier = .init("general.reverse")
        translucentOutlineButton.identifier = .init("general.translucentOutline")
        weightMenu.identifier = .init("general.digitWeight")
        typefaceMenu.identifier = .init("general.digitStyle")
        designMenu.identifier = .init("general.design")
        contrastMenu.identifier = .init("general.contrast")
        steadyWidthButton.identifier = .init("general.steadyWidth")
        contrastMenu.toolTip = L10n.tr("Follow Increase Contrast or Differentiate Without Color in macOS.")
        visibilityMenu.identifier = .init("general.visibility")
        powerSymbolButton.identifier = .init("general.powerSymbol")
        for (menu, titles) in [(visibilityMenu, PercentageVisibility.allCases.map(\.title)),
                               (textMenu, PercentageTextStyle.allCases.map(\.title)),
                               (typefaceMenu, DigitStyle.allCases.map(\.title)),
                               (weightMenu, PercentageDigitWeight.allCases.map(\.title)),
                               (contrastMenu, BatteryContrastMode.allCases.map(\.title)),
                               (designMenu, BatteryDesign.allCases.map(\.title)),
                               (chargingMenu, ChargingIconStyle.allCases.map(\.title)),
                               (colorMenu, BatteryColorStyle.allCases.map(\.title))] {
            menu.addItems(withTitles: titles)
        }
        colorMenu.item(at: 1)?.toolTip = L10n.tr("Red ≤10% · Yellow ≤20%")
        colorMenu.item(at: 2)?.toolTip = L10n.tr("Low battery + green charging")
        for control: NSControl in [layoutSelector, visibilityMenu, powerSymbolButton, showPercentButton, reverseButton, textMenu, designMenu, chargingMenu, colorMenu,
                                   typefaceMenu, weightMenu, steadyWidthButton, contrastMenu, translucentOutlineButton] {
            control.target = self
            control.action = #selector(changeSheetOption(_:))
        }
        let visibility = SettingsVisuals.row("Show percentage", control: visibilityMenu)
        visibilityRow = visibility
        let layoutSection = SettingsVisuals.card([
            SettingsVisuals.heading("Layout", symbol: "rectangle.split.2x1"),
            SettingsVisuals.row("Icon position", control: layoutSelector), powerSymbolButton,
            visibility, showPercentButton
        ], afterHeading: SettingsVisuals.Space.heading)
        let digitsSection = SettingsVisuals.card([
            SettingsVisuals.heading("Appearance", symbol: "textformat"),
            SettingsVisuals.row("Percentage Text", control: textMenu),
            SettingsVisuals.row("Digit style", control: typefaceMenu),
            SettingsVisuals.row("Digit weight", control: weightMenu), steadyWidthButton
        ], afterHeading: SettingsVisuals.Space.heading)
        layoutSection.identifier = .init("general.layoutGroup")
        digitsSection.identifier = .init("general.digitsGroup")
        let iconSection = SettingsVisuals.card([
            SettingsVisuals.heading("Battery Icon", symbol: "battery.75"),
            SettingsVisuals.row("Battery Design", control: designMenu), translucentOutlineButton, reverseButton,
            SettingsVisuals.row("Charging Icon", control: chargingMenu), SettingsVisuals.row("Battery Color", control: colorMenu),
            SettingsVisuals.row("High-contrast fill", control: contrastMenu)
        ], afterHeading: SettingsVisuals.Space.heading)
        iconSection.identifier = .init("general.iconGroup")
        iconGroup = iconSection
        let hideApple = NSButton(title: L10n.tr("Hide Apple’s Battery…"), target: self, action: #selector(showSystemBatteryHelp))
        hideApple.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)
        hideApple.imagePosition = .imageLeading
        let loginGroup = NSStackView(views: [openAtLoginCheckbox, loginDetailLabel])
        loginGroup.orientation = .vertical
        loginGroup.alignment = .leading
        loginGroup.spacing = 4

        let versionLabel = Self.makeDetailLabel(Self.versionDescription(info: applicationInfo))
        var appRows: [NSView] = [SettingsVisuals.heading("App", symbol: "gearshape"), loginGroup, Self.separator(), versionLabel]
#if !APP_STORE
        var actions = [checkForUpdatesButton]
        if Self.tipURL(info: applicationInfo) != nil {
            let tip = NSButton(title: L10n.tr("Tip the Developer…"), target: self, action: #selector(openTipPage))
            tip.image = NSImage(systemSymbolName: "heart", accessibilityDescription: nil)
            tip.imagePosition = .imageLeading
            actions.insert(tip, at: 0)
        }
        appRows.append(actionRow(actions, spread: actions.count == 2))
#endif
        let setup = NSButton(title: L10n.tr("Set Up Better Battery…"), target: self, action: #selector(showSetup))
        setup.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        setup.imagePosition = .imageLeading
        setup.identifier = .init("general.setup")
        let setupSection = SettingsVisuals.card([
            SettingsVisuals.heading("Menu Bar", symbol: "menubar.rectangle"),
            actionRow([setup, hideApple])
        ], afterHeading: SettingsVisuals.Space.heading)
        let appSection = SettingsVisuals.card(appRows, afterHeading: SettingsVisuals.Space.heading)
        appSection.identifier = .init("general.appGroup")
        setupSection.identifier = .init("general.setupGroup")
        let cards = [layoutSection, digitsSection, iconSection]
        let manual = sheetSection(cards, spacing: SettingsVisuals.Space.section)
        cards.forEach { $0.widthAnchor.constraint(equalTo: manual.widthAnchor).isActive = true }
        manual.identifier = .init("general.manual")
        manualContent = manual
        let header = sheetSection([previewHeaderSection, makeConfigurationSection()], spacing: 4)
        return SettingsVisuals.page([routeSlot, setupSection, appSection], pinnedHeader: header, grouped: true)
    }

    private func actionRow(_ buttons: [NSButton], spread: Bool = false) -> NSStackView {
        let row = NSStackView(views: buttons)
        row.spacing = SettingsVisuals.Space.related
        if row.fittingSize.width + row.spacing > Self.cardWidth {
            row.orientation = .vertical
            row.alignment = .leading
        } else {
            row.alignment = .centerY
            row.insertArrangedSubview(NSView(), at: spread ? 1 : buttons.count)
        }
        return row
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
        configurationLabel.alignment = .center
        configurationLabel.maximumNumberOfLines = 1
        configurationLabel.lineBreakMode = .byTruncatingTail
        configurationLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        deleteButton.bezelStyle = .accessoryBarAction
        deleteButton.toolTip = L10n.tr("Delete")
        saveButton.toolTip = L10n.tr("Save Appearance…")
        saveButton.setAccessibilityLabel(saveButton.toolTip)
        saveButton.identifier = .init("general.save")
        deleteButton.identifier = .init("general.delete")
        let header = NSStackView(views: [routePicker, NSView(), deleteButton, saveButton])
        header.alignment = .centerY
        header.spacing = 10
        routePicker.identifier = .init("general.configurationRoute")
        routePicker.setAccessibilityLabel(L10n.tr("Configurations"))
        routePicker.setAccessibilityHelp(L10n.tr("Choose a suggestion or set up your indicator manually."))
        routePicker.onSelect = { [weak self] _ in self?.showConfigurationRoute() }
        rebuildTable()
        return header
    }

    private var saved = SavedConfiguration.load()
    private lazy var saveButton = NSButton(title: L10n.tr("Save…"), target: self, action: #selector(saveCurrent))
    private lazy var deleteButton = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: L10n.tr("Delete"))!,
                                            target: self, action: #selector(deleteCurrent))

    private func rebuildTable() {
        let choices = saved.map(BatteryAppearancePreset.saved) + BatteryAppearancePreset.allCases
        presetButtons = choices.map { preset in
            let button = SettingsPresetButton(preset: preset)
            button.onSelect = { [weak self] in self?.applyConfiguration(preset) }
            return button
        }
        var rows: [NSView] = [SettingsPresetButton.makeComparisonHeader(saved: !saved.isEmpty)]
        for (index, button) in presetButtons.enumerated() {
            if index == saved.count && index > 0 {
                rows.append(Self.separator())
                rows.append(SettingsPresetButton.makeComparisonHeader())
            }
            rows.append(button)
        }
        let table = NSStackView(views: rows)
        table.identifier = .init("general.comparisonTable")
        table.orientation = .vertical
        table.alignment = .leading
        table.spacing = 0
        table.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true }
        tableContent = SettingsVisuals.card([table], spacing: 0, verticalInset: 4)
        tableContent?.identifier = .init("general.comparisonPanel")
        showConfigurationRoute()
    }

    private func updateSaved(_ configurations: [SavedConfiguration]) {
        saved = configurations
        SavedConfiguration.store(saved)
        adaptivePane = nil
        let previous = adaptive
        adaptive.removeDeletedPresets(keeping: saved)
        if adaptive != previous { adaptive.store() }
        routePicker.selectedIndex = 0
        rebuildTable()
        refreshAppearancePreviews()
    }

    private weak var confirmSave: NSButton?

    @objc private func saveCurrent() {
        guard let window else { return }
        let recipe = BatteryPreviewAppearance.current
        let alert = NSAlert()
        alert.messageText = L10n.tr("Save Appearance…")
        alert.informativeText = L10n.tr("Choose a unique name (up to 32 characters).")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
        field.delegate = self
        field.setAccessibilityLabel(L10n.tr("Configurations"))
        alert.accessoryView = field
        confirmSave = alert.addButton(withTitle: L10n.tr("Save"))
        confirmSave?.isEnabled = false
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn,
                  let name = SavedConfiguration.uniqueName(field.stringValue, existing: self.saved) else { return }
            self.updateSaved([SavedConfiguration(name: name, appearance: recipe)] + self.saved)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        confirmSave?.isEnabled = SavedConfiguration.uniqueName(field.stringValue, existing: saved) != nil
    }

    @objc private func deleteCurrent() {
        guard let window, let match = saved.first(where: { $0.appearance == .current }) else { return }
        let alert = NSAlert()
        alert.messageText = L10n.tr("Delete “%@”?", match.name)
        alert.addButton(withTitle: L10n.tr("Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            self.updateSaved(self.saved.filter { $0 != match })
        }
    }

    private func applyConfiguration(_ preset: BatteryAppearancePreset) {
        AppPreferences.applyAppearance(preset.resolved(for: .current))
        refreshAppearancePreviews()
    }

    private func showConfigurationRoute() {
        routeSlot.show(routePicker.selectedIndex == 1 ? manualContent : tableContent)
        guard let scroll = routeSlot.enclosingScrollView else { return }
        refreshGeneralControls()
        window?.contentView?.layoutSubtreeIfNeeded()
        scroll.documentView?.scroll(.zero)
        window?.recalculateKeyViewLoop()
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

    private func refreshExamples() {
        let base = AppPreferences.baseIndicator
        for preview in examplePreviews {
            preview.maximumWidth = 96
            preview.show(base, snapshot: preview.snapshot, at: readingDate)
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
            if expanded { refreshExamples() }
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
        case visibilityMenu: appearance.visibility = PercentageVisibility.allCases[visibilityMenu.indexOfSelectedItem]
        case powerSymbolButton: appearance.powerSymbol = powerSymbolButton.state == .on
        case showPercentButton: appearance.hidesPercentSymbol = showPercentButton.state != .on
        case reverseButton: appearance.reversed = reverseButton.state == .on
        case translucentOutlineButton: appearance.translucentOutline = translucentOutlineButton.state == .on ? true : nil
        case textMenu: appearance.textStyle = PercentageTextStyle.allCases[textMenu.indexOfSelectedItem]
        case typefaceMenu: appearance.digitStyle = DigitStyle.allCases[typefaceMenu.indexOfSelectedItem]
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

    @objc private func showSetup() { onShowSetup?() }

    @objc private func showSystemBatteryHelp() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("Hide Apple’s Battery")
        alert.informativeText = Self.systemBatteryGuidance
        alert.addButton(withTitle: L10n.tr("OK"))
        alert.addButton(withTitle: L10n.tr("Open Menu Bar Settings"))
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(Self.menuBarSettingsURL)
            }
        }
    }

    @objc private func showLowBatteryHelp() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("Low Battery Alerts")
        alert.informativeText = L10n.tr("5% → 4% → 3% → 2% → 1%\nOne warning updates as the battery drops. Dismiss it to stop quiet updates, or plug in to clear it. Sound plays only at selected levels; 1% has its own tone.\n\nFor an onscreen alert that stays until dismissed, choose Alerts/Persistent in macOS notification settings. This applies to all Better Battery notifications. Sound and banners follow your notification and Focus settings.")
        if AppPreferences.autoClearNotifications {
            alert.informativeText = L10n.tr("Alerts clear after 10 seconds, including the 5% warning. Selected levels still alert you.")
        }
        alert.addButton(withTitle: L10n.tr("OK"))
        if let window { alert.beginSheetModal(for: window) }
    }

    @objc private func toggleAutoClear(_ sender: NSButton) {
        AppPreferences.autoClearNotifications = sender.state == .on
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
                let context = L10n.tr(charging ? "Battery Charging" : "Battery Draining")
                button.setAccessibilityLabel(context + ", " + button.title)
                if charging { chargingNotificationThresholdCheckboxes[level] = button }
                else { dischargingNotificationThresholdCheckboxes[level] = button }
                return button
            }
            // Use a single line unless localized labels need a second row.
            let gap = SettingsVisuals.Space.related
            let widest = buttons.map(\.intrinsicContentSize.width).max() ?? 0
            let columns = CGFloat(buttons.count) * (widest + gap) - gap <= Self.cardWidth ? buttons.count : 3
            let rows = stride(from: 0, to: buttons.count, by: columns).map { start in
                let row = NSStackView(views: Array(buttons[start..<min(start + columns, buttons.count)]))
                row.orientation = .horizontal
                row.distribution = .fillEqually
                row.spacing = gap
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
            let levels = thresholds(charging: charging)
            let custom = charging ? chargingCustomStack : drainingCustomStack
            let heading = SettingsVisuals.heading(charging ? "Battery Charging" : "Battery Draining",
                symbol: charging ? "arrow.up.circle.fill" : "arrow.down.circle.fill",
                color: charging ? .systemGreen : .systemOrange)
            return SettingsVisuals.card([heading, levels, custom], spacing: SettingsVisuals.Space.related,
                                        afterHeading: SettingsVisuals.Space.heading)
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
        let settingsButton = notificationSettings
        let helpButton = NSButton(title: L10n.tr("About Low Battery Alerts…"), target: self, action: #selector(showLowBatteryHelp))
        helpButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        helpButton.imagePosition = .imageLeading
        let deliveryActions = actionRow([testButton, settingsButton])
        testButton.setContentHuggingPriority(.required, for: .horizontal)
        settingsButton.setContentHuggingPriority(.required, for: .horizontal)
        let autoClear = NSButton(checkboxWithTitle: L10n.tr("Clear alerts from Notification Center after 10 seconds"),
                                 target: self, action: #selector(toggleAutoClear(_:)))
        autoClear.identifier = .init("alerts.autoClear")
        autoClear.state = AppPreferences.autoClearNotifications ? .on : .off
        autoClear.toolTip = L10n.tr("Alerts clear after 10 seconds, including the 5% warning. Selected levels still alert you.")
        let deliveryControls = NSStackView(views: [autoClear, deliveryActions, notificationStatusSlot])
        deliveryControls.orientation = .vertical
        deliveryControls.alignment = .leading
        deliveryControls.spacing = 4
        deliveryControls.setCustomSpacing(SettingsVisuals.Space.related, after: autoClear)
        deliveryActions.widthAnchor.constraint(equalTo: deliveryControls.widthAnchor).isActive = true
        notificationStatusSlot.widthAnchor.constraint(equalTo: deliveryControls.widthAnchor).isActive = true
        notificationStatusSlot.show(nil)
        let disclosure = moreAlerts
        updateMoreAlertsTitle()
        disclosure.identifier = .init("alerts.disclosure")
        disclosure.isBordered = false
        disclosure.font = .systemFont(ofSize: 13, weight: .medium)
        disclosure.imagePosition = .imageLeading
        disclosure.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
        disclosure.contentTintColor = .labelColor
        disclosure.setAccessibilityExpanded(false)
        alertOptionsSlot.show(nil)
        let footer = sheetSection([actionRow([disclosure, helpButton], spread: true), alertOptionsSlot], spacing: 0)
        alertOptionsSlot.widthAnchor.constraint(equalTo: footer.widthAnchor).isActive = true
        let delivery = SettingsVisuals.card([
            SettingsVisuals.heading("Sound & Delivery", symbol: "speaker.wave.2"),
            makeToneControls(), deliveryControls, Self.separator(), footer
        ], spacing: SettingsVisuals.Space.related)
        permissionSlot.show(nil)
        oneTimeSlot.show(nil)
        let header = sheetSection([permissionSlot, oneTimeSlot], spacing: 0)
        for slot in [permissionSlot, oneTimeSlot] {
            slot.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        }
        return SettingsVisuals.page([draining, charging, delivery], pinnedHeader: header)
    }

    private func updateMoreAlertsTitle() {
        let options = BatteryAlertOptions.load()
        let count = [options.disconnect, options.slowCharge, options.minutes > 0, options.repeatLow].filter { $0 }.count
        moreAlerts.title = L10n.tr("More alerts") + (count == 0 ? "" : " (\(count))")
    }

    @objc private func cancelOneTime() { onCancelOneTime?() }

    private func updateOneTimeChoices() {
        guard let snapshot = batterySnapshot, let range = OneTimeBatteryAlert.availableLevels(for: snapshot) else {
            let reason: String
            if let batterySnapshot {
                reason = batterySnapshot.isConnectedToPower
                    ? L10n.tr("Fully charged. Unplug to set a low battery alert.")
                    : L10n.tr("Plug in to set a charging alert.")
            } else {
                reason = L10n.tr("Battery information unavailable")
            }
            oneTimeHint.stringValue = L10n.tr("One-Time Alert") + " · " + reason
            oneTimeChoices.show(oneTimeHint)
            return
        }

        let charging = snapshot.isConnectedToPower
        let active = notificationManager?.oneTimeAlert
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: L10n.tr("Set Alert"), action: nil, keyEquivalent: "")
        menu.addItem(.sectionHeader(title: L10n.tr(charging
            ? "Notify when the level rises to:" : "Notify when the level falls to:")))
        var levels = (charging ? [80, 90, 100] : [20, 10, 5]).filter(range.contains)
        if let active, active.isApplicable(to: snapshot), range.contains(active.threshold), !levels.contains(active.threshold) {
            levels.append(active.threshold)
            levels.sort(by: charging ? (<) : (>))
        }
        for level in levels {
            let title = level == 100 ? L10n.tr("Full Charge") : L10n.percentage(level)
            let item = menu.addItem(withTitle: title, action: #selector(chooseOneTime(_:)), keyEquivalent: "")
            item.representedObject = OneTimeBatteryAlert(threshold: level, snapshot: snapshot)
            item.target = self
            item.state = level == active?.threshold ? .on : .off
        }
        if levels.count < range.count {
            menu.addItem(withTitle: L10n.tr("Custom") + "…", action: #selector(customOneTime),
                         keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L10n.tr(charging ? "Until you unplug or quit Better Battery."
            : "Until you plug in or quit Better Battery.")))
        oneTimeButton.menu = menu
        oneTimeChoices.show(oneTimePickerRow)
    }

    @objc private func chooseOneTime(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? OneTimeBatteryAlert,
              let current = batterySnapshot, target.isApplicable(to: current), !target.reached(current) else { return }
        onSetOneTime?(target)
    }

    @objc private func customOneTime() {
        guard let window, let snapshot = batterySnapshot, let range = OneTimeBatteryAlert.availableLevels(for: snapshot) else { return }
        let picker = OneTimeLevelPicker(range: range,
            preferred: notificationManager?.oneTimeAlert?.threshold ?? (snapshot.isConnectedToPower ? 80 : 20))
        let panel = NSAlert()
        panel.messageText = L10n.tr("One-Time Alert")
        panel.informativeText = L10n.tr(snapshot.isConnectedToPower
            ? "Notify when the level rises to:" : "Notify when the level falls to:")
        panel.accessoryView = picker
        panel.addButton(withTitle: L10n.tr("Set Alert"))
        panel.addButton(withTitle: L10n.tr("Cancel"))
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, let current = batterySnapshot,
                  current.isConnectedToPower == snapshot.isConnectedToPower,
                  let target = OneTimeBatteryAlert(threshold: picker.level, snapshot: current) else { return }
            onSetOneTime?(target)
        }
    }

    @objc private func toggleAlertOptions(_ sender: NSButton) {
        let expanded = alertOptionsSlot.subviews.isEmpty
        sender.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.forward", accessibilityDescription: nil)
        sender.setAccessibilityExpanded(expanded)
        alertOptionsSlot.show(expanded ? alertControls : nil)
        if expanded { updateOneTimeChoices() }
        window?.contentView?.layoutSubtreeIfNeeded()
        if expanded, let footer = alertOptionsSlot.superview {
            footer.scrollToVisible(footer.bounds)
        }
    }

    private func makeToneControls() -> NSView {
        let tones = BatteryTonePreferences.load()
        toneStyle.addItems(withTitles: [L10n.tr("Prominent"), L10n.tr("Subtle")])
        toneStyle.selectItem(at: tones.subtle ? 1 : 0)
        toneStyle.identifier = .init("alerts.style")
        toneVolume.identifier = .init("alerts.volume")
        for control in [toneVolume, toneStyle] as [NSControl] {
            control.target = self
            control.action = #selector(changeAlertOption(_:))
        }
        toneVolume.integerValue = tones.volume
        toneVolume.isContinuous = true
        toneVolume.trackFillColor = .systemGreen
        toneVolume.widthAnchor.constraint(equalToConstant: 200).isActive = true
        toneVolume.setAccessibilityLabel(L10n.tr("Alert volume"))
        toneVolume.toolTip = L10n.tr("Volume is relative to the Mac’s sound level. Notification and Focus settings still apply.")
        volumeIcon.contentTintColor = .secondaryLabelColor
        volumeIcon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        volumeIcon.setAccessibilityElement(false)
        volumeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        volumeLabel.alignment = .right
        volumeLabel.setAccessibilityElement(false)
        volumeLabel.widthAnchor.constraint(equalToConstant: 46).isActive = true
        updateVolumeIndicator(tones.volume)
        let volume = NSStackView(views: [volumeIcon, toneVolume, volumeLabel])
        volume.alignment = .centerY
        volume.spacing = 6
        return sheetSection([
            SettingsVisuals.row("Alert volume", control: volume),
            SettingsVisuals.row("Tone style", control: toneStyle)
        ], spacing: SettingsVisuals.Space.related)
    }

    private func updateVolumeIndicator(_ level: Int) {
        let symbol: String
        switch level {
        case 0: symbol = "speaker.slash.fill"
        case 1...33: symbol = "speaker.wave.1.fill"
        case 34...66: symbol = "speaker.wave.2.fill"
        default: symbol = "speaker.wave.3.fill"
        }
        volumeIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        volumeLabel.stringValue = L10n.percentage(level)
        toneVolume.setAccessibilityValueDescription(volumeLabel.stringValue)
    }

    private func makeAlertControls() -> NSStackView {
        let alerts = BatteryAlertOptions.load()
        timeWarning.addItems(withTitles: BatteryAlertOptions.timeChoices.map { $0 == 0 ? L10n.tr("Off") : L10n.tr("%d min", $0) })
        timeWarning.selectItem(at: BatteryAlertOptions.timeChoices.firstIndex(of: alerts.minutes) ?? 0)
        disconnectWarning.state = alerts.disconnect ? .on : .off
        slowWarning.state = alerts.slowCharge ? .on : .off
        repeatWarning.state = alerts.repeatLow ? .on : .off
        let controls: [(NSControl, String)] = [(timeWarning, "time"),
            (disconnectWarning, "disconnect"), (slowWarning, "slow"), (repeatWarning, "repeat")]
        for (control, name) in controls {
            control.identifier = .init("alerts." + name)
            control.target = self
            control.action = #selector(changeAlertOption(_:))
        }
        let slowNote = SettingsVisuals.label("While charging below 80%: less than 5% gained in 30 minutes.", size: 11, secondary: true)
        let repeatNote = SettingsVisuals.label("At 5% or less, remind me about every 5 minutes until I plug in.", size: 11, secondary: true)
        oneTimeButton.identifier = .init("alerts.oneTimePicker")
        oneTimeButton.setAccessibilityLabel(L10n.tr("One-Time Alert"))
        oneTimeHint.identifier = .init("alerts.oneTimeHint")
        oneTimeHint.font = .systemFont(ofSize: 12)
        oneTimeHint.textColor = .secondaryLabelColor
        let stack = sheetSection([
            Self.separator(), oneTimeChoices, SettingsVisuals.row("Time left", control: timeWarning),
            disconnectWarning, slowWarning, slowNote, repeatWarning, repeatNote
        ], spacing: 9)
        stack.edgeInsets = .init(top: 12, left: 0, bottom: 2, right: 0)
        oneTimeChoices.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        for note in [slowNote, repeatNote] {
            note.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        stack.setCustomSpacing(2, after: slowWarning)
        stack.setCustomSpacing(2, after: repeatWarning)
        return stack
    }

    @objc private func changeAlertOption(_ sender: NSControl) {
        if sender === toneVolume || sender === toneStyle {
            let tones = BatteryTonePreferences(volume: Int(toneVolume.doubleValue.rounded()), subtle: toneStyle.indexOfSelectedItem == 1)
            guard tones != BatteryTonePreferences.load() else { return }
            updateVolumeIndicator(tones.volume)
            tones.store()
        } else {
            BatteryAlertOptions(disconnect: disconnectWarning.state == .on, slowCharge: slowWarning.state == .on,
                                minutes: BatteryAlertOptions.timeChoices[timeWarning.indexOfSelectedItem],
                                repeatLow: repeatWarning.state == .on).store()
            updateMoreAlertsTitle()
            refreshNotificationAuthorizationStatus()
        }
    }

    private func configureCustomRows(charging: Bool) {
        let stack = charging ? chargingCustomStack : drainingCustomStack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        let direction: BatteryNotificationDirection = charging ? .charging : .discharging
        let levels = AppPreferences.notificationLevels(direction)
        let presets = charging ? AppPreferences.chargingNotificationPresets : AppPreferences.dischargingNotificationPresets
        for level in levels.subtracting(presets).sorted() {
            appendCustomRow(direction, level: level, enabled: true)
        }
        updateCustomPlaceholder(direction)
    }

    private func customRows(_ direction: BatteryNotificationDirection) -> [CustomBatteryAlertRow] {
        let stack = direction == .charging ? chargingCustomStack : drainingCustomStack
        return stack.arrangedSubviews.compactMap { $0 as? CustomBatteryAlertRow }
    }

    private func appendCustomRow(_ direction: BatteryNotificationDirection, level: Int, enabled: Bool) {
        let stack = direction == .charging ? chargingCustomStack : drainingCustomStack
        let row = CustomBatteryAlertRow(level: level, enabled: enabled, direction: direction)
        row.unavailableLevels = { [weak self, weak row] in
            guard let self else { return [] }
            let buttons = direction == .charging ? self.chargingNotificationThresholdCheckboxes : self.dischargingNotificationThresholdCheckboxes
            let selected = buttons.compactMap { $0.value.state == .on ? $0.key : nil }
            return Set(self.customRows(direction).filter { $0 !== row && $0.isEnabled }.map(\.level)).union(selected)
        }
        row.onChange = { [weak self] in self?.saveLevels(direction) }
        stack.addArrangedSubview(row)
    }

    private func updateCustomPlaceholder(_ direction: BatteryNotificationDirection) {
        let rows = customRows(direction)
        let presets = direction == .charging ? AppPreferences.chargingNotificationPresets : AppPreferences.dischargingNotificationPresets
        let used = Set(rows.filter(\.isEnabled).map(\.level)).union(presets)
        let next = direction.nextLevel(excluding: used)
        let inactive = rows.filter { !$0.isEnabled }
        for row in inactive.dropLast() { row.removeFromSuperview() }
        guard let next else {
            inactive.last?.removeFromSuperview()
            return
        }
        if let placeholder = inactive.last {
            placeholder.setLevel(next)
        } else {
            appendCustomRow(direction, level: next, enabled: false)
        }
    }

    private func saveLevels(_ direction: BatteryNotificationDirection) {
        let buttons = direction == .charging ? chargingNotificationThresholdCheckboxes : dischargingNotificationThresholdCheckboxes
        // A custom value matching a preset belongs to its existing checkbox.
        // Unchecking that box must really turn off the alert.
        let rows = customRows(direction).filter(\.isEnabled)
        var levels = Set(buttons.compactMap { $0.value.state == .on ? $0.key : nil })
        for row in rows {
            levels.insert(row.level)
            if let button = buttons[row.level] {
                button.state = .on
                row.removeFromSuperview()
            }
        }
        AppPreferences.setNotificationLevels(levels, for: direction)
        updateCustomPlaceholder(direction)
        refreshNotificationAuthorizationStatus()
    }

    @objc private func testNotification(_ sender: NSMenuItem) {
        guard let filename = sender.representedObject as? String,
              let sound = BatteryNotificationSound(rawValue: filename) else { return }
        notificationManager?.sendTestNotification(sound: sound) { [weak self] message in
            self?.refreshNotificationAuthorizationStatus(feedback: message)
        }
    }

    @objc private func openNotificationSettings() {
        NSWorkspace.shared.open(Self.notificationSettingsURL)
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

    func refreshNotificationControls() {
        presentOneTimeAlert(notificationManager?.oneTimeAlert)
        for direction in [BatteryNotificationDirection.discharging, .charging] {
            let levels = AppPreferences.notificationLevels(direction)
            let buttons = direction == .charging ? chargingNotificationThresholdCheckboxes : dischargingNotificationThresholdCheckboxes
            for (level, button) in buttons { button.state = levels.contains(level) ? .on : .off }
        }
        refreshNotificationAuthorizationStatus()
    }

    func presentOneTimeAlert(_ alert: OneTimeBatteryAlert?) {
        if !alertOptionsSlot.subviews.isEmpty { updateOneTimeChoices() }
        guard let alert else {
            oneTimeSlot.show(nil)
            return
        }
        let direction = L10n.tr(alert.direction == .charging ? "Battery Charging" : "Battery Draining")
        oneTimeLabel.stringValue = [L10n.tr("One-Time Alert"), direction, L10n.percentage(alert.threshold)].joined(separator: " · ")
        oneTimeSlot.show(oneTimeRow)
    }

    private func showNotificationStatus(_ message: String) {
        notificationStatusLabel.stringValue = message
        notificationStatusSlot.show(message.isEmpty ? nil : notificationStatusLabel)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if window?.toolbar?.selectedItemIdentifier == BetterBatterySettingsPane.notifications.toolbarIdentifier {
            refreshNotificationAuthorizationStatus()
        }
    }

    private func refreshNotificationAuthorizationStatus(feedback: String? = nil) {
        permissionRequestID += 1
        let request = permissionRequestID
        notificationManager?.authorizationStatus { [weak self] status in
            guard let self, request == self.permissionRequestID else { return }
            self.presentAuthorization(status, feedback: feedback)
        }
    }

    func presentAuthorization(_ status: UNAuthorizationStatus, feedback: String? = nil) {
        let message: String
        let selected = AppPreferences.hasAnyNotificationThreshold || BatteryAlertOptions.load().enabled
            || notificationManager?.oneTimeAlert != nil
        switch status {
        case .authorized, .provisional, .ephemeral:
            message = selected
                ? L10n.tr("Notifications are enabled.")
                : L10n.tr("Notifications are off until you choose a battery level.")
        case .denied:
            message = L10n.tr("Notifications are disabled in System Settings.")
        case .notDetermined:
            message = selected ? L10n.tr("Your selected alerts are off until you allow notifications.")
                : L10n.tr("Notifications are off until you choose a battery level.")
        @unknown default:
            message = L10n.tr("Notification permission is unavailable.")
        }
        let needsPermission = status == .notDetermined || status == .denied
        notificationSettings.isHidden = needsPermission
        if needsPermission {
            permissionLabel.stringValue = message
            enableButton.title = status == .denied ? L10n.tr("Open Notification Settings") : L10n.tr("Enable Notifications")
            enableButton.action = status == .denied ? #selector(openNotificationSettings) : #selector(enableNotifications)
        }
        permissionSlot.show(needsPermission ? permissionBanner : nil)
        showNotificationStatus(feedback ?? (needsPermission ? "" : message))
    }

    @objc private func testLowBatteryWarning(_ sender: NSMenuItem) {
        notificationManager?.sendLowBatteryPreview(percentage: sender.tag) { [weak self] message in
            self?.refreshNotificationAuthorizationStatus(feedback: message)
        }
    }

    @objc private func enableNotifications() {
        enableButton.isEnabled = false
        notificationManager?.requestAuthorization { [weak self] _ in
            self?.enableButton.isEnabled = true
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

    @objc private func toggleDischargingNotificationThreshold(_ sender: NSButton) {
        saveLevels(.discharging)
    }

    @objc private func toggleChargingNotificationThreshold(_ sender: NSButton) {
        saveLevels(.charging)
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

    @objc private func selectAdaptivePane() {
        selectPane(.adaptive)
    }

    @objc private func selectNotificationsPane() {
        selectPane(.notifications)
    }

    @objc private func selectHistoryPane() {
        selectPane(.history)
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
        case .adaptive:
            item.action = #selector(selectAdaptivePane)
        case .notifications:
            item.action = #selector(selectNotificationsPane)
        case .history:
            item.action = #selector(selectHistoryPane)
        case .batteryHealth:
            item.action = #selector(selectBatteryHealthPane)
#if !APP_STORE
        case .experimental:
            item.action = #selector(selectExperimentalPane)
#endif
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
