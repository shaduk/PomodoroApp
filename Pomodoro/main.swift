import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = FocusController()
    private var statusBarController: StatusBarController?
    private var floatingPanelController: FloatingPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        statusBarController = StatusBarController(controller: controller)
        floatingPanelController = FloatingPanelController(controller: controller)
        controller.requestScreenRecordingAccessOnFirstLaunch()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(controller.handle)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller.refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct PomodoroMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}
