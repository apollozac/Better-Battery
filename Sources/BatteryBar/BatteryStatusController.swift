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
    let appearance: BatteryPreviewAppearance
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
                               scale: CGFloat = 1) -> NSFont {
        let nativeWeight: NSFont.Weight = switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }
        return NSFont.monospacedDigitSystemFont(
            ofSize: (percentageFont.pointSize - (style == .compact ? 1 : 0)) * scale, weight: nativeWeight)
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
    private var unplugTracker = UnplugTracker()
    private var timer: Timer?
    private var timerInterval: TimeInterval?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var settingsWindowController: SettingsWindowController?
    private var latestSnapshot: BatterySnapshot?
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
            title: L10n.tr("Quit"),
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = target
        menu.addItem(quitItem)

        return menu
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
        steadyWidth: Bool = false,
        position: PercentagePosition = .rightOfBattery,
        percentageOnly: Bool = false,
        scale: CGFloat = 1
    ) -> NSAttributedString {
        // U+2007 has exactly one tabular digit's advance in the system font.
        // Put spare space away from the icon so it cannot introduce a gap or
        // recenter the button's image/title pair as the number of digits changes.
        let digits = title.filter(\.isNumber).count
        let pad = steadyWidth && (1...2).contains(digits) ? String(repeating: "\u{2007}", count: 3 - digits) : ""
        let displayed = percentageOnly || position == .leftOfBattery ? pad + title : title + pad
        return NSAttributedString(
            string: displayed,
            attributes: [
                .font: percentageFont(for: style, weight: weight, scale: scale),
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
        unplugTracker.observe(currentSnapshot)
        latestSnapshot = currentSnapshot
        settingsWindowController?.updateBatterySnapshot(currentSnapshot)
        updateSafetyRefreshTimer(for: currentSnapshot)
        if let snapshot = currentSnapshot {
            lastSuccessfulRefreshUptime = ProcessInfo.processInfo.systemUptime
            notificationManager.process(snapshot: snapshot)
        }
        renderStatus(currentSnapshot)
    }

    private func renderStatus(_ snapshot: BatterySnapshot?) {
        let appearance = BatteryPreviewAppearance.current
        let presentation = StatusPresentation(percentage: snapshot?.percentage,
            connected: snapshot?.isConnectedToPower, charging: snapshot?.isCharging,
            full: snapshot?.isFullyCharged, appearance: appearance, highContrast: appearance.contrastMode.isEnabled)
        guard let button = statusItem.button else { return }
        button.toolTip = snapshot?.hoverDescription ?? L10n.tr("Battery information unavailable")
        button.setAccessibilityLabel(snapshot.map { L10n.tr("%d%% — %@", $0.percentage, $0.stateDescription) }
            ?? L10n.tr("Battery information unavailable"))
        guard presentation != lastStatusPresentation else { return }
        let indicator = BatteryIndicator(snapshot, appearance: appearance, highContrast: presentation.highContrast)
        button.image = indicator.image
        button.imagePosition = indicator.position
        button.font = Self.percentageFont(for: appearance.textStyle, weight: appearance.digitWeight)
        let rendered = Self.attributedPercentageTitle(indicator.title, style: appearance.textStyle,
            weight: appearance.digitWeight, steadyWidth: appearance.steadyWidth,
            position: appearance.position, percentageOnly: appearance.percentageOnly)
        button.attributedTitle = rendered
        statusItem.length = indicator.position == .noImage
            ? ceil(rendered.size().width) + 2 : NSStatusItem.variableLength
        lastStatusPresentation = presentation
    }

    private func refreshMenu() {
        let connected = latestSnapshot?.isConnectedToPower == true
        let summary = BatteryMenuSummary(snapshot: latestSnapshot,
            chargeLevels: connected && notificationManager.canDeliver ? AppPreferences.notificationLevels(.charging) : [],
            adapterWatts: connected ? BatteryMenuSummary.adapterRating() : nil,
            unpluggedMinutes: unplugTracker.minutes(), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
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
        // Never block menu tracking on Notification Center. Refresh the
        // cached permission if it changed outside Better Battery.
        if latestSnapshot?.isConnectedToPower == true {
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

    @objc private func systemDidWake() {
        refresh()
    }

    @objc private func displayModeDidChange() {
        lastStatusPresentation = nil
        renderStatus(latestSnapshot)
    }

    @objc private func accessibilityDisplayOptionsDidChange() {
        if AppPreferences.contrastMode == .followSystem {
            displayModeDidChange()
        }
        settingsWindowController?.refreshAppearancePreviews()
    }

    @objc private func openSettings() {
        let controller: SettingsWindowController
        if let existingController = settingsWindowController {
            controller = existingController
        } else {
            controller = SettingsWindowController(
                batteryHealthCache: batteryHealthCache,
                notificationManager: notificationManager,
                batterySnapshot: latestSnapshot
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
            controller.onClose = { [weak self, weak controller] in
                guard self?.settingsWindowController === controller else {
                    return
                }
                self?.settingsWindowController = nil
            }
            settingsWindowController = controller
        }
        controller.showGeneralSettings()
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
