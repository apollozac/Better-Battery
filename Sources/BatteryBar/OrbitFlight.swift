#if !APP_STORE
import AppKit

/// NSDockTile has a drawing size, not a screen frame. Only take a hint from
/// a Dock interaction, never from the pointer when the bubble is dismissed.
struct OrbitDockAnchor: Equatable {
    let center: CGPoint
    let side: CGFloat
    let screen: CGRect
    let workArea: CGRect

    init?(click: CGPoint, screen: CGRect, workArea: CGRect) {
        guard screen.contains(click), workArea.width > 0, workArea.height > 0 else { return nil }
        let bottom = workArea.minY - screen.minY
        let left = workArea.minX - screen.minX
        let right = screen.maxX - workArea.maxX
        let inset = max(bottom, left, right)
        let offset = inset * 0.50
        if inset < 12 {
            // Auto-hidden Dock: use the click itself, only near a Dock edge.
            guard min(click.y - screen.minY, click.x - screen.minX, screen.maxX - click.x) <= 64
            else { return nil }
            center = click
        } else if bottom == inset, click.y <= workArea.minY + 16 {
            center = CGPoint(x: click.x, y: screen.minY + offset)
        } else if left == inset, click.x <= workArea.minX + 16 {
            center = CGPoint(x: screen.minX + offset, y: click.y)
        } else if right == inset, click.x >= workArea.maxX - 16 {
            center = CGPoint(x: screen.maxX - offset, y: click.y)
        } else {
            return nil
        }
        side = inset < 12 ? 34 : min(96, max(18, inset * 0.68))
        self.screen = screen
        self.workArea = workArea
    }

    @MainActor static func at(_ click: CGPoint) -> Self? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(click) }) else { return nil }
        return Self(click: click, screen: screen.frame, workArea: screen.visibleFrame)
    }

    @MainActor var display: NSScreen? {
        NSScreen.screens.first { $0.frame == screen && $0.visibleFrame == workArea }
    }
}

/// Geometry in AppKit screen coordinates. A short trip still gets a visible
/// lift, without swinging past the top of the screen on a longer trip.
struct OrbitRoute {
    let home: CGRect
    let destination: CGRect
    let lift: CGFloat
    let duration: CFTimeInterval

    init?(anchor: OrbitDockAnchor, pet: CGRect) {
        guard anchor.screen.contains(pet), pet.width > 0 else { return nil }
        home = CGRect(x: anchor.center.x - anchor.side/2, y: anchor.center.y - anchor.side/2,
                      width: anchor.side, height: anchor.side)
        destination = pet
        let distance = hypot(pet.midX - home.midX, pet.midY - home.midY)
        duration = 0.28 + min(0.14, distance / 5_000)
        lift = max(0, min(anchor.workArea.maxY - pet.height/2 - max(home.midY, pet.midY),
                          min(140, 36 + distance * 0.20)))
    }

    func center(_ t: CGFloat) -> CGPoint {
        CGPoint(x: home.midX + (destination.midX - home.midX) * t,
                y: home.midY + (destination.midY - home.midY) * t + 4 * t * (1 - t) * lift)
    }

    func scale(_ t: CGFloat) -> CGFloat {
        // Fit the face inside the connector, not over the entire Dock tile.
        let small = home.width / destination.width * (112 / 128) * OrbitDrawing.dockScale
        return small + (1 - small) * t * (2 - t)
    }

    var bounds: CGRect {
        let rect = home.union(destination).insetBy(dx: -65, dy: -65)
        return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + lift).integral
    }
}

/// Timing is independent of icon scale. Even if both endpoints have the
/// same diameter, or two events arrive in one frame, we can retrace the arc.
struct OrbitLeg {
    let start: CFTimeInterval
    let duration: CFTimeInterval
    let from: CGFloat
    let to: CGFloat

    init(home: Bool, previous: OrbitLeg?, now: CFTimeInterval, travel: CFTimeInterval) {
        start = now
        from = previous?.progress(at: now) ?? (home ? 1 : 0)
        to = home ? 0 : 1
        duration = max(0.075, travel * (home ? 0.88 : 1) * sqrt(abs(to - from)))
    }

    func progress(at time: CFTimeInterval) -> CGFloat {
        let t = max(0, min(1, (time - start) / duration))
        let eased = t * t * (3 - 2 * t)
        return from + (to - from) * eased
    }
}

/// A noninteractive carrier exists only for the duration of a handoff. A
/// single layered sprite travels over the Dock; the panel itself never
/// crosses the screen or displays text during flight.
@MainActor
final class OrbitFlight {
    private let carrier: NSPanel
    private let sprite = CALayer()
    private let housing = CALayer()
    private let route: OrbitRoute
    private var current: OrbitLeg?
    private var generation = 0

    init?(route: OrbitRoute, pet: BuddyPet) {
        guard let shell = pet.flightArtwork(housing: true),
              let expression = pet.flightArtwork(housing: false) else { return nil }
        self.route = route
        let window = NSPanel(contentRect: route.bounds, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        carrier = window
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.animationBehavior = .none
        window.level = .init(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let canvas = CALayer()
        window.contentView?.layer = canvas
        window.contentView?.wantsLayer = true
        sprite.bounds = pet.bounds
        housing.contents = shell
        housing.frame = pet.bounds
        sprite.addSublayer(housing)
        let face = CALayer()
        face.contents = expression
        face.frame = pet.bounds
        sprite.addSublayer(face)
        canvas.addSublayer(sprite)
    }

    func fly(home: Bool, completion: @escaping @MainActor () -> Void) {
        let leg = OrbitLeg(home: home, previous: current, now: CACurrentMediaTime(), travel: route.duration)
        current = leg
        generation += 1
        let token = generation
        let travel = CAKeyframeAnimation(keyPath: "position")
        let tilt = CAKeyframeAnimation(keyPath: "transform")
        let rim = CAKeyframeAnimation(keyPath: "opacity")
        var points = [NSValue]()
        var poses = [NSValue]()
        var opacity = [CGFloat]()
        let lean = min(1, max(-1, (route.destination.midX - route.home.midX) / 160))
        for i in 0...40 {
            let u = leg.progress(at: leg.start + leg.duration * Double(i) / 40)
            let p = route.center(u)
            points.append(NSValue(point: CGPoint(x: p.x - carrier.frame.minX, y: p.y - carrier.frame.minY)))
            let scale = route.scale(u)
            let bank = -lean * 0.12 * sin(.pi * u)
            poses.append(NSValue(caTransform3D: CATransform3DRotate(CATransform3DMakeScale(scale, scale, 1), bank, 0, 0, 1)))
            opacity.append(max(0, min(1, (u - 0.18) / 0.63)))
        }
        travel.values = points
        tilt.values = poses
        rim.values = opacity
        for animation in [travel, tilt, rim] {
            animation.duration = leg.duration
            animation.beginTime = leg.start
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                completion()
                self.cancel()
            }
        }
        sprite.position = points[40].pointValue
        sprite.transform = poses[40].caTransform3DValue
        housing.opacity = home ? 0 : 1
        sprite.add(travel, forKey: "flight")
        sprite.add(tilt, forKey: "tilt")
        housing.add(rim, forKey: "rim")
        carrier.orderFrontRegardless()
        CATransaction.commit()
    }

    func cancel() {
        generation += 1
        current = nil
        housing.removeAllAnimations()
        sprite.removeAllAnimations()
        carrier.orderOut(nil)
    }
}
#endif
