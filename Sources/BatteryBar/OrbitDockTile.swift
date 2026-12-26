#if !APP_STORE
import AppKit

/// A Dock-only rendition. Never replaces the bundle icon or starts a timer.
@MainActor
final class OrbitDockTile: NSView {
    private var state: BuddyDockState?
    var isAway: Bool { state?.away == true }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
        autoresizingMask = [.width, .height]
        setAccessibilityLabel("Battery Buddy")
    }

    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func update(_ next: BuddyDockState) -> Bool {
        guard next != state else { return false }
        state = next
        setAccessibilityValue(next.status)
        needsDisplay = true
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let state, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let side = min(bounds.width, bounds.height)
        context.translateBy(x: bounds.midX - side/2, y: bounds.midY - side/2)
        context.scaleBy(x: side / 128, y: side / 128)

        // Keep the tile dark in both appearances. A fine rim separates it
        // from a dark Dock without competing with the charge ring.
        let frame = NSRect(x: 12.5, y: 12.5, width: 103, height: 103)
        let base = NSBezierPath(roundedRect: frame, xRadius: 25, yRadius: 25)
        let graphite = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.24, alpha: 1)
        let midnight = NSColor(srgbRed: 0.065, green: 0.08, blue: 0.125, alpha: 1)
        let ink = NSColor(srgbRed: 0.025, green: 0.03, blue: 0.06, alpha: 1)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -2), blur: 3,
                          color: NSColor.black.withAlphaComponent(0.32).cgColor)
        ink.setFill()
        base.fill()
        context.restoreGState()
        NSGradient(colors: [graphite, midnight, ink])?.draw(in: base, angle: 75)
        base.lineWidth = 1.25
        NSColor.white.withAlphaComponent(0.18).setStroke()
        base.stroke()

        // The connector is B.B.'s charging cradle. The angle, materials and
        // cable come from AppIcon.icon; the head makes extra room for the face.
        context.saveGState()
        base.addClip()
        context.translateBy(x: 64, y: 64)
        context.rotate(by: .pi * 35 / 180)
        context.scaleBy(x: 0.91, y: 0.91)
        drawConnector()
        context.restoreGState()

        context.translateBy(x: 64, y: 64)
        if isAway {
            // Leave the original little light in the socket during a flight.
            context.scaleBy(x: 0.265, y: 0.265)
        } else {
            context.scaleBy(x: OrbitDrawing.dockScale, y: OrbitDrawing.dockScale)
        }
        context.translateBy(x: -56, y: -56)
        let art = OrbitDrawing(context: context)
        art.drawSocket()
        art.drawCharge(state.level, plugged: state.plugged, mood: state.mood, dock: true)
        art.drawLamp(state.mood)
        guard !isAway else { return }
        // The character stays upright even though the cable is at 35°.
        context.translateBy(x: 56, y: 58)
        context.scaleBy(x: 1.37, y: 1.37)
        context.translateBy(x: -56.5, y: -58)
        art.drawFace(state.mood)
        art.drawEyes(state.mood)
    }

    private func drawConnector() {
        func gray(_ value: CGFloat) -> NSColor { .init(white: value, alpha: 1) }
        func surface(_ rect: NSRect, radius: CGFloat, stops: [CGFloat], angle: CGFloat, edge: CGFloat = 0) {
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            NSGradient(colors: stops.map(gray))?.draw(in: path, angle: angle)
            if edge > 0 {
                path.lineWidth = edge
                gray(0.055).setStroke()
                path.stroke()
            }
        }
        surface(.init(x: -80, y: -100, width: 160, height: 64), radius: 0,
                stops: [0.29, 0.16, 0.11], angle: 90, edge: 2)
        surface(.init(x: -10, y: 30, width: 20, height: 75), radius: 1,
                stops: [0.64, 0.98, 1, 0.94, 0.79], angle: 0)
        surface(.init(x: -14, y: 24, width: 28, height: 21), radius: 3,
                stops: [0.66, 0.97, 1, 0.87], angle: 0, edge: 1)
        surface(.init(x: -36, y: -39, width: 72, height: 14), radius: 4,
                stops: [0.53, 0.98, 0.87, 0.6], angle: 0, edge: 2)
        gray(0.08).setFill()
        NSRect(x: -36, y: -36, width: 72, height: 2).fill()
        surface(.init(x: -44, y: -32, width: 88, height: 66), radius: 11,
                stops: [1, 0.76, 0.31], angle: 85, edge: 2)
        let face = NSBezierPath(roundedRect: .init(x: -42.5, y: -30.5, width: 85, height: 61),
                                xRadius: 9.5, yRadius: 9.5)
        NSGradient(colors: [gray(0.70), gray(1), NSColor(srgbRed: 0.81, green: 0.84, blue: 0.87, alpha: 1),
                            NSColor(srgbRed: 0.53, green: 0.57, blue: 0.62, alpha: 1)])?.draw(in: face, angle: 32)
        NSColor.white.withAlphaComponent(0.35).setStroke()
        face.stroke()
    }
}
#endif
