import AppKit

/// One layout decision for the status item, live preview and comparison samples.
@MainActor
struct BatteryIndicator {
    let title: String
    let image: NSImage?
    let position: NSControl.ImagePosition

    init(_ snapshot: BatterySnapshot?, appearance: BatteryPreviewAppearance, highContrast: Bool? = nil) {
        title = snapshot.map {
            appearance.showsNumber($0) ? L10n.percentage($0.percentage, hidesPercentSymbol: appearance.hidesPercentSymbol) : ""
        } ?? "—"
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
                highContrast: highContrast ?? appearance.contrastMode.isEnabled)
            position = title.isEmpty ? .imageOnly : appearance.position == .rightOfBattery ? .imageLeading : .imageTrailing
        }
    }
}
