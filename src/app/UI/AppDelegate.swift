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
        NSApp.mainMenu = Self.mainMenu()  // the Dock, About panel and alerts use the bundle's AppIcon.icns

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)

        let panel = MenuPanel(actions: PanelActions(
            openDashboard: { [weak self] in self?.showDashboard(nil) },
            installHelper: { [weak self] in self?.installHelper() },
            uninstall: { [weak self] in self?.confirmUninstall() }))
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
        if dashboard == nil { dashboard = DashboardWindowController(model: model, installHelper: { [weak self] in self?.installHelper() }) }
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
        guard let prompt = HelperPrompt.make(state: model.helperState, daemonVersion: st?.version ?? "",
                                             appVersion: AppModel.appVersion, fromDiskImage: model.fromDiskImage)
        else { return }

        let alert = NSAlert()
        alert.messageText = prompt.title
        alert.informativeText = prompt.text
        guard let button = prompt.button else {
            alert.addButton(withTitle: "OK")
            _ = present(alert)
            return
        }
        alert.addButton(withTitle: button)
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

    // One step: the helper, its settings and history, and the app itself.
    private func confirmUninstall() {
        let alert = NSAlert()
        alert.messageText = "Uninstall AWDLGuard?"
        alert.informativeText = "AWDLGuard, its background helper, its settings and its history are removed, "
            + "and AWDL is turned back on."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if present(alert) != .alertFirstButtonReturn { return }

        // Open at login belongs to the user, not root: remove it here, and put it back if
        // the uninstall doesn't happen.
        let openAtLogin = model.loginItemEnabled
        if openAtLogin { model.setLoginItem(false) }
        helperBusy = true
        popover.performClose(nil)
        let outcome = HelperInstaller.uninstall()
        helperBusy = false
        switch outcome {
        case .done:
            NSApp.terminate(nil)
        case .cancelled:
            if openAtLogin { model.setLoginItem(true) }
        case .failed(let message):
            if openAtLogin { model.setLoginItem(true) }
            showFailure("Couldn't uninstall AWDLGuard", message)
            model.poll()
        }
    }

    private func showFailure(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        _ = present(alert)
    }

    // MARK: Menus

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
