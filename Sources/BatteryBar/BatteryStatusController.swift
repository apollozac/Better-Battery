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
    let percentage: Int
    let isConnectedToPower: Bool
    let isCharging: Bool
    let isFullyCharged: Bool
    let stateDescription: String
    let showsPercentageOnly: Bool
    let hidesPercentSymbol: Bool
    let batteryDesign: BatteryDesign
    let chargingIconStyle: ChargingIconStyle
    let percentagePosition: PercentagePosition
    let percentageTextStyle: PercentageTextStyle
    let digitWeight: PercentageDigitWeight
    let steadyWidth: Bool
    let highContrast: Bool
    let reverseBattery: Bool
    let batteryColorStyle: BatteryColorStyle
}

@MainActor
final class InformationalMenuRowView: NSView {
    private static let horizontalInset: CGFloat = 14.5
    private static let rowHeight: CGFloat = 24

    private let label = NSTextField(labelWithString: "")

    var title: String {
        didSet {
            guard title != oldValue else {
                return
            }
            label.stringValue = title
            resizeToFit()
        }
    }

    init(title: String) {
        self.title = title
        super.init(frame: .zero)

        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = .labelColor
        label.stringValue = title
        label.lineBreakMode = .byClipping
        label.usesSingleLineMode = true
        addSubview(label)
        resizeToFit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func resizeToFit() {
        let font = label.font ?? NSFont.menuFont(ofSize: 0)
        // NSTextFieldCell adds horizontal drawing insets beyond the string's
        // typographic advance. Using only NSString.size clips the last glyph.
        let textSize = label.cell?.cellSize ??
            (title as NSString).size(withAttributes: [.font: font])
        frame.size = NSSize(
            width: ceil(textSize.width) + (Self.horizontalInset * 2),
            height: Self.rowHeight
        )
        label.frame = NSRect(
            x: Self.horizontalInset,
            y: floor((Self.rowHeight - ceil(textSize.height)) / 2),
            width: ceil(textSize.width),
            height: ceil(textSize.height)
        )
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        frame.size
    }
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
    private let powerSourceItem = NSMenuItem(
        title: L10n.tr("Reading Battery…"),
        action: nil,
        keyEquivalent: ""
    )
    private let timeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let powerSourceRow = InformationalMenuRowView(title: L10n.tr("Reading Battery…"))
    private let timeRow = InformationalMenuRowView(title: "")
    private var timer: Timer?
    private var timerInterval: TimeInterval?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var settingsWindowController: SettingsWindowController?
    private var latestSnapshot: BatterySnapshot?
    private var lastStatusPresentation: StatusPresentation?
    private var isShowingUnavailableStatus = false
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

        Self.configureInformationalItem(powerSourceItem, with: powerSourceRow)
        Self.configureInformationalItem(timeItem, with: timeRow)
        timeItem.isHidden = true

        let menu = Self.makeMenu(powerSourceItem: powerSourceItem, timeItem: timeItem, target: self)
        menu.delegate = self
        statusItem.menu = menu
    }

    static func makeMenu(powerSourceItem: NSMenuItem, timeItem: NSMenuItem, target: AnyObject) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(powerSourceItem)
        menu.addItem(timeItem)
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

    static func configureInformationalItem(
        _ menuItem: NSMenuItem,
        with row: InformationalMenuRowView
    ) {
        menuItem.isEnabled = false
        menuItem.view = row
    }

    static func updateInformationalItem(
        _ menuItem: NSMenuItem,
        row: InformationalMenuRowView,
        title: String
    ) {
        if menuItem.title != title {
            menuItem.title = title
        }
        if row.title != title {
            row.title = title
        }
    }

    static func powerSourceTitle(snapshot: BatterySnapshot) -> String {
        L10n.tr("Power Source: %@", snapshot.powerSourceDescription)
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
        latestSnapshot = currentSnapshot
        settingsWindowController?.updateBatterySnapshot(currentSnapshot)
        updateSafetyRefreshTimer(for: currentSnapshot)
        if let snapshot = currentSnapshot {
            lastSuccessfulRefreshUptime = ProcessInfo.processInfo.systemUptime
            notificationManager.process(snapshot: snapshot)
        }
        renderStatus(currentSnapshot)
    }

    private func renderStatus(_ currentSnapshot: BatterySnapshot?) {
        guard let snapshot = currentSnapshot else {
            let title = "—"
            if !isShowingUnavailableStatus {
                let showsPercentageOnly = AppPreferences.showsPercentageOnly
                statusItem.button?.image = showsPercentageOnly
                    ? nil
                    : BatteryIconRenderer.image(
                        percentage: 0,
                        isConnectedToPower: false,
                        chargingIconStyle: AppPreferences.chargingIconStyle,
                        batteryDesign: AppPreferences.batteryDesign,
                        isReversed: AppPreferences.reverseBattery,
                        highContrast: AppPreferences.contrastMode.isEnabled
                    )
                statusItem.button?.title = title
                statusItem.button?.toolTip = L10n.tr("Battery information unavailable")
                statusItem.button?.setAccessibilityLabel(L10n.tr("Battery information unavailable"))
                updateStatusItemLayout(
                    for: title,
                    showsPercentageOnly: showsPercentageOnly,
                    percentagePosition: AppPreferences.percentagePosition,
                    percentageTextStyle: AppPreferences.percentageTextStyle,
                    digitWeight: AppPreferences.percentageDigitWeight,
                    steadyWidth: AppPreferences.steadyWidth
                )
                lastStatusPresentation = nil
                isShowingUnavailableStatus = true
            }
            Self.updateInformationalItem(
                powerSourceItem,
                row: powerSourceRow,
                title: L10n.tr("Battery information unavailable")
            )
            timeItem.isHidden = true
            return
        }

        statusItem.button?.toolTip = snapshot.hoverDescription

        let hidesPercentSymbol = AppPreferences.hidesPercentSymbol
        let title = Self.percentageTitle(
            percentage: snapshot.percentage,
            hidesPercentSymbol: hidesPercentSymbol
        )
        let presentation = StatusPresentation(
            percentage: snapshot.percentage,
            isConnectedToPower: snapshot.isConnectedToPower,
            isCharging: snapshot.isCharging,
            isFullyCharged: snapshot.isFullyCharged,
            stateDescription: snapshot.stateDescription,
            showsPercentageOnly: AppPreferences.showsPercentageOnly,
            hidesPercentSymbol: hidesPercentSymbol,
            batteryDesign: AppPreferences.batteryDesign,
            chargingIconStyle: AppPreferences.chargingIconStyle,
            percentagePosition: AppPreferences.percentagePosition,
            percentageTextStyle: AppPreferences.percentageTextStyle,
            digitWeight: AppPreferences.percentageDigitWeight,
            steadyWidth: AppPreferences.steadyWidth,
            highContrast: AppPreferences.contrastMode.isEnabled,
            reverseBattery: AppPreferences.reverseBattery,
            batteryColorStyle: AppPreferences.batteryColorStyle
        )
        if presentation != lastStatusPresentation || isShowingUnavailableStatus {
            statusItem.button?.image = presentation.showsPercentageOnly
                ? nil
                : BatteryIconRenderer.image(
                    percentage: presentation.percentage,
                    isConnectedToPower: presentation.isConnectedToPower,
                    chargingIconStyle: presentation.chargingIconStyle,
                    batteryDesign: presentation.batteryDesign,
                    isReversed: presentation.reverseBattery,
                    colorStyle: presentation.batteryColorStyle,
                    isCharging: presentation.isCharging,
                    isFullyCharged: presentation.isFullyCharged,
                    highContrast: presentation.highContrast
                )
            statusItem.button?.title = title
            // Announce the real percentage and power state, without any
            // decorative spacing, even when the percent sign is hidden.
            statusItem.button?.setAccessibilityLabel(L10n.tr("%d%% — %@", snapshot.percentage, snapshot.stateDescription))
            updateStatusItemLayout(
                for: title,
                showsPercentageOnly: presentation.showsPercentageOnly,
                percentagePosition: presentation.percentagePosition,
                percentageTextStyle: presentation.percentageTextStyle,
                digitWeight: presentation.digitWeight,
                steadyWidth: presentation.steadyWidth
            )
            lastStatusPresentation = presentation
            isShowingUnavailableStatus = false
        }
        Self.updateInformationalItem(
            powerSourceItem,
            row: powerSourceRow,
            title: Self.powerSourceTitle(snapshot: snapshot)
        )
        if let timeDescription = snapshot.timeDescription {
            Self.updateInformationalItem(
                timeItem,
                row: timeRow,
                title: timeDescription
            )
            if timeItem.isHidden {
                timeItem.isHidden = false
            }
        } else {
            if !timeItem.isHidden {
                timeItem.isHidden = true
            }
        }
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

    private func updateStatusItemLayout(
        for title: String,
        showsPercentageOnly: Bool,
        percentagePosition: PercentagePosition,
        percentageTextStyle: PercentageTextStyle,
        digitWeight: PercentageDigitWeight,
        steadyWidth: Bool
    ) {
        guard let button = statusItem.button else {
            return
        }

        button.font = Self.percentageFont(for: percentageTextStyle, weight: digitWeight)
        let rendered = Self.attributedPercentageTitle(title, style: percentageTextStyle, weight: digitWeight,
            steadyWidth: steadyWidth, position: percentagePosition, percentageOnly: showsPercentageOnly)
        button.attributedTitle = rendered
        if showsPercentageOnly {
            button.imagePosition = .noImage
            statusItem.length = ceil(rendered.size().width) + 2
        } else {
            button.imagePosition = percentagePosition == .rightOfBattery
                ? .imageLeading
                : .imageTrailing
            statusItem.length = NSStatusItem.variableLength
        }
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
        isShowingUnavailableStatus = false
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
