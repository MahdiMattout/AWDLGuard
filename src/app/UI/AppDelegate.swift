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
    private var promptedThisLaunch = false  // the install/update alert is shown at most once per launch
    private var helperBusy = false

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.applicationIconImage = Self.appIcon()
        NSApp.mainMenu = Self.mainMenu()

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)

        let panel = MenuPanel(actions: PanelActions(
            openDashboard: { [weak self] in self?.showDashboard(nil) },
            installHelper: { [weak self] in self?.installHelper() },
            uninstallHelper: { [weak self] in self?.confirmUninstallHelper() }))
        let host = NSHostingController(rootView: panel.environmentObject(model))
        host.sizingOptions = .preferredContentSize
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = host

        model.onStatus = { [weak self] st in
            self?.updateStatusItem(st)
            self?.promptForHelperIfNeeded(st)
        }
        updateStatusItem(nil)
        // `open AWDLGuard.app --args -OpenDashboardAtLaunch YES` (or the defaults key) opens the window right away.
        if UserDefaults.standard.bool(forKey: "OpenDashboardAtLaunch") { showDashboard(nil) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.model.poll() }
        timer?.tolerance = 0.2
        model.poll()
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
        if dashboard == nil { dashboard = DashboardWindowController(model: model) }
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

    // MARK: Helper install / update / removal

    private func promptForHelperIfNeeded(_ st: DaemonStatus?) {
        if promptedThisLaunch || helperBusy { return }
        promptedThisLaunch = true
        let state = model.helperState
        if state == .ready { return }

        let alert = NSAlert()
        if model.fromDiskImage {
            alert.messageText = "Move AWDLGuard to Applications"
            alert.informativeText = "Drag AWDLGuard from the disk image into your Applications folder, "
                + "then open it from there. It will offer to install its helper."
            alert.addButton(withTitle: "OK")
            _ = present(alert)
            return
        }
        if state == .outdated {
            let daemon = (st?.version ?? "").isEmpty ? "0.1" : st!.version!
            alert.messageText = "Update the AWDLGuard helper?"
            alert.informativeText = "The background helper (\(daemon)) doesn't match this version of the app "
                + "(\(AppModel.appVersion)). Updating needs your administrator password."
            alert.addButton(withTitle: "Update Helper")
        } else {
            alert.messageText = "Install the AWDLGuard helper?"
            alert.informativeText = "AWDLGuard needs a small background helper that runs as root to keep AWDL "
                + "(awdl0) turned off. Installing it needs your administrator password.\n\n"
                + "While the helper runs, AirDrop, AirPlay to Mac, Sidecar and Universal Control "
                + "are unavailable. You can switch the guard off at any time."
            alert.addButton(withTitle: "Install Helper")
        }
        alert.addButton(withTitle: "Not Now")
        if present(alert) == .alertFirstButtonReturn { installHelper() }
    }

    private func present(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    private func installHelper() {
        if helperBusy { return }
        helperBusy = true
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        let outcome = HelperInstaller.install()
        helperBusy = false
        if case .failed(let message) = outcome { showFailure("Couldn't install the helper", message) }
        model.poll()
    }

    private func confirmUninstallHelper() {
        let alert = NSAlert()
        alert.messageText = "Uninstall the AWDLGuard helper?"
        alert.informativeText = "The background helper and its settings are removed and AWDL is turned back on. "
            + "The app stays; drag it to the Trash to remove it completely."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if present(alert) != .alertFirstButtonReturn { return }

        helperBusy = true
        let outcome = HelperInstaller.uninstall()
        helperBusy = false
        if case .failed(let message) = outcome { showFailure("Couldn't uninstall the helper", message) }
        model.poll()
    }

    private func showFailure(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        _ = present(alert)
    }

    // MARK: Icon and menus

    // Shown in the Dock (while the dashboard is open), the About panel and alerts.
    private static func appIcon() -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { r in
            let bg = NSBezierPath(roundedRect: r.insetBy(dx: 40, dy: 40), xRadius: 100, yRadius: 100)
            NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.45, blue: 0.95, alpha: 1),
                       ending: NSColor(srgbRed: 0.05, green: 0.75, blue: 0.65, alpha: 1))?.draw(in: bg, angle: -60)
            let config = NSImage.SymbolConfiguration(pointSize: 230, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: "antenna.radiowaves.left.and.right.slash", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
    }

    // Only visible while the dashboard window is open (the app is a menu bar app otherwise).
    private static func mainMenu() -> NSMenu {
        let bar = NSMenu()

        let app = NSMenu(title: "AWDLGuard")
        app.addItem(withTitle: "About AWDLGuard", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide AWDLGuard", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit AWDLGuard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit

        let view = NSMenu(title: "View")
        for tab in DashboardTab.allCases {
            let item = view.addItem(withTitle: tab.title, action: #selector(DashboardWindowController.selectDashboardTab(_:)),
                                    keyEquivalent: "\(tab.rawValue + 1)")
            item.tag = tab.rawValue
        }
        bar.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = view

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        bar.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = window
        NSApp.windowsMenu = window
        return bar
    }
}
