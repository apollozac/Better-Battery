#if !APP_STORE
import AppKit

/// Only the host owns the companion and Dock helper. These previews are
/// static: opening Settings never starts either one or reads battery data.
@MainActor
final class BuddySettingsPane: NSObject {
    private let toggleBuddy: () -> Void
    private let toggleDock: () -> Void
    private let openURL: (URL) -> Bool
    private let presentMailError: @MainActor (NSAlert, NSWindow) -> Void
    static let feedbackAddress = "support@apollozac.com"
    private let show = NSButton()
    private let dock = NSButton(checkboxWithTitle: L10n.tr("Show Battery Buddy in Dock"), target: nil, action: nil)
    lazy var view = makeView()

    init(toggleBuddy: @escaping () -> Void, toggleDock: @escaping () -> Void,
         openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
         presentMailError: @escaping @MainActor (NSAlert, NSWindow) -> Void = { $0.beginSheetModal(for: $1) }) {
        self.toggleBuddy = toggleBuddy
        self.toggleDock = toggleDock
        self.openURL = openURL
        self.presentMailError = presentMailError
    }

    func update(visible: Bool, inDock: Bool) {
        show.title = BuddyPet.toggleTitle(visible: visible, inDock: inDock)
        dock.state = inDock ? .on : .off
        show.toolTip = BuddyPet.gestureHelp(inDock: inDock)
        show.setAccessibilityHelp(show.toolTip)
    }

    @objc private func togglePanel() { toggleBuddy() }
    @objc private func toggleDockIcon() { toggleDock() }

    @objc private func sendFeedback() {
        // Only prefill the subject. What to share is up to the sender.
        var draft = URLComponents()
        draft.scheme = "mailto"
        draft.path = Self.feedbackAddress
        draft.queryItems = [URLQueryItem(name: "subject", value: L10n.tr("Battery Buddy feedback"))]
        if let url = draft.url, openURL(url) { return }
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = L10n.tr("Couldn’t Open Mail")
        alert.informativeText = L10n.tr("Email your feedback to %@.", Self.feedbackAddress)
        presentMailError(alert, window)
    }

    private func makeView() -> NSView {
        show.identifier = .init("experimental.buddy")
        show.bezelStyle = .rounded
        show.target = self
        show.action = #selector(togglePanel)
        dock.identifier = .init("experimental.dock")
        dock.target = self
        dock.action = #selector(toggleDockIcon)
        let dockHelp = SettingsVisuals.label("Click the Dock icon to bring B.B. out or send B.B. back.", size: 12, secondary: true)

        let portrait = NSImageView(image: NSImage(size: NSSize(width: 88, height: 88), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            Spacewalk(context: context).draw(side: rect.width, level: 73, plugged: false,
                                            mood: .happy, expression: .happy)
            return true
        })
        let title = NSTextField(labelWithString: "Battery Buddy")
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        let intro = SettingsVisuals.label("B.B. uses your battery history to explain what’s using power and help you plan your next charge.")
        let tile = OrbitDockTile()
        let example = BatterySnapshot(percentage: 100, isCharging: false, isConnectedToPower: true, minutesRemaining: nil)
        tile.update(BuddyDockState(BuddyInsights(snapshot: example, journal: .init(), date: Date(), lowPower: true)))

        func card(_ artwork: NSView, size: CGFloat, _ controls: [NSView]) -> NSView {
            artwork.setAccessibilityElement(false)
            let column = NSStackView(views: controls)
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 9
            column.setHuggingPriority(.required, for: .vertical)
            let row = NSStackView(views: [artwork, column])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 16
            artwork.widthAnchor.constraint(equalToConstant: size).isActive = true
            artwork.heightAnchor.constraint(equalToConstant: size).isActive = true
            for control in controls {
                control.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor).isActive = true
            }
            return SettingsVisuals.card([row], verticalInset: 18)
        }
        let notice = SettingsVisuals.label("Battery Buddy is still in development and may change.", size: 12, secondary: true)
        notice.identifier = .init("experimental.notice")
        notice.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let feedback = NSButton(title: L10n.tr("Send Feedback…"), target: self, action: #selector(sendFeedback))
        feedback.identifier = .init("experimental.feedback")
        feedback.image = NSImage(systemSymbolName: "envelope", accessibilityDescription: nil)
        feedback.imagePosition = .imageLeading
        feedback.toolTip = Self.feedbackAddress
        feedback.setContentHuggingPriority(.required, for: .horizontal)
        feedback.setContentCompressionResistancePriority(.required, for: .horizontal)
        let footer = NSStackView(views: [notice, feedback])
        footer.alignment = .centerY
        footer.spacing = 16
        footer.edgeInsets = .init(top: 0, left: 8, bottom: 0, right: 8)
        return SettingsVisuals.page([card(portrait, size: 88, [title, intro, show]),
                                     card(tile, size: 88, [dock, dockHelp]), footer], grouped: true)
    }
}
#endif
