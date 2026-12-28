import Foundation

enum BatteryDesign: String, CaseIterable, Codable {
    case modern
    case classic
    case legacy, minimal, vertical, segmented

    var hasOutline: Bool {
        switch self {
        case .classic, .legacy, .vertical, .segmented: true
        case .modern, .minimal: false
        }
    }

    var title: String {
        switch self {
        case .modern:
            L10n.tr("Modern")
        case .classic:
            L10n.tr("Classic")
        case .legacy: L10n.tr("Legacy")
        case .minimal: L10n.tr("Minimal")
        case .vertical: L10n.tr("Vertical")
        case .segmented: L10n.tr("Segmented")
        }
    }
}

enum DigitStyle: String, CaseIterable, Codable {
    case system, rounded, monospaced

    var title: String {
        switch self {
        case .system: L10n.tr("System")
        case .rounded: L10n.tr("Rounded")
        case .monospaced: L10n.tr("Monospaced")
        }
    }
}

enum ChargingIconStyle: String, CaseIterable, Codable {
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

enum PercentagePosition: String, CaseIterable, Codable {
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

enum PercentageTextStyle: String, CaseIterable, Codable {
    case compact
    case readable
    case large

    var title: String {
        switch self {
        case .compact: L10n.tr("Compact")
        case .readable: L10n.tr("Standard")
        case .large: L10n.tr("Large")
        }
    }
}

enum PercentageDigitWeight: String, CaseIterable, Codable {
    case regular, medium, semibold

    var title: String {
        switch self {
        case .regular: L10n.tr("Regular")
        case .medium: L10n.tr("Medium")
        case .semibold: L10n.tr("Semibold")
        }
    }
}

enum BatteryContrastMode: String, CaseIterable, Codable {
    case off, followSystem, on

    var title: String {
        switch self {
        case .off: L10n.tr("Off")
        case .followSystem: L10n.tr("Follow macOS")
        case .on: L10n.tr("On")
        }
    }
}

enum BatteryColorStyle: String, CaseIterable, Codable {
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

enum PercentageVisibility: String, CaseIterable, Codable {
    case always, below50, below20, onBattery, charging

    var title: String {
        switch self {
        case .always: L10n.tr("Always")
        case .below50: L10n.tr("Below %@", L10n.percentage(50))
        case .below20: L10n.tr("Below %@", L10n.percentage(20))
        case .onBattery: L10n.tr("On Battery")
        case .charging: L10n.tr("Charging")
        }
    }

    func includes(_ snapshot: BatterySnapshot) -> Bool {
        switch self {
        case .always: true
        case .below50: snapshot.percentage < 50
        case .below20: snapshot.percentage < 20
        case .onBattery: !snapshot.isConnectedToPower
        case .charging: snapshot.isConnectedToPower && snapshot.isCharging
        }
    }
}

struct BatteryPreviewAppearance: Equatable, Codable {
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

    var visibility: PercentageVisibility = .always
    var powerSymbol = false
    // Older saved configurations have no typeface key. Keep their system
    // styling, including in adaptive rules which embed saved configurations.
    var typeface: DigitStyle?
    // Omit the default so pre-2.0.1 saved looks and adaptive rules still decode
    // and compare equal after toggling the option back off.
    var translucentOutline: Bool?
    var digitStyle: DigitStyle {
        get { typeface ?? .system }
        set { typeface = newValue == .system ? nil : newValue }
    }

    func showsNumber(_ snapshot: BatterySnapshot) -> Bool {
        percentageOnly || visibility.includes(snapshot)
    }

    // These are reading aids, not part of a layout recipe. Trying another
    // preset should never take away a weight or contrast setting you need.
    func withLegibility(from other: Self) -> Self {
        var result = self
        result.digitWeight = other.digitWeight
        result.digitStyle = other.digitStyle
        result.steadyWidth = other.steadyWidth
        result.contrastMode = other.contrastMode
        return result
    }

    static var current: Self {
        Self(design: AppPreferences.batteryDesign, chargingStyle: AppPreferences.chargingIconStyle,
             position: AppPreferences.percentagePosition, textStyle: AppPreferences.percentageTextStyle,
             reversed: AppPreferences.reverseBattery, percentageOnly: AppPreferences.showsPercentageOnly,
             hidesPercentSymbol: AppPreferences.hidesPercentSymbol, colorStyle: AppPreferences.batteryColorStyle,
             digitWeight: AppPreferences.percentageDigitWeight, steadyWidth: AppPreferences.steadyWidth, contrastMode: AppPreferences.contrastMode,
             visibility: PercentageVisibility(rawValue: UserDefaults.standard.string(forKey: "PercentageVisibility") ?? "") ?? .always,
             powerSymbol: UserDefaults.standard.bool(forKey: "NumberPowerSymbol"),
             typeface: UserDefaults.standard.string(forKey: "PercentageTypeface").flatMap(DigitStyle.init(rawValue:)),
             translucentOutline: UserDefaults.standard.bool(forKey: "TranslucentOutline") ? true : nil)
    }
}

struct SavedConfiguration: Codable, Equatable {
    let name: String
    let appearance: BatteryPreviewAppearance

    private static let key = "SavedConfigurations.v1"

    static func load(from defaults: UserDefaults = .standard) -> [Self] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static func store(_ configurations: [Self], in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(configurations) {
            defaults.set(data, forKey: key)
        }
    }

    static func uniqueName(_ input: String, existing: [Self]) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let reserved = BatteryAppearancePreset.allCases.map(\.title) + existing.map(\.name) + [L10n.tr("Custom")]
        guard (1...32).contains(name.count), name.rangeOfCharacter(from: .controlCharacters) == nil,
              !reserved.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return name
    }
}

enum BatteryAppearancePreset: CaseIterable, Equatable, Codable {
    static let allCases: [Self] = [
        .standard, .color, .classic, .tahoe, .compact, .reversed, .reversedNumberLeft, .numberOnly, .highVisibility
    ]
    case saved(SavedConfiguration)
    case standard
    case color
    case classic
    case tahoe
    case compact
    case reversed
    case reversedNumberLeft
    case numberOnly
    case highVisibility

    var title: String {
        switch self {
        case .saved(let configuration): configuration.name
        case .standard: L10n.tr("Default")
        case .color: L10n.tr("Color")
        case .classic: L10n.tr("Classic")
        case .tahoe: L10n.tr("Tahoe")
        case .compact: L10n.tr("Compact")
        case .reversed: L10n.tr("Number Right · Reversed")
        case .reversedNumberLeft: L10n.tr("Number Left · Reversed")
        case .numberOnly: L10n.tr("Number Only")
        case .highVisibility: L10n.tr("High Visibility")
        }
    }

    func resolved(for current: BatteryPreviewAppearance) -> BatteryPreviewAppearance {
        if case .saved = self { return appearance }
        if self == .highVisibility {
            // This preset explicitly opts into reading aids but keeps the chosen typeface.
            var result = appearance
            result.digitStyle = current.digitStyle
            return result
        }
        return appearance.withLegibility(from: current)
    }

    var appearance: BatteryPreviewAppearance {
        var value = BatteryPreviewAppearance()
        switch self {
        case .saved(let configuration): return configuration.appearance
        case .standard:
            break
        case .color:
            value.colorStyle = .batteryStatus
        case .classic, .tahoe:
            value.design = .classic
            value.position = .leftOfBattery
            value.textStyle = .compact
            value.chargingStyle = .original
            if self == .tahoe { value.translucentOutline = true }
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
        case .highVisibility:
            value.textStyle = .large
            value.digitWeight = .semibold
            value.steadyWidth = true
            value.contrastMode = .on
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

    static var autoClearNotifications: Bool {
        get { UserDefaults.standard.bool(forKey: "Alert.AutoClear") }
        set { UserDefaults.standard.set(newValue, forKey: "Alert.AutoClear") }
    }

    static let displayModeDidChangeNotification = Notification.Name(
        "BetterBatteryDisplayModeDidChange"
    )

    static func applyAppearance(_ value: BatteryPreviewAppearance) {
        guard value != .current else { return }
        let defaults = UserDefaults.standard
        // Persist the complete selection before notifying observers. The
        // individual setters would trigger intermediate render updates.
        defaults.set(value.visibility.rawValue, forKey: "PercentageVisibility")
        defaults.set(value.powerSymbol, forKey: "NumberPowerSymbol")
        defaults.set(value.design.rawValue, forKey: batteryDesignDefaultsKey)
        defaults.set(value.chargingStyle.rawValue, forKey: chargingIconStyleDefaultsKey)
        defaults.set(value.position.rawValue, forKey: percentagePositionDefaultsKey)
        defaults.set(value.textStyle.rawValue, forKey: percentageTextStyleDefaultsKey)
        defaults.set(value.reversed, forKey: reverseBatteryDefaultsKey)
        defaults.set(value.percentageOnly, forKey: percentageOnlyDefaultsKey)
        defaults.set(value.hidesPercentSymbol, forKey: hidesPercentSymbolDefaultsKey)
        defaults.set(value.colorStyle.rawValue, forKey: batteryColorStyleDefaultsKey)
        defaults.set(value.digitWeight.rawValue, forKey: digitWeightKey)
        defaults.set(value.typeface?.rawValue, forKey: "PercentageTypeface")
        defaults.set(value.translucentOutline, forKey: "TranslucentOutline")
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

    // Read both generations of custom levels. Normalize to a single set per
    // direction so a level entered manually cannot also be a second preset.
    static func notificationLevels(_ direction: BatteryNotificationDirection,
                                   defaults: UserDefaults = .standard) -> Set<Int> {
        let charging = direction == .charging
        let presetKey = charging ? chargingNotificationThresholdsDefaultsKey : dischargingNotificationThresholdsDefaultsKey
        let presets = charging ? chargingNotificationPresets : dischargingNotificationPresets
        let fallback = charging ? defaultChargingNotificationThresholds : defaultDischargingNotificationThresholds
        let saved = defaults.array(forKey: presetKey) as? [Int]
        var levels = saved.map { Set($0).intersection(presets) } ?? fallback
        let extraKey = charging ? "AdditionalChargingThresholds" : "AdditionalDischargingThresholds"
        levels.formUnion(defaults.array(forKey: extraKey) as? [Int] ?? [])
        let enabledKey = charging ? customChargingNotificationEnabledDefaultsKey : customDischargingNotificationEnabledDefaultsKey
        if defaults.bool(forKey: enabledKey) {
            let key = charging ? customChargingNotificationPercentageDefaultsKey : customDischargingNotificationPercentageDefaultsKey
            levels.insert(defaults.object(forKey: key) as? Int ?? direction.suggestedLevel)
        }
        return levels.filter(direction.validLevels.contains)
    }

    static func setNotificationLevels(_ levels: Set<Int>, for direction: BatteryNotificationDirection,
                                      defaults: UserDefaults = .standard) {
        let charging = direction == .charging
        let valid = levels.filter(direction.validLevels.contains)
        let presets = charging ? chargingNotificationPresets : dischargingNotificationPresets
        defaults.set(valid.intersection(presets).sorted(), forKey: charging
            ? chargingNotificationThresholdsDefaultsKey : dischargingNotificationThresholdsDefaultsKey)
        defaults.set(valid.subtracting(presets).sorted(), forKey: charging
            ? "AdditionalChargingThresholds" : "AdditionalDischargingThresholds")
        defaults.removeObject(forKey: charging ? customChargingNotificationEnabledDefaultsKey
            : customDischargingNotificationEnabledDefaultsKey)
    }

    static var hasAnyNotificationThreshold: Bool {
        !notificationLevels(.discharging).isEmpty || !notificationLevels(.charging).isEmpty
    }
}
