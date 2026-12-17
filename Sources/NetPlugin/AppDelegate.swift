import AppKit

@main
struct NetPluginMain {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
        _ = delegate
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: NetworkMonitor?
    private var statusBarController: StatusBarController?
    private var loginManager: LaunchAtLoginManager?
    private var homeMode: HomeModeManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMainMenu()

        let isDemo = CommandLine.arguments.contains("--demo")
        let isSnapshot = CommandLine.arguments.contains("--snapshot")
        let loginManager = LaunchAtLoginManager()
        let monitor = NetworkMonitor(isDemo: isDemo)
        let homeMode = HomeModeManager(
            isDemo: isDemo || isSnapshot,
            reapplyOnLaunch: !isSnapshot
        )
        let statusBarController = StatusBarController(
            monitor: monitor,
            loginManager: loginManager,
            homeMode: homeMode
        )

        self.loginManager = loginManager
        self.monitor = monitor
        self.homeMode = homeMode
        self.statusBarController = statusBarController

        monitor.start()
        loginManager.enableOnFirstLaunchIfNeeded(isDemo: isDemo)

        if CommandLine.arguments.contains("--show-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.statusBarController?.showPopover()
            }
        }

        #if DEBUG
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--snapshot"),
           CommandLine.arguments.indices.contains(flagIndex + 1) {
            let directory = URL(fileURLWithPath: CommandLine.arguments[flagIndex + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                SnapshotRenderer.renderAll(
                    monitor: monitor,
                    loginManager: loginManager,
                    homeMode: homeMode,
                    directory: directory
                )
                NSApp.terminate(nil)
            }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stopAndSave()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: "NetPlugin")
        appMenu.addItem(
            withTitle: "退出 NetPlugin",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        NSApp.mainMenu = mainMenu
    }
}
