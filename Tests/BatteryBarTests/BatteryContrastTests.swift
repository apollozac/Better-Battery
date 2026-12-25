import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryContrastTests: XCTestCase {
    func testFollowSystemRespondsToEitherAccessibilityOption() {
        for contrast in [false, true] {
            for color in [false, true] {
                XCTAssertEqual(BatteryContrastMode.followSystem.resolve(increaseContrast: contrast, differentiateWithoutColor: color), contrast || color)
                XCTAssertFalse(BatteryContrastMode.off.resolve(increaseContrast: contrast, differentiateWithoutColor: color))
                XCTAssertTrue(BatteryContrastMode.on.resolve(increaseContrast: contrast, differentiateWithoutColor: color))
            }
        }
        let workspace = NSWorkspace.shared
        XCTAssertEqual(BatteryContrastMode.followSystem.isEnabled,
                       workspace.accessibilityDisplayShouldIncreaseContrast || workspace.accessibilityDisplayShouldDifferentiateWithoutColor)
    }

    func testEmptyRimSolidFillAndVisibleLowChargeWithoutColor() throws {
        // These coordinates assume a horizontal case with a rim.
        for design in [BatteryDesign.modern, .classic, .legacy, .segmented] {
            for reversed in [false, true] {
                func raster(_ level: Int) throws -> [UInt8] {
                    try alpha(BatteryIconRenderer.image(percentage: level, isConnectedToPower: false, chargingIconStyle: .percentageFill,
                        batteryDesign: design, isReversed: reversed, highContrast: true))
                }
                let levels = try [0, 1, 11, 50, 99, 100].map(raster)
                let atCenter = { (pixels: [UInt8], x: Int) in pixels[15 * 62 + (reversed ? 61 - x : x)] }
                XCTAssertGreaterThan(atCenter(levels[0], 3), 248, "Even an empty case has a solid rim")
                XCTAssertEqual(atCenter(levels[0], 16), 0)
                XCTAssertGreaterThan(atCenter(levels[3], 16), 248)
                XCTAssertEqual(atCenter(levels[3], 40), 0, "Empty fill uses real negative space")
                XCTAssertGreaterThan(atCenter(levels[5], 40), 248)
                for (lower, higher) in zip(levels, levels.dropFirst()) {
                    XCTAssertGreaterThan(higher.map(Int.init).reduce(0, +), lower.map(Int.init).reduce(0, +), "Including 0–1% and 99–100%")
                }
            }
        }
    }

    func testPowerGlyphFullStyleAndOptionalTintRetainMeaning() throws {
        for design in BatteryDesign.allCases {
            for reverse in [false, true] {
                func image(_ level: Int, charging: Bool, fullStyle: Bool = false, tint: Bool = false) -> NSImage {
                    BatteryIconRenderer.image(percentage: level, isConnectedToPower: true,
                        chargingIconStyle: fullStyle ? .original : .percentageFill, batteryDesign: design,
                        isReversed: reverse, colorStyle: tint ? .batteryStatus : .off, isCharging: charging,
                        highContrast: true)
                }
                let bolt = image(11, charging: true), plug = image(11, charging: false)
                XCTAssertNotEqual(try alpha(bolt), try alpha(plug))
                // The system-style Modern terminal keeps its original width;
                // compare the fill within that style at different levels.
                XCTAssertEqual(try alpha(image(11, charging: true, fullStyle: true)),
                               try alpha(image(100, charging: true, fullStyle: true)))
                XCTAssertEqual(try alpha(image(11, charging: false, fullStyle: true)), try alpha(plug))
                let colored = image(11, charging: true, tint: true)
                XCTAssertTrue(bolt.isTemplate)
                XCTAssertFalse(colored.isTemplate)
                XCTAssertEqual(colored.accessibilityDescription, bolt.accessibilityDescription)
                let difference = zip(try alpha(bolt), try alpha(colored)).map { abs(Int($0) - Int($1)) }
                XCTAssertLessThanOrEqual(difference.max() ?? 0, 5)
            }
        }
    }

    func testTranslucentOutlineOnlySoftensTheCase() throws {
        for design in BatteryDesign.allCases {
            for reversed in [false, true] {
                func pixels(_ translucent: Bool, contrast: Bool = false, charging: Bool? = nil) throws -> [UInt8] {
                    try alpha(BatteryIconRenderer.image(percentage: 80, isConnectedToPower: charging != nil,
                        chargingIconStyle: .percentageFill, batteryDesign: design, isReversed: reversed,
                        colorStyle: .batteryStatus, isCharging: charging == true, highContrast: contrast,
                        translucentOutline: translucent))
                }
                XCTAssertEqual(try pixels(false, contrast: true), try pixels(true, contrast: true))
                let solid = try pixels(false), soft = try pixels(true)
                if design == .modern || design == .minimal {
                    XCTAssertEqual(solid, soft)
                    continue
                }
                let vertical = design == .vertical
                func index(_ x: Int, _ y: Int) -> Int {
                    if vertical { return (reversed ? 29 - y : y) * 30 + x }
                    return y * 62 + (reversed ? 61 - x : x)
                }
                let rim = vertical ? index(5, 15) : index(3, 15)
                let tip = vertical ? index(15, 2) : index(53, 15)
                let fill = vertical ? index(15, 18) : index(10, 15)
                for p in [rim, tip] {
                    XCTAssertGreaterThan(solid[p], 245, "\(design) at \(p)")
                    XCTAssertTrue((110...120).contains(soft[p]), "\(design) at \(p): \(soft[p])")
                }
                XCTAssertEqual(soft[fill], solid[fill])
                XCTAssertGreaterThan(soft[fill], 245)
                for charging in [true, false] {
                    let powered = try pixels(true, charging: charging)
                    XCTAssertEqual(powered[rim], soft[rim], accuracy: 3)
                    let center = vertical ? index(15, 16) : index(26, 15)
                    XCTAssertGreaterThan(powered[center], 245, "The power glyph stays solid")
                }
            }
        }
    }

    private func alpha(_ image: NSImage) throws -> [UInt8] {
        let width = Int(image.size.width * 2), height = Int(image.size.height * 2)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: 2, y: 2)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return (0..<height).flatMap { y in
            (0..<width).map { x in UInt8(((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255).rounded()) }
        }
    }
}
