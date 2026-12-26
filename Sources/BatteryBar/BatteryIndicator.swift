import AppKit

/// One layout decision for the status item, live preview and comparison samples.
@MainActor
struct BatteryIndicator {
    let title: String
    let image: NSImage?
    let position: NSControl.ImagePosition

    init(_ snapshot: BatterySnapshot?, appearance: BatteryPreviewAppearance, highContrast: Bool? = nil) {
        self.init(snapshot, configuration: IndicatorConfiguration(appearance: appearance, format: .percentage),
                  highContrast: highContrast)
    }

    init(_ snapshot: BatterySnapshot?, configuration: IndicatorConfiguration, now: Date = Date(),
         highContrast: Bool? = nil) {
        let appearance = configuration.appearance
        let text = configuration.title(for: snapshot, now: now)
        if let snapshot, appearance.design == .minimal, !appearance.percentageOnly, !text.isEmpty {
            title = ""
            image = Self.underlined(text, snapshot: snapshot, configuration: configuration,
                                     highContrast: highContrast ?? appearance.contrastMode.isEnabled)
            position = .imageOnly
            return
        }
        title = text
        if appearance.percentageOnly {
            if appearance.powerSymbol, let snapshot, snapshot.isConnectedToPower {
                let name = snapshot.isCharging ? "bolt.fill" : "powerplug.fill"
                image = NSImage(systemSymbolName: name, accessibilityDescription: snapshot.stateDescription)?
                    .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
            } else {
                image = nil
            }
            position = image == nil ? .noImage : .imageTrailing
        } else {
            image = BatteryIconRenderer.image(
                percentage: snapshot?.percentage ?? 0, isConnectedToPower: snapshot?.isConnectedToPower ?? false,
                chargingIconStyle: appearance.chargingStyle, batteryDesign: appearance.design,
                isReversed: appearance.reversed, colorStyle: snapshot == nil ? .off : appearance.colorStyle,
                isCharging: snapshot?.isCharging ?? false, isFullyCharged: snapshot?.isFullyCharged ?? false,
                highContrast: highContrast ?? appearance.contrastMode.isEnabled,
                overrideTint: configuration.amber ? .amber : nil,
                translucentOutline: appearance.translucentOutline == true)
            position = title.isEmpty ? .imageOnly : appearance.position == .rightOfBattery ? .imageLeading : .imageTrailing
        }
    }

    /// Typeset the number and capacity rail as a single status image. Keeping
    /// the rail in the same coordinate system avoids a second status item.
    private static func underlined(_ text: String, snapshot: BatterySnapshot,
                                   configuration: IndicatorConfiguration, highContrast: Bool) -> NSImage {
        let style = configuration.appearance
        let title = BatteryStatusController.attributedPercentageTitle(text, style: style.textStyle,
            weight: style.digitWeight, digitStyle: style.digitStyle,
            steadyWidth: style.steadyWidth && configuration.format == .percentage,
            position: style.position, percentageOnly: true)
        let width = max(16, ceil(title.size().width))
        let symbol = snapshot.isConnectedToPower
            ? NSImage(systemSymbolName: snapshot.isCharging ? "bolt.fill" : "powerplug.fill",
                      accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
            : nil
        let extra: CGFloat = symbol == nil ? 0 : 14
        let x: CGFloat = style.position == .rightOfBattery ? extra : 0
        let tint = configuration.amber ? BatteryIconRenderer.Tint.amber :
            BatteryIconRenderer.tint(percentage: snapshot.percentage, isConnectedToPower: snapshot.isConnectedToPower,
                                     colorStyle: style.colorStyle, isCharging: snapshot.isCharging, isFullyCharged: snapshot.isFullyCharged)
        let ink = tint == nil ? NSColor.black : .labelColor
        let fullRail = style.chargingStyle == .original && snapshot.isConnectedToPower && snapshot.isCharging
        let label = NSMutableAttributedString(attributedString: title)
        label.addAttribute(.foregroundColor, value: ink, range: NSRange(location: 0, length: label.length))
        // Keep the same gap above the rail without cropping the taller digits.
        let height: CGFloat = style.textStyle == .large ? 20 : 18
        let image = NSImage(size: NSSize(width: width + extra, height: height), flipped: false) { _ in
            label.draw(at: NSPoint(x: x + floor((width - title.size().width) / 2), y: 3))
            BatteryIconRenderer.drawMinimalBar(in: NSRect(x: x, y: 0.5, width: width, height: 2),
                percentage: fullRail ? 100 : snapshot.percentage, isReversed: style.reversed, highContrast: highContrast,
                color: tint?.color ?? ink)
            if let symbol {
                let scale = min(12 / symbol.size.width, 13 / symbol.size.height)
                let w = symbol.size.width * scale, h = symbol.size.height * scale
                let center = x == 0 ? width + 8 : 6
                symbol.draw(in: NSRect(x: center - w / 2, y: (height - h) / 2, width: w, height: h))
            }
            return true
        }
        image.isTemplate = tint == nil
        image.accessibilityDescription = snapshot.hoverDescription
        return image
    }
}
