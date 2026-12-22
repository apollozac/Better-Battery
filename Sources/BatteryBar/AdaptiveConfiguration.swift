import Foundation

/// The order here is also the order shown in Settings. Low battery takes
/// precedence over Low Power Mode, but never masks an attached adapter.
enum AdaptiveState: String, Codable, CaseIterable {
    case below10, below20, lowPower, onBattery, charging, fullyCharged, pluggedIn

    static func current(_ snapshot: BatterySnapshot, lowPower: Bool) -> Self {
        if snapshot.isConnectedToPower {
            if snapshot.isFullyCharged { return .fullyCharged }
            return snapshot.isCharging || snapshot.isFinishingCharge ? .charging : .pluggedIn
        }
        if snapshot.percentage < 10 { return .below10 }
        if snapshot.percentage < 20 { return .below20 }
        return lowPower ? .lowPower : .onBattery
    }

    var title: String {
        switch self {
        case .below10: L10n.tr("Below %@", L10n.percentage(10))
        case .below20: L10n.tr("Below %@", L10n.percentage(20))
        case .lowPower: L10n.tr("Low Power Mode")
        case .onBattery: L10n.tr("On Battery")
        case .charging: L10n.tr("Charging")
        case .fullyCharged: L10n.tr("Fully Charged")
        case .pluggedIn: L10n.tr("Not Charging")
        }
    }

    var example: BatterySnapshot {
        let level = switch self {
        case .below10: 7
        case .below20: 15
        case .lowPower: 44
        case .onBattery: 72
        case .charging: 80
        case .fullyCharged: 100
        case .pluggedIn: 85
        }
        let connected = self == .charging || self == .fullyCharged || self == .pluggedIn
        return BatterySnapshot(percentage: level, isCharging: self == .charging, isConnectedToPower: connected,
            minutesRemaining: connected ? nil : level * 5 + level / 3, minutesToFull: self == .charging ? 41 : nil)
    }

    var formats: [IndicatorFormat] {
        switch self {
        case .fullyCharged, .pluggedIn: [.percentage]
        default: IndicatorFormat.allCases.filter { $0 != (self == .charging ? .until : .fullAt) }
        }
    }
}

struct IndicatorConfiguration: Equatable {
    var appearance: BatteryPreviewAppearance
    var format: IndicatorFormat
    var iconOnly = false
    var amber = false

    func title(for snapshot: BatterySnapshot?, now: Date) -> String {
        guard let snapshot else { return "—" }
        return iconOnly ? "" : format.title(for: snapshot, appearance: appearance, now: now)
    }
}

struct AdaptiveConfiguration: Equatable, Codable {
    enum Look: Equatable, Codable {
        case general, preset(BatteryAppearancePreset), iconOnly, emphasis, amber

        var title: String {
            switch self {
            case .general: L10n.tr("Use General")
            case .preset(let preset): preset.title
            case .iconOnly: L10n.tr("Icon Only")
            case .emphasis: L10n.tr("Emphasis")
            case .amber: L10n.tr("Amber")
            }
        }
    }

    struct Rule: Equatable, Codable {
        var look: Look
        var format: IndicatorFormat?

        func resolve(_ base: IndicatorConfiguration) -> IndicatorConfiguration {
            var result = base
            result.format = format ?? base.format
            switch look {
            case .general: break
            case .preset(let preset): result.appearance = preset.resolved(for: base.appearance)
            case .iconOnly:
                result.appearance.percentageOnly = false
                result.iconOnly = true
            case .emphasis:
                result.appearance = BatteryAppearancePreset.color.resolved(for: base.appearance)
                result.appearance.digitWeight = .semibold
            case .amber:
                result.appearance.percentageOnly = false
                result.amber = true
            }
            return result
        }
    }

    enum Template: CaseIterable {
        case color, minimal, classic

        var title: String {
            switch self {
            case .color: L10n.tr("Color")
            case .minimal: L10n.tr("Minimal")
            case .classic: L10n.tr("Classic")
            }
        }

        var rules: [AdaptiveState: Rule] {
            switch self {
            case .color:
                [.below10: Rule(look: .emphasis), .below20: Rule(look: .emphasis),
                 .lowPower: Rule(look: .amber), .onBattery: Rule(look: .preset(.classic)),
                 .charging: Rule(look: .preset(.color)), .fullyCharged: Rule(look: .iconOnly),
                 .pluggedIn: Rule(look: .general)]
            case .minimal:
                [.below10: Rule(look: .preset(.numberOnly)), .below20: Rule(look: .preset(.numberOnly)),
                 .lowPower: Rule(look: .iconOnly), .onBattery: Rule(look: .iconOnly),
                 .charging: Rule(look: .preset(.compact), format: .compactTime),
                 .fullyCharged: Rule(look: .iconOnly), .pluggedIn: Rule(look: .iconOnly)]
            case .classic:
                Dictionary(uniqueKeysWithValues: AdaptiveState.allCases.map {
                    ($0, Rule(look: .preset(.classic), format: $0 == .charging ? .fullAt : nil))
                })
            }
        }
    }

    var enabled = false
    var rules = Template.color.rules
    var template: Template? { Template.allCases.first { $0.rules == rules } }

    subscript(_ state: AdaptiveState) -> Rule {
        get { rules[state] ?? Rule(look: .general) }
        set { rules[state] = newValue }
    }

    func resolve(_ base: IndicatorConfiguration, snapshot: BatterySnapshot?, lowPower: Bool) -> IndicatorConfiguration {
        guard enabled, let snapshot else { return base }
        return self[.current(snapshot, lowPower: lowPower)].resolve(base)
    }

    mutating func removeDeletedPresets(keeping saved: [SavedConfiguration]) {
        for state in AdaptiveState.allCases {
            if case .preset(.saved(let item)) = self[state].look, !saved.contains(item) {
                self[state].look = .general
            }
        }
    }

    private static let key = "AdaptiveConfiguration.v1"

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func store(in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
        NotificationCenter.default.post(name: AppPreferences.displayModeDidChangeNotification, object: nil)
    }
}

extension AppPreferences {
    static var indicatorFormat: IndicatorFormat {
        get { IndicatorFormat(rawValue: UserDefaults.standard.string(forKey: "IndicatorFormat") ?? "") ?? .percentage }
        set {
            guard newValue != indicatorFormat else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: "IndicatorFormat")
            NotificationCenter.default.post(name: displayModeDidChangeNotification, object: nil)
        }
    }

    static var baseIndicator: IndicatorConfiguration {
        IndicatorConfiguration(appearance: .current, format: indicatorFormat)
    }
}
