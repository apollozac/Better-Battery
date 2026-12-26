#if !APP_STORE
import AppKit

struct OrbitDrawing {
    static let dockScale: CGFloat = 0.59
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
        (0, color(0x929da7)), (0.20, color(0xffffff)), (0.48, color(0xcbd2d9)),
        (0.77, color(0x6b737d)), (1, color(0xc6cdd5))
    ])
    private static let night = gradient([
        (0, color(0x344044)), (0.55, color(0x1b2428)), (1, color(0x090e11))
    ])
    private static let glow = gradient([
        (0, color(0xffffff)), (0.24, color(0xf5fffc, 0.94)), (1, color(0xabffef, 0))
    ])
    private static let blush = gradient([
        (0, color(0xff8779, 0.82)), (0.4, color(0xff927b, 0.54)), (1, color(0xffaa8d, 0))
    ])
    private static let ink = color(0x0b2024)
    private static let eye = gradient([
        (0, color(0x050f17)), (0.65, ink), (1, color(0x25433e))
    ])

    // The same glass and emitter are used for the character and the tiny
    // light it leaves in the Dock. Expressions never change the power state.
    private struct Lamp {
        let glass: CGGradient
        let track: CGGradient
        let halo: CGGradient
        let accent: NSColor

        init(_ hot: Int, _ mid: Int, _ edge: Int, ink: Int) {
            glass = gradient([(0, color(0xf6fff7)), (0.40, color(hot)), (0.77, color(mid)), (1, color(edge))])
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
        linear(Self.rim, from: .init(x: 19, y: 3), to: .init(x: 88, y: 109))
        context.addEllipse(in: circle(50.2))
        context.clip()
        radial(Self.night, at: .init(x: 41, y: 26), radius: 87)
        context.setLineWidth(1)
        context.setStrokeColor(Self.color(0x93a9f7, 0.16))
        context.strokeEllipse(in: circle(49.5))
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
        context.setStrokeColor(Self.color(0x98b5ff, dock ? 0.28 : 0.23))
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
        spot(lamp.halo, x: 56, y: 56, width: 112, height: 112, alpha: 0.56)
        context.saveGState()
        defer { context.restoreGState() }
        context.addEllipse(in: circle(38.5))
        context.clip()
        radial(lamp.glass, at: center, radius: 38.5)
        // A single oblong reflection follows the one on the app icon.
        context.setFillColor(Self.color(0xffffff, 0.80))
        context.fillEllipse(in: CGRect(x: 37, y: 29, width: 26, height: 10))
        context.setStrokeColor(Self.color(0xffffff, 0.43))
        context.setLineWidth(1.5)
        context.setLineCap(.round)
        context.addArc(center: center, radius: 35, startAngle: 0.62, endAngle: 1.42, clockwise: false)
        context.strokePath()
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
                context.setLineWidth(3.6)
                context.setStrokeColor(Self.ink)
                context.move(to: .init(x: x - 5, y: 54))
                context.addQuadCurve(to: .init(x: x + 5, y: 54), control: .init(x: x, y: happy ? 43 : 62))
                context.strokePath()
            } else {
                let y: CGFloat = 53.5 + (x < 56 ? tilt : -tilt)
                let height: CGFloat = mood == .quiet ? 10 : 14
                let rect = CGRect(x: x - 3.65, y: y - height/2, width: 7.3, height: height)
                context.saveGState()
                context.addPath(CGPath(roundedRect: rect, cornerWidth: 3.65, cornerHeight: 3.65, transform: nil))
                context.clip()
                linear(Self.eye, from: .init(x: x, y: rect.minY), to: .init(x: x, y: rect.maxY))
                context.restoreGState()
            }
        }
    }

    func drawFace(_ mood: BuddyMood) {
        let dreamy = mood == .sleepy
        let happy = mood == .full
        context.setLineCap(.round)
        for x: CGFloat in [37, 76] {
            spot(Self.blush, x: x, y: 64, width: 16, height: 9)
        }
        if dreamy || mood == .curious {
            context.setFillColor(Self.ink)
            context.fillEllipse(in: .init(x: 54, y: 62, width: 5, height: 6))
        } else {
            context.setStrokeColor(Self.ink)
            context.setLineWidth(3.0)
            context.move(to: .init(x: 51, y: 64))
            context.addQuadCurve(to: .init(x: 62, y: 64), control: .init(x: 56.5, y: happy ? 74 : 71.5))
            context.strokePath()
        }
    }
}
#endif
