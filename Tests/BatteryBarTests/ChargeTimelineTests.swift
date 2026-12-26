import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class ChargeTimelineTests: XCTestCase {
    private let end = Date(timeIntervalSinceReferenceDate: 900_000_000)

    func testComparisonHintFitsWithPermanentScrollBarsInEveryLanguage() {
        _ = NSApplication.shared
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Localization")
        let available = SettingsWindowController.contentSize.width - 4 * SettingsVisuals.Space.margin
            - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        for locale in L10n.supportedLanguageCodes {
            let hint = L10n.translate(ChargeTimelineView.hintKey, language: locale, resourcesURL: resources)
            let width = (hint as NSString).size(withAttributes: [.font: ChargeTimelineView.hintFont]).width
            XCTAssertLessThanOrEqual(ceil(width), available, locale)
        }
    }

    private func sample(_ hours: Double, _ level: Int, start: Bool = false, charging: Bool = false)
        -> BatteryUsageJournal.TimelinePoint {
        .init(date: end + hours * 3600, level: level, connected: charging, charging: charging, startsSegment: start)
    }

    private func key(_ code: UInt16, shift: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code))
    }

    func testVoiceOverAndKeyboardCompareRecordedPointsInTimeOrder() throws {
        _ = NSApplication.shared
        let chart = ChargeTimelineView()
        chart.update([], ending: end)
        XCTAssertFalse(chart.acceptsFirstResponder)
        XCTAssertFalse(chart.accessibilityPerformIncrement())
        XCTAssertEqual(chart.accessibilityValueDescription(), L10n.tr("No readings yet"))

        chart.update([sample(-2, 61, start: true), sample(-1, 50, charging: true), sample(0, 75)], ending: end)
        XCTAssertTrue(chart.acceptsFirstResponder)
        XCTAssertEqual(chart.accessibilityRole(), .slider)
        chart.keyDown(with: try key(123, shift: true))
        let gain = try XCTUnwrap(chart.accessibilityValueDescription())
        XCTAssertTrue(gain.contains("+" + L10n.percentage(25)))
        XCTAssertTrue(gain.contains(BatterySnapshot.formattedDuration(minutes: 60)))
        XCTAssertTrue(chart.accessibilityPerformDecrement())
        XCTAssertTrue(try XCTUnwrap(chart.accessibilityValueDescription()).contains(L10n.tr("On Battery")))
        chart.keyDown(with: try key(124, shift: true))
        XCTAssertTrue(try XCTUnwrap(chart.accessibilityValueDescription()).contains("−" + L10n.percentage(11)))
        XCTAssertTrue(chart.accessibilityPerformIncrement())
        XCTAssertTrue(try XCTUnwrap(chart.accessibilityValueDescription()).contains(L10n.percentage(75)))
    }

    func testJournalRefreshTracksDatesInsteadOfReusingIndices() throws {
        _ = NSApplication.shared
        let chart = ChargeTimelineView()
        let earlier = sample(-1, 63), latest = sample(0, 49)
        chart.update([sample(-2, 71), earlier, latest], ending: end)
        chart.keyDown(with: try key(123, shift: true))
        chart.update([earlier, latest], ending: end)
        XCTAssertTrue(try XCTUnwrap(chart.accessibilityValueDescription()).contains("−" + L10n.percentage(14)))
        chart.update([latest], ending: end)
        XCTAssertFalse(try XCTUnwrap(chart.accessibilityValueDescription()).contains(L10n.percentage(63)))
        chart.update([], ending: end)
        XCTAssertFalse(chart.accessibilityPerformDecrement())
    }

    func testHoverSleepMissingDataAndDragWithoutBridgingGaps() throws {
        _ = NSApplication.shared
        let chart = ChargeTimelineView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 496, height: 111),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = chart
        defer { window.close() }
        let sleep = BatteryUsageJournal.Period(start: .init(date: end - 18 * 3600, level: 84),
                                                end: .init(date: end - 12 * 3600, level: 81))
        chart.update([sample(-18, 84, start: true), sample(-12, 81, start: true),
                      sample(-5, 73, start: true), sample(0, 57)], ending: end, sleeps: [sleep])
        func event(_ type: NSEvent.EventType, _ hours: Double) throws -> NSEvent {
            let plot = chart.plotBounds
            let point = NSPoint(x: plot.maxX + plot.width * hours / 24, y: plot.midY)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: chart.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        chart.mouseMoved(with: try event(.mouseMoved, -15))
        let reading = try XCTUnwrap(chart.accessibilityValueDescription())
        XCTAssertTrue(reading.contains(L10n.tr("Sleep")))
        XCTAssertTrue(reading.contains("−" + L10n.percentage(3)))
        chart.mouseMoved(with: try event(.mouseMoved, -9))
        XCTAssertEqual(chart.accessibilityValueDescription(), L10n.tr("No reading"))
        chart.mouseDown(with: try event(.leftMouseDown, -18))
        chart.mouseUp(with: try event(.leftMouseUp, -12))
        let measuredSleep = try XCTUnwrap(chart.accessibilityValueDescription())
        XCTAssertTrue(measuredSleep.contains(L10n.tr("Sleep")))
        XCTAssertTrue(measuredSleep.contains("−" + L10n.percentage(3)))
        chart.mouseMoved(with: try event(.mouseMoved, -4))
        XCTAssertTrue(try XCTUnwrap(chart.accessibilityValueDescription()).contains(L10n.percentage(73)))
        chart.mouseDown(with: try event(.leftMouseDown, 0))
        chart.mouseDragged(with: try event(.leftMouseDragged, -5))
        XCTAssertTrue(try XCTUnwrap(chart.accessibilityValueDescription()).contains("−" + L10n.percentage(16)))
        chart.mouseUp(with: try event(.leftMouseUp, -12))
        let gap = try XCTUnwrap(chart.accessibilityValueDescription())
        XCTAssertTrue(gap.contains(L10n.tr("No reading")))
        XCTAssertTrue(gap.contains("−" + L10n.percentage(24)))
    }
}
