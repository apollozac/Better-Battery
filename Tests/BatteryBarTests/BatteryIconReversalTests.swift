import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryIconReversalTests: XCTestCase {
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
        for design in BatteryDesign.allCases {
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
        for design in BatteryDesign.allCases {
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
        for design in BatteryDesign.allCases {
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
        for design in BatteryDesign.allCases {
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
