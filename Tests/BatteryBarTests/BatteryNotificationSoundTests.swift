import CryptoKit
import Foundation
import XCTest
@testable import BatteryBar

final class BatteryNotificationSoundTests: XCTestCase {
    func testInstallationPreservesRecordingsAndSkipsUnchangedFiles() throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let source = resourceURL(for: .low).deletingLastPathComponent()
        XCTAssertEqual(try BatteryNotificationSound.install(from: source, to: destination), 4)
        var dates: [URL: Date] = [:]
        for sound in BatteryNotificationSound.allCases {
            let url = destination.appendingPathComponent(sound.notificationFilename)
            XCTAssertNotEqual(sound.notificationFilename, sound.rawValue)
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
            .low: "259037785f0e523373d813e5ebc82690fa74603a4d52ce4d13ffc744b21ae217",
            .target: "640399143f7079406f02759e4397cf95a2b8539d53f09e21ea1db6dea7cd9c02",
            .full: "b057b442ff244b9e1b03a3ba451df32ff65c6f1b36e524686fb0731beaa90392",
            .critical: "929eee62d83d0a2814b7c5e5984083494b8c62ebfe8eed17aa9fe6b804642644"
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
            XCTAssertLessThan(Double(peak) / 32_768, pow(10, -4.0 / 20), sound.rawValue)
            let window = 4800
            let rms = stride(from: 0, through: samples.count - window, by: window / 4).map { offset in
                sqrt(samples[offset..<(offset + window)].reduce(0.0) { $0 + pow(Double($1) / 32_768, 2) } / Double(window))
            }.max()!
            XCTAssertEqual(20 * log10(rms), -14.5, accuracy: 0.01, sound.rawValue)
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
