import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryIconReversalTests: XCTestCase {
    func testClassicCaseAndTerminalMatchAcrossPowerStates() throws {
        for reversed in [false, true] {
            func render(_ level: Int, connected: Bool = false, charging: Bool = false,
                        style: ChargingIconStyle = .percentageFill) throws -> Pixels {
                let image = BatteryIconRenderer.image(percentage: level, isConnectedToPower: connected,
                    chargingIconStyle: style, batteryDesign: .classic, isReversed: reversed, isCharging: charging)
                XCTAssertEqual(image.size, NSSize(width: 31, height: 15))
                return try pixels(image)
            }
            let empty = try render(0)
            let low = try render(5)
            XCTAssertGreaterThan(low.alpha.reduce(0, +), empty.alpha.reduce(0, +), "Low charge must be visible")
            let baseline = try render(100)
            for state in [try render(100, connected: true), try render(100, connected: true, charging: true),
                          try render(5, connected: true, charging: true, style: .original)] {
                // Outside the center glyph, the shell, fill, and terminal should be identical.
                for y in 0..<baseline.height {
                    for x in Array(0..<15) + Array(39..<baseline.width) {
                        let column = reversed ? baseline.width - 1 - x : x
                        XCTAssertEqual(state[column, y], baseline[column, y], accuracy: 0.02)
                    }
                }
            }
            func terminal(_ x: Int, _ y: Int) -> CGFloat {
                baseline[reversed ? baseline.width - 1 - x : x, y]
            }
            XCTAssertGreaterThan(terminal(51, 11), 0.9, "Terminal has a flat body-facing edge")
            XCTAssertLessThan(terminal(54, 11), 0.8, "Outer corner remains rounded")
        }
    }

    func testModernTerminalIsEasierToSeeWithoutChangingSystemStyleOrWidth() throws {
        for reversed in [false, true] {
            func render(_ style: ChargingIconStyle) throws -> Pixels {
                let image = BatteryIconRenderer.image(percentage: 100, isConnectedToPower: true,
                    chargingIconStyle: style, batteryDesign: .modern, isReversed: reversed, isCharging: true)
                XCTAssertEqual(image.size, NSSize(width: 31, height: 15))
                return try pixels(image)
            }
            let system = try render(.original)
            let improved = try render(.percentageFill)
            var extraInk: CGFloat = 0
            for y in 0..<system.height {
                for x in 0..<system.width {
                    let column = reversed ? system.width - 1 - x : x
                    if x >= 51 {
                        extraInk += improved[column, y] - system[column, y]
                    } else {
                        XCTAssertEqual(improved[column, y], system[column, y], accuracy: 0.02)
                    }
                }
            }
            XCTAssertGreaterThan(extraInk, 1, "Only the terminal should gain visible ink")
        }
    }

    func testReversalIsOptInAndPreservesImageMetadata() throws {
        for design in BatteryDesign.allCases {
            for style in ChargingIconStyle.allCases {
                for connected in [false, true] {
                    let original = BatteryIconRenderer.image(
                        percentage: 27,
                        isConnectedToPower: connected,
                        chargingIconStyle: style,
                        batteryDesign: design
                    )
                    let explicitlyNormal = BatteryIconRenderer.image(
                        percentage: 27,
                        isConnectedToPower: connected,
                        chargingIconStyle: style,
                        batteryDesign: design,
                        isReversed: false
                    )
                    XCTAssertEqual(try pixels(original).alpha, try pixels(explicitlyNormal).alpha)

                    let reversed = BatteryIconRenderer.image(
                        percentage: 27,
                        isConnectedToPower: connected,
                        chargingIconStyle: style,
                        batteryDesign: design,
                        isReversed: true
                    )
                    XCTAssertTrue(reversed.isTemplate)
                    XCTAssertEqual(reversed.accessibilityDescription, original.accessibilityDescription)
                    if design == .modern || style == .percentageFill {
                        XCTAssertEqual(reversed.size, original.size)
                    }
                }
            }
        }
    }

    func testBodyTipAndFillAreHorizontallyReflected() throws {
        for design in BatteryDesign.allCases where design != .vertical {
            for percentage in [0, 25, 50, 100] {
                let original = try pixels(BatteryIconRenderer.image(
                    percentage: percentage,
                    isConnectedToPower: false,
                    chargingIconStyle: .percentageFill,
                    batteryDesign: design
                ))
                let reversed = try pixels(BatteryIconRenderer.image(
                    percentage: percentage,
                    isConnectedToPower: false,
                    chargingIconStyle: .percentageFill,
                    batteryDesign: design,
                    isReversed: true
                ))
                XCTAssertEqual(original.width, reversed.width)
                XCTAssertEqual(original.height, reversed.height)
                var largestDifference: CGFloat = 0
                for y in 0..<original.height {
                    for x in 0..<original.width {
                        largestDifference = max(
                            largestDifference,
                            abs(original[x, y] - reversed[original.width - x - 1, y])
                        )
                    }
                }
                XCTAssertLessThanOrEqual(largestDifference, 0.02, "\(design), \(percentage)%")
            }
        }
    }

    func testChargingBoltMovesWithBodyButDoesNotMirror() throws {
        for design in [BatteryDesign.modern, .classic, .legacy, .segmented] {
            let original = try pixels(BatteryIconRenderer.image(
                percentage: 25,
                isConnectedToPower: true,
                chargingIconStyle: .percentageFill,
                batteryDesign: design
            ))
            let reversed = try pixels(BatteryIconRenderer.image(
                percentage: 25,
                isConnectedToPower: true,
                chargingIconStyle: .percentageFill,
                batteryDesign: design,
                isReversed: true
            ))
            // At 2x scale, the reflected body center moves 10 pixels in Modern
            // and 9 in Classic. Above/below the body, only the bolt is visible.
            let translation = design == .modern ? 10 : 9
            var boltPixels: CGFloat = 0
            var largestDifference: CGFloat = 0
            for y in [0, 1, original.height - 2, original.height - 1] {
                for x in 0..<(original.width - translation) {
                    boltPixels += original[x, y]
                    largestDifference = max(
                        largestDifference,
                        abs(original[x, y] - reversed[x + translation, y])
                    )
                }
            }
            XCTAssertGreaterThan(boltPixels, 0, "The test must sample actual bolt pixels")
            XCTAssertLessThanOrEqual(largestDifference, 0.02, "\(design)")
        }
    }

    func testReversedFullChargingStyleIgnoresCurrentFill() throws {
        for design in BatteryDesign.allCases {
            let low = BatteryIconRenderer.image(
                percentage: 5,
                isConnectedToPower: true,
                chargingIconStyle: .original,
                batteryDesign: design,
                isReversed: true
            )
            let full = BatteryIconRenderer.image(
                percentage: 100,
                isConnectedToPower: true,
                chargingIconStyle: .original,
                batteryDesign: design,
                isReversed: true
            )
            XCTAssertEqual(try pixels(low).alpha, try pixels(full).alpha)
        }
    }

    func testUprightTwoPinPlugAndStraightStemFollowTheBodyCenter() throws {
        for design in [BatteryDesign.modern, .classic, .legacy, .segmented] {
            let original = try pixels(BatteryIconRenderer.image(
                percentage: 100,
                isConnectedToPower: true,
                chargingIconStyle: .percentageFill,
                batteryDesign: design,
                isCharging: false
            ))
            let reversed = try pixels(BatteryIconRenderer.image(
                percentage: 100,
                isConnectedToPower: true,
                chargingIconStyle: .percentageFill,
                batteryDesign: design,
                isReversed: true,
                isCharging: false
            ))
            let translation = design == .modern ? 10 : 9
            var largestTranslationDifference: CGFloat = 0
            for y in 0..<original.height {
                for x in 17..<35 {
                    largestTranslationDifference = max(largestTranslationDifference, abs(original[x, y] - reversed[x + translation, y]))
                }
            }
            XCTAssertLessThanOrEqual(largestTranslationDifference, 0.02, "\(design)")
            // Retina pixels, sampled from the top. Separate pins at the top,
            // a solid head in the middle, and just the centered cord below.
            for (x, y) in [(22, 5), (29, 5), (26, 12), (26, 25)] {
                XCTAssertGreaterThan(original[x, y], 0.95, "\(design): missing plug at \(x),\(y)")
            }
            for (x, y) in [(26, 5), (23, 25), (29, 25)] {
                XCTAssertLessThan(original[x, y], 0.22, "\(design): lost negative space at \(x),\(y)")
            }
        }
    }

    func testPlugHasTransparentHaloOnFullBatteryInBothOrientations() throws {
        for design in [BatteryDesign.modern, .classic, .legacy, .segmented] {
            for reversed in [false, true] {
                let image = try pixels(BatteryIconRenderer.image(
                    percentage: 100,
                    isConnectedToPower: true,
                    chargingIconStyle: .percentageFill,
                    batteryDesign: design,
                    isReversed: reversed,
                    isCharging: false
                ))
                let translation = reversed ? (design == .modern ? 10 : 9) : 0
                // At 2x, x=19 samples immediately outside the plug's left edge,
                // within the battery fill but inside the cleared glyph halo.
                XCTAssertLessThan(image[19 + translation, 16], 0.05, "\(design), reversed: \(reversed)")
                XCTAssertGreaterThan(image[26 + translation, 16], 0.95, "The plug itself remains opaque")
            }
        }
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let alpha: [CGFloat]

        subscript(x: Int, y: Int) -> CGFloat { alpha[y * width + x] }
    }

    private func pixels(_ image: NSImage) throws -> Pixels {
        let width = Int(ceil(image.size.width * 2))
        let height = Int(ceil(image.size.height * 2))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: 2, y: 2)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        let alpha = (0..<height).flatMap { y in
            (0..<width).map { x in bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        }
        return Pixels(width: width, height: height, alpha: alpha)
    }
}
