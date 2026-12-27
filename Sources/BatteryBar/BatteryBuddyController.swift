#if !APP_STORE
import AppKit

/// A two-finger swipe is a stream of wheel events. Latch its target and
/// direction once, including on devices that omit gesture phases.
struct BuddySwipe {
    enum Direction { case left, right, up, down }
    enum Target { case orbit, bubble }
    private var start: Target?
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var consumed = false
    private var last: TimeInterval?

    mutating func step(over target: Target, dx: CGFloat, dy: CGFloat, inverted: Bool,
                       phase: NSEvent.Phase, momentum: NSEvent.Phase, time: TimeInterval)
        -> (Target, Direction)? {
        guard momentum.isEmpty else { return nil }
        if phase.contains(.cancelled) || phase.contains(.ended) {
            self = Self()
            return nil
        }
        if phase.contains(.mayBegin) { return nil }
        if phase.contains(.began) || (phase.isEmpty && time - (last ?? time) > 0.22) {
            self = Self()
        }
        last = time
        guard !consumed else { return nil }
        if start == nil { start = target }
        // Use physical finger direction for both macOS scrolling preferences.
        x += inverted ? -dx : dx
        y += inverted ? -dy : dy
        guard let start, max(abs(x), abs(y)) >= 24 else { return nil }
        if abs(y) > abs(x) * 1.45 {
            consumed = true
            return (start, y > 0 ? .up : .down)
        }
        guard abs(x) > abs(y) * 1.45 else { return nil }
        consumed = true
        return (start, x > 0 ? .left : .right)
    }
}

@MainActor
final class BuddyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private var swipe = BuddySwipe()
    var onSwipe: ((BuddySwipe.Target, BuddySwipe.Direction) -> Void)?
    var onCancel: (() -> Void)?

    // B.B. stays in the lower-right corner, even when the bubble changes size.
    private var petRect: NSRect {
        NSRect(x: frame.width - BuddyPet.side, y: 0, width: BuddyPet.side, height: BuddyPet.side)
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func sendEvent(_ event: NSEvent) {
        // Keep event handling local to B.B., including swipes over labels and buttons.
        if event.type == .swipe || (event.type == .scrollWheel && event.hasPreciseScrollingDeltas) {
            let over: BuddySwipe.Target = petRect.contains(event.locationInWindow) ? .orbit : .bubble
            if event.type == .swipe {
                if event.deltaX != 0, event.deltaY == 0 {
                    onSwipe?(over, event.deltaX > 0 ? .left : .right)
                    return
                }
                if event.deltaY != 0, event.deltaX == 0 {
                    onSwipe?(over, event.deltaY > 0 ? .up : .down)
                    return
                }
            } else if let (target, direction) = swipe.step(over: over, dx: event.scrollingDeltaX,
                         dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice,
                         phase: event.phase, momentum: event.momentumPhase, time: event.timestamp) {
                onSwipe?(target, direction)
                return
            }
        }
        super.sendEvent(event)
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: BuddyPet.side, height: BuddyPet.side),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = BuddyPet.name
        isFloatingPanel = true
        level = .floating
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isRestorable = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    func keepOnScreen() {
        let screens = NSScreen.screens
        let pet = convertToScreen(petRect)
        let anchor = NSPoint(x: pet.midX, y: pet.midY)
        guard let area = (screens.first { $0.frame.contains(anchor) } ?? screen ?? NSScreen.main)?.visibleFrame else { return }
        let x = max(area.minX, min(frame.minX, area.maxX - frame.width))
        let y = max(area.minY, min(frame.minY, area.maxY - frame.height))
        if x != frame.minX || y != frame.minY { setFrameOrigin(NSPoint(x: x, y: y)) }
    }
}

@MainActor
private final class SpeechBubble: NSView {
    var accent: NSColor = .labelColor {
        didSet { needsDisplay = true }
    }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    private var tailTipY: CGFloat { bounds.maxY - BuddyPet.visorHeight }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func reveal() {
        // Expand away from the tail, keeping the point next to B.B.'s visor still.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        let open = CABasicAnimation(keyPath: "transform")
        var tucked = CATransform3DMakeScale(0.94, 0.94, 1)
        tucked.m41 = bounds.midX * 0.06
        tucked.m42 = (tailTipY - bounds.midY) * 0.06
        open.fromValue = NSValue(caTransform3D: tucked)
        open.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        open.duration = 0.19
        open.timingFunction = CAMediaTimingFunction(controlPoints: 0.17, 0.86, 0.26, 1)
        let entrance = CAAnimationGroup()
        entrance.animations = [fade, open]
        entrance.duration = open.duration
        layer?.add(entrance, forKey: "orbit.reveal")
    }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 9, dy: 9), xRadius: 21, yRadius: 21)
        let right = bounds.maxX - 9, mid = tailTipY - 6
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: right - 1, y: mid - 11))
        tail.curve(to: NSPoint(x: right + 9, y: tailTipY), controlPoint1: NSPoint(x: right, y: mid - 2),
                   controlPoint2: NSPoint(x: right + 4, y: mid + 3))
        tail.curve(to: NSPoint(x: right - 1, y: mid + 4), controlPoint1: NSPoint(x: right + 5, y: mid + 7),
                   controlPoint2: NSPoint(x: right + 2, y: mid + 6))
        tail.close()
        let outline = NSBezierPath(cgPath: path.cgPath.union(tail.cgPath))
        let paper = dark ? NSColor(srgbRed: 0.095, green: 0.105, blue: 0.12, alpha: 1) : .white
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 7
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = .black.withAlphaComponent(0.23)
        shadow.set()
        paper.setFill()
        outline.fill()
        NSGraphicsContext.restoreGraphicsState()
        let glow = paper.blended(withFraction: dark ? 0.085 : 0.055, of: accent) ?? paper
        NSGradient(starting: paper, ending: glow)?.draw(in: outline, angle: 24)
        NSColor.labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.65 : 0.15).setStroke()
        outline.lineWidth = 1
        outline.stroke()
    }
}

/// Native button semantics, with separate fixed rows for the symbol and
/// caption. SF Symbols have different optical heights and intrinsic padding.
@MainActor
private final class OrbitTab: NSButton {
    var accent: NSColor = .labelColor {
        didSet { if selected { needsDisplay = true } }
    }
    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            setAccessibilityValue(selected ? 1 : 0)
            needsDisplay = true
        }
    }
    private var hovering = false { didSet { needsDisplay = true } }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func viewDidHide() { super.viewDidHide(); hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted || (hovering && !selected) {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.11 : 0.055).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: 10, yRadius: 10).fill()
        }
        let active = hovering || isHighlighted || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let ink: NSColor = selected ? accent : (active ? .labelColor : .labelColor.withAlphaComponent(0.72))
        let label = NSAttributedString(string: title, attributes: [
            .font: font ?? NSFont.systemFont(ofSize: 11), .foregroundColor: ink
        ])
        let size = label.size()
        let caption = NSRect(x: (bounds.width - size.width)/2,
                             y: (isFlipped ? bounds.height - 11 : 11) - size.height/2,
                             width: size.width, height: size.height)
        label.draw(at: backingAlignedRect(caption, options: .alignAllEdgesNearest).origin)
        if let image = image?.withSymbolConfiguration(.init(paletteColors: [ink])) {
            let box = NSRect(x: bounds.midX - image.size.width/2,
                             y: (isFlipped ? 12 : bounds.height - 12) - image.size.height/2,
                             width: image.size.width, height: image.size.height)
            image.draw(in: backingAlignedRect(box, options: .alignAllEdgesNearest),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

/// The only owner of a running diagnostic and its ephemeral answer.
@MainActor
final class BatteryBuddyController: NSObject {
    enum Topic: Int, CaseIterable {
        case now, today, usage, tips
        var title: String {
            switch self {
            case .now: L10n.tr("Now")
            case .today: L10n.tr("Today")
            case .usage: L10n.tr("Usage")
            case .tips: L10n.tr("Tips")
            }
        }
        var icon: String {
            switch self {
            case .now: "bolt.fill"
            case .today: "chart.bar.fill"
            case .usage: "waveform.path.ecg"
            case .tips: "lightbulb.fill"
            }
        }
    }

    let panel = BuddyPanel()
    private let pet = BuddyPet()
    private let bubble = SpeechBubble()
    private let name = NSTextField(labelWithString: BuddyPet.name)
    private let status = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let comparison = BuddyComparison()
    private let action = NSButton()
    private let planTime = NSDatePicker()
    private let shortcuts = NSPopUpButton(frame: .zero, pullsDown: true)
    private(set) var planDeadline: Date?
    var wallClock: () -> Date = { Date() }
    private let caption = NSTextField(labelWithString: "")
    private var topics = [OrbitTab]()
    private let fold = NSButton()
    private let close = NSButton()
    private let highlight = NSBox()
    private let rule = NSBox()
    private var insights: BuddyInsights
    private(set) var topic = Topic.now
    private(set) var folded = false
    private(set) var isParked = false
    private var dockHome = false
    private var flight: OrbitFlight?
    var dockAnchor: OrbitDockAnchor?
    var onAwayChanged: ((Bool) -> Void)?
    private var hasPosition = false
    private(set) var tip = 0
    private(set) var tips = [BuddyInsights.Tip]()
    private var checkHint: (value: BuddyInsights.Check.Hint, sampledAt: Date)?
    var drainLevels: () -> Set<Int> = { [] }
    private var checkTask: Task<Void, Never>?
    private(set) var result: BuddyInsights.Check?
    private let readPower: () async -> BatteryDiagnostics.PowerSnapshot
    private let readApps: () async -> BatteryDiagnostics.AppSample?
    var onDismiss: (() -> Void)?

    init(insights: BuddyInsights,
         readPower: @escaping () async -> BatteryDiagnostics.PowerSnapshot = BatteryDiagnostics.measurePower,
         readApps: @escaping () async -> BatteryDiagnostics.AppSample? = BatteryDiagnostics.measureApps) {
        self.insights = insights
        self.readPower = readPower
        self.readApps = readApps
        super.init()
        configure()
        render()
    }

    deinit {
        checkTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private func configure() {
        guard let content = panel.contentView else { return }
        bubble.wantsLayer = true
        content.addSubview(bubble)
        content.addSubview(pet)
        panel.onSwipe = { [weak self] target, direction in
            self?.navigate(target, direction)
        }
        panel.onCancel = { [weak self] in
            guard let self else { return }
            if planDeadline != nil { togglePlan() } else { dismiss() }
        }
        pet.target = self
        pet.action = #selector(toggleFold)
        let menu = NSMenu()
        menu.addItem(withTitle: L10n.tr("Hide Battery Buddy"), action: #selector(dismiss), keyEquivalent: "").target = self
        pet.menu = menu
        NotificationCenter.default.addObserver(self, selector: #selector(adjustScreens),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        name.font = rounded(16, .bold)
        status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        status.textColor = .secondaryLabelColor
        message.font = rounded(15, .semibold)
        detail.font = .systemFont(ofSize: 12.5)
        detail.textColor = .secondaryLabelColor
        caption.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        caption.textColor = .secondaryLabelColor
        rule.boxType = .separator
        highlight.boxType = .custom
        highlight.cornerRadius = 10
        highlight.borderWidth = 0
        highlight.wantsLayer = true
        for view in [name, status, message, detail, comparison, action, caption, rule, highlight] as [NSView] { bubble.addSubview(view) }
        for label in [message, detail] {
            label.maximumNumberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.setAccessibilityRole(.staticText)
        }
        for (button, symbol, help, selector) in [
            (fold, "minus", pet.toolTip!, #selector(toggleFold)),
            (close, "xmark", L10n.tr("Hide Battery Buddy"), #selector(dismiss))
        ] {
            button.title = ""
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
            button.imagePosition = .imageOnly
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = help
            button.setAccessibilityLabel(help)
            button.target = self
            button.action = selector
            bubble.addSubview(button)
        }
        for view in pageViews { view.wantsLayer = true }
        action.target = self
        action.action = #selector(activate)
        action.identifier = .init("buddy.action")
        action.bezelStyle = .rounded
        action.controlSize = .small
        action.imagePosition = .imageLeading
        planTime.datePickerStyle = .textFieldAndStepper
        planTime.datePickerElements = [.hourMinute]
        planTime.controlSize = .small
        planTime.locale = L10n.formattingLocale
        planTime.target = self
        planTime.action = #selector(changeTime)
        planTime.identifier = .init("buddy.time")
        planTime.setAccessibilityLabel(L10n.tr("Choose a time"))
        shortcuts.controlSize = .small
        shortcuts.identifier = .init("buddy.shortcuts")
        shortcuts.setAccessibilityLabel(L10n.tr("Choose a time"))
        for view in [planTime, shortcuts] as [NSView] {
            view.wantsLayer = true
            bubble.addSubview(view)
        }
        for item in Topic.allCases {
            let button = OrbitTab(title: item.title, target: self, action: #selector(changeTopic(_:)))
            button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                                  owner: button, userInfo: nil))
            button.tag = item.rawValue
            button.isBordered = false
            button.image = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            button.imagePosition = .imageAbove
            button.setAccessibilityLabel(item.title)
            button.toolTip = item == .usage ? L10n.tr("Power & Activity") : item.title
            button.setButtonType(.momentaryChange)
            button.font = rounded(11, .medium)
            topics.append(button)
            bubble.addSubview(button)
        }
    }

    private func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    func setDockHome(_ enabled: Bool) {
        stopMotion()
        dockHome = enabled
        pet.setDockHelp(enabled)
        close.isHidden = enabled
        pet.menu?.items.first?.title = enabled ? L10n.tr("Return to Dock") : L10n.tr("Hide Battery Buddy")
        displayed = nil
        let help = enabled ? L10n.tr("Return to Dock") : pet.toolTip
        fold.toolTip = help
        fold.setAccessibilityLabel(help)
        fold.image = NSImage(systemSymbolName: enabled ? "arrow.down.to.line" : "minus", accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        if enabled {
            isParked = true
            hidePanel()
        } else {
            dockAnchor = nil
            if isParked { dismiss() }
            else { render() }
        }
    }

    func show() {
        if isParked {
            isParked = false
            folded = false
            render()
        }
        if !hasPosition, let area = (dockAnchor?.display ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 20, y: area.minY + 26))
            hasPosition = true
        }
        panel.keepOnScreen()
        if dockHome {
            onAwayChanged?(true)
            if !panel.isVisible, beginFlight() { return }
        }
        presentPanel(landing: false)
    }

    private func presentPanel(landing: Bool) {
        let opening = !panel.isVisible
        panel.orderFrontRegardless()
        guard !insights.lowPower, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        if opening && !folded { bubble.reveal() }
        if landing { pet.land() }
        else { pet.react(.welcome) }
    }

    private func beginFlight() -> Bool {
        guard !insights.lowPower, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        if flight == nil {
            guard let anchor = dockAnchor, anchor.display != nil,
                  let route = OrbitRoute(anchor: anchor, pet: panel.convertToScreen(pet.frame))
            else { return false }
            flight = OrbitFlight(route: route, pet: pet)
        }
        guard let flight else { return false }
        flight.fly(home: isParked) { [weak self] in
            guard let self else { return }
            self.flight = nil
            if isParked { onAwayChanged?(false) }
            else { presentPanel(landing: true) }
        }
        return true
    }

    @objc private func adjustScreens() {
        dockAnchor = nil
        stopMotion()
        panel.keepOnScreen()
    }

    @objc func dismiss() {
        if dockHome { park(); return }
        hidePanel()
        onDismiss?()
    }

    func park() {
        guard dockHome, !isParked else { return }
        isParked = true
        let flying = beginFlight()
        hidePanel()
        if !flying { onAwayChanged?(false) }
    }

    private func hidePanel() {
        stopReactions()
        planDeadline = nil
        cancelCheck()
        displayed = nil
        panel.orderOut(nil)
        message.stringValue = ""
        detail.stringValue = ""
    }

    @objc func toggleFold() {
        if dockHome { park(); return }
        stopReactions()
        folded.toggle()
        planDeadline = nil
        cancelCheck()
        render()
        if !folded && pet.allowsMotion { bubble.reveal() }
        pet.react(folded ? .right : .left)
    }

    private func navigate(_ target: BuddySwipe.Target, _ direction: BuddySwipe.Direction) {
        guard !isParked else { return }
        if direction == .up || direction == .down {
            guard target == .bubble, !folded, topic == .tips else { return }
            moveTip(by: direction == .up ? 1 : -1)
            return
        }
        if target == .orbit {
            if folded == (direction == .left) { toggleFold() }
            return
        }
        guard !folded else { return }
        let offset = direction == .left ? 1 : -1
        if let next = Topic(rawValue: topic.rawValue + offset) { select(next) }
    }

    @objc private func changeTopic(_ sender: NSButton) {
        if let item = Topic(rawValue: sender.tag) { select(item) }
    }

    func select(_ item: Topic) {
        guard topic != item else { return }
        let previous = highlight.frame.midX + (highlight.layer?.presentation()?.transform.m41 ?? 0)
        let forward = item.rawValue > topic.rawValue
        let check = result
        cancelCheck()
        if item == .tips, let check, let hint = check.hint, check.isFresh(at: Date()) {
            // Only the anonymous recommendation can follow us out of Usage.
            checkHint = (hint, check.sampledAt)
        }
        topic = item
        planDeadline = nil
        tips.removeAll()
        tip = 0
        render()
        pet.react(.listen)
        guard pet.allowsMotion else { return }
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = previous - highlight.frame.midX
        move.toValue = 0
        move.duration = 0.17
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        highlight.layer?.add(move, forKey: "orbit.tab")
        revealPage(from: forward ? 14 : -14)
    }

    private func moveTip(by step: Int) {
        guard !tips.isEmpty else { return }
        tip = (tip + step + tips.count) % tips.count
        render()
        revealPage(from: CGFloat(step) * (message.isFlipped ? 12 : -12), messageOnly: true)
        pet.react(.answer)
    }

    private func revealPage(from offset: CGFloat, messageOnly: Bool = false) {
        guard pet.allowsMotion else { return }
        for view in pageViews where !view.isHidden && (!messageOnly || view === message || view === detail) {
            let slide = CABasicAnimation(keyPath: messageOnly ? "transform.translation.y" : "transform.translation.x")
            slide.fromValue = offset
            slide.toValue = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.12
            fade.toValue = 1
            let change = CAAnimationGroup()
            change.duration = 0.21
            slide.duration = change.duration
            fade.duration = 0.16
            change.animations = [slide, fade]
            change.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.80, 0.26, 1)
            view.layer?.add(change, forKey: "orbit.slide")
        }
    }

    @objc func activate() {
        guard !folded && !isParked else { return }
        switch topic {
        case .today: return
        case .tips: moveTip(by: 1)
        case .now: togglePlan()
        case .usage:
            guard checkTask == nil else { clearCheck(); return }
            let previous = result
            result = nil
            checkTask = Task { [weak self, readPower, readApps] in
                guard !Task.isCancelled else { return }
                let power = await readPower()
                guard !Task.isCancelled else { return }
                let apps = await readApps()
                guard !Task.isCancelled, let self else { return }
                self.checkTask = nil
                self.result = .init(power: power, apps: apps, previous: previous)
                self.render()
                self.revealPage(from: 0)
                self.pet.react(.answer)
            }
            render()
        }
    }

    private func togglePlan() {
        if planDeadline != nil {
            planDeadline = nil
        } else {
            guard let snapshot = insights.snapshot, snapshot.percentage > 1 else { return }
            let now = wallClock()
            planTime.timeZone = insights.journal.calendar.timeZone
            shortcuts.removeAllItems()
            shortcuts.addItem(withTitle: L10n.tr("Choose a time"))
            for hour in [1, 2] {
                shortcuts.addItem(withTitle: BatterySnapshot.formattedDuration(minutes: hour * 60))
                shortcuts.lastItem?.tag = hour
            }
            if let dinner = dinnerTime(now) {
                let time = dinner.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: L10n.formattingLocale,
                                                            timeZone: insights.journal.calendar.timeZone))
                shortcuts.addItem(withTitle: L10n.tr("Until dinner") + " · " + time)
                shortcuts.lastItem?.tag = 18
            }
            for item in shortcuts.itemArray.dropFirst() {
                item.target = self
                item.action = #selector(choosePlan(_:))
            }
            setPlanTime(now + 7200)
        }
        render()
        revealPage(from: planDeadline == nil ? -10 : 10)
    }

    private func dinnerTime(_ now: Date) -> Date? {
        guard let dinner = insights.journal.calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now),
              (60...43200).contains(dinner.timeIntervalSince(now)) else { return nil }
        return dinner
    }

    @objc private func choosePlan(_ item: NSMenuItem) {
        guard planDeadline != nil else { return }
        let now = wallClock()
        guard let date = item.tag == 18 ? dinnerTime(now) : now + Double(item.tag) * 3600 else { return }
        setPlanTime(date)
        render()
    }

    private func setPlanTime(_ date: Date) {
        planDeadline = date
        planTime.dateValue = date
    }

    @objc private func changeTime() {
        guard planDeadline != nil else { return }
        let calendar = insights.journal.calendar
        let components = calendar.dateComponents([.hour, .minute], from: planTime.dateValue)
        let now = wallClock()
        guard let next = calendar.nextDate(after: now, matching: components, matchingPolicy: .strict) else { return }
        setPlanTime(next)
        render()
    }

    private func cancelCheck() {
        checkTask?.cancel()
        checkTask = nil
        result = nil
        checkHint = nil
    }

    func stopMotion() {
        if let flight {
            flight.cancel()
            self.flight = nil
            if isParked { onAwayChanged?(false) }
            else { panel.orderFrontRegardless() }
        }
        stopReactions()
    }

    private func stopReactions() {
        pet.stopMotion()
        highlight.layer?.removeAnimation(forKey: "orbit.tab")
        bubble.layer?.removeAnimation(forKey: "orbit.reveal")
        for view in pageViews {
            view.layer?.removeAnimation(forKey: "orbit.slide")
        }
    }

    func clearCheck() {
        guard checkTask != nil || result != nil || checkHint != nil else { return }
        cancelCheck()
        render()
    }

    func update(_ latest: BuddyInsights) {
        if latest.lowPower && !insights.lowPower { stopMotion() }
        if latest.snapshot?.isConnectedToPower != insights.snapshot?.isConnectedToPower ||
            latest.lowPower != insights.lowPower {
            cancelCheck()
            tips.removeAll()
        } else if let level = latest.snapshot?.percentage, let before = insights.snapshot?.percentage,
                  (level <= 10 && before > 10 || level <= 1 && before > 1) {
            tips.removeAll()
        }
        if latest.snapshot == nil || (latest.snapshot?.percentage ?? 0) <= 1 ||
            (planDeadline.map { $0 <= wallClock() } ?? false) { planDeadline = nil }
        insights = latest
        render()
    }

    private struct Page: Equatable {
        let mood: BuddyMood
        let status: String
        let topic: Topic
        let text: String
        let note: String?
        let button: String?
        let icon: String?
        let comparison: BuddyInsights.Comparison?
        let emphasis: String?
        let caption: String?
    }
    private var pageViews: [NSView] { [message, detail, comparison, action, caption, planTime, shortcuts] }
    private var displayed: Page?

    private func page() -> Page {
        var text: String
        var note: String?
        var button: String?
        var icon: String?
        var rates: BuddyInsights.Comparison?
        var emphasis: String?
        var caption: String?
        switch topic {
        case .now:
            if let planDeadline {
                let plan = insights.plan(until: planDeadline, now: wallClock())
                text = plan?.summary ?? L10n.tr("Pick a time in the next 12 hours.")
                if let detail = plan?.detail, !detail.isEmpty { note = detail }
                button = L10n.tr("Back")
                icon = "chevron.left"
            } else {
                text = insights.now
                if let night = insights.overnightReport, let wake = insights.journal.overnight?.end.date,
                   insights.date.timeIntervalSince(wake) < 900, insights.snapshot?.isConnectedToPower == false,
                   (insights.snapshot?.percentage ?? 0) > 10 {
                    note = [night.summary, night.detail].compactMap { $0 }.joined(separator: "\n")
                } else if let pattern = insights.personalComparison, (insights.snapshot?.percentage ?? 0) > 10 {
                    note = pattern.summary + "\n" + pattern.detail
                } else {
                    note = insights.chargingAdvice ?? insights.session ?? insights.recentUsage
                }
                emphasis = insights.estimate
                if let snapshot = insights.snapshot, snapshot.percentage > 1 {
                    button = L10n.tr("Will I make it?")
                    icon = "clock"
                }
            }
        case .today:
            (text, note, rates) = insights.today
        case .usage:
            if let result {
                text = result.summary
                note = result.detail
                caption = result.stamp
            } else if checkTask != nil {
                text = L10n.tr("Measuring…")
            } else {
                text = L10n.tr("Which apps are busy right now?")
                note = L10n.tr("I’ll check power, CPU activity and sleep requests once. I don’t save app names.")
            }
            if result != nil {
                button = L10n.tr("Check again")
                icon = "arrow.clockwise"
            } else {
                button = checkTask == nil ? L10n.tr("Check Power & Apps") : L10n.tr("Cancel")
                icon = checkTask == nil ? "waveform.path.ecg" : "xmark"
            }
        case .tips:
            let selected = tips.indices.contains(tip) ? tips[tip].kind : nil
            if let hint = checkHint, !(0...600).contains(Date().timeIntervalSince(hint.sampledAt)) {
                checkHint = nil
            }
            let target = insights.snapshot.flatMap { snapshot -> Int? in
                guard !snapshot.isConnectedToPower else { return nil }
                return drainLevels().filter { $0 < snapshot.percentage }.max() ?? 20
            }
            tips = insights.tips(target: target, hint: checkHint?.value)
            tip = selected.flatMap { kind in tips.firstIndex { $0.kind == kind } } ?? 0
            text = tips[tip].text
            note = tips[tip].evidence
            caption = "\(tip + 1) / \(tips.count)"
            button = L10n.tr("Another tip")
            icon = "arrow.up.circle"
        }
        return Page(mood: insights.mood, status: insights.status, topic: topic, text: text, note: note, button: button,
                    icon: icon, comparison: rates, emphasis: emphasis, caption: caption)
    }

    private func render() {
        guard !isParked else { return }
        let expression: BuddyMood? = checkTask != nil ? .curious : topic == .tips ? .inspired : nil
        pet.update(insights, expression: folded ? nil : expression)
        if folded {
            guard !bubble.isHidden else { return }
            displayed = nil
            bubble.isHidden = true
            message.stringValue = ""
            detail.stringValue = ""
            resize(pet.frame.size)
            return
        }
        let page = page()
        guard displayed != page else { return }
        if displayed?.mood != page.mood {
            let accent = OrbitDrawing.accent(for: page.mood)
            bubble.accent = accent
            highlight.fillColor = accent.withAlphaComponent(0.12)
            for tab in topics { tab.accent = accent }
        }
        displayed = page
        bubble.isHidden = false
        name.sizeToFit()
        name.setFrameOrigin(NSPoint(x: 26, y: 21))
        status.stringValue = page.status
        status.sizeToFit()
        status.setFrameOrigin(NSPoint(x: name.frame.maxX + 9, y: name.frame.midY - status.frame.height/2))
        action.title = page.button ?? ""
        action.toolTip = topic == .tips ? L10n.tr("Swipe up for the next tip or down for the previous one.") : nil
        action.setAccessibilityHelp(action.toolTip)
        action.isHidden = page.button == nil
        action.image = page.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        action.sizeToFit()
        caption.stringValue = page.caption ?? ""
        planTime.isHidden = planDeadline == nil
        shortcuts.isHidden = planDeadline == nil
        caption.isHidden = page.caption == nil
        caption.sizeToFit()
        let column = max(72, ceil(topics.map { $0.fittingSize.width }.max() ?? 0) + 10)
        let width = max(348, column * 4 + 38, status.frame.maxX + (dockHome ? 58 : 83),
                        max(action.frame.width, caption.frame.width) + 56)
        fold.frame = NSRect(x: width - (dockHome ? 45 : 70), y: 19, width: 24, height: 24)
        close.frame = NSRect(x: width - 45, y: 19, width: 24, height: 24)
        comparison.isHidden = page.comparison == nil
        var y: CGFloat = 53
        for (label, text) in [(message, page.text), (detail, page.note)] {
            label.isHidden = text == nil
            guard let text else { label.stringValue = ""; continue }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            style.paragraphSpacing = 4
            style.lineSpacing = 1
            style.lineBreakStrategy = .standard
            let value = NSMutableAttributedString(string: text, attributes: [
                .paragraphStyle: style,
                .font: label.font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: label === detail ? NSColor.secondaryLabelColor : NSColor.labelColor
            ])
            if label === message, let emphasis = page.emphasis, let range = text.range(of: emphasis) {
                value.addAttributes([.font: rounded(17, .bold), .foregroundColor: bubble.accent],
                                    range: NSRange(range, in: text))
            }
            label.attributedStringValue = value
            let space = NSRect(x: 26, y: y, width: width - 52, height: 1000)
            let height = ceil(label.cell?.cellSize(forBounds: space).height ?? label.fittingSize.height) + 1
            label.frame = NSRect(x: 26, y: y, width: space.width, height: height)
            y += height + 7
        }
        if let rates = page.comparison {
            let height = comparison.configure(rates, width: width - 56, accent: bubble.accent)
            comparison.frame = NSRect(x: 28, y: y + 2, width: width - 56, height: height)
            y += height + 4
        }
        // Keep short answers centered and the bottom row anchored beside B.B.
        if planDeadline != nil {
            planTime.sizeToFit()
            shortcuts.sizeToFit()
            let height = max(planTime.frame.height, shortcuts.frame.height)
            let controlWidth = width - 56 - planTime.frame.width - 10
            shortcuts.frame.size.width = min(controlWidth, shortcuts.frame.width)
            shortcuts.setFrameOrigin(NSPoint(x: 28, y: y + (height - shortcuts.frame.height) / 2))
            planTime.setFrameOrigin(NSPoint(x: width - 28 - planTime.frame.width,
                                             y: y + (height - planTime.frame.height) / 2))
            y += height + 8
        }
        if action.isHidden && page.note == nil {
            message.frame.origin.y += max(0, floor((102 - y) / 2))
        }
        y = max(y, action.isHidden ? 102 : 121 - action.frame.height - 3)
        if !action.isHidden {
            if !caption.isHidden {
                let x = width - 26 - caption.frame.width
                if x >= 28 + action.frame.width + 12 {
                    caption.setFrameOrigin(NSPoint(x: x, y: y + floor((action.frame.height - caption.frame.height) / 2)))
                } else {
                    caption.setFrameOrigin(NSPoint(x: 26, y: y))
                    y += caption.frame.height + 6
                }
            }
            action.setFrameOrigin(NSPoint(x: 28, y: y))
            y += action.frame.height + 3
        }
        y += 6
        rule.frame = NSRect(x: 26, y: y, width: width - 52, height: 1)
        y += 8
        let cell = (width - 38) / 4
        for button in topics {
            let current = button.tag == topic.rawValue
            button.frame = NSRect(x: 19 + CGFloat(button.tag) * cell, y: y, width: cell, height: 41)
            button.selected = current
            if current { highlight.frame = button.frame.insetBy(dx: 1, dy: 0) }
        }
        bubble.frame = NSRect(x: 0, y: 0, width: width, height: ceil(y) + 60)
        resize(NSSize(width: width + pet.frame.width, height: max(bubble.frame.height, pet.frame.height)))
    }

    private func resize(_ size: NSSize) {
        let anchor = panel.frame
        let target = NSRect(x: anchor.maxX - size.width, y: anchor.minY, width: size.width, height: size.height)
        if target != anchor { panel.setFrame(target, display: false) }
        pet.setFrameOrigin(NSPoint(x: size.width - pet.frame.width, y: 0))
        panel.keepOnScreen()
    }
}
#endif
