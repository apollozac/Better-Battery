import Foundation

struct BatteryAlertOptions: Equatable {
    static let timeChoices = [0, 15, 30, 60]
    var disconnect = false
    var slowCharge = false
    var minutes = 0
    var repeatLow = false

    var enabled: Bool { disconnect || slowCharge || minutes > 0 || repeatLow }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        let minutes = defaults.integer(forKey: "Alert.TimeLeft")
        return Self(disconnect: defaults.bool(forKey: "Alert.PowerDisconnect"),
                    slowCharge: defaults.bool(forKey: "Alert.SlowCharge"),
                    minutes: timeChoices.contains(minutes) ? minutes : 0,
                    repeatLow: defaults.bool(forKey: "Alert.RepeatLow"))
    }

    func store(in defaults: UserDefaults = .standard) {
        defaults.set(disconnect, forKey: "Alert.PowerDisconnect")
        defaults.set(slowCharge, forKey: "Alert.SlowCharge")
        defaults.set(minutes, forKey: "Alert.TimeLeft")
        defaults.set(repeatLow, forKey: "Alert.RepeatLow")
    }
}

enum BatteryExtraAlert: Equatable, Sendable {
    case disconnected, slowCharge, timeLeft(Int), repeatLow
}

/// Derive alerts from existing power events, not additional reads or timers.
/// All durations use uptime, never calendar time or a future scheduled alert.
struct BatteryAlertRules {
    private var previous: BatterySnapshot?
    private var lastOptions = BatteryAlertOptions()
    private var lastTime: TimeInterval?
    private var chargingStart: (time: TimeInterval, level: Int)?
    private var slowChargeReported = false
    private var timeArmed = false
    private var timeReported = false
    private var criticalStart: TimeInterval?

    mutating func resetForSleep() {
        let alreadyReported = slowChargeReported
        self = Self()
        slowChargeReported = alreadyReported
    }

    mutating func observe(_ snapshot: BatterySnapshot, options: BatteryAlertOptions,
                          now: TimeInterval) -> BatteryExtraAlert? {
        guard now.isFinite else { return nil }
        if let lastTime, now < lastTime { resetForSleep() }
        defer {
            previous = snapshot
            lastOptions = options
            lastTime = now
        }
        if snapshot.isConnectedToPower {
            criticalStart = nil
            timeArmed = false
            timeReported = false
            guard options.slowCharge, snapshot.isCharging, !snapshot.isFinishingCharge,
                  !snapshot.isFullyCharged, snapshot.percentage < 80, !slowChargeReported else {
                chargingStart = nil
                return nil
            }
            // Reject long gaps: a pair of isolated readings cannot establish
            // that the Mac was actively charging throughout the interval.
            guard let start = chargingStart, let lastTime, now - lastTime <= 600 else {
                chargingStart = (now, snapshot.percentage)
                return nil
            }
            guard now - start.time >= 1800 else { return nil }
            chargingStart = (now, snapshot.percentage)
            guard snapshot.percentage - start.level < 5 else { return nil }
            slowChargeReported = true
            return .slowCharge
        }
        chargingStart = nil
        slowChargeReported = false
        if options.minutes != lastOptions.minutes {
            timeArmed = false
            timeReported = false
        }
        var alert: BatteryExtraAlert?
        if options.disconnect, previous?.isConnectedToPower == true { alert = .disconnected }
        if options.minutes > 0, let minutes = snapshot.minutesRemaining, (1..<65_535).contains(minutes) {
            if minutes > options.minutes + (timeReported ? 5 : 0) {
                timeArmed = true
            } else if minutes <= options.minutes, timeArmed {
                timeArmed = false
                timeReported = true
                alert = .timeLeft(minutes)
            }
        }
        if options.repeatLow && snapshot.percentage <= 5 {
            if let start = criticalStart {
                if now - start >= 300 {
                    criticalStart = now
                    alert = .repeatLow
                }
            } else {
                criticalStart = now
            }
        } else {
            criticalStart = nil
        }
        return alert
    }

    mutating func soundedLowWarning(at now: TimeInterval) {
        if criticalStart != nil { criticalStart = now }
    }
}
