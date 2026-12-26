import AppKit

/// The Dock owns this app's name and tile. Better Battery owns all readings,
/// the floating panel and the user's settings.
@main
@MainActor
final class BatteryBuddyApp: NSObject, NSApplicationDelegate {
    private let channel = BuddyDockChannel<BuddyDockState>(input: .standardInput, output: .standardOutput)
    private let tile = OrbitDockTile()
    private var state: BuddyDockState?

    static func main() {
        guard CommandLine.arguments.contains("--dock-pipe") else { return }
        let application = NSApplication.shared
        let delegate = BatteryBuddyApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        channel.start(receive: { [weak self] in self?.present($0) },
                      closed: { NSApp.terminate(nil) })
    }

    func applicationWillTerminate(_ notification: Notification) {
        channel.close()
    }

    private func present(_ next: BuddyDockState) {
        let first = state == nil
        state = next
        if first {
            NSApp.dockTile.contentView = tile
            let main = NSMenu()
            let app = NSMenu(title: "Battery Buddy")
            let item = NSMenuItem()
            main.addItem(item)
            item.submenu = app
            addSettings(to: app, state: next, key: ",")
            app.addItem(.separator())
            app.addItem(withTitle: next.quitTitle, action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q").target = NSApp
            NSApp.mainMenu = main
        }
        let changed = tile.update(next)
        if first && !NSApp.setActivationPolicy(.regular) {
            NSApp.terminate(nil)
            return
        }
        if changed { NSApp.dockTile.display() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if state != nil { channel.send(BuddyDockAction.click(NSEvent.mouseLocation)) }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let state else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: state.status, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let toggle = menu.addItem(withTitle: state.showTitle, action: #selector(toggle(_:)), keyEquivalent: "")
        toggle.target = self
        // The cursor will have moved away from the tile by the time the user selects the item.
        toggle.representedObject = NSValue(point: NSEvent.mouseLocation)
        addSettings(to: menu, state: state)
        menu.addItem(.separator())
        let dock = menu.addItem(withTitle: state.dockTitle, action: #selector(disable), keyEquivalent: "")
        dock.target = self
        dock.state = .on
        return menu
    }

    private func addSettings(to menu: NSMenu, state: BuddyDockState, key: String = "") {
        menu.addItem(withTitle: state.settingsTitle, action: #selector(settings), keyEquivalent: key).target = self
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let point = item.representedObject as? NSValue else { return }
        channel.send(BuddyDockAction.toggle(point.pointValue))
    }

    @objc private func disable() { channel.send(BuddyDockAction.disable) }
    @objc private func settings() {
        if let host = NSRunningApplication(processIdentifier: getppid()) {
            NSApp.yieldActivation(to: host)
        }
        channel.send(BuddyDockAction.settings)
    }
}
