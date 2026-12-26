import AppKit
import IOKit.ps
#if !APP_STORE
import Sparkle
#endif

private func batteryPowerSourceDidChange(_ context: UnsafeMutableRawPointer?) {
    guard let context else {
        return
    }

    let controller = Unmanaged<BatteryStatusController>
        .fromOpaque(context)
        .takeUnretainedValue()

    DispatchQueue.main.async {
        controller.handlePowerSourceChange()
    }
}

private struct StatusPresentation: Equatable {
    let percentage: Int?
    let connected: Bool?
    let charging: Bool?
    let full: Bool?
    let configuration: IndicatorConfiguration
    let title: String
    let highContrast: Bool
}

@MainActor
final class BatteryStatusController: NSObject, NSMenuDelegate {
    static let statusItemAutosaveName = "BetterBatteryStatusItem"
    static let standardSafetyRefreshInterval: TimeInterval = 5 * 60
    static let fullyChargedSafetyRefreshInterval: TimeInterval = 15 * 60
    static let menuRefreshFreshnessInterval: TimeInterval = 5

    static let percentageFont = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
        weight: .regular
    )
    static let percentageBatteryAlignmentOffset: CGFloat = -0.75
    static let systemBatterySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Battery-Settings.extension"
    )!

    static func percentageFont(for style: PercentageTextStyle, weight: PercentageDigitWeight = .regular,
                               digitStyle: DigitStyle = .system, scale: CGFloat = 1) -> NSFont {
        let nativeWeight: NSFont.Weight = switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }
        let adjustment: CGFloat = switch style {
        case .compact: -1
        case .readable: 0
        case .large: 2
        }
        let size = (percentageFont.pointSize + adjustment) * scale
        let standard = NSFont.monospacedDigitSystemFont(ofSize: size, weight: nativeWeight)
        switch digitStyle {
        case .system: return standard
        case .monospaced: return .monospacedSystemFont(ofSize: size, weight: nativeWeight)
        case .rounded:
            guard let descriptor = standard.fontDescriptor.withDesign(.rounded) else { return standard }
            return NSFont(descriptor: descriptor, size: size) ?? standard
        }
    }

    static func percentageBaselineOffset(for style: PercentageTextStyle, weight: PercentageDigitWeight = .regular) -> CGFloat {
        guard style == .compact else { return percentageBatteryAlignmentOffset }
        let font = percentageFont(for: style, weight: weight)
        // Smaller text would otherwise be vertically recentered, raising its
        // baseline. Keep the natural menu-bar font baseline instead.
        return (font.ascender + font.descender - percentageFont.ascender - percentageFont.descender) / 2
    }

    private let reader = BatteryReader()
#if !APP_STORE
    private let updaterController: SPUStandardUpdaterController?
#endif
    private lazy var batteryHealthCache = BatteryHealthCache()
    private let notificationManager = BatteryNotificationManager()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let summaryItem = NSMenuItem(title: L10n.tr("Reading Battery…"), action: nil, keyEquivalent: "")
    private var usage = BatteryUsageJournal(defaults: .standard)
    private var timer: Timer?
    private var timerInterval: TimeInterval?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var settingsWindowController: SettingsWindowController?
    private var setupController: BatterySetupController?
    private var latestSnapshot: BatterySnapshot?
    private var alertRequest = UUID()
    private var readingDate = Date()
    private var adaptive = AdaptiveConfiguration.load()
    private var lastStatusPresentation: StatusPresentation?
    private var lastSuccessfulRefreshUptime: TimeInterval?

#if APP_STORE
    override init() {
        super.init()
    }
#else
    init(updaterController: SPUStandardUpdaterController? = nil) {
        self.updaterController = updaterController
        super.init()
    }
#endif

    func start() {
        notificationManager.start()
        configureStatusItem()
        configurePowerSourceNotifications()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemWillSleep),
            name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensDidSleep),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensDidWake),
            name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(willTerminate),
            name: NSApplication.willTerminateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerModeChanged),
            name: .NSProcessInfoPowerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(displayModeDidChange),
            name: AppPreferences.displayModeDidChangeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityDisplayOptionsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        refresh()
    }

    private func configurePowerSourceNotifications() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource(
            batteryPowerSourceDidChange,
            context
        )?.takeRetainedValue() else {
            return
        }

        powerSourceRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func configureStatusItem() {
        statusItem.autosaveName = Self.statusItemAutosaveName

        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.alignment = .center
            button.font = Self.percentageFont
            button.cell?.wraps = false
            button.cell?.usesSingleLineMode = true
            button.cell?.lineBreakMode = .byClipping
        }

        let menu = Self.makeMenu(summaryItem: summaryItem, target: self)
        menu.delegate = self
        statusItem.menu = menu
    }

    static func makeMenu(summaryItem: NSMenuItem, target: AnyObject) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        summaryItem.isEnabled = false
        menu.addItem(summaryItem)
        menu.addItem(.separator())
        let appearanceItem = NSMenuItem(title: L10n.tr("Appearance"), action: nil, keyEquivalent: "")
        appearanceItem.identifier = .init("battery.appearance")
        appearanceItem.submenu = NSMenu(title: appearanceItem.title)
        menu.addItem(appearanceItem)
        let alert = NSMenuItem(title: L10n.tr("One-Time Alert"), action: nil, keyEquivalent: "")
        alert.identifier = .init("battery.oneTime")
        alert.submenu = NSMenu(title: alert.title)
        menu.addItem(alert)
        let historyItem = NSMenuItem(title: L10n.tr("Battery History…"), action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = target
        menu.addItem(historyItem)
        let settingsItem = NSMenuItem(
            title: L10n.tr("Settings…"),
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = target
        settingsItem.keyEquivalentModifierMask = .command
        Self.removeImages(from: settingsItem)
        menu.addItem(settingsItem)

        let batterySettingsItem = NSMenuItem(
            title: L10n.tr("Battery System Settings…"),
            action: #selector(openSystemBatterySettings),
            keyEquivalent: ""
        )
        batterySettingsItem.target = target
        menu.addItem(batterySettingsItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.tr("Quit Better Battery"),
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = target
        menu.addItem(quitItem)

        return menu
    }

    static func populateAppearanceMenu(_ menu: NSMenu, saved: [SavedConfiguration], adaptive: Bool,
                                       current: BatteryPreviewAppearance, target: AnyObject) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let automatic = menu.addItem(withTitle: L10n.tr("Adaptive"), action: #selector(toggleAdaptive), keyEquivalent: "")
        automatic.target = target
        automatic.state = adaptive ? .on : .off
        let presets = saved.map(BatteryAppearancePreset.saved) + BatteryAppearancePreset.allCases
        var selected = adaptive
        for (index, preset) in presets.enumerated() {
            if index == 0 || index == saved.count { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: preset.title, action: #selector(selectAppearance(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = preset
            if !selected, preset.resolved(for: current) == current {
                item.state = .on
                selected = true
            }
        }
    }

    static func populateAlertMenu(_ item: NSMenuItem, snapshot: BatterySnapshot?,
                                  active: OneTimeBatteryAlert?, target: AnyObject) {
        guard let menu = item.submenu else { return }
        menu.removeAllItems()
        menu.autoenablesItems = false
        item.title = L10n.tr("One-Time Alert") + (active.map { " · " + L10n.percentage($0.threshold) } ?? "")
        let range = snapshot.flatMap(OneTimeBatteryAlert.availableLevels(for:))
        item.isEnabled = range != nil || active != nil
        if let range, let snapshot {
            let charging = snapshot.isConnectedToPower
            menu.addItem(.sectionHeader(title: L10n.tr(charging
                ? "Notify when the level rises to:" : "Notify when the level falls to:")))
            var levels = (charging ? [80, 90, 100] : [20, 10, 5]).filter(range.contains)
            if let active, !levels.contains(active.threshold), range.contains(active.threshold) {
                levels.append(active.threshold)
                levels.sort(by: charging ? (<) : (>))
            }
            for level in levels {
                let title = level == 100 ? L10n.tr("Full Charge") : L10n.percentage(level)
                let option = menu.addItem(withTitle: title, action: #selector(setOneTime(_:)), keyEquivalent: "")
                option.representedObject = OneTimeBatteryAlert(threshold: level, snapshot: snapshot)
                option.target = target
                option.state = level == active?.threshold ? .on : .off
            }
            if levels.count < range.count {
                let custom = menu.addItem(withTitle: L10n.tr("Custom") + "…", action: #selector(setOneTime(_:)), keyEquivalent: "")
                custom.representedObject = snapshot
                custom.target = target
            }
        }
        if active != nil {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(withTitle: L10n.tr("Cancel Alert"), action: #selector(cancelOneTime),
                         keyEquivalent: "").target = target
        }
        if item.isEnabled, let charging = active.map({ $0.direction == .charging }) ?? snapshot?.isConnectedToPower {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: L10n.tr(charging ? "Until you unplug or quit Better Battery."
                : "Until you plug in or quit Better Battery.")))
        }
    }

    @objc private func cancelOneTime() {
        alertRequest = UUID()
        notificationManager.oneTimeAlert = nil
        settingsWindowController?.refreshNotificationControls()
    }

    @objc private func setOneTime(_ sender: NSMenuItem) {
        let request = UUID()
        alertRequest = request
        var target = sender.representedObject as? OneTimeBatteryAlert
        if let snapshot = sender.representedObject as? BatterySnapshot,
           let range = OneTimeBatteryAlert.availableLevels(for: snapshot) {
            let picker = OneTimeLevelPicker(range: range,
                preferred: notificationManager.oneTimeAlert?.threshold ?? (snapshot.isConnectedToPower ? 80 : 20))
            let panel = NSAlert()
            panel.messageText = L10n.tr("One-Time Alert")
            panel.informativeText = L10n.tr(snapshot.isConnectedToPower
                ? "Notify when the level rises to:" : "Notify when the level falls to:")
            panel.accessoryView = picker
            panel.addButton(withTitle: L10n.tr("Set Alert"))
            panel.addButton(withTitle: L10n.tr("Cancel"))
            NSApp.activate()
            guard panel.runModal() == .alertFirstButtonReturn else { return }
            target = OneTimeBatteryAlert(threshold: picker.level, snapshot: snapshot)
        }
        guard let target, request == alertRequest else { return }
        notificationManager.requestAuthorization { [weak self] granted in
            guard let self, request == self.alertRequest else { return }
            guard granted else {
                self.openPane(.notifications)
                return
            }
            guard let current = self.latestSnapshot, target.isApplicable(to: current),
                  !target.reached(current) else { return }
            self.notificationManager.oneTimeAlert = target
            self.settingsWindowController?.refreshNotificationControls()
        }
    }

    @objc private func toggleAdaptive() {
        adaptive.enabled.toggle()
        adaptive.store()
        settingsWindowController?.syncMenuSelection(adaptive)
    }

    @objc private func selectAppearance(_ sender: NSMenuItem) {
        guard let preset = sender.representedObject as? BatteryAppearancePreset else { return }
        AppPreferences.applyAppearance(preset.resolved(for: .current))
        if adaptive.enabled { toggleAdaptive() }
        else { settingsWindowController?.refreshAppearancePreviews() }
    }

    nonisolated static func percentageTitle(
        percentage: Int,
        hidesPercentSymbol: Bool
    ) -> String {
        L10n.percentage(percentage, hidesPercentSymbol: hidesPercentSymbol)
    }

    static func attributedPercentageTitle(
        _ title: String,
        style: PercentageTextStyle = .readable,
        weight: PercentageDigitWeight = .regular,
        digitStyle: DigitStyle = .system,
        steadyWidth: Bool = false,
        position: PercentagePosition = .rightOfBattery,
        percentageOnly: Bool = false,
        scale: CGFloat = 1
    ) -> NSAttributedString {
        // SF Mono's figure space falls back to a slightly narrower glyph.
        // Its ordinary space, unlike that of SF and Rounded, is one digit wide.
        // Put spare space away from the icon so it cannot introduce a gap or
        // recenter the button's image/title pair as the number of digits changes.
        let digits = title.filter(\.isNumber).count
        let space = digitStyle == .monospaced ? " " : "\u{2007}"
        let pad = steadyWidth && (1...2).contains(digits) ? String(repeating: space, count: 3 - digits) : ""
        let displayed = percentageOnly || position == .leftOfBattery ? pad + title : title + pad
        return NSAttributedString(
            string: displayed,
            attributes: [
                .font: percentageFont(for: style, weight: weight, digitStyle: digitStyle, scale: scale),
                .baselineOffset: percentageBaselineOffset(for: style, weight: weight) * scale
            ]
        )
    }

    static func safetyRefreshInterval(
        for snapshot: BatterySnapshot?
    ) -> TimeInterval {
        guard
            let snapshot,
            snapshot.isConnectedToPower,
            snapshot.isFullyCharged
        else {
            return standardSafetyRefreshInterval
        }
        return fullyChargedSafetyRefreshInterval
    }

    static func shouldRefreshOnMenuOpen(
        lastSuccessfulRefreshUptime: TimeInterval?,
        currentUptime: TimeInterval
    ) -> Bool {
        guard let lastSuccessfulRefreshUptime else {
            return true
        }
        return currentUptime - lastSuccessfulRefreshUptime
            >= menuRefreshFreshnessInterval
    }

    @objc private func refresh() {
        let currentSnapshot = reader.currentSnapshot()
        if let currentSnapshot, let latestSnapshot,
           currentSnapshot.isConnectedToPower != latestSnapshot.isConnectedToPower {
            alertRequest = UUID()
        }
        latestSnapshot = currentSnapshot
        readingDate = Date()
        usage.observe(currentSnapshot, now: readingDate, adapterWatts: BatteryMenuSummary.adapterRating())
        setupController?.update(currentSnapshot, at: readingDate)
        settingsWindowController?.updateHistory()
        settingsWindowController?.updateBatterySnapshot(currentSnapshot, at: readingDate)
        updateSafetyRefreshTimer(for: currentSnapshot)
        if let snapshot = currentSnapshot {
            lastSuccessfulRefreshUptime = ProcessInfo.processInfo.systemUptime
            let active = notificationManager.oneTimeAlert
            notificationManager.process(snapshot: snapshot)
            if active != notificationManager.oneTimeAlert { settingsWindowController?.refreshNotificationControls() }
        }
        renderStatus(currentSnapshot)
    }

    private func renderStatus(_ snapshot: BatterySnapshot?) {
        let configuration = adaptive.resolve(AppPreferences.baseIndicator, snapshot: snapshot,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        let appearance = configuration.appearance
        let title = configuration.title(for: snapshot, now: readingDate)
        let presentation = StatusPresentation(percentage: snapshot?.percentage,
            connected: snapshot?.isConnectedToPower, charging: snapshot?.isCharging,
            full: snapshot?.isFullyCharged, configuration: configuration, title: title,
            highContrast: appearance.contrastMode.isEnabled)
        guard let button = statusItem.button else { return }
        button.toolTip = snapshot?.hoverDescription ?? L10n.tr("Battery information unavailable")
        button.setAccessibilityLabel(snapshot.map {
            let label = L10n.tr("%d%% — %@", $0.percentage, $0.stateDescription)
            let percentage = L10n.percentage($0.percentage, hidesPercentSymbol: appearance.hidesPercentSymbol)
            guard configuration.format != .percentage, !title.isEmpty, title != percentage else { return label }
            return label + " · " + (title.hasPrefix(percentage + " · ") ? String(title.dropFirst(percentage.count + 3)) : title)
        } ?? L10n.tr("Battery information unavailable"))
        guard presentation != lastStatusPresentation else { return }
        let indicator = BatteryIndicator(snapshot, configuration: configuration, now: readingDate,
                                         highContrast: presentation.highContrast)
        button.image = indicator.image
        button.imagePosition = indicator.position
        button.font = Self.percentageFont(for: appearance.textStyle, weight: appearance.digitWeight, digitStyle: appearance.digitStyle)
        let rendered = Self.attributedPercentageTitle(indicator.title, style: appearance.textStyle,
            weight: appearance.digitWeight, digitStyle: appearance.digitStyle,
            steadyWidth: appearance.steadyWidth && configuration.format == .percentage,
            position: appearance.position, percentageOnly: appearance.percentageOnly)
        button.attributedTitle = rendered
        statusItem.length = indicator.position == .noImage
            ? ceil(rendered.size().width) + 2 : NSStatusItem.variableLength
        lastStatusPresentation = presentation
    }

    private func refreshMenu() {
        let connected = latestSnapshot?.isConnectedToPower == true
        var levels = notificationManager.canDeliver
            ? AppPreferences.notificationLevels(connected ? .charging : .discharging) : []
        if notificationManager.canDeliver, let alert = notificationManager.oneTimeAlert {
            levels.insert(alert.threshold)
        }
        let summary = BatteryMenuSummary(snapshot: latestSnapshot,
            chargeLevels: connected ? levels : [],
            adapterWatts: connected ? BatteryMenuSummary.adapterRating() : nil,
            unpluggedMinutes: usage.minutes(), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            batteryUsed: usage.current?.used,
            drainLevels: connected ? [] : levels, currentCharge: usage.currentCharge)
        let view = BatteryMenuView(summary)
        summaryItem.title = view.accessibilityLabel() ?? summary.status
        summaryItem.view = view
    }

    private func updateSafetyRefreshTimer(for snapshot: BatterySnapshot?) {
        let interval = Self.safetyRefreshInterval(for: snapshot)
        guard timerInterval != interval else {
            return
        }

        timer?.invalidate()
        timer = Timer.scheduledTimer(
            timeInterval: interval,
            target: self,
            selector: #selector(refresh),
            userInfo: nil,
            repeats: true
        )
        timer?.tolerance = interval * 0.1
        timerInterval = interval
    }

    func handlePowerSourceChange() {
        refresh()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if Self.shouldRefreshOnMenuOpen(
            lastSuccessfulRefreshUptime: lastSuccessfulRefreshUptime,
            currentUptime: ProcessInfo.processInfo.systemUptime
        ) {
            refresh()
        }
        refreshMenu()
        if let choices = menu.items.first(where: { $0.identifier?.rawValue == "battery.appearance" })?.submenu {
            Self.populateAppearanceMenu(choices, saved: SavedConfiguration.load(), adaptive: adaptive.enabled,
                                        current: .current, target: self)
        }
        if let item = menu.items.first(where: { $0.identifier?.rawValue == "battery.oneTime" }) {
            Self.populateAlertMenu(item, snapshot: latestSnapshot, active: notificationManager.oneTimeAlert, target: self)
        }
        // Never block menu tracking on Notification Center. Refresh the
        // cached permission if it changed outside Better Battery.
        if latestSnapshot != nil {
            let wasAllowed = notificationManager.canDeliver
            notificationManager.authorizationStatus { [weak self] _ in
                guard let self, wasAllowed != self.notificationManager.canDeliver else { return }
                self.refreshMenu()
            }
        }
        if let settingsItem = menu.items.first(where: { $0.action == #selector(openSettings) }) {
            Self.removeImages(from: settingsItem)
        }
    }

    static func removeImages(from menuItem: NSMenuItem) {
        menuItem.preferredImageVisibility = .hidden
        menuItem.image = nil
        menuItem.onStateImage = nil
        menuItem.offStateImage = nil
        menuItem.mixedStateImage = nil
        menuItem.state = .off
    }

    @objc private func willTerminate() {
        usage.flush()
    }

    @objc private func systemWillSleep() {
        settingsWindowController?.endHistorySession()
        notificationManager.resetForSleep()
        usage.willSleep()
    }

    @objc private func systemDidWake() {
        usage.didWake()
        refresh()
    }

    @objc private func screensDidSleep() {
        usage.screenDidSleep()
    }

    @objc private func screensDidWake() {
        usage.screenDidWake()
    }

    @objc private func displayModeDidChange() {
        adaptive = AdaptiveConfiguration.load()
        setupController?.update(latestSnapshot, at: readingDate)
        lastStatusPresentation = nil
        renderStatus(latestSnapshot)
    }

    @objc nonisolated private func powerModeChanged() {
        Task { @MainActor [weak self] in
            guard let self, adaptive.enabled else { return }
            renderStatus(latestSnapshot)
            setupController?.update(latestSnapshot, at: readingDate)
            settingsWindowController?.refreshPowerMode()
        }
    }

    @objc private func accessibilityDisplayOptionsDidChange() {
        renderStatus(latestSnapshot)
        setupController?.update(latestSnapshot, at: readingDate)
        settingsWindowController?.refreshAppearancePreviews()
    }

    // Finder and Spotlight can reopen the app even when the menu bar is crowded.
    // Preserve the current page and any in-progress sheet or setup draft.
    func reopen() {
        if let setupController {
            setupController.present()
        } else if let window = settingsWindowController?.window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            openPane(.general)
        }
    }

    func showSetup() {
        if let setupController {
            setupController.present()
            return
        }
        let setup = BatterySetupController(snapshot: latestSnapshot, date: readingDate)
        setupController = setup
        setup.onClose = { [weak self] in self?.setupController = nil }
        setup.onFinish = { [weak self] draft, ask in
            guard let self else { return }
            if let preset = draft.preset {
                AppPreferences.applyAppearance(preset.resolved(for: .current))
                if adaptive.enabled { toggleAdaptive() }
                else { settingsWindowController?.refreshAppearancePreviews() }
            }
            draft.saveAlerts()
            settingsWindowController?.refreshNotificationControls()
            if ask && AppPreferences.hasAnyNotificationThreshold {
                notificationManager.requestAuthorization { [weak self] _ in
                    self?.notificationManager.authorizationStatus()
                    self?.settingsWindowController?.refreshNotificationControls()
                }
            }
        }
        setup.onActivate = { [weak self, weak setup] in
            self?.notificationManager.authorizationStatus { [weak setup] in setup?.updatePermission($0) }
        }
        setup.present()
        UserDefaults.standard.set(true, forKey: BatterySetupLaunch.marker)
    }

    @objc private func openSettings() {
        openPane(.general)
    }

    @objc private func openHistory() {
        openPane(.history)
    }

    private func openPane(_ pane: BetterBatterySettingsPane) {
        let controller: SettingsWindowController
        if let existingController = settingsWindowController {
            controller = existingController
        } else {
            controller = SettingsWindowController(
                batteryHealthCache: batteryHealthCache,
                notificationManager: notificationManager,
                batterySnapshot: latestSnapshot, readingDate: readingDate,
                historySource: { [weak self] in self?.usage ?? BatteryUsageJournal() }
            )
#if !APP_STORE
            if let updaterController {
                controller.configureUpdates(
                    target: updaterController,
                    availability: updaterController.updater,
                    action: #selector(SPUStandardUpdaterController.checkForUpdates(_:))
                )
            }
#endif
            controller.onShowSetup = { [weak self] in self?.showSetup() }
            controller.onCancelOneTime = { [weak self] in self?.cancelOneTime() }
            controller.onClose = { [weak self, weak controller] in
                guard self?.settingsWindowController === controller else {
                    return
                }
                self?.settingsWindowController = nil
            }
            settingsWindowController = controller
        }
        controller.showSettings(pane)
    }

    @objc private func openSystemBatterySettings() {
        if !NSWorkspace.shared.open(Self.systemBatterySettingsURL) {
            let alert = NSAlert()
            alert.messageText = L10n.tr("Couldn’t Open Battery Settings")
            alert.informativeText = L10n.tr("Open System Settings and choose Battery.")
            alert.runModal()
        }
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
