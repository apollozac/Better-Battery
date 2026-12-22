import Foundation
import OSLog
@preconcurrency import UserNotifications

struct BatteryTonePreferences: Equatable, Sendable {
    private static let volumeKey = "NotificationToneVolume"
    private static let subtleKey = "NotificationToneSubtle"

    var volume: Int { didSet { volume = Self.step(volume) } }
    var subtle: Bool

    init(volume: Int = 100, subtle: Bool = false) {
        self.volume = Self.step(volume)
        self.subtle = subtle
    }

    private static func step(_ value: Int) -> Int {
        (min(100, max(0, value)) + 5) / 10 * 10
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(volume: defaults.object(forKey: volumeKey) as? Int ?? 100,
             subtle: defaults.bool(forKey: subtleKey))
    }

    func store(in defaults: UserDefaults = .standard) {
        defaults.set(volume, forKey: Self.volumeKey)
        defaults.set(subtle, forKey: Self.subtleKey)
    }
}

enum BatteryNotificationSound: String, CaseIterable, Sendable {
    case low = "BetterBattery-Low.wav"
    case critical = "BetterBattery-Critical.wav"
    case target = "BetterBattery-Target.wav"
    case full = "BetterBattery-Full.wav"

    var displayName: String {
        switch self {
        case .low:
            return L10n.tr("Low Battery")
        case .critical:
            return L10n.tr("1% Battery")
        case .target:
            return L10n.tr("Charge Target")
        case .full:
            return L10n.tr("Full Charge")
        }
    }

    // Version names when recordings change, so Notification Center does not
    // reuse a cached lookup for a previous recording.
    var notificationFilename: String {
        switch self {
        case .low: return "better-battery-l1-v3-low.wav"
        case .critical: return "better-battery-l1-v3-critical.wav"
        case .target: return "better-battery-l1-v3-target.wav"
        case .full: return "better-battery-l1-v3-full.wav"
        }
    }

    var sound: UNNotificationSound {
        UNNotificationSound(named: UNNotificationSoundName(rawValue: notificationFilename))
    }

    /// Notification Center still controls delivery, Focus and system volume.
    /// Never play directly or replace a quiet request with an unscaled alert.
    func configuredSound(_ preferences: BatteryTonePreferences = .load()) -> UNNotificationSound? {
        guard preferences.volume > 0 else { return nil }
        if preferences == BatteryTonePreferences() { return sound }
        guard let resources = Bundle.main.resourceURL else { return nil }
        do {
            let destination = try Self.soundDirectory(fileManager: .default)
            let url = try installVariant(preferences, from: resources, to: destination)
            return UNNotificationSound(named: UNNotificationSoundName(rawValue: url.lastPathComponent))
        } catch {
            Logger(subsystem: "com.local.BatteryBar", category: "NotificationSounds")
                .error("Could not prepare battery tone: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    /// Only render a mix when it is actually requested. Versioned names keep
    /// Notification Center's cache separate for each recording, mix and step.
    func installVariant(_ preferences: BatteryTonePreferences, from resources: URL,
                        to destination: URL, fileManager: FileManager = .default) throws -> URL {
        let style = preferences.subtle ? "subtle" : "prominent"
        let name = "\(notificationFilename.dropLast(4))-mix1-\(style)-\(preferences.volume).wav"
        let url = destination.appendingPathComponent(name)
        if fileManager.fileExists(atPath: url.path) { return url }
        var data = try Data(contentsOf: resources.appendingPathComponent(rawValue))
        // The bundled L1 originals have a canonical 44-byte header and
        // 48 kHz mono, signed 16-bit PCM. Reject changes to that contract.
        let header = 44
        let pcmFormat: [UInt8] = [
            16, 0, 0, 0, 1, 0, 1, 0,              // fmt size, PCM, one channel
            0x80, 0xBB, 0, 0, 0, 0x77, 1, 0,      // 48,000 frames/s, 96,000 bytes/s
            2, 0, 16, 0                             // two bytes/frame, 16 bits/sample
        ]
        guard data.count >= header + 9_600, data.count.isMultiple(of: 2),
              data.prefix(4).elementsEqual("RIFF".utf8),
              data[8..<16].elementsEqual("WAVEfmt ".utf8),
              data[16..<36].elementsEqual(pcmFormat),
              data[36..<40].elementsEqual("data".utf8) else { throw CocoaError(.fileReadCorruptFile) }

        let sourceFrames = (data.count - header) / 2
        let frames = preferences.subtle ? sourceFrames * 3 / 4 : sourceFrames
        let gain = Double(preferences.volume) / 100 * (preferences.subtle ? 0.5 : 1)
        // Keep the attack and final note of every cue, including the 1% sigh.
        // A 60 ms release and 10 ms of silence prevent an audible cut.
        let fadeEnd = frames - 480
        let fadeFrames = 2_880
        data.removeLast((sourceFrames - frames) * 2)
        data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            bytes.storeBytes(of: UInt32(frames * 2 + 36).littleEndian, toByteOffset: 4, as: UInt32.self)
            bytes.storeBytes(of: UInt32(frames * 2).littleEndian, toByteOffset: 40, as: UInt32.self)
            for i in 0..<frames {
                let offset = header + i * 2
                let sample = Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
                let fade = preferences.subtle ? Double(min(fadeFrames, max(0, fadeEnd - i))) / Double(fadeFrames) : 1
                let scaled = Int16((Double(sample) * gain * fade).rounded())
                bytes.storeBytes(of: scaled.littleEndian, toByteOffset: offset, as: Int16.self)
            }
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func soundDirectory(fileManager: FileManager) throws -> URL {
        try fileManager.url(
            for: .libraryDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("Sounds", isDirectory: true)
    }

    static func installBundledSounds(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) throws -> Int {
        guard let resources = bundle.resourceURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try install(
            from: resources,
            to: soundDirectory(fileManager: fileManager),
            fileManager: fileManager
        )
    }

    /// Prepare once at launch, without timers or rewriting unchanged files.
    /// The user Library resolves inside the app container in sandboxed builds.
    @discardableResult
    static func install(
        from resources: URL,
        to destination: URL,
        fileManager: FileManager = .default
    ) throws -> Int {
        // Validate every source before modifying the destination.
        let recordings = try allCases.map { sound in
            (sound, try Data(contentsOf: resources.appendingPathComponent(sound.rawValue)))
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        var writes = 0
        for (sound, data) in recordings {
            let url = destination.appendingPathComponent(sound.notificationFilename)
            if (try? Data(contentsOf: url)) == data { continue }
            try data.write(to: url, options: .atomic)
            writes += 1
        }
        return writes
    }

    static func selection(for event: BatteryNotificationEvent) -> Self {
        if event.direction == .discharging {
            return event.percentage <= 1 ? .critical : .low
        }
        // Use the crossed threshold, not the current reading: a jump to 100%
        // crossing only an enabled 80% alert is still a charge-target alert.
        return event.threshold == 100 ? .full : .target
    }
}
