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
    static let chargingImageSize = NSSize(width: 31, height: 15)

    enum PowerIndicator: Equatable {
        case none, bolt, plug
    }

    enum Tint: Equatable {
        case red, yellow, green, amber

        var color: NSColor {
            switch self {
            case .red: .systemRed
            case .yellow: .systemYellow
            case .green: .systemGreen
            case .amber: .systemOrange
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
        highContrast: Bool = false,
        overrideTint: Tint? = nil,
        translucentOutline: Bool = false
    ) -> NSImage {
        let source = monochromeImage(
            percentage: percentage,
            isConnectedToPower: isConnectedToPower,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged,
            chargingIconStyle: chargingIconStyle,
            batteryDesign: batteryDesign,
            isReversed: isReversed,
            highContrast: highContrast,
            translucentOutline: translucentOutline
        )
        guard let tint = overrideTint ?? tint(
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
        highContrast: Bool,
        translucentOutline: Bool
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
        case .plug: stateDescription = isFullyCharged ? L10n.tr("Fully Charged") : L10n.tr("Not Charging")
        }
        let description = L10n.tr("%d%% — %@", clampedPercentage, stateDescription)

        let fullBatteryWithBolt = powerIndicator == .bolt && chargingIconStyle == .original
        let displayedPercentage = fullBatteryWithBolt ? 100 : clampedPercentage
        // Keep the stock terminal width in the system-matching Modern charging
        // treatment. Elsewhere, add one Retina pixel without changing the canvas.
        let modernTerminalWidth: CGFloat = fullBatteryWithBolt ? 1.5 : 2
        // Dim the case and its terminal, never the charge or power glyph.
        let rimAlpha: CGFloat = translucentOutline && batteryDesign.hasOutline && !highContrast ? 0.45 : 1
        switch batteryDesign {
        case .minimal, .vertical:
            return compactImage(percentage: displayedPercentage, vertical: batteryDesign == .vertical,
                                power: powerIndicator, description: description, reversed: isReversed,
                                highContrast: highContrast, rimAlpha: rimAlpha)
        case .modern where !highContrast:
            return modernImage(percentage: displayedPercentage, powerIndicator: powerIndicator,
                               accessibilityDescription: description, isReversed: isReversed,
                               terminalWidth: modernTerminalWidth)
        case .classic, .legacy, .segmented, .modern:
            return outlinedImage(percentage: displayedPercentage, design: batteryDesign, powerIndicator: powerIndicator,
                                 description: description, isReversed: isReversed, highContrast: highContrast,
                                 modernTerminalWidth: modernTerminalWidth, rimAlpha: rimAlpha)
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

    static func modernFillWidth(percentage: Int, bodyWidth: CGFloat = 23) -> CGFloat {
        let clampedPercentage = min(max(percentage, 0), 100)
        if clampedPercentage == 0 { return 0 }
        if clampedPercentage == 100 { return bodyWidth }
        let rawWidth = bodyWidth * CGFloat(clampedPercentage) / 100
        // Preserve a visible sliver at both extremes, even at 1x.
        return min(bodyWidth - 1, max(1, (rawWidth * 2).rounded() / 2))
    }

    /// A thin rule under the digits, also used by the icon-only fallback.
    /// Work in the caller's coordinates so both text widths and scale factors fit.
    static func drawMinimalBar(in rect: NSRect, percentage: Int, isReversed: Bool, highContrast: Bool,
                               color: NSColor = .black) {
        guard rect.width > 2, rect.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let radius = rect.height / 2
        let track = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if highContrast {
            let inset = rect.height / 4
            track.windingRule = .evenOdd
            track.append(NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: inset, yRadius: inset))
            color.setFill()
        } else {
            color.withAlphaComponent(0.3).setFill()
        }
        track.fill()
        let width = modernFillWidth(percentage: percentage, bodyWidth: rect.width)
        guard width > 0 else { return }
        let x = isReversed ? rect.maxX - width : rect.minX
        NSBezierPath(rect: NSRect(x: x, y: rect.minY, width: width, height: rect.height)).addClip()
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private static func compactImage(percentage: Int, vertical: Bool, power: PowerIndicator,
                                     description: String, reversed: Bool, highContrast: Bool, rimAlpha: CGFloat) -> NSImage {
        let size = vertical ? NSSize(width: 15, height: 15) : chargingImageSize
        let image = NSImage(size: size, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let center = NSPoint(x: size.width / 2, y: vertical ? (reversed ? 8.5 : 6.5) : 7.5)
            if vertical {
                NSGraphicsContext.saveGraphicsState()
                if reversed {
                    let flip = NSAffineTransform()
                    flip.translateX(by: 0, yBy: size.height)
                    flip.scaleX(by: 1, yBy: -1)
                    flip.concat()
                }
                let body = NSRect(x: 2.5, y: 0.5, width: 10, height: 12)
                let rim: CGFloat = highContrast ? 1.5 : 1
                let shell = NSBezierPath(roundedRect: body, xRadius: 2.5, yRadius: 2.5)
                shell.windingRule = .evenOdd
                shell.append(NSBezierPath(roundedRect: body.insetBy(dx: rim, dy: rim),
                                          xRadius: 2.5 - rim, yRadius: 2.5 - rim))
                NSColor.black.withAlphaComponent(rimAlpha).setFill()
                shell.fill()
                NSBezierPath(roundedRect: NSRect(x: 5.5, y: 13, width: 4, height: 1.5),
                             xRadius: 0.75, yRadius: 0.75).fill()
                let cell = body.insetBy(dx: rim + 0.75, dy: rim + 0.75)
                let height = modernFillWidth(percentage: percentage, bodyWidth: cell.height)
                if height > 0 {
                    NSColor.black.setFill()
                    NSBezierPath(rect: NSRect(x: cell.minX, y: cell.minY, width: cell.width, height: height)).addClip()
                    NSBezierPath(roundedRect: cell, xRadius: 0.75, yRadius: 0.75).fill()
                }
                NSGraphicsContext.restoreGraphicsState()
            } else {
                drawMinimalBar(in: NSRect(x: 2.5, y: 6.5, width: 26, height: 2),
                               percentage: percentage, isReversed: reversed, highContrast: highContrast)
            }
            // Draw the glyph upright, independently of the reflected case.
            if power != .none {
                let transform = NSAffineTransform()
                transform.translateX(by: center.x, yBy: center.y)
                let scale: CGFloat = vertical ? 0.68 : 0.88
                transform.scaleX(by: scale, yBy: scale)
                transform.translateX(by: -13.25, yBy: -7.5)
                transform.concat()
                if power == .bolt { drawModernChargingBolt() }
                else { drawPowerPlug(centerX: 13.25) }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    /// Five 20-point cells. Partially fill the active cell so that 1% and
    /// 99% remain visibly different from empty and full.
    private static func drawSegments(percentage: Int, center: NSPoint, highContrast: Bool) {
        for index in 0..<5 {
            let rect = NSRect(x: center.x - 9.25 + CGFloat(index) * 4, y: center.y - 3.5, width: 2.5, height: 7)
            let path = NSBezierPath(roundedRect: rect, xRadius: 0.5, yRadius: 0.5)
            if !highContrast {
                NSColor.black.withAlphaComponent(0.22).setFill()
                path.fill()
            }
            NSColor.black.setFill()
            let width = modernFillWidth(percentage: (percentage - 20 * index) * 5, bodyWidth: rect.width)
            if width > 0 {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: NSRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)).addClip()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    /// Keep one case across power states and orientations. High-contrast
    /// variants keep their heavier rim and clearer separation from the fill.
    private static func outlinedImage(percentage: Int, design: BatteryDesign, powerIndicator: PowerIndicator,
                                      description: String, isReversed: Bool, highContrast: Bool,
                                      modernTerminalWidth: CGFloat, rimAlpha: CGFloat) -> NSImage {
        let size = chargingImageSize
        let modern = design == .modern
        let body = NSRect(x: 1.5, y: 1.5, width: modern ? 23 : 23.5, height: 12)
        let legacy = design == .legacy
        let radius: CGFloat = modern ? 4 : (legacy ? 1.5 : 3)
        let rim: CGFloat = modern ? 1 : (highContrast ? 1.5 : (legacy ? 1 : 1.25))
        let interior = body.insetBy(dx: rim, dy: rim)
        let image = NSImage(size: size, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            if isReversed { horizontalReflection(width: size.width).concat() }
            let shell = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
            shell.windingRule = .evenOdd
            shell.append(NSBezierPath(roundedRect: interior, xRadius: radius - rim, yRadius: radius - rim))
            let rimColor = NSColor.black.withAlphaComponent(rimAlpha)
            rimColor.setFill()
            shell.fill()

            NSColor.black.setFill()
            if design == .segmented {
                drawSegments(percentage: percentage, center: NSPoint(x: body.midX, y: body.midY), highContrast: highContrast)
            } else if percentage > 0 {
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

            rimColor.setFill()
            if modern {
                let cap = NSRect(x: 25.5, y: 5.5, width: modernTerminalWidth, height: 4)
                NSBezierPath(roundedRect: cap, xRadius: cap.width / 2, yRadius: cap.width / 2).fill()
            } else if legacy {
                // The older silhouette has a broad, integrated rectangular cap.
                let cap = NSRect(x: body.maxX - 0.5, y: body.midY - 3, width: 3, height: 6)
                // The cap overlaps the rim. Avoid darkening their shared edge.
                if rimAlpha < 1 {
                    NSBezierPath(rect: NSRect(x: body.maxX, y: cap.minY, width: cap.width, height: cap.height)).addClip()
                }
                NSBezierPath(roundedRect: cap, xRadius: 0.75, yRadius: 0.75).fill()
            } else {
                // Reflection keeps the flat edge against the body in either direction.
                let terminal = NSBezierPath()
                terminal.move(to: NSPoint(x: 25.5, y: 5.5))
                terminal.appendArc(withCenter: NSPoint(x: 26.5, y: 6.5), radius: 1,
                                   startAngle: 270, endAngle: 360, clockwise: false)
                terminal.appendArc(withCenter: NSPoint(x: 26.5, y: 8.5), radius: 1,
                                   startAngle: 0, endAngle: 90, clockwise: false)
                terminal.line(to: NSPoint(x: 25.5, y: 9.5))
                terminal.close()
                terminal.fill()
            }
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
        isReversed: Bool,
        terminalWidth: CGFloat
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

            let terminalRect = NSRect(x: 25.5, y: 5.5, width: terminalWidth, height: 4)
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

    private static func horizontalReflection(width: CGFloat) -> NSAffineTransform {
        let transform = NSAffineTransform()
        transform.translateX(by: width, yBy: 0)
        transform.scaleX(by: -1, yBy: 1)
        return transform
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
}
