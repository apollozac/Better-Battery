import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class LegibilityProofTests: XCTestCase {
    private func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { descendants(type, in: $0) }
    }

    func testHighVisibilityFitsTheCompactWindowAtActualSize() {
        _ = NSApplication.shared
        let proof = LegibilityProofView()
        let width = SettingsWindowController.contentSize.width - 2 * SettingsVisuals.Space.margin
        let shell = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 180))
        shell.addSubview(proof)
        proof.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            proof.leadingAnchor.constraint(equalTo: shell.leadingAnchor),
            proof.trailingAnchor.constraint(equalTo: shell.trailingAnchor),
            proof.topAnchor.constraint(equalTo: shell.topAnchor)
        ])
        var recipe = BatteryAppearancePreset.highVisibility.appearance
        for typeface in DigitStyle.allCases {
            recipe.digitStyle = typeface
            proof.refresh(current: recipe)
            shell.layoutSubtreeIfNeeded()
            let samples = descendants(NSButton.self, in: proof)
            XCTAssertEqual(samples.count, 6)
            for sample in samples {
                XCTAssertGreaterThanOrEqual(sample.bounds.width + 1, sample.intrinsicContentSize.width, "\(typeface)")
                XCTAssertEqual(sample.font?.pointSize, BatteryStatusController.percentageFont.pointSize + 2)
                XCTAssertTrue(proof.bounds.insetBy(dx: -1, dy: -1).contains(sample.convert(sample.bounds, to: proof)))
            }
        }
        let stackedHeight = proof.bounds.height
        proof.refresh(current: .init())
        shell.layoutSubtreeIfNeeded()
        XCTAssertLessThan(proof.bounds.height, stackedHeight, "Switching back restores the compact strips")
    }

    func testActualSizeStripsShowChargingAtNativeScaleInBothAppearances() throws {
        _ = NSApplication.shared
        let proof = LegibilityProofView()
        let baseline = BatteryPreviewAppearance.current
        var recipe = BatteryPreviewAppearance()
        recipe.digitWeight = .semibold
        recipe.steadyWidth = true
        recipe.contrastMode = .on
        let shell = NSView(frame: NSRect(x: 0, y: 0, width: 572, height: 180))
        shell.addSubview(proof)
        proof.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            proof.leadingAnchor.constraint(equalTo: shell.leadingAnchor),
            proof.trailingAnchor.constraint(equalTo: shell.trailingAnchor),
            proof.topAnchor.constraint(equalTo: shell.topAnchor)
        ])
        proof.refresh(current: recipe)
        shell.layoutSubtreeIfNeeded()
        let samples = descendants(NSButton.self, in: proof)
        XCTAssertEqual(samples.count, 6)
        for index in samples.indices {
            let sample = samples[index]
            let level = [1, 11, 100][index % 3]
            let title = BatteryStatusController.attributedPercentageTitle(L10n.percentage(level), style: .readable, weight: .semibold,
                steadyWidth: true, position: .rightOfBattery, percentageOnly: false)
            XCTAssertEqual(sample.attributedTitle.string, title.string)
            XCTAssertEqual(sample.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
                           title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            XCTAssertEqual(sample.imageScaling, .scaleNone)
            XCTAssertEqual(sample.imagePosition, .imageLeading)
            XCTAssertEqual(sample.image?.size, BatteryIconRenderer.chargingImageSize)
            XCTAssertEqual(sample.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), index < 3 ? .aqua : .darkAqua)
            XCTAssertEqual(sample.superview?.accessibilityLabel(), L10n.tr("%d%% — %@", level, L10n.tr("Charging")))
            XCTAssertFalse(sample.acceptsFirstResponder)
            XCTAssertGreaterThanOrEqual(sample.bounds.width, sample.intrinsicContentSize.width - 1, "Never shrink actual-size indicators")
            let frame = sample.convert(sample.bounds, to: proof)
            XCTAssertTrue(proof.bounds.insetBy(dx: -1, dy: -1).contains(frame))
        }
        let note = try XCTUnwrap(descendants(NSTextField.self, in: proof).first { $0.identifier?.rawValue == "general.actualSize.widthNote" })
        let natural = BatteryStatusController.attributedPercentageTitle("1%", weight: .semibold)
        let padded = BatteryStatusController.attributedPercentageTitle("1%", weight: .semibold, steadyWidth: true)
        let extra = Int((padded.size().width - natural.size().width).rounded())
        XCTAssertGreaterThan(extra, 0)
        XCTAssertEqual(note.stringValue, L10n.tr("Steady width adds %d pt at 1%%.", extra))
        if let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(proof.bitmapImageRepForCachingDisplay(in: proof.bounds))
            proof.cacheDisplay(in: proof.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("settings-proof-\(L10n.currentLanguageCode).png"))
        }
        recipe.steadyWidth = false
        recipe.position = .leftOfBattery
        proof.refresh(current: recipe)
        XCTAssertTrue(samples.allSatisfy { $0.imagePosition == .imageTrailing })
        XCTAssertEqual(note.stringValue, L10n.tr("Automatic width saves %d pt at 1%%.", extra))
        recipe.percentageOnly = true
        recipe.hidesPercentSymbol = true
        proof.refresh(current: recipe)
        XCTAssertTrue(samples.allSatisfy { $0.image == nil && $0.imagePosition == .noImage })
        XCTAssertEqual(samples.map { $0.attributedTitle.string }, ["1", "11", "100", "1", "11", "100"])
        XCTAssertEqual(BatteryPreviewAppearance.current, baseline, "Previewing never edits saved settings")
    }
}
