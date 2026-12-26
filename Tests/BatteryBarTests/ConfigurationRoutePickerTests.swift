import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class ConfigurationRoutePickerTests: XCTestCase {
    private func buttons(in view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    func testRoutesHaveNativeKeyboardAccessibleButtonsAndNoPreferenceSideEffects() throws {
        _ = NSApplication.shared
        let before = BatteryPreviewAppearance.current
        let picker = ConfigurationRoutePicker()
        let tabs = buttons(in: picker)
        XCTAssertEqual(tabs.map(\.title), [L10n.tr("Presets"), L10n.tr("Customize"), L10n.tr("App")])
        XCTAssertEqual(picker.selectedIndex, 0)
        XCTAssertEqual(tabs.map(\.state), [.on, .off, .off])
        XCTAssertTrue(tabs.allSatisfy { !$0.isBordered && $0.acceptsFirstResponder && $0.accessibilityRole() == .radioButton })
        var changes: [Int] = []
        picker.onSelect = { changes.append($0) }
        tabs[1].performClick(nil)
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertEqual(tabs.map(\.state), [.off, .on, .off])
        XCTAssertEqual(changes, [1])
        XCTAssertTrue(tabs[0].accessibilityPerformPress())
        XCTAssertEqual(changes, [1, 0])
        picker.select(1)
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertEqual(changes, [1, 0], "Reflecting selection must not dispatch another navigation action")
        picker.select(8, notify: true)
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertEqual(changes, [1, 0])
        XCTAssertEqual(BatteryPreviewAppearance.current, before)
    }

    func testArrowKeysNavigateAndKeepSelectionSingle() throws {
        _ = NSApplication.shared
        let picker = ConfigurationRoutePicker()
        let tabs = buttons(in: picker)
        let right = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}",
            isARepeat: false, keyCode: 124))
        var changes: [Int] = []
        picker.onSelect = { changes.append($0) }
        tabs[0].keyDown(with: right)
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertEqual(tabs.map(\.state), [.off, .on, .off])
        tabs[1].keyDown(with: right)
        XCTAssertEqual(picker.selectedIndex, 2)
        XCTAssertEqual(tabs.map(\.state), [.off, .off, .on])
        tabs[2].keyDown(with: right)
        XCTAssertEqual(changes, [1, 2], "At the end, navigation must not reselect or emit another callback")
    }

    func testLocalizedNavigationFitsAndMaintainsItsSizeWhenSelected() {
        _ = NSApplication.shared
        let picker = ConfigurationRoutePicker()
        picker.frame = NSRect(x: 0, y: 0, width: 572, height: 36)
        picker.layoutSubtreeIfNeeded()
        let tabs = buttons(in: picker)
        XCTAssertEqual(tabs.count, 3)
        let before = tabs.map(\.frame)
        for tab in tabs {
            XCTAssertTrue(picker.bounds.insetBy(dx: -1, dy: -1).contains(tab.convert(tab.bounds, to: picker)))
            XCTAssertGreaterThanOrEqual(tab.frame.width, tab.intrinsicContentSize.width - 1)
            XCTAssertGreaterThanOrEqual(tab.frame.height, 34)
        }
        XCTAssertLessThanOrEqual(picker.intrinsicContentSize.width, 572)
        picker.select(1)
        picker.layoutSubtreeIfNeeded()
        XCTAssertEqual(tabs.map(\.frame), before)
    }
}
