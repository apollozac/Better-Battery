import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryHealthPaneTests: XCTestCase {
    private let supportAction = NSSelectorFromString("openBatteryCycleSupport")

    func testCapacityDialDistinguishesMissingZeroAndValidCapacity() throws {
        _ = NSApplication.shared
        let dial = CapacityDial()
        let label = try XCTUnwrap(descendants(in: dial, of: NSTextField.self).first)
        let readings: [Int?] = [nil, 0, 87, 100, nil]
        for reading in readings {
            dial.update(reading)
            XCTAssertEqual(dial.capacity, reading)
            let expected = reading.map { L10n.percentage($0) } ?? "—"
            XCTAssertEqual(label.stringValue, expected)
            XCTAssertEqual(dial.accessibilityValue() as? String, reading == nil ? L10n.tr("Unavailable") : expected)
        }
        XCTAssertTrue(dial.isAccessibilityElement())
        XCTAssertEqual(dial.accessibilityRole(), .levelIndicator)
        XCTAssertEqual(dial.accessibilityLabel(), L10n.tr("Maximum Capacity"))
        XCTAssertFalse(label.isAccessibilityElement(), "The dial should expose one accessible value, not duplicate its text")
    }

    func testCapacityDialRejectsOutOfRangeReadingsWithoutShowingZero() throws {
        _ = NSApplication.shared
        let dial = CapacityDial()
        let label = try XCTUnwrap(descendants(in: dial, of: NSTextField.self).first)
        for invalid in [-1, 101, Int.min, Int.max] {
            dial.update(87)
            dial.update(invalid)
            XCTAssertNil(dial.capacity)
            XCTAssertEqual(label.stringValue, "—")
            XCTAssertEqual(dial.accessibilityValue() as? String, L10n.tr("Unavailable"))
        }
        dial.update(100)
        XCTAssertEqual(dial.capacity, 100, "A valid reading must recover after an unavailable one")
    }

    func testKnownModelShowsCycleLimitAndUnknownModelOmitsIt() throws {
        _ = NSApplication.shared
        let limits: [Int?] = [nil, 1_000]
        for limit in limits {
            let target = NSObject()
            let pane = BatteryHealthPane(cycleLimit: limit, target: target, supportAction: supportAction)
            pane.update(snapshot: nil, lastChecked: nil, journal: BatteryHealthJournal(), loading: false)
            let limitLabels = descendants(in: pane.view, of: NSTextField.self).filter { $0.identifier?.rawValue == "health.cycleLimit" }
            XCTAssertEqual(limitLabels.count, limit == nil ? 0 : 1)
            if let limit { XCTAssertEqual(limitLabels.first?.stringValue, limit.formatted(.number.locale(L10n.formattingLocale))) }
            XCTAssertEqual(try rowValue("Cycle Count", in: pane.view).stringValue, "—")
            XCTAssertTrue(try identifiedView("health.journal", in: pane.view).isHidden)
            let support = try XCTUnwrap(descendants(in: pane.view, of: NSButton.self).first {
                $0.title == L10n.tr("Learn about battery cycle counts…")
            })
            XCTAssertTrue(support.target === target)
            XCTAssertEqual(support.action, supportAction)
        }
    }

    func testLoadingUnavailableAndSuccessfulReadingsHaveAccurateLocalizedStatus() throws {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: 1_000, target: NSObject(), supportAction: supportAction)
        let checked = try XCTUnwrap(identifiedView("health.lastChecked", in: pane.view) as? NSTextField)
        pane.update(snapshot: nil, lastChecked: nil, journal: BatteryHealthJournal(), loading: true)
        XCTAssertNil(pane.dial.capacity)
        XCTAssertEqual(checked.stringValue, L10n.tr("Not checked yet"))
        XCTAssertEqual(try rowValue("Cycle Count", in: pane.view).stringValue, "—")
#if !APP_STORE
        XCTAssertTrue(labels(in: pane.view).contains(L10n.tr("Loading…")))
#endif

        let snapshot = BatteryHealthSnapshot(condition: "Good", maximumCapacity: 87, cycleCount: 1_234)
        for loading in [false, true] {
            pane.update(snapshot: snapshot, lastChecked: baselineDate, journal: BatteryHealthJournal(), loading: loading)
            XCTAssertEqual(pane.dial.capacity, 87)
            XCTAssertEqual(try rowValue("Cycle Count", in: pane.view).stringValue, 1_234.formatted(.number.locale(L10n.formattingLocale)))
            XCTAssertEqual(checked.stringValue,
                           L10n.tr("Last checked: %@", baselineDate.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.formattingLocale))))
#if !APP_STORE
            XCTAssertTrue(labels(in: pane.view).contains(L10n.tr("Good")), "Refreshing must not discard the last known condition")
#endif
        }

        pane.update(snapshot: nil, lastChecked: nil, journal: BatteryHealthJournal(), loading: false)
        XCTAssertNil(pane.dial.capacity)
        XCTAssertEqual(checked.stringValue, L10n.tr("Not checked yet"))
        XCTAssertEqual(try rowValue("Cycle Count", in: pane.view).stringValue, "—")
#if !APP_STORE
        XCTAssertTrue(labels(in: pane.view).contains(L10n.tr("Unavailable")))
#endif
    }

    func testJournalAppearsOnlyAfterTwoDistinctDaysWithValidMetrics() throws {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: nil, target: NSObject(), supportAction: supportAction)
        let card = try identifiedView("health.journal", in: pane.view)
        var journal = BatteryHealthJournal(calendar: utcCalendar)
        pane.update(snapshot: nil, lastChecked: nil, journal: journal, loading: false)
        XCTAssertTrue(card.isHidden)

        for snapshot in [
            BatteryHealthSnapshot(condition: "Good", maximumCapacity: nil, cycleCount: nil),
            BatteryHealthSnapshot(condition: nil, maximumCapacity: 101, cycleCount: -1)
        ] {
            XCTAssertFalse(journal.record(snapshot, at: baselineDate, calendar: utcCalendar))
            pane.update(snapshot: snapshot, lastChecked: baselineDate, journal: journal, loading: false)
            XCTAssertTrue(card.isHidden, "Condition-only and invalid readings cannot create a health trend")
        }

        let first = BatteryHealthSnapshot(condition: "Good", maximumCapacity: 95, cycleCount: 200)
        let latest = BatteryHealthSnapshot(condition: "Good", maximumCapacity: 92, cycleCount: 240)
        XCTAssertTrue(journal.record(first, at: baselineDate, calendar: utcCalendar))
        pane.update(snapshot: first, lastChecked: baselineDate, journal: journal, loading: false)
        XCTAssertTrue(card.isHidden)
        XCTAssertFalse(journal.record(latest, at: baselineDate.addingTimeInterval(3_600), calendar: utcCalendar))
        pane.update(snapshot: latest, lastChecked: baselineDate.addingTimeInterval(3_600), journal: journal, loading: false)
        XCTAssertTrue(card.isHidden, "Two reads on the same day are still one journal observation")

        let nextDay = baselineDate.addingTimeInterval(86_400)
        XCTAssertTrue(journal.record(latest, at: nextDay, calendar: utcCalendar))
        pane.update(snapshot: latest, lastChecked: nextDay, journal: journal, loading: false)
        XCTAssertFalse(card.isHidden)
    }

    func testJournalUsesSignedPercentagePointAndCycleDeltas() throws {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: 1_000, target: NSObject(), supportAction: supportAction)
        let journal = twoDayJournal(firstCapacity: 95, lastCapacity: 92, firstCycles: 200, lastCycles: 240)
        pane.update(snapshot: BatteryHealthSnapshot(condition: "Good", maximumCapacity: 92, cycleCount: 240),
                    lastChecked: baselineDate.addingTimeInterval(86_400), journal: journal, loading: false)
        let card = try identifiedView("health.journal", in: pane.view)
        XCTAssertFalse(card.isHidden)
        XCTAssertEqual(try rowValue("Capacity change (percentage points)", in: card).stringValue, signed(-3))
        XCTAssertEqual(try rowValue("Additional cycles", in: card).stringValue, signed(40))
        XCTAssertTrue(labels(in: card).contains(L10n.tr("Since %@", baselineDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L10n.formattingLocale)))))

        pane.update(snapshot: nil, lastChecked: nil,
                    journal: twoDayJournal(firstCapacity: 95, lastCapacity: 95, firstCycles: 200, lastCycles: 200), loading: false)
        XCTAssertFalse(card.isHidden)
        XCTAssertEqual(try rowValue("Capacity change (percentage points)", in: card).stringValue, signed(0))
        XCTAssertEqual(try rowValue("Additional cycles", in: card).stringValue, signed(0))
    }

    func testMonthlyCycleRowUsesLocalBaselineAndHidesWhenStale() throws {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: 1_000, target: NSObject(), supportAction: supportAction)
        let section = try identifiedView("health.monthlyCycles", in: pane.view)
        let journal = twoDayJournal(firstCapacity: 95, lastCapacity: 92, firstCycles: 200, lastCycles: 203)
        let last = baselineDate.addingTimeInterval(86_400)
        pane.update(snapshot: nil, lastChecked: last, journal: journal, loading: false, now: last, calendar: utcCalendar)
        XCTAssertFalse(section.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(try rowValue("Cycles this month", in: section).stringValue,
                       3.formatted(.number.locale(L10n.formattingLocale)))
        let date = baselineDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
            timeZone: utcCalendar.timeZone).locale(L10n.formattingLocale))
        XCTAssertTrue(labels(in: section).contains(L10n.tr("Observed since %@", date)))
        pane.update(snapshot: nil, lastChecked: last, journal: journal, loading: false,
                    now: last.addingTimeInterval(32 * 86_400), calendar: utcCalendar)
        XCTAssertTrue(section.isHidden)
        XCTAssertFalse(try identifiedView("health.journal", in: pane.view).isHidden)
        XCTAssertEqual(try rowValue("Additional cycles", in: pane.view).stringValue, signed(3))
    }

    func testJournalHidesUnavailableComparisonsRatherThanInventingZeroes() throws {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: nil, target: NSObject(), supportAction: supportAction)
        let card = try identifiedView("health.journal", in: pane.view)
        let cases: [(Int?, Int?, Int?, Int?, Bool, Bool)] = [
            (nil, nil, 200, 240, true, false),
            (95, 92, nil, nil, false, true),
            (95, nil, nil, 240, true, true)
        ]
        for (firstCapacity, lastCapacity, firstCycles, lastCycles, capacityHidden, cyclesHidden) in cases {
            pane.update(snapshot: nil, lastChecked: nil,
                        journal: twoDayJournal(firstCapacity: firstCapacity, lastCapacity: lastCapacity,
                                               firstCycles: firstCycles, lastCycles: lastCycles), loading: false)
            let capacity = try rowValue("Capacity change (percentage points)", in: card)
            let cycles = try rowValue("Additional cycles", in: card)
            XCTAssertEqual(try XCTUnwrap(capacity.superview).isHidden, capacityHidden)
            XCTAssertEqual(try XCTUnwrap(cycles.superview).isHidden, cyclesHidden)
            XCTAssertEqual(card.isHidden, capacityHidden && cyclesHidden)
        }
    }

    func testCounterResetHidesJournalUntilThereAreTwoNewDailyReadings() throws {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: 1_000, target: NSObject(), supportAction: supportAction)
        let card = try identifiedView("health.journal", in: pane.view)
        var journal = twoDayJournal(firstCapacity: 95, lastCapacity: 94, firstCycles: 200, lastCycles: 205)
        let replacement = BatteryHealthSnapshot(condition: "Good", maximumCapacity: 100, cycleCount: 1)
        journal.record(replacement, at: baselineDate.addingTimeInterval(2 * 86_400), calendar: utcCalendar)
        pane.update(snapshot: replacement, lastChecked: baselineDate.addingTimeInterval(2 * 86_400), journal: journal, loading: false)
        XCTAssertTrue(card.isHidden, "A reset must not look like negative cycle usage or a large capacity improvement")

        let next = BatteryHealthSnapshot(condition: "Good", maximumCapacity: 100, cycleCount: 2)
        journal.record(next, at: baselineDate.addingTimeInterval(3 * 86_400), calendar: utcCalendar)
        pane.update(snapshot: next, lastChecked: baselineDate.addingTimeInterval(3 * 86_400), journal: journal, loading: false)
        XCTAssertFalse(card.isHidden)
        XCTAssertEqual(try rowValue("Capacity change (percentage points)", in: card).stringValue, signed(0))
        XCTAssertEqual(try rowValue("Additional cycles", in: card).stringValue, signed(1))
    }

    func testHealthPaneLabelsFollowActiveLocalization() {
        _ = NSApplication.shared
        let pane = BatteryHealthPane(cycleLimit: 1_000, target: NSObject(), supportAction: supportAction)
        pane.update(snapshot: BatteryHealthSnapshot(condition: "Good", maximumCapacity: 92, cycleCount: 240),
                    lastChecked: baselineDate,
                    journal: twoDayJournal(firstCapacity: 95, lastCapacity: 92, firstCycles: 200, lastCycles: 240), loading: false)
        let values = labels(in: pane.view)
        var keys = ["Cycle Count", "Design cycle limit for this model", "Health Journal",
                    "Capacity change (percentage points)", "Additional cycles"]
#if !APP_STORE
        keys += ["Maximum Capacity", "Compared with when new", "Condition", "Good"]
#endif
        for key in keys {
            XCTAssertTrue(values.contains(L10n.tr(key)), "Missing localized label \(key) in \(L10n.currentLanguageCode)")
        }
        XCTAssertEqual(pane.dial.accessibilityLabel(), L10n.tr("Maximum Capacity"))
    }

    func testRenderHealthPaneWithTwoDailyReadingsWhenRequested() throws {
        guard let output = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] else { return }
        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }
        if ProcessInfo.processInfo.environment["BETTER_BATTERY_PREVIEW_APPEARANCE"] == "light" {
            NSApp.appearance = NSAppearance(named: .aqua)
        }
        let pane = BatteryHealthPane(cycleLimit: 1_000, target: NSObject(), supportAction: supportAction)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsWindowController.contentSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = pane.view
        pane.update(snapshot: BatteryHealthSnapshot(condition: "Good", maximumCapacity: 92, cycleCount: 444),
                    lastChecked: baselineDate.addingTimeInterval(86_400),
                    journal: twoDayJournal(firstCapacity: 95, lastCapacity: 92, firstCycles: 442, lastCycles: 444),
                    loading: false, now: baselineDate.addingTimeInterval(86_400), calendar: utcCalendar)
        pane.view.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(pane.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        document.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(document.bounds.width, 500)
        XCTAssertGreaterThan(document.bounds.height, 200)
        XCTAssertFalse(try identifiedView("health.journal", in: document).isHidden)
        let bitmap = try XCTUnwrap(document.bitmapImageRepForCachingDisplay(in: document.bounds))
        document.cacheDisplay(in: document.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("settings-batteryHealth-two-readings-\(L10n.currentLanguageCode).png"))
    }

    private let baselineDate = Date(timeIntervalSince1970: 1_704_110_400) // 2024-01-01 at noon UTC.

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func twoDayJournal(firstCapacity: Int?, lastCapacity: Int?, firstCycles: Int?, lastCycles: Int?) -> BatteryHealthJournal {
        var journal = BatteryHealthJournal(calendar: utcCalendar)
        journal.record(BatteryHealthSnapshot(condition: "Good", maximumCapacity: firstCapacity, cycleCount: firstCycles),
                       at: baselineDate, calendar: utcCalendar)
        journal.record(BatteryHealthSnapshot(condition: "Good", maximumCapacity: lastCapacity, cycleCount: lastCycles),
                       at: baselineDate.addingTimeInterval(86_400), calendar: utcCalendar)
        return journal
    }

    private func signed(_ value: Int) -> String {
        value.formatted(.number.sign(strategy: .always(includingZero: false)).locale(L10n.formattingLocale))
    }

    private func labels(in root: NSView) -> [String] {
        descendants(in: root, of: NSTextField.self).map(\.stringValue)
    }

    private func identifiedView(_ identifier: String, in root: NSView) throws -> NSView {
        try XCTUnwrap(descendants(in: root, of: NSView.self).first { $0.identifier?.rawValue == identifier })
    }

    private func rowValue(_ title: String, in root: NSView) throws -> NSTextField {
        let row = try XCTUnwrap(descendants(in: root, of: NSStackView.self).first {
            ($0.arrangedSubviews.first as? NSTextField)?.stringValue == L10n.tr(title)
                && $0.arrangedSubviews.last is NSTextField
        })
        return try XCTUnwrap(row.arrangedSubviews.last as? NSTextField)
    }

    private func descendants<T: NSView>(in view: NSView, of type: T.Type) -> [T] {
        let current = (view as? T).map { [$0] } ?? []
        // Hidden stack entries can be detached from subviews but still belong
        // to the arranged view model and must remain testable.
        let children = (view as? NSStackView)?.arrangedSubviews ?? view.subviews
        return current + children.flatMap { descendants(in: $0, of: type) }
    }
}
