#if !APP_STORE
import AppKit

// AppKit owns (and may reset) the backing layer's anchorPoint. Compensate
// inside the keyframes so a gesture never changes the view's hit frame.
private extension CALayer {
    func aroundCenter(_ transform: CATransform3D) -> CATransform3D {
        let x = bounds.width * (0.5 - anchorPoint.x)
        let y = bounds.height * (0.5 - anchorPoint.y)
        var result = transform
        result.m41 += x - (x * transform.m11 + y * transform.m21)
        result.m42 += y - (x * transform.m12 + y * transform.m22)
        return result
    }
}

/// The desktop artwork stays still between finite reactions.
@MainActor
final class BuddyPet: NSButton {
    static let name = "B.B."
    static let side: CGFloat = 132
    static let visorHeight = side * (1 - Spacewalk.visor.y / Spacewalk.grid)
    override var isFlipped: Bool { true }
    private(set) var percentage: Int?
    private var mood: BuddyMood = .quiet
    private var expression: BuddyMood = .quiet
    private var external = false
    private let eyes = OrbitEyes()
    private let hand = SpacewalkHand()
    private var lastReaction: TimeInterval = -.infinity
    private var lowPower = false
    private var grab: (point: NSPoint, origin: NSPoint)?
    private var dragged = false

    var allowsMotion: Bool {
        !lowPower && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion &&
            window?.isVisible == true && window?.occlusionState.contains(.visible) == true
    }

    func update(_ insights: BuddyInsights, expression: BuddyMood? = nil) {
        if lowPower != insights.lowPower {
            lowPower = insights.lowPower
            if lowPower { stopMotion() }
        }
        let level = insights.snapshot?.percentage
        let plugged = insights.snapshot?.isConnectedToPower == true
        // Never let a playful expression obscure a low-battery cue.
        let face = insights.mood == .sleepy ? .sleepy : (expression ?? insights.mood)
        guard percentage != level || mood != insights.mood || external != plugged || self.expression != face else { return }
        let fresh = percentage != nil && level != nil && (level != percentage || mood != insights.mood)
        percentage = level
        mood = insights.mood
        external = plugged
        self.expression = face
        eyes.mood = face
        hand.isHidden = mood == .sleepy
        if hand.isHidden { hand.layer?.removeAnimation(forKey: "buddy.wave") }
        setAccessibilityValue(insights.status)
        needsDisplay = true
        if fresh && ProcessInfo.processInfo.systemUptime - lastReaction > 12 {
            react(.reading)
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        title = ""
        isBordered = false
        wantsLayer = true
        addSubview(hand)
        addSubview(eyes)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self, userInfo: nil))
        setDockHelp(false)
        setAccessibilityLabel(Self.name)
        setAccessibilityValue(L10n.tr("No reading"))
    }

    static func toggleTitle(visible: Bool, inDock: Bool) -> String {
        guard visible else { return L10n.tr("Show Battery Buddy") }
        return inDock ? L10n.tr("Return to Dock") : L10n.tr("Hide Battery Buddy")
    }

    static func gestureHelp(inDock enabled: Bool) -> String {
        enabled
            ? L10n.tr("Swipe right on B.B. to return to the Dock. Swipe the bubble to switch tabs. Click B.B. to dock or drag to move.")
            : L10n.tr("Swipe left on B.B. to open, right to fold. Swipe the bubble to switch tabs. Click to toggle or drag to move.")
    }

    func setDockHelp(_ enabled: Bool) {
        let help = Self.gestureHelp(inDock: enabled)
        toolTip = help
        setAccessibilityHelp(help)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        grab = (NSEvent.mouseLocation, window.frame.origin)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab, let window else { return }
        let dx = NSEvent.mouseLocation.x - grab.point.x, dy = NSEvent.mouseLocation.y - grab.point.y
        guard dragged || hypot(dx, dy) > 3 else { return }
        dragged = true
        window.setFrameOrigin(NSPoint(x: grab.origin.x + dx, y: grab.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        if !dragged { performClick(nil) }
        else { (window as? BuddyPanel)?.keepOnScreen() }
    }

    override func mouseEntered(with event: NSEvent) {
        guard grab == nil, ProcessInfo.processInfo.systemUptime - lastReaction > 1.5 else { return }
        let point = convert(event.locationInWindow, from: nil)
        react(point.x < bounds.midX ? .left : .right)
    }

    enum Reaction { case welcome, left, right, reading, listen, answer }

    func react(_ event: Reaction) {
        guard allowsMotion else { return }
        lastReaction = ProcessInfo.processInfo.systemUptime
        eyes.play(event)
        if event == .welcome || event == .reading {
            let drift = CAKeyframeAnimation(keyPath: "transform.translation.y")
            drift.values = [0, -2, 0]
            drift.duration = 1.55
            drift.timingFunctions = Array(repeating: .init(name: .easeInEaseOut), count: 2)
            layer?.add(drift, forKey: "buddy.drift")
        }
        if event == .welcome || event == .left { hand.wave() }
        if let layer, event == .listen || event == .answer {
            // Glance toward the bubble, then settle. A result gets a tiny nod.
            let nod = event == .answer
            let key = nod ? "transform.translation.y" : "transform"
            let gesture = CAKeyframeAnimation(keyPath: key)
            let pose = layer.presentation()?.transform ?? CATransform3DIdentity
            let initial = nod ? pose.m42 : atan2(pose.m12, pose.m11)
            let amount: CGFloat = nod ? (isFlipped ? 1.7 : -1.7) : (isFlipped ? -0.075 : 0.075)
            if nod {
                gesture.values = [initial, amount, -0.55 * amount, 0]
            } else {
                gesture.values = [initial, amount, amount, 0].map {
                    NSValue(caTransform3D: layer.aroundCenter(CATransform3DMakeRotation($0, 0, 0, 1)))
                }
            }
            gesture.keyTimes = [0, 0.26, 0.62, 1]
            gesture.duration = nod ? 0.36 : 0.60
            gesture.timingFunctions = Array(repeating: .init(name: .easeInEaseOut), count: 3)
            layer.add(gesture, forKey: nod ? "buddy.nod" : "buddy.tilt")
        }
    }

    func land() {
        guard allowsMotion, let layer else { return }
        // Compress slightly on contact, then settle into a greeting.
        let settle = CAKeyframeAnimation(keyPath: "transform")
        settle.values = [CGFloat(1), 0.935, 1.025, 1].map { height in
            var pose = CATransform3DMakeScale(1 + (1 - height) * 0.6, height, 1)
            pose.m42 = (height - 1) * (isFlipped ? -34 : 34)
            return NSValue(caTransform3D: layer.aroundCenter(pose))
        }
        settle.keyTimes = [0, 0.2, 0.57, 1]
        settle.duration = 0.23
        settle.calculationMode = .cubic
        layer.add(settle, forKey: "orbit.settle")
        lastReaction = ProcessInfo.processInfo.systemUptime
        eyes.play(.welcome)
        hand.wave()
    }

    func stopMotion() {
        hand.layer?.removeAnimation(forKey: "buddy.wave")
        layer?.removeAnimation(forKey: "buddy.drift")
        layer?.removeAnimation(forKey: "buddy.nod")
        layer?.removeAnimation(forKey: "buddy.tilt")
        layer?.removeAnimation(forKey: "orbit.settle")
        eyes.layer?.removeAnimation(forKey: "orbit.gaze")
    }

    /// A single snapshot for the entire flight, including reversals.
    func flightArtwork() -> CGImage? {
        let pixels = Int(bounds.width * (window?.backingScaleFactor ?? 2))
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: 1, y: -1)
        Spacewalk(context: context).draw(side: CGFloat(pixels), level: percentage, plugged: external,
                                        mood: mood, expression: expression)
        return context.makeImage()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Spacewalk(context: context).draw(side: bounds.width, level: percentage, plugged: external,
                                        mood: mood, expression: expression, separateLayers: true)
    }
}

/// Small transparent layers pivot around their centers. No display link or
/// timer: the system composites a finite sequence and removes it at rest.
@MainActor
private final class SpacewalkHand: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        let scale = BuddyPet.side / Spacewalk.grid
        super.init(frame: .init(x: Spacewalk.elbow.x * scale - 28, y: Spacewalk.elbow.y * scale - 14,
                                width: 56, height: 28))
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: -frame.minX, y: -frame.minY)
        Spacewalk(context: context).drawHand(side: BuddyPet.side)
        context.restoreGState()
    }

    func wave() {
        guard !isHidden, let layer else { return }
        let wave = CAKeyframeAnimation(keyPath: "transform")
        wave.values = [CGFloat(0), 0.32, 0.08, 0.26, 0].map {
            NSValue(caTransform3D: layer.aroundCenter(CATransform3DMakeRotation($0, 0, 0, 1)))
        }
        wave.duration = 1.04
        wave.timingFunctions = Array(repeating: .init(name: .easeInEaseOut), count: 4)
        layer.add(wave, forKey: "buddy.wave")
    }
}

@MainActor
final class OrbitEyes: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    var mood: BuddyMood = .quiet {
        didSet { if mood != oldValue { needsDisplay = true } }
    }

    init() {
        let scale = BuddyPet.side / Spacewalk.grid
        super.init(frame: NSRect(x: Spacewalk.eyeCenter.x * scale - 19, y: Spacewalk.eyeCenter.y * scale - 13,
                                 width: 38, height: 26))
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        Spacewalk(context: context).drawEyes(side: BuddyPet.side, expression: mood)
    }

    func play(_ event: BuddyPet.Reaction) {
        guard let layer else { return }
        let glance: CGFloat
        switch event {
        case .left, .welcome, .listen, .answer: glance = -2.8
        case .right: glance = 2.8
        case .reading: glance = Bool.random() ? 1.9 : -1.9
        }
        let long = event == .welcome || event == .reading
        let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
        let pose = layer.presentation()?.transform ?? CATransform3DIdentity
        let heights: [CGFloat] = [pose.m22, 1, 0.12, 0.12, 1]
        blink.values = heights
        blink.keyTimes = [0, 0.22, 0.48, 0.59, 1]
        blink.duration = 0.24
        let center = CAKeyframeAnimation(keyPath: "transform.translation.y")
        center.values = heights.map { layer.aroundCenter(CATransform3DMakeScale(1, $0, 1)).m42 }
        center.keyTimes = blink.keyTimes
        center.duration = blink.duration
        let gaze = CAKeyframeAnimation(keyPath: "transform.translation.x")
        gaze.values = long ? [pose.m41, 0, glance, glance, -glance * 0.68, -glance * 0.68, 0] : [pose.m41, glance, glance, 0]
        gaze.keyTimes = long ? [0, 0.09, 0.19, 0.43, 0.55, 0.8, 1] : [0, 0.2, 0.68, 1]
        gaze.duration = long ? 1.55 : 0.83
        gaze.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                                     count: (gaze.values?.count ?? 1) - 1)
        let group = CAAnimationGroup()
        let shouldBlink = mood != .sleepy && mood != .full && event != .listen
        group.animations = shouldBlink ? [blink, center, gaze] : [gaze]
        group.duration = gaze.duration
        layer.add(group, forKey: "orbit.gaze")
    }
}
#endif
