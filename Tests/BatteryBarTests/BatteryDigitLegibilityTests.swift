import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryDigitLegibilityTests: XCTestCase {
    func testLargeDigitsUseTheSameScaleInTheIndicatorAndPreview() {
        let standard = BatteryStatusController.percentageFont.pointSize
        for style in DigitStyle.allCases {
            for weight in PercentageDigitWeight.allCases {
                for scale: CGFloat in [1, 2] {
                    let title = BatteryStatusController.attributedPercentageTitle("100%", style: .large,
                        weight: weight, digitStyle: style, scale: scale)
                    let font = title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                    XCTAssertEqual(font?.pointSize, (standard + 2) * scale)
                    let offset = title.attribute(.baselineOffset, at: 0, effectiveRange: nil) as? CGFloat
                    XCTAssertEqual(offset, BatteryStatusController.percentageBatteryAlignmentOffset * scale)
                }
            }
        }
    }

    func testTabularWeightsChangeInkWithoutChangingPointSize() {
        for style in PercentageTextStyle.allCases {
            let regular = BatteryStatusController.percentageFont(for: style)
            var weights = [CGFloat]()
            for weight in [PercentageDigitWeight.regular, .medium, .semibold] {
                let font = BatteryStatusController.percentageFont(for: style, weight: weight)
                XCTAssertEqual(font.pointSize, regular.pointSize)
                let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
                if let value = traits?[.weight] as? NSNumber {
                    weights.append(CGFloat(value.doubleValue))
                } else {
                    XCTFail("Missing weight for the actual menu bar font")
                }
                XCTAssertEqual(("111" as NSString).size(withAttributes: [.font: font]).width,
                               ("888" as NSString).size(withAttributes: [.font: font]).width, accuracy: 0.01)
            }
            XCTAssertEqual(weights.count, 3)
            XCTAssertTrue(zip(weights, weights.dropFirst()).allSatisfy { $0 < $1 })
        }
    }

    func testWidthsAndBatteryAnchorRemainSteadyAcrossDigitTransitions() {
        for style in PercentageTextStyle.allCases {
            for weight in [PercentageDigitWeight.regular, .medium, .semibold] {
                for suffix in ["", "%"] {
                    for position in [PercentagePosition.leftOfBattery, .rightOfBattery] {
                        for only in [false, true] {
                            func render(_ level: Int, steady: Bool = true) -> NSAttributedString {
                                BatteryStatusController.attributedPercentageTitle("\(level)" + suffix, style: style,
                                    weight: weight, steadyWidth: steady, position: position, percentageOnly: only)
                            }
                            let target = render(100)
                            for level in [0, 1, 9, 10, 11, 99, 100] {
                                let text = render(level)
                                let visible = "\(level)" + suffix
                                let blank = String(repeating: "\u{2007}", count: 3 - String(level).count)
                                XCTAssertEqual(text.string, only || position == .leftOfBattery ? blank + visible : visible + blank)
                                XCTAssertEqual(text.size().width, target.size().width, accuracy: 0.01, "Changed at \(level)")
                                XCTAssertEqual(render(level, steady: false).string, visible)
                            }
                            XCTAssertGreaterThan(target.size().width, render(9, steady: false).size().width)
                        }
                    }
                }
            }
        }
    }

    func testAllTypefacesReserveExactlyThreeDigits() {
        for typeface in DigitStyle.allCases {
            for style in PercentageTextStyle.allCases {
                for weight in PercentageDigitWeight.allCases {
                    for position in [PercentagePosition.leftOfBattery, .rightOfBattery] {
                        func width(_ level: Int) -> CGFloat {
                            BatteryStatusController.attributedPercentageTitle(L10n.percentage(level), style: style,
                                weight: weight, digitStyle: typeface, steadyWidth: true, position: position).size().width
                        }
                        let full = width(100)
                        for value in [1, 9, 10, 11, 99] {
                            XCTAssertEqual(width(value), full, accuracy: 0.01, "\(typeface), \(value)")
                        }
                    }
                }
            }
        }
    }

    func testNativeButtonCellDoesNotMoveImageAtDigitBoundaries() throws {
        _ = NSApplication.shared
        let button = NSButton()
        button.isBordered = false
        button.imageHugsTitle = true
        button.image = NSImage(size: NSSize(width: 31, height: 15))
        let cell = try XCTUnwrap(button.cell as? NSButtonCell)
        for position in [PercentagePosition.leftOfBattery, .rightOfBattery] {
            button.imagePosition = position == .rightOfBattery ? .imageLeading : .imageTrailing
            var widths = [CGFloat]()
            var iconFrames = [NSRect]()
            for level in [9, 10, 99, 100] {
                button.attributedTitle = BatteryStatusController.attributedPercentageTitle("\(level)%", weight: .medium,
                    steadyWidth: true, position: position)
                button.sizeToFit()
                widths.append(button.bounds.width)
                iconFrames.append(cell.imageRect(forBounds: button.bounds))
            }
            XCTAssertEqual(Set(widths).count, 1)
            XCTAssertGreaterThan(iconFrames[0].width, 0)
            XCTAssertTrue(iconFrames.allSatisfy { $0 == iconFrames[0] })
        }
    }

    func testLocalizedPercentPlacementKeepsSteadyWidthAndBatteryAnchor() throws {
        _ = NSApplication.shared
        let button = NSButton()
        button.isBordered = false
        button.imageHugsTitle = true
        button.image = NSImage(size: NSSize(width: 31, height: 15))
        let cell = try XCTUnwrap(button.cell as? NSButtonCell)
        for language in L10n.supportedLanguageCodes {
            for position in [PercentagePosition.leftOfBattery, .rightOfBattery] {
                button.imagePosition = position == .rightOfBattery ? .imageLeading : .imageTrailing
                var widths = [CGFloat]()
                var iconFrames = [NSRect]()
                for level in [1, 9, 10, 99, 100] {
                    let title = L10n.percentage(level, language: language)
                    button.attributedTitle = BatteryStatusController.attributedPercentageTitle(title,
                        steadyWidth: true, position: position)
                    button.sizeToFit()
                    widths.append(button.bounds.width)
                    iconFrames.append(cell.imageRect(forBounds: button.bounds))
                }
                XCTAssertEqual(Set(widths).count, 1, language)
                XCTAssertTrue(iconFrames.allSatisfy { $0 == iconFrames[0] }, language)
            }
        }
    }
}
