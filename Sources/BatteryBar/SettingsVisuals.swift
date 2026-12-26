import AppKit

/// A real rendering of the menu-bar appearance, not a second set of artwork.
/// It redraws only when its controls or supplied snapshot change; no timer or reader.
@MainActor
final class BatterySettingsPreview: NSView {
    private let icon = NSImageView()
    private let percentage = NSTextField(labelWithString: "")
    private let content = NSStackView()
    private lazy var iconWidth = icon.widthAnchor.constraint(equalToConstant: 31 * scale)
    private lazy var iconHeight = icon.heightAnchor.constraint(equalToConstant: 15 * scale)
    private(set) var snapshot: BatterySnapshot?
    let scale: CGFloat
    var appearanceOverride: BatteryPreviewAppearance?
    private var configuration: IndicatorConfiguration?
    private var readingDate = Date()
    var maximumWidth: CGFloat?
    var usesCurrentAppearance: Bool { appearanceOverride == nil }

    init(snapshot: BatterySnapshot? = nil, scale: CGFloat = 2, rowHeight: CGFloat? = nil) {
        self.snapshot = snapshot
        self.scale = scale
        super.init(frame: .zero)
        content.orientation = .horizontal
        content.alignment = .centerY
        content.spacing = 6 * scale
        content.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .labelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        percentage.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: rowHeight ?? 34 * scale),
            iconWidth,
            iconHeight,
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(snapshot: BatterySnapshot?) {
        guard self.snapshot != snapshot else { return }
        self.snapshot = snapshot
        refresh()
    }

    func show(_ configuration: IndicatorConfiguration, snapshot: BatterySnapshot?, at date: Date) {
        self.configuration = configuration
        self.snapshot = snapshot
        readingDate = date
        refresh()
    }

    func refresh() {
        let layout = configuration ?? IndicatorConfiguration(appearance: appearanceOverride ?? .current, format: .percentage)
        var appearance = layout.appearance
        if layout.format != .percentage { appearance.steadyWidth = false }
        let indicator = BatteryIndicator(snapshot, configuration: layout, now: readingDate)
        let symbolWidth: CGFloat = appearance.percentageOnly ? 14 : indicator.image?.size.width ?? 31
        let gap: CGFloat = appearance.percentageOnly ? 3 : 6
        let naturalTitle = appearance.previewTitle(indicator.title, scale: scale)
        let width = naturalTitle.size().width + (indicator.image == nil ? 0 : (symbolWidth + gap) * scale)
        let fit = maximumWidth.map { min(1, ($0 - 8) / max(width, 1)) } ?? 1
        percentage.attributedStringValue = fit == 1 ? naturalTitle : appearance.previewTitle(indicator.title, scale: scale * fit)
        percentage.setAccessibilityValue(indicator.title)
        iconWidth.constant = symbolWidth * scale * fit
        iconHeight.constant = (appearance.design == .minimal && !appearance.percentageOnly ? indicator.image?.size.height ?? 15 : 15) * scale * fit
        content.spacing = gap * scale * fit
        icon.image = indicator.image
        icon.contentTintColor = icon.image?.isTemplate == true ? .labelColor : nil
        content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
        let views: [NSView]
        switch indicator.position {
        case .imageOnly: views = [icon]
        case .noImage: views = [percentage]
        case .imageTrailing: views = [percentage, icon]
        default: views = [icon, percentage]
        }
        views.forEach { content.addArrangedSubview($0) }
        setAccessibilityElement(true)
        let description = snapshot?.hoverDescription ?? L10n.tr("Battery information unavailable")
        setAccessibilityLabel(description)
        toolTip = description
    }
}

private extension BatteryPreviewAppearance {
    @MainActor func previewTitle(_ title: String, scale: CGFloat = 1) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: BatteryStatusController.attributedPercentageTitle(
            title, style: textStyle, weight: digitWeight, digitStyle: digitStyle, steadyWidth: steadyWidth, position: position,
            percentageOnly: percentageOnly, scale: scale))
        result.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: result.length))
        return result
    }
}

/// The proof shows stationary examples at native size. Each backdrop owns its
/// appearance so the two remain comparable in either system appearance.
@MainActor
final class LegibilityProofView: NSView {
    private let samples: [LegibilityProofSample]
    private let stripPair = NSStackView()
    private var fullWidthStrips: [NSLayoutConstraint] = []
    private let widthNote = NSTextField(wrappingLabelWithString: "")
    private var lastAppearance: BatteryPreviewAppearance?
    private var lastContrast: Bool?

    init() {
        let levels = [1, 11, 100]
        let light = levels.map { LegibilityProofSample(level: $0) }
        let dark = levels.map { LegibilityProofSample(level: $0) }
        samples = light + dark
        super.init(frame: .zero)
        let lightStrip = LegibilityProofStrip(title: L10n.tr("Light"), name: .aqua, samples: light)
        let darkStrip = LegibilityProofStrip(title: L10n.tr("Dark"), name: .darkAqua, samples: dark)
        stripPair.addArrangedSubview(lightStrip)
        stripPair.addArrangedSubview(darkStrip)
        fullWidthStrips = stripPair.arrangedSubviews.map { $0.widthAnchor.constraint(equalTo: stripPair.widthAnchor) }
        stripPair.orientation = .horizontal
        stripPair.distribution = .fillEqually
        stripPair.alignment = .top
        stripPair.spacing = 8
        widthNote.identifier = .init("general.actualSize.widthNote")
        widthNote.font = .systemFont(ofSize: 11)
        widthNote.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [stripPair, widthNote])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stripPair.widthAnchor.constraint(equalTo: stack.widthAnchor), widthNote.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refresh(current: BatteryPreviewAppearance = .current) {
        let contrast = current.contrastMode.isEnabled
        guard lastAppearance != current || lastContrast != contrast else { return }
        lastAppearance = current
        lastContrast = contrast
        samples.forEach { $0.refresh(current, highContrast: contrast) }
        // Never shrink an actual-size sample. Large digits, especially with a
        // localized space before %, can run out of room in a half-width strip.
        let stacked = current.textStyle == .large
        if stacked != (stripPair.orientation == .vertical) {
            if !stacked { NSLayoutConstraint.deactivate(fullWidthStrips) }
            stripPair.orientation = stacked ? .vertical : .horizontal
            stripPair.alignment = stacked ? .leading : .top
            if stacked { NSLayoutConstraint.activate(fullWidthStrips) }
        }
        let shortTitle = BatteryStatusController.percentageTitle(percentage: 1, hidesPercentSymbol: current.hidesPercentSymbol)
        var natural = current
        natural.steadyWidth = false
        var steady = natural
        steady.steadyWidth = true
        let extra = max(0, Int((steady.previewTitle(shortTitle).size().width - natural.previewTitle(shortTitle).size().width).rounded()))
        widthNote.isHidden = !current.showsNumber(BatterySnapshot(percentage: 1, isCharging: true, isConnectedToPower: true, minutesRemaining: nil))
        widthNote.stringValue = current.steadyWidth
            ? L10n.tr("Steady width adds %d pt at 1%%.", extra)
            : L10n.tr("Automatic width saves %d pt at 1%%.", extra)
    }
}

@MainActor
private final class LegibilityProofStrip: NSView {
    init(title: String, name: NSAppearance.Name, samples: [LegibilityProofSample]) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: name)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        let columns = NSStackView(views: samples)
        columns.orientation = .horizontal
        columns.distribution = .fillEqually
        columns.alignment = .centerY
        columns.spacing = 0
        let interior = NSStackView(views: [label, columns])
        interior.orientation = .vertical
        interior.alignment = .leading
        interior.spacing = 1
        interior.translatesAutoresizingMaskIntoConstraints = false
        addSubview(interior)
        NSLayoutConstraint.activate([
            interior.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            interior.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            interior.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            interior.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            columns.widthAnchor.constraint(equalTo: interior.widthAnchor)
        ])
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
    }
}

/// NSStatusBarButton is an NSButton; use native title/image layout here too
/// rather than upscaling a mock status item or hardcoding a space for its icon.
@MainActor
private final class LegibilityProofSample: NSView {
    private final class DisplayButton: NSButton {
        override var acceptsFirstResponder: Bool { false }
    }
    private let button = DisplayButton()
    private let level: Int

    init(level: Int) {
        self.level = level
        super.init(frame: .zero)
        identifier = .init("general.actualSize.\(level)")
        button.isBordered = false
        button.imageHugsTitle = true
        button.imageScaling = .scaleNone
        button.alignment = .center
        button.cell?.wraps = false
        button.cell?.usesSingleLineMode = true
        button.cell?.lineBreakMode = .byClipping
        button.focusRingType = .none
        button.refusesFirstResponder = true
        button.setAccessibilityElement(false)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            button.centerXAnchor.constraint(equalTo: centerXAnchor), button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            button.heightAnchor.constraint(equalTo: heightAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        let description = L10n.tr("%d%% — %@", level, L10n.tr("Charging"))
        setAccessibilityLabel(description)
        toolTip = description
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }

    func refresh(_ recipe: BatteryPreviewAppearance, highContrast: Bool) {
        let snapshot = BatterySnapshot(percentage: level, isCharging: true, isConnectedToPower: true, minutesRemaining: nil)
        let indicator = BatteryIndicator(snapshot, appearance: recipe, highContrast: highContrast)
        button.image = indicator.image
        // A borderless content button normally dims template artwork. The
        // menu bar uses foreground ink, including on an explicitly dark strip.
        button.contentTintColor = button.image?.isTemplate == true ? .labelColor : nil
        button.imagePosition = indicator.position
        button.font = BatteryStatusController.percentageFont(for: recipe.textStyle, weight: recipe.digitWeight, digitStyle: recipe.digitStyle)
        button.attributedTitle = recipe.previewTitle(indicator.title)
        button.invalidateIntrinsicContentSize()
    }
}

/// A comparison-sheet row. Show the same resolved recipe that selecting the row will apply.
@MainActor
final class SettingsPresetButton: NSButton {
    var onSelect: (() -> Void)?
    let preset: BatteryAppearancePreset
    private let checkmark = NSImageView()
    private let caption: NSTextField
    private var samples = [BatterySettingsPreview]()
    private var lastContrast: Bool?
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false

    init(preset: BatteryAppearancePreset) {
        self.preset = preset
        caption = NSTextField(wrappingLabelWithString: preset.title)
        super.init(frame: .zero)
        setButtonType(.pushOnPushOff)
        isBordered = false
        focusRingType = .exterior
        target = self
        action = #selector(selectChoice)
        setAccessibilityRole(.radioButton)
        title = preset.title
        setAccessibilityLabel(L10n.tr("Configurations") + ", " + preset.title)
        let recipe = preset.appearance
        let details = [
            recipe.percentageOnly ? L10n.tr("Percentage Only") : recipe.design.title,
            recipe.design.hasOutline && !recipe.percentageOnly && recipe.translucentOutline == true ? L10n.tr("Translucent outline") : nil,
            recipe.percentageOnly ? nil : recipe.position.title,
            recipe.percentageOnly ? nil : L10n.tr(recipe.reversed ? "Tip on Left" : "Tip on Right"),
            recipe.percentageOnly ? nil : recipe.chargingStyle.title,
            recipe.textStyle.title,
            recipe.digitWeight == .regular ? nil : recipe.digitWeight.title,
            recipe.steadyWidth ? L10n.tr("Reserve space for three digits") : nil,
            recipe.contrastMode == .on ? L10n.tr("High-contrast fill") : nil,
            recipe.hidesPercentSymbol ? L10n.tr("Hide Percent Symbol") : nil,
            recipe.colorStyle == .off ? nil : recipe.colorStyle.title
        ].compactMap { $0 }.joined(separator: " · ")
        toolTip = details
        setAccessibilityHelp(details)

        let content = ComparisonRowContentView()
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        samples = [false, true].map { charging in
            let snapshot = BatterySnapshot(percentage: charging ? 80 : 20, isCharging: charging,
                isConnectedToPower: charging, minutesRemaining: nil)
            let preview = BatterySettingsPreview(snapshot: snapshot, scale: 0.98, rowHeight: 30)
            preview.appearanceOverride = recipe
            preview.refresh()
            return preview
        }
        caption.font = .systemFont(ofSize: 13)
        caption.lineBreakMode = .byWordWrapping
        caption.setContentCompressionResistancePriority(.required, for: .vertical)
        if case .saved = preset {
            caption.maximumNumberOfLines = 2
            caption.lineBreakMode = .byTruncatingTail
            toolTip = preset.title + "\n" + details
        }
        checkmark.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        checkmark.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        checkmark.contentTintColor = .labelColor
        checkmark.identifier = .init("general.presets.checkmark")
        checkmark.setAccessibilityElement(false)
        Self.installColumns(in: content, marker: checkmark, name: caption, battery: samples[0], charging: samples[1])
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            // Fit all nine presets at 560×520; let wrapped translations expand a row if needed.
            heightAnchor.constraint(greaterThanOrEqualToConstant: 35)
        ])
        refresh(current: .current)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refresh(current: BatteryPreviewAppearance, selected selection: Bool? = nil) {
        let recipe = preset.resolved(for: current)
        let contrast = recipe.contrastMode.isEnabled
        for sample in samples where sample.appearanceOverride != recipe || lastContrast != contrast {
            sample.appearanceOverride = recipe
            sample.refresh()
        }
        lastContrast = contrast
        let selected = selection ?? (current == recipe)
        state = selected ? .on : .off
        setAccessibilityValue(selected ? 1 : 0)
        needsDisplay = true
        checkmark.isHidden = !selected
        caption.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
    }

    @objc private func selectChoice() { onSelect?() }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if isEnabled, modifiers.isEmpty, [" ", "\r"].contains(event.charactersIgnoringModifiers ?? "") {
            if !event.isARepeat { performClick(nil) }
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, onSelect != nil else { return false }
        performClick(nil)
        return true
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    static func makeComparisonHeader() -> NSView {
        let header = NSView()
        header.identifier = .init("general.presets.header")
        let name = SettingsVisuals.label("Preset", size: 12, secondary: true)
        let battery = SettingsVisuals.label("On Battery", size: 12, secondary: true)
        let charging = SettingsVisuals.label("Charging", size: 12, secondary: true)
        battery.alignment = .center
        charging.alignment = .center
        installColumns(in: header, marker: NSView(), name: name, battery: battery, charging: charging)
        header.heightAnchor.constraint(greaterThanOrEqualToConstant: 23).isActive = true
        return header
    }

    // A shared column definition keeps headers aligned with their samples
    // regardless of localization or the intrinsic width of a given battery.
    private static func installColumns(in container: NSView, marker: NSView, name: NSView,
                                       battery: NSView, charging: NSView) {
        for view in [marker, name, battery, charging] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            view.centerYAnchor.constraint(equalTo: container.centerYAnchor).isActive = true
            view.heightAnchor.constraint(lessThanOrEqualTo: container.heightAnchor, constant: -2).isActive = true
        }
        NSLayoutConstraint.activate([
            marker.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            marker.widthAnchor.constraint(equalToConstant: 15),
            marker.heightAnchor.constraint(equalToConstant: 15),
            name.leadingAnchor.constraint(equalTo: marker.trailingAnchor, constant: 7),
            battery.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
            charging.leadingAnchor.constraint(equalTo: battery.trailingAnchor, constant: 8),
            charging.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
            name.widthAnchor.constraint(equalTo: battery.widthAnchor, multiplier: 1.2),
            charging.widthAnchor.constraint(equalTo: battery.widthAnchor)
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        if state == .on || isHighlighted || isHovered {
            let alpha: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.15 :
                (state == .on || isHighlighted ? 0.065 : 0.035)
            NSColor.labelColor.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 7, yRadius: 7).fill()
        }
        let thickness: CGFloat = 1 / (window?.backingScaleFactor ?? 2)
        let y = isFlipped ? bounds.minY : bounds.maxY - thickness
        NSColor.labelColor.withAlphaComponent(0.075).setFill()
        NSRect(x: bounds.minX + 26, y: y, width: max(0, bounds.width - 30), height: thickness).fill()
    }
}

private final class ComparisonRowContentView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}

/// Only the visible editor participates in layout, key view order or VoiceOver.
@MainActor
final class SettingsContentSlot: NSView {
    private lazy var collapsedHeight = heightAnchor.constraint(equalToConstant: 0)

    func show(_ content: NSView?) {
        guard let content else {
            subviews.forEach { $0.removeFromSuperview() }
            collapsedHeight.isActive = true
            return
        }
        guard content.superview !== self else { return }
        collapsedHeight.isActive = false
        subviews.forEach { $0.removeFromSuperview() }
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}

@MainActor
enum SettingsVisuals {
    static func label(_ key: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: L10n.tr(key))
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        return label
    }

    static func row(_ key: String, control: NSView) -> NSView {
        let title = label(key)
        let row = NSStackView(views: [title, NSView(), control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        title.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setAccessibilityLabel(L10n.tr(key))
        row.heightAnchor.constraint(greaterThanOrEqualTo: control.heightAnchor).isActive = true
        row.heightAnchor.constraint(greaterThanOrEqualTo: title.heightAnchor).isActive = true
        return row
    }

    static func heading(_ key: String, symbol: String, color: NSColor = .controlAccentColor) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = color
        let title = label(key, size: 15, weight: .semibold)
        let row = NSStackView(views: [icon, title])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 9
        row.heightAnchor.constraint(greaterThanOrEqualTo: title.heightAnchor).isActive = true
        return row
    }

    // Keep labels closer to their controls than adjacent groups, and leave
    // the largest gap between unrelated cards. Preserve horizontal room for
    // translated labels and the comparison columns.
    enum Space {
        static let margin: CGFloat = 16
        static let related: CGFloat = 8
        static let heading: CGFloat = 12
        static let section: CGFloat = 16
    }

    static func card(_ views: [NSView], spacing: CGFloat = 10, afterHeading: CGFloat? = nil,
                     verticalInset: CGFloat = 12) -> NSView {
        let box = SettingsCardView()
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        if let afterHeading, let first = views.first { stack.setCustomSpacing(afterHeading, after: first) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: Space.margin),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -Space.margin),
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: verticalInset),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -verticalInset)
        ])
        // Rows/previews fill the card while individual checkboxes retain their
        // intrinsic size. Flexible widths are important for longer translations.
        for view in views where view is NSStackView || view is BatterySettingsPreview || view is NSBox {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        for view in views {
            view.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
            if let row = view as? NSStackView, row.orientation == .horizontal {
                for child in row.arrangedSubviews {
                    row.heightAnchor.constraint(greaterThanOrEqualTo: child.heightAnchor).isActive = true
                }
            }
        }
        return box
    }

    static func page(_ cards: [NSView], topInset: CGFloat = Space.margin, grouped: Bool = false) -> NSView {
        let document = SettingsDocumentView(grouped: grouped)
        let stack = NSStackView(views: cards)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Space.section
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Space.margin),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Space.margin),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -Space.margin)
        ])
        cards.forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        return scroll
    }

    static func page(_ cards: [NSView], pinnedHeader: NSView, grouped: Bool = false) -> NSView {
        let root = SettingsDocumentView(grouped: grouped)
        // The pinned preview already separates the grouped sections from the scroll view.
        let scroll = page(cards, topInset: grouped ? 0 : Space.section - Space.related, grouped: grouped)
        pinnedHeader.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(pinnedHeader)
        root.addSubview(scroll)
        NSLayoutConstraint.activate([
            pinnedHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Space.margin),
            pinnedHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Space.margin),
            pinnedHeader.topAnchor.constraint(equalTo: root.topAnchor, constant: Space.related),
            scroll.topAnchor.constraint(equalTo: pinnedHeader.bottomAnchor, constant: Space.related),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        return root
    }

    static func directionExample(charging: Bool) -> NSView {
        let from = charging ? 79 : 21
        let to = charging ? 80 : 20
        func battery(_ value: Int) -> NSView {
            let image = NSImageView(image: BatteryIconRenderer.image(percentage: value, isConnectedToPower: charging, chargingIconStyle: .percentageFill, batteryDesign: .modern))
            image.contentTintColor = charging ? .systemGreen : .systemOrange
            let number = label(L10n.percentage(value), size: 18, weight: .medium)
            number.font = .monospacedDigitSystemFont(ofSize: 18, weight: .medium)
            let row = NSStackView(views: [image, number])
            row.spacing = 6
            return row
        }
        let arrow = label("→", size: 20, secondary: true)
        let bell = NSImageView(image: NSImage(systemSymbolName: "bell.badge", accessibilityDescription: L10n.tr("Notification")) ?? NSImage())
        bell.contentTintColor = .controlAccentColor
        let example = NSStackView(views: [battery(from), arrow, battery(to), bell])
        example.orientation = .horizontal
        example.alignment = .centerY
        example.spacing = 10
        example.setAccessibilityElement(true)
        example.setAccessibilityLabel(L10n.tr(charging ? "Example: charging from %d to %d percent" : "Example: draining from %d to %d percent", from, to))
        return example
    }
}

final class SettingsCardView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 12, yRadius: 12)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class SettingsDocumentView: NSView {
    let grouped: Bool

    init(grouped: Bool = false) {
        self.grouped = grouped
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        if grouped {
            NSColor.labelColor.withAlphaComponent(0.025).setFill()
            dirtyRect.fill()
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
