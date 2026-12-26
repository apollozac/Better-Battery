#if !APP_STORE
import AppKit

extension BuddyDockState {
    init(_ insights: BuddyInsights, away: Bool = false) {
        self.init(level: insights.snapshot?.percentage,
                  plugged: insights.snapshot?.isConnectedToPower == true,
                  mood: insights.mood, status: insights.status, away: away,
                  showTitle: away ? L10n.tr("Return to Dock") : L10n.tr("Show Battery Buddy"),
                  settingsTitle: L10n.tr("Settings…"),
                  dockTitle: L10n.tr("Show Battery Buddy in Dock"), quitTitle: L10n.tr("Quit Battery Buddy"))
    }
}

/// The host stays a menu bar app. Only the optional child owns a regular Dock
/// tile, so notifications, Sparkle, login items and Finder keep the host name.
@MainActor
final class BuddyDock {
    private let process = Process()
    private let channel: BuddyDockChannel<BuddyDockAction>
    private var last: BuddyDockState?
    var isAway: Bool { last?.away == true }

    init(bundle: Bundle = .main) throws {
        let folder = bundle.bundleURL.appendingPathComponent("Contents/Helpers/Battery Buddy.app")
        guard let helper = Bundle(url: folder), helper.bundleIdentifier == "com.local.BatteryBar.BatteryBuddy",
              let executable = helper.executableURL else { throw CocoaError(.fileNoSuchFile) }
        let states = Pipe(), actions = Pipe()
        process.executableURL = executable
        process.arguments = ["--dock-pipe"]
        process.standardInput = states
        process.standardOutput = actions
        channel = BuddyDockChannel(input: actions.fileHandleForReading, output: states.fileHandleForWriting)
        try process.run()
    }

    func start(_ insights: BuddyInsights, receive: @escaping (BuddyDockAction) -> Void,
               closed: @escaping () -> Void) {
        channel.start(receive: receive, closed: closed)
        update(insights, away: false)
    }

    func update(_ insights: BuddyInsights, away: Bool) {
        let next = BuddyDockState(insights, away: away)
        guard next != last else { return }
        last = next
        channel.send(next)
    }

    func stop() {
        channel.close()
        if process.isRunning { process.terminate() }
    }
}
#endif
