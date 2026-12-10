import XCTest
@testable import BatteryBar

final class BatteryCycleLimitTests: XCTestCase {
    func testVerifiedMacOS27MacBookAirModelsUsePublishedThousandCycleLimit() {
        let identifiers = [
            "MacBookAir10,1", // M1, 2020
            "Mac14,2", "Mac14,15", // M2, 13/15-inch
            "Mac15,12", "Mac15,13", // M3, 13/15-inch
            "Mac16,12", "Mac16,13", // M4, 13/15-inch
            "Mac17,3", "Mac17,4" // M5, 13/15-inch
        ]
        for identifier in identifiers {
            XCTAssertEqual(BatteryCycleLimit.limit(for: identifier), 1_000, identifier)
        }
    }

    func testVerifiedMacOS27MacBookProModelsUsePublishedThousandCycleLimit() {
        let identifiers = [
            "MacBookPro17,1",
            "MacBookPro18,1", "MacBookPro18,2", "MacBookPro18,3", "MacBookPro18,4",
            "Mac14,7", "Mac14,5", "Mac14,9", "Mac14,6", "Mac14,10",
            "Mac15,3", "Mac15,6", "Mac15,8", "Mac15,10", "Mac15,7", "Mac15,9", "Mac15,11",
            "Mac16,1", "Mac16,6", "Mac16,8", "Mac16,7", "Mac16,5",
            "Mac17,2", "Mac17,7", "Mac17,9", "Mac17,6", "Mac17,8",
            "Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12", "Mac18,1"
        ]
        for identifier in identifiers {
            XCTAssertEqual(BatteryCycleLimit.limit(for: identifier), 1_000, identifier)
        }
    }

    func testVerifiedMacBookNeoUsesApplesPublishedLimit() {
        XCTAssertEqual(BatteryCycleLimit.limit(for: "Mac17,5"), 1_000)
    }

    func testActualDevelopmentMacHasAnExactVerifiedEntry() {
        // hw.model read on 2026-12-10: MacBook Air (15-inch, M4, 2025).
        // Keep this a fixture so tests remain valid on other developer/CI hosts.
        XCTAssertEqual(BatteryCycleLimit.limit(for: "Mac16,13"), 1_000)
    }

    func testDesktopAndVirtualMachineIdentifiersHaveNoLaptopCycleLimit() {
        for identifier in ["Mac14,3", "Mac14,8", "Mac16,2", "Mac16,10", "Mac17,14", "Mac18,5", "VirtualMac2,1"] {
            XCTAssertNil(BatteryCycleLimit.limit(for: identifier), identifier)
        }
    }

    func testUnmappedOlderAndFutureNotebooksAreNotGuessedFromTheirPrefix() {
        for identifier in ["MacBookAir9,1", "MacBookPro16,1", "MacBookAir99,1", "MacBookPro99,1", "Mac19,1", "Mac16,99"] {
            XCTAssertNil(BatteryCycleLimit.limit(for: identifier), identifier)
        }
    }

    func testIdentifierMatchingIsExact() {
        for identifier in ["", "Mac", "Mac16", "Mac16,", "Mac16,130", "Mac16,13-extra", "mac16,13", " Mac16,13", "Mac16,13\n", "Mac16,13\0"] {
            XCTAssertNil(BatteryCycleLimit.limit(for: identifier), identifier.debugDescription)
        }
    }

    func testCurrentLookupIsStableAcrossRepeatedAccess() {
        // Unknown hardware or denied sysctl access legitimately yields nil.
        let first = BatteryCycleLimit.current
        for _ in 0..<10 {
            XCTAssertEqual(BatteryCycleLimit.current, first)
        }
        if let first { XCTAssertEqual(first, 1_000) }
    }
}
