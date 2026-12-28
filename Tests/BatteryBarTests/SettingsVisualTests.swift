import AppKit
import XCTest
@testable import BatteryBar

private final class VisualTestUpdater: NSObject {
    @objc dynamic var canCheckForUpdates = true
    @objc func checkForUpdates(_ sender: Any?) {}
}

@MainActor
final class SettingsVisualTests: XCTestCase {
#if !APP_STORE
    func testBuddyFeedbackOffersOnlyAnEmailDraft() throws {
        _ = NSApplication.shared
        var drafts: [URL] = []
        let pane = BuddySettingsPane(toggleBuddy: { XCTFail("Unexpected launch") },
                                     toggleDock: { XCTFail("Unexpected Dock change") },
                                     openURL: { drafts.append($0); return true })
        let notice = try control(NSTextField.self, "experimental.notice", in: pane.view)
        XCTAssertEqual(notice.stringValue, L10n.tr("Battery Buddy is still in development and may change."))
        let button = try control(NSButton.self, "experimental.feedback", in: pane.view)
        XCTAssertEqual(button.title, L10n.tr("Send Feedback…"))
        XCTAssertTrue(drafts.isEmpty)
        button.performClick(nil)
        XCTAssertEqual(drafts.count, 1)
        let draft = try XCTUnwrap(URLComponents(url: XCTUnwrap(drafts.first), resolvingAgainstBaseURL: false))
        XCTAssertEqual(draft.scheme, "mailto")
        XCTAssertEqual(draft.path, "support@apollozac.com")
        XCTAssertEqual(draft.queryItems, [URLQueryItem(name: "subject", value: L10n.tr("Battery Buddy feedback"))])
    }

    func testBuddyFeedbackShowsAddressIfMailCannotOpen() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsWindowController.contentSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Presenting a real sheet orders even a hidden parent window onscreen.
        var captured: NSAlert?
        let pane = BuddySettingsPane(toggleBuddy: {}, toggleDock: {}, openURL: { _ in false },
                                     presentMailError: { alert, parent in
            XCTAssertTrue(parent === window)
            captured = alert
        })
        window.contentView = pane.view
        defer { window.close() }
        let button = try control(NSButton.self, "experimental.feedback", in: pane.view)
        button.performClick(nil)
        let alert = try XCTUnwrap(captured)
        XCTAssertEqual(alert.messageText, L10n.tr("Couldn’t Open Mail"))
        XCTAssertEqual(alert.informativeText, L10n.tr("Email your feedback to %@.", "support@apollozac.com"))
        XCTAssertNil(window.attachedSheet)
        XCTAssertFalse(window.isVisible)
    }

    func testExperimentalBuddyControlsFollowHostAndDockWithoutStartingEither() throws {
        _ = NSApplication.shared
        let controller = makeGeometryController()
        defer { controller.close() }
        var toggles = 0, dockToggles = 0
        controller.onToggleBuddy = { toggles += 1 }
        controller.onToggleBuddyDock = { dockToggles += 1 }
        controller.updateBuddySettings(visible: false, inDock: true)
        let window = try XCTUnwrap(controller.window)
        let toolbar = try XCTUnwrap(window.toolbar)
        let item = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier == BetterBatterySettingsPane.experimental.toolbarIdentifier })
        XCTAssertNotNil(item.image)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(window.title, L10n.tr("Experimental"))
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let panel = try control(NSButton.self, "experimental.buddy", in: root)
        let dock = try control(NSButton.self, "experimental.dock", in: root)
        XCTAssertEqual(panel.title, L10n.tr("Show Battery Buddy"))
        XCTAssertEqual(dock.state, .on)
        XCTAssertEqual(toggles + dockToggles, 0)
        panel.performClick(nil)
        controller.updateBuddySettings(visible: true, inDock: true)
        XCTAssertEqual(panel.title, L10n.tr("Return to Dock"))
        dock.performClick(nil)
        controller.updateBuddySettings(visible: true, inDock: false)
        XCTAssertEqual(panel.title, L10n.tr("Hide Battery Buddy"))
        XCTAssertEqual(dock.state, .off)
        controller.selectPane(.general)
        controller.updateBuddySettings(visible: false, inDock: false)
        controller.selectPane(.experimental)
        XCTAssertEqual(panel.title, L10n.tr("Show Battery Buddy"))
        XCTAssertEqual(toggles, 1)
        XCTAssertEqual(dockToggles, 1)
    }
#endif

    func testHistoryDiagnosticsOnlyRunOnRequestAndResetWhenLeaving() async throws {
        _ = NSApplication.shared
        var powerReads = 0
        var appReads = 0
        var journal = BatteryUsageJournal()
        let now = Date()
        for step in 0...288 where !(85..<122).contains(step) {
            let charging = (147..<190).contains(step)
            let level = step < 147 ? 96 - step / 2 : charging ? 23 + (step - 147) * 7 / 4 : 98 - (step - 190) / 2
            let date = now - Double(288 - step) * 300
            if step == 265 { journal.screenDidSleep(at: date) }
            if step == 284 { journal.screenDidWake(at: date) }
            journal.observe(.init(percentage: level, isCharging: charging, isConnectedToPower: charging,
                                  minutesRemaining: nil), now: date)
        }
        let controller = makeGeometryController(historySource: { journal }, makeDiagnostics: {
            PowerActivityCard(readPower: {
                powerReads += 1
                return .init(sampledAt: now, watts: 14.2, sleepBlockers: [
                    .init(name: "Video Conference, Music, Audio Capture", preventsSystemSleep: true),
                    .init(name: "Movie Player", preventsSystemSleep: false)
                ])
            }, readApps: {
                appReads += 1
                return .init(sampledAt: now, apps: [.init(name: "Photo Studio", watts: 1.8),
                                                     .init(name: "Music", watts: 0.2)])
            })
        })
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_APPEARANCE"] == "dark" ? .darkAqua : .aqua)
        controller.selectPane(.history)
        let root = try XCTUnwrap(window.contentView as? NSScrollView)
        let document = try XCTUnwrap(root.documentView)
        let check = try control(NSButton.self, "history.checkPower", in: document)
        let measure = try control(NSButton.self, "history.measureApps", in: document)
        let menu = try control(NSPopUpButton.self, "history.export", in: document)
        XCTAssertEqual(menu.itemTitles.dropFirst().map { $0 }, ["CSV…", "JSON…"])
        XCTAssertEqual(menu.itemArray.dropFirst().map(\.tag), HistoryExport.allCases.map(\.rawValue))
        controller.updateHistory()
        await Task.yield()
        XCTAssertEqual([powerReads, appReads], [0, 0])
        @MainActor func has(_ text: String) -> Bool {
            descendants(in: document, of: NSTextField.self).contains { $0.stringValue == text && !$0.isHiddenOrHasHiddenAncestor }
        }
        for button in [check, measure] {
            button.performClick(nil)
            XCTAssertFalse(check.isEnabled || measure.isEnabled)
            for _ in 0..<100 where !check.isEnabled { await Task.yield() }
            XCTAssertTrue(check.isEnabled && measure.isEnabled)
            controller.updateHistory()
            root.layoutSubtreeIfNeeded()
            document.layoutSubtreeIfNeeded()
            XCTAssertEqual(has("Movie Player"), button === check)
            XCTAssertEqual(has("Photo Studio"), button === measure)
            let card = try control(NSView.self, "history.power", in: document)
            for item in descendants(in: card, of: NSControl.self) where !item.isHiddenOrHasHiddenAncestor {
                let rect = item.convert(item.bounds, to: card)
                XCTAssertTrue(card.bounds.insetBy(dx: -1, dy: -1).contains(rect), item.description)
                XCTAssertGreaterThan(rect.height, 0, item.description)
            }
            try render(document, named: button === check ? "settings-history-power" : "settings-history-apps")
        }
        XCTAssertEqual([powerReads, appReads], [1, 1])
        window.toolbar?.selectedItemIdentifier = BetterBatterySettingsPane.general.toolbarIdentifier
        controller.selectPane(.general)
        controller.selectPane(.history)
        XCTAssertFalse(has("Photo Studio"))
        measure.performClick(nil)
        controller.endHistorySession()
        await Task.yield()
        XCTAssertTrue(measure.isEnabled)
        XCTAssertFalse(has("Photo Studio"))
    }

    func testHistoryWithSessionsAndOvernightDrain() throws {
        _ = NSApplication.shared
        var journal = BatteryUsageJournal()
        let controller = makeGeometryController(historySource: { journal })
        defer { controller.close() }
        controller.selectPane(.history)
        let root = try XCTUnwrap(controller.window?.contentView)
        let scroll = try XCTUnwrap(root as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let midnight = Calendar.current.startOfDay(for: Date())
        func observe(_ level: Int, at date: Date, ac: Bool = false) {
            journal.observe(.init(percentage: level, isCharging: ac, isConnectedToPower: ac, minutesRemaining: nil), now: date)
        }
        for (index, drop) in [13, 8, 35, 21, 9, 26, 17].enumerated() {
            let date = midnight + Double(index - 6) * 86400 + 8 * 3600
            observe(96, at: date - 60, ac: true)
            observe(96, at: date)
            for i in 1...12 {
                observe(96 - drop * i / 12, at: date + Double(i * 300))
            }
            if index == 5 {
                let sleep = midnight - 3600
                observe(68, at: sleep)
                journal.willSleep(at: sleep)
                journal.didWake(at: sleep + 8 * 3600)
                observe(65, at: sleep + 8 * 3600)
            }
            observe(index == 5 ? 65 : 96 - drop, at: date + (index == 5 ? 83_000 : 3660), ac: true)
        }
        controller.updateHistory()
        root.layoutSubtreeIfNeeded()
        document.layoutSubtreeIfNeeded()
        let labels = descendants(in: document, of: NSTextField.self).filter { !$0.isHiddenOrHasHiddenAncestor }
        XCTAssertTrue(labels.contains { $0.stringValue == L10n.tr("Overnight battery drain") })
        XCTAssertTrue(labels.contains { $0.stringValue == "−" + L10n.percentage(3) })
        XCTAssertTrue(labels.contains { $0.stringValue == L10n.tr("Last time on battery") })
        XCTAssertFalse(labels.contains { $0.stringValue == L10n.tr("Waiting for an unplug and reconnect.") })
        for label in labels {
            let rect = label.convert(label.bounds, to: document)
            XCTAssertTrue(document.bounds.insetBy(dx: -1, dy: -1).contains(rect), label.stringValue)
            XCTAssertGreaterThan(rect.height, 0, label.stringValue)
        }
        try render(document, named: "settings-history-full")
    }

    func testAdaptiveChoicesAndLiveTimePreview() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(.init())
            AdaptiveConfiguration().store()
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            let live = try XCTUnwrap(descendants(in: root, of: BatterySettingsPreview.self).first { $0.scale == 2 })
            let menu = try control(NSPopUpButton.self, "general.format", in: root)
            @MainActor func choose(_ button: NSPopUpButton, _ title: String) {
                button.selectItem(withTitle: title)
                XCTAssertTrue(button.sendAction(button.action, to: button.target))
            }
            @MainActor func text() -> String? { descendants(in: live, of: NSTextField.self).first?.stringValue }
            for format in IndicatorFormat.allCases {
                choose(menu, format.title)
                XCTAssertEqual(AppPreferences.indicatorFormat, format)
                controller.updateBatterySnapshot(AdaptiveState.onBattery.example)
                root.layoutSubtreeIfNeeded()
                XCTAssertEqual(text(), format.title(for: AdaptiveState.onBattery.example, appearance: .init()))
                XCTAssertLessThanOrEqual(try XCTUnwrap(live.subviews.first).frame.width, live.bounds.width + 1)
                if format == .percentageAndTime { try render(root, named: "settings-combined") }
            }
            choose(menu, IndicatorFormat.compactTime.title)
            XCTAssertEqual(text(), "6:24")
            controller.updateBatterySnapshot(.init(percentage: 72, isCharging: false, isConnectedToPower: false, minutesRemaining: 383))
            XCTAssertEqual(text(), "6:23")
            controller.selectPane(.adaptive)
            let pane = try XCTUnwrap(controller.window?.contentView)
            let toggle = try control(NSSwitch.self, "adaptive.enabled", in: pane)
            XCTAssertEqual(toggle.state, .off)
            let template = try control(NSPopUpButton.self, "adaptive.template", in: pane)
            choose(template, L10n.tr("Minimal"))
            XCTAssertEqual(text(), "6:23", "Browsing a template should not enable it.")
            toggle.state = .on
            XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
            XCTAssertTrue(AdaptiveConfiguration.load().enabled)
            XCTAssertNil(text())
            let look = try control(NSPopUpButton.self, "adaptive.charging.Appearance", in: pane)
            let format = try control(NSPopUpButton.self, "adaptive.charging.Format", in: pane)
            controller.updateBatterySnapshot(AdaptiveState.charging.example)
            XCTAssertEqual(text(), "0:41")
            choose(look, L10n.tr("Icon Only"))
            XCTAssertFalse(format.isEnabled)
            XCTAssertNil(text())
            choose(look, L10n.tr("Classic"))
            XCTAssertTrue(format.isEnabled)
            choose(format, IndicatorFormat.percentageAndTime.title)
            XCTAssertEqual(template.titleOfSelectedItem, L10n.tr("Custom"))
            XCTAssertEqual(AdaptiveConfiguration.load()[.charging].format, .percentageAndTime)
            XCTAssertTrue(try XCTUnwrap(text()).contains(" · "))
            pane.layoutSubtreeIfNeeded()
            try render(pane, named: "settings-adaptive-active")
            toggle.state = .off
            XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
            controller.selectPane(.general)
            XCTAssertEqual(text(), "0:41")
            XCTAssertEqual(BatteryPreviewAppearance.current, .init())
        }
    }

    func testVisibilityControlsAndSavedRow() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(.init())
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            try chooseRoute(1, in: root)
            let menu = try control(NSPopUpButton.self, "general.visibility", in: root)
            menu.selectItem(at: 2)
            XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
            XCTAssertEqual(BatteryPreviewAppearance.current.visibility, .below20)
            let preview = try XCTUnwrap(descendants(in: root, of: BatterySettingsPreview.self).first)
            controller.updateBatterySnapshot(BatterySnapshot(percentage: 60, isCharging: true,
                isConnectedToPower: true, minutesRemaining: nil))
            XCTAssertTrue(descendants(in: preview, of: NSTextField.self).isEmpty)
            let layout = try control(NSSegmentedControl.self, "general.layout", in: root)
            layout.selectedSegment = 2
            XCTAssertTrue(layout.sendAction(layout.action, to: layout.target))
            XCTAssertFalse(menu.isEnabled)
            let iconGroup = try control(NSView.self, "general.iconGroup", in: root)
            XCTAssertTrue(iconGroup.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(menu.isHiddenOrHasHiddenAncestor)
            let symbol = try control(NSButton.self, "general.powerSymbol", in: root)
            symbol.performClick(nil)
            XCTAssertTrue(BatteryPreviewAppearance.current.powerSymbol)
            XCTAssertNotNil(descendants(in: preview, of: NSImageView.self).first?.image)
            let choice = SettingsPresetButton(preset: .saved(.init(name: "Desk", appearance: .current)))
            XCTAssertEqual(choice.title, "Desk")
            XCTAssertEqual(choice.state, .on)
            root.layoutSubtreeIfNeeded()
            try render(root, named: "settings-number-symbol")
            layout.selectedSegment = 0
            XCTAssertTrue(layout.sendAction(layout.action, to: layout.target))
            XCTAssertFalse(iconGroup.isHiddenOrHasHiddenAncestor)
            XCTAssertFalse(menu.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(symbol.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(BatteryPreviewAppearance.current.visibility, .below20)
        }
    }

    func testPreviewEditsGeneralWithoutDisablingAdaptiveOrChangingSavedLooks() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            let original = UserDefaults.standard.data(forKey: "SavedConfigurations.v1")
            defer { UserDefaults.standard.set(original, forKey: "SavedConfigurations.v1") }
            let saved = SavedConfiguration(name: String(repeating: "W", count: 32), appearance: .init())
            SavedConfiguration.store([saved])
            AppPreferences.applyAppearance(saved.appearance)
            AppPreferences.indicatorFormat = .percentage
            var adaptive = AdaptiveConfiguration()
            adaptive.enabled = true
            adaptive[.onBattery] = .init(look: .iconOnly)
            adaptive[.lowPower] = .init(look: .iconOnly)
            adaptive.store()
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            root.layoutSubtreeIfNeeded()
            let label = try currentConfiguration(in: root)
            XCTAssertTrue(label.stringValue.contains(saved.name))
            XCTAssertTrue(root.bounds.contains(label.convert(label.bounds, to: root)))
            XCTAssertTrue(descendants(in: root, of: NSTextField.self).contains { $0.stringValue == L10n.tr("Saved") })
            let preview = try XCTUnwrap(descendants(in: root, of: BatterySettingsPreview.self).first { $0.scale == 2 })
            let choice = try XCTUnwrap(descendants(in: root, of: SettingsPresetButton.self).first { $0.preset == .numberOnly })
            choice.performClick(nil)
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(descendants(in: preview, of: NSTextField.self).first?.stringValue, L10n.percentage(73))
            XCTAssertTrue(descendants(in: preview, of: NSImageView.self).isEmpty)
            XCTAssertEqual(AdaptiveConfiguration.load(), adaptive)
            XCTAssertEqual(SavedConfiguration.load(), [saved])
            try render(root, named: "settings-general-overridden")
            try control(NSButton.self, "general.manageAdaptive", in: root).performClick(nil)
            XCTAssertEqual(controller.window?.toolbar?.selectedItemIdentifier, BetterBatterySettingsPane.adaptive.toolbarIdentifier)
            XCTAssertTrue(AdaptiveConfiguration.load().enabled)
        }
    }

    func testSetupCanBeReopenedAndSkippedWithoutApplyingDraft() throws {
        _ = NSApplication.shared
        let settings = makeGeometryController()
        defer { settings.close() }
        var opened = false
        settings.onShowSetup = { opened = true }
        let root = try XCTUnwrap(settings.window?.contentView)
        let replay = try control(NSButton.self, "general.setup", in: root)
        XCTAssertTrue(replay.sendAction(replay.action, to: replay.target))
        XCTAssertTrue(opened)
        let setup = BatterySetupController(snapshot: nil)
        setup.onFinish = { _, _ in XCTFail("Skip must not apply preferences or request notification access") }
        let view = try XCTUnwrap(setup.window?.contentView)
        let initial = BatteryPreviewAppearance.current
        for name in ["choice.2", "continue", "continue", "skip"] {
            let button = try control(NSButton.self, "setup." + name, in: view)
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
        }
        XCTAssertEqual(initial, .current)
    }

    func testWelcomePagesFitAndSaveOnlyOnFinish() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = NSApp.applicationIconImage
        defer { NSApp.applicationIconImage = original }
        if let iconPath = ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_ICON"] {
            NSApp.applicationIconImage = try XCTUnwrap(NSImage(contentsOfFile: iconPath))
        }
        let setup = BatterySetupController(snapshot: AdaptiveState.onBattery.example,
                                            draft: BatterySetupDraft(defaults: defaults))
        let window = try XCTUnwrap(setup.window)
        window.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_APPEARANCE"] == "dark" ? .darkAqua : .aqua)
        let root = try XCTUnwrap(window.contentView)
        var results: [BatterySetupDraft] = []
        setup.onFinish = { draft, ask in
            XCTAssertTrue(ask)
            results.append(draft)
        }
        func click(_ name: String) throws {
            let button = try control(NSButton.self, "setup." + name, in: root)
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            root.layoutSubtreeIfNeeded()
        }
        func inspect(_ name: String) throws {
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(root.bounds.size, BatterySetupController.contentSize)
            for button in descendants(in: root, of: NSButton.self) where !button.isHiddenOrHasHiddenAncestor {
                XCTAssertGreaterThanOrEqual(button.bounds.width + 1, button.intrinsicContentSize.width, button.title)
                XCTAssertTrue(root.bounds.insetBy(dx: -1, dy: -1).contains(button.convert(button.bounds, to: root)), button.title)
            }
            for stack in descendants(in: root, of: NSStackView.self) where !stack.isHiddenOrHasHiddenAncestor {
                XCTAssertFalse(stack.hasAmbiguousLayout, "\(name) \(stack.frame) \(stack.arrangedSubviews.map { type(of: $0) })")
            }
            try render(root, named: "settings-setup-" + name)
        }
        try inspect("start")
        try click("choice.1")
        setup.update(AdaptiveState.charging.example, at: Date())
        XCTAssertEqual(try control(BatterySettingsPreview.self, "setup.preview", in: root).snapshot, AdaptiveState.charging.example)
        try inspect("indicator")
        try click("continue")
        try inspect("hide")
        try click("back")
        try click("continue")
        try click("continue")
        setup.updatePermission(.denied)
        try inspect("denied")
        setup.updatePermission(.notDetermined)
        try inspect("alerts")
        let full = try control(NSButton.self, "setup.alert.100", in: root)
        full.state = .on
        try click("alert.100")
        try click("back")
        try click("continue")
        XCTAssertEqual(try control(NSButton.self, "setup.alert.100", in: root).state, .on)
        XCTAssertTrue(results.isEmpty)
        try click("continue")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.preset, .classic)
        XCTAssertTrue(try XCTUnwrap(results.first).selected(100, direction: .charging))
        XCTAssertFalse(AppPreferences.notificationLevels(.charging, defaults: defaults).contains(100))
    }

    func testAlertOptionsExpandPersistAndFit() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let keys = ["NotificationToneVolume", "NotificationToneSubtle", "Alert.AutoClear", "Alert.PowerDisconnect",
                    "Alert.SlowCharge", "Alert.TimeLeft", "Alert.RepeatLow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        keys.forEach { defaults.removeObject(forKey: $0) }
        BatteryTonePreferences(volume: 100, subtle: true).store(in: defaults)
        let controller = makeGeometryController()
        defer { controller.close() }
        controller.selectPane(.notifications)
        let root = try XCTUnwrap(controller.window?.contentView)
        let disclosure = try control(NSButton.self, "alerts.disclosure", in: root)
        controller.presentAuthorization(.authorized)
        root.layoutSubtreeIfNeeded()
        let volume = try control(NSSlider.self, "alerts.volume", in: root)
        let style = try control(NSPopUpButton.self, "alerts.style", in: root)
        let autoClear = try control(NSButton.self, "alerts.autoClear", in: root)
        XCTAssertFalse(autoClear.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(autoClear.state, .off)
        autoClear.performClick(nil)
        XCTAssertTrue(AppPreferences.autoClearNotifications)
        XCTAssertFalse(BatteryAlertOptions.load().enabled)
        XCTAssertFalse(volume.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(volume.integerValue, 100)
        XCTAssertEqual(style.indexOfSelectedItem, 1)
        for level in [0, 1, 100, 57] {
            volume.integerValue = level
            XCTAssertTrue(volume.sendAction(volume.action, to: volume.target))
            XCTAssertEqual(volume.accessibilityValueDescription(), L10n.percentage(level))
            XCTAssertEqual(BatteryTonePreferences.load(), .init(volume: level, subtle: true))
        }
        style.selectItem(at: 0)
        XCTAssertTrue(style.sendAction(style.action, to: style.target))
        XCTAssertEqual(BatteryTonePreferences.load(), .init(volume: 57, subtle: false))
        try render(root, named: "settings-volume")
        disclosure.performClick(nil)
        root.layoutSubtreeIfNeeded()
        XCTAssertFalse(BatteryAlertOptions.load().enabled)
        XCTAssertEqual(volume.integerValue, 57)
        volume.integerValue = 60
        XCTAssertTrue(volume.sendAction(volume.action, to: volume.target))
        for (name, index) in [("style", 1), ("time", 2)] {
            let menu = try control(NSPopUpButton.self, "alerts." + name, in: root)
            XCTAssertEqual(menu.indexOfSelectedItem, 0)
            menu.selectItem(at: index)
            XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
        }
        for name in ["slow", "disconnect", "repeat"] {
            let toggle = try control(NSButton.self, "alerts." + name, in: root)
            XCTAssertEqual(toggle.state, .off)
            toggle.performClick(nil)
            XCTAssertGreaterThanOrEqual(toggle.bounds.width + 1, toggle.intrinsicContentSize.width)
        }
        XCTAssertEqual(BatteryTonePreferences.load(), .init(volume: 60, subtle: true))
        XCTAssertTrue(AppPreferences.autoClearNotifications)
        autoClear.performClick(nil)
        XCTAssertFalse(AppPreferences.autoClearNotifications)
        XCTAssertEqual(BatteryAlertOptions.load(), .init(disconnect: true, slowCharge: true, minutes: 30, repeatLow: true))
        controller.presentAuthorization(.authorized)
        root.layoutSubtreeIfNeeded()
        try render(root, named: "settings-extra-alerts")
        let time = try control(NSPopUpButton.self, "alerts.time", in: root)
        disclosure.performClick(nil)
        XCTAssertFalse(time.isDescendant(of: root))
        XCTAssertTrue(volume.isDescendant(of: root))
        XCTAssertTrue(style.isDescendant(of: root))
    }

    func testNotificationPermissionBanner() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil)
        defer { controller.close() }
        controller.selectPane(.notifications)
        let root = try XCTUnwrap(controller.window?.contentView)
        controller.presentAuthorization(.notDetermined)
        root.layoutSubtreeIfNeeded()
        let button = try XCTUnwrap(descendants(in: root, of: NSButton.self).first {
            $0.action == NSSelectorFromString("enableNotifications")
        })
        XCTAssertEqual(button.title, L10n.tr("Enable Notifications"))
        XCTAssertTrue(root.bounds.contains(button.convert(button.bounds, to: root)))
        XCTAssertGreaterThan(button.bounds.height, 0)
        try render(root, named: "settings-notifications-permission")
        controller.presentAuthorization(.denied)
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(button.title, L10n.tr("Open Notification Settings"))
        XCTAssertEqual(button.action, NSSelectorFromString("openNotificationSettings"))
        XCTAssertEqual(descendants(in: root, of: NSButton.self).filter {
            $0.action == NSSelectorFromString("openNotificationSettings") && !$0.isHiddenOrHasHiddenAncestor
        }.count, 1)
        controller.presentAuthorization(.authorized)
        XCTAssertFalse(button.isDescendant(of: root))
    }

    func testOneTimeAlertIsSeparateFromRecurringLevels() throws {
        _ = NSApplication.shared
        let controller = makeGeometryController()
        defer { controller.close() }
        let before = AppPreferences.notificationLevels(.discharging)
        controller.selectPane(.notifications)
        let root = try XCTUnwrap(controller.window?.contentView)
        let alert = try XCTUnwrap(OneTimeBatteryAlert(threshold: 45, snapshot: AdaptiveState.onBattery.example))
        controller.presentOneTimeAlert(alert)
        controller.presentAuthorization(.authorized)
        root.layoutSubtreeIfNeeded()
        let label = try control(NSTextField.self, "alerts.oneTime", in: root)
        XCTAssertTrue(label.stringValue.contains(L10n.percentage(45)))
        XCTAssertTrue(label.stringValue.contains(L10n.tr("Battery Draining")))
        let cancel = try control(NSButton.self, "alerts.cancelOneTime", in: root)
        XCTAssertTrue(root.bounds.contains(cancel.convert(cancel.bounds, to: root)))
        try render(root, named: "settings-one-time")
        controller.onCancelOneTime = { [weak controller] in controller?.presentOneTimeAlert(nil) }
        cancel.performClick(nil)
        XCTAssertFalse(cancel.isDescendant(of: root))
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging), before)
    }

    func testCustomAlertRowsStayUniqueAndMatchPresetCheckboxes() throws {
        _ = NSApplication.shared
        let keys = ["DischargingNotificationThresholds", "AdditionalDischargingThresholds",
                    "CustomDischargingNotificationEnabled"]
        let defaults = UserDefaults.standard
        let old = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, old) { defaults.set(value, forKey: key) } }
        AppPreferences.setNotificationLevels([20], for: .discharging)
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil)
        defer { controller.close() }
        controller.selectPane(.notifications)
        let root = try XCTUnwrap(controller.window?.contentView)
        let first = try XCTUnwrap(descendants(in: root, of: CustomBatteryAlertRow.self).first)
        let stack = try XCTUnwrap(first.superview as? NSStackView)
        func rows() -> [CustomBatteryAlertRow] { stack.arrangedSubviews.compactMap { $0 as? CustomBatteryAlertRow } }
        first.checkbox.performClick(nil)
        XCTAssertEqual(rows().map(\.level), [30, 29])
        let second = try XCTUnwrap(rows().last)
        second.checkbox.performClick(nil)
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging), [20, 29, 30])
        first.checkbox.performClick(nil)
        XCTAssertEqual(rows().map(\.level), [29, 30])
        second.field.integerValue = 21
        second.controlTextDidEndEditing(Notification(name: NSText.didEndEditingNotification))
        let stepper = try XCTUnwrap(descendants(in: second, of: NSStepper.self).first)
        stepper.integerValue = 20
        XCTAssertTrue(stepper.sendAction(stepper.action, to: stepper.target))
        XCTAssertEqual(second.level, 19)
        XCTAssertTrue(second.isDescendant(of: root))
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging), [19, 20])
        second.field.integerValue = 10
        second.controlTextDidEndEditing(Notification(name: NSText.didEndEditingNotification))
        XCTAssertEqual(rows().count, 1)
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging), [10, 20])
        let preset = try XCTUnwrap(descendants(in: root, of: NSButton.self).first {
            $0.tag == 10 && $0.action == NSSelectorFromString("toggleDischargingNotificationThreshold:")
        })
        XCTAssertEqual(preset.state, .on)
        preset.performClick(nil)
        XCTAssertEqual(AppPreferences.notificationLevels(.discharging), [20])
    }

    func testNotificationPercentagesFollowLocalizedPlacement() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil)
        defer { controller.close() }
        controller.selectPane(.notifications)
        let content = try XCTUnwrap(controller.window?.contentView)
        let presets = descendants(in: content, of: NSButton.self).filter { button in
            button.action == NSSelectorFromString("toggleChargingNotificationThreshold:")
                || button.action == NSSelectorFromString("toggleDischargingNotificationThreshold:")
        }
        XCTAssertEqual(presets.count, AppPreferences.chargingNotificationPresets.count + AppPreferences.dischargingNotificationPresets.count)
        for preset in presets {
            XCTAssertEqual(preset.title, L10n.percentage(preset.tag))
        }
        let customRows = descendants(in: content, of: CustomBatteryAlertRow.self)
        XCTAssertGreaterThanOrEqual(customRows.count, 2)
        for row in customRows {
            let fieldIndex = try XCTUnwrap(row.arrangedSubviews.firstIndex { $0 === row.field })
            let symbolIndex = try XCTUnwrap(row.arrangedSubviews.firstIndex { ($0 as? NSTextField)?.stringValue == "%" })
            XCTAssertEqual(symbolIndex < fieldIndex, L10n.percentSymbolPrecedesNumber)
        }
    }

    func testAllPanesLayOutAndRender() throws {
        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }
        switch ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        let cache = BatteryHealthCache()
        let condition = ProcessInfo.processInfo.environment["BETTER_BATTERY_LONG_CONDITION"] == "1" ? "Service Recommended" : "Good"
        cache.snapshot = BatteryHealthSnapshot(condition: condition, maximumCapacity: 92, cycleCount: 444)
        cache.lastRefresh = Date()
        let controller = SettingsWindowController(batteryHealthCache: cache, notificationManager: nil,
            batterySnapshot: BatterySnapshot(percentage: 73, isCharging: false, isConnectedToPower: false, minutesRemaining: 240), applicationInfo: [
            "CFBundleShortVersionString": "1.7.3",
            "BetterBatteryTipURL": "https://buy.stripe.com/7sY289aGy9Orf23g5a5EY01"
        ])
        let updater = VisualTestUpdater()
        controller.configureUpdates(target: updater, availability: updater, action: #selector(VisualTestUpdater.checkForUpdates(_:)))
        defer { controller.close() }
        for pane in BetterBatterySettingsPane.allCases {
            controller.selectPane(pane)
            let root = try XCTUnwrap(controller.window?.contentView)
            root.layoutSubtreeIfNeeded()
            let view = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
            let document = try XCTUnwrap(view.documentView)
            document.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(document.frame.height, 100)
            XCTAssertGreaterThan(document.frame.width, 500)
            XCTAssertLessThanOrEqual(document.frame.width, view.contentView.bounds.width + 1)
            XCTAssertEqual(root.bounds.size, SettingsWindowController.contentSize)
            for button in descendants(in: document, of: NSButton.self)
                where !button.isHiddenOrHasHiddenAncestor && !(button is SettingsPresetButton) {
                let frame = button.convert(button.bounds, to: document)
                XCTAssertTrue(document.bounds.insetBy(dx: -1, dy: -1).contains(frame), button.title)
                XCTAssertGreaterThanOrEqual(button.bounds.width + 1, button.intrinsicContentSize.width, button.title)
            }
            if pane == .notifications {
                XCTAssertLessThanOrEqual(document.bounds.height, view.contentView.bounds.height + 1,
                                         "Default notification controls should fit without scrolling")
            }
            if pane == .general {
                let previews = descendants(in: root, of: BatterySettingsPreview.self).filter(\.usesCurrentAppearance)
                XCTAssertEqual(previews.count, 1, "Collapsed examples should not reserve space or appear in VoiceOver")
                for preview in previews where !preview.isHiddenOrHasHiddenAncestor {
                    XCTAssertGreaterThan(preview.frame.width, 50)
                    let content = try XCTUnwrap(preview.subviews.first as? NSStackView)
                    XCTAssertLessThanOrEqual(content.frame.width, preview.bounds.width + 1)
                }
                let rows = descendants(in: document, of: SettingsPresetButton.self)
                XCTAssertEqual(rows.count, BatteryAppearancePreset.allCases.count)
                let route = try control(ConfigurationRoutePicker.self, "general.configurationRoute", in: root)
                XCTAssertFalse(route.isDescendant(of: view))
                XCTAssertEqual(descendants(in: route, of: NSButton.self).count, 2)
                try chooseRoute(1, in: root)
                let navigation = route.convert(route.bounds, to: root)
                let live = try XCTUnwrap(previews.first { $0.scale == 2 })
                let before = live.convert(live.bounds, to: root)
                view.contentView.scroll(to: NSPoint(x: 0, y: 200))
                root.layoutSubtreeIfNeeded()
                XCTAssertEqual(live.convert(live.bounds, to: root), before, "Live preview stays pinned while options scroll")
                XCTAssertEqual(route.convert(route.bounds, to: root), navigation)
                try chooseRoute(0, in: root)
                XCTAssertEqual(view.contentView.bounds.minY, 0, accuracy: 0.5)
                let app = try control(SettingsCardView.self, "general.appGroup", in: document)
                app.scrollToVisible(app.bounds)
                root.layoutSubtreeIfNeeded()
                let appButtons = descendants(in: app, of: NSButton.self)
                let tip = try XCTUnwrap(appButtons.first { $0.title == L10n.tr("Tip the Developer…") })
                let update = try XCTUnwrap(appButtons.first { $0.title == L10n.tr("Check for Updates…") })
                let left = tip.convert(tip.bounds, to: root)
                let right = update.convert(update.bounds, to: root)
                XCTAssertEqual(left.midY, right.midY, accuracy: 0.5)
                XCTAssertLessThan(left.maxX, right.minX)
                XCTAssertTrue(root.bounds.contains(left) && root.bounds.contains(right))
                XCTAssertGreaterThanOrEqual(left.width + 1, tip.intrinsicContentSize.width)
                XCTAssertGreaterThanOrEqual(right.width + 1, update.intrinsicContentSize.width)
                try render(root, named: "settings-app")
                view.contentView.scroll(to: .zero)
            }
            if pane == .batteryHealth {
                let stack = try XCTUnwrap(document.subviews.first as? NSStackView)
                for card in stack.arrangedSubviews where card is SettingsCardView && !card.isHidden {
                    XCTAssertGreaterThan(card.frame.height, 45, "Health cards must contain their metric without overlap")
                }
            }
            if let output = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] {
                let directory = URL(fileURLWithPath: output, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                for (name, renderView) in [(pane.rawValue, pane == .general ? root : document), (pane.rawValue + "-controls", document)] {
                    let bitmap = try XCTUnwrap(renderView.bitmapImageRepForCachingDisplay(in: renderView.bounds))
                    renderView.cacheDisplay(in: renderView.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: directory.appendingPathComponent("settings-\(name)-\(L10n.currentLanguageCode).png"))
                }
            }
        }
    }

    func testTipButtonOnlyAppearsWithConfiguredCheckout() throws {
        _ = NSApplication.shared
        func buttons(in view: NSView) -> [NSButton] {
            (view as? NSButton).map { [$0] } ?? []
                + view.subviews.flatMap { buttons(in: $0) }
        }
        for configured in [false, true] {
            let info = configured ? ["BetterBatteryTipURL": "https://buy.stripe.com/7sY289aGy9Orf23g5a5EY01"] : [:]
            let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil, applicationInfo: info)
            defer { controller.close() }
            let content = try XCTUnwrap(controller.window?.contentView)
            let tips = buttons(in: content).filter { $0.title == L10n.tr("Tip the Developer…") }
            XCTAssertEqual(tips.count, configured ? 1 : 0)
            if let tip = tips.first {
                XCTAssertNotNil(tip.target)
                XCTAssertEqual(tip.action, NSSelectorFromString("openTipPage"))
                XCTAssertTrue(tip.isEnabled)
            }
        }
    }

    func testAppearancePreviewDoesNotChangePreferences() {
        let before = (AppPreferences.batteryDesign, AppPreferences.percentageTextStyle, AppPreferences.reverseBattery, AppPreferences.showsPercentageOnly)
        let preview = BatterySettingsPreview()
        preview.update(snapshot: BatterySnapshot(percentage: 80, isCharging: true, isConnectedToPower: true, minutesRemaining: nil))
        preview.update(snapshot: BatterySnapshot(percentage: 19, isCharging: false, isConnectedToPower: false, minutesRemaining: 40))
        preview.refresh()
        XCTAssertEqual(AppPreferences.batteryDesign, before.0)
        XCTAssertEqual(AppPreferences.percentageTextStyle, before.1)
        XCTAssertEqual(AppPreferences.reverseBattery, before.2)
        XCTAssertEqual(AppPreferences.showsPercentageOnly, before.3)
    }

    func testLivePreviewChangesWithoutChangingExampleLevels() throws {
        _ = NSApplication.shared
        let initial = BatterySnapshot(percentage: 73, isCharging: false, isConnectedToPower: false, minutesRemaining: 240)
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil, batterySnapshot: initial)
        defer { controller.close() }
        let content = try XCTUnwrap(controller.window?.contentView)
        let previews = descendants(in: content, of: BatterySettingsPreview.self).filter(\.usesCurrentAppearance)
        let live = try XCTUnwrap(previews.first { $0.scale == 2 })
        let disclosure = try control(NSButton.self, "general.showExamples", in: content)
        XCTAssertFalse(previews.contains { $0.scale == 1 })
        disclosure.performClick(nil)
        let strip = try control(NSView.self, "general.examples", in: content)
        let examples = descendants(in: strip, of: BatterySettingsPreview.self)
        content.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(descendants(in: content, of: NSScrollView.self).first)
        XCTAssertFalse(strip.isDescendant(of: scroll), "Examples belong to the live preview, not either route")
        XCTAssertGreaterThan(strip.bounds.height, 0)
        XCTAssertLessThanOrEqual(strip.convert(strip.bounds, to: content).maxY, scroll.frame.minY)
        let exampleSnapshots = examples.map(\.snapshot)
        XCTAssertEqual(live.snapshot, initial)
        XCTAssertEqual(exampleSnapshots.compactMap { $0?.percentage }, [5, 20, 50, 80, 100])
        XCTAssertEqual(exampleSnapshots.compactMap { $0?.isConnectedToPower }, [false, false, false, true, true])

        let states = [
            BatterySnapshot(percentage: 72, isCharging: false, isConnectedToPower: false, minutesRemaining: 230),
            BatterySnapshot(percentage: 72, isCharging: true, isConnectedToPower: true, minutesRemaining: nil),
            BatterySnapshot(percentage: 80, isCharging: false, isConnectedToPower: true, minutesRemaining: nil),
            BatterySnapshot(percentage: 100, isCharging: false, isConnectedToPower: true, minutesRemaining: nil)
        ]
        for snapshot in states {
            controller.updateBatterySnapshot(snapshot)
            XCTAssertEqual(live.snapshot, snapshot)
            XCTAssertEqual(live.toolTip, snapshot.hoverDescription)
            XCTAssertEqual(descendants(in: live, of: NSTextField.self).first?.stringValue,
                           BatteryStatusController.percentageTitle(percentage: snapshot.percentage, hidesPercentSymbol: AppPreferences.hidesPercentSymbol))
            XCTAssertTrue(descendants(in: content, of: NSTextField.self).contains {
                $0.stringValue == L10n.tr("Live • %@", snapshot.stateDescription)
            })
            XCTAssertEqual(examples.map(\.snapshot), exampleSnapshots)
        }
        controller.updateBatterySnapshot(nil)
        XCTAssertNil(live.snapshot)
        XCTAssertEqual(descendants(in: live, of: NSTextField.self).first?.stringValue, "—")
        XCTAssertEqual(live.toolTip, L10n.tr("Battery information unavailable"))
        XCTAssertEqual(examples.map(\.snapshot), exampleSnapshots)
        disclosure.performClick(nil)
        XCTAssertFalse(strip.isDescendant(of: content))
    }

    func testAllPreviewsFollowPercentageOnlyPreference() throws {
        _ = NSApplication.shared
        let before = AppPreferences.showsPercentageOnly
        defer { AppPreferences.showsPercentageOnly = before }
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil,
            batterySnapshot: BatterySnapshot(percentage: 32, isCharging: false, isConnectedToPower: false, minutesRemaining: nil))
        defer { controller.close() }
        for onlyPercentage in [false, true] {
            AppPreferences.showsPercentageOnly = onlyPercentage
            controller.selectPane(.general)
            let content = try XCTUnwrap(controller.window?.contentView)
            for preview in descendants(in: content, of: BatterySettingsPreview.self).filter(\.usesCurrentAppearance) {
                XCTAssertEqual(descendants(in: preview, of: NSImageView.self).count, onlyPercentage ? 0 : 1)
                XCTAssertEqual(descendants(in: preview, of: NSTextField.self).count, 1)
            }
        }
    }

    func testNativeControlsApplyPreferencesAndReflectCurrentSelection() throws {
        _ = NSApplication.shared
        let keys = appearancePreferenceKeys
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil,
            batterySnapshot: BatterySnapshot(percentage: 8, isCharging: false, isConnectedToPower: false, minutesRemaining: nil))
        defer { controller.close() }
        let content = try XCTUnwrap(controller.window?.contentView)
        try chooseRoute(1, in: content)
        let layout = try control(NSSegmentedControl.self, "general.layout", in: content)
        layout.selectedSegment = 2
        XCTAssertTrue(layout.sendAction(layout.action, to: layout.target))
        XCTAssertTrue(AppPreferences.showsPercentageOnly)
        layout.selectedSegment = 1
        XCTAssertTrue(layout.sendAction(layout.action, to: layout.target))
        XCTAssertFalse(AppPreferences.showsPercentageOnly)
        XCTAssertEqual(AppPreferences.percentagePosition, .leftOfBattery)
        try choosePopup("Classic", in: content)
        XCTAssertEqual(AppPreferences.batteryDesign, .classic)
        let reverse = try control(NSButton.self, "general.reverse", in: content)
        if reverse.state != .on { reverse.performClick(nil) }
        XCTAssertTrue(AppPreferences.reverseBattery)
        try choosePopup("Full Battery + Bolt", in: content)
        XCTAssertEqual(AppPreferences.chargingIconStyle, .original)
        try choosePopup("Compact", in: content)
        XCTAssertEqual(AppPreferences.percentageTextStyle, .compact)
        let beforeLarge = BatteryPreviewAppearance.current
        try choosePopup("Large", in: content)
        var large = beforeLarge
        large.textStyle = .large
        XCTAssertEqual(BatteryPreviewAppearance.current, large)
        let symbol = try control(NSButton.self, "general.showPercent", in: content)
        if symbol.state != .off { symbol.performClick(nil) }
        XCTAssertTrue(AppPreferences.hidesPercentSymbol)
        try choosePopup("Battery Status", in: content)
        XCTAssertEqual(AppPreferences.batteryColorStyle, .batteryStatus)
        let live = try XCTUnwrap(descendants(in: content, of: BatterySettingsPreview.self).first { $0.scale == 2 })
        XCTAssertFalse(try XCTUnwrap(descendants(in: live, of: NSImageView.self).first?.image).isTemplate)
        try choosePopup("Off", in: content)
        try choosePopup("Off", in: content)
        XCTAssertEqual(AppPreferences.batteryColorStyle, .off)
        XCTAssertTrue(try XCTUnwrap(descendants(in: live, of: NSImageView.self).first?.image).isTemplate)
    }

    func testComparisonRowSupportsHitTestingKeyboardAndAccessibilityPress() throws {
        _ = NSApplication.shared
        let choice = SettingsPresetButton(preset: .standard)
        choice.refresh(current: BatteryAppearancePreset.color.appearance)
        var activations = 0
        choice.onSelect = { activations += 1; choice.refresh(current: BatteryAppearancePreset.standard.appearance) }
        defer { choice.onSelect = nil }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        choice.frame = NSRect(x: 10, y: 8, width: 580, height: choice.fittingSize.height)
        root.addSubview(choice)
        root.layoutSubtreeIfNeeded()
        for x in [28, 100, 305, 536] {
            XCTAssertTrue(root.hitTest(NSPoint(x: CGFloat(x), y: 25)) === choice, "The entire row, including both previews, must be clickable")
        }
        XCTAssertTrue(window.makeFirstResponder(choice))
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        choice.keyDown(with: key)
        XCTAssertEqual(activations, 1)
        XCTAssertEqual(choice.state, .on)
        XCTAssertTrue(choice.accessibilityPerformPress())
        XCTAssertEqual(activations, 2)
        XCTAssertEqual(choice.state, .on)
    }

    func testComparisonSheetOpensWithoutChangingPreferencesAndMatchesExactAppearance() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            var custom = BatteryAppearancePreset.classic.appearance
            custom.reversed = true
            custom.colorStyle = .lowBattery
            for appearance in [custom] + BatteryAppearancePreset.allCases.map(\.appearance) {
                AppPreferences.applyAppearance(appearance)
                let stored = appearancePreferenceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
                let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil)
                defer { controller.close() }
                let root = try XCTUnwrap(controller.window?.contentView)
                let presets = descendants(in: root, of: SettingsPresetButton.self)
                XCTAssertEqual(presets.count, BatteryAppearancePreset.allCases.count)
                XCTAssertEqual(presets.map { $0.title }, BatteryAppearancePreset.allCases.map(\.title))
                for button in presets {
                    XCTAssertEqual(button.title, button.preset.title)
                    XCTAssertEqual(button.state, button.preset.appearance == appearance ? .on : .off)
                    let mark = try control(NSView.self, "general.presets.checkmark", in: button)
                    XCTAssertEqual(mark.isHidden || mark.alphaValue == 0, button.state == .off)
                }
                let matched = BatteryAppearancePreset.allCases.first { $0.appearance == appearance }
                XCTAssertEqual(try currentConfiguration(in: root).stringValue, L10n.tr("Current: %@", matched?.title ?? L10n.tr("Custom")))
                XCTAssertEqual(BatteryPreviewAppearance.current, appearance)
                XCTAssertEqual(appearancePreferenceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, stored,
                               "Opening the sheet must not normalize or replace saved choices")
                controller.selectPane(.notifications)
                controller.selectPane(.general)
                XCTAssertEqual(BatteryPreviewAppearance.current, appearance)
                XCTAssertEqual(appearancePreferenceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, stored)
            }
        }
    }

    func testComparisonRowsApplyCompleteAppearanceAndKeepIndividualChoices() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(BatteryAppearancePreset.standard.appearance)
            let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil)
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            let presets = descendants(in: root, of: SettingsPresetButton.self)

            for preset in BatteryAppearancePreset.allCases {
                let button = try XCTUnwrap(presets.first { $0.preset == preset })
                if preset == .tahoe {
                    XCTAssertTrue(button.toolTip?.contains(L10n.tr("Translucent outline")) == true)
                }
                if preset == .highVisibility {
                    for key in ["Large", "Semibold", "Reserve space for three digits", "High-contrast fill"] {
                        XCTAssertTrue(button.toolTip?.contains(L10n.tr(key)) == true)
                    }
                }
                button.performClick(nil)
                XCTAssertEqual(BatteryPreviewAppearance.current, preset.appearance)
                XCTAssertEqual(button.state, .on)
                XCTAssertEqual(presets.filter { $0.state == .on }.count, 1)
                try chooseRoute(1, in: root)
                try assertControlsMatch(preset.appearance, in: root)
                try chooseRoute(0, in: root)
                XCTAssertEqual(try currentConfiguration(in: root).stringValue, L10n.tr("Current: %@", preset.title))

                button.performClick(nil)
                XCTAssertEqual(button.state, .on, "Clicking the active preset cannot deselect the current appearance")
                XCTAssertEqual(BatteryPreviewAppearance.current, preset.appearance)
            }

            let classic = try XCTUnwrap(presets.first { $0.preset == .classic })
            XCTAssertTrue(classic.accessibilityPerformPress())
            var expected = BatteryAppearancePreset.classic.appearance
            expected.digitWeight = .semibold
            expected.steadyWidth = true
            expected.contrastMode = .on
            XCTAssertEqual(BatteryPreviewAppearance.current, expected, "Switching layouts keeps the reading aids")
            XCTAssertEqual(classic.state, .on)
            XCTAssertEqual(try currentConfiguration(in: root).stringValue, L10n.tr("Current: %@", BatteryAppearancePreset.classic.title))
        }
    }

    func testChangingOnlyTheNumberSideManuallyMatchesTheOtherReversedPreset() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(BatteryAppearancePreset.reversed.appearance)
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            let rows = descendants(in: root, of: SettingsPresetButton.self)
            for (iconPosition, expected) in [(1, BatteryAppearancePreset.reversedNumberLeft), (0, .reversed)] {
                try chooseRoute(1, in: root)
                let layout = try control(NSSegmentedControl.self, "general.layout", in: root)
                layout.selectedSegment = iconPosition
                XCTAssertTrue(layout.sendAction(layout.action, to: layout.target))
                XCTAssertEqual(try control(NSButton.self, "general.reverse", in: root).state, .on)
                XCTAssertEqual(BatteryPreviewAppearance.current, expected.appearance)
                try chooseRoute(0, in: root)
                XCTAssertEqual(rows.filter { $0.state == .on }.map(\.preset), [expected])
                XCTAssertEqual(try currentConfiguration(in: root).stringValue, L10n.tr("Current: %@", expected.title))
            }
        }
    }

    func testFineTuningMarksCustomAndDefaultRestoresEveryAppearanceChoice() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(BatteryAppearancePreset.classic.appearance)
            let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil)
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            let presets = descendants(in: root, of: SettingsPresetButton.self)
            try chooseRoute(1, in: root)
            let reverse = try control(NSButton.self, "general.reverse", in: root)
            reverse.performClick(nil)
            var customized = BatteryAppearancePreset.classic.appearance
            customized.reversed = true
            XCTAssertEqual(BatteryPreviewAppearance.current, customized, "Fine tuning preserves the other selected settings")
            XCTAssertEqual(reverse.state, .on)
            XCTAssertTrue(presets.allSatisfy { $0.state == .off })
            XCTAssertEqual(try currentConfiguration(in: root).stringValue, L10n.tr("Current: %@", L10n.tr("Custom")))

            try choosePopup("Battery Status", in: root)
            customized.colorStyle = .batteryStatus
            XCTAssertEqual(BatteryPreviewAppearance.current, customized)
            XCTAssertTrue(presets.allSatisfy { $0.state == .off })

            try chooseRoute(0, in: root)
            let standard = try XCTUnwrap(presets.first { $0.preset == .standard })
            standard.performClick(nil)
            XCTAssertEqual(BatteryPreviewAppearance.current, BatteryAppearancePreset.standard.appearance)
            XCTAssertEqual(standard.state, .on)
            XCTAssertEqual(presets.filter { $0.state == .on }.count, 1)
            XCTAssertEqual(try currentConfiguration(in: root).stringValue, L10n.tr("Current: %@", BatteryAppearancePreset.standard.title))
            try chooseRoute(1, in: root)
            try assertControlsMatch(.init(), in: root)
        }
    }

    func testPresetSamplesAreFixedAndComparisonColumnsAlignWithoutClipping() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(BatteryAppearancePreset.numberOnly.appearance)
            let controller = SettingsWindowController(batteryHealthCache: BatteryHealthCache(), notificationManager: nil,
                batterySnapshot: BatterySnapshot(percentage: 73, isCharging: false, isConnectedToPower: false, minutesRemaining: nil))
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            root.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
            let document = try XCTUnwrap(scroll.documentView)
            document.layoutSubtreeIfNeeded()
            let presets = descendants(in: document, of: SettingsPresetButton.self)
            XCTAssertEqual(presets.count, BatteryAppearancePreset.allCases.count)
            let panel = try control(SettingsCardView.self, "general.comparisonPanel", in: document)
            for preset in presets {
                let rowFrame = preset.convert(preset.bounds, to: panel)
                XCTAssertGreaterThanOrEqual(rowFrame.minX, 15, "Comparison rows need space inside the group boundary")
                XCTAssertLessThanOrEqual(rowFrame.maxX, panel.bounds.maxX - 15)
            }
            let header = try control(NSView.self, "general.presets.header", in: document)
            let columnLabels = descendants(in: header, of: NSTextField.self)
            let columns = try ["On Battery", "Charging"].map { key in
                try XCTUnwrap(columnLabels.first { $0.stringValue == L10n.tr(key) }, key)
            }
            let frames = presets.map { $0.convert($0.bounds, to: document) }
            for (index, button) in presets.enumerated() {
                let caption = try XCTUnwrap(descendants(in: button, of: NSTextField.self).first { $0.stringValue == button.title })
                let captionCell = try XCTUnwrap(caption.cell)
                let requiredSize = captionCell.cellSize(forBounds: NSRect(x: 0, y: 0, width: caption.bounds.width, height: 1000))
                XCTAssertLessThanOrEqual(requiredSize.height, caption.bounds.height + 1, "Translated preset titles must fit without clipping")
                XCTAssertGreaterThan(button.frame.width, document.bounds.width * 0.8)
                XCTAssertGreaterThanOrEqual(button.frame.height, 35)
                XCTAssertLessThanOrEqual(button.frame.height, 44)
                XCTAssertEqual(frames[index].minX, frames[0].minX, accuracy: 0.5)
                XCTAssertEqual(frames[index].maxX, frames[0].maxX, accuracy: 0.5)
                XCTAssertTrue(document.bounds.insetBy(dx: -1, dy: -1).contains(frames[index]))
                for otherFrame in frames.dropFirst(index + 1) {
                    XCTAssertLessThanOrEqual(frames[index].maxY, otherFrame.minY + 0.5, "Each preset occupies its own table row")
                }
                let samples = descendants(in: button, of: BatterySettingsPreview.self)
                XCTAssertEqual(samples.count, 2)
                XCTAssertEqual(samples.compactMap { $0.snapshot?.percentage }, [20, 80])
                XCTAssertEqual(samples.compactMap { $0.snapshot?.isCharging }, [false, true])
                XCTAssertEqual(samples.compactMap { $0.snapshot?.isConnectedToPower }, [false, true])
                let sampleFrames = samples.map { $0.convert($0.bounds, to: button) }
                for (sampleIndex, sample) in samples.enumerated() {
                    XCTAssertFalse(sample.usesCurrentAppearance)
                    XCTAssertEqual(sample.appearanceOverride, button.preset.appearance)
                    XCTAssertGreaterThan(sample.frame.width, 30)
                    XCTAssertGreaterThan(sample.frame.height, 0)
                    XCTAssertTrue(button.bounds.insetBy(dx: -1, dy: -1).contains(sampleFrames[sampleIndex]))
                    let content = try XCTUnwrap(sample.subviews.first as? NSStackView)
                    if button.preset == .reversed || button.preset == .reversedNumberLeft {
                        let icon = try XCTUnwrap(descendants(in: sample, of: NSImageView.self).first)
                        let number = try XCTUnwrap(descendants(in: sample, of: NSTextField.self).first)
                        let iconFrame = icon.convert(icon.bounds, to: sample)
                        let numberFrame = number.convert(number.bounds, to: sample)
                        if button.preset == .reversedNumberLeft {
                            XCTAssertLessThanOrEqual(numberFrame.maxX, iconFrame.minX, "Both new preset samples must show the number on the left")
                        } else {
                            XCTAssertLessThanOrEqual(iconFrame.maxX, numberFrame.minX, "The existing reversed preset keeps its number on the right")
                        }
                    }
                    XCTAssertLessThanOrEqual(content.frame.width, sample.bounds.width + 1)
                    XCTAssertLessThanOrEqual(content.frame.height, sample.bounds.height + 1)
                    if sampleIndex < columns.count {
                        let label = columns[sampleIndex]
                        XCTAssertEqual(sample.convert(sample.bounds, to: document).midX,
                                       label.convert(label.bounds, to: document).midX, accuracy: 1)
                    }
                    XCTAssertEqual(descendants(in: sample, of: NSImageView.self).count, button.preset.appearance.percentageOnly ? 0 : 1)
                }
                if sampleFrames.count == 2 {
                    XCTAssertFalse(sampleFrames[0].intersects(sampleFrames[1]), "Both preset examples must remain readable")
                    XCTAssertLessThan(sampleFrames[0].midX, sampleFrames[1].midX)
                    if index > 0 {
                        let first = descendants(in: presets[0], of: BatterySettingsPreview.self)
                        for (reference, sample) in zip(first, samples) {
                            XCTAssertEqual(sample.convert(sample.bounds, to: document).midX,
                                           reference.convert(reference.bounds, to: document).midX, accuracy: 1,
                                           "Sample columns must be consistently aligned")
                        }
                    }
                }
            }

            AppPreferences.applyAppearance(BatteryAppearancePreset.classic.appearance)
            controller.selectPane(.general)
            controller.updateBatterySnapshot(BatterySnapshot(percentage: 9, isCharging: true, isConnectedToPower: true, minutesRemaining: nil))
            for button in presets {
                let samples = descendants(in: button, of: BatterySettingsPreview.self)
                XCTAssertEqual(samples.compactMap { $0.snapshot?.percentage }, [20, 80])
                XCTAssertEqual(samples.compactMap { $0.snapshot?.isCharging }, [false, true])
                XCTAssertTrue(samples.allSatisfy { $0.appearanceOverride == button.preset.appearance })
            }
        }
    }

    func testCompactCardsRemainVisuallySeparatedInEveryPane() throws {
        _ = NSApplication.shared
        let controller = makeGeometryController()
        defer { controller.close() }
        for pane in BetterBatterySettingsPane.allCases {
            controller.selectPane(pane)
            let root = try XCTUnwrap(controller.window?.contentView)
            root.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
            let document = try XCTUnwrap(scroll.documentView)
            document.layoutSubtreeIfNeeded()
            XCTAssertTrue(document.isFlipped, "This test measures top-to-bottom gaps in document coordinates")
            let stack = try XCTUnwrap(document.subviews.first as? NSStackView)
            let cards = stack.arrangedSubviews.filter { !$0.isHidden && $0 is SettingsCardView }
            XCTAssertGreaterThanOrEqual(cards.count, 2, "\(pane) must exercise adjacent card spacing")
            let frames = cards.map { $0.convert($0.bounds, to: document) }
            for (upper, lower) in zip(frames, frames.dropFirst()) {
                XCTAssertEqual(lower.minY - upper.maxY, 16, accuracy: 0.5, "\(pane): check actual card spacing")
                XCTAssertFalse(upper.intersects(lower))
            }
        }
    }

    func testCompactLiveHeaderAndAllPresetsFitTheInitialViewportWithoutOverlap() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(BatteryAppearancePreset.standard.appearance)
            let controller = makeGeometryController()
            defer { controller.close() }
            controller.selectPane(.general)
            let root = try XCTUnwrap(controller.window?.contentView)
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(root.bounds.width, 560, accuracy: 0.5)
            XCTAssertEqual(root.bounds.height, 520, accuracy: 0.5)
            XCTAssertTrue(root.isFlipped)
            let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
            let document = try XCTUnwrap(scroll.documentView)
            document.layoutSubtreeIfNeeded()
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 0.5, "The initial sheet opens at the top")
            let live = try XCTUnwrap(descendants(in: root, of: BatterySettingsPreview.self).first {
                $0.usesCurrentAppearance && $0.scale == 2
            })
            let header = try XCTUnwrap(root.subviews.first { live.isDescendant(of: $0) })
            let headerFrame = header.convert(header.bounds, to: root)
            XCTAssertGreaterThanOrEqual(headerFrame.height, live.bounds.height)
            XCTAssertLessThanOrEqual(headerFrame.height, 125,
                "The compact live header must leave enough room for the complete comparison sheet")
            XCTAssertTrue(root.bounds.contains(headerFrame))

            let presets = descendants(in: document, of: SettingsPresetButton.self)
            XCTAssertEqual(presets.count, BatteryAppearancePreset.allCases.count)
            XCTAssertTrue(presets.contains { $0.preset == .reversedNumberLeft })
            XCTAssertTrue(presets.contains { $0.preset == .reversed })
            XCTAssertTrue(presets.contains { $0.preset == .highVisibility })
            let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: root)
            for button in presets {
                let frame = button.convert(button.bounds, to: root)
                XCTAssertTrue(viewport.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                    "\(button.title) must be fully visible without scrolling at 560×520")
                XCTAssertGreaterThanOrEqual(frame.minY, headerFrame.maxY + 8 - 0.01)
                XCTAssertFalse(frame.intersects(headerFrame))
            }
            let columnHeader = try control(NSView.self, "general.presets.header", in: document)
            XCTAssertFalse(headerFrame.intersects(columnHeader.convert(columnHeader.bounds, to: root)))

            // Check the labels and icon views themselves, not only their card
            // containers: a compressed row must not overlap its siblings.
            let visibleHeaderLeaves: [NSView] = descendants(in: header, of: NSTextField.self).map { $0 as NSView }
                + descendants(in: header, of: NSImageView.self).map { $0 as NSView }
            let leafFrames = visibleHeaderLeaves.filter { !$0.isHiddenOrHasHiddenAncestor }.map {
                // AppKit text fields have optical alignment insets; compare the
                // content they align, not the transparent two-point text gutter.
                let localFrame = $0.alignmentRect(forFrame: $0.frame)
                return $0.superview!.convert(localFrame, to: header)
            }
            for (index, frame) in leafFrames.enumerated() {
                XCTAssertGreaterThan(frame.width, 0)
                XCTAssertGreaterThan(frame.height, 0)
                XCTAssertTrue(header.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "Header \(header.bounds), leaf \(frame)")
                for other in leafFrames.dropFirst(index + 1) {
                    XCTAssertFalse(frame.insetBy(dx: 0.25, dy: 0.25).intersects(other.insetBy(dx: 0.25, dy: 0.25)),
                        "Live preview, status, examples, and their labels must not overlap")
                }
            }
        }
    }

    func testGeneralGroupOrderRetainsAccessibleIndividualControls() throws {
        _ = NSApplication.shared
        let controller = makeGeometryController()
        defer { controller.close() }
        controller.selectPane(.general)
        let root = try XCTUnwrap(controller.window?.contentView)
        root.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
        let document = try XCTUnwrap(scroll.documentView)
        let rows = descendants(in: document, of: SettingsPresetButton.self)
        XCTAssertEqual(rows.count, BatteryAppearancePreset.allCases.count)
        try chooseRoute(1, in: root)
        root.layoutSubtreeIfNeeded()
        document.layoutSubtreeIfNeeded()
        let headings = try ["Layout", "Appearance", "Battery Icon"].map { key in
            try XCTUnwrap(descendants(in: document, of: NSTextField.self).first { $0.stringValue == L10n.tr(key) }, key)
        }
        let frames = headings.map { $0.convert($0.bounds, to: document) }
        for (earlier, later) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThan(earlier.maxY, later.minY)
        }
        let layoutCard = try control(SettingsCardView.self, "general.layoutGroup", in: root)
        let digitsCard = try control(SettingsCardView.self, "general.digitsGroup", in: root)
        let batteryCard = try control(SettingsCardView.self, "general.iconGroup", in: root)
        let layout = try control(NSSegmentedControl.self, "general.layout", in: layoutCard)
        XCTAssertEqual(layout.segmentCount, 3)
        let symbol = try control(NSButton.self, "general.showPercent", in: layoutCard)
        let reverse = try control(NSButton.self, "general.reverse", in: batteryCard)
        let text = try popup(containing: "Compact", in: digitsCard)
        let design = try popup(containing: "Classic", in: batteryCard)
        let bolt = try popup(containing: "Full Battery + Bolt", in: batteryCard)
        let color = try popup(containing: "Battery Status", in: batteryCard)
        XCTAssertEqual(Set(text.itemTitles), Set(PercentageTextStyle.allCases.map(\.title)))
        XCTAssertEqual(Set(design.itemTitles), Set(BatteryDesign.allCases.map(\.title)))
        XCTAssertEqual(Set(bolt.itemTitles), Set(ChargingIconStyle.allCases.map(\.title)))
        XCTAssertEqual(Set(color.itemTitles), Set(BatteryColorStyle.allCases.map(\.title)))

        let choices: [NSControl] = [layout, symbol, reverse, text, design, bolt, color]
        for choice in choices {
            XCTAssertFalse(choice.isHiddenOrHasHiddenAncestor)
            XCTAssertNotNil(choice.target)
            XCTAssertNotNil(choice.action)
            XCTAssertTrue(document.bounds.insetBy(dx: -0.5, dy: -0.5).contains(choice.convert(choice.bounds, to: document)))
        }
        for row in rows {
            XCTAssertEqual(row.accessibilityRole(), .radioButton)
            XCTAssertTrue(row.accessibilityLabel()?.contains(row.title) == true)
            XCTAssertTrue(row.acceptsFirstResponder)
        }
        try chooseRoute(0, in: root)
        XCTAssertFalse(layoutCard.isDescendant(of: root))
    }

    func testGeneralSetupAndAppFollowBothAppearanceChoices() throws {
        _ = NSApplication.shared
        let controller = makeGeometryController()
        defer { controller.close() }
        let root = try XCTUnwrap(controller.window?.contentView)
        root.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
        let document = try XCTUnwrap(scroll.documentView)
        for (index, identifier) in ["general.comparisonPanel", "general.manual"].enumerated() {
            if index != 0 { try chooseRoute(index, in: root) }
            document.layoutSubtreeIfNeeded()
            let appearance = try control(NSView.self, identifier, in: document)
            let setup = try control(SettingsCardView.self, "general.setupGroup", in: document)
            let app = try control(SettingsCardView.self, "general.appGroup", in: document)
            let frames = [appearance, setup, app].map { view in
                XCTAssertFalse(view.isHiddenOrHasHiddenAncestor)
                XCTAssertTrue(view.enclosingScrollView === scroll)
                return view.convert(view.bounds, to: document)
            }
            for (above, below) in zip(frames, frames.dropFirst()) {
                XCTAssertEqual(below.minY - above.maxY, SettingsVisuals.Space.section, accuracy: 0.5)
                XCTAssertTrue(document.bounds.insetBy(dx: -1, dy: -1).contains(below))
            }
            let setupTitles = descendants(in: setup, of: NSButton.self).map(\.title)
            XCTAssertTrue(setupTitles.contains(L10n.tr("Set Up Better Battery…")))
            XCTAssertTrue(setupTitles.contains(L10n.tr("Hide Apple’s Battery…")))
            XCTAssertTrue(descendants(in: app, of: NSButton.self).contains { $0.title == L10n.tr("Open at Login") })
        }
    }

    private func chooseRoute(_ index: Int, in root: NSView) throws {
        let route = try control(ConfigurationRoutePicker.self, "general.configurationRoute", in: root)
        route.select(index, notify: true)
        XCTAssertEqual(route.selectedIndex, index)
        root.layoutSubtreeIfNeeded()
    }

    func testConfigurationRoutesPreserveAppearance() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            var custom = BatteryAppearancePreset.standard.appearance
            custom.reversed = true
            custom.hidesPercentSymbol = true
            AppPreferences.applyAppearance(custom)
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            root.layoutSubtreeIfNeeded()
            let route = try control(ConfigurationRoutePicker.self, "general.configurationRoute", in: root)
            let routeButtons = descendants(in: route, of: NSButton.self)
            XCTAssertEqual(routeButtons.map(\.title), [L10n.tr("Presets"), L10n.tr("Customize")])
            for button in routeButtons {
                XCTAssertGreaterThanOrEqual(button.bounds.width, button.intrinsicContentSize.width - 1,
                                            "Route labels should not be clipped in longer languages")
                XCTAssertGreaterThanOrEqual(button.bounds.height, 30, "Native text tabs retain useful click targets")
            }
            let saved = appearancePreferenceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
            XCTAssertEqual(route.selectedIndex, 0)
            XCTAssertFalse(descendants(in: root, of: NSView.self).contains { $0.identifier?.rawValue == "general.manual" })
            let table = try control(NSView.self, "general.comparisonTable", in: root)
            XCTAssertEqual(descendants(in: table, of: SettingsPresetButton.self).count, BatteryAppearancePreset.allCases.count)
            try chooseRoute(1, in: root)
            XCTAssertFalse(table.isDescendant(of: root))
            XCTAssertTrue(descendants(in: root, of: SettingsPresetButton.self).isEmpty)
            let manual = try control(NSView.self, "general.manual", in: root)
            for field in descendants(in: manual, of: NSControl.self) where !field.isHiddenOrHasHiddenAncestor {
                let frame = field.convert(field.bounds, to: root)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, root.bounds.width)
            }
            try chooseRoute(0, in: root)
            XCTAssertFalse(manual.isDescendant(of: root))
            XCTAssertTrue(table.isDescendant(of: root))
            XCTAssertEqual(descendants(in: root, of: SettingsPresetButton.self).count, BatteryAppearancePreset.allCases.count)
            XCTAssertEqual(BatteryPreviewAppearance.current, custom)
            XCTAssertEqual(appearancePreferenceKeys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, saved)
        }
    }

    func testManualGroupsHaveDistinctSurfacesAndReadableControls() throws {
        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }
        if let requested = ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: requested == "dark" ? .darkAqua : .aqua)
        }
        let controller = makeGeometryController()
        defer { controller.close() }
        let root = try XCTUnwrap(controller.window?.contentView)
        try chooseRoute(1, in: root)
        let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
        let document = try XCTUnwrap(scroll.documentView)
        document.layoutSubtreeIfNeeded()
        let groups = try ["general.layoutGroup", "general.digitsGroup", "general.iconGroup"].map {
            try control(SettingsCardView.self, $0, in: document)
        }
        let groupFrames = groups.map { $0.convert($0.bounds, to: document) }
        for (earlier, later) in zip(groupFrames, groupFrames.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later.minY - earlier.maxY, 16 - 0.01,
                "Separate topics need clear space between their surfaces, not only between headings")
        }
        for group in groups {
            XCTAssertTrue(document.bounds.insetBy(dx: -1, dy: -1).contains(group.convert(group.bounds, to: document)))
            for field in descendants(in: group, of: NSControl.self) where !field.isHiddenOrHasHiddenAncestor {
                let frame = field.convert(field.bounds, to: group)
                XCTAssertTrue(group.bounds.insetBy(dx: -1, dy: -1).contains(frame),
                              "Manual controls stay within their topic: \(field.identifier?.rawValue ?? String(describing: type(of: field)))")
                if let label = field as? NSTextField, let cell = label.cell {
                    let required = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.bounds.width, height: 1000))
                    XCTAssertLessThanOrEqual(required.height, label.bounds.height + 1, label.stringValue)
                }
            }
        }
        try render(root, named: "settings-general-manual")
        try render(document, named: "settings-general-manual-controls")
        try control(NSButton.self, "general.showProof", in: root).performClick(nil)
        root.layoutSubtreeIfNeeded()
        try render(root, named: "settings-general-manual-proof")
        let proof = try XCTUnwrap(descendants(in: root, of: LegibilityProofView.self).first)
        XCTAssertLessThanOrEqual(proof.convert(proof.bounds, to: root).maxY, scroll.frame.minY + 1)
    }

    private func render(_ view: NSView, named name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("\(name)-\(L10n.currentLanguageCode).png"))
    }

    private func makeGeometryController(historySource: @escaping () -> BatteryUsageJournal = { BatteryUsageJournal() },
                                        makeDiagnostics: @escaping @MainActor () -> PowerActivityCard = { PowerActivityCard() }) -> SettingsWindowController {
        let cache = BatteryHealthCache()
        cache.snapshot = BatteryHealthSnapshot(condition: "Good", maximumCapacity: 92, cycleCount: 444)
        cache.lastRefresh = Date()
        return SettingsWindowController(batteryHealthCache: cache, notificationManager: nil,
            batterySnapshot: BatterySnapshot(percentage: 73, isCharging: false, isConnectedToPower: false, minutesRemaining: 240),
            applicationInfo: ["CFBundleShortVersionString": "1.7.3"],
            historySource: historySource, makeDiagnostics: makeDiagnostics)
    }

    private func control<T: NSView>(_ type: T.Type, _ id: String, in root: NSView,
                                    file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(descendants(in: root, of: type).first { $0.identifier?.rawValue == id },
                      id, file: file, line: line)
    }

    private func popup(containing title: String, in root: NSView,
                       file: StaticString = #filePath, line: UInt = #line) throws -> NSPopUpButton {
        try XCTUnwrap(descendants(in: root, of: NSPopUpButton.self).first { $0.itemTitles.contains(L10n.tr(title)) },
                      title, file: file, line: line)
    }

    private func choosePopup(_ title: String, in root: NSView) throws {
        let picker = try popup(containing: title, in: root)
        picker.selectItem(withTitle: L10n.tr(title))
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        XCTAssertEqual(picker.titleOfSelectedItem, L10n.tr(title))
    }

    private func assertControlsMatch(_ appearance: BatteryPreviewAppearance, in root: NSView) throws {
        let outline = try control(NSButton.self, "general.translucentOutline", in: root)
        XCTAssertEqual(outline.state, appearance.translucentOutline == true ? .on : .off)
        let layout = try control(NSSegmentedControl.self, "general.layout", in: root)
        XCTAssertEqual(layout.selectedSegment, appearance.percentageOnly ? 2 : appearance.position == .rightOfBattery ? 0 : 1)
        XCTAssertEqual(try control(NSButton.self, "general.reverse", in: root).state, appearance.reversed ? .on : .off)
        XCTAssertEqual(try control(NSButton.self, "general.showPercent", in: root).state, appearance.hidesPercentSymbol ? .off : .on)
        XCTAssertEqual(try popup(containing: "Classic", in: root).titleOfSelectedItem, appearance.design.title)
        XCTAssertEqual(try popup(containing: "Compact", in: root).titleOfSelectedItem, appearance.textStyle.title)
        XCTAssertEqual(try popup(containing: "Full Battery + Bolt", in: root).titleOfSelectedItem, appearance.chargingStyle.title)
        XCTAssertEqual(try popup(containing: "Battery Status", in: root).titleOfSelectedItem, appearance.colorStyle.title)
    }

    private let appearancePreferenceKeys = [
        "TranslucentOutline",
        "AdaptiveConfiguration.v1", "IndicatorFormat", "PercentageTypeface",
        "ShowPercentageOnly", "PercentagePosition", "BatteryDesign", "ReverseBattery",
        "ChargingIconStyle", "PercentageTextStyle", "HidePercentSymbol", "BatteryColorStyle",
        "PercentageDigitWeight", "SteadyPercentageWidth", "BatteryContrastMode", "NumberPowerSymbol", "PercentageVisibility"
    ]

    func testTranslucentOutlineControlFollowsDesignAndContrast() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(.init())
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            try chooseRoute(1, in: root)
            let outline = try control(NSButton.self, "general.translucentOutline", in: root)
            XCTAssertTrue(outline.isHidden)
            try choosePopup("Classic", in: root)
            XCTAssertFalse(outline.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(outline.state, .off)
            outline.performClick(nil)
            XCTAssertEqual(BatteryPreviewAppearance.current.translucentOutline, true)
            let contrast = try control(NSPopUpButton.self, "general.contrast", in: root)
            contrast.selectItem(withTitle: BatteryContrastMode.on.title)
            XCTAssertTrue(contrast.sendAction(contrast.action, to: contrast.target))
            XCTAssertFalse(outline.isEnabled)
            contrast.selectItem(withTitle: BatteryContrastMode.off.title)
            XCTAssertTrue(contrast.sendAction(contrast.action, to: contrast.target))
            XCTAssertTrue(outline.isEnabled)
            XCTAssertEqual(outline.state, .on)
            root.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
            try render(try XCTUnwrap(scroll.documentView), named: "translucent-outline")
            outline.performClick(nil)
            XCTAssertEqual(BatteryPreviewAppearance.current, BatteryPreviewAppearance(design: .classic))
        }
    }

    func testManualDesignAndDigitMenusUpdateTheLiveLook() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(.init())
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            try chooseRoute(1, in: root)
            let menu = try control(NSPopUpButton.self, "general.design", in: root)
            XCTAssertEqual(menu.numberOfItems, 6)
            for (index, design) in BatteryDesign.allCases.enumerated() {
                XCTAssertNotNil(menu.item(at: index)?.image)
                menu.selectItem(at: index)
                XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
                XCTAssertEqual(BatteryPreviewAppearance.current.design, design)
            }
            try choosePopup("Minimal", in: root)
            let digits = try control(NSPopUpButton.self, "general.digitStyle", in: root)
            for (index, style) in DigitStyle.allCases.enumerated() {
                digits.selectItem(at: index)
                XCTAssertTrue(digits.sendAction(digits.action, to: digits.target))
                XCTAssertEqual(BatteryPreviewAppearance.current.digitStyle, style)
                XCTAssertEqual(BatteryPreviewAppearance.current.design, .minimal)
            }
            root.layoutSubtreeIfNeeded()
            try render(root, named: "settings-minimal")
        }
    }

    func testLegibilityAidsSurvivePresetChangesAndActualSizeFits() throws {
        _ = NSApplication.shared
        try withSavedAppearancePreferences {
            AppPreferences.applyAppearance(.init())
            let controller = makeGeometryController()
            defer { controller.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            try chooseRoute(1, in: root)
            try choosePopup("Semibold", in: root)
            try choosePopup("Follow macOS", in: root)
            let steady = try control(NSButton.self, "general.steadyWidth", in: root)
            steady.performClick(nil)
            XCTAssertEqual(AppPreferences.percentageTextStyle, .readable)
            XCTAssertEqual(AppPreferences.percentageDigitWeight, .semibold)
            XCTAssertTrue(AppPreferences.steadyWidth)
            XCTAssertEqual(AppPreferences.contrastMode, .followSystem)
            try chooseRoute(0, in: root)
            let row = try XCTUnwrap(descendants(in: root, of: SettingsPresetButton.self).first { $0.preset == .reversedNumberLeft })
            row.performClick(nil)
            var expected = row.preset.appearance
            expected.digitWeight = .semibold
            expected.steadyWidth = true
            expected.contrastMode = .followSystem
            XCTAssertEqual(BatteryPreviewAppearance.current, expected)
            XCTAssertEqual(row.state, .on)
            let proofButton = try control(NSButton.self, "general.showProof", in: root)
            proofButton.performClick(nil)
            root.layoutSubtreeIfNeeded()
            let proof = try XCTUnwrap(descendants(in: root, of: LegibilityProofView.self).first)
            let scroll = try XCTUnwrap(descendants(in: root, of: NSScrollView.self).first)
            let frame = proof.convert(proof.bounds, to: root)
            XCTAssertTrue(root.bounds.insetBy(dx: -1, dy: -1).contains(frame))
            XCTAssertGreaterThan(frame.height, 30)
            XCTAssertLessThanOrEqual(frame.maxY, scroll.frame.minY + 1)
            for label in descendants(in: proof, of: NSTextField.self) where !label.isHiddenOrHasHiddenAncestor {
                XCTAssertTrue(proof.bounds.insetBy(dx: -2, dy: -2).contains(label.convert(label.bounds, to: proof)), label.stringValue)
            }
            if let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                root.cacheDisplay(in: root.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent("actual-size-\(L10n.currentLanguageCode).png"))
            }
            try control(NSButton.self, "general.showExamples", in: root).performClick(nil)
            XCTAssertFalse(proof.isDescendant(of: root))
            XCTAssertEqual(proofButton.state, .off)
        }
    }

    private func withSavedAppearancePreferences(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = appearancePreferenceKeys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(appearancePreferenceKeys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        try body()
    }

    private func currentConfiguration(in root: NSView) throws -> NSTextField {
        try XCTUnwrap(descendants(in: root, of: NSTextField.self).first {
            $0.identifier?.rawValue == "currentConfiguration"
        })
    }

    private func descendants<T: NSView>(in view: NSView, of type: T.Type) -> [T] {
        let current = (view as? T).map { [$0] } ?? []
        return current + view.subviews.flatMap { descendants(in: $0, of: type) }
    }
}
