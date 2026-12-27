#if !APP_STORE
import AppKit

struct OrbitDrawing {
    let context: CGContext
    private let center = CGPoint(x: 56, y: 56)
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: rgb, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }

    private static let rim = gradient([
        (0, color(0x546171)), (0.14, color(0xf8fcff)), (0.24, color(0xdbe8f1)),
        (0.47, color(0x7d8b9a)), (0.62, color(0x414b58)),
        (0.83, color(0xe4edf4)), (1, color(0x788391))
    ])
    private static let night = gradient([
        (0, color(0x4f5c65)), (0.32, color(0x202a34)), (0.78, color(0x08121c)), (1, color(0x151e27))
    ])
    private static let dome = gradient([
        (0, color(0xffffff, 0.33)), (0.55, color(0xffffff, 0.08)), (1, color(0xffffff, 0))
    ])
    private static let glint = gradient([
        (0, color(0xffffff, 0.98)), (0.55, color(0xffffff, 0.88)), (1, color(0xffffff, 0.04))
    ])
    private static let edgeLight = gradient([
        (0, color(0xffffff, 0)), (0.8, color(0xffffff, 0)),
        (0.95, color(0xffffff, 0.25)), (1, color(0xffffff, 0.03))
    ])
    private static let glow = gradient([
        (0, color(0xffffff)), (0.24, color(0xf5fffc, 0.94)), (1, color(0xabffef, 0))
    ])
    private static let blush = gradient([
        (0, color(0xff7768, 0.88)), (0.44, color(0xff8976, 0.58)), (1, color(0xff9b82, 0))
    ])
    private static let ink = color(0x0b2024)
    private static let eye = gradient([
        (0, color(0x21394b)), (0.35, color(0x030d18)), (0.74, ink), (1, color(0x345260))
    ])

    // The same glass and emitter are used for the character and the tiny
    // light it leaves in the Dock. Expressions never change the power state.
    private struct Lamp {
        let glass: CGGradient
        let track: CGGradient
        let halo: CGGradient
        let accent: NSColor

        init(_ hot: Int, _ mid: Int, _ edge: Int, ink: Int) {
            glass = gradient([(0, color(0xfffffa)), (0.34, color(hot)), (0.63, color(mid)),
                              (0.9, color(edge)), (1, color(ink))])
            track = gradient([(0, color(0xffffff)), (0.40, color(hot)), (1, color(mid))])
            halo = gradient([(0, color(mid, 0.8)), (0.66, color(mid, 0.42)), (1, color(mid, 0))])
            // The lit glass reads well on graphite; white paper needs a deeper shade.
            accent = NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor(cgColor: color(dark ? mid : ink))!
            }
        }

        static let green = Lamp(0xa0ffb0, 0x3cff87, 0x00bd58, ink: 0x006038)
        static let amber = Lamp(0xffec9d, 0xffb242, 0xe87e07, ink: 0x804400)
        static let low = Lamp(0xffd3b2, 0xff9369, 0xe95d47, ink: 0xa32d20)
        static let idle = Lamp(0xc5f6ff, 0x86dcff, 0x4ca3d8, ink: 0x075781)

        static func forMood(_ mood: BuddyMood) -> Lamp {
            switch mood {
            case .charging: amber
            case .sleepy: low
            case .quiet: idle
            default: green
            }
        }
    }

    static func accent(for mood: BuddyMood) -> NSColor { Lamp.forMood(mood).accent }

    // The menu already shows the exact charge. At 18 pt, use that space for
    // larger features instead of shrinking the ring, plug and meter into it.
    @MainActor private static var menuPortraits: [BuddyMood: NSImage] = [:]

    @MainActor static func menuPortrait(for mood: BuddyMood) -> NSImage {
        if let portrait = menuPortraits[mood] { return portrait }
        let portrait = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            Spacewalk(context: context).drawPortrait(side: rect.width, mood: mood)
            return true
        }
        menuPortraits[mood] = portrait
        return portrait
    }

    func drawCompactFace(_ mood: BuddyMood) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: 56, y: 58)
        context.scaleBy(x: 1.37, y: 1.37)
        context.translateBy(x: -56.5, y: -58)
        drawFace(mood)
        drawEyes(mood)
    }

    private func circle(_ radius: CGFloat) -> CGRect {
        CGRect(x: 56 - radius, y: 56 - radius, width: 2 * radius, height: 2 * radius)
    }

    private func linear(_ gradient: CGGradient, from: CGPoint, to: CGPoint) {
        context.drawLinearGradient(gradient, start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func radial(_ gradient: CGGradient, at point: CGPoint, radius: CGFloat) {
        context.drawRadialGradient(gradient, startCenter: point, startRadius: 0, endCenter: point,
                                   endRadius: radius, options: [.drawsAfterEndLocation])
    }

    private func spot(_ gradient: CGGradient, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, alpha: CGFloat = 1) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: width / 2, y: height / 2)
        context.setAlpha(alpha)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        context.restoreGState()
    }

    func drawHousing() {
        // One continuous opaque surface: no gaps for underlying text, even
        // when the level is zero or a reading is temporarily unavailable.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3.5, color: Self.color(0x080d15, 0.6))
        context.setFillColor(Self.color(0x10152a))
        context.fillEllipse(in: circle(52.8))
        context.restoreGState()
        context.saveGState()
        context.addEllipse(in: circle(52.8))
        context.clip()
        linear(Self.rim, from: .init(x: 29, y: 10), to: .init(x: 83, y: 102))
        context.setLineWidth(0.9)
        context.setStrokeColor(Self.color(0x071421, 0.75))
        context.strokeEllipse(in: circle(52.4))
        context.addEllipse(in: circle(50.2))
        context.clip()
        radial(Self.night, at: .init(x: 31, y: 13), radius: 96)
        context.setLineWidth(1.3)
        context.setStrokeColor(Self.color(0x040812, 0.68))
        context.strokeEllipse(in: circle(49.6))
        context.setLineWidth(0.7)
        context.setStrokeColor(Self.color(0xd8f4ff, 0.32))
        context.strokeEllipse(in: circle(40.2))
        context.restoreGState()
    }

    func drawCharge(_ percentage: Int?, plugged: Bool, mood: BuddyMood, dock: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        let gap: CGFloat = plugged ? 0.20 : 0
        let start = plugged ? gap : -.pi / 2
        let sweep = 2 * (CGFloat.pi - gap)
        let radius = 45.7
        context.setStrokeColor(Self.color(0x020713, 0.74))
        context.setLineWidth(dock ? 6.5 : 5)
        context.addArc(center: center, radius: radius, startAngle: start, endAngle: start + sweep, clockwise: false)
        context.strokePath()
        context.setStrokeColor(Self.color(0xb4d5ed, dock ? 0.31 : 0.23))
        context.setLineWidth(dock ? 4 : 2.6)
        context.addArc(center: center, radius: radius, startAngle: start, endAngle: start + sweep, clockwise: false)
        context.strokePath()
        if mood == .charging {
            context.setFillColor(Self.color(0xd8edff))
            context.addLines(between: [.init(x: 103, y: 49), .init(x: 97.4, y: 57), .init(x: 101, y: 57),
                                       .init(x: 99.7, y: 63), .init(x: 105.6, y: 55), .init(x: 102, y: 55)])
            context.fillPath()
        } else if plugged {
            context.setStrokeColor(Self.color(0xd8edff))
            context.setLineWidth(1.6)
            for x: CGFloat in [99.7, 103.7] {
                context.move(to: .init(x: x, y: 50.5))
                context.addLine(to: .init(x: x, y: 54))
            }
            context.move(to: .init(x: 101.7, y: 58))
            context.addLine(to: .init(x: 101.7, y: 61.5))
            context.strokePath()
            context.setFillColor(Self.color(0xd8edff))
            context.addPath(CGPath(roundedRect: .init(x: 98.1, y: 53.3, width: 7.2, height: 5.8),
                                   cornerWidth: 2, cornerHeight: 2, transform: nil))
            context.fillPath()
        }
        guard let percentage, percentage > 0 else { return }
        let end = start + sweep * CGFloat(min(percentage, 100)) / 100
        context.saveGState()
        context.setLineWidth(dock ? 5.3 : 3.5)
        context.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        context.replacePathWithStrokedPath()
        context.clip()
        let charge = Lamp.forMood(mood).track
        linear(charge, from: .init(x: 20, y: 13), to: .init(x: 87, y: 100))
        context.restoreGState()
        if percentage < 100 {
            let x = center.x + cos(end) * radius, y = center.y + sin(end) * radius
            spot(Self.glow, x: x, y: y, width: 13, height: 13)
            context.setFillColor(Self.color(0xffffff))
            context.fillEllipse(in: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
        }
    }

    func drawSocket() {
        context.saveGState()
        context.setShadow(offset: .zero, blur: 5, color: Self.color(0x030615, 0.55))
        context.setFillColor(Self.color(0x0a1422))
        context.fillEllipse(in: circle(51.5))
        context.restoreGState()
    }

    func drawLamp(_ mood: BuddyMood) {
        let lamp = Lamp.forMood(mood)
        spot(lamp.halo, x: 56, y: 56, width: 107, height: 107, alpha: 0.48)
        context.saveGState()
        defer { context.restoreGState() }
        context.addEllipse(in: circle(38.5))
        context.clip()
        // Offset the emitter under the lens; the darker lip stays concentric.
        context.drawRadialGradient(lamp.glass, startCenter: .init(x: 53, y: 61), startRadius: 0,
                                   endCenter: center, endRadius: 39, options: [.drawsAfterEndLocation])
        radial(Self.edgeLight, at: center, radius: 38.5)
        context.saveGState()
        context.addEllipse(in: .init(x: 22, y: 19, width: 68, height: 48))
        context.clip()
        linear(Self.dome, from: .init(x: 44, y: 21), to: .init(x: 53, y: 64))
        context.restoreGState()
        // A softbox reflection, a pin light and a thin reflected crescent.
        context.saveGState()
        context.translateBy(x: 45, y: 31)
        context.rotate(by: -0.28)
        context.addEllipse(in: .init(x: -13, y: -4.7, width: 26, height: 9.4))
        context.clip()
        linear(Self.glint, from: .init(x: -6, y: -3), to: .init(x: 7, y: 6))
        context.restoreGState()
        context.setFillColor(Self.color(0xffffff, 0.87))
        context.fillEllipse(in: .init(x: 28, y: 38, width: 4, height: 4))
        context.move(to: .init(x: 54, y: 89))
        context.addCurve(to: .init(x: 89, y: 57), control1: .init(x: 75, y: 92), control2: .init(x: 89, y: 73))
        context.addCurve(to: .init(x: 54, y: 89), control1: .init(x: 85, y: 76), control2: .init(x: 69, y: 86))
        context.clip()
        context.setAlpha(0.74)
        linear(Self.glint, from: .init(x: 84, y: 81), to: .init(x: 58, y: 61))
    }

    func drawEyes(_ mood: BuddyMood) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        let dreamy = mood == .sleepy
        let happy = mood == .full
        let curious = mood == .curious
        let tilt: CGFloat = curious ? -2.5 : 0
        for x: CGFloat in [45, 68] {
            if mood == .inspired && x > 56 {
                // A single four-point glint for Tips, inside the existing eye
                // layer so it follows the same blink and glance as the face.
                let y: CGFloat = 53
                spot(Self.glow, x: x, y: y, width: 26, height: 30, alpha: 0.65)
                context.setFillColor(Self.ink)
                context.move(to: CGPoint(x: x, y: y - 9))
                for (dx, dy): (CGFloat, CGFloat) in [(7, 0), (0, 9), (-7, 0), (0, -9)] {
                    context.addQuadCurve(to: CGPoint(x: x + dx, y: y + dy),
                                         control: CGPoint(x: x + dx * 0.26 + dy * 0.18,
                                                          y: y + dy * 0.23 - dx * 0.30))
                }
                context.fillPath()
            } else if dreamy || happy {
                context.setLineWidth(3.9)
                context.setStrokeColor(Self.ink)
                context.move(to: .init(x: x - 5, y: 54))
                context.addQuadCurve(to: .init(x: x + 5, y: 54), control: .init(x: x, y: happy ? 43 : 62))
                context.strokePath()
            } else {
                let y: CGFloat = 53.5 + (x < 56 ? tilt : -tilt)
                let height: CGFloat = mood == .quiet ? 10.5 : 14.5
                let rect = CGRect(x: x - 4.15, y: y - height / 2, width: 8.3, height: height)
                let eye = CGPath(roundedRect: rect, cornerWidth: 4.15, cornerHeight: 4.15, transform: nil)
                context.saveGState()
                context.addPath(eye)
                context.clip()
                linear(Self.eye, from: .init(x: x, y: rect.minY), to: .init(x: x, y: rect.maxY))
                context.setFillColor(Self.color(0xffffff, 0.95))
                context.fillEllipse(in: .init(x: x - 2.65, y: rect.minY + 1.45, width: 2.9, height: 2.9))
                context.setFillColor(Self.color(0xadf5ff, 0.6))
                context.fillEllipse(in: .init(x: x + 0.95, y: rect.maxY - 3.2, width: 1.55, height: 1.55))
                context.restoreGState()
            }
        }
    }

    func drawFace(_ mood: BuddyMood) {
        context.saveGState()
        defer { context.restoreGState() }
        let dreamy = mood == .sleepy
        let happy = mood == .full
        context.setLineCap(.round)
        for x: CGFloat in [37, 76] {
            spot(Self.blush, x: x, y: 64, width: 17, height: 10)
            context.setFillColor(Self.color(0xfff4e2, 0.62))
            context.fillEllipse(in: .init(x: x - 3, y: 62, width: 3, height: 1.5))
        }
        if dreamy || mood == .curious {
            context.setFillColor(Self.ink)
            context.fillEllipse(in: .init(x: 54, y: 62, width: 5, height: 6))
        } else if happy || mood == .charging {
            // The smile opens slightly while charging, then broadens at full.
            let half: CGFloat = happy ? 7 : 5.5
            let chin: CGFloat = happy ? 74 : 72
            context.move(to: .init(x: 56.5 - half, y: 62))
            context.addQuadCurve(to: .init(x: 56.5 + half, y: 62), control: .init(x: 56.5, y: 64.5))
            context.addCurve(to: .init(x: 56.5 - half, y: 62), control1: .init(x: 56.5 + half, y: chin),
                             control2: .init(x: 56.5 - half, y: chin))
            context.clip()
            context.setFillColor(Self.ink)
            context.fill(context.boundingBoxOfClipPath)
            context.setFillColor(Self.color(0xff927b))
            context.fillEllipse(in: .init(x: 51.5, y: happy ? 67 : 66, width: 10, height: 7))
        } else {
            context.setStrokeColor(Self.ink)
            context.setLineWidth(3.3)
            context.move(to: .init(x: 51, y: 64))
            context.addQuadCurve(to: .init(x: 62, y: 64), control: .init(x: 56.5, y: 71.5))
            context.strokePath()
        }
    }
}
#endif
