#if !APP_STORE
import AppKit
import ImageIO

/// All surfaces share one illustration and one registration grid (top down).
/// The baked-in visor and tether light are covered by live instruments.
struct Spacewalk {
    let context: CGContext
    static let dockSide: CGFloat = 110
    static let grid: CGFloat = 1254
    static let visor = CGPoint(x: 517, y: 415)
    static let eyeCenter = CGPoint(x: 536, y: 406)
    static let elbow = CGPoint(x: 320, y: 751)

    // Decode lazily, once per process. Even at 2x the suit is only 264 px
    // across. Keep a little extra detail for the tighter helmet crop.
    static let suit: CGImage? = {
        let bundle = Bundle.main
        var url = bundle.url(forResource: "Spacewalk", withExtension: "png")
        if bundle.bundleIdentifier == "com.local.BatteryBar.BatteryBuddy" {
            url = bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/Spacewalk.png")
        }
        #if DEBUG
        if url == nil && bundle.bundleIdentifier != "com.local.BatteryBar" {
            url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/Spacewalk.png")
        }
        #endif
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                      kCGImageSourceThumbnailMaxPixelSize: 628,
                                      kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }()

    private static let canvas = CGRect(x: 0, y: 0, width: grid, height: grid)

    private func paint(_ suit: CGImage) {
        context.saveGState()
        context.translateBy(x: 0, y: Self.grid)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(suit, in: Self.canvas)
        context.restoreGState()
    }

    // The cuts follow the ribbing. The outer sleeve overlaps the fixed part
    // of the elbow so the joint stays closed as the mitten rotates.
    private static func sleeve(left: Bool, overlap: Bool) -> CGPath {
        let path = CGMutablePath()
        let offset: CGFloat = overlap ? 40 : 0
        if left {
            path.addLines(between: [.init(x: 55, y: 825), .init(x: 55, y: 624),
                                    .init(x: 242, y: 624), .init(x: 270, y: 676),
                                    .init(x: 270 + offset, y: 687)])
            path.addCurve(to: CGPoint(x: 272 + offset, y: 818),
                          control1: .init(x: 320 + offset, y: 699), control2: .init(x: 316 + offset, y: 808))
        } else {
            path.addLines(between: [.init(x: 994, y: 604), .init(x: 994, y: 420),
                                    .init(x: 842, y: 420), .init(x: 791, y: 513),
                                    .init(x: 794 - offset, y: 533 + offset * 0.7)])
            path.addCurve(to: .init(x: 869 - offset, y: 649 + offset * 0.7),
                          control1: .init(x: 848 - offset, y: 517 + offset * 0.7),
                          control2: .init(x: 900 - offset, y: 611 + offset * 0.7))
        }
        path.closeSubpath()
        return path
    }

    private func arm(_ suit: CGImage, left: Bool, angle: CGFloat) {
        context.saveGState()
        let pivot = left ? Self.elbow : CGPoint(x: 809, y: 603)
        context.translateBy(x: pivot.x, y: pivot.y)
        context.rotate(by: angle)
        context.translateBy(x: -pivot.x, y: -pivot.y)
        context.addPath(Self.sleeve(left: left, overlap: true))
        context.clip()
        paint(suit)
        context.restoreGState()
    }

    private func body(_ suit: CGImage, sleepy: Bool, separateHand: Bool) {
        context.saveGState()
        if sleepy || separateHand {
            context.addRect(Self.canvas)
            context.addPath(Self.sleeve(left: true, overlap: false))
            if sleepy { context.addPath(Self.sleeve(left: false, overlap: false)) }
            context.clip(using: .evenOdd)
        }
        paint(suit)
        context.restoreGState()
        if sleepy {
            arm(suit, left: true, angle: -0.52)
            arm(suit, left: false, angle: 0.75)
        }
    }

    private func tether(_ mood: BuddyMood) {
        // Paint over the illustrated green LED even when disconnected.
        let center = CGPoint(x: 1074, y: 683)
        let socket = NSColor(srgbRed: 0.55, green: 0.55, blue: 0.57, alpha: 1)
        let light: NSColor
        switch mood {
        case .charging: light = NSColor(srgbRed: 1, green: 0.56, blue: 0.02, alpha: 1)
        case .full: light = NSColor(srgbRed: 0.04, green: 1, blue: 0.36, alpha: 1)
        default: light = socket
        }
        let core = mood == .charging || mood == .full ? NSColor.white : NSColor.darkGray
        let colors = [core, core, light, socket, socket.withAlphaComponent(0)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: colors.map(\.cgColor) as CFArray,
                                  locations: [0, 0.19, 0.37, 0.78, 1])!
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: 28, options: [])
    }

    private func alignFace() {
        context.translateBy(x: Self.eyeCenter.x, y: Self.eyeCenter.y)
        context.rotate(by: -0.15)
        context.scaleBy(x: 5.72, y: 5.72)
        context.translateBy(x: -56.5, y: -53.5)
    }

    func drawHand(side: CGFloat) {
        guard let suit = Self.suit else { return }
        context.saveGState()
        context.scaleBy(x: side / Self.grid, y: side / Self.grid)
        arm(suit, left: true, angle: 0)
        context.restoreGState()
    }

    func drawEyes(side: CGFloat, expression: BuddyMood) {
        context.saveGState()
        context.scaleBy(x: side / Self.grid, y: side / Self.grid)
        alignFace()
        OrbitDrawing(context: context).drawEyes(expression)
        context.restoreGState()
    }

    private func alignVisor() {
        context.translateBy(x: Self.visor.x, y: Self.visor.y)
        context.scaleBy(x: 5, y: 5)
        context.translateBy(x: -56, y: -56)
    }

    func draw(side: CGFloat, level: Int?, plugged: Bool, mood: BuddyMood,
              expression: BuddyMood, separateLayers: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: side / Self.grid, y: side / Self.grid)
        if let suit = Self.suit {
            body(suit, sleepy: mood == .sleepy, separateHand: separateLayers)
            tether(mood)
        }
        let art = OrbitDrawing(context: context)
        context.saveGState()
        alignVisor()
        art.drawHousing()
        art.drawCharge(level, plugged: plugged, mood: mood)
        art.drawLamp(mood)
        context.restoreGState()
        alignFace()
        art.drawFace(expression)
        if !separateLayers { art.drawEyes(expression) }
    }

    // At 18pt, crop to the helmet and omit the redundant meter. Keep the
    // expression legible even on a non-Retina menu bar.
    func drawPortrait(side: CGFloat, mood: BuddyMood) {
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: side / 760, y: side / 760)
        context.translateBy(x: -93, y: 12)
        if let suit = Self.suit {
            let helmet = CGMutablePath()
            helmet.addEllipse(in: CGRect(x: 122, y: 70, width: 703, height: 628))
            helmet.addRect(CGRect(x: 165, y: 10, width: 150, height: 180))
            context.saveGState()
            context.addPath(helmet)
            context.clip()
            paint(suit)
            context.restoreGState()
        }
        alignVisor()
        let art = OrbitDrawing(context: context)
        art.drawSocket()
        context.translateBy(x: 56, y: 56)
        context.scaleBy(x: 1.25, y: 1.25)
        context.translateBy(x: -56, y: -56)
        art.drawLamp(mood)
        art.drawCompactFace(mood)
    }
}
#endif
