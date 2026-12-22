import AppKit
import SwiftUI

@main
enum AWDLGuardMain {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var item: NSStatusItem!
    private var popover: NSPopover!
    private var dashboard: DashboardWindowController?
    private var timer: Timer?
    private lazy var maintenance = Maintenance(model: model, closePanel: { [weak self] in self?.popover.performClose(nil) })

    func applicationDidFinishLaunching(_ note: Notification) {
        if handOverToRunningCopy() { return }
        NSApp.mainMenu = MainMenu.make()  // the Dock, About panel and alerts use the bundle's AppIcon.icns

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)

        let panel = MenuPanel(actions: PanelActions(
            openDashboard: { [weak self] in self?.showDashboard(nil) },
            repair: { [weak self] in self?.maintenance.repair() },
            checkForUpdates: { [weak self] in self?.maintenance.checkForUpdates() },
            uninstall: { [weak self] in self?.maintenance.confirmUninstall() }))
        let host = NSHostingController(rootView: panel.environmentObject(model))
        host.sizingOptions = .preferredContentSize
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = host

        model.onStatus = { [weak self] st in
            self?.updateStatusItem(st)
            self?.maintenance.offerRepairIfNeeded(st)
        }
        updateStatusItem(nil)
        // `open AWDLGuard.app --args -OpenDashboardAtLaunch YES` (or the defaults key) opens the window right away.
        if UserDefaults.standard.bool(forKey: "OpenDashboardAtLaunch") { showDashboard(nil) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.model.poll() }
        timer?.tolerance = 0.2
        model.poll()
    }

    // Two copies (say, Applications and a build folder) would show two menu bar icons, and
    // uninstalling from one would leave the other behind. If a copy is already running,
    // opens its dashboard and quits this one. Not with a socket of its own (testing a build
    // next to the installed app).
    private func handOverToRunningCopy() -> Bool {
        if ProcessInfo.processInfo.environment["AWDLGUARD_SOCKET"] != nil { return false }
        let me = NSRunningApplication.current
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        func copy(_ app: NSRunningApplication) -> RunningCopy { RunningCopy(pid: app.processIdentifier, launched: app.launchDate) }
        guard let older = copy(me).older(among: others.map(copy)) else { return false }
        guard let url = others.first(where: { $0.processIdentifier == older.pid })?.bundleURL else {
            NSApp.terminate(nil)
            return true
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        return true
    }

    // Opening the app again (Finder, Spotlight, Dock) shows the dashboard window.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showDashboard(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        false  // the menu bar item stays
    }

    @objc func showDashboard(_ sender: Any?) {
        popover.performClose(nil)
        if dashboard == nil { dashboard = DashboardWindowController(model: model, repair: { [weak self] in self?.maintenance.repair() }) }
        dashboard?.present()
        model.poll()
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = item.button {
            model.refreshLoginItem()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateStatusItem(_ st: DaemonStatus?) {
        let info = StatusItemInfo(status: st)
        let image = NSImage(systemSymbolName: info.symbol, accessibilityDescription: "AWDLGuard")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.title = info.title
    }

    @objc func checkForUpdates(_ sender: Any?) {
        maintenance.checkForUpdates()
    }
}
