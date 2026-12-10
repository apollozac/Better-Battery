import Foundation

enum BatteryDesign: String, CaseIterable {
    case modern
    case classic

    var title: String {
        switch self {
        case .modern:
            L10n.tr("Modern")
        case .classic:
            L10n.tr("Classic")
        }
    }
}

enum ChargingIconStyle: String, CaseIterable {
    case percentageFill
    case original

    var title: String {
        switch self {
        case .percentageFill:
            L10n.tr("Battery Level + Bolt")
        case .original:
            L10n.tr("Full Battery + Bolt")
        }
    }
}

enum PercentagePosition: String, CaseIterable {
    case rightOfBattery
    case leftOfBattery

    var title: String {
        switch self {
        case .rightOfBattery:
            L10n.tr("Right of Battery")
        case .leftOfBattery:
            L10n.tr("Left of Battery")
        }
    }
}

enum PercentageTextStyle: String, CaseIterable {
    case readable
    case compact

    var title: String {
        switch self {
        case .readable: L10n.tr("Standard")
        case .compact: L10n.tr("Compact")
        }
    }
}

enum PercentageDigitWeight: String, CaseIterable {
    case regular, medium, semibold

    var title: String {
        switch self {
        case .regular: L10n.tr("Regular")
        case .medium: L10n.tr("Medium")
        case .semibold: L10n.tr("Semibold")
        }
    }
}

enum BatteryContrastMode: String, CaseIterable {
    case off, followSystem, on

    var title: String {
        switch self {
        case .off: L10n.tr("Off")
        case .followSystem: L10n.tr("Follow macOS")
        case .on: L10n.tr("On")
        }
    }
}

enum BatteryColorStyle: String, CaseIterable {
    case off
    case lowBattery
    case batteryStatus

    var title: String {
        switch self {
        case .off: L10n.tr("Off")
        case .lowBattery: L10n.tr("Low Battery")
        case .batteryStatus: L10n.tr("Battery Status")
        }
    }
}

struct BatteryPreviewAppearance: Equatable {
    var design: BatteryDesign = .modern
    var chargingStyle: ChargingIconStyle = .percentageFill
    var position: PercentagePosition = .rightOfBattery
    var textStyle: PercentageTextStyle = .readable
    var reversed = false
    var percentageOnly = false
    var hidesPercentSymbol = false
    var colorStyle: BatteryColorStyle = .off
    var digitWeight: PercentageDigitWeight = .regular
    var steadyWidth = false
    var contrastMode: BatteryContrastMode = .off

    // These are reading aids, not part of a layout recipe. Trying another
    // preset should never take away a weight or contrast setting you need.
    func withLegibility(from other: Self) -> Self {
        var result = self
        result.digitWeight = other.digitWeight
        result.steadyWidth = other.steadyWidth
        result.contrastMode = other.contrastMode
        return result
    }

    static var current: Self {
        Self(design: AppPreferences.batteryDesign, chargingStyle: AppPreferences.chargingIconStyle,
             position: AppPreferences.percentagePosition, textStyle: AppPreferences.percentageTextStyle,
             reversed: AppPreferences.reverseBattery, percentageOnly: AppPreferences.showsPercentageOnly,
             hidesPercentSymbol: AppPreferences.hidesPercentSymbol, colorStyle: AppPreferences.batteryColorStyle,
             digitWeight: AppPreferences.percentageDigitWeight, steadyWidth: AppPreferences.steadyWidth, contrastMode: AppPreferences.contrastMode)
    }
}

enum BatteryAppearancePreset: CaseIterable {
    case standard
    case color
    case classic
    case compact
    case reversed
    case reversedNumberLeft
    case numberOnly

    var title: String {
        switch self {
        case .standard: L10n.tr("Default")
        case .color: L10n.tr("Color")
        case .classic: L10n.tr("Classic")
        case .compact: L10n.tr("Compact")
        case .reversed: L10n.tr("Number Right · Reversed")
        case .reversedNumberLeft: L10n.tr("Number Left · Reversed")
        case .numberOnly: L10n.tr("Number Only")
        }
    }

    var appearance: BatteryPreviewAppearance {
        var value = BatteryPreviewAppearance()
        switch self {
        case .standard:
            break
        case .color:
            value.colorStyle = .batteryStatus
        case .classic:
            value.design = .classic
            value.position = .leftOfBattery
            value.textStyle = .compact
            value.chargingStyle = .original
        case .compact:
            value.textStyle = .compact
            value.hidesPercentSymbol = true
        case .reversed:
            value.reversed = true
        case .reversedNumberLeft:
            value.position = .leftOfBattery
            value.reversed = true
        case .numberOnly:
            value.percentageOnly = true
        }
        return value
    }
}

enum AppPreferences {
    private static let percentageOnlyDefaultsKey = "ShowPercentageOnly"
    private static let hidesPercentSymbolDefaultsKey = "HidePercentSymbol"
    private static let batteryDesignDefaultsKey = "BatteryDesign"
    private static let chargingIconStyleDefaultsKey = "ChargingIconStyle"
    private static let percentagePositionDefaultsKey = "PercentagePosition"
    private static let percentageTextStyleDefaultsKey = "PercentageTextStyle"
    private static let reverseBatteryDefaultsKey = "ReverseBattery"
    private static let batteryColorStyleDefaultsKey = "BatteryColorStyle"
    private static let digitWeightKey = "PercentageDigitWeight"
    private static let steadyWidthKey = "SteadyPercentageWidth"
    private static let contrastModeKey = "BatteryContrastMode"
    private static let appliedOpenAtLoginDefaultDefaultsKey =
        "AppliedOpenAtLoginDefault"
    private static let dischargingNotificationThresholdsDefaultsKey =
        "DischargingNotificationThresholds"
    private static let chargingNotificationThresholdsDefaultsKey =
        "ChargingNotificationThresholds"
    private static let customDischargingNotificationEnabledDefaultsKey =
        "CustomDischargingNotificationEnabled"
    private static let customDischargingNotificationPercentageDefaultsKey =
        "CustomDischargingNotificationPercentage"
    private static let customChargingNotificationEnabledDefaultsKey =
        "CustomChargingNotificationEnabled"
    private static let customChargingNotificationPercentageDefaultsKey =
        "CustomChargingNotificationPercentage"

    static let dischargingNotificationPresets = [1, 5, 10, 20, 50, 80]
    static let chargingNotificationPresets = [5, 10, 20, 50, 80, 100]
    static let defaultDischargingNotificationThresholds: Set<Int> = [20]
    static let defaultChargingNotificationThresholds: Set<Int> = [80]

    static let displayModeDidChangeNotification = Notification.Name(
        "BetterBatteryDisplayModeDidChange"
    )

    static func applyAppearance(_ value: BatteryPreviewAppearance) {
        guard value != .current else { return }
        let defaults = UserDefaults.standard
        // Persist the complete selection before notifying observers. The
        // individual setters would trigger intermediate render updates.
        defaults.set(value.design.rawValue, forKey: batteryDesignDefaultsKey)
        defaults.set(value.chargingStyle.rawValue, forKey: chargingIconStyleDefaultsKey)
        defaults.set(value.position.rawValue, forKey: percentagePositionDefaultsKey)
        defaults.set(value.textStyle.rawValue, forKey: percentageTextStyleDefaultsKey)
        defaults.set(value.reversed, forKey: reverseBatteryDefaultsKey)
        defaults.set(value.percentageOnly, forKey: percentageOnlyDefaultsKey)
        defaults.set(value.hidesPercentSymbol, forKey: hidesPercentSymbolDefaultsKey)
        defaults.set(value.colorStyle.rawValue, forKey: batteryColorStyleDefaultsKey)
        defaults.set(value.digitWeight.rawValue, forKey: digitWeightKey)
        defaults.set(value.steadyWidth, forKey: steadyWidthKey)
        defaults.set(value.contrastMode.rawValue, forKey: contrastModeKey)
        NotificationCenter.default.post(name: displayModeDidChangeNotification, object: nil)
    }

    static var percentageDigitWeight: PercentageDigitWeight {
        PercentageDigitWeight(rawValue: UserDefaults.standard.string(forKey: digitWeightKey) ?? "") ?? .regular
    }

    static var steadyWidth: Bool { UserDefaults.standard.bool(forKey: steadyWidthKey) }

    static var contrastMode: BatteryContrastMode {
        BatteryContrastMode(rawValue: UserDefaults.standard.string(forKey: contrastModeKey) ?? "") ?? .off
    }

    static var showsPercentageOnly: Bool {
        get {
            UserDefaults.standard.object(forKey: percentageOnlyDefaultsKey)
                as? Bool ?? false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: percentageOnlyDefaultsKey)
            NotificationCenter.default.post(
                name: displayModeDidChangeNotification,
                object: nil
            )
        }
    }

    static var hidesPercentSymbol: Bool {
        get {
            UserDefaults.standard.object(forKey: hidesPercentSymbolDefaultsKey)
                as? Bool ?? false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hidesPercentSymbolDefaultsKey)
            NotificationCenter.default.post(
                name: displayModeDidChangeNotification,
                object: nil
            )
        }
    }

    static var chargingIconStyle: ChargingIconStyle {
        get {
            guard
                let rawValue = UserDefaults.standard.string(
                    forKey: chargingIconStyleDefaultsKey
                ),
                let style = ChargingIconStyle(rawValue: rawValue)
            else {
                return .percentageFill
            }
            return style
        }
        set {
            UserDefaults.standard.set(
                newValue.rawValue,
                forKey: chargingIconStyleDefaultsKey
            )
            NotificationCenter.default.post(
                name: displayModeDidChangeNotification,
                object: nil
            )
        }
    }

    static var batteryDesign: BatteryDesign {
        get {
            guard
                let rawValue = UserDefaults.standard.string(
                    forKey: batteryDesignDefaultsKey
                ),
                let design = BatteryDesign(rawValue: rawValue)
            else {
                return .modern
            }
            return design
        }
        set {
            UserDefaults.standard.set(
                newValue.rawValue,
                forKey: batteryDesignDefaultsKey
            )
            NotificationCenter.default.post(
                name: displayModeDidChangeNotification,
                object: nil
            )
        }
    }

    static var percentagePosition: PercentagePosition {
        get {
            guard
                let rawValue = UserDefaults.standard.string(
                    forKey: percentagePositionDefaultsKey
                ),
                let position = PercentagePosition(rawValue: rawValue)
            else {
                return .rightOfBattery
            }
            return position
        }
        set {
            UserDefaults.standard.set(
                newValue.rawValue,
                forKey: percentagePositionDefaultsKey
            )
            NotificationCenter.default.post(
                name: displayModeDidChangeNotification,
                object: nil
            )
        }
    }

    static var percentageTextStyle: PercentageTextStyle {
        get {
            PercentageTextStyle(rawValue: UserDefaults.standard.string(
                forKey: percentageTextStyleDefaultsKey
            ) ?? "") ?? .readable
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: percentageTextStyleDefaultsKey)
            NotificationCenter.default.post(name: displayModeDidChangeNotification, object: nil)
        }
    }

    static var reverseBattery: Bool {
        get { UserDefaults.standard.bool(forKey: reverseBatteryDefaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: reverseBatteryDefaultsKey)
            NotificationCenter.default.post(name: displayModeDidChangeNotification, object: nil)
        }
    }

    static var batteryColorStyle: BatteryColorStyle {
        get {
            BatteryColorStyle(rawValue: UserDefaults.standard.string(
                forKey: batteryColorStyleDefaultsKey
            ) ?? "") ?? .off
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: batteryColorStyleDefaultsKey)
            NotificationCenter.default.post(name: displayModeDidChangeNotification, object: nil)
        }
    }

    static var hasAppliedOpenAtLoginDefault: Bool {
        get {
            UserDefaults.standard.bool(
                forKey: appliedOpenAtLoginDefaultDefaultsKey
            )
        }
        set {
            UserDefaults.standard.set(
                newValue,
                forKey: appliedOpenAtLoginDefaultDefaultsKey
            )
        }
    }

    static var dischargingNotificationThresholds: Set<Int> {
        get {
            guard let values = UserDefaults.standard.array(
                forKey: dischargingNotificationThresholdsDefaultsKey
            ) as? [Int] else {
                return defaultDischargingNotificationThresholds
            }
            return Set(values).intersection(dischargingNotificationPresets)
        }
        set {
            UserDefaults.standard.set(
                newValue.intersection(dischargingNotificationPresets).sorted(),
                forKey: dischargingNotificationThresholdsDefaultsKey
            )
        }
    }

    static var chargingNotificationThresholds: Set<Int> {
        get {
            guard let values = UserDefaults.standard.array(
                forKey: chargingNotificationThresholdsDefaultsKey
            ) as? [Int] else {
                return defaultChargingNotificationThresholds
            }
            return Set(values).intersection(chargingNotificationPresets)
        }
        set {
            UserDefaults.standard.set(
                newValue.intersection(chargingNotificationPresets).sorted(),
                forKey: chargingNotificationThresholdsDefaultsKey
            )
        }
    }

    static var customDischargingNotificationEnabled: Bool {
        get {
            UserDefaults.standard.bool(
                forKey: customDischargingNotificationEnabledDefaultsKey
            )
        }
        set {
            UserDefaults.standard.set(
                newValue,
                forKey: customDischargingNotificationEnabledDefaultsKey
            )
        }
    }

    static var customDischargingNotificationPercentage: Int {
        get {
            let value = UserDefaults.standard.integer(
                forKey: customDischargingNotificationPercentageDefaultsKey
            )
            return (1...100).contains(value) ? value : 30
        }
        set {
            UserDefaults.standard.set(
                min(max(newValue, 1), 100),
                forKey: customDischargingNotificationPercentageDefaultsKey
            )
        }
    }

    static var customChargingNotificationEnabled: Bool {
        get {
            UserDefaults.standard.bool(
                forKey: customChargingNotificationEnabledDefaultsKey
            )
        }
        set {
            UserDefaults.standard.set(
                newValue,
                forKey: customChargingNotificationEnabledDefaultsKey
            )
        }
    }

    static var customChargingNotificationPercentage: Int {
        get {
            let value = UserDefaults.standard.integer(
                forKey: customChargingNotificationPercentageDefaultsKey
            )
            return (1...100).contains(value) ? value : 90
        }
        set {
            UserDefaults.standard.set(
                min(max(newValue, 1), 100),
                forKey: customChargingNotificationPercentageDefaultsKey
            )
        }
    }

    static var allDischargingNotificationThresholds: Set<Int> {
        var thresholds = dischargingNotificationThresholds.union(additionalDischargingThresholds)
        if customDischargingNotificationEnabled {
            thresholds.insert(customDischargingNotificationPercentage)
        }
        return thresholds
    }

    static var allChargingNotificationThresholds: Set<Int> {
        var thresholds = chargingNotificationThresholds.union(additionalChargingThresholds)
        if customChargingNotificationEnabled {
            thresholds.insert(customChargingNotificationPercentage)
        }
        return thresholds
    }

    static var hasAnyNotificationThreshold: Bool {
        !allDischargingNotificationThresholds.isEmpty ||
            !allChargingNotificationThresholds.isEmpty
    }

    static func parseThresholds(_ text: String) -> Set<Int>? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        let values = parts.compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard values.count == parts.count, values.allSatisfy({ (1...100).contains($0) }) else { return nil }
        return Set(values)
    }

    static var additionalDischargingThresholds: Set<Int> {
        get { Set(UserDefaults.standard.array(forKey: "AdditionalDischargingThresholds") as? [Int] ?? []).filter { (1...100).contains($0) } }
        set { UserDefaults.standard.set(newValue.filter { (1...100).contains($0) }.sorted(), forKey: "AdditionalDischargingThresholds") }
    }

    static var additionalChargingThresholds: Set<Int> {
        get { Set(UserDefaults.standard.array(forKey: "AdditionalChargingThresholds") as? [Int] ?? []).filter { (1...100).contains($0) } }
        set { UserDefaults.standard.set(newValue.filter { (1...100).contains($0) }.sorted(), forKey: "AdditionalChargingThresholds") }
    }
}
