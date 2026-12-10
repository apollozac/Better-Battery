import AppKit

extension BatteryContrastMode {
    func resolve(increaseContrast: Bool, differentiateWithoutColor: Bool) -> Bool {
        switch self {
        case .off: false
        case .on: true
        case .followSystem: increaseContrast || differentiateWithoutColor
        }
    }

    @MainActor var isEnabled: Bool {
        guard self == .followSystem else { return self == .on }
        let workspace = NSWorkspace.shared
        return resolve(increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
                       differentiateWithoutColor: workspace.accessibilityDisplayShouldDifferentiateWithoutColor)
    }
}

enum BatteryIconRenderer {
    static let symbolPointSize: CGFloat = 18
    static let chargingImageSize = NSSize(width: 31, height: 15)
    private static let chargingFillMaximumWidth: CGFloat = 18

    enum PowerIndicator: Equatable {
        case none, bolt, plug
    }

    enum Tint: Equatable {
        case red, yellow, green

        var color: NSColor {
            switch self {
            case .red: .systemRed
            case .yellow: .systemYellow
            case .green: .systemGreen
            }
        }
    }

    static func image(
        percentage: Int,
        isConnectedToPower: Bool,
        chargingIconStyle: ChargingIconStyle,
        batteryDesign: BatteryDesign,
        isReversed: Bool = false,
        colorStyle: BatteryColorStyle = .off,
        isCharging: Bool = true,
        isFullyCharged: Bool = false,
        highContrast: Bool = false
    ) -> NSImage {
        let source = monochromeImage(
            percentage: percentage,
            isConnectedToPower: isConnectedToPower,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged,
            chargingIconStyle: chargingIconStyle,
            batteryDesign: batteryDesign,
            isReversed: isReversed,
            highContrast: highContrast
        )
        guard let tint = tint(
            percentage: percentage,
            isConnectedToPower: isConnectedToPower,
            colorStyle: colorStyle,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged
        ) else { return source }

        // Tint the existing alpha mask, preserving all fill, tip, and indicator
        // geometry. A transparency layer prevents tinting the menu background.
        let image = NSImage(size: source.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current else { return false }
            NSGraphicsContext.saveGraphicsState()
            context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            source.draw(in: rect)
            tint.color.setFill()
            rect.fill(using: .sourceIn)
            context.cgContext.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = source.accessibilityDescription
        return image
    }

    static func tint(
        percentage: Int,
        isConnectedToPower: Bool,
        colorStyle: BatteryColorStyle,
        isCharging: Bool = false,
        isFullyCharged: Bool = false
    ) -> Tint? {
        guard colorStyle != .off else { return nil }
        if colorStyle == .batteryStatus, isConnectedToPower, isCharging || isFullyCharged {
            return .green
        }
        guard !isConnectedToPower else { return nil }
        switch min(max(percentage, 0), 100) {
        case ...10: return .red
        case ...20: return .yellow
        default: return nil
        }
    }

    private static func monochromeImage(
        percentage: Int,
        isConnectedToPower: Bool,
        isCharging: Bool,
        isFullyCharged: Bool,
        chargingIconStyle: ChargingIconStyle,
        batteryDesign: BatteryDesign,
        isReversed: Bool,
        highContrast: Bool
    ) -> NSImage {
        let clampedPercentage = min(max(percentage, 0), 100)
        let powerIndicator = Self.powerIndicator(
            isConnectedToPower: isConnectedToPower,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged
        )
        let stateDescription: String
        switch powerIndicator {
        case .none: stateDescription = L10n.tr("On Battery")
        case .bolt: stateDescription = L10n.tr("Charging")
        case .plug: stateDescription = isFullyCharged ? L10n.tr("Fully Charged") : L10n.tr("Power Adapter")
        }
        let description = L10n.tr("%d%% — %@", clampedPercentage, stateDescription)

        if highContrast {
            let fill = powerIndicator == .bolt && chargingIconStyle == .original ? 100 : clampedPercentage
            return highContrastImage(percentage: fill, design: batteryDesign, powerIndicator: powerIndicator,
                                     description: description, isReversed: isReversed)
        }

        if batteryDesign == .modern {
            let displayedPercentage = powerIndicator == .bolt
                && chargingIconStyle == .original
                ? 100
                : clampedPercentage
            return modernImage(
                percentage: displayedPercentage,
                powerIndicator: powerIndicator,
                accessibilityDescription: description,
                isReversed: isReversed
            )
        }

        // The system's full-battery symbol includes the bolt in the same image.
        // Use separate body and indicator paths for plugs and reversed icons so
        // the power glyph is always upright, independently of body direction.
        if powerIndicator == .plug || (powerIndicator == .bolt && (chargingIconStyle == .percentageFill || isReversed)) {
            return chargingImage(
                percentage: powerIndicator == .bolt && chargingIconStyle == .original ? 100 : clampedPercentage,
                powerIndicator: powerIndicator,
                accessibilityDescription: description,
                isReversed: isReversed
            )
        }

        let systemSymbolName = powerIndicator == .bolt
            ? "battery.100percent.bolt"
            : symbolName(percentage: clampedPercentage)
        if let image = configuredSystemImage(
            named: systemSymbolName,
            accessibilityDescription: description
        ) {
            return isReversed ? horizontallyReversedImage(image) : image
        }

        let fallback = fallbackImage(percentage: clampedPercentage)
        fallback.accessibilityDescription = description
        return isReversed ? horizontallyReversedImage(fallback) : fallback
    }

    static func symbolName(
        percentage: Int
    ) -> String {
        let clampedPercentage = min(max(percentage, 0), 100)
        switch clampedPercentage {
        case 88...:
            return "battery.100percent"
        case 63...:
            return "battery.75percent"
        case 38...:
            return "battery.50percent"
        case 13...:
            return "battery.25percent"
        default:
            return "battery.0percent"
        }
    }

    static func powerIndicator(
        isConnectedToPower: Bool,
        isCharging: Bool,
        isFullyCharged: Bool = false
    ) -> PowerIndicator {
        guard isConnectedToPower else { return .none }
        // The live charging flag is authoritative, including transitions at
        // full charge, so the glyph agrees with the snapshot's status text.
        return isCharging ? .bolt : .plug
    }

    static func showsPowerBolt(
        isConnectedToPower: Bool,
        isCharging: Bool = true,
        isFullyCharged: Bool = false
    ) -> Bool {
        powerIndicator(isConnectedToPower: isConnectedToPower, isCharging: isCharging, isFullyCharged: isFullyCharged) == .bolt
    }

    static func chargingFillWidth(percentage: Int) -> CGFloat {
        let clampedPercentage = min(max(percentage, 0), 100)
        return chargingFillMaximumWidth * CGFloat(clampedPercentage) / 100
    }

    static func modernFillWidth(percentage: Int, bodyWidth: CGFloat = 23) -> CGFloat {
        let clampedPercentage = min(max(percentage, 0), 100)
        let rawWidth = bodyWidth * CGFloat(clampedPercentage) / 100
        return (rawWidth * 2).rounded() / 2
    }

    /// Keep the case visible even at zero, but let the background show through
    /// empty cells. Shape and negative space carry the level without hue.
    private static func highContrastImage(percentage: Int, design: BatteryDesign, powerIndicator: PowerIndicator,
                                          description: String, isReversed: Bool) -> NSImage {
        let size = chargingImageSize
        let modern = design == .modern
        let body = NSRect(x: 1.5, y: 1.5, width: modern ? 23 : 23.5, height: 12)
        let radius: CGFloat = modern ? 4 : 3.45
        let rim: CGFloat = modern ? 1 : 1.5
        let interior = body.insetBy(dx: rim, dy: rim)
        let image = NSImage(size: size, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            if isReversed { horizontalReflection(width: size.width).concat() }
            let shell = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
            shell.windingRule = .evenOdd
            shell.append(NSBezierPath(roundedRect: interior, xRadius: radius - rim, yRadius: radius - rim))
            NSColor.black.setFill()
            shell.fill()

            if percentage > 0 {
                // Keep a small gutter so even a one-percent sliver doesn't
                // disappear into the rim. Distinguish 99% from 100% as well.
                let cell = interior.insetBy(dx: 1, dy: 1)
                let width = percentage == 100 ? cell.width :
                    min(cell.width - 1, max(1, (cell.width * CGFloat(percentage) / 100 * 2).rounded() / 2))
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: NSRect(x: cell.minX, y: cell.minY, width: width, height: cell.height)).addClip()
                let corner = max(0.5, radius - rim - 1)
                NSBezierPath(roundedRect: cell, xRadius: corner, yRadius: corner).fill()
                NSGraphicsContext.restoreGraphicsState()
            }

            let cap = NSRect(x: 25.5, y: 5.5, width: modern ? 1.5 : 2.1, height: 4)
            NSBezierPath(roundedRect: cap, xRadius: cap.width / 2, yRadius: cap.width / 2).fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            if isReversed {
                let translation = NSAffineTransform()
                translation.translateX(by: size.width - 2 * body.midX, yBy: 0)
                translation.concat()
            }
            switch powerIndicator {
            case .none: break
            case .bolt: modern ? drawModernChargingBolt() : drawChargingBolt()
            case .plug: drawPowerPlug(centerX: body.midX)
            }
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private static func modernImage(
        percentage: Int,
        powerIndicator: PowerIndicator,
        accessibilityDescription: String,
        isReversed: Bool
    ) -> NSImage {
        let image = NSImage(size: chargingImageSize, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            if isReversed {
                horizontalReflection(width: chargingImageSize.width).concat()
            }
            let bodyRect = NSRect(x: 1.5, y: 1.5, width: 23, height: 12)
            let bodyPath = NSBezierPath(
                roundedRect: bodyRect,
                xRadius: 4,
                yRadius: 4
            )
            NSColor.black.withAlphaComponent(0.5).setFill()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(
                rect: NSRect(x: 0, y: 0, width: 13, height: chargingImageSize.height)
            ).addClip()
            bodyPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            let terminalSideBodyPath = NSBezierPath(
                roundedRect: bodyRect,
                xRadius: 4.0625,
                yRadius: 4.0625
            )
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(
                rect: NSRect(
                    x: 13,
                    y: 0,
                    width: chargingImageSize.width - 13,
                    height: chargingImageSize.height
                )
            ).addClip()
            terminalSideBodyPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            let fillWidth = modernFillWidth(percentage: percentage)
            if fillWidth > 0 {
                NSColor.black.setFill()
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(
                    rect: NSRect(
                        x: bodyRect.minX,
                        y: bodyRect.minY,
                        width: fillWidth,
                        height: bodyRect.height
                    )
                ).addClip()
                bodyPath.fill()
                terminalSideBodyPath.fill()
                NSGraphicsContext.restoreGraphicsState()
            }

            let terminalRect = NSRect(x: 25.5, y: 5.5, width: 1.5, height: 4)
            let terminalPath = NSBezierPath()
            terminalPath.move(to: NSPoint(x: terminalRect.minX, y: terminalRect.minY))
            terminalPath.curve(
                to: NSPoint(x: terminalRect.maxX, y: terminalRect.midY),
                controlPoint1: NSPoint(x: terminalRect.maxX, y: terminalRect.minY),
                controlPoint2: NSPoint(x: terminalRect.maxX, y: terminalRect.midY)
            )
            terminalPath.curve(
                to: NSPoint(x: terminalRect.minX, y: terminalRect.maxY),
                controlPoint1: NSPoint(x: terminalRect.maxX, y: terminalRect.midY),
                controlPoint2: NSPoint(x: terminalRect.maxX, y: terminalRect.maxY)
            )
            terminalPath.close()
            NSColor.black.withAlphaComponent(0.58).setFill()
            terminalPath.fill()
            NSColor.black.setFill()
            NSGraphicsContext.restoreGraphicsState()

            if powerIndicator != .none {
                NSGraphicsContext.saveGraphicsState()
                if isReversed {
                    // Move the glyph with the body's center without mirroring it.
                    let translation = NSAffineTransform()
                    translation.translateX(by: chargingImageSize.width - 2 * bodyRect.midX, yBy: 0)
                    translation.concat()
                }
                if powerIndicator == .bolt { drawModernChargingBolt() }
                else { drawPowerPlug(centerX: bodyRect.midX) }
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }

        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    private static func configuredSystemImage(
        named symbolName: String,
        accessibilityDescription: String
    ) -> NSImage? {
        guard let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: accessibilityDescription
        )?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .regular)
        ) else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    private static func chargingImage(
        percentage: Int,
        powerIndicator: PowerIndicator,
        accessibilityDescription: String,
        isReversed: Bool
    ) -> NSImage {
        let image = NSImage(size: chargingImageSize, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            if isReversed {
                horizontalReflection(width: chargingImageSize.width).concat()
            }
            let bodyRect = NSRect(x: 2.25, y: 2.25, width: 22, height: 10.5)
            let bodyPath = NSBezierPath(
                roundedRect: bodyRect,
                xRadius: 2.7,
                yRadius: 2.7
            )
            bodyPath.lineWidth = 1.5

            NSColor.black.setStroke()
            bodyPath.stroke()

            let terminalPath = NSBezierPath(
                roundedRect: NSRect(x: 25.5, y: 5.5, width: 2.1, height: 4),
                xRadius: 1,
                yRadius: 1
            )
            NSColor.black.setFill()
            terminalPath.fill()

            let fillWidth = chargingFillWidth(percentage: percentage)
            if fillWidth > 0 {
                let fillPath = NSBezierPath(
                    roundedRect: NSRect(x: 4.25, y: 4.25, width: fillWidth, height: 6.5),
                    xRadius: min(1.5, fillWidth / 2),
                    yRadius: 1.5
                )
                fillPath.fill()
            }
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            if isReversed {
                let translation = NSAffineTransform()
                translation.translateX(by: chargingImageSize.width - 2 * bodyRect.midX, yBy: 0)
                translation.concat()
            }
            if powerIndicator == .bolt { drawChargingBolt() }
            else { drawPowerPlug(centerX: bodyRect.midX) }
            NSGraphicsContext.restoreGraphicsState()

            return true
        }

        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    private static func horizontalReflection(width: CGFloat) -> NSAffineTransform {
        let transform = NSAffineTransform()
        transform.translateX(by: width, yBy: 0)
        transform.scaleX(by: -1, yBy: 1)
        return transform
    }

    private static func horizontallyReversedImage(_ source: NSImage) -> NSImage {
        let image = NSImage(size: source.size, flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            horizontalReflection(width: source.size.width).concat()
            source.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = source.isTemplate
        image.accessibilityDescription = source.accessibilityDescription
        return image
    }

    private static func drawPowerPlug(centerX: CGFloat) {
        // The macOS menu-bar plug is a symmetric two-pin head with a short,
        // straight stem. Draw it at menu-bar scale without loading private assets.
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: centerX + x, y: y) }
        let plug = NSBezierPath()
        plug.move(to: point(-3.8, 10.85))
        plug.curve(to: point(-3.2, 11.45), controlPoint1: point(-3.8, 11.25), controlPoint2: point(-3.6, 11.45))
        for pin in [CGFloat(-1.5), 1.5] {
            plug.line(to: point(pin - 0.8, 11.45))
            plug.line(to: point(pin - 0.8, 13.4))
            plug.appendArc(withCenter: point(pin, 13.4), radius: 0.8, startAngle: 180, endAngle: 0, clockwise: true)
            plug.line(to: point(pin + 0.8, 11.45))
        }
        plug.line(to: point(3.2, 11.45))
        plug.curve(to: point(3.8, 10.85), controlPoint1: point(3.6, 11.45), controlPoint2: point(3.8, 11.25))
        plug.line(to: point(3.8, 9.25))
        plug.curve(to: point(1.5, 5.75), controlPoint1: point(3.8, 7.7), controlPoint2: point(2.9, 6.35))
        plug.curve(to: point(1.1, 5.25), controlPoint1: point(1.2, 5.62), controlPoint2: point(1.1, 5.52))
        plug.line(to: point(1.1, 1.95))
        plug.appendArc(withCenter: point(0.6, 1.95), radius: 0.5, startAngle: 0, endAngle: -90, clockwise: true)
        plug.line(to: point(-0.6, 1.45))
        plug.appendArc(withCenter: point(-0.6, 1.95), radius: 0.5, startAngle: -90, endAngle: -180, clockwise: true)
        plug.line(to: point(-1.1, 5.25))
        plug.curve(to: point(-1.5, 5.75), controlPoint1: point(-1.1, 5.52), controlPoint2: point(-1.2, 5.62))
        plug.curve(to: point(-3.8, 9.25), controlPoint1: point(-2.9, 6.35), controlPoint2: point(-3.8, 7.7))
        plug.close()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        plug.lineWidth = 2.2 // 1.1 pt of negative space around the silhouette.
        plug.lineJoinStyle = .round
        plug.stroke()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.setFill()
        plug.fill()
    }

    private static func drawChargingBolt() {
        let boltPath = NSBezierPath()
        boltPath.move(to: NSPoint(x: 14.9, y: 14.25))
        boltPath.line(to: NSPoint(x: 9.7, y: 7.9))
        boltPath.line(to: NSPoint(x: 13, y: 7.9))
        boltPath.line(to: NSPoint(x: 11.5, y: 0.75))
        boltPath.line(to: NSPoint(x: 17.5, y: 8.55))
        boltPath.line(to: NSPoint(x: 14.15, y: 8.55))
        boltPath.close()
        boltPath.lineJoinStyle = .round

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        boltPath.lineWidth = 2.75
        boltPath.stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.setFill()
        boltPath.fill()
    }

    private static func drawModernChargingBolt() {
        let boltPath = NSBezierPath()
        boltPath.move(to: NSPoint(x: 15.7, y: 14.7))
        boltPath.line(to: NSPoint(x: 8.8, y: 7.7))
        boltPath.line(to: NSPoint(x: 12.8, y: 7.7))
        boltPath.line(to: NSPoint(x: 10.7, y: 0.3))
        boltPath.line(to: NSPoint(x: 17.8, y: 8.7))
        boltPath.line(to: NSPoint(x: 14.3, y: 8.7))
        boltPath.close()
        boltPath.lineJoinStyle = .round

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        boltPath.lineWidth = 2.75
        boltPath.stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.setFill()
        boltPath.fill()
    }

    private static func fallbackImage(percentage: Int) -> NSImage {
        let size = NSSize(width: 20, height: 12)
        let fraction = CGFloat(min(max(percentage, 0), 100)) / 100

        let image = NSImage(size: size, flipped: false) { _ in
            let bodyRect = NSRect(x: 0.75, y: 1.25, width: 15.5, height: 9.5)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.1, yRadius: 2.1)
            bodyPath.lineWidth = 1.35

            NSColor.black.setStroke()
            bodyPath.stroke()

            let terminalPath = NSBezierPath()
            terminalPath.lineWidth = 1.7
            terminalPath.lineCapStyle = .round
            terminalPath.move(to: NSPoint(x: 17.2, y: 4.4))
            terminalPath.line(to: NSPoint(x: 17.2, y: 7.6))
            terminalPath.stroke()

            guard fraction > 0 else {
                return true
            }

            let fillWidth = max(1.2, 12.5 * fraction)
            let fillRect = NSRect(x: 2.25, y: 2.75, width: fillWidth, height: 6.5)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 1.05, yRadius: 1.05)
            NSColor.black.setFill()
            fillPath.fill()

            return true
        }

        image.isTemplate = true
        return image
    }
}
