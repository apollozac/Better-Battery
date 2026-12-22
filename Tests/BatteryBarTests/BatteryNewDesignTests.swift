import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryNewDesignTests: XCTestCase {
    private func raster(size: NSSize, scale: Int, draw: (CGContext) -> Void) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
            pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(context.cgContext)
        return bitmap
    }

    private func mask(_ design: BatteryDesign, level: Int, reversed: Bool = false,
                      contrast: Bool = false, power: BatteryIconRenderer.PowerIndicator = .none) throws -> [[CGFloat]] {
        let image = BatteryIconRenderer.image(percentage: level, isConnectedToPower: power != .none,
            chargingIconStyle: .percentageFill, batteryDesign: design, isReversed: reversed,
            isCharging: power == .bolt, highContrast: contrast)
        XCTAssertEqual(image.size, NSSize(width: design == .vertical ? 15 : 31, height: 15))
        let pixels = try raster(size: image.size, scale: 2) { _ in
            image.draw(in: NSRect(origin: .zero, size: image.size))
        }
        return (0..<pixels.pixelsHigh).map { y in
            (0..<pixels.pixelsWide).map { x in pixels.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        }
    }

    func testCompactAndSegmentedLevelsStayDistinct() throws {
        for design in [BatteryDesign.legacy, .segmented, .vertical, .minimal] {
            for reversed in [false, true] {
                for contrast in [false, true] {
                    var previous: CGFloat = 0
                    for level in [0, 1, 25, 50, 75, 99, 100] {
                        let alpha = try mask(design, level: level, reversed: reversed, contrast: contrast)
                        let total = alpha.joined().reduce(0, +)
                        XCTAssertGreaterThan(total, previous, "\(design) \(level)% reverse: \(reversed), contrast: \(contrast)")
                        previous = total
                    }
                }
            }
        }
        let cells = try mask(.segmented, level: 100)[15]
        for start in stride(from: 8, through: 40, by: 8) {
            XCTAssertGreaterThan(cells[start + 1], 0.98)
            XCTAssertLessThan(cells[start + 6], 0.02, "Each cell has a real gap")
        }
        let bar = try mask(.minimal, level: 50, contrast: true)
        XCTAssertGreaterThan(bar[15][12], 0.98)
        XCTAssertLessThan(bar[15][44], 0.02)
    }

    func testVerticalBatteryReversesFromTopToBottomAndRetainsUprightGlyphs() throws {
        for level in [0, 25, 50, 100] {
            let upright = try mask(.vertical, level: level)
            let reversed = try mask(.vertical, level: level, reversed: true)
            let diff = zip(upright.joined(), reversed.reversed().joined()).map { abs($0 - $1) }
            XCTAssertLessThanOrEqual(diff.max() ?? 0, 0.02)
        }
        for power in [BatteryIconRenderer.PowerIndicator.bolt, .plug] {
            let upright = try mask(.vertical, level: 100, power: power)
            let reversed = try mask(.vertical, level: 100, reversed: true, power: power)
            // The center rises by 2 points when the terminal faces down. Sample
            // the glyph, not the case or its terminal.
            for y in 9...24 {
                for x in 11...18 {
                    XCTAssertEqual(upright[y][x], reversed[y - 4][x], accuracy: 0.02)
                }
            }
            XCTAssertEqual(try mask(.minimal, level: 100, power: power),
                           try mask(.minimal, level: 100, reversed: true, power: power))
        }
    }

    /// Render the actual indicator composition, including the underlined digits
    /// in Minimal, without mutating the running app's configuration.
    func testRenderIndicatorComparisonWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] else { return }
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let samples: [(String, Int, Bool, Bool)] = [
            ("Low", 5, false, false), ("Rounded", 48, false, false), ("Monospaced", 72, false, false),
            ("Charging", 80, true, true), ("Plugged", 100, true, false), ("Reversed", 36, false, false),
            ("Contrast", 19, false, false)
        ]
        let rowCount = BatteryDesign.allCases.count
        let half = 36 + rowCount * 27
        let size = NSSize(width: CGFloat(110 + samples.count * 92), height: CGFloat(half * 2))
        for scale in [1, 2] {
            let bitmap = try raster(size: size, scale: scale) { context in
                for dark in [true, false] {
                    let start: CGFloat = dark ? 0 : CGFloat(half)
                    NSColor(white: dark ? 0.13 : 0.96, alpha: 1).setFill()
                    NSRect(x: 0, y: start, width: size.width, height: CGFloat(half)).fill()
                    let ink: NSColor = dark ? .white : .black
                    let caption: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                        .foregroundColor: ink.withAlphaComponent(0.7)
                    ]
                    for (row, design) in BatteryDesign.allCases.enumerated() {
                        let centerY = start + CGFloat(20 + (rowCount - row - 1) * 27)
                        design.rawValue.capitalized.draw(at: NSPoint(x: 12, y: centerY - 6), withAttributes: caption)
                        for (column, sample) in samples.enumerated() {
                            var style = BatteryPreviewAppearance(design: design, reversed: column == 5)
                            style.digitStyle = column == 1 ? .rounded : column == 2 ? .monospaced : .system
                            let snapshot = BatterySnapshot(percentage: sample.1, isCharging: sample.3,
                                isConnectedToPower: sample.2, minutesRemaining: nil)
                            let indicator = BatteryIndicator(snapshot, appearance: style, highContrast: column == 6)
                            let x = CGFloat(104 + column * 92)
                            if row == 0 {
                                sample.0.draw(at: NSPoint(x: x, y: start + CGFloat(half - 20)), withAttributes: caption)
                            }
                            guard let image = indicator.image else { XCTFail("Missing \(design)"); continue }
                            let rect = NSRect(x: x, y: centerY - image.size.height / 2,
                                              width: image.size.width, height: image.size.height)
                            context.beginTransparencyLayer(auxiliaryInfo: nil)
                            image.draw(in: rect)
                            ink.setFill()
                            rect.fill(using: .sourceIn)
                            context.endTransparencyLayer()
                            if !indicator.title.isEmpty {
                                let title = NSMutableAttributedString(attributedString:
                                    BatteryStatusController.attributedPercentageTitle(indicator.title, digitStyle: style.digitStyle))
                                title.addAttribute(.foregroundColor, value: ink, range: NSRange(location: 0, length: title.length))
                                title.draw(at: NSPoint(x: rect.maxX + 4, y: centerY - title.size().height / 2))
                            }
                        }
                    }
                }
            }
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("indicator-designs-\(scale)x.png"))
        }
    }
}
