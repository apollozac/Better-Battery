import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryIconPolishTests: XCTestCase {
    private struct Sample {
        let label: String
        let level: Int
        let connected: Bool
        let charging: Bool
        let style: ChargingIconStyle

        init(_ label: String, _ level: Int, connected: Bool = false, charging: Bool = false,
             style: ChargingIconStyle = .percentageFill) {
            self.label = label
            self.level = level
            self.connected = connected
            self.charging = charging
            self.style = style
        }
    }

    /// Run against either renderer revision to compare identical states without
    /// changing local settings. Each image is drawn at the actual point size.
    func testRenderIconPolishComparisonWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_ICON_PREVIEW_DIR"] else { return }
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let samples = [
            Sample("Low", 5), Sample("Half", 50), Sample("Full", 100),
            Sample("Charging", 50, connected: true, charging: true),
            Sample("Full icon + bolt", 50, connected: true, charging: true, style: .original),
            Sample("Power adapter", 50, connected: true), Sample("Charged", 100, connected: true)
        ]
        for scale in [1, 2] {
            let sheet = try render(samples: samples, scale: scale)
            let png = try XCTUnwrap(sheet.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent("battery-icons-\(scale)x.png"))
        }
    }

    private func render(samples: [Sample], scale: Int) throws -> NSBitmapImageRep {
        let columnWidth = 86
        let headerWidth = 96
        let width = headerWidth + samples.count * columnWidth + 8
        let height = 278
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

        func label(_ title: String, x: CGFloat, y: CGFloat, color: NSColor, bold: Bool = false) {
            title.draw(at: NSPoint(x: x, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: bold ? .semibold : .regular),
                .foregroundColor: color
            ])
        }

        for dark in [false, true] {
            let bottom: CGFloat = dark ? 0 : CGFloat(height / 2)
            let background = NSColor(white: dark ? 0.17 : 0.93, alpha: 1)
            let foreground = NSColor(white: dark ? 1 : 0.07, alpha: 1)
            let secondary = foreground.withAlphaComponent(0.76)
            background.setFill()
            NSRect(x: 0, y: bottom, width: CGFloat(width), height: CGFloat(height / 2)).fill()
            label(dark ? "Dark" : "Light", x: 12, y: bottom + 114, color: secondary, bold: true)
            for (column, sample) in samples.enumerated() {
                label(sample.label, x: CGFloat(headerWidth + column * columnWidth), y: bottom + 114,
                      color: secondary)
            }
            let rows: [(String, BatteryDesign, Bool)] = [
                ("Classic", .classic, false), ("Classic reversed", .classic, true),
                ("Modern", .modern, false), ("Modern reversed", .modern, true)
            ]
            for (row, (name, design, reversed)) in rows.enumerated() {
                let centerY = bottom + 91 - CGFloat(row * 24)
                label(name, x: 12, y: centerY - 6, color: secondary)
                for (column, sample) in samples.enumerated() {
                    let icon = BatteryIconRenderer.image(
                        percentage: sample.level, isConnectedToPower: sample.connected,
                        chargingIconStyle: sample.style, batteryDesign: design, isReversed: reversed,
                        isCharging: sample.charging, isFullyCharged: sample.connected && sample.level == 100
                    )
                    XCTAssertTrue(icon.isTemplate)
                    XCTAssertFalse(icon.accessibilityDescription?.isEmpty ?? true)
                    XCTAssertGreaterThan(icon.size.width, 0)
                    XCTAssertGreaterThan(icon.size.height, 0)
                    let x = CGFloat(headerWidth + column * columnWidth)
                    let canvas = BatteryIconRenderer.chargingImageSize
                    let rect = NSRect(x: x + (canvas.width - icon.size.width) / 2,
                                      y: centerY - icon.size.height / 2,
                                      width: icon.size.width, height: icon.size.height)
                    // Apply the menu-bar foreground to the real renderer's mask;
                    // its transparent fill/plug halo must reveal the background.
                    context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
                    icon.draw(in: rect)
                    foreground.setFill()
                    rect.fill(using: .sourceIn)
                    context.cgContext.endTransparencyLayer()
                    let title = NSMutableAttributedString(attributedString:
                        BatteryStatusController.attributedPercentageTitle("\(sample.level)%"))
                    title.addAttribute(.foregroundColor, value: foreground, range: NSRange(location: 0, length: title.length))
                    title.draw(at: NSPoint(x: x + canvas.width + 4, y: centerY - title.size().height / 2))
                }
            }
        }
        return bitmap
    }
}
