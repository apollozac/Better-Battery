import AppKit
#if !APP_STORE
import Sparkle
#endif

@main
enum BetterBatteryApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusController: BatteryStatusController?
#if !APP_STORE
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
#endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let launch = NSAppleEventManager.shared().currentAppleEvent
        let login = launch?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let welcome = BatterySetupLaunch.shouldPresent(defaults: .standard, login: login,
            replay: CommandLine.arguments.contains("--show-setup"))
#if !APP_STORE
        LoginItemManager().applyEnabledDefaultIfNeeded()
#endif

#if APP_STORE
        let controller = BatteryStatusController()
#else
        let controller = BatteryStatusController(
            updaterController: updaterController
        )
#endif
        controller.start()
        statusController = controller
        if welcome { controller.showSetup() }
#if DEBUG && !APP_STORE
        if !login && !welcome && CommandLine.arguments.contains("--orbit-dock") {
            controller.toggleOrbitDock()
        } else if !login && !welcome && CommandLine.arguments.contains("--show-buddy") {
            controller.showBuddy(folded: CommandLine.arguments.contains("--folded"))
        }
#endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusController?.reopen()
        return false
    }
}
