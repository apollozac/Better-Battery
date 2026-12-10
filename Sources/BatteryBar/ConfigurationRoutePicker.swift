import AppKit

/// Two light-weight routes through the same settings. These are navigation,
/// not appearance choices: switching route never changes the saved indicator.
@MainActor
final class ConfigurationRoutePicker: NSView {
    var onSelect: ((Int) -> Void)?
    var selectedIndex: Int {
        get { selection }
        set { select(newValue) }
    }

    private var selection = 0
    private var tabs: [ConfigurationRouteTab] = []

    init() {
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Configurations"))
        setAccessibilityHelp(L10n.tr("Choose a suggestion or set up your indicator manually."))
        let recipes = [
            (L10n.tr("Suggested configurations"), "square.grid.2x2", "suggested"),
            (L10n.tr("Configure manually"), "slider.horizontal.3", "manual")
        ]
        tabs = recipes.enumerated().map { index, item in
            let tab = ConfigurationRouteTab(title: item.0, symbol: item.1)
            tab.identifier = .init("general.configurationRoute." + item.2)
            tab.onChoose = { [weak self] in self?.select(index, notify: true) }
            tab.onMove = { [weak self] direction in
                guard let self else { return }
                let next = min(max(self.selection + direction, 0), self.tabs.count - 1)
                self.select(next, notify: true)
                self.window?.makeFirstResponder(self.tabs[next])
            }
            return tab
        }
        let row = NSStackView(views: tabs)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 24
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])
        select(0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func select(_ index: Int, notify: Bool = false) {
        guard tabs.indices.contains(index) else { return }
        let changed = selection != index
        selection = index
        for (position, tab) in tabs.enumerated() { tab.isSelected = position == index }
        if notify, changed { onSelect?(index) }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: tabs.map { $0.intrinsicContentSize.width }.reduce(0, +) + 24, height: 36)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        let thickness = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: thickness).fill()
    }
}

@MainActor
private final class ConfigurationRouteTab: NSButton {
    var onChoose: (() -> Void)?
    var onMove: ((Int) -> Void)?
    var isSelected = false {
        didSet {
            state = isSelected ? .on : .off
            setAccessibilityValue(isSelected ? 1 : 0)
            updateTitle()
            needsDisplay = true
        }
    }

    init(title: String, symbol: String) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.pushOnPushOff)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 12, weight: .medium)
        imagePosition = .imageLeading
        imageHugsTitle = true
        alignment = .left
        focusRingType = .exterior
        cell?.wraps = false
        cell?.usesSingleLineMode = true
        cell?.lineBreakMode = .byClipping
        target = self
        action = #selector(choose)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateTitle() {
        let color: NSColor = isSelected ? .labelColor : .secondaryLabelColor
        font = .systemFont(ofSize: 13, weight: isSelected ? .semibold : .regular)
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font!, .foregroundColor: color])
        contentTintColor = color
    }

    override var intrinsicContentSize: NSSize {
        // Measure both states with the stronger weight so changing tabs cannot
        // shift the neighboring tab or truncate a longer localized title.
        let width = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
        return NSSize(width: ceil(width) + 25, height: 36)
    }

    @objc private func choose() { onChoose?() }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onChoose?()
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: onMove?(-1)
        case 124: onMove?(1)
        case 36, 49:
            if !event.isARepeat { onChoose?() }
        default: super.keyDown(with: event)
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: -3, dy: 1) }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 6, yRadius: 6).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTitle()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isSelected {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: isFlipped ? bounds.maxY - 2 : bounds.minY,
                                             width: bounds.width, height: 2),
                         xRadius: 1, yRadius: 1).fill()
        }
    }
}
