import CryptoKit
import Foundation
import XCTest
@testable import BatteryBar

final class BatteryNotificationSoundTests: XCTestCase {
    func testTonePreferencesKeepProminentDefaultAndExplicitSilence() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = BatteryTonePreferences.load(from: defaults)
        XCTAssertEqual(preferences, BatteryTonePreferences(volume: 100, subtle: false))
        for tone in BatteryNotificationSound.allCases {
            XCTAssertNotNil(tone.configuredSound(preferences))
        }
        preferences.subtle = true
        preferences.volume = 0
        preferences.store(in: defaults)
        XCTAssertEqual(BatteryTonePreferences.load(from: defaults), preferences)
        for tone in BatteryNotificationSound.allCases {
            XCTAssertNil(tone.configuredSound(preferences))
        }
        preferences.volume = 57
        XCTAssertEqual(preferences.volume, 60)
        XCTAssertEqual(BatteryTonePreferences(volume: .max).volume, 100)
        XCTAssertEqual(BatteryTonePreferences(volume: .min).volume, 0)
    }

    func testQuietMixesAreDistinctScaledAndCached() throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        var names = Set<String>()
        for tone in BatteryNotificationSound.allCases {
            let source = resourceURL(for: tone)
            let original = [UInt8](try Data(contentsOf: source))
            let frames = (original.count - 44) / 2
            for subtle in [false, true] {
                let preferences = BatteryTonePreferences(volume: 60, subtle: subtle)
                let url = try tone.installVariant(preferences, from: source.deletingLastPathComponent(), to: destination)
                XCTAssertTrue(names.insert(url.lastPathComponent).inserted)
                XCTAssertNotEqual(url.lastPathComponent, tone.notificationFilename)
                let bytes = [UInt8](try Data(contentsOf: url))
                let count = subtle ? frames * 3 / 4 : frames
                XCTAssertEqual(bytes.count, 44 + count * 2)
                XCTAssertEqual(Int(uint32(bytes, at: 4)), bytes.count - 8)
                XCTAssertEqual(Int(uint32(bytes, at: 40)), bytes.count - 44)
                XCTAssertEqual(bytes[8..<40], original[8..<40])
                XCTAssertTrue(bytes.suffix(960).allSatisfy { $0 == 0 })
                let gain = subtle ? 0.3 : 0.6
                for frame in stride(from: 0, to: count - 3360, by: 61) {
                    let offset = 44 + frame * 2
                    let input = Int16(bitPattern: uint16(original, at: offset))
                    let output = Int16(bitPattern: uint16(bytes, at: offset))
                    XCTAssertEqual(Double(output), Double(input) * gain, accuracy: 0.51)
                }
                // A second lookup works even without access to the originals.
                XCTAssertEqual(try tone.installVariant(preferences, from: destination, to: destination), url)
            }
            XCTAssertEqual(try Data(contentsOf: source), Data(original))
        }
    }

    func testInstallationPreservesRecordingsAndSkipsUnchangedFiles() throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let source = resourceURL(for: .low).deletingLastPathComponent()
        XCTAssertEqual(try BatteryNotificationSound.install(from: source, to: destination), 4)
        var dates: [URL: Date] = [:]
        for sound in BatteryNotificationSound.allCases {
            let url = destination.appendingPathComponent(sound.notificationFilename)
            XCTAssertNotEqual(sound.notificationFilename, sound.rawValue)
            XCTAssertTrue(sound.notificationFilename.hasPrefix("better-battery-l1-v3-"))
            XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: resourceURL(for: sound)))
            dates[url] = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        XCTAssertEqual(Set(BatteryNotificationSound.allCases.map(\.notificationFilename)).count, 4)
        XCTAssertEqual(try BatteryNotificationSound.install(from: source, to: destination), 0)
        for (url, date) in dates {
            XCTAssertEqual(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date)
        }
        let unrelated = destination.appendingPathComponent("another-app.wav")
        try Data([1, 2, 3]).write(to: unrelated)
        try Data([0]).write(to: destination.appendingPathComponent(BatteryNotificationSound.low.notificationFilename))
        XCTAssertEqual(try BatteryNotificationSound.install(from: source, to: destination), 1)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([1, 2, 3]))
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent(BatteryNotificationSound.low.notificationFilename)),
            try Data(contentsOf: resourceURL(for: .low))
        )
    }

    func testMissingSourceDoesNotCreateSoundDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("Sounds")
        XCTAssertThrowsError(try BatteryNotificationSound.install(from: root, to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testInvalidDestinationReportsInstallationFailure() throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        try Data([1]).write(to: destination)
        XCTAssertThrowsError(try BatteryNotificationSound.install(
            from: resourceURL(for: .low).deletingLastPathComponent(), to: destination
        ))
        XCTAssertEqual(try Data(contentsOf: destination), Data([1]))
    }

    func testSoundNamesAndFiles() {
        XCTAssertEqual(BatteryNotificationSound.allCases, [.low, .critical, .target, .full])
        XCTAssertEqual(BatteryNotificationSound.critical.displayName, L10n.tr("1% Battery"))
        XCTAssertEqual(BatteryNotificationSound.low.displayName, L10n.tr("Low Battery"))
        XCTAssertEqual(BatteryNotificationSound.target.displayName, L10n.tr("Charge Target"))
        XCTAssertEqual(BatteryNotificationSound.full.displayName, L10n.tr("Full Charge"))
        XCTAssertEqual(BatteryNotificationSound.low.rawValue, "BetterBattery-Low.wav")
        XCTAssertEqual(BatteryNotificationSound.target.rawValue, "BetterBattery-Target.wav")
        XCTAssertEqual(BatteryNotificationSound.full.rawValue, "BetterBattery-Full.wav")
    }

    func testDischargingAboveOnePercentUsesLowSound() {
        for threshold in [5, 10, 20, 35, 80, 100] {
            let event = BatteryNotificationEvent(
                threshold: threshold,
                percentage: max(0, threshold - 1),
                direction: .discharging
            )
            XCTAssertEqual(BatteryNotificationSound.selection(for: event), .low)
        }
    }

    func testOnePercentAndSkippedCriticalLevelUseSadTone() {
        for threshold in [1, 5, 20] {
            for percentage in [0, 1] {
                XCTAssertEqual(BatteryNotificationSound.selection(for: BatteryNotificationEvent(
                    threshold: threshold, percentage: percentage, direction: .discharging
                )), .critical)
            }
        }
    }

    func testChargingTargetsBelowOneHundredUseTargetSound() {
        for threshold in [1, 20, 50, 80, 95, 99] {
            let event = BatteryNotificationEvent(
                threshold: threshold,
                percentage: 100,
                direction: .charging
            )
            XCTAssertEqual(BatteryNotificationSound.selection(for: event), .target)
        }
    }

    func testOneHundredPercentChargingThresholdUsesFullSound() {
        let event = BatteryNotificationEvent(
            threshold: 100,
            percentage: 100,
            direction: .charging
        )
        XCTAssertEqual(BatteryNotificationSound.selection(for: event), .full)
    }

    func testJumpToOneHundredKeepsEnabledEightyPercentTargetSound() throws {
        let event = try XCTUnwrap(BatteryNotificationPolicy.event(
            previousPercentage: 79,
            snapshot: fullyChargedSnapshot,
            chargingThresholds: [80],
            dischargingThresholds: []
        ))
        XCTAssertEqual(event.threshold, 80)
        XCTAssertEqual(event.percentage, 100)
        XCTAssertEqual(BatteryNotificationSound.selection(for: event), .target)
    }

    func testJumpAcrossEnabledFullThresholdUsesFullSound() throws {
        let event = try XCTUnwrap(BatteryNotificationPolicy.event(
            previousPercentage: 79,
            snapshot: fullyChargedSnapshot,
            chargingThresholds: [80, 100],
            dischargingThresholds: []
        ))
        XCTAssertEqual(event.threshold, 100)
        XCTAssertEqual(BatteryNotificationSound.selection(for: event), .full)
    }

    func testResourcesMatchLouderL1AndCriticalFilesExactly() throws {
        let expectedHashes: [BatteryNotificationSound: String] = [
            .low: "ca1aed19b227607979b58781683054d7fccf5b45e90fa359271e9bd17d1b6294",
            .target: "f0395ff0dffbe3ac49ab35f9551922709c9f421ea7aec865db162a57e543dea5",
            .full: "fee6ce70791549f8aa1733cd72c88182574c32e5a354369ec2a833c15eb45b92",
            .critical: "ad92bb6bb57d46c59c52ed504a8fafdcc301463b7e04660897527b37d41678a7"
        ]
        for sound in BatteryNotificationSound.allCases {
            let data = try Data(contentsOf: resourceURL(for: sound))
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(hash, expectedHashes[sound], sound.rawValue)
        }
    }

    func testResourcesAreShortUnclippedMonoPCMWithSilentBoundaries() throws {
        for sound in BatteryNotificationSound.allCases {
            let bytes = [UInt8](try Data(contentsOf: resourceURL(for: sound)))
            XCTAssertGreaterThanOrEqual(bytes.count, 44, sound.rawValue)
            guard bytes.count >= 44 else { continue }
            XCTAssertEqual(String(bytes: bytes[0..<4], encoding: .ascii), "RIFF")
            XCTAssertEqual(String(bytes: bytes[8..<12], encoding: .ascii), "WAVE")
            XCTAssertEqual(Int(uint32(bytes, at: 4)) + 8, bytes.count)

            var format: [UInt8]?
            var audio: [UInt8]?
            var offset = 12
            while offset + 8 <= bytes.count {
                let size = Int(uint32(bytes, at: offset + 4))
                let start = offset + 8
                let end = start + size
                XCTAssertLessThanOrEqual(end, bytes.count, sound.rawValue)
                guard end <= bytes.count else { break }
                let chunk = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii)
                if chunk == "fmt " { format = Array(bytes[start..<end]) }
                if chunk == "data" { audio = Array(bytes[start..<end]) }
                offset = end + size % 2
            }
            let fmt = try XCTUnwrap(format, sound.rawValue)
            let pcm = try XCTUnwrap(audio, sound.rawValue)
            XCTAssertGreaterThanOrEqual(fmt.count, 16)
            guard fmt.count >= 16 else { continue }
            XCTAssertEqual(uint16(fmt, at: 0), 1, "Uncompressed PCM")
            XCTAssertEqual(uint16(fmt, at: 2), 1, "Mono")
            XCTAssertEqual(uint32(fmt, at: 4), 48_000)
            XCTAssertEqual(uint32(fmt, at: 8), 96_000, "Bytes per second")
            XCTAssertEqual(uint16(fmt, at: 12), 2, "Block alignment")
            XCTAssertEqual(uint16(fmt, at: 14), 16, "Bits per sample")
            XCTAssertEqual(pcm.count % 2, 0)
            guard pcm.count % 2 == 0 else { continue }

            let samples = stride(from: 0, to: pcm.count, by: 2).map {
                Int(Int16(bitPattern: uint16(pcm, at: $0)))
            }
            let duration = Double(samples.count) / 48_000
            XCTAssertGreaterThanOrEqual(duration, 0.45, sound.rawValue)
            XCTAssertLessThanOrEqual(duration, sound == .critical ? 1.5 : 1.1, sound.rawValue)
            XCTAssertTrue(samples.prefix(480).allSatisfy { $0 == 0 }, sound.rawValue)
            XCTAssertTrue(samples.suffix(480).allSatisfy { $0 == 0 }, sound.rawValue)
            let peak = try XCTUnwrap(samples.map { abs($0) }.max())
            XCTAssertGreaterThan(peak, 0, sound.rawValue)
            XCTAssertEqual(20 * log10(Double(peak) / 32_768), -1.5, accuracy: 0.01, sound.rawValue)
            let window = 4800
            let rms = stride(from: 0, through: samples.count - window, by: window / 4).map { offset in
                sqrt(samples[offset..<(offset + window)].reduce(0.0) { $0 + pow(Double($1) / 32_768, 2) } / Double(window))
            }.max()!
            // A loud transient alone isn't enough. Keep the strongest 100 ms
            // of each tone within a narrow, sustained loudness range.
            XCTAssertEqual(20 * log10(rms), -6.0, accuracy: 0.5, sound.rawValue)
        }
    }

    private var fullyChargedSnapshot: BatterySnapshot {
        BatterySnapshot(
            percentage: 100,
            isCharging: false,
            isConnectedToPower: true,
            minutesRemaining: nil
        )
    }

    private func resourceURL(for sound: BatteryNotificationSound) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Sounds")
            .appendingPathComponent(sound.rawValue)
    }

    private func uint16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
}
