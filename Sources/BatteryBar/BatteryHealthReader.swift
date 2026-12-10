import Darwin
import Foundation
#if APP_STORE
import IOKit
#endif

struct BatteryHealthSnapshot: Equatable {
    let condition: String?
    let maximumCapacity: Int?
    let cycleCount: Int?
}

/// Apple's published cycle-count benchmark, not a countdown to battery failure.
/// Resolve the immutable hardware model once, without launching another process.
enum BatteryCycleLimit {
    static let current: Int? = {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0,
              size > 1, size <= 256 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        let result = bytes.withUnsafeMutableBytes { buffer in
            sysctlbyname("hw.model", buffer.baseAddress, &size, nil, 0)
        }
        guard result == 0, size > 1, size <= bytes.count,
              let terminator = bytes.prefix(size).firstIndex(of: 0),
              let identifier = String(bytes: bytes[..<terminator], encoding: .utf8) else { return nil }
        return limit(for: identifier)
    }()

    static func limit(for identifier: String) -> Int? {
        thousandCycleModels.contains(identifier) ? 1_000 : nil
    }

    // Verified 2026-12-10. Only exact, individually verified model identifiers
    // belong here. Future Macs, desktops, and other unmapped models return nil.
    // Cycle limits: https://support.apple.com/en-ie/102888 (2026-11-08 table).
    // macOS 27 models: https://support.apple.com/en-us/127255
    // Air identifiers: https://support.apple.com/en-ge/102869
    // Pro identifiers: https://support.apple.com/en-us/108052
    private static let thousandCycleModels: Set<String> = [
        // MacBook Air: M1 (2020), M2 (2022/2023), M3 (2024), M4 (2025), M5 (2026).
        "MacBookAir10,1", "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13",
        "Mac16,12", "Mac16,13", "Mac17,3", "Mac17,4",

        // MacBook Pro: M1 (2020), 14/16-inch M1 Pro and M1 Max (2021).
        "MacBookPro17,1", "MacBookPro18,1", "MacBookPro18,2", "MacBookPro18,3", "MacBookPro18,4",
        // 13-inch M2 (2022), 14/16-inch M2 Pro and M2 Max (2023).
        "Mac14,7", "Mac14,5", "Mac14,9", "Mac14,6", "Mac14,10",
        // M3, M3 Pro and M3 Max (November 2023).
        "Mac15,3", "Mac15,6", "Mac15,8", "Mac15,10", "Mac15,7", "Mac15,9", "Mac15,11",
        // M4, M4 Pro and M4 Max (2024).
        "Mac16,1", "Mac16,6", "Mac16,8", "Mac16,7", "Mac16,5",
        // M5 (2025), M5 Pro and M5 Max (2026).
        "Mac17,2", "Mac17,7", "Mac17,9", "Mac17,6", "Mac17,8",
        // PROLED XDR M5 Pro/Max and 14-inch M6 (2026).
        "Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12", "Mac18,1",

        // MacBook Neo: Apple publishes its 1,000-cycle limit; the exact identifier
        // is independently corroborated by these hardware inventories:
        // https://appledb.dev/device-selection/MacBook-Neo.html
        // https://everymac.com/systems/apple/macbook-neo/macbook-neo-faq/differences-between-macbook-neo-2026-models.html
        "Mac17,5"
    ]
}

struct BatteryHealthReader {
    func currentSnapshot() -> BatteryHealthSnapshot? {
#if APP_STORE
        guard let properties = Self.smartBatteryProperties() else {
            return nil
        }

        let batteryData = properties["BatteryData"] as? [String: Any]
        let condition = properties["BatteryHealth"] as? String
        let cycleCount = Self.integer(
            properties["CycleCount"] ?? batteryData?["CycleCount"]
        )

        guard condition != nil || cycleCount != nil else {
            return nil
        }

        return BatteryHealthSnapshot(
            condition: condition,
            maximumCapacity: nil,
            cycleCount: cycleCount
        )
#else
        let process = Process()
        let output = Pipe()

        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            return nil
        }

        return Self.parse(data: data)
#endif
    }

#if APP_STORE
    private static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        var unmanagedProperties: Unmanaged<CFMutableDictionary>?
        let result = IORegistryEntryCreateCFProperties(
            service,
            &unmanagedProperties,
            kCFAllocatorDefault,
            0
        )
        guard
            result == KERN_SUCCESS,
            let properties = unmanagedProperties?.takeRetainedValue()
                as? [String: Any]
        else {
            return nil
        }
        return properties
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        return value as? Int
    }
#endif

    static func parse(data: Data) -> BatteryHealthSnapshot? {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let items = root["SPPowerDataType"] as? [[String: Any]],
            let health = items.compactMap({
                $0["sppower_battery_health_info"] as? [String: Any]
            }).first
        else {
            return nil
        }

        let condition = health["sppower_battery_health"] as? String
        let cycleCount = health["sppower_battery_cycle_count"] as? Int
        let capacityString = health["sppower_battery_health_maximum_capacity"] as? String
        let maximumCapacity = capacityString.flatMap {
            Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "%")))
        }

        guard condition != nil || cycleCount != nil || maximumCapacity != nil else {
            return nil
        }

        return BatteryHealthSnapshot(
            condition: condition,
            maximumCapacity: maximumCapacity,
            cycleCount: cycleCount
        )
    }
}
