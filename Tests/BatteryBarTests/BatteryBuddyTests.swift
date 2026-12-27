#if !APP_STORE
import AppKit
import XCTest
@testable import BatteryBar

@MainActor
final class BatteryBuddyTests: XCTestCase {
    private func reading(_ level: Int, plugged: Bool = false, charging: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: level, isCharging: charging, isConnectedToPower: plugged,
                        minutesRemaining: plugged ? nil : 193, minutesToFull: charging ? 35 : nil)
    }

    private func sample(_ level: Int = 72, plugged: Bool = false, charging: Bool = false) -> BuddyInsights {
        .init(snapshot: reading(level, plugged: plugged, charging: charging), journal: .init(), date: Date(), lowPower: false)
    }

    func testNoFabricatedPatternOrSessionAndDistinctMoods() async {
        XCTAssertNil(sample().session)
        XCTAssertNil(sample().today.detail)
        XCTAssertEqual(sample(9).mood, .sleepy)
        XCTAssertEqual(sample(40, plugged: true).mood, .quiet)
        XCTAssertEqual(sample(40, plugged: true, charging: true).mood, .charging)
        XCTAssertEqual(sample(100, plugged: true).mood, .full)
        XCTAssertNotEqual(sample(9).now, sample().now)
        XCTAssertNotEqual(sample(40, plugged: true).now, sample(40, plugged: true, charging: true).now)
        XCTAssertNotEqual(sample(100, plugged: true).now, sample(40, plugged: true).now)
    }

    func testMessagesPrioritizeLowBatteryAndOnlyHighlightRealEstimates() async {
        XCTAssertEqual(sample(1).now, L10n.tr("Save your work and plug in now."))
        XCTAssertNil(sample(1).estimate)
        XCTAssertNil(sample(7).estimate)
        XCTAssertEqual(sample().estimate, BatterySnapshot.formattedDuration(minutes: 193))
        XCTAssertNil(sample(75, plugged: true).estimate)
        XCTAssertEqual(sample(75, plugged: true, charging: true).estimate, BatterySnapshot.formattedDuration(minutes: 35))
        let ending = BatterySnapshot(percentage: 99, isCharging: false, isConnectedToPower: true,
                                     isFinishingCharge: true, minutesRemaining: nil)
        let finishing = BuddyInsights(snapshot: ending, journal: .init(), date: Date(), lowPower: false)
        XCTAssertNil(finishing.estimate)
        XCTAssertEqual(finishing.now, L10n.tr("Almost there. Your Mac is finishing the charge."))
    }

    func testReactionsRespectTheBatteryStateAndReturnToRest() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample())
        defer { buddy.dismiss() }
        let pet = try XCTUnwrap(buddy.panel.contentView?.subviews.compactMap { $0 as? BuddyPet }.first)
        let eyes = try XCTUnwrap(pet.subviews.compactMap { $0 as? OrbitEyes }.first)
        buddy.select(.tips)
        XCTAssertEqual(eyes.mood, .inspired)
        buddy.update(sample(8))
        XCTAssertEqual(eyes.mood, .sleepy)
        buddy.update(sample())
        XCTAssertEqual(eyes.mood, .inspired)
        buddy.toggleFold()
        XCTAssertEqual(eyes.mood, .happy)
        for (event, count) in [(BuddyPet.Reaction.listen, 1), (.answer, 3)] {
            eyes.play(event)
            let group = try XCTUnwrap(eyes.layer?.animation(forKey: "orbit.gaze") as? CAAnimationGroup)
            XCTAssertEqual(group.animations?.count, count)
            XCTAssertEqual(group.repeatCount, 0)
            XCTAssertLessThan(group.duration, 1)
            XCTAssertTrue(group.isRemovedOnCompletion)
        }
        buddy.update(history())
        XCTAssertNil(eyes.layer?.animation(forKey: "orbit.gaze"))
    }

    func testDockArtworkOnlyChangesWithDisplayedState() async throws {
        _ = NSApplication.shared
        let tile = OrbitDockTile()
        let host = NSWindow(contentRect: tile.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = tile
        XCTAssertEqual(tile.accessibilityLabel(), "Battery Buddy")
        XCTAssertTrue(tile.update(BuddyDockState(sample(68))))
        XCTAssertFalse(tile.update(BuddyDockState(sample(68))))
        XCTAssertTrue(tile.update(BuddyDockState(sample(68, plugged: true))))
        XCTAssertTrue(tile.update(BuddyDockState(sample(68, plugged: true, charging: true))))
        XCTAssertFalse(tile.update(BuddyDockState(sample(68, plugged: true, charging: true))))
        for (name, reading) in [("charging", sample(68, plugged: true, charging: true)),
                                ("away", sample(68, plugged: true, charging: true)),
                                ("away-full", sample(100, plugged: true)), ("away-paused", sample(68, plugged: true)),
                                ("full", sample(100, plugged: true)), ("low", sample(8)), ("battery", sample(67))] {
            let away = name.hasPrefix("away")
            let state = BuddyDockState(reading, away: away)
            XCTAssertEqual(tile.update(state), name != "charging")
            XCTAssertFalse(tile.update(state))
            XCTAssertEqual(state.showTitle, away ? L10n.tr("Return to Dock") : L10n.tr("Show Battery Buddy"))
            XCTAssertEqual(state.settingsTitle, L10n.tr("Settings…"))
            XCTAssertEqual(tile.isAway, away)
            let bitmap = try XCTUnwrap(tile.bitmapImageRepForCachingDisplay(in: tile.bounds))
            tile.cacheDisplay(in: tile.bounds, to: bitmap)
            XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
            XCTAssertEqual(bitmap.colorAt(x: bitmap.pixelsWide/2, y: bitmap.pixelsHigh/2)?.alphaComponent, 1)
            // Sample inside the rounded square but outside the charge ring.
            let base = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide/5, y: bitmap.pixelsHigh/5)?
                .usingColorSpace(.sRGB))
            XCTAssertEqual(base.alphaComponent, 1)
            XCTAssertLessThan(base.brightnessComponent, 0.35, name)
            if away {
                // Sample the light outside the central white reflection.
                let color = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 56 / 100,
                                                          y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
                let components = [color.redComponent, color.greenComponent, color.blueComponent]
                let expected = name == "away" ? 0 : (name == "away-full" ? 1 : 2)
                XCTAssertEqual(components.firstIndex(of: components.max()!), expected, name)
            }
            if let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent("buddy-dock-" + name + ".png"))
            }
        }
    }

    func testDockPipePreservesMenuClicksAndLocalizationsAndClosesWithPeer() async throws {
        let states = Pipe(), actions = Pipe()
        let host = BuddyDockChannel<BuddyDockAction>(input: actions.fileHandleForReading,
                                                    output: states.fileHandleForWriting)
        let helper = BuddyDockChannel<BuddyDockState>(input: states.fileHandleForReading,
                                                     output: actions.fileHandleForWriting)
        let received = expectation(description: "Ordered settings, location and toggle")
        let stopped = expectation(description: "Parent closed")
        let expected = [BuddyDockAction.settings, .click(.init(x: -400, y: 42.5)), .toggle(.zero)]
        var seen = [BuddyDockAction]()
        host.start(receive: {
            seen.append($0)
            if seen.count == expected.count { received.fulfill() }
        }, closed: { XCTFail("Host channel closed early") })
        let state = BuddyDockState(sample(88, plugged: true), away: true)
        helper.start(receive: { value in
            XCTAssertEqual(value, state)
            expected.forEach { helper.send($0) }
        }, closed: { stopped.fulfill() })
        host.send(state)
        await fulfillment(of: [received], timeout: 2)
        XCTAssertEqual(seen, expected)
        host.close()
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testDockHelperQuitDuringUpdateDoesNotTerminateHost() throws {
        let states = Pipe(), actions = Pipe()
        let host = BuddyDockChannel<BuddyDockAction>(input: actions.fileHandleForReading,
                                                    output: states.fileHandleForWriting)
        var closed = 0
        host.start(receive: { _ in XCTFail() }, closed: { closed += 1 })
        try states.fileHandleForReading.close()
        host.send(BuddyDockState(sample()))
        host.send(BuddyDockState(sample(22)))
        XCTAssertEqual(closed, 1)
    }

    func testDockFlightStartsAtClickedEdgeAndFitsAnOffsetDisplay() async throws {
        let display = CGRect(x: -1600, y: 100, width: 1600, height: 900)
        let pet = CGRect(x: -180, y: 207, width: 96, height: 96)
        for (point, area, expected) in [
            (CGPoint(x: -250, y: 125), CGRect(x: -1600, y: 160, width: 1600, height: 810), CGPoint(x: -250, y: 130)),
            (CGPoint(x: -1590, y: 540), CGRect(x: -1540, y: 100, width: 1540, height: 870), CGPoint(x: -1570, y: 540)),
            (CGPoint(x: -20, y: 495), CGRect(x: -1600, y: 100, width: 1540, height: 870), CGPoint(x: -30, y: 495)),
            (CGPoint(x: -645, y: 116), display, CGPoint(x: -645, y: 116))
        ] {
            let anchor = try XCTUnwrap(OrbitDockAnchor(click: point, screen: display, workArea: area))
            let route = try XCTUnwrap(OrbitRoute(anchor: anchor, pet: pet))
            XCTAssertEqual(route.center(0).x, expected.x, accuracy: 0.001)
            XCTAssertEqual(route.center(0).y, expected.y, accuracy: 0.001)
            XCTAssertEqual(route.center(1).x, pet.midX, accuracy: 0.001)
            XCTAssertEqual(route.center(1).y, pet.midY, accuracy: 0.001)
            XCTAssertEqual(route.scale(0) * pet.width, anchor.side * Spacewalk.dockSide / 128, accuracy: 0.001)
            XCTAssertEqual(route.scale(1), 1, accuracy: 0.001)
            XCTAssertGreaterThan(route.center(0.5).y, (expected.y + pet.midY)/2)
            for i in 0...100 { XCTAssertTrue(route.bounds.contains(route.center(CGFloat(i)/100))) }
            XCTAssertNil(OrbitRoute(anchor: anchor, pet: pet.offsetBy(dx: 1600, dy: 0)))
            XCTAssertNil(OrbitDockAnchor(click: .init(x: -800, y: 550), screen: display, workArea: area))
        }
    }

    func testReturnToDockHidesPanelAndPreservesTopic() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample(67))
        var closed = false
        buddy.onDismiss = { closed = true }
        buddy.select(.tips)
        buddy.setDockHome(true)
        XCTAssertTrue(buddy.isParked)
        XCTAssertFalse(buddy.panel.isVisible)
        XCTAssertFalse(closed)
        XCTAssertEqual(buddy.topic, .tips)
        buddy.setDockHome(false)
        XCTAssertTrue(closed)
    }

    func testReversalsStartOnTheSameArcEvenWithoutASizeChange() async throws {
        let anchor = try XCTUnwrap(OrbitDockAnchor(click: .init(x: 440, y: 70),
            screen: .init(x: 0, y: 0, width: 1400, height: 900),
            workArea: .init(x: 0, y: 150, width: 1400, height: 700)))
        let route = try XCTUnwrap(OrbitRoute(anchor: anchor, pet: .init(x: 1160, y: 188, width: 96, height: 96)))
        XCTAssertEqual(route.home.width, route.destination.width)
        let out = OrbitLeg(home: false, previous: nil, now: 0, travel: route.duration)
        for fraction in [0.0, 0.01, 0.35, 0.9, 1.0] {
            let now = out.duration * fraction
            let back = OrbitLeg(home: true, previous: out, now: now, travel: route.duration)
            XCTAssertEqual(route.center(out.progress(at: now)), route.center(back.progress(at: now)))
            XCTAssertEqual(route.scale(out.progress(at: now)), route.scale(back.progress(at: now)))
            XCTAssertEqual(back.progress(at: now + 1), 0, accuracy: 0.001)
            let again = OrbitLeg(home: false, previous: back, now: now, travel: route.duration)
            XCTAssertEqual(again.from, out.progress(at: now))
            XCTAssertEqual(again.progress(at: now + 1), 1, accuracy: 0.001)
        }
    }

    // Run only on demand in a graphical session, never pop up test windows
    // during a user's build or the per-language suites.
    func testDockFlightRoundTripAndInterruption() async throws {
        guard ProcessInfo.processInfo.environment["BETTER_BATTERY_TEST_FLIGHT"] == "1" else {
            throw XCTSkip("Requires an interactive desktop")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let buddy = BatteryBuddyController(insights: sample())
        defer { buddy.stopMotion(); buddy.panel.orderOut(nil) }
        var away = false
        buddy.onAwayChanged = { away = $0 }
        buddy.setDockHome(true)
        let bubble = try XCTUnwrap(buddy.panel.contentView?.subviews.first)
        let controls = bubble.subviews.compactMap { $0 as? NSButton }.filter { $0.imagePosition == .imageOnly }
        XCTAssertEqual(controls.filter { !$0.isHidden }.count, 1)
        XCTAssertEqual(controls.first { !$0.isHidden }?.accessibilityLabel(), L10n.tr("Return to Dock"))
        let frame = screen.frame, visible = screen.visibleFrame
        let click: CGPoint
        if visible.minX - frame.minX > 12 { click = CGPoint(x: frame.minX + 10, y: frame.midY) }
        else if frame.maxX - visible.maxX > 12 { click = CGPoint(x: frame.maxX - 10, y: frame.midY) }
        else { click = CGPoint(x: frame.maxX - 245, y: frame.minY + 18) }
        buddy.dockAnchor = try XCTUnwrap(OrbitDockAnchor(click: click, screen: screen.frame, workArea: screen.visibleFrame))
        buddy.show()
        XCTAssertTrue(away)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { XCTAssertFalse(buddy.panel.isVisible) }
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertTrue(buddy.panel.isVisible)
        let pet = try XCTUnwrap(buddy.panel.contentView?.subviews.compactMap { $0 as? BuddyPet }.first)
        if pet.allowsMotion {
            pet.react(.welcome)
            let hand = try XCTUnwrap(pet.subviews.compactMap(\.layer).first { $0.animation(forKey: "buddy.wave") != nil })
            let wave = try XCTUnwrap(hand.animation(forKey: "buddy.wave") as? CAKeyframeAnimation)
            let poses = try XCTUnwrap(wave.values as? [NSValue])
            let pivot = CGPoint(x: hand.bounds.width * (0.5 - hand.anchorPoint.x),
                                y: hand.bounds.height * (0.5 - hand.anchorPoint.y))
            for pose in poses {
                let fixed = pivot.applying(CATransform3DGetAffineTransform(pose.caTransform3DValue))
                XCTAssertEqual(fixed.x, pivot.x, accuracy: 0.001)
                XCTAssertEqual(fixed.y, pivot.y, accuracy: 0.001)
            }
            for animation in [wave, pet.layer?.animation(forKey: "buddy.drift")] {
                let gesture = try XCTUnwrap(animation)
                XCTAssertLessThan(gesture.duration, 2)
                XCTAssertEqual(gesture.repeatCount, 0)
                XCTAssertTrue(gesture.isRemovedOnCompletion)
            }
            buddy.stopMotion()
            XCTAssertNil(pet.layer?.animation(forKey: "buddy.drift"))
            XCTAssertFalse(pet.subviews.contains { $0.layer?.animation(forKey: "buddy.wave") != nil })
        }
        try preview(buddy, "buddy-dock-open")
        buddy.select(.tips)
        buddy.panel.onSwipe?(.orbit, .right)
        XCTAssertTrue(buddy.isParked)
        XCTAssertFalse(buddy.panel.isVisible)
        try await Task.sleep(for: .milliseconds(110))
        buddy.show()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(away)
        XCTAssertEqual(buddy.topic, .tips)
        XCTAssertTrue(buddy.panel.isVisible)
        buddy.panel.cancelOperation(nil)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertFalse(away)
        XCTAssertTrue(buddy.isParked)
        XCTAssertFalse(buddy.panel.isVisible)
        buddy.show()
        buddy.park()
        buddy.show()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(away)
        XCTAssertTrue(buddy.panel.isVisible)
        buddy.park()
        buddy.show()
        buddy.update(history())
        XCTAssertTrue(buddy.panel.isVisible)
        buddy.park()
        XCTAssertFalse(away)
        XCTAssertFalse(buddy.panel.isVisible)
    }

    func testOrbitGazeIsFiniteAndLowPowerStopsMotion() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample())
        defer { buddy.dismiss() }
        let pet = try XCTUnwrap(buddy.panel.contentView?.subviews.compactMap { $0 as? BuddyPet }.first)
        let eyes = try XCTUnwrap(pet.subviews.compactMap { $0 as? OrbitEyes }.first)
        eyes.play(.welcome)
        let group = try XCTUnwrap(eyes.layer?.animation(forKey: "orbit.gaze") as? CAAnimationGroup)
        XCTAssertEqual(group.animations?.count, 3)
        XCTAssertLessThan(group.duration, 2)
        XCTAssertTrue(group.isRemovedOnCompletion)
        XCTAssertEqual(group.repeatCount, 0)
        let keys = group.animations?.compactMap { ($0 as? CAKeyframeAnimation)?.keyPath }
        XCTAssertEqual(keys, ["transform.scale.y", "transform.translation.y", "transform.translation.x"])
        let heights = try XCTUnwrap((group.animations?[0] as? CAKeyframeAnimation)?.values as? [CGFloat])
        let shifts = try XCTUnwrap((group.animations?[1] as? CAKeyframeAnimation)?.values as? [CGFloat])
        let pivot = eyes.bounds.height * (0.5 - (try XCTUnwrap(eyes.layer)).anchorPoint.y)
        for (height, shift) in zip(heights, shifts) {
            XCTAssertEqual(pivot * height + shift, pivot, accuracy: 0.001)
        }
        buddy.update(history())
        XCTAssertFalse(pet.allowsMotion)
        XCTAssertNil(eyes.layer?.animation(forKey: "orbit.gaze"))
        eyes.play(.right)
        buddy.stopMotion()
        XCTAssertNil(eyes.layer?.animation(forKey: "orbit.gaze"))
    }

    func testSwipeLatchesOneAxisAndIgnoresMomentum() async {
        var swipe = BuddySwipe()
        XCTAssertNil(swipe.step(over: .orbit, dx: -8, dy: 1, inverted: true, phase: .began, momentum: [], time: 0))
        let opening = swipe.step(over: .bubble, dx: -17, dy: 0, inverted: true, phase: .changed, momentum: [], time: 0.02)
        XCTAssertEqual(opening?.0, .orbit)
        XCTAssertEqual(opening?.1, .left)
        XCTAssertNil(swipe.step(over: .bubble, dx: -74, dy: 0, inverted: true, phase: .changed, momentum: [], time: 0.08))
        XCTAssertNil(swipe.step(over: .bubble, dx: 0, dy: 0, inverted: true, phase: .ended, momentum: [], time: 0.12))
        XCTAssertNil(swipe.step(over: .bubble, dx: -80, dy: 0, inverted: true, phase: [], momentum: .changed, time: 0.23))
        XCTAssertEqual(swipe.step(over: .bubble, dx: -4, dy: 24, inverted: true, phase: .began, momentum: [], time: 1)?.1, .down)
        XCTAssertNil(swipe.step(over: .bubble, dx: -64, dy: 0, inverted: true, phase: .changed, momentum: [], time: 1.1))
        XCTAssertNil(swipe.step(over: .bubble, dx: -20, dy: 1, inverted: false, phase: .began, momentum: [], time: 2))
        XCTAssertNil(swipe.step(over: .bubble, dx: -20, dy: 1, inverted: false, phase: .cancelled, momentum: [], time: 2.1))
        XCTAssertNil(swipe.step(over: .bubble, dx: -12, dy: 0, inverted: false, phase: [], momentum: [], time: 3))
        let back = swipe.step(over: .bubble, dx: -14, dy: 0, inverted: false, phase: [], momentum: [], time: 3.1)
        XCTAssertEqual(back?.1, .right)
        XCTAssertNil(swipe.step(over: .bubble, dx: -88, dy: 0, inverted: false, phase: [], momentum: [], time: 3.2))
        XCTAssertEqual(swipe.step(over: .bubble, dx: 44, dy: 1, inverted: false, phase: [], momentum: [], time: 4)?.1, .left)
        XCTAssertNil(swipe.step(over: .bubble, dx: 28, dy: 27, inverted: true, phase: .began, momentum: [], time: 5))
        XCTAssertEqual(swipe.step(over: .bubble, dx: 0, dy: -28, inverted: true, phase: .began, momentum: [], time: 6)?.1, .up)
        XCTAssertEqual(swipe.step(over: .bubble, dx: 0, dy: 28, inverted: false, phase: .began, momentum: [], time: 7)?.1, .up)
        XCTAssertNil(swipe.step(over: .bubble, dx: 0, dy: 60, inverted: false, phase: [], momentum: .began, time: 7.1))
    }

    func testSwipeNavigationDoesNotTriggerDiagnosticsOrLoseTheCurrentTab() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample(), readPower: {
            XCTFail("Swiping must not start a check")
            return .init(sampledAt: Date(), watts: nil, sleepBlockers: [])
        }, readApps: { XCTFail("App activity must stay on demand"); return nil })
        defer { buddy.dismiss() }
        let swipe = try XCTUnwrap(buddy.panel.onSwipe)
        swipe(.orbit, .right)
        XCTAssertTrue(buddy.folded)
        swipe(.orbit, .left)
        XCTAssertFalse(buddy.folded)
        swipe(.bubble, .right)
        XCTAssertEqual(buddy.topic, .now)
        swipe(.bubble, .left)
        XCTAssertEqual(buddy.topic, .today)
        swipe(.bubble, .left)
        XCTAssertEqual(buddy.topic, .usage)
        swipe(.bubble, .up)
        XCTAssertEqual(buddy.topic, .usage)
        await Task.yield()
        swipe(.bubble, .left)
        swipe(.bubble, .left)
        XCTAssertEqual(buddy.topic, .tips)
        swipe(.orbit, .up)
        XCTAssertEqual(buddy.tip, 0)
        swipe(.bubble, .up)
        XCTAssertEqual(buddy.tip, 1)
        swipe(.bubble, .down)
        XCTAssertEqual(buddy.tip, 0)
        swipe(.bubble, .down)
        XCTAssertEqual(buddy.tip, buddy.tips.count - 1)
        buddy.activate()
        XCTAssertEqual(buddy.tip, 0)
        swipe(.bubble, .up)
        buddy.update(sample(8))
        XCTAssertEqual(buddy.tip, 0)
        XCTAssertEqual(buddy.tips.first?.kind, .urgent)
        swipe(.bubble, .right)
        swipe(.orbit, .right)
        swipe(.orbit, .left)
        XCTAssertEqual(buddy.topic, .usage)
        XCTAssertFalse(buddy.folded)
        let orbit = try XCTUnwrap(buddy.panel.contentView?.subviews.compactMap { $0 as? BuddyPet }.first)
        XCTAssertTrue(orbit.hitTest(NSPoint(x: orbit.frame.midX, y: orbit.frame.midY)) === orbit)
        XCTAssertFalse(orbit.allowsMotion, "An offscreen buddy must not animate")
    }

    private func history(longer: Bool = false) -> BuddyInsights {
        let start = Calendar.current.startOfDay(for: Date()) + 43200
        var journal = BatteryUsageJournal()
        for offset in [-3, -1, 0] {
            let day = Calendar.current.date(byAdding: .day, value: offset, to: start)!
            journal.observe(reading(85, plugged: true), now: day - 30)
            journal.observe(reading(85), now: day)
            journal.screenDidSleep(at: day + 5)
            journal.observe(reading(84), now: day + 300)
            journal.observe(reading(83), now: day + 600)
            journal.screenDidWake(at: day + 601)
            journal.observe(reading(offset == 0 ? 80 : 82), now: day + 1800)
            if longer { journal.observe(reading(offset == 0 ? 75 : 79), now: day + 3600) }
        }
        return BuddyInsights(snapshot: reading(longer ? 75 : 80), journal: journal,
                             date: start + (longer ? 3600 : 1800), lowPower: true)
    }

    func testAwakePatternsRequirePreviousDaysAndExcludeToday() async {
        let insights = history()
        let formatted = L10n.tr("Today: %@ per hour · Recent: %@ per hour",
                                L10n.percentage(10), L10n.percentage(6))
        XCTAssertEqual(insights.today.comparison?.caption, formatted)
        XCTAssertEqual(insights.today.comparison?.current, 10)
        XCTAssertEqual(insights.today.comparison?.recent, 6)
        XCTAssertNotNil(insights.session)
        XCTAssertNotEqual(insights.today.summary, L10n.tr("We’re using battery faster than usual today."))
        XCTAssertEqual(history(longer: true).today.summary, L10n.tr("We’re using battery faster than usual today."))
        let tomorrow = BuddyInsights(snapshot: nil, journal: insights.journal,
                                    date: insights.date + 86400, lowPower: true)
        XCTAssertNil(tomorrow.today.detail)
        XCTAssertNil(tomorrow.session)
    }

    func testBubbleTracksLampWhileStayingOnTips() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample())
        defer { buddy.dismiss() }
        buddy.select(.tips)
        let bubble = try XCTUnwrap(buddy.panel.contentView?.subviews.first)
        let highlight = try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSBox }.first { $0.boxType == .custom })
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let mode = try XCTUnwrap(NSAppearance(named: appearance))
            buddy.panel.appearance = mode
            mode.performAsCurrentDrawingAppearance {
                var colors = [NSColor]()
                for reading in [sample(), sample(70, plugged: true, charging: true),
                                sample(70, plugged: true), sample(10), sample(100, plugged: true)] {
                    buddy.update(reading)
                    guard let color = highlight.fillColor.usingColorSpace(.sRGB),
                          let expected = OrbitDrawing.accent(for: reading.mood).usingColorSpace(.sRGB)
                    else { return XCTFail("Unable to resolve lamp colors") }
                    XCTAssertEqual(color.redComponent, expected.redComponent, accuracy: 0.01)
                    XCTAssertEqual(color.greenComponent, expected.greenComponent, accuracy: 0.01)
                    XCTAssertEqual(color.blueComponent, expected.blueComponent, accuracy: 0.01)
                    colors.append(color)
                }
                XCTAssertEqual(Set(colors).count, 4)
                XCTAssertEqual(colors.first, colors.last)
            }
        }
    }

    func testBuddyMenuReflectsVisibilityDockAndMood() async throws {
        _ = NSApplication.shared
        let target = BuddyMenuTarget()
        let menu = BatteryStatusController.makeMenu(summaryItem: NSMenuItem(), target: target)
        let action = #selector(BuddyMenuTarget.toggleBatteryBuddy)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.action == action })
        let item = menu.items[index]
        XCTAssertEqual(menu.items.firstIndex { $0.action == NSSelectorFromString("openSettings") }, index + 1)
        XCTAssertEqual(item.title, L10n.tr("Show Battery Buddy"))
        XCTAssertTrue(item.target === target)
        XCTAssertTrue(item.isEnabled)
        XCTAssertTrue(item.keyEquivalent.isEmpty)
        XCTAssertNil(item.submenu)
        XCTAssertNotNil(item.image)
        XCTAssertEqual(item.preferredImageVisibility, .visible)

        var portraits = Set<Data>()
        for (visible, inDock, mood, title) in [
            (false, false, BuddyMood.happy, "Show Battery Buddy"),
            (true, false, .sleepy, "Hide Battery Buddy"),
            (true, true, .charging, "Return to Dock"),
            (false, true, .quiet, "Show Battery Buddy"),
            (false, true, .full, "Show Battery Buddy")
        ] {
            BatteryStatusController.updateBuddyMenuItem(item, visible: visible, inDock: inDock, mood: mood)
            XCTAssertEqual(item.title, L10n.tr(title))
            XCTAssertEqual(menu.items.filter { $0.action == action }.count, 1)
            XCTAssertNil(menu.item(withTitle: L10n.tr("Show Battery Buddy in Dock")))
            let portrait = try XCTUnwrap(item.image)
            XCTAssertEqual(portrait.size, NSSize(width: 18, height: 18))
            XCTAssertFalse(portrait.isTemplate)
            XCTAssertTrue(portrait === OrbitDrawing.menuPortrait(for: mood))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(portrait.tiffRepresentation)))
            XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0.05)
            XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)).alphaComponent, 1)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            portraits.insert(data)
            if let path = ProcessInfo.processInfo.environment["BETTER_BATTERY_RENDER_PREVIEWS"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent("buddy-menu-" + mood.rawValue + ".png"))
            }
        }
        XCTAssertEqual(portraits.count, 5, "Each battery state should render a different portrait")
        XCTAssertEqual(target.toggles, 0, "Refreshing the menu must not launch the companion")
        menu.performActionForItem(at: index)
        XCTAssertEqual(target.toggles, 1)
    }

    private final class BuddyMenuTarget: NSObject {
        var toggles = 0
        @objc func toggleBatteryBuddy() { toggles += 1 }
    }

    func testBuddyLocalPanelAndExpressions() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample())
        defer { buddy.dismiss() }
        let original = buddy.panel.frame
        try preview(buddy, "buddy")
        buddy.toggleFold()
        XCTAssertEqual(buddy.panel.frame.size, NSSize(width: BuddyPet.side, height: BuddyPet.side))
        XCTAssertEqual(original.maxX, buddy.panel.frame.maxX, accuracy: 1)
        buddy.toggleFold()
        XCTAssertEqual(original.size, buddy.panel.frame.size)
        buddy.update(history(longer: true))
        buddy.select(.today)
        try preview(buddy, "buddy-today")
        let bubble = try XCTUnwrap(buddy.panel.contentView?.subviews.first)
        let action = try XCTUnwrap(bubble.subviews.first { $0.identifier?.rawValue == "buddy.action" })
        XCTAssertTrue(action.isHidden)
        buddy.select(.tips)
        XCTAssertFalse(action.isHidden)
        for _ in buddy.tips.indices {
            try preview(buddy, "buddy-tips")
            buddy.activate()
        }
        buddy.select(.now)
        buddy.update(sample(7))
        try preview(buddy, "buddy-low")
        buddy.update(sample(1))
        try preview(buddy, "buddy-critical")
        buddy.update(sample(75, plugged: true, charging: true))
        try preview(buddy, "buddy-charging")
        buddy.update(sample(75, plugged: true))
        try preview(buddy, "buddy-idle")
        buddy.update(sample(100, plugged: true))
        try preview(buddy, "buddy-full")
    }

    func testOrbitUpdatesWhileFoldedAndShieldsTheFaceFromText() async throws {
        _ = NSApplication.shared
        let buddy = BatteryBuddyController(insights: sample(25))
        defer { buddy.dismiss() }
        buddy.toggleFold()
        let root = try XCTUnwrap(buddy.panel.contentView)
        let orbit = try XCTUnwrap(root.subviews.compactMap { $0 as? BuddyPet }.first)
        XCTAssertEqual(orbit.percentage, 25)
        XCTAssertEqual(orbit.accessibilityLabel(), "B.B.")
        func render() throws -> NSBitmapImageRep {
            let bitmap = try XCTUnwrap(orbit.bitmapImageRepForCachingDisplay(in: orbit.bounds))
            orbit.cacheDisplay(in: orbit.bounds, to: bitmap)
            return bitmap
        }
        let quarter = try render()
        buddy.update(sample(75))
        let threeQuarters = try render()
        XCTAssertEqual(orbit.percentage, 75)
        XCTAssertEqual(orbit.accessibilityValue() as? String, sample(75).status)
        XCTAssertNotEqual(quarter.representation(using: .png, properties: [:]),
                          threeQuarters.representation(using: .png, properties: [:]))
        XCTAssertNotNil(Spacewalk.suit)
        let scale = CGFloat(threeQuarters.pixelsWide) / Spacewalk.grid
        let radius = Int(250 * scale)
        let centerX = Int(Spacewalk.visor.x * scale), centerY = Int(Spacewalk.visor.y * scale)
        for y in stride(from: -radius, to: radius, by: 4) {
            for x in stride(from: -radius, to: radius, by: 4) where hypot(Double(x), Double(y)) < Double(radius) * 0.91 {
                let color = try XCTUnwrap(threeQuarters.colorAt(x: centerX + x, y: centerY + y))
                XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.005)
            }
        }
        try preview(buddy, "buddy-folded")
        buddy.update(sample(75, plugged: true))
        try preview(buddy, "buddy-paused")
        buddy.update(.init(snapshot: nil, journal: .init(), date: Date(), lowPower: false))
        XCTAssertNil(orbit.percentage)
        XCTAssertEqual(orbit.accessibilityValue() as? String, L10n.tr("No reading"))
    }

    func testChecksOnlyOnDemandAndResultsAreDiscarded() async throws {
        _ = NSApplication.shared
        var power = 0, apps = 0, closed = 0
        let buddy = BatteryBuddyController(insights: sample(61, plugged: true, charging: true), readPower: {
            power += 1
            return .init(sampledAt: Date(), watts: 8, sleepBlockers: [.init(name: "Music", preventsSystemSleep: true)])
        }, readApps: {
            apps += 1
            return .init(sampledAt: Date(), apps: [.init(name: "Example Browser", watts: 2.1), .init(name: "Music", watts: 0.3)])
        })
        buddy.onDismiss = { closed += 1 }
        buddy.select(.usage)
        buddy.update(sample(62, plugged: true, charging: true))
        try preview(buddy, "buddy-ask")
        XCTAssertEqual(power + apps, 0)
        buddy.activate()
        for _ in 0..<100 where buddy.result == nil { await Task.yield() }
        XCTAssertEqual(apps, 1)
        XCTAssertEqual(power, 1)
        XCTAssertTrue(buddy.result?.summary.contains("Example Browser") == true)
        XCTAssertTrue(buddy.result?.detail.contains(L10n.tr("App estimates exclude the display and graphics.")) == true)
        try preview(buddy, "buddy-result")
        buddy.toggleFold()
        XCTAssertNil(buddy.result)
        buddy.toggleFold()
        buddy.activate()
        buddy.select(.tips)
        buddy.select(.usage)
        buddy.activate()
        buddy.clearCheck()
        buddy.activate()
        buddy.dismiss()
        for _ in 0..<4 { await Task.yield() }
        XCTAssertNil(buddy.result)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(power + apps, 2)
    }

    func testRecheckGivesOnlyAnAnonymousHintToTips() async throws {
        _ = NSApplication.shared
        var checks = 0
        let buddy = BatteryBuddyController(insights: sample(), readPower: {
            checks += 1
            return .init(sampledAt: Date(), watts: checks == 1 ? 14 : 8, sleepBlockers: [])
        }, readApps: {
            .init(sampledAt: Date(), apps: [.init(name: "Example Browser", watts: checks == 1 ? 4 : 1.2)])
        })
        defer { buddy.dismiss() }
        buddy.select(.usage)
        for _ in 0..<2 {
            buddy.activate()
            for _ in 0..<100 where buddy.result == nil { await Task.yield() }
            XCTAssertNotNil(buddy.result)
        }
        XCTAssertTrue(buddy.result?.detail.contains("→") == true)
        try preview(buddy, "buddy-recheck")
        buddy.select(.tips)
        XCTAssertNil(buddy.result)
        XCTAssertEqual(buddy.tips.first?.kind, .check)
        XCTAssertFalse(buddy.tips.contains { $0.text.contains("Example Browser") })
        buddy.clearCheck()
        XCTAssertFalse(buddy.tips.contains { $0.kind == .check })
        buddy.select(.usage)
        buddy.activate()
        for _ in 0..<100 where buddy.result == nil { await Task.yield() }
        buddy.update(sample(80, plugged: true))
        XCTAssertNil(buddy.result)
        buddy.select(.tips)
        XCTAssertEqual(buddy.tips.first?.kind, .plugged)
        XCTAssertEqual(checks, 3)
    }

    func testTipsUseNextLowerLevelAndTodaySurvivesMidnight() async throws {
        _ = NSApplication.shared
        let midnight = Calendar.current.startOfDay(for: Date())
        var journal = BatteryUsageJournal()
        for index in 0...6 {
            journal.observe(reading(75 - index), now: midnight - 1500 + Double(index) * 300)
        }
        let buddy = BatteryBuddyController(insights: .init(snapshot: reading(69), journal: journal,
                                                           date: midnight + 300, lowPower: false))
        defer { buddy.dismiss() }
        buddy.drainLevels = { [80, 60, 20] }
        buddy.select(.tips)
        let tip = try XCTUnwrap(buddy.tips.first)
        XCTAssertEqual(tip.kind, .target)
        XCTAssertTrue(tip.text.contains(L10n.percentage(60)))
        try preview(buddy, "buddy-forecast")
        let full = reading(100, plugged: true)
        journal.observe(full, now: midnight + 600)
        let late = BuddyInsights(snapshot: full, journal: journal, date: midnight + 600, lowPower: false)
        buddy.update(late)
        XCTAssertEqual(buddy.tips.first?.kind, .plugged)
        buddy.select(.today)
        XCTAssertTrue(late.today.summary.contains(L10n.percentage(6)))
        try preview(buddy, "buddy-late")
    }

    func testMorningAndPersonalPatternMessagesFit() async throws {
        _ = NSApplication.shared
        let wake = Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: 17, hour: 8))!
        var history = BatteryUsageJournal()
        for i in (0...3).reversed() {
            let morning = wake - Double(i) * 86400
            history.observe(reading(85), now: morning - 28800)
            history.willSleep(at: morning - 28800)
            history.didWake(at: morning)
            history.observe(reading(i == 0 ? 73 : 83), now: morning)
        }
        let early = BuddyInsights(snapshot: reading(73), journal: history, date: wake, lowPower: false)
        let buddy = BatteryBuddyController(insights: early)
        defer { buddy.dismiss() }
        XCTAssertEqual(early.today.summary, early.overnightReport?.summary)
        try preview(buddy, "buddy-morning")
        buddy.select(.today)
        try preview(buddy, "buddy-night")
        var sessions = BatteryUsageJournal()
        for offset in (1...3).reversed() {
            let start = wake - Double(offset) * 86400
            sessions.observe(reading(80, plugged: true), now: start - 30)
            sessions.observe(reading(80), now: start)
            sessions.observe(reading(77, plugged: true), now: start + 1800)
        }
        for index in 0...6 {
            sessions.observe(reading(75 - index), now: wake + Double(index) * 300)
        }
        let late = BuddyInsights(snapshot: reading(69), journal: sessions, date: wake + 1800, lowPower: false)
        XCTAssertNotNil(late.personalComparison)
        buddy.update(late)
        buddy.select(.now)
        try preview(buddy, "buddy-usual")
    }

    func testPlannerInNowAndTimePickerAcrossMidnight() async throws {
        _ = NSApplication.shared
        let calendar = Calendar.current
        let noon = calendar.date(from: DateComponents(year: 2026, month: 5, day: 17, hour: 12))!
        var now = noon
        var journal = BatteryUsageJournal()
        for index in 0...6 {
            journal.observe(reading(75 - index), now: noon - 1800 + Double(index) * 300)
        }
        let buddy = BatteryBuddyController(insights: .init(snapshot: reading(69), journal: journal,
                                                           date: now, lowPower: false))
        buddy.wallClock = { now }
        defer { buddy.dismiss() }
        buddy.activate()
        XCTAssertEqual(buddy.planDeadline, noon + 7200)
        try preview(buddy, "buddy-plan")
        let bubble = try XCTUnwrap(buddy.panel.contentView?.subviews.first)
        let picker = try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSDatePicker }.first)
        let choices = try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertFalse(choices.frame.intersects(picker.frame))
        XCTAssertFalse(picker.isHidden)
        let menu = try XCTUnwrap(choices.menu)
        XCTAssertEqual(menu.numberOfItems, 4)
        menu.performActionForItem(at: 1)
        XCTAssertEqual(buddy.planDeadline, noon + 3600)
        menu.performActionForItem(at: 3)
        XCTAssertEqual(buddy.planDeadline, noon + 6 * 3600)
        try preview(buddy, "buddy-budget")
        buddy.panel.cancelOperation(nil)
        XCTAssertNil(buddy.planDeadline)
        XCTAssertTrue(picker.isHidden)
        now = noon + 11 * 3600
        buddy.update(.init(snapshot: reading(60, plugged: true), journal: journal, date: now, lowPower: false))
        buddy.activate()
        XCTAssertEqual(choices.numberOfItems, 3)
        picker.dateValue = noon - 11 * 3600 + 900
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        XCTAssertEqual(buddy.planDeadline, noon + 13 * 3600 + 900)
        try preview(buddy, "buddy-plan-plugged")
        buddy.activate()
        XCTAssertNil(buddy.planDeadline)
        buddy.activate()
        buddy.select(.today)
        XCTAssertNil(buddy.planDeadline)
        XCTAssertTrue(choices.isHidden)
    }

    func testFoldDuringMeasurementRejectsLateResult() async throws {
        _ = NSApplication.shared
        var pending: CheckedContinuation<BatteryDiagnostics.AppSample?, Never>?
        let buddy = BatteryBuddyController(insights: sample(), readPower: {
            .init(sampledAt: Date(), watts: 9, sleepBlockers: [])
        }, readApps: {
            await withCheckedContinuation { pending = $0 }
        })
        defer { buddy.dismiss() }
        buddy.select(.usage)
        buddy.activate()
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let sample = try XCTUnwrap(pending)
        buddy.toggleFold()
        buddy.toggleFold()
        sample.resume(returning: .init(sampledAt: Date(), apps: [.init(name: "Late", watts: 3)]))
        for _ in 0..<4 { await Task.yield() }
        XCTAssertNil(buddy.result)
    }

    private func preview(_ buddy: BatteryBuddyController, _ name: String) throws {
        let root = try XCTUnwrap(buddy.panel.contentView)
        let bubble = try XCTUnwrap(root.subviews.first)
        XCTAssertLessThanOrEqual(root.frame.width, 570)
        XCTAssertLessThan(root.frame.height, 500)
        for view in bubble.subviews where !view.isHiddenOrHasHiddenAncestor {
            XCTAssertTrue(bubble.bounds.contains(view.frame), "\(view) outside \(bubble.bounds)")
        }
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BETTER_BATTERY_RENDER_PREVIEWS"] else { return }
        buddy.panel.appearance = NSAppearance(named: env["BETTER_BATTERY_PREVIEW_APPEARANCE"] == "dark" ? .darkAqua : .aqua)
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        root.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("\(name).png"))
    }
}
#endif
