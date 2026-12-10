import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryColorTests: XCTestCase {
    func testColorPreferenceIsOptInPersistsAndFallsBackSafely() {
        let defaults = UserDefaults.standard
        let key = "BatteryColorStyle"
        let original = defaults.object(forKey: key)
        defer {
            if let original { defaults.set(original, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        defaults.removeObject(forKey: key)
        XCTAssertEqual(AppPreferences.batteryColorStyle, .off)
        defaults.set("unknown-future-style", forKey: key)
        XCTAssertEqual(AppPreferences.batteryColorStyle, .off)
        let notification = expectation(forNotification: AppPreferences.displayModeDidChangeNotification, object: nil)
        AppPreferences.batteryColorStyle = .batteryStatus
        wait(for: [notification], timeout: 0.1)
        XCTAssertEqual(defaults.string(forKey: key), "batteryStatus")
        XCTAssertEqual(AppPreferences.batteryColorStyle, .batteryStatus)
        AppPreferences.batteryColorStyle = .lowBattery
        XCTAssertEqual(AppPreferences.batteryColorStyle, .lowBattery)
        XCTAssertEqual(BatteryColorStyle.allCases, [.off, .lowBattery, .batteryStatus])
    }

    func testLowBatteryBoundariesAreIdenticalForBothEnabledStyles() {
        for style in [BatteryColorStyle.lowBattery, .batteryStatus] {
            for (percentage, expected) in [(-1, BatteryIconRenderer.Tint.red), (0, .red), (1, .red), (10, .red), (11, .yellow), (20, .yellow)] {
                XCTAssertEqual(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: false, colorStyle: style), expected)
            }
            for percentage in [21, 50, 80, 100, 101] {
                XCTAssertNil(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: false, colorStyle: style))
            }
        }
    }

    func testGreenRequiresChargingOrFullyChargedNotJustConnected() {
        for percentage in [1, 10, 20, 80, 100] {
            XCTAssertEqual(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: true, colorStyle: .batteryStatus, isCharging: true), .green)
            XCTAssertEqual(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: true, colorStyle: .batteryStatus, isFullyCharged: true), .green)
            XCTAssertNil(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: true, colorStyle: .batteryStatus))
            XCTAssertNil(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: true, colorStyle: .lowBattery, isCharging: true))
            XCTAssertNil(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: true, colorStyle: .lowBattery, isFullyCharged: true))
        }
    }

    func testDisconnectedStateNeverTurnsGreenEvenWithInconsistentChargingFlags() {
        for charging in [false, true] {
            for full in [false, true] {
                XCTAssertNil(BatteryIconRenderer.tint(percentage: 80, isConnectedToPower: false, colorStyle: .batteryStatus, isCharging: charging, isFullyCharged: full))
                XCTAssertEqual(BatteryIconRenderer.tint(percentage: 5, isConnectedToPower: false, colorStyle: .batteryStatus, isCharging: charging, isFullyCharged: full), .red)
                XCTAssertEqual(BatteryIconRenderer.tint(percentage: 15, isConnectedToPower: false, colorStyle: .batteryStatus, isCharging: charging, isFullyCharged: full), .yellow)
                XCTAssertEqual(BatteryIconRenderer.powerIndicator(isConnectedToPower: false, isCharging: charging, isFullyCharged: full), .none)
            }
        }
    }

    func testPowerIndicatorDistinguishesChargingFromConnectedAndFull() {
        XCTAssertEqual(BatteryIconRenderer.powerIndicator(isConnectedToPower: true, isCharging: true), .bolt)
        XCTAssertEqual(BatteryIconRenderer.powerIndicator(isConnectedToPower: true, isCharging: false), .plug)
        XCTAssertEqual(BatteryIconRenderer.powerIndicator(isConnectedToPower: true, isCharging: false, isFullyCharged: true), .plug)
        XCTAssertEqual(BatteryIconRenderer.powerIndicator(isConnectedToPower: true, isCharging: true, isFullyCharged: true), .bolt)
        XCTAssertFalse(BatteryIconRenderer.showsPowerBolt(isConnectedToPower: true, isCharging: false))
    }

    func testPlugAndBoltImagesDifferWhileFullChargeUsesThePlug() throws {
        for design in BatteryDesign.allCases {
            for style in ChargingIconStyle.allCases {
                for reversed in [false, true] {
                    let unplugged = BatteryIconRenderer.image(percentage: 100, isConnectedToPower: false, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, isCharging: false)
                    let charging = BatteryIconRenderer.image(percentage: 100, isConnectedToPower: true, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, isCharging: true)
                    let connected = BatteryIconRenderer.image(percentage: 100, isConnectedToPower: true, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, isCharging: false)
                    let full = BatteryIconRenderer.image(percentage: 100, isConnectedToPower: true, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, isCharging: false, isFullyCharged: true)
                    XCTAssertNotEqual(try raster(connected).pixels, try raster(charging).pixels)
                    XCTAssertNotEqual(try raster(connected).pixels, try raster(unplugged).pixels)
                    XCTAssertEqual(try raster(connected).pixels, try raster(full).pixels)
                    XCTAssertEqual(charging.accessibilityDescription, L10n.tr("%d%% — %@", 100, L10n.tr("Charging")))
                    XCTAssertEqual(connected.accessibilityDescription, L10n.tr("%d%% — %@", 100, L10n.tr("Power Adapter")))
                    XCTAssertEqual(full.accessibilityDescription, L10n.tr("%d%% — %@", 100, L10n.tr("Fully Charged")))
                }
            }
        }
    }

    func testPausedPlugKeepsAccurateFillEvenWithFullBatteryChargingStyle() throws {
        for design in BatteryDesign.allCases {
            for reversed in [false, true] {
                let paused = BatteryIconRenderer.image(percentage: 30, isConnectedToPower: true, chargingIconStyle: .original, batteryDesign: design, isReversed: reversed, isCharging: false)
                let levelStyle = BatteryIconRenderer.image(percentage: 30, isConnectedToPower: true, chargingIconStyle: .percentageFill, batteryDesign: design, isReversed: reversed, isCharging: false)
                let full = BatteryIconRenderer.image(percentage: 100, isConnectedToPower: true, chargingIconStyle: .original, batteryDesign: design, isReversed: reversed, isCharging: false)
                XCTAssertEqual(try raster(paused).pixels, try raster(levelStyle).pixels)
                XCTAssertNotEqual(try raster(paused).pixels, try raster(full).pixels)
            }
        }
    }

    func testOffRemainsMonochromeInEveryPowerState() {
        for connected in [false, true] {
            for charging in [false, true] {
                for full in [false, true] {
                    for percentage in [0, 10, 20, 80, 100] {
                        XCTAssertNil(BatteryIconRenderer.tint(percentage: percentage, isConnectedToPower: connected, colorStyle: .off, isCharging: charging, isFullyCharged: full))
                    }
                }
            }
        }
    }

    func testOffIsPixelIdenticalToExistingTemplateForBothDesignsAndOrientations() throws {
        for design in BatteryDesign.allCases {
            for style in ChargingIconStyle.allCases {
                for reversed in [false, true] {
                    for connected in [false, true] {
                        let existing = BatteryIconRenderer.image(percentage: 15, isConnectedToPower: connected, chargingIconStyle: style, batteryDesign: design, isReversed: reversed)
                        let off = BatteryIconRenderer.image(percentage: 15, isConnectedToPower: connected, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, colorStyle: .off, isCharging: connected)
                        XCTAssertTrue(existing.isTemplate)
                        XCTAssertTrue(off.isTemplate)
                        XCTAssertEqual(try raster(existing).pixels, try raster(off).pixels)
                    }
                }
            }
        }
    }

    func testColorChangesOnlyRGBPreservingAlphaPowerGlyphAndReversedGeometry() throws {
        for design in BatteryDesign.allCases {
            for style in ChargingIconStyle.allCases {
                for reversed in [false, true] {
                    for (percentage, connected, charging, full, expected) in [(8, false, false, false, BatteryIconRenderer.Tint.red), (15, false, false, false, .yellow), (80, true, true, false, .green), (100, true, false, true, .green)] {
                        let original = BatteryIconRenderer.image(percentage: percentage, isConnectedToPower: connected, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, isCharging: charging, isFullyCharged: full)
                        let colored = BatteryIconRenderer.image(percentage: percentage, isConnectedToPower: connected, chargingIconStyle: style, batteryDesign: design, isReversed: reversed, colorStyle: .batteryStatus, isCharging: charging, isFullyCharged: full)
                        XCTAssertFalse(colored.isTemplate)
                        XCTAssertEqual(colored.size, original.size)
                        XCTAssertEqual(colored.accessibilityDescription, original.accessibilityDescription)
                        let sourcePixels = try raster(original).pixels
                        let tintedPixels = try raster(colored).pixels
                        let color = try XCTUnwrap(expected.color.usingColorSpace(.deviceRGB))
                        var opaquePixels = 0
                        for (source, tinted) in zip(sourcePixels, tintedPixels) {
                            XCTAssertEqual(source.alpha, tinted.alpha, accuracy: 0.025)
                            if tinted.alpha > 0.99 {
                                opaquePixels += 1
                                XCTAssertEqual(tinted.red, color.redComponent, accuracy: 0.03)
                                XCTAssertEqual(tinted.green, color.greenComponent, accuracy: 0.03)
                                XCTAssertEqual(tinted.blue, color.blueComponent, accuracy: 0.03)
                            }
                        }
                        XCTAssertGreaterThan(opaquePixels, 0)
                    }
                }
            }
        }
    }

    func testTintDoesNotColorOutsideImageMaskOnOpaqueBackground() throws {
        let image = BatteryIconRenderer.image(percentage: 8, isConnectedToPower: false, chargingIconStyle: .percentageFill, batteryDesign: .modern, colorStyle: .lowBattery)
        let bitmap = try raster(image, background: .white)
        let corner = bitmap.pixels[0]
        XCTAssertEqual(corner.red, 1, accuracy: 0.01)
        XCTAssertEqual(corner.green, 1, accuracy: 0.01)
        XCTAssertEqual(corner.blue, 1, accuracy: 0.01)
        XCTAssertEqual(corner.alpha, 1, accuracy: 0.01)
    }

    private struct Pixel: Equatable {
        let red, green, blue, alpha: CGFloat
    }

    private struct Raster {
        let width, height: Int
        let pixels: [Pixel]
    }

    private func raster(_ image: NSImage, background: NSColor? = nil) throws -> Raster {
        let width = Int(ceil(image.size.width * 2))
        let height = Int(ceil(image.size.height * 2))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: 2, y: 2)
        let rect = NSRect(origin: .zero, size: image.size)
        if let background {
            background.setFill()
            rect.fill()
        }
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        let pixels = try (0..<height).flatMap { y in
            try (0..<width).map { x in
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                return Pixel(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
            }
        }
        return Raster(width: width, height: height, pixels: pixels)
    }
}
