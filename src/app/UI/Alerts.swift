import AppKit

// Alerts in front of whatever is open: as a menu bar app, AWDLGuard usually isn't the active app.
enum Alerts {
    // True if the user picked `button`. Without `cancel` it is the only one.
    static func ask(_ title: String, _ text: String, button: String, cancel: String? = nil, destructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button).hasDestructiveAction = destructive
        if let cancel { alert.addButton(withTitle: cancel) }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func tell(_ title: String, _ text: String) {
        _ = ask(title, text, button: "OK")
    }
}
