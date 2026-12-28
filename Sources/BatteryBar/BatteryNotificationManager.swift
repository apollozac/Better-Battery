import AppKit
import OSLog
@preconcurrency import UserNotifications

enum BatteryNotificationDirection: Equatable, Sendable {
    case charging
    case discharging

    var validLevels: ClosedRange<Int> { self == .charging ? 2...100 : 1...99 }
    var suggestedLevel: Int { self == .charging ? 90 : 30 }

    func notificationIdentifier(for threshold: Int) -> String {
        self == .charging ? "battery-charging-\(threshold)" : "battery-discharging-\(threshold)"
    }

    func nextLevel(excluding used: Set<Int>) -> Int? {
        if !used.contains(suggestedLevel) { return suggestedLevel }
        return validLevels.filter { !used.contains($0) }.min { abs($0 - suggestedLevel) < abs($1 - suggestedLevel) }
    }
}

struct BatteryNotificationEvent: Equatable, Sendable {
    let threshold: Int
    let percentage: Int
    let direction: BatteryNotificationDirection
}

/// A single in-memory target for the current power source, never a saved preference.
struct OneTimeBatteryAlert: Equatable, Sendable {
    let threshold: Int
    let direction: BatteryNotificationDirection

    static func availableLevels(for snapshot: BatterySnapshot) -> ClosedRange<Int>? {
        if snapshot.isConnectedToPower {
            guard !snapshot.isFullyCharged else { return nil }
            // A displayed 100% can still be finishing its charge.
            return min(100, max(2, snapshot.percentage + 1))...100
        }
        guard snapshot.percentage > 1 else { return nil }
        return 1...(snapshot.percentage - 1)
    }

    init?(threshold: Int, snapshot: BatterySnapshot) {
        guard Self.availableLevels(for: snapshot)?.contains(threshold) == true else { return nil }
        self.threshold = threshold
        direction = snapshot.isConnectedToPower ? .charging : .discharging
    }

    func isApplicable(to snapshot: BatterySnapshot) -> Bool {
        snapshot.isConnectedToPower == (direction == .charging)
    }

    func reached(_ snapshot: BatterySnapshot) -> Bool {
        guard isApplicable(to: snapshot) else { return false }
        if direction == .discharging { return snapshot.percentage <= threshold }
        return snapshot.percentage >= threshold && (threshold != 100 || snapshot.isFullyCharged)
    }
}

enum BatteryNotificationPolicy {
    static func event(
        previousPercentage: Int,
        previouslyFull: Bool = false,
        snapshot: BatterySnapshot,
        chargingThresholds: Set<Int>,
        dischargingThresholds: Set<Int>
    ) -> BatteryNotificationEvent? {
        let currentPercentage = snapshot.percentage
        // The displayed number can reach 100 long before the charging flag
        // clears. Completion can therefore arrive without a percentage change.
        if currentPercentage == 100, snapshot.isFullyCharged,
           (!previouslyFull || previousPercentage < 100), chargingThresholds.contains(100) {
            return BatteryNotificationEvent(threshold: 100, percentage: 100, direction: .charging)
        }
        guard currentPercentage != previousPercentage else {
            return nil
        }

        if currentPercentage > previousPercentage,
           snapshot.isConnectedToPower
        {
            let threshold = chargingThresholds
                .filter {
                    $0 < 100 && previousPercentage < $0 && currentPercentage >= $0
                }
                .max()
            return threshold.map {
                BatteryNotificationEvent(
                    threshold: $0,
                    percentage: currentPercentage,
                    direction: .charging
                )
            }
        }

        if currentPercentage < previousPercentage,
           !snapshot.isConnectedToPower
        {
            let threshold = dischargingThresholds
                .filter {
                    previousPercentage > $0 && currentPercentage <= $0
                }
                .min()
            return threshold.map {
                BatteryNotificationEvent(
                    threshold: $0,
                    percentage: currentPercentage,
                    direction: .discharging
                )
            }
        }

        return nil
    }

    static func title(for event: BatteryNotificationEvent) -> String {
        if event.threshold == 100 && event.direction == .charging {
            return L10n.tr("Battery Fully Charged")
        }
        if event.direction == .discharging {
            return L10n.tr("%d%% Battery Remaining", event.percentage)
        }
        return L10n.tr("Battery Reached %d%%", event.percentage)
    }

    static func body(for event: BatteryNotificationEvent) -> String {
        switch event.direction {
        case .charging:
            return L10n.tr("Your Mac is connected to power.")
        case .discharging:
            return L10n.tr("Your Mac is running on battery power.")
        }
    }
}

/// One deadline per temporary alert. Reposting the same identifier replaces
/// the banner, so its old deadline must never remove the replacement.
@MainActor
final class BatteryAlertAutoClear {
    private var deadlines: [String: Task<Void, Never>] = [:]
    private let delay: Duration
    private let remove: ([String]) -> Void

    init(delay: Duration = .seconds(10), remove: @escaping ([String]) -> Void) {
        self.delay = delay
        self.remove = remove
    }

    /// Suspend the previous deadline while macOS accepts the replacement.
    /// A failed replacement leaves the original notification in place.
    func post(_ id: String, temporary: Bool, send: () async throws -> Void) async rethrows {
        let replacingTemporary = cancel(id)
        do {
            try await send()
        } catch {
            if replacingTemporary { schedule(id) }
            throw error
        }
        if temporary { schedule(id) }
    }

    private func schedule(_ id: String) {
        deadlines[id] = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.clear(id)
        }
    }

    @discardableResult
    private func cancel(_ id: String) -> Bool {
        guard let task = deadlines.removeValue(forKey: id) else { return false }
        task.cancel()
        return true
    }

    func clear(_ id: String) {
        cancel(id)
        remove([id])
    }

    func clearPending() {
        guard !deadlines.isEmpty else { return }
        let ids = Array(deadlines.keys)
        for id in ids { cancel(id) }
        remove(ids)
    }
}

@MainActor
final class BatteryNotificationManager: NSObject,
    UNUserNotificationCenterDelegate
{
    private let center: UNUserNotificationCenter
    private let autoClear: BatteryAlertAutoClear
    // Notification Center can still hold a warning from an earlier run.
    private var coordinator = BatteryNotificationCoordinator(mayHaveTwentyPercentWarning: true)
    var oneTimeAlert: OneTimeBatteryAlert? {
        get { coordinator.oneTimeAlert }
        set { coordinator.oneTimeAlert = newValue }
    }
    private var pendingDelivery: Task<Void, Never>?
    private(set) var canDeliver = false
    private var soundsReady = false
    private let soundLogger = Logger(subsystem: "com.local.BatteryBar", category: "NotificationSounds")

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
        autoClear = BatteryAlertAutoClear { center.removeDeliveredNotifications(withIdentifiers: $0) }
        super.init()
    }

    func start() {
        center.delegate = self
        authorizationStatus()
        prepareSounds()
        // Do not retain an obsolete percentage from a previous run. As with
        // ordinary alerts, the first reading establishes a fresh baseline.
        center.removeDeliveredNotifications(withIdentifiers: [BatteryNotificationDelivery.lowBatteryIdentifier])
    }

    @discardableResult
    private func prepareSounds() -> Bool {
        if soundsReady { return true }
        do {
            let writes = try BatteryNotificationSound.installBundledSounds()
            soundsReady = true
            soundLogger.info("Notification sounds prepared; files installed: \(writes)")
        } catch {
            soundLogger.error("Could not prepare notification sounds: \(error.localizedDescription, privacy: .private)")
        }
        return soundsReady
    }

    func resetForSleep() {
        coordinator.resetForSleep()
    }

    func clearTemporaryAlerts() {
        autoClear.clearPending()
    }

    /// Called on the serialized delivery queue. Do not wait for a banner to
    /// expire here: the next alert or a power-source change can arrive first.
    @discardableResult
    private func post(_ request: UNNotificationRequest) async throws -> Bool {
        let temporary = AppPreferences.autoClearNotifications
        try await autoClear.post(request.identifier, temporary: temporary) {
            try await center.add(request)
        }
        return temporary
    }

    func process(snapshot: BatterySnapshot) {
        let commands = coordinator.process(
            snapshot: snapshot,
            chargingThresholds: AppPreferences.notificationLevels(.charging),
            dischargingThresholds: AppPreferences.notificationLevels(.discharging),
            options: .load()
        )
        guard !commands.isEmpty else { return }
        // Serialize delivery and clearing so a delayed authorization lookup
        // cannot resurrect a low-battery warning after connecting to power.
        let previous = pendingDelivery
        pendingDelivery = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            for command in commands {
                switch command {
                case .clearLowBattery:
                    self.autoClear.clear(BatteryNotificationDelivery.lowBatteryIdentifier)
                case .clearDischarging(let threshold):
                    let id = BatteryNotificationDirection.discharging.notificationIdentifier(for: threshold)
                    self.autoClear.clear(id)
                case .post(let delivery):
                    await self.deliver(delivery)
                }
            }
        }
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { [weak self]
            granted,
            _ in
            DispatchQueue.main.async {
                self?.canDeliver = granted
                completion(granted)
            }
        }
    }

    func sendTestNotification(
        sound: BatteryNotificationSound = .target,
        completion: @escaping (String) -> Void
    ) {
        requestAuthorization { [weak self] granted in
            guard granted, let self else {
                completion(L10n.tr("Allow notifications in System Settings, then try again."))
                return
            }
            let content = UNMutableNotificationContent()
            content.title = L10n.tr("Better Battery Test")
            content.body = L10n.tr("This is the %@ sound. Your selected battery levels will notify you here.", sound.displayName)
            let soundsReady = self.prepareSounds()
            content.sound = sound.configuredSound()
            let request = UNNotificationRequest(identifier: "battery-test-\(sound.notificationFilename)", content: content, trigger: nil)
            let previous = self.pendingDelivery
            self.pendingDelivery = Task { @MainActor [weak self] in
                await previous?.value
                guard let self else { return }
                do {
                    try await self.post(request)
                    completion(soundsReady
                        ? L10n.tr("%@ test sent. Banner visibility and sound follow your macOS notification and Focus settings.", sound.displayName)
                        : L10n.tr("Test sent, but custom sound setup failed. macOS may use its default tone."))
                } catch {
                    completion(L10n.tr("Could not send notification: %@", error.localizedDescription))
                }
            }
        }
    }

    func authorizationStatus(
        completion: @escaping (UNAuthorizationStatus) -> Void = { _ in }
    ) {
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                self?.canDeliver = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                completion(settings.authorizationStatus)
            }
        }
    }

    /// Manual previews use a separate identifier and never touch real battery
    /// readings, alert preferences, or the live warning's state.
    func sendLowBatteryPreview(percentage: Int, completion: @escaping (String) -> Void) {
        let identifier = "battery-low-preview"
        let previous = pendingDelivery
        pendingDelivery = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            if percentage == 0 {
                self.autoClear.clear(identifier)
                completion(L10n.tr("Low-battery preview cleared."))
                return
            }
            guard [5, 4, 1].contains(percentage) else { return }
            do {
                let granted = try await self.center.requestAuthorization(options: [.alert, .sound])
                guard granted else {
                    completion(L10n.tr("Allow notifications in System Settings, then try again."))
                    return
                }
                if percentage != 5 {
                    let delivered = await self.center.deliveredNotifications()
                    guard delivered.contains(where: { $0.request.identifier == identifier }) else {
                        completion(L10n.tr("Start the 5% preview first. Dismissed previews are not brought back."))
                        return
                    }
                }
                self.prepareSounds()
                let event = BatteryNotificationEvent(threshold: percentage, percentage: percentage, direction: .discharging)
                let content = UNMutableNotificationContent()
                content.title = L10n.tr("%d%% Battery Remaining — Preview", percentage)
                content.body = L10n.tr("Simulated battery level. Your actual battery level and alerts are unchanged.")
                content.sound = percentage == 4 ? nil : BatteryNotificationSound.selection(for: event).configuredSound()
                let temporary = try await self.post(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
                completion(temporary
                    ? L10n.tr("Alerts clear after 10 seconds, including the 5% warning. Selected levels still alert you.")
                    : L10n.tr("%d%% preview sent. Choose Alerts/Persistent in macOS notification settings to keep it onscreen.", percentage))
            } catch {
                completion(L10n.tr("Could not send preview: %@", error.localizedDescription))
            }
        }
    }

    private func deliver(_ delivery: BatteryNotificationDelivery) async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        if delivery.onlyIfDelivered {
            let delivered = await center.deliveredNotifications()
            // Respect dismissal. An explicitly selected later threshold can
            // still alert, but quiet percentage refreshes must not resurface it.
            guard delivered.contains(where: { $0.request.identifier == delivery.identifier }) else { return }
        }
        if delivery.playSound { prepareSounds() }
        do {
            try await post(delivery.request)
        } catch {
            soundLogger.error("Could not deliver battery notification: \(error.localizedDescription, privacy: .private)")
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner] : [.banner, .sound]
    }
}

struct BatteryNotificationDelivery: Equatable, Sendable {
    static let lowBatteryIdentifier = "battery-low-live"
    let identifier: String
    let event: BatteryNotificationEvent
    var playSound = true
    var onlyIfDelivered = false
    var extra: BatteryExtraAlert?

    var request: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = BatteryNotificationPolicy.title(for: event)
        content.body = identifier == Self.lowBatteryIdentifier
            ? L10n.tr("Connect your Mac to power. This warning updates as your battery level changes.")
            : BatteryNotificationPolicy.body(for: event)
        switch extra {
        case .disconnected:
            content.title = L10n.tr("Switched to battery")
            content.body = L10n.tr("Your Mac switched to battery power.")
        case .slowCharge:
            content.title = L10n.tr("Slow charging")
            content.body = L10n.tr("Battery gained less than 5% in 30 minutes.")
        case .timeLeft(let minutes):
            content.title = L10n.tr("About %@ remaining", BatterySnapshot.formattedDuration(minutes: minutes))
            content.body = BatteryNotificationPolicy.title(for: event)
        case .repeatLow, nil: break
        }
        content.sound = playSound ? BatteryNotificationSound.selection(for: event).configuredSound() : nil
        return UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    }
}

enum BatteryNotificationCommand: Equatable, Sendable {
    case post(BatteryNotificationDelivery)
    case clearLowBattery
    case clearDischarging(Int)
}

/// One live warning at 5% and below, using existing power-source callbacks.
/// Selected alerts sound; intermediate updates are silent.
struct BatteryNotificationCoordinator {
    var oneTimeAlert: OneTimeBatteryAlert?
    private var tracker = BatteryNotificationTracker()
    private var lowBatteryPercentage: Int?
    private var rules = BatteryAlertRules()
    private var hasRepeat = false
    private var mayHaveTwentyPercentWarning: Bool

    init(mayHaveTwentyPercentWarning: Bool = false) {
        self.mayHaveTwentyPercentWarning = mayHaveTwentyPercentWarning
    }

    mutating func resetForSleep() {
        rules.resetForSleep()
    }

    mutating func process(
        snapshot: BatterySnapshot,
        chargingThresholds: Set<Int>,
        dischargingThresholds: Set<Int>,
        options: BatteryAlertOptions = .init(),
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> [BatteryNotificationCommand] {
        let extra = rules.observe(snapshot, options: options, now: now)
        var event = tracker.process(snapshot: snapshot, chargingThresholds: chargingThresholds,
                                    dischargingThresholds: dischargingThresholds)
        // A skipped level or simultaneous recurring alert consumes the target
        // too. A one-time 5% alert must not enable ongoing low-battery updates.
        if let alert = oneTimeAlert {
            if !alert.isApplicable(to: snapshot) {
                oneTimeAlert = nil
            } else if alert.reached(snapshot) {
                oneTimeAlert = nil
                if event == nil || alert.threshold == 100 || alert.threshold == 1 {
                    event = BatteryNotificationEvent(threshold: alert.threshold,
                        percentage: snapshot.percentage, direction: alert.direction)
                }
            }
        }
        let critical = !snapshot.isConnectedToPower && snapshot.percentage <= 5
        if !critical || !options.repeatLow { hasRepeat = false }
        if extra == .repeatLow { hasRepeat = true }
        let inLowBatteryRange = critical && (dischargingThresholds.contains(5) || hasRepeat)
        var commands: [BatteryNotificationCommand] = []
        // A wake or relaunch may skip 21% and even resume at full charge.
        if mayHaveTwentyPercentWarning, snapshot.isConnectedToPower, snapshot.percentage > 20 {
            commands.append(.clearDischarging(20))
            mayHaveTwentyPercentWarning = false
        }
        if !inLowBatteryRange, lowBatteryPercentage != nil {
            lowBatteryPercentage = nil
            commands.append(.clearLowBattery)
        }
        if critical && (event != nil || extra != nil) { rules.soundedLowWarning(at: now) }
        // One sound per reading. Explicit level alerts take precedence over
        // extra reminders, which in turn take precedence over a quiet refresh.
        if event == nil, let extra {
            let id: String
            switch extra {
            case .disconnected: id = "battery-disconnected"
            case .slowCharge: id = "battery-slow-charge"
            case .timeLeft: id = "battery-time-left"
            case .repeatLow:
                id = BatteryNotificationDelivery.lowBatteryIdentifier
                lowBatteryPercentage = snapshot.percentage
            }
            let reminder = BatteryNotificationEvent(threshold: snapshot.percentage, percentage: snapshot.percentage,
                direction: snapshot.isConnectedToPower ? .charging : .discharging)
            commands.append(.post(.init(identifier: id, event: reminder, extra: extra)))
        }
        if inLowBatteryRange, let event {
            lowBatteryPercentage = snapshot.percentage
            commands.append(.post(BatteryNotificationDelivery(
                identifier: BatteryNotificationDelivery.lowBatteryIdentifier, event: event
            )))
        } else if inLowBatteryRange, let previous = lowBatteryPercentage,
                  previous != snapshot.percentage {
            lowBatteryPercentage = snapshot.percentage
            commands.append(.post(BatteryNotificationDelivery(
                identifier: BatteryNotificationDelivery.lowBatteryIdentifier,
                event: BatteryNotificationEvent(threshold: 5, percentage: snapshot.percentage, direction: .discharging),
                playSound: false, onlyIfDelivered: true
            )))
        } else if let event {
            if event.direction == .discharging, event.threshold == 20 {
                mayHaveTwentyPercentWarning = true
            }
            let id = event.direction.notificationIdentifier(for: event.threshold)
            commands.append(.post(BatteryNotificationDelivery(identifier: id, event: event)))
        }
        return commands
    }
}

/// First readings and power-source changes establish a baseline. Subsequent
/// readings notify on every crossing, including thresholds crossed while asleep.
struct BatteryNotificationTracker {
    private var previous: BatterySnapshot?

    mutating func process(
        snapshot: BatterySnapshot,
        chargingThresholds: Set<Int>,
        dischargingThresholds: Set<Int>
    ) -> BatteryNotificationEvent? {
        defer { previous = snapshot }
        guard let previous else { return nil }
        guard previous.isConnectedToPower == snapshot.isConnectedToPower else {
            return nil
        }
        return BatteryNotificationPolicy.event(
            previousPercentage: previous.percentage, previouslyFull: previous.isFullyCharged, snapshot: snapshot,
            chargingThresholds: chargingThresholds, dischargingThresholds: dischargingThresholds
        )
    }
}
