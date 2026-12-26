import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt

/// All reads are one-shot user actions. Nothing in this type observes power
/// changes, saves process data, or runs on a schedule.
enum BatteryDiagnostics {
    struct SleepBlocker: Hashable, Sendable {
        let name: String
        let preventsSystemSleep: Bool
    }

    struct PowerSnapshot: Equatable, Sendable {
        let sampledAt: Date
        let watts: Double?
        let sleepBlockers: [SleepBlocker]
        var sleepBlockersAvailable = true
    }

    struct AppImpact: Equatable, Sendable {
        let name: String
        let watts: Double
    }

    struct AppSample: Equatable, Sendable {
        let sampledAt: Date
        let apps: [AppImpact]
    }

    @concurrent
    static func measurePower() async -> PowerSnapshot {
        let watts = Task.isCancelled ? nil : readSystemDraw()
        let blockers = Task.isCancelled ? nil : readSleepBlockers()
        return PowerSnapshot(sampledAt: Date(), watts: watts, sleepBlockers: blockers ?? [],
                             sleepBlockersAvailable: blockers != nil)
    }

    private static func readSystemDraw() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        let data = IORegistryEntryCreateCFProperty(service, "PowerTelemetryData" as CFString,
                                                   kCFAllocatorDefault, 0)?.takeRetainedValue()
        guard let telemetry = data as? [String: Any] else { return nil }
        return systemWatts(telemetry)
    }

    // Battery flow and adapter input are not system consumption. Don't
    // substitute either for a missing or implausible SystemLoad reading.
    static func systemWatts(_ telemetry: [String: Any]) -> Double? {
        guard let milliwatts = telemetry["SystemLoad"] as? NSNumber,
              CFGetTypeID(milliwatts) != CFBooleanGetTypeID(),
              (100...300_000).contains(milliwatts.doubleValue) else { return nil }
        return milliwatts.doubleValue / 1_000
    }

    private static func readSleepBlockers() -> [SleepBlocker]? {
#if APP_STORE
        return nil
#else
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let entries = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return nil }
        return sleepBlockers(entries, resolve: processName)
#endif
    }

    static func sleepBlockers(_ entries: [NSNumber: [[String: Any]]],
                              resolve: (pid_t) -> String?) -> [SleepBlocker] {
        var blockers = Set<SleepBlocker>()
        for (number, assertions) in entries {
            guard !Task.isCancelled else { return [] }
            let pid = number.int32Value
            guard pid > 0 else { continue }
            var system = false
            var display = false
            for assertion in assertions {
                guard (assertion["AssertLevel"] as? NSNumber)?.intValue != 0 else { continue }
                switch assertion["AssertType"] as? String {
                case "PreventUserIdleSystemSleep", "NoIdleSleepAssertion", "PreventSystemSleep":
                    system = true
                case "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion":
                    display = true
                default:
                    continue
                }
            }
            // Only resolve PIDs with a relevant active assertion. Never show
            // assertion text, which can contain URLs or document names.
            guard system || display else { continue }
            let name = resolve(pid) ?? "PID \(pid)"
            if system { blockers.insert(.init(name: name, preventsSystemSleep: true)) }
            if display { blockers.insert(.init(name: name, preventsSystemSleep: false)) }
        }
        return blockers.sorted {
            if $0.preventsSystemSleep != $1.preventsSystemSleep { return $0.preventsSystemSleep }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    @concurrent
    static func measureApps() async -> AppSample? {
#if APP_STORE
        return nil
#else
        return await sampleApps(read: processCounters, resolve: processName,
                                wait: { try await Task.sleep(for: .milliseconds(2_500)) })
#endif
    }

    struct Counter: Sendable {
        let startTime: UInt64
        let nanojoules: UInt64
    }

    static func sampleApps(read: () -> [pid_t: Counter], resolve: (pid_t) -> String?,
                           wait: () async throws -> Void) async -> AppSample? {
        guard !Task.isCancelled else { return nil }
        let start = ContinuousClock.now
        let first = read()
        guard !first.isEmpty, !Task.isCancelled else { return nil }
        do { try await wait() } catch { return nil }
        guard !Task.isCancelled, start.duration(to: .now) <= .seconds(6) else { return nil }
        let second = read()
        guard !Task.isCancelled else { return nil }
        let elapsed = start.duration(to: .now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        guard let apps = impacts(from: first, to: second, seconds: seconds, resolve: resolve),
              !Task.isCancelled else { return nil }
        return AppSample(sampledAt: Date(), apps: apps)
    }

    // Compare only matching process lifetimes. A sample spanning sleep or
    // with no usable energy counters is unavailable, not a report of zero.
    static func impacts(from first: [pid_t: Counter], to second: [pid_t: Counter],
                        seconds: Double, resolve: (pid_t) -> String?) -> [AppImpact]? {
        guard (0.5...6).contains(seconds) else { return nil }
        var totals: [String: Double] = [:]
        var hasCounter = false
        for (pid, end) in second {
            guard !Task.isCancelled else { return nil }
            guard let start = first[pid], start.startTime == end.startTime,
                  end.nanojoules >= start.nanojoules, end.nanojoules > 0 else { continue }
            let watts = Double(end.nanojoules - start.nanojoules) / 1e9 / seconds
            guard watts <= 300 else { continue }
            hasCounter = true
            guard watts > 0, let name = resolve(pid) else { continue }
            totals[name, default: 0] += watts
        }
        guard hasCounter else { return nil }
        // Group helpers before applying the noise floor, then show only CPU
        // estimates. Never infer display or GPU draw from an unmatched total.
        let ranked = totals.compactMap { name, watts -> AppImpact? in
            (0.05...300).contains(watts) ? AppImpact(name: name, watts: watts) : nil
        }.sorted { $0.watts == $1.watts ? $0.name < $1.name : $0.watts > $1.watts }
        return Array(ranked.prefix(5))
    }

    static func displayName(for path: String) -> String? {
        let components = path.split(separator: "/")
        guard let part = components.first(where: { $0.hasSuffix(".app") }) ?? components.last else { return nil }
        let name = part.hasSuffix(".app") ? String(part.dropLast(4)) : String(part)
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return clean
    }

#if !APP_STORE
    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        var length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        if length <= 0 { length = proc_name(pid, &buffer, UInt32(buffer.count)) }
        guard length > 0 else { return nil }
        return buffer.withUnsafeBytes {
            displayName(for: String(decoding: $0.prefix(Int(length)).prefix { $0 != 0 }, as: UTF8.self))
        }
    }

    private static func processCounters() -> [pid_t: Counter] {
        let uid = getuid()
        let type = UInt32(PROC_UID_ONLY)
        let size = proc_listpids(type, uid, nil, 0)
        guard size > 0 else { return [:] }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(size) / stride + 32)
        let bytes = pids.withUnsafeMutableBytes { proc_listpids(type, uid, $0.baseAddress, Int32($0.count)) }
        guard bytes > 0 else { return [:] }
        var counters: [pid_t: Counter] = [:]
        for pid in pids.prefix(Int(bytes) / stride) where pid > 0 {
            guard !Task.isCancelled else { return [:] }
            var usage = rusage_info_v6()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                }
            }
            guard result == 0 else { continue }
            counters[pid] = Counter(startTime: usage.ri_proc_start_abstime, nanojoules: usage.ri_energy_nj)
        }
        return counters
    }
#endif
}
