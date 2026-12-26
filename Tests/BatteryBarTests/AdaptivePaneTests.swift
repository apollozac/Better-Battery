import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class AdaptivePaneTests: XCTestCase {
    private func views<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { views(type, in: $0) }
    }

    private func control<T: NSControl>(_ type: T.Type, _ id: String, in root: NSView) throws -> T {
        try XCTUnwrap(views(type, in: root).first { $0.identifier?.rawValue == id && !$0.isHiddenOrHasHiddenAncestor }, id)
    }

    private func send(_ control: NSControl) {
        XCTAssertTrue(control.sendAction(control.action, to: control.target))
    }

    func testPreviewAndDisclosureDoNotApplyRulesOrWritePreferences() throws {
        _ = NSApplication.shared
        let before = UserDefaults.standard.data(forKey: "AdaptiveConfiguration.v1")
        let pane = AdaptiveSettingsPane(configuration: .init(), saved: []) { _ in
            XCTFail("Browsing rules must not commit a configuration")
        }
        let root = pane.view
        pane.refresh(snapshot: AdaptiveState.fullyCharged.example)
        let toggle = try control(NSSwitch.self, "adaptive.enabled", in: root)
        let disclosure = try control(NSButton.self, "adaptive.editRules", in: root)
        let examples = try XCTUnwrap(views(NSStackView.self, in: root).first { $0.identifier?.rawValue == "adaptive.examples" })
        let expected: [AdaptiveState] = [.below10, .onBattery, .charging]
        XCTAssertEqual(views(BatterySettingsPreview.self, in: examples).compactMap { $0.snapshot?.percentage },
                       expected.map { $0.example.percentage })
        XCTAssertEqual(views(NSPopUpButton.self, in: root).count, 1, "Only the template menu is exposed")

        send(disclosure)
        XCTAssertFalse(examples.isDescendant(of: root))
        XCTAssertEqual(views(BatterySettingsPreview.self, in: root).count, AdaptiveState.allCases.count)
        for state in AdaptiveState.allCases {
            _ = try control(NSPopUpButton.self, "adaptive.\(state.rawValue).Appearance", in: root)
            _ = try control(NSPopUpButton.self, "adaptive.\(state.rawValue).Format", in: root)
        }
        send(disclosure)
        XCTAssertTrue(examples.isDescendant(of: root))
        XCTAssertEqual(views(NSPopUpButton.self, in: root).count, 1)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual(UserDefaults.standard.data(forKey: "AdaptiveConfiguration.v1"), before)
    }

    func testRestoreAfterComparingTemplatesKeepsNewEnablementAndSavedAppearance() throws {
        _ = NSApplication.shared
        let desk = SavedConfiguration(name: "Desk", appearance: .init(reversed: true))
        var custom = AdaptiveConfiguration()
        custom[.charging] = .init(look: .preset(.saved(desk)), format: .percentageAndTime)
        var edits: [AdaptiveConfiguration] = []
        let pane = AdaptiveSettingsPane(configuration: custom, saved: [desk]) { edits.append($0) }
        let root = pane.view
        pane.refresh(snapshot: AdaptiveState.charging.example)
        let menu = try control(NSPopUpButton.self, "adaptive.template", in: root)
        for template in [AdaptiveConfiguration.Template.minimal, .classic] {
            menu.selectItem(withTitle: template.title)
            send(menu)
            XCTAssertEqual(edits.last?.rules, template.rules)
            XCTAssertEqual(edits.last?.enabled, false)
        }
        let toggle = try control(NSSwitch.self, "adaptive.enabled", in: root)
        toggle.state = .on
        send(toggle)
        XCTAssertEqual(views(BatterySettingsPreview.self, in: root).count, AdaptiveState.allCases.count)
        let restore = try control(NSButton.self, "adaptive.restoreCustom", in: root)
        send(restore)
        custom.enabled = true
        XCTAssertEqual(edits.last, custom)
        XCTAssertEqual(edits.count, 4)
        XCTAssertTrue(restore.isHidden)
        XCTAssertEqual(menu.titleOfSelectedItem, L10n.tr("Custom"))
        XCTAssertEqual(try control(NSPopUpButton.self, "adaptive.charging.Appearance", in: root).titleOfSelectedItem, desk.name)
        XCTAssertEqual(try control(NSPopUpButton.self, "adaptive.charging.Format", in: root).titleOfSelectedItem,
                       IndicatorFormat.percentageAndTime.title)
    }

    func testAdaptiveSyncDoesNotEchoEditsOrRestoreStaleRules() throws {
        _ = NSApplication.shared
        var custom = AdaptiveConfiguration()
        custom[.below10] = .init(look: .iconOnly)
        var edits: [AdaptiveConfiguration] = []
        let pane = AdaptiveSettingsPane(configuration: custom, saved: []) { edits.append($0) }
        let root = pane.view
        pane.refresh(snapshot: nil)
        let menu = try control(NSPopUpButton.self, "adaptive.template", in: root)
        menu.selectItem(withTitle: AdaptiveConfiguration.Template.minimal.title)
        send(menu)
        let restore = try control(NSButton.self, "adaptive.restoreCustom", in: root)
        let toggle = try control(NSSwitch.self, "adaptive.enabled", in: root)
        var external = try XCTUnwrap(edits.last)
        external.enabled = true
        pane.sync(external)
        pane.refresh(snapshot: AdaptiveState.charging.example)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertFalse(restore.isHidden, "Changing enablement alone does not replace the custom rules")
        _ = try control(NSPopUpButton.self, "adaptive.charging.Appearance", in: root)

        external.enabled = false
        external.rules = AdaptiveConfiguration.Template.classic.rules
        pane.sync(external)
        pane.refresh(snapshot: nil)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual(views(BatterySettingsPreview.self, in: root).count, 3)
        XCTAssertEqual(menu.titleOfSelectedItem, AdaptiveConfiguration.Template.classic.title)
        XCTAssertTrue(restore.isHidden, "The previous undo must not overwrite externally replaced rules")
        XCTAssertEqual(edits.count, 1)
    }
}
