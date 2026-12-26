import Foundation
import XCTest
@testable import BatteryBar

final class BatteryDiagnosticsTests: XCTestCase {
    private typealias Diagnostics = BatteryDiagnostics
    private typealias Counter = Diagnostics.Counter

    func testPowerUsesOnlyValidSystemLoad() {
        XCTAssertEqual(Diagnostics.systemWatts(["SystemLoad": 12_345, "SystemPowerIn": 60_000]), 12.345)
        XCTAssertNil(Diagnostics.systemWatts(["SystemPowerIn": 60_000, "BatteryPower": -8_200]))
        for invalid: Any in [0, -1, 300_001, Double.nan, Double.infinity, UInt64.max, true, "10300"] {
            XCTAssertNil(Diagnostics.systemWatts(["SystemLoad": invalid]))
        }
    }

    func testSleepBlockersDistinguishDisplayAndSystemWithoutLeakingAssertionText() {
        let assertions: [NSNumber: [[String: Any]]] = [
            10: [["AssertType": "PreventUserIdleDisplaySleep", "AssertLevel": 1, "AssertName": "private"]],
            11: [["AssertType": "PreventUserIdleSystemSleep", "AssertLevel": 1],
                 ["AssertType": "PreventUserIdleDisplaySleep", "AssertLevel": 1]],
            12: [["AssertType": "PreventUserIdleDisplaySleep", "AssertLevel": 1]],
            13: [["AssertType": "NoIdleSleepAssertion", "AssertLevel": 0],
                 ["AssertType": "BackgroundTask", "AssertLevel": 1]]
        ]
        let blockers = Diagnostics.sleepBlockers(assertions) { pid in
            XCTAssertNotEqual(pid, 13)
            return pid == 12 ? "Movie" : "Meeting"
        }
        XCTAssertEqual(blockers, [
            .init(name: "Meeting", preventsSystemSleep: true),
            .init(name: "Meeting", preventsSystemSleep: false),
            .init(name: "Movie", preventsSystemSleep: false)
        ])
    }

    func testGroupsHelpersBeforeApplyingNoiseFloorAndRanking() throws {
        let helper = "/Applications/Browser.app/Contents/Helpers/Renderer.app/Contents/MacOS/Renderer"
        XCTAssertEqual(Diagnostics.displayName(for: helper), "Browser")
        XCTAssertEqual(Diagnostics.displayName(for: "/usr/bin/caffeinate"), "caffeinate")
        XCTAssertNil(Diagnostics.displayName(for: ""))
        XCTAssertNil(Diagnostics.displayName(for: "invalid\nname"))
        let pids: [pid_t] = Array(1...8)
        let first = Dictionary(uniqueKeysWithValues: pids.map { ($0, Counter(startTime: 1, nanojoules: 0)) })
        let second = first.mapValues { _ in Counter(startTime: 1, nanojoules: 60_000_000) }
        let grouped = try XCTUnwrap(Diagnostics.impacts(from: first, to: second, seconds: 2) { pid in
            pid <= 2 ? "Browser" : "App \(pid)"
        })
        XCTAssertEqual(grouped, [.init(name: "Browser", watts: 0.06)])
        let distinct = Dictionary(uniqueKeysWithValues: pids.map {
            ($0, Counter(startTime: 1, nanojoules: UInt64($0) * 1_000_000_000))
        })
        let ranked = try XCTUnwrap(Diagnostics.impacts(from: first, to: distinct, seconds: 2) { "App \($0)" })
        XCTAssertEqual(ranked.map(\.watts), [4, 3.5, 3, 2.5, 2])
    }

    func testUnavailableRejectedAndQuietSamplesDiffer() {
        let first: [pid_t: Counter] = [1: .init(startTime: 1, nanojoules: 200)]
        let invalid: [pid_t: Counter] = [1: .init(startTime: 2, nanojoules: 4_000_000_000),
                                         3: .init(startTime: 1, nanojoules: 300)]
        XCTAssertNil(Diagnostics.impacts(from: first, to: invalid, seconds: 2) { _ in "Reused" })
        XCTAssertNil(Diagnostics.impacts(from: first, to: [1: .init(startTime: 1, nanojoules: 100)],
                                         seconds: 2) { _ in "Reset" })
        XCTAssertNil(Diagnostics.impacts(from: first, to: first, seconds: 20) { _ in "Stale" })
        XCTAssertEqual(Diagnostics.impacts(from: first, to: first, seconds: 2) { _ in "Idle" }, [])
    }

    func testCancellingBetweenReadingsSkipsSecondPass() async {
        let result = await Task {
            var reads = 0
            let sample = await Diagnostics.sampleApps(read: {
                reads += 1
                return [1: Counter(startTime: 1, nanojoules: 1)]
            }, resolve: { _ in
                XCTFail("Names should not be resolved after cancellation")
                return nil
            }, wait: {
                withUnsafeCurrentTask { $0?.cancel() }
            })
            XCTAssertEqual(reads, 1)
            return sample
        }.value
        XCTAssertNil(result)
    }
}
